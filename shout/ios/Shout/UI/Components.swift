import SwiftUI
import UIKit

// MARK: - Avatars

/// Initials on the member colour, or their photo when they have one.
struct Avatar: View {
    let name: String
    var color: String?
    var url: String?
    var size: CGFloat = 32

    init(name: String, color: String?, url: String? = nil, size: CGFloat = 32) {
        self.name = name
        self.color = color
        self.url = url
        self.size = size
    }

    init(user: User, size: CGFloat = 32) {
        self.init(name: user.name, color: user.color, url: user.avatarUrl, size: size)
    }

    init(member: Member, size: CGFloat = 32) {
        self.init(name: member.name, color: member.color, url: member.avatarUrl, size: size)
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(hexString: color))
            Text(Formatting.initials(name))
                .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
            if let url, let resolved = URL(string: url) {
                AsyncImage(url: resolved) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
                .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(name)
    }
}

/// Overlapping avatars for group cards.
struct FacePile: View {
    let users: [User]
    var total: Int? = nil
    var size: CGFloat = 26
    var max = 5

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(users.prefix(max)) { user in
                Avatar(user: user, size: size)
                    .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
            }
            let extra = (total ?? users.count) - min(users.count, max)
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .frame(width: size, height: size)
                    .background(Theme.surface2, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
            }
        }
    }
}

/// Emoji in a soft circle (attention cards, headers).
struct EmojiBadge: View {
    let emoji: String
    var size: CGFloat = 44
    var tint: Color = Theme.accent

    var body: some View {
        Text(emoji)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(tint.opacity(0.12), in: Circle())
    }
}

// MARK: - Tool icons

/// Maps a tool's `icon` (an SF Symbol name, a short word like "video", or an emoji).
struct ToolIcon: View {
    let icon: String?
    var size: CGFloat = 14

    var body: some View {
        if let icon, Self.isEmoji(icon) {
            Text(icon).font(.system(size: size))
        } else {
            Image(systemName: Self.symbol(for: icon))
                .font(.system(size: size, weight: .semibold))
        }
    }

    static func isEmoji(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first else { return false }
        return scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x238C)
    }

    private static let aliases: [String: String] = [
        "video": "video.fill", "camera": "camera.fill", "photo": "photo", "image": "photo",
        "flag": "flag.fill", "golf": "figure.golf", "plus": "plus", "add": "plus",
        "check": "checkmark", "done": "checkmark", "ok": "checkmark", "calendar": "calendar",
        "date": "calendar", "clock": "clock", "time": "clock", "user": "person.fill",
        "person": "person.fill", "member": "person.fill", "users": "person.2.fill", "people": "person.2.fill",
        "star": "star.fill", "heart": "heart.fill", "trophy": "trophy.fill", "money": "dollarsign.circle.fill",
        "dollar": "dollarsign.circle.fill", "cash": "dollarsign.circle.fill", "car": "car.fill",
        "gift": "gift.fill", "bell": "bell.fill", "edit": "pencil", "pencil": "pencil",
        "trash": "trash", "delete": "trash", "remove": "minus.circle", "minus": "minus",
        "play": "play.fill", "stop": "stop.fill", "list": "list.bullet", "vote": "hand.raised.fill",
        "dice": "dice.fill", "random": "dice.fill", "in": "hand.thumbsup.fill", "join": "hand.thumbsup.fill",
        "out": "hand.thumbsdown.fill", "leave": "hand.thumbsdown.fill", "score": "number", "number": "number",
        "chat": "bubble.left.fill", "message": "bubble.left.fill", "settings": "gearshape.fill",
        "refresh": "arrow.clockwise", "undo": "arrow.uturn.backward", "skip": "forward.fill",
        "next": "forward.fill", "swap": "arrow.left.arrow.right", "location": "mappin.and.ellipse",
        "map": "map.fill", "food": "fork.knife", "drink": "wineglass.fill", "beer": "mug.fill",
        "ticket": "ticket.fill", "plane": "airplane", "travel": "airplane", "music": "music.note",
        "game": "gamecontroller.fill", "book": "book.fill", "link": "link", "send": "paperplane.fill",
        "reset": "arrow.counterclockwise", "start": "play.fill", "finish": "flag.checkered",
        "lock": "lock.fill", "unlock": "lock.open.fill", "sparkles": "sparkles", "ai": "sparkles",
    ]

    static func symbol(for icon: String?) -> String {
        guard let icon = icon?.trimmingCharacters(in: .whitespaces), !icon.isEmpty else { return "bolt.fill" }
        if let alias = aliases[icon.lowercased()] { return alias }
        if UIImage(systemName: icon) != nil { return icon }
        return "bolt.fill"
    }
}

// MARK: - Effects

/// The loading shimmer used by the whisper card.
struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(colors: [.clear, Color.white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width * 0.6)
                        .offset(x: phase * proxy.size.width * 1.6)
                        .blendMode(.plusLighter)
                }
                .mask(content)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(Shimmer()) }
}

/// Gentle animated gradient for "building" states.
struct AnimatedGradient: View {
    @State private var animate = false

    var body: some View {
        LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.amber.opacity(0.3), Theme.accent.opacity(0.15)],
                       startPoint: animate ? .topLeading : .bottomLeading,
                       endPoint: animate ? .bottomTrailing : .topTrailing)
            .hueRotation(.degrees(animate ? 18 : -10))
            .onAppear {
                withAnimation(.easeInOut(duration: 3.5).repeatForever(autoreverses: true)) { animate = true }
            }
    }
}

// MARK: - Layout

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - States

/// Friendly one-liner empty state ("Nothing's on you. Nice.").
struct EmptyStateCard: View {
    let emoji: String
    let text: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            Text(emoji).font(.system(size: 34))
            Text(text)
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .card()
    }
}

struct ErrorStateView: View {
    let message: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Text("😕").font(.system(size: 40))
            Text(message)
                .font(Theme.Fonts.bodySmall)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            if let retry {
                Button("Try again", action: retry).buttonStyle(.shoutCapsuleFilled)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LoadingStateView: View {
    var text = "Loading…"

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            ProgressView()
            Text(text).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Little pill showing the live connection when it isn't live.
struct ConnectionBadge: View {
    let connection: GroupStore.Connection

    var body: some View {
        if connection != .live {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(connection == .connecting ? "Connecting…" : "Reconnecting…")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.surface2, in: Capsule())
            .transition(.opacity)
        }
    }
}

// MARK: - Clipboard

@MainActor
enum Clipboard {
    static func copy(_ text: String, toast: String = "Copied") {
        UIPasteboard.general.string = text
        Haptics.success()
        ToastCenter.shared.show(toast, style: .good, duration: 1.2)
    }
}

// MARK: - Emoji field helpers

extension String {
    /// The first grapheme if it is an emoji (for emoji-only fields).
    var firstEmoji: String? {
        guard let first = first, first.unicodeScalars.contains(where: { $0.properties.isEmoji && $0.value > 0x238C }) else { return nil }
        return String(first)
    }
}
