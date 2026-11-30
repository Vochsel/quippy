import Foundation

/// The server base URL (Settings → Server). Stored in UserDefaults.
enum ServerConfig {
    static let defaultBaseURL = "http://localhost:8787"
    private static let key = "shout.baseURL"

    static var stored: String {
        get { UserDefaults.standard.string(forKey: key).flatMap(normalize) ?? defaultBaseURL }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// "192.168.1.20:8787/" → "http://192.168.1.20:8787". Returns nil for junk.
    static func normalize(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        return text
    }

    /// `<BASE>/j/<CODE>` — the invite link from PROTOCOL.md.
    static func inviteLink(base: String, code: String) -> String { "\(base)/j/\(code)" }

    /// ws(s)://host/ws?group=…&token=…
    static func socketURL(base: String, groupId: String, token: String) -> URL? {
        guard var components = URLComponents(string: base + "/ws") else { return nil }
        components.scheme = components.scheme?.lowercased() == "https" ? "wss" : "ws"
        components.queryItems = [URLQueryItem(name: "group", value: groupId), URLQueryItem(name: "token", value: token)]
        return components.url
    }

    /// Resolve a possibly-relative URL the server returned (e.g. a preview or view URL).
    static func resolve(_ string: String, base: String) -> URL? {
        if let url = URL(string: string), url.scheme != nil { return url }
        let path = string.hasPrefix("/") ? string : "/" + string
        return URL(string: base + path)
    }
}
