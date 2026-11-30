import Foundation

/// How a message sits in its sender run (DESIGN.md §5: grouped by sender run, avatar on
/// the first of a run, name label above others' runs).
struct MessageLayout: Hashable {
    var mine: Bool
    var firstInRun: Bool
    var lastInRun: Bool
    var showName: Bool
}

enum ChatItem: Identifiable, Hashable {
    case day(id: String, label: String)
    case message(Message, MessageLayout)
    case pending(PendingMessage)

    var id: String {
        switch self {
        case .day(let id, _): return id
        case .message(let message, _): return message.id
        case .pending(let pending): return pending.id
        }
    }
}

enum ChatItems {
    /// Messages within this gap (same sender, same day) share a run.
    static let runGap: TimeInterval = 5 * 60

    static func build(messages: [Message], pending: [PendingMessage], myId: String?,
                      calendar: Calendar = .current, now: Date = Date()) -> [ChatItem] {
        var items: [ChatItem] = []
        items.reserveCapacity(messages.count + pending.count + 8)
        var lastDay: Date?

        /// Who a message's run belongs to: its sender, or the agent (AGENT.md agent rows).
        func runOwner(_ message: Message) -> String? {
            switch message.kind {
            case .text, .media: return message.userId
            case .agent: return "agent"
            case .event, .ai: return nil
            }
        }

        func joinsRun(_ a: Message, _ b: Message) -> Bool {
            guard let ownerA = runOwner(a), ownerA == runOwner(b) else { return false }
            guard calendar.isDate(a.date, inSameDayAs: b.date) else { return false }
            return abs(b.date.timeIntervalSince(a.date)) < runGap
        }

        for (index, message) in messages.enumerated() {
            let day = calendar.startOfDay(for: message.date)
            if day != lastDay {
                items.append(.day(id: "day-\(Int(day.timeIntervalSince1970))", label: Formatting.dayLabel(message.date, now: now, calendar: calendar)))
                lastDay = day
            }
            let previous = index > 0 ? messages[index - 1] : nil
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            let first = previous.map { !joinsRun($0, message) } ?? true
            let last = next.map { !joinsRun(message, $0) } ?? true
            let mine = myId != nil && message.userId == myId
            items.append(.message(message, MessageLayout(mine: mine, firstInRun: first, lastInRun: last, showName: !mine && first)))
        }

        if !pending.isEmpty {
            let today = calendar.startOfDay(for: now)
            if lastDay != today {
                items.append(.day(id: "day-\(Int(today.timeIntervalSince1970))", label: Formatting.dayLabel(now, now: now, calendar: calendar)))
            }
            items.append(contentsOf: pending.map(ChatItem.pending))
        }
        return items
    }

    /// The space a lounge event row came from: `message.ref` when the server sends it;
    /// otherwise match the row's leading emoji (apps start events with their emoji, e.g.
    /// "⛳ Round finished") and then the space's name.
    static func originSpace(for event: Message, in spaces: [Space]) -> Space? {
        let candidates = spaces.filter { !$0.isLounge && !$0.archived }
        if let ref = event.ref { return candidates.first { $0.id == ref } }
        let text = event.text.trimmingCharacters(in: .whitespaces)
        let byEmoji = candidates.filter { !$0.emoji.isEmpty && text.hasPrefix($0.emoji) }
        if byEmoji.count == 1 { return byEmoji[0] }
        let pool = byEmoji.isEmpty ? candidates : byEmoji
        return pool.first { text.localizedCaseInsensitiveContains($0.name) } ?? byEmoji.first
    }
}
