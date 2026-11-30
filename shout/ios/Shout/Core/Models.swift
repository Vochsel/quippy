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
    case text, media, event, ai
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

    var date: Date { Date(timeIntervalSince1970: createdAt / 1000) }
}

extension Message: Decodable {
    enum CodingKeys: String, CodingKey { case id, spaceId, seq, kind, userId, text, media, createdAt, sharedBy, ref }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceId = c.lenient(.spaceId, "")
        seq = c.lenient(.seq, 0)
        media = c.optional(.media)
        let rawKind: String = c.lenient(.kind, media == nil ? "text" : "media")
        kind = MessageKind(rawValue: rawKind) ?? .text
        userId = c.optional(.userId)
        text = c.lenient(.text, "")
        createdAt = c.lenient(.createdAt, Date().timeIntervalSince1970 * 1000)
        sharedBy = c.optional(.sharedBy)
        ref = c.optional(.ref)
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
}

extension Snapshot: Decodable {
    enum CodingKeys: String, CodingKey { case group, me, members, online, spaces, states, messages, reads }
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
    }
}
