import Foundation

/// Dates and times as Shout shows them. Times on the wire are ms since the epoch.
enum Formatting {
    static func date(ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
    static func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return formatter
    }()

    private static let dayYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM yyyy")
        return formatter
    }()

    private static let fullFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM jmm")
        return formatter
    }()

    private static let weekdayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEE ja")
        return formatter
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    /// "6:42 pm"
    static func time(_ date: Date) -> String { timeFormatter.string(from: date) }

    /// "Sat 29 Nov, 6:42 pm"
    static func full(_ date: Date) -> String { fullFormatter.string(from: date) }

    /// Day separator: "Today", "Yesterday", "Sat 29 Nov" (year added when not this year).
    static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return dayFormatter.string(from: date)
        }
        return dayYearFormatter.string(from: date)
    }

    /// "in 2 days", "3 hr. ago"
    static func relative(_ date: Date, now: Date = Date()) -> String {
        if abs(date.timeIntervalSince(now)) < 60 { return "now" }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    /// Due line for attention cards: "Due Sun 6pm · in 2 days", "Overdue · 3 hr. ago".
    static func due(_ ms: Double, now: Date = Date()) -> (text: String, overdue: Bool) {
        let date = date(ms: ms)
        let overdue = date < now
        if overdue { return ("Overdue · \(relative(date, now: now))", true) }
        if date.timeIntervalSince(now) < 6 * 24 * 3600 {
            return ("Due \(weekdayTimeFormatter.string(from: date)) · \(relative(date, now: now))", false)
        }
        return ("Due \(dayFormatter.string(from: date))", false)
    }

    /// Initials for avatars: "Ben Smith" → "BS", "sam" → "S".
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    /// One-line preview of a message ("📷 Photo" for media).
    static func preview(_ message: Message) -> String {
        if !message.text.isEmpty { return message.text }
        if let media = message.media { return media.isVideo ? "🎬 Video" : "📷 Photo" }
        if let card = message.card, !card.title.isEmpty { return card.title }
        return ""
    }

    static func byteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
