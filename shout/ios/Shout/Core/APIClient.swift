import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum APIError: LocalizedError {
    /// Non-2xx with the server's `{error}` message.
    case server(status: Int, message: String)
    case unauthorized(String)
    case unreachable(String)
    case badResponse(String)
    case notConnected
    case timedOut

    var errorDescription: String? {
        switch self {
        case .server(_, let message): return message
        case .unauthorized(let message): return message
        case .unreachable(let message): return message
        case .badResponse(let message): return message
        case .notConnected: return "Reconnecting… try again in a moment."
        case .timedOut: return "That took too long. Try again."
        }
    }

    var isUnauthorized: Bool {
        if case .unauthorized = self { return true }
        return false
    }
}

extension Error {
    /// A message suitable for showing a person.
    var userMessage: String {
        if let api = self as? APIError { return api.errorDescription ?? "Something went wrong." }
        if let local = self as? LocalizedError, let description = local.errorDescription { return description }
        return (self as NSError).localizedDescription
    }
}

/// Where an upload's bytes come from.
enum UploadSource {
    case data(Data)
    case file(URL)

    var byteCount: Int {
        switch self {
        case .data(let data): return data.count
        case .file(let url):
            return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
        }
    }
}

/// REST client for docs/PROTOCOL.md. Cheap value type: build one per call site from the
/// current base URL and token (`AppModel.api`).
struct APIClient {
    let baseURL: String
    let token: String?

    /// `POST …/drafts` waits for the model and the bot playtest (1–5 minutes; PROTOCOL.md asks for ≥ 330 s).
    static let draftTimeout: TimeInterval = 360

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        // AI draft builds take 2–4 minutes; per-request timeouts below keep everything else snappy.
        config.timeoutIntervalForRequest = APIClient.draftTimeout
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        return URLSession(configuration: config)
    }()

    func url(_ path: String, query: [String: String] = [:]) throws -> URL {
        guard var components = URLComponents(string: baseURL + path) else {
            throw APIError.badResponse("The server address looks wrong: \(baseURL)")
        }
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw APIError.badResponse("The server address looks wrong: \(baseURL)") }
        return url
    }

    private func makeRequest(_ method: String, _ path: String, query: [String: String], timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Performs a JSON request and returns the parsed body (order-preserving).
    @discardableResult
    func request(_ method: String, _ path: String, query: [String: String] = [:], body: JSONValue? = nil,
                 timeout: TimeInterval = 30) async throws -> JSONValue {
        var request = try makeRequest(method, path, query: query, timeout: timeout)
        if let body {
            request.httpBody = body.data()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await perform { try await Self.session.data(for: request) }
        return try handle(data: data, response: response)
    }

    func get(_ path: String, query: [String: String] = [:], timeout: TimeInterval = 30) async throws -> JSONValue {
        try await request("GET", path, query: query, timeout: timeout)
    }

    @discardableResult
    func post(_ path: String, _ body: JSONValue = [:], query: [String: String] = [:], timeout: TimeInterval = 30) async throws -> JSONValue {
        try await request("POST", path, query: query, body: body, timeout: timeout)
    }

    @discardableResult
    func patch(_ path: String, _ body: JSONValue) async throws -> JSONValue {
        try await request("PATCH", path, body: body)
    }

    @discardableResult
    func delete(_ path: String) async throws -> JSONValue {
        try await request("DELETE", path)
    }

    /// A path segment from user-chosen text (secret names, ids).
    static func segment(_ text: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private func perform<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw APIError.timedOut
            case .notConnectedToInternet: throw APIError.unreachable("You're offline.")
            case .appTransportSecurityRequiresSecureConnection:
                throw APIError.unreachable("iOS blocks plain http:// to \(baseURL). Use https, a local address, or an IP.")
            default: throw APIError.unreachable("Can't reach the server at \(baseURL).")
            }
        }
    }

    private func handle(data: Data, response: URLResponse) throws -> JSONValue {
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse("No response from the server.") }
        let json: JSONValue = data.isEmpty ? .null : ((try? JSONParser.parse(data)) ?? .null)
        guard (200..<300).contains(http.statusCode) else {
            let message = json["error"].string ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized
            if http.statusCode == 401 { throw APIError.unauthorized(message) }
            throw APIError.server(status: http.statusCode, message: message)
        }
        if json.isNull, !data.isEmpty { throw APIError.badResponse("The server sent something unexpected.") }
        return json
    }

    // MARK: Upload

    /// `POST /api/media?group=` with raw bytes. Progress is 0…1 on the main actor.
    func upload(groupId: String, source: UploadSource, mime: String,
                progress: (@MainActor @Sendable (Double) -> Void)? = nil) async throws -> UploadedMedia {
        var request = try makeRequest("POST", "/api/media", query: ["group": groupId], timeout: 300)
        request.setValue(mime, forHTTPHeaderField: "Content-Type")
        let delegate = UploadProgressDelegate(progress: progress)
        let (data, response): (Data, URLResponse) = try await perform {
            switch source {
            case .data(let body):
                return try await Self.session.upload(for: request, from: body, delegate: delegate)
            case .file(let fileURL):
                return try await Self.session.upload(for: request, fromFile: fileURL, delegate: delegate)
            }
        }
        return try handle(data: data, response: response).decode(UploadedMedia.self)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    let progress: (@MainActor @Sendable (Double) -> Void)?
    init(progress: (@MainActor @Sendable (Double) -> Void)?) { self.progress = progress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let progress, totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in progress(fraction) }
    }
}

// MARK: - Endpoints

extension APIClient {
    func register(name: String) async throws -> (token: String, user: User) {
        let json = try await post("/api/auth/register", ["name": .string(name)])
        guard let token = json["token"].string else { throw APIError.badResponse("The server didn't send a token.") }
        return (token, try json["user"].decode(User.self))
    }

    func me() async throws -> (user: User, groups: [GroupSummary]) {
        let json = try await get("/api/me")
        let groups: LossyArray<GroupSummary> = (try? json["groups"].decode()) ?? LossyArray(elements: [])
        return (try json["user"].decode(User.self), groups.elements)
    }

    func updateMe(name: String? = nil, avatarUrl: String? = nil) async throws -> User {
        var body = JSONObject()
        if let name { body["name"] = .string(name) }
        if let avatarUrl { body["avatarUrl"] = .string(avatarUrl) }
        return try await patch("/api/me", .object(body))["user"].decode(User.self)
    }

    func registerDevice(token: String, sandbox: Bool) async throws {
        try await post("/api/me/devices", ["platform": "ios", "token": .string(token), "env": sandbox ? "sandbox" : "production"])
    }

    func home() async throws -> (attention: [Attention], groups: [GroupSummary]) {
        let json = try await get("/api/home")
        let attention: LossyArray<Attention> = (try? json["attention"].decode()) ?? LossyArray(elements: [])
        let groups: LossyArray<GroupSummary> = (try? json["groups"].decode()) ?? LossyArray(elements: [])
        return (attention.elements, groups.elements)
    }

    func createGroup(name: String, emoji: String?, starters: [String]) async throws -> GroupSummary {
        var body = JSONObject()
        body["name"] = .string(name)
        if let emoji, !emoji.isEmpty { body["emoji"] = .string(emoji) }
        body["starters"] = .array(starters.map(JSONValue.string))
        return try await post("/api/groups", .object(body))["group"].decode(GroupSummary.self)
    }

    func joinGroup(code: String) async throws -> GroupSummary {
        try await post("/api/groups/join", ["code": .string(code)])["group"].decode(GroupSummary.self)
    }

    func leaveGroup(groupId: String) async throws {
        try await post("/api/groups/\(groupId)/leave")
    }

    func snapshot(groupId: String) async throws -> Snapshot {
        try await get("/api/groups/\(groupId)").decode(Snapshot.self)
    }

    func updateGroup(groupId: String, name: String? = nil, emoji: String? = nil, tz: String? = nil) async throws -> ShoutGroup {
        var body = JSONObject()
        if let name { body["name"] = .string(name) }
        if let emoji { body["emoji"] = .string(emoji) }
        if let tz { body["tz"] = .string(tz) }
        return try await patch("/api/groups/\(groupId)", .object(body))["group"].decode(ShoutGroup.self)
    }

    func createSpace(groupId: String, name: String? = nil, emoji: String? = nil, appId: String? = nil) async throws -> Space {
        var body = JSONObject()
        if let name, !name.isEmpty { body["name"] = .string(name) }
        if let emoji, !emoji.isEmpty { body["emoji"] = .string(emoji) }
        if let appId { body["appId"] = .string(appId) }
        return try await post("/api/groups/\(groupId)/spaces", .object(body))["space"].decode(Space.self)
    }

    func updateSpace(groupId: String, spaceId: String, name: String? = nil, emoji: String? = nil, archived: Bool? = nil) async throws -> Space {
        var body = JSONObject()
        if let name { body["name"] = .string(name) }
        if let emoji { body["emoji"] = .string(emoji) }
        if let archived { body["archived"] = .bool(archived) }
        return try await patch("/api/groups/\(groupId)/spaces/\(spaceId)", .object(body))["space"].decode(Space.self)
    }

    func messages(groupId: String, spaceId: String, before: Int?, limit: Int = 50) async throws -> (messages: [Message], hasMore: Bool) {
        var query = ["limit": String(limit)]
        if let before { query["before"] = String(before) }
        let json = try await get("/api/groups/\(groupId)/spaces/\(spaceId)/messages", query: query)
        return Self.parseHistory(json)
    }

    static func parseHistory(_ json: JSONValue) -> (messages: [Message], hasMore: Bool) {
        let messages: LossyArray<Message> = (try? json["messages"].decode()) ?? LossyArray(elements: [])
        return (messages.elements, json["hasMore"].bool ?? !messages.elements.isEmpty)
    }

    func sendMessage(groupId: String, spaceId: String, text: String, media: Media?) async throws -> Message {
        var body = JSONObject()
        body["text"] = .string(text)
        if let media { body["media"] = media.json }
        return try await post("/api/groups/\(groupId)/spaces/\(spaceId)/messages", .object(body))["message"].decode(Message.self)
    }

    func tools(groupId: String, spaceId: String) async throws -> (tools: [Tool], state: SpaceState?) {
        let json = try await get("/api/groups/\(groupId)/spaces/\(spaceId)/tools")
        let tools: LossyArray<Tool> = (try? json["tools"].decode()) ?? LossyArray(elements: [])
        return (tools.elements, try? json["state"].decode(SpaceState.self))
    }

    func act(groupId: String, spaceId: String, action: String, params: JSONValue) async throws -> SpaceState {
        let body: JSONValue = ["action": .string(action), "params": params.isNull ? [:] : params]
        return try await post("/api/groups/\(groupId)/spaces/\(spaceId)/act", body)["state"].decode(SpaceState.self)
    }

    func ask(groupId: String, spaceId: String, text: String) async throws -> Whisper {
        try await post("/api/groups/\(groupId)/spaces/\(spaceId)/ask", ["text": .string(text)], timeout: 150)["whisper"].decode(Whisper.self)
    }

    /// REST twin of the socket's `share`.
    func share(groupId: String, spaceId: String, whisperId: String) async throws -> Message? {
        let json = try await post("/api/groups/\(groupId)/spaces/\(spaceId)/share", ["whisperId": .string(whisperId)])
        return try? json["message"].decode(Message.self)
    }

    /// No pushes from this space for me.
    func setMuted(groupId: String, spaceId: String, muted: Bool) async throws {
        try await post("/api/groups/\(groupId)/spaces/\(spaceId)/mute", ["muted": .bool(muted)])
    }

    /// Stop pushes to this device (sign-out / notifications off).
    func removeDevice(token: String) async throws {
        let escaped = token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token
        try await request("DELETE", "/api/me/devices/\(escaped)")
    }

    func viewURL(groupId: String, spaceId: String, theme: String, inset: Int) async throws -> (url: URL, expiresAt: Double?) {
        let json = try await post("/api/groups/\(groupId)/spaces/\(spaceId)/view", ["theme": .string(theme), "inset": .number(Double(inset))])
        guard let string = json["url"].string, let url = ServerConfig.resolve(string, base: baseURL) else {
            throw APIError.badResponse("The server didn't send a page URL.")
        }
        return (url, json["expiresAt"].double)
    }

    /// `GET /api/apps`: the templates (Golf and Weekly video are templates, AGENT.md).
    func apps() async throws -> [AppRef] {
        let json = try await get("/api/apps")
        let key = json["apps"].isNull ? "templates" : "apps"
        let apps: LossyArray<AppRef> = (try? json[key].decode()) ?? LossyArray(elements: [])
        return apps.elements
    }

    /// Slow (1–5 minutes): the model writes the app, then bots playtest it.
    /// `theme`/`inset` shape the returned `previewUrl` (the server accepts them alongside the prompt).
    /// `templateId` (AGENT.md) remixes a template into a new space.
    func createDraft(groupId: String, prompt: String, spaceId: String?, templateId: String? = nil,
                     theme: String = "light", inset: Int = 0) async throws -> Draft {
        var body = JSONObject()
        body["prompt"] = .string(prompt)
        if let spaceId { body["spaceId"] = .string(spaceId) }
        if let templateId { body["templateId"] = .string(templateId) }
        body["theme"] = .string(theme)
        body["inset"] = .number(Double(inset))
        return try await post("/api/groups/\(groupId)/drafts", .object(body), timeout: Self.draftTimeout)["draft"].decode(Draft.self)
    }

    func publishDraft(groupId: String, draftId: String, spaceId: String?, name: String?, emoji: String?) async throws -> Space {
        var body = JSONObject()
        if let spaceId { body["spaceId"] = .string(spaceId) }
        if let name, !name.isEmpty { body["name"] = .string(name) }
        if let emoji, !emoji.isEmpty { body["emoji"] = .string(emoji) }
        return try await post("/api/groups/\(groupId)/drafts/\(draftId)/publish", .object(body), timeout: 60)["space"].decode(Space.self)
    }

    // MARK: Agent (AGENT.md)

    private func messagePath(_ groupId: String, _ spaceId: String, _ messageId: String) -> String {
        "/api/groups/\(groupId)/spaces/\(spaceId)/messages/\(Self.segment(messageId))"
    }

    /// Toggles my `emoji` reaction (REST twin of the socket's `react`).
    func react(groupId: String, spaceId: String, messageId: String, emoji: String) async throws -> Message? {
        let json = try await post(messagePath(groupId, spaceId, messageId) + "/react", ["emoji": .string(emoji)])
        return try? json["message"].decode(Message.self)
    }

    /// Presses a card button: approve / decline / an offer (REST twin of the socket's `press`).
    func press(groupId: String, spaceId: String, messageId: String, buttonId: String) async throws -> Message? {
        let json = try await post(messagePath(groupId, spaceId, messageId) + "/press", ["buttonId": .string(buttonId)], timeout: 60)
        return try? json["message"].decode(Message.self)
    }

    func agentSettings(groupId: String) async throws -> AgentSettings {
        try await get("/api/groups/\(groupId)/agent")["agent"].decode(AgentSettings.self)
    }

    /// `PATCH /api/groups/:gid/agent` with only the fields that change.
    func updateAgent(groupId: String, name: String? = nil, emoji: String? = nil, mode: AgentMode? = nil,
                     allowedHosts: [String]? = nil) async throws -> AgentSettings? {
        var body = JSONObject()
        if let name { body["name"] = .string(name) }
        if let emoji { body["emoji"] = .string(emoji) }
        if let mode { body["mode"] = .string(mode.rawValue) }
        if let allowedHosts { body["allowedHosts"] = .array(allowedHosts.map(JSONValue.string)) }
        let json = try await patch("/api/groups/\(groupId)/agent", .object(body))
        return try? json["agent"].decode(AgentSettings.self)
    }

    /// Names and descriptions only; values never leave the server.
    func secrets(groupId: String) async throws -> [VaultSecret] {
        let json = try await get("/api/groups/\(groupId)/secrets")
        let secrets: LossyArray<VaultSecret> = (try? json["secrets"].decode()) ?? LossyArray(elements: [])
        return secrets.elements
    }

    func addSecret(groupId: String, name: String, value: String, description: String?) async throws {
        var body = JSONObject()
        body["name"] = .string(name)
        body["value"] = .string(value)
        if let description, !description.isEmpty { body["description"] = .string(description) }
        try await post("/api/groups/\(groupId)/secrets", .object(body))
    }

    func deleteSecret(groupId: String, name: String) async throws {
        try await delete("/api/groups/\(groupId)/secrets/\(Self.segment(name))")
    }

    func agentTasks(groupId: String) async throws -> [AgentTask] {
        let json = try await get("/api/groups/\(groupId)/agent/tasks")
        let tasks: LossyArray<AgentTask> = (try? json["tasks"].decode()) ?? LossyArray(elements: [])
        return tasks.elements
    }

    func cancelTask(groupId: String, taskId: String) async throws {
        try await delete("/api/groups/\(groupId)/agent/tasks/\(Self.segment(taskId))")
    }

    /// Recent agent runs, newest first.
    func agentActivity(groupId: String) async throws -> [AgentRun] {
        let json = try await get("/api/groups/\(groupId)/agent/activity")
        let runs: LossyArray<AgentRun> = (try? json["activity"].decode()) ?? LossyArray(elements: [])
        return runs.elements
    }

    func spaceSource(groupId: String, spaceId: String) async throws -> AppSource {
        try await get("/api/groups/\(groupId)/spaces/\(spaceId)/source").decode(AppSource.self)
    }

    /// Any HTTP answer at all means the address is a server we can talk to.
    func ping() async throws {
        do {
            _ = try await get("/api/apps", timeout: 8)
        } catch let error as APIError {
            switch error {
            case .server, .unauthorized: return
            default: throw error
            }
        }
    }
}

extension LossyArray {
    init(elements: [Element]) { self.elements = elements }
}
