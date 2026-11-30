import Foundation

/// Someone you can `@mention` in the composer: the group's agent or a member.
struct MentionCandidate: Identifiable, Hashable {
    enum Kind: Hashable { case agent, member }

    let id: String
    let name: String
    let kind: Kind
    var color: String?
    var avatarUrl: String?
    var emoji: String?
}

/// AGENT.md "Mentions": typing `@` suggests the agent first, then members. The agent answers
/// a message that contains `@<name>`, so choosing inserts `@Name `.
enum Mentions {
    /// The `@word` being typed at the end of `text` ("hey @sa" → "sa", "@" → ""), or nil.
    /// The `@` must start a word (so email addresses don't trigger it).
    static func activeQuery(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at != text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        let query = text[text.index(after: at)...]
        guard query.count <= 32, !query.contains(where: { $0.isWhitespace || $0 == "@" }) else { return nil }
        return String(query)
    }

    /// Replaces the `@word` being typed with `@Name ` (or appends it).
    static func insert(_ name: String, into text: String) -> String {
        guard activeQuery(in: text) != nil, let at = text.lastIndex(of: "@") else {
            let separator = text.isEmpty || text.last?.isWhitespace == true ? "" : " "
            return text + separator + "@\(name) "
        }
        return String(text[..<at]) + "@\(name) "
    }

    /// The agent (when it's on and matches) first, then matching members other than me:
    /// names that start with the query before names that merely contain it.
    static func candidates(query: String, agent: AgentInfo?, members: [Member], myId: String?, limit: Int = 6) -> [MentionCandidate] {
        let needle = query.lowercased()

        func rank(_ name: String) -> Int? {
            guard !needle.isEmpty else { return 0 }
            let lower = name.lowercased()
            if lower.hasPrefix(needle) { return 0 }
            if lower.split(whereSeparator: { $0 == " " || $0 == "-" }).contains(where: { $0.hasPrefix(needle) }) { return 1 }
            return lower.contains(needle) ? 2 : nil
        }

        var result: [MentionCandidate] = []
        if let agent, agent.isOn, rank(agent.name) != nil {
            result.append(MentionCandidate(id: "agent", name: agent.name, kind: .agent, emoji: agent.emoji))
        }
        var ranked: [(member: Member, rank: Int)] = []
        for member in members where member.id != myId {
            if let score = rank(member.name) { ranked.append((member, score)) }
        }
        ranked.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.member.name.localizedCaseInsensitiveCompare(rhs.member.name) == .orderedAscending
        }
        for entry in ranked {
            let member = entry.member
            result.append(MentionCandidate(id: member.id, name: member.name, kind: .member,
                                           color: member.color, avatarUrl: member.avatarUrl))
        }
        return Array(result.prefix(limit))
    }
}
