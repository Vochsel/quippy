import Foundation

/// Links Shout understands:
/// - `shout://join/<CODE>`
/// - `shout://space/<gid>/<sid>`
/// - `https://<host>/j/<CODE>` (universal link, once associated domains are set up)
enum DeepLink: Equatable {
    case join(code: String)
    case space(groupId: String, spaceId: String)
    case group(groupId: String)

    init?(url: URL) {
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.scheme?.lowercased() {
        case "shout":
            switch url.host?.lowercased() {
            case "join":
                guard let code = parts.first.flatMap(Self.cleanCode) else { return nil }
                self = .join(code: code)
            case "space":
                guard parts.count >= 2 else { return nil }
                self = .space(groupId: parts[0], spaceId: parts[1])
            case "group":
                guard let gid = parts.first else { return nil }
                self = .group(groupId: gid)
            default:
                return nil
            }
        case "http", "https":
            guard parts.count >= 2, parts[0] == "j", let code = Self.cleanCode(parts[1]) else { return nil }
            self = .join(code: code)
        default:
            return nil
        }
    }

    /// Invite codes are 6 characters, letters and digits, case-insensitive.
    static func cleanCode(_ raw: String) -> String? {
        let code = raw.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return code.isEmpty ? nil : String(code.prefix(6))
    }

    /// Accepts a bare code or anything containing `/j/<CODE>` (a pasted invite link).
    static func code(fromPasted text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "/j/") {
            return cleanCode(String(trimmed[range.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != " " }))
        }
        if let url = URL(string: trimmed), url.scheme != nil, let link = DeepLink(url: url), case .join(let code) = link {
            return code
        }
        return cleanCode(trimmed)
    }
}
