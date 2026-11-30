import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Server → client frames (docs/PROTOCOL.md, "WebSocket").
enum ServerEvent {
    case snapshot(Snapshot)
    case ack(clientId: String, ok: Bool, result: JSONValue, error: String?)
    case message(Message)
    case state(spaceId: String, state: SpaceState, by: String?, action: String?)
    case space(Space)
    case members([Member])
    case presence([String])
    case typing(spaceId: String, userId: String)
    case group(ShoutGroup)
    /// AGENT.md: name/mode changed or busy status changed.
    case agent(AgentInfo?)
    case pong
    case unknown(String)

    init(json: JSONValue) throws {
        let type = json["t"].string ?? ""
        switch type {
        case "snapshot":
            self = .snapshot(try json.decode(Snapshot.self))
        case "ack":
            self = .ack(clientId: json["clientId"].string ?? "", ok: json["ok"].bool ?? false,
                        result: json["result"], error: json["error"].string)
        case "message":
            self = .message(try json["message"].decode(Message.self))
        case "state":
            self = .state(spaceId: json["spaceId"].string ?? "", state: try json["state"].decode(SpaceState.self),
                          by: json["by"].string, action: json["action"].string)
        case "space":
            self = .space(try json["space"].decode(Space.self))
        case "members":
            let members: LossyArray<Member> = try json["members"].decode()
            self = .members(members.elements)
        case "presence":
            self = .presence(json["online"].array?.compactMap(\.string) ?? [])
        case "typing":
            self = .typing(spaceId: json["spaceId"].string ?? "", userId: json["userId"].string ?? "")
        case "group":
            self = .group(try json["group"].decode(ShoutGroup.self))
        case "agent":
            self = .agent(try? json["agent"].decode(AgentInfo.self))
        case "pong":
            self = .pong
        default:
            self = .unknown(type)
        }
    }
}

/// One live connection to `GET /ws?group=&token=`.
///
/// Reconnects with exponential backoff (1 s → 30 s), pings every 25 s, and correlates
/// requests with `ack`s by `clientId`. Owners get a fresh `.snapshot` after every reconnect.
@MainActor
final class LiveSocket {
    enum Status: Equatable {
        case idle
        case connecting
        case open
        case waiting(retryIn: TimeInterval)
    }

    var onEvent: ((ServerEvent) -> Void)?
    var onStatus: ((Status) -> Void)?
    private(set) var status: Status = .idle {
        didSet { if oldValue != status { onStatus?(status) } }
    }

    private let makeURL: @MainActor () -> URL?
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var generation = 0
    private var wanted = false
    private var backoff: TimeInterval = 1
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<JSONValue, Error>] = [:]

    static let pingInterval: TimeInterval = 25
    static let maxBackoff: TimeInterval = 30

    init(makeURL: @escaping @MainActor () -> URL?) {
        self.makeURL = makeURL
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        session = URLSession(configuration: config)
    }

    var isOpen: Bool { status == .open }

    func start() {
        wanted = true
        if task == nil, reconnectTask == nil { connect() }
    }

    func stop() {
        wanted = false
        reconnectTask?.cancel()
        reconnectTask = nil
        teardown(reason: APIError.notConnected)
        status = .idle
    }

    /// Reconnect right away (e.g. app came to the foreground), skipping any backoff wait.
    func reconnectNow() {
        guard wanted else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        if task == nil { backoff = 1; connect() }
    }

    // MARK: Sending

    /// Fire-and-forget frame (read, typing, ping).
    func send(_ payload: JSONValue) {
        guard let task else { return }
        task.send(.string(payload.serialized())) { _ in }
    }

    /// Sends a frame with a fresh `clientId` and waits for its `ack`. Returns `ack.result`.
    func request(_ payload: JSONValue, timeout: TimeInterval = 30) async throws -> JSONValue {
        guard isOpen, let task else { throw APIError.notConnected }
        let clientId = "c" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        var object = payload.object ?? JSONObject()
        object["clientId"] = .string(clientId)
        let text = JSONValue.object(object).serialized()
        return try await withCheckedThrowingContinuation { continuation in
            pending[clientId] = continuation
            task.send(.string(text)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.resolve(clientId, with: .failure(error)) }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self?.resolve(clientId, with: .failure(APIError.timedOut))
            }
        }
    }

    private func resolve(_ clientId: String, with result: Result<JSONValue, Error>) {
        guard let continuation = pending.removeValue(forKey: clientId) else { return }
        continuation.resume(with: result)
    }

    // MARK: Lifecycle

    private func connect() {
        guard wanted else { return }
        guard let url = makeURL() else { status = .idle; return }
        generation += 1
        let current = generation
        let task = session.webSocketTask(with: url)
        // Snapshots carry up to 40 messages per space plus every app's state.
        task.maximumMessageSize = 16 * 1024 * 1024
        self.task = task
        status = .connecting
        task.resume()
        receive(on: task, generation: current)
        startPinging(generation: current)
    }

    private func receive(on task: URLSessionWebSocketTask, generation: Int) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                switch result {
                case .success(let message):
                    self.handle(message)
                    self.receive(on: task, generation: generation)
                case .failure:
                    self.connectionLost()
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        guard let json = try? JSONParser.parse(data), let event = try? ServerEvent(json: json) else { return }
        switch event {
        case .snapshot:
            status = .open
            backoff = 1
            onEvent?(event)
        case .ack(let clientId, let ok, let result, let error):
            if ok {
                resolve(clientId, with: .success(result))
            } else {
                resolve(clientId, with: .failure(APIError.server(status: 400, message: error ?? "That didn't work.")))
            }
        case .pong, .unknown:
            break
        default:
            onEvent?(event)
        }
    }

    private func startPinging(generation: Int) {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.pingInterval * 1_000_000_000))
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                self.send(["t": "ping"])
            }
        }
    }

    private func connectionLost() {
        teardown(reason: APIError.notConnected)
        guard wanted else { status = .idle; return }
        let delay = backoff
        backoff = min(backoff * 2, Self.maxBackoff)
        status = .waiting(retryIn: delay)
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            self.connect()
        }
    }

    private func teardown(reason: Error) {
        generation += 1
        pingTask?.cancel()
        pingTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values { continuation.resume(throwing: reason) }
    }
}
