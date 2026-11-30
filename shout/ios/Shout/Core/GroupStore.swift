import Foundation
import Observation

/// A message the user sent that the server hasn't confirmed yet.
struct PendingMessage: Identifiable, Hashable {
    let id: String
    var text: String
    var media: Media?
    var failed = false
    let createdAt = Date()
}

/// One space's chat. Separate observable so a new message only re-renders that chat.
@Observable
@MainActor
final class SpaceChannel {
    let spaceId: String
    var messages: [Message] = []
    var pending: [PendingMessage] = []
    var hasMore = false
    var loadingOlder = false
    /// My last-read seq.
    var readSeq = 0
    /// userId → when we last heard they were typing.
    var typing: [String: Date] = [:]
    /// messageId → the card button being pressed (its buttons wait for the server).
    var pressing: [String: String] = [:]

    init(spaceId: String) { self.spaceId = spaceId }

    var lastMessage: Message? { messages.last }

    /// Merge by id, keep ascending seq. When the incoming page doesn't touch what we
    /// have (we were offline for a while), drop the stale tail so there's no silent gap.
    func merge(_ incoming: [Message], replacingIfGap: Bool) {
        guard !incoming.isEmpty else { return }
        let sortedIncoming = incoming.sorted { $0.seq < $1.seq }
        if replacingIfGap, let newest = messages.last, let firstNew = sortedIncoming.first, newest.seq < firstNew.seq - 1 {
            messages = sortedIncoming
            hasMore = true
            return
        }
        var byId = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for message in sortedIncoming { byId[message.id] = message }
        messages = byId.values.sorted { $0.seq == $1.seq ? $0.createdAt < $1.createdAt : $0.seq < $1.seq }
    }

    /// Adds a new message, or **replaces** the one with the same id (AGENT.md: cards change
    /// status and reactions change this way). Returns true when the message was new.
    @discardableResult
    func append(_ message: Message) -> Bool {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            var replacement = message
            if replacement.seq == 0 { replacement.seq = messages[index].seq }
            if replacement.spaceId.isEmpty { replacement.spaceId = messages[index].spaceId }
            messages[index] = replacement
            return false
        }
        // A change to a message older than the loaded window (e.g. someone reacted to an old
        // message): it arrives with its page, and inserting it now would hide the gap.
        if hasMore, let first = messages.first, message.seq < first.seq { return false }
        if let last = messages.last, last.seq > message.seq {
            merge([message], replacingIfGap: false)
        } else {
            messages.append(message)
        }
        if let userId = message.userId { typing[userId] = nil }
        return true
    }

    /// Replaces a message we already have (no-op otherwise).
    func replace(_ message: Message) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[index] = message
    }

    func message(_ id: String) -> Message? { messages.first { $0.id == id } }

    func activeTypers(now: Date = Date()) -> [String] {
        typing.filter { now.timeIntervalSince($0.value) < 5 }.map(\.key).sorted()
    }
}

/// Live state for one group: the snapshot plus everything pushed over its socket.
@Observable
@MainActor
final class GroupStore {
    enum Connection: Equatable { case connecting, live, offline }

    let groupId: String
    var group: ShoutGroup?
    var me: User?
    var members: [Member] = []
    var online: Set<String> = []
    var spaces: [Space] = []
    var states: [String: SpaceState] = [:]
    /// Bumped when a space's summary changes, so its rail tile can pulse once.
    var summaryPulse: [String: Int] = [:]
    var connection: Connection = .connecting
    var hasSnapshot = false
    var loadError: String?
    /// Bumped once a second while someone is typing, so typing lines expire on time.
    var typingTick = 0
    /// AGENT.md: the group's agent (nil on servers without one).
    var agent: AgentInfo?

    @ObservationIgnored private var channels: [String: SpaceChannel] = [:]
    @ObservationIgnored private var socket: LiveSocket?
    @ObservationIgnored private let api: @MainActor () -> APIClient
    @ObservationIgnored private let socketURL: @MainActor () -> URL?
    @ObservationIgnored private var lastTypingSent: [String: Date] = [:]
    @ObservationIgnored private var typingTimer: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(groupId: String, api: @escaping @MainActor () -> APIClient, socketURL: @escaping @MainActor () -> URL?) {
        self.groupId = groupId
        self.api = api
        self.socketURL = socketURL
    }

    // MARK: Derived

    var lounge: Space? { spaces.first(where: \.isLounge) }
    var visibleSpaces: [Space] { spaces.filter { !$0.isLounge && !$0.archived } }
    func space(_ id: String) -> Space? { spaces.first { $0.id == id } }
    func member(_ id: String?) -> Member? { id.flatMap { id in members.first { $0.id == id } } }
    func name(of userId: String?) -> String {
        guard let userId, userId != Self.agentReactor else { return agentName }
        if userId == me?.id { return me?.name ?? "You" }
        return member(userId)?.name ?? "Someone"
    }
    /// The agent's name ("Shout" unless the group renamed it).
    var agentName: String { agent?.name ?? "Shout" }
    /// The id the agent reacts with in `reactions`.
    static let agentReactor = "agent"

    /// `@` suggestions: the agent first, then members.
    func mentionCandidates(_ query: String) -> [MentionCandidate] {
        Mentions.candidates(query: query, agent: agent, members: members, myId: me?.id)
    }
    func isMe(_ userId: String?) -> Bool { userId != nil && userId == me?.id }

    func channel(_ spaceId: String) -> SpaceChannel {
        if let existing = channels[spaceId] { return existing }
        let channel = SpaceChannel(spaceId: spaceId)
        channels[spaceId] = channel
        return channel
    }

    func hasUnread(_ spaceId: String) -> Bool {
        let channel = channel(spaceId)
        guard let last = channel.messages.last else { return false }
        return last.seq > channel.readSeq && !isMe(last.userId)
    }

    /// Tools across every space with an app (for `/` in the lounge).
    var toolsBySpace: [(space: Space, tools: [Tool])] {
        visibleSpaces.compactMap { space in
            let tools = space.tools.runnable
            return tools.isEmpty ? nil : (space, tools)
        }
    }

    // MARK: Lifecycle

    func start() {
        if socket == nil {
            let socket = LiveSocket(makeURL: socketURL)
            socket.onEvent = { [weak self] event in self?.handle(event) }
            socket.onStatus = { [weak self] status in
                guard let self else { return }
                switch status {
                case .open: self.connection = .live
                case .connecting: if !self.hasSnapshot { self.connection = .connecting }
                case .waiting, .idle: self.connection = .offline
                }
            }
            self.socket = socket
        }
        socket?.start()
        if !started {
            started = true
            Task { await loadSnapshot() }
        }
    }

    func stop() {
        socket?.stop()
    }

    func resume() {
        socket?.start()
        socket?.reconnectNow()
    }

    /// REST snapshot: shows content fast and surfaces errors (e.g. not a member).
    func loadSnapshot() async {
        do {
            let snapshot = try await api().snapshot(groupId: groupId)
            apply(snapshot)
            loadError = nil
        } catch {
            if !hasSnapshot { loadError = error.userMessage }
        }
    }

    // MARK: Events

    func apply(_ snapshot: Snapshot) {
        group = snapshot.group
        if let me = snapshot.me { self.me = me }
        members = snapshot.members
        online = Set(snapshot.online)
        agent = snapshot.agent
        let previousSummaries = states.mapValues(\.summary)
        spaces = snapshot.spaces
        states = snapshot.states
        for (spaceId, state) in snapshot.states where previousSummaries[spaceId].map({ $0 != state.summary }) == true {
            summaryPulse[spaceId, default: 0] += 1
        }
        for space in snapshot.spaces {
            let channel = channel(space.id)
            let incoming = snapshot.messages[space.id] ?? []
            if channel.messages.isEmpty {
                channel.messages = incoming.sorted { $0.seq < $1.seq }
                channel.hasMore = incoming.count >= 40 || (channel.messages.first?.seq ?? 1) > 1
            } else {
                channel.merge(incoming, replacingIfGap: true)
            }
            if let read = snapshot.reads[space.id] { channel.readSeq = max(channel.readSeq, read) }
            // Pending messages the server already has (sent just before a reconnect).
            channel.pending.removeAll { pending in
                !pending.failed && channel.messages.contains { isMe($0.userId) && $0.text == pending.text && $0.media?.url == pending.media?.url && $0.date >= pending.createdAt.addingTimeInterval(-5) }
            }
        }
        hasSnapshot = true
        loadError = nil
    }

    func handle(_ event: ServerEvent) {
        switch event {
        case .snapshot(let snapshot):
            apply(snapshot)
        case .message(let message):
            let channel = channel(message.spaceId)
            let isNew = channel.append(message)
            if isNew, isMe(message.userId), let index = channel.pending.firstIndex(where: { $0.text == message.text && $0.media?.url == message.media?.url && !$0.failed }) {
                channel.pending.remove(at: index)
            }
        case .state(let spaceId, let state, _, _):
            let previous = states[spaceId]?.summary
            states[spaceId] = state
            if let previous, previous != state.summary { summaryPulse[spaceId, default: 0] += 1 }
        case .space(let space):
            upsert(space)
        case .members(let members):
            self.members = members
        case .presence(let online):
            self.online = Set(online)
        case .typing(let spaceId, let userId):
            guard !isMe(userId) else { return }
            channel(spaceId).typing[userId] = Date()
            startTypingTimer()
        case .group(let group):
            self.group = group
        case .agent(let agent):
            self.agent = agent
        case .ack, .pong, .unknown:
            break
        }
    }

    func upsert(_ space: Space) {
        if let index = spaces.firstIndex(where: { $0.id == space.id }) {
            spaces[index] = space
        } else {
            spaces.append(space)
        }
    }

    private func startTypingTimer() {
        guard typingTimer == nil else { return }
        typingTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.typingTick += 1
                let anyone = self.channels.values.contains { !$0.activeTypers().isEmpty }
                if !anyone {
                    for channel in self.channels.values where !channel.typing.isEmpty { channel.typing.removeAll() }
                    self.typingTimer = nil
                    return
                }
            }
        }
    }

    // MARK: Actions

    /// Sends a chat message optimistically (socket when live, REST otherwise).
    func send(text: String, media: Media? = nil, in spaceId: String) {
        let pending = PendingMessage(id: "local-" + UUID().uuidString, text: text, media: media)
        let channel = channel(spaceId)
        channel.pending.append(pending)
        Task { await deliver(pending, in: spaceId) }
    }

    func retry(_ pending: PendingMessage, in spaceId: String) {
        let channel = channel(spaceId)
        guard let index = channel.pending.firstIndex(where: { $0.id == pending.id }) else { return }
        channel.pending[index].failed = false
        Task { await deliver(channel.pending[index], in: spaceId) }
    }

    func discard(_ pending: PendingMessage, in spaceId: String) {
        channel(spaceId).pending.removeAll { $0.id == pending.id }
    }

    private func deliver(_ pending: PendingMessage, in spaceId: String) async {
        let channel = channel(spaceId)
        do {
            var message: Message?
            if let socket, socket.isOpen {
                var payload: JSONObject = ["t": "send", "spaceId": .string(spaceId), "text": .string(pending.text)]
                if let media = pending.media { payload["media"] = media.json }
                let result = try await socket.request(.object(payload))
                message = (try? result["message"].decode(Message.self)) ?? (try? result.decode(Message.self))
            } else {
                message = try await api().sendMessage(groupId: groupId, spaceId: spaceId, text: pending.text, media: pending.media)
            }
            if let message { channel.append(message) }
            channel.pending.removeAll { $0.id == pending.id }
            if let message { markRead(spaceId, seq: message.seq) }
        } catch {
            if let index = channel.pending.firstIndex(where: { $0.id == pending.id }) { channel.pending[index].failed = true }
        }
    }

    @discardableResult
    func act(_ action: String, params: JSONValue, in spaceId: String) async throws -> SpaceState {
        let state: SpaceState
        if let socket, socket.isOpen {
            let result = try await socket.request(["t": "act", "spaceId": .string(spaceId), "action": .string(action), "params": params.isNull ? [:] : params])
            state = (try? result.decode(SpaceState.self)) ?? (try? result["state"].decode(SpaceState.self)) ?? states[spaceId] ?? SpaceState(state: .null, version: 0, summary: "", attention: [])
        } else {
            state = try await api().act(groupId: groupId, spaceId: spaceId, action: action, params: params)
        }
        let previous = states[spaceId]?.summary
        states[spaceId] = state
        if let previous, previous != state.summary { summaryPulse[spaceId, default: 0] += 1 }
        return state
    }

    func ask(_ text: String, in spaceId: String) async throws -> Whisper {
        if let socket, socket.isOpen {
            let result = try await socket.request(["t": "ask", "spaceId": .string(spaceId), "text": .string(text)], timeout: 150)
            if let whisper = try? result.decode(Whisper.self) { return whisper }
            return try result["whisper"].decode(Whisper.self)
        }
        return try await api().ask(groupId: groupId, spaceId: spaceId, text: text)
    }

    /// Posts a whisper to the chat as a `kind: "ai"` message.
    func share(_ whisper: Whisper, in spaceId: String) async throws {
        var message: Message?
        if let socket, socket.isOpen {
            let result = try await socket.request(["t": "share", "whisperId": .string(whisper.id)])
            message = (try? result.decode(Message.self)) ?? (try? result["message"].decode(Message.self))
        } else {
            message = try await api().share(groupId: groupId, spaceId: spaceId, whisperId: whisper.id)
        }
        if let message { channel(message.spaceId.isEmpty ? spaceId : message.spaceId).append(message) }
    }

    // MARK: Agent: reactions and card buttons

    /// Toggles my `emoji` reaction: optimistic, then the server's replacement message wins.
    /// Undoes the toggle and rethrows when the server says no.
    func react(_ emoji: String, to messageId: String, in spaceId: String) async throws {
        let channel = channel(spaceId)
        let myId = me?.id
        if let myId, let current = channel.message(messageId) {
            channel.replace(current.togglingReaction(emoji, by: myId))
        }
        do {
            var updated: Message?
            if let socket, socket.isOpen {
                let result = try await socket.request(["t": "react", "spaceId": .string(spaceId),
                                                       "messageId": .string(messageId), "emoji": .string(emoji)])
                updated = Self.message(in: result)
            } else {
                updated = try await api().react(groupId: groupId, spaceId: spaceId, messageId: messageId, emoji: emoji)
            }
            if let updated { channel.append(updated) }
        } catch {
            if let myId, let current = channel.message(messageId) {
                channel.replace(current.togglingReaction(emoji, by: myId))
            }
            throw error
        }
    }

    /// Presses a card button (approve / decline / an offer). Only one press per message at a time.
    func press(_ buttonId: String, on messageId: String, in spaceId: String) async throws {
        let channel = channel(spaceId)
        guard channel.pressing[messageId] == nil else { return }
        channel.pressing[messageId] = buttonId
        defer { channel.pressing[messageId] = nil }
        var updated: Message?
        if let socket, socket.isOpen {
            let result = try await socket.request(["t": "press", "spaceId": .string(spaceId), "messageId": .string(messageId),
                                                   "buttonId": .string(buttonId)], timeout: 60)
            updated = Self.message(in: result)
        } else {
            updated = try await api().press(groupId: groupId, spaceId: spaceId, messageId: messageId, buttonId: buttonId)
        }
        if let updated { channel.append(updated) }
    }

    /// An ack's `result` may be `{message}` or the message itself.
    nonisolated static func message(in result: JSONValue) -> Message? {
        if let message = try? result["message"].decode(Message.self) { return message }
        return try? result.decode(Message.self)
    }

    func loadOlder(_ spaceId: String) async {
        let channel = channel(spaceId)
        guard channel.hasMore, !channel.loadingOlder else { return }
        channel.loadingOlder = true
        defer { channel.loadingOlder = false }
        let before = channel.messages.first?.seq
        do {
            let page: (messages: [Message], hasMore: Bool)
            if let socket, socket.isOpen {
                var payload: JSONObject = ["t": "history", "spaceId": .string(spaceId), "limit": 50]
                if let before { payload["before"] = .number(Double(before)) }
                page = APIClient.parseHistory(try await socket.request(.object(payload)))
            } else {
                page = try await api().messages(groupId: groupId, spaceId: spaceId, before: before)
            }
            channel.merge(page.messages, replacingIfGap: false)
            channel.hasMore = page.hasMore && !page.messages.isEmpty
        } catch {
            // Leave hasMore as-is; the top spinner will retry when it reappears.
        }
    }

    func markRead(_ spaceId: String, seq: Int? = nil) {
        let channel = channel(spaceId)
        guard let target = seq ?? channel.messages.last?.seq, target > channel.readSeq else { return }
        channel.readSeq = target
        socket?.send(["t": "read", "spaceId": .string(spaceId), "seq": .number(Double(target))])
    }

    /// Throttled to one frame every 3 s per space.
    func userIsTyping(in spaceId: String) {
        let now = Date()
        if let last = lastTypingSent[spaceId], now.timeIntervalSince(last) < 3 { return }
        lastTypingSent[spaceId] = now
        socket?.send(["t": "typing", "spaceId": .string(spaceId)])
    }

    // MARK: REST passthroughs that also update local state

    func renameSpace(_ spaceId: String, name: String?, emoji: String?) async throws {
        upsert(try await api().updateSpace(groupId: groupId, spaceId: spaceId, name: name, emoji: emoji))
    }

    func archiveSpace(_ spaceId: String) async throws {
        upsert(try await api().updateSpace(groupId: groupId, spaceId: spaceId, archived: true))
    }

    func updateGroup(name: String? = nil, emoji: String? = nil, tz: String? = nil) async throws {
        group = try await api().updateGroup(groupId: groupId, name: name, emoji: emoji, tz: tz)
    }

    func createSpace(name: String?, emoji: String?, appId: String?) async throws -> Space {
        let space = try await api().createSpace(groupId: groupId, name: name, emoji: emoji, appId: appId)
        upsert(space)
        return space
    }
}
