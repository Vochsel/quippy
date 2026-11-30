import Foundation

// Objects from docs/PROTOCOL.md. Decoding is deliberately lenient: a missing or oddly
// typed optional field falls back to a default instead of failing the whole snapshot.
// Times are milliseconds since the epoch (as `Double`).

extension KeyedDecodingContainer {
    /// Decode or fall back to `fallback` (missing, null or wrong type).
    func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }

    /// Decode or nil (missing, null or wrong type).
    func optional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

/// Lossy array: elements that fail to decode are skipped instead of failing the array.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]
    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var result: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                result.append(element)
            } else {
                _ = try? container.decode(JSONValue.self) // skip it
            }
        }
        elements = result
    }
}

extension KeyedDecodingContainer {
    func lossyArray<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent(LossyArray<T>.self, forKey: key)) ?? nil)?.elements ?? []
    }
}

// MARK: - People

struct User: Hashable, Identifiable {
    var id: String
    var name: String
    var avatarUrl: String?
    var color: String
}

extension User: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, color }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "Someone")
        avatarUrl = c.optional(.avatarUrl)
        color = c.lenient(.color, "#7A7065")
    }
}

struct Member: Hashable, Identifiable {
    var id: String
    var name: String
    var avatarUrl: String?
    var color: String
    var role: String
    var joinedAt: Double

    var isOwner: Bool { role == "owner" }
    var asUser: User { User(id: id, name: name, avatarUrl: avatarUrl, color: color) }
}

extension Member: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, color, role, joinedAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "Someone")
        avatarUrl = c.optional(.avatarUrl)
        color = c.lenient(.color, "#7A7065")
        role = c.lenient(.role, "member")
        joinedAt = c.lenient(.joinedAt, 0)
    }
}

// MARK: - Groups

/// `Group` in the protocol (renamed: `Group` is a SwiftUI view).
struct ShoutGroup: Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var inviteCode: String
    var tz: String
    var createdAt: Double
}

extension ShoutGroup: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, emoji, inviteCode, tz, createdAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "Group")
        emoji = c.lenient(.emoji, "💬")
        inviteCode = c.lenient(.inviteCode, "")
        tz = c.lenient(.tz, TimeZone.current.identifier)
        createdAt = c.lenient(.createdAt, 0)
    }
}

struct LastMessage: Hashable {
    var text: String
    var userName: String
    var at: Double
}

extension LastMessage: Decodable {
    enum CodingKeys: String, CodingKey { case text, userName, at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.lenient(.text, "")
        userName = c.lenient(.userName, "")
        at = c.lenient(.at, 0)
    }
}

struct SpaceTile: Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var kind: String
    var appId: String?
    var summary: String

    var isLounge: Bool { kind == "lounge" }
}

extension SpaceTile: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, emoji, kind, appId, summary }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "Space")
        emoji = c.lenient(.emoji, "💬")
        kind = c.lenient(.kind, "space")
        appId = c.optional(.appId)
        summary = c.lenient(.summary, "")
    }
}

struct GroupSummary: Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var inviteCode: String
    var memberCount: Int
    var members: [User]
    var spaces: [SpaceTile]
    var lastMessage: LastMessage?
    /// Messages I haven't read, across all spaces.
    var unread: Int
}

extension GroupSummary: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, emoji, inviteCode, memberCount, members, spaces, lastMessage, unread }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "Group")
        emoji = c.lenient(.emoji, "💬")
        inviteCode = c.lenient(.inviteCode, "")
        members = c.lossyArray(.members)
        memberCount = c.lenient(.memberCount, members.count)
        spaces = c.lossyArray(.spaces)
        lastMessage = c.optional(.lastMessage)
        unread = c.lenient(.unread, 0)
    }
}

// MARK: - Spaces and apps

struct Tool: Hashable, Identifiable {
    var name: String
    var title: String
    var description: String
    var params: JSONValue
    var icon: String?
    var chip: Bool
    var system: Bool

    var id: String { name }

    /// Property list of the params schema (empty → the tool runs on tap with no form).
    var hasParams: Bool { !(params["properties"].object?.isEmpty ?? true) }
}

extension Tool: Decodable {
    enum CodingKeys: String, CodingKey { case name, title, description, params, icon, chip, system }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        title = c.lenient(.title, name.replacingOccurrences(of: "_", with: " ").capitalized)
        description = c.lenient(.description, "")
        params = c.lenient(.params, ["type": "object", "properties": .object(JSONObject())])
        icon = c.optional(.icon)
        chip = c.lenient(.chip, false)
        system = c.lenient(.system, false)
    }
}

extension Array where Element == Tool {
    /// Tools a person can run (system tools are scheduler-only).
    var runnable: [Tool] { filter { !$0.system } }

    /// DESIGN.md: chips are tools with `chip: true`, else the first three non-system tools.
    var chipTools: [Tool] {
        let chips = runnable.filter(\.chip)
        return chips.isEmpty ? Array(runnable.prefix(3)) : chips
    }
}

struct AppRef: Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var version: Int
    var description: String
    var source: String
    var tools: [Tool]
}

extension AppRef: Decodable {
    enum CodingKeys: String, CodingKey { case id, name, emoji, version, description, source, tools }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.lenient(.name, "App")
        emoji = c.lenient(.emoji, "✨")
        version = c.lenient(.version, 1)
        description = c.lenient(.description, "")
        source = c.lenient(.source, "builtin")
        tools = c.lossyArray(.tools)
    }
}

struct Space: Hashable, Identifiable {
    var id: String
    var groupId: String
    var kind: String
    var name: String
    var emoji: String
    var app: AppRef?
    var createdBy: String?
    var createdAt: Double
    var archived: Bool

    var isLounge: Bool { kind == "lounge" }
    var tools: [Tool] { app?.tools ?? [] }
}

extension Space: Decodable {
    enum CodingKeys: String, CodingKey { case id, groupId, kind, name, emoji, app, createdBy, createdAt, archived }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        groupId = c.lenient(.groupId, "")
        kind = c.lenient(.kind, "space")
        name = c.lenient(.name, kind == "lounge" ? "Lounge" : "Space")
        emoji = c.lenient(.emoji, kind == "lounge" ? "🛋️" : "💬")
        app = c.optional(.app)
        createdBy = c.optional(.createdBy)
        createdAt = c.lenient(.createdAt, 0)
        archived = c.lenient(.archived, false)
    }
}

struct QuickAction: Hashable, Identifiable {
    var name: String
    var params: JSONValue
    var label: String
    var id: String { name + params.serialized() }
}

extension QuickAction: Decodable {
    enum CodingKeys: String, CodingKey { case name, params, label }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        params = c.lenient(.params, .object(JSONObject()))
        label = c.lenient(.label, name.replacingOccurrences(of: "_", with: " ").capitalized)
    }
}

struct Attention: Hashable, Identifiable {
    var groupId: String
    var spaceId: String
    var userId: String
    var text: String
    var due: Double?
    var actions: [QuickAction]
    /// For cards on Today (present on `GET /api/home` items).
    var spaceName: String?
    var spaceEmoji: String?
    var groupName: String?

    var id: String { "\(groupId)|\(spaceId)|\(userId)|\(text)" }
}

extension Attention: Decodable {
    enum CodingKeys: String, CodingKey { case groupId, spaceId, userId, text, due, actions, spaceName, spaceEmoji, groupName }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groupId = c.lenient(.groupId, "")
        spaceId = c.lenient(.spaceId, "")
        userId = c.lenient(.userId, "")
        text = c.lenient(.text, "")
        due = c.optional(.due)
        actions = c.lossyArray(.actions)
        spaceName = c.optional(.spaceName)
        spaceEmoji = c.optional(.spaceEmoji)
        groupName = c.optional(.groupName)
    }
}

struct SpaceState: Hashable {
    var state: JSONValue
    var version: Int
    var summary: String
    var attention: [Attention]
}

extension SpaceState: Decodable {
    enum CodingKeys: String, CodingKey { case state, version, summary, attention }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = c.lenient(.state, .null)
        version = c.lenient(.version, 0)
        summary = c.lenient(.summary, "")
        attention = c.lossyArray(.attention)
    }
}

// MARK: - Messages

enum MessageKind: String, Hashable {
    /// `agent`: posted by the group's agent (AGENT.md; `userId: null`, `agent: true`).
    case text, media, event, ai, agent
}

struct Media: Hashable {
    var url: String
    var type: String
    var mime: String
    var size: Int
    var width: Double?
    var height: Double?
    var durationMs: Double?

    var isVideo: Bool { type == "video" || mime.hasPrefix("video/") }
    var resolvedURL: URL? { URL(string: url) }

    var aspectRatio: CGFloat? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGFloat(width / height)
    }

    var json: JSONValue {
        var object = JSONObject()
        object["url"] = .string(url)
        object["type"] = .string(type)
        object["mime"] = .string(mime)
        object["size"] = .number(Double(size))
        if let width { object["width"] = .number(width) }
        if let height { object["height"] = .number(height) }
        if let durationMs { object["durationMs"] = .number(durationMs) }
        return .object(object)
    }
}

extension Media: Decodable {
    enum CodingKeys: String, CodingKey { case url, type, mime, size, width, height, durationMs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        mime = c.lenient(.mime, "application/octet-stream")
        type = c.lenient(.type, mime.hasPrefix("video/") ? "video" : "image")
        size = c.lenient(.size, 0)
        width = c.optional(.width)
        height = c.optional(.height)
        durationMs = c.optional(.durationMs)
    }
}

struct Message: Hashable, Identifiable {
    var id: String
    var spaceId: String
    var seq: Int
    var kind: MessageKind
    var userId: String?
    var text: String
    var media: Media?
    var createdAt: Double
    var sharedBy: String?
    /// Lounge event rows: the space they came from (tap to open).
    var ref: String? = nil
    /// AGENT.md: posted by the group's agent.
    var agent: Bool = false
    /// Emoji → who reacted (member ids, or "agent"), in the server's order.
    var reactions: [MessageReaction] = []
    var card: MessageCard? = nil
    var buttons: [MessageButton] = []

    var date: Date { Date(timeIntervalSince1970: createdAt / 1000) }
    var isAgent: Bool { kind == .agent || agent }

    /// AGENT.md: buttons are only active while the card is pending (or there's no card).
    var buttonsActive: Bool { card.map { $0.status == .pending } ?? true }

    func reaction(_ emoji: String) -> MessageReaction? { reactions.first { $0.emoji == emoji } }

    /// The message with `userId`'s `emoji` reaction toggled (optimistic update; the server's
    /// replacement message wins when it arrives).
    func togglingReaction(_ emoji: String, by userId: String) -> Message {
        var copy = self
        if let index = copy.reactions.firstIndex(where: { $0.emoji == emoji }) {
            if copy.reactions[index].userIds.contains(userId) {
                copy.reactions[index].userIds.removeAll { $0 == userId }
                if copy.reactions[index].userIds.isEmpty { copy.reactions.remove(at: index) }
            } else {
                copy.reactions[index].userIds.append(userId)
            }
        } else {
            copy.reactions.append(MessageReaction(emoji: emoji, userIds: [userId]))
        }
        return copy
    }
}

extension Message: Decodable {
    enum CodingKeys: String, CodingKey { case id, spaceId, seq, kind, userId, text, media, createdAt, sharedBy, ref, agent, reactions, card, buttons }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceId = c.lenient(.spaceId, "")
        seq = c.lenient(.seq, 0)
        media = c.optional(.media)
        agent = c.lenient(.agent, false)
        let rawKind: String = c.lenient(.kind, media == nil ? "text" : "media")
        let parsed = MessageKind(rawValue: rawKind) ?? .text
        // An agent post that arrives with a plain kind still renders as the agent.
        kind = agent && parsed == .text ? .agent : parsed
        userId = c.optional(.userId)
        text = c.lenient(.text, "")
        createdAt = c.lenient(.createdAt, Date().timeIntervalSince1970 * 1000)
        sharedBy = c.optional(.sharedBy)
        ref = c.optional(.ref)
        reactions = MessageReaction.list(from: c.lenient(.reactions, JSONValue.null))
        card = c.optional(.card)
        buttons = c.lossyArray(.buttons)
    }
}

/// One emoji's reactions. Decoded from `{ [emoji]: [ids] }` keeping the server's key order,
/// so pills don't jump around when the message is replaced.
struct MessageReaction: Hashable, Identifiable {
    var emoji: String
    var userIds: [String]

    var id: String { emoji }
    var count: Int { userIds.count }
    func includes(_ userId: String?) -> Bool { userId.map(userIds.contains) ?? false }

    static func list(from value: JSONValue) -> [MessageReaction] {
        guard let object = value.object else { return [] }
        return object.pairs.compactMap { pair in
            let ids = (pair.value.array ?? []).compactMap(\.string)
            return ids.isEmpty || pair.key.isEmpty ? nil : MessageReaction(emoji: pair.key, userIds: ids)
        }
    }
}

/// AGENT.md `card`: an approval, a computer session, a task, a result or an offer, shown
/// inside the agent's bubble.
struct MessageCard: Hashable {
    enum Kind: String { case approval, computer, task, result, offer, other }
    enum Status: String { case pending, approved, declined, expired, running, done, failed, other }

    var type: String
    var title: String
    var lines: [String]
    var rawStatus: String?
    var image: String?
    var site: String?
    var by: String?

    var kind: Kind { Kind(rawValue: type) ?? .other }
    var status: Status? { rawStatus.map { Status(rawValue: $0) ?? .other } }

    /// "Pending", "Approved by Ben", "Declined", "Running", "Done", "Failed"…
    /// `byName` turns the `by` member id into a name.
    func statusLabel(byName: (String) -> String) -> String? {
        guard let rawStatus, let status else { return nil }
        let who = by.flatMap { $0.isEmpty ? nil : byName($0) }
        switch status {
        case .pending: return "Pending"
        case .approved: return who.map { "Approved by \($0)" } ?? "Approved"
        case .declined: return who.map { "Declined by \($0)" } ?? "Declined"
        case .expired: return "Expired"
        case .running: return "Running"
        case .done: return "Done"
        case .failed: return "Failed"
        case .other: return rawStatus.prefix(1).uppercased() + rawStatus.dropFirst()
        }
    }
}

extension MessageCard: Decodable {
    enum CodingKeys: String, CodingKey { case type, title, lines, status, image, site, by }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.lenient(.type, "result")
        title = c.lenient(.title, "")
        lines = c.lossyArray(.lines)
        rawStatus = c.optional(.status).flatMap { (s: String) in s.isEmpty ? nil : s }
        image = c.optional(.image).flatMap { (s: String) in s.isEmpty ? nil : s }
        site = c.optional(.site).flatMap { (s: String) in s.isEmpty ? nil : s }
        by = c.optional(.by)
    }
}

struct MessageButton: Hashable, Identifiable {
    enum Style: String { case primary, `default`, danger }

    var id: String
    var label: String
    var style: Style
}

extension MessageButton: Decodable {
    enum CodingKeys: String, CodingKey { case id, label, style }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = c.lenient(.label, id.replacingOccurrences(of: "_", with: " ").capitalized)
        style = Style(rawValue: c.lenient(.style, "default")) ?? .default
    }
}

// MARK: - AI

struct WhisperAction: Hashable {
    var name: String
    var params: JSONValue
    var ok: Bool
    var error: String?
    /// The space the action ran in (whispers asked in the lounge can act in any space).
    var space: String?
}

extension WhisperAction: Decodable {
    enum CodingKeys: String, CodingKey { case name, params, ok, error, space }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(.name, "action")
        params = c.lenient(.params, .object(JSONObject()))
        ok = c.lenient(.ok, false)
        error = c.optional(.error)
        space = c.optional(.space)
    }
}

struct Whisper: Hashable, Identifiable {
    var id: String
    var spaceId: String
    var text: String
    var actions: [WhisperAction]
    var createdAt: Double
}

extension Whisper: Decodable {
    enum CodingKeys: String, CodingKey { case id, spaceId, text, actions, createdAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceId = c.lenient(.spaceId, "")
        text = c.lenient(.text, "")
        actions = c.lossyArray(.actions)
        createdAt = c.lenient(.createdAt, 0)
    }
}

struct Playtest: Hashable {
    var ok: Bool
    var moves: Int
    var errors: [String]
}

extension Playtest: Decodable {
    enum CodingKeys: String, CodingKey { case ok, moves, errors }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        errors = c.lossyArray(.errors)
        ok = c.lenient(.ok, errors.isEmpty)
        moves = c.lenient(.moves, 0)
    }
}

struct Draft: Hashable, Identifiable {
    var id: String
    var groupId: String
    var spaceId: String?
    var name: String
    var emoji: String
    var description: String
    var tools: [Tool]
    var playtest: Playtest
    var previewUrl: String
    var createdAt: Double
}

extension Draft: Decodable {
    enum CodingKeys: String, CodingKey { case id, groupId, spaceId, name, emoji, description, tools, playtest, previewUrl, createdAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        groupId = c.lenient(.groupId, "")
        spaceId = c.optional(.spaceId)
        name = c.lenient(.name, "New space")
        emoji = c.lenient(.emoji, "✨")
        description = c.lenient(.description, "")
        tools = c.lossyArray(.tools)
        playtest = c.lenient(.playtest, Playtest(ok: true, moves: 0, errors: []))
        previewUrl = c.lenient(.previewUrl, "")
        createdAt = c.lenient(.createdAt, 0)
    }
}

struct UploadedMedia: Hashable {
    var url: String
    var type: String
    var mime: String
    var size: Int
}

extension UploadedMedia: Decodable {
    enum CodingKeys: String, CodingKey { case url, type, mime, size }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        mime = c.lenient(.mime, "application/octet-stream")
        type = c.lenient(.type, mime.hasPrefix("video/") ? "video" : "image")
        size = c.lenient(.size, 0)
    }
}

// MARK: - The group agent (AGENT.md)

enum AgentMode: String, CaseIterable, Identifiable {
    case off, quiet, helpful
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// One-line explanation for the settings screen.
    var blurb: String {
        switch self {
        case .off: return "No agent in this group."
        case .quiet: return "Only answers when someone @mentions it or asks privately."
        case .helpful: return "Also adds the odd emoji reaction and, rarely, offers to help."
        }
    }
}

/// What the agent is doing right now, shown where the typing line goes.
struct AgentBusy: Hashable {
    var spaceId: String
    var text: String
}

extension AgentBusy: Decodable {
    enum CodingKeys: String, CodingKey { case spaceId, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spaceId = c.lenient(.spaceId, "")
        text = c.lenient(.text, "working…")
    }
}

/// Snapshot `agent` and the `{t:"agent"}` event.
struct AgentInfo: Hashable {
    var name: String
    var emoji: String
    var rawMode: String
    var busy: AgentBusy?

    var mode: AgentMode { AgentMode(rawValue: rawMode) ?? .helpful }
    var isOn: Bool { mode != .off }

    /// "Shout is browsing moorepark…" for the space the agent is busy in.
    func busyText(in spaceId: String) -> String? {
        guard let busy, busy.spaceId == spaceId else { return nil }
        let text = busy.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "\(name) is working…" }
        if text.lowercased().hasPrefix(name.lowercased() + " ") { return text }
        return "\(name) is \(text)"
    }

    /// "✦ Shout is browsing moorepark…" — shown where the typing line goes.
    func busyLine(in spaceId: String) -> String? { busyText(in: spaceId).map { "✦ " + $0 } }
}

extension AgentInfo: Decodable {
    enum CodingKeys: String, CodingKey { case name, emoji, mode, busy }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(.name, "Shout")
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = "Shout" }
        emoji = c.lenient(.emoji, "✦")
        rawMode = c.lenient(.mode, "helpful")
        busy = c.optional(.busy)
    }
}

/// `GET/PATCH /api/groups/:gid/agent`.
struct AgentSettings: Hashable {
    var name: String
    var emoji: String
    var rawMode: String
    var allowedHosts: [String]
    var memory: [String]
    /// False when the server has no AI set up (the agent can't run yet). Optional on the wire.
    var available: Bool = true

    var mode: AgentMode { AgentMode(rawValue: rawMode) ?? .helpful }
}

extension AgentSettings: Decodable {
    enum CodingKeys: String, CodingKey { case name, emoji, mode, allowedHosts, memory, available }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(.name, "Shout")
        emoji = c.lenient(.emoji, "✦")
        rawMode = c.lenient(.mode, "helpful")
        allowedHosts = c.lossyArray(.allowedHosts)
        memory = c.lossyArray(.memory)
        available = c.lenient(.available, true)
    }
}

extension AgentSettings {
    /// "https://www.MoorePark.example/book" → "www.moorepark.example". Nil when it isn't a host.
    static func normalizedHost(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if let cut = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        if let colon = text.firstIndex(of: ":") { text = String(text[..<colon]) }
        while text.hasSuffix(".") { text.removeLast() }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard text.contains("."), !text.hasPrefix("."), !text.hasPrefix("-"), !text.contains(".."),
              text.allSatisfy({ allowed.contains($0) }) else { return nil }
        return text
    }
}

/// A vault entry. Values are write-only: no client ever receives one.
struct VaultSecret: Hashable, Identifiable {
    var name: String
    var description: String
    var createdBy: String?
    var createdAt: Double

    var id: String { name }

    /// Secret names are `a-z0-9_`: "Moore Park member #" → "moore_park_member".
    static func normalizedName(_ input: String) -> String {
        var result = ""
        var lastUnderscore = false
        for scalar in input.lowercased().unicodeScalars {
            let isAllowed = ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            if isAllowed {
                result.unicodeScalars.append(scalar)
                lastUnderscore = false
            } else if !lastUnderscore, !result.isEmpty {
                result.append("_")
                lastUnderscore = true
            }
        }
        while result.hasSuffix("_") { result.removeLast() }
        return result
    }
}

extension VaultSecret: Decodable {
    enum CodingKeys: String, CodingKey { case name, description, createdBy, createdAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        description = c.lenient(.description, "")
        createdBy = c.optional(.createdBy)
        createdAt = c.lenient(.createdAt, 0)
    }
}

struct TaskSchedule: Hashable {
    var every: String
    var weekday: Int?
    var hour: Int?
    var minute: Int?
    var at: Double?

    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// "Every Saturday at 7:05", "Every day at 9:00", "Every hour at :15", "Once".
    var label: String {
        let clock: String? = hour.map { String(format: "%d:%02d", $0, minute ?? 0) }
        switch every {
        case "hour": return minute.map { String(format: "Every hour at :%02d", $0) } ?? "Every hour"
        case "day": return clock.map { "Every day at \($0)" } ?? "Every day"
        case "week":
            let day = weekday.flatMap { (0..<7).contains($0) ? Self.weekdays[$0] : nil } ?? "week"
            return clock.map { "Every \(day) at \($0)" } ?? "Every \(day)"
        case "once": return "Once"
        default: return every.isEmpty ? "Scheduled" : "Every \(every)"
        }
    }
}

extension TaskSchedule: Decodable {
    enum CodingKeys: String, CodingKey { case every, weekday, hour, minute, at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        every = c.lenient(.every, "once")
        weekday = c.optional(.weekday)
        hour = c.optional(.hour)
        minute = c.optional(.minute)
        at = c.optional(.at)
    }
}

/// A scheduled agent task (`GET …/agent/tasks`).
struct AgentTask: Hashable, Identifiable {
    var id: String
    var spaceId: String
    var prompt: String
    var schedule: TaskSchedule
    var next: Double?
    var lastRun: Double?
    var createdBy: String?
}

extension AgentTask: Decodable {
    enum CodingKeys: String, CodingKey { case id, spaceId, prompt, schedule, next, lastRun, createdBy }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceId = c.lenient(.spaceId, "")
        prompt = c.lenient(.prompt, "")
        schedule = c.lenient(.schedule, TaskSchedule(every: "once"))
        next = c.optional(.next)
        lastRun = c.optional(.lastRun)
        createdBy = c.optional(.createdBy)
    }
}

struct AgentStep: Hashable {
    var tool: String
    var detail: String
    var ok: Bool
}

extension AgentStep: Decodable {
    enum CodingKeys: String, CodingKey { case tool, detail, ok }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = c.lenient(.tool, "step")
        detail = c.lenient(.detail, "")
        ok = c.lenient(.ok, true)
    }
}

/// One agent turn in the activity log (`GET …/agent/activity`, newest first).
struct AgentRun: Hashable, Identifiable {
    var id: String
    var at: Double
    var spaceId: String?
    var trigger: String
    var by: String?
    var summary: String
    var steps: [AgentStep]
}

extension AgentRun: Decodable {
    enum CodingKeys: String, CodingKey { case id, at, spaceId, trigger, by, summary, steps }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = c.lenient(.at, 0)
        id = c.lenient(.id, "run-\(Int(at))")
        spaceId = c.optional(.spaceId)
        trigger = c.lenient(.trigger, "")
        by = c.optional(.by)
        summary = c.lenient(.summary, "")
        steps = c.lossyArray(.steps)
    }
}

/// `GET …/spaces/:sid/source`: the app's code, for transparency.
struct AppSource: Hashable {
    var logic: String
    var html: String
    var version: Int?
}

extension AppSource: Decodable {
    enum CodingKeys: String, CodingKey { case logic, html, version }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logic = c.lenient(.logic, "")
        html = c.lenient(.html, "")
        version = c.optional(.version)
    }
}

// MARK: - Live snapshot

struct Snapshot: Hashable {
    var group: ShoutGroup
    var me: User?
    var members: [Member]
    var online: [String]
    var spaces: [Space]
    var states: [String: SpaceState]
    var messages: [String: [Message]]
    var reads: [String: Int]
    /// AGENT.md: the group's agent (absent on older servers).
    var agent: AgentInfo? = nil
}

extension Snapshot: Decodable {
    enum CodingKeys: String, CodingKey { case group, me, members, online, spaces, states, messages, reads, agent }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        group = try c.decode(ShoutGroup.self, forKey: .group)
        me = c.optional(.me)
        members = c.lossyArray(.members)
        online = c.lenient(.online, [])
        spaces = c.lossyArray(.spaces)
        states = c.lenient(.states, [:])
        let raw: [String: LossyArray<Message>] = c.lenient(.messages, [:])
        messages = raw.mapValues(\.elements)
        reads = c.lenient(.reads, [:])
        agent = c.optional(.agent)
    }
}
