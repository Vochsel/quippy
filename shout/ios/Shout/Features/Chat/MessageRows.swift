import AVFoundation
import SwiftUI
import UIKit

extension Media: Identifiable {
    var id: String { url }
}

/// One row in the chat list.
struct ChatRow: View {
    let item: ChatItem
    let store: GroupStore
    let spaceId: String
    let isLounge: Bool
    var onOpenMedia: (Media) -> Void
    var onOpenSpace: ((String) -> Void)?

    var body: some View {
        switch item {
        case .day(_, let label):
            DaySeparator(label: label)
        case .message(let message, let layout):
            switch message.kind {
            case .event:
                let origin = isLounge && onOpenSpace != nil ? ChatItems.originSpace(for: message, in: store.spaces) : nil
                EventRow(message: message, tappable: origin != nil) {
                    if let origin { onOpenSpace?(origin.id) }
                }
            case .ai:
                SharedAIRow(message: message, sharedBy: sharerName(message), agentName: store.agentName,
                            myId: store.me?.id, onReact: { react($0, to: message) })
            case .agent:
                AgentRow(message: message, layout: layout, agentName: store.agentName, agentEmoji: store.agent?.emoji,
                         myId: store.me?.id, pressing: store.channel(spaceId).pressing[message.id],
                         byName: personName, onOpenMedia: onOpenMedia,
                         onReact: { react($0, to: message) },
                         onPress: { press($0, on: message) })
            case .text, .media:
                BubbleRow(message: message, layout: layout, member: store.member(message.userId),
                          name: store.name(of: message.userId), myId: store.me?.id, onOpenMedia: onOpenMedia,
                          onReact: { react($0, to: message) })
            }
        case .pending(let pending):
            PendingRow(pending: pending,
                       retry: { store.retry(pending, in: spaceId) },
                       discard: { store.discard(pending, in: spaceId) },
                       onOpenMedia: onOpenMedia)
        }
    }

    /// Toggles my reaction (optimistic; the store undoes it if the server says no).
    private func react(_ emoji: String, to message: Message) {
        let store = store
        let spaceId = spaceId
        Task {
            do {
                try await store.react(emoji, to: message.id, in: spaceId)
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    /// Approve / decline / an offer's button.
    private func press(_ button: MessageButton, on message: Message) {
        Haptics.light()
        let store = store
        let spaceId = spaceId
        Task {
            do {
                try await store.press(button.id, on: message.id, in: spaceId)
                Haptics.success()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    /// A card's `by` (a member id, "agent", or already a name) as a name.
    private func personName(_ id: String) -> String {
        if store.isMe(id) { return "you" }
        if id == GroupStore.agentReactor { return store.agentName }
        if let member = store.member(id) { return member.name }
        return id.hasPrefix("u_") ? "someone" : id
    }

    /// `sharedBy` is a user id in PROTOCOL.md; fall back to showing it as a name.
    private func sharerName(_ message: Message) -> String {
        guard let sharedBy = message.sharedBy ?? message.userId else { return "someone" }
        if let member = store.member(sharedBy) { return store.isMe(member.id) ? "you" : member.name }
        if store.isMe(sharedBy) { return "you" }
        return sharedBy.hasPrefix("u_") ? "someone" : sharedBy
    }
}

// MARK: - Day separator

struct DaySeparator: View {
    let label: String

    var body: some View {
        Text(label)
            .font(Theme.Fonts.captionBold)
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Bubbles

struct BubbleRow: View {
    let message: Message
    let layout: MessageLayout
    let member: Member?
    let name: String
    var myId: String? = nil
    var onOpenMedia: (Media) -> Void
    var onReact: (String) -> Void = { _ in }

    private let avatarSize: CGFloat = 30

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if layout.mine {
                Spacer(minLength: 56)
            } else if layout.firstInRun {
                Avatar(name: name, color: member?.color, url: member?.avatarUrl, size: avatarSize)
                    .padding(.top, layout.showName ? 18 : 0)
            } else {
                Color.clear.frame(width: avatarSize, height: 1)
            }

            VStack(alignment: layout.mine ? .trailing : .leading, spacing: 3) {
                if layout.showName {
                    Text(name)
                        .font(Theme.Fonts.captionBold)
                        .foregroundStyle(Color(hexString: member?.color, fallback: Theme.muted))
                        .padding(.leading, 6)
                }
                VStack(alignment: layout.mine ? .trailing : .leading, spacing: 3) {
                    if let media = message.media {
                        MediaThumbnail(media: media) { onOpenMedia(media) }
                    }
                    if !message.text.isEmpty {
                        TextBubble(text: message.text, mine: layout.mine)
                    }
                }
                .contextMenu {
                    ReactionMenuItems(onReact: onReact)
                    Section(Formatting.full(message.date)) {
                        if !message.text.isEmpty {
                            Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                        }
                        if let media = message.media, let url = media.resolvedURL {
                            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                    }
                }
                if !message.reactions.isEmpty {
                    ReactionPills(reactions: message.reactions, myId: myId, onToggle: onReact)
                }
            }

            if !layout.mine { Spacer(minLength: 40) }
        }
        .padding(.top, layout.firstInRun ? 8 : 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(layout.mine ? "You" : name): \(Formatting.preview(message)), \(Formatting.time(message.date))")
    }
}

struct TextBubble: View {
    let text: String
    let mine: Bool
    var dimmed = false

    var body: some View {
        Text(Linkify.attributed(text, linkColor: mine ? .white : Theme.accent))
            .font(Theme.Fonts.body)
            .foregroundStyle(mine ? Theme.accentText : Theme.text)
            .tint(mine ? .white : Theme.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(mine ? Theme.accent : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
            .overlay {
                if !mine {
                    RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5)
                }
            }
            .opacity(dimmed ? 0.6 : 1)
    }
}

/// Untrusted text rendered as plain text (never markdown/HTML), with URLs made tappable.
/// Links take the view's `.tint`.
enum Linkify {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func attributed(_ text: String, linkColor: Color) -> AttributedString {
        var result = AttributedString(text)
        guard let detector, text.utf16.count < 10_000 else { return result }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        for match in detector.matches(in: text, range: whole) {
            guard let url = match.url, let range = Range(match.range, in: result) else { continue }
            result[range].link = url
        }
        return result
    }
}

// MARK: - Event & AI rows

/// `kind: "event"` — small centred capsule, muted text on surface-2.
struct EventRow: View {
    let message: Message
    var tappable: Bool
    var onTap: () -> Void

    var body: some View {
        Button {
            guard tappable else { return }
            Haptics.light()
            onTap()
        } label: {
            HStack(spacing: 4) {
                Text(message.text)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                if tappable {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .contextMenu {
            Section(Formatting.full(message.date)) {
                Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
    }
}

/// `kind: "ai"` — a whisper someone shared: "✦ <agent>" label, accent→amber border, footer, reactions.
struct SharedAIRow: View {
    let message: Message
    let sharedBy: String
    var agentName = "Shout"
    var myId: String? = nil
    var onReact: (String) -> Void = { _ in }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("✦ \(agentName)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.aiGradient)
                    Text(Linkify.attributed(message.text, linkColor: Theme.accent))
                        .font(Theme.Fonts.body)
                        .foregroundStyle(Theme.text)
                        .tint(Theme.accent)
                    Text("shared by \(sharedBy)")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).strokeBorder(Theme.aiGradient, lineWidth: 1))
                .contextMenu {
                    ReactionMenuItems(onReact: onReact)
                    Section(Formatting.full(message.date)) {
                        Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                    }
                }
                if !message.reactions.isEmpty {
                    ReactionPills(reactions: message.reactions, myId: myId, onToggle: onReact)
                }
            }
            Spacer(minLength: 40)
        }
        .padding(.leading, 38)
        .padding(.vertical, 6)
    }
}

// MARK: - Pending

struct PendingRow: View {
    let pending: PendingMessage
    var retry: () -> Void
    var discard: () -> Void
    var onOpenMedia: (Media) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Spacer(minLength: 56)
            if pending.failed {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.bad)
            }
            VStack(alignment: .trailing, spacing: 3) {
                if let media = pending.media {
                    MediaThumbnail(media: media) { onOpenMedia(media) }.opacity(0.7)
                }
                if !pending.text.isEmpty {
                    TextBubble(text: pending.text, mine: true, dimmed: true)
                }
                Text(pending.failed ? "Not sent · tap to retry" : "Sending…")
                    .font(.system(size: 11))
                    .foregroundStyle(pending.failed ? Theme.bad : Theme.muted)
            }
        }
        .padding(.top, 4)
        .contentShape(Rectangle())
        .onTapGesture { if pending.failed { retry() } }
        .contextMenu {
            if pending.failed {
                Button { retry() } label: { Label("Retry", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { discard() } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }
}

// MARK: - Typing

struct TypingLine: View {
    let names: [String]

    var body: some View {
        if !names.isEmpty {
            HStack(spacing: 6) {
                TypingDots()
                Text(text)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                Spacer()
            }
            .padding(.leading, 38)
            .padding(.vertical, 6)
            .transition(.opacity)
        }
    }

    private var text: String {
        switch names.count {
        case 1: return "\(names[0]) is typing…"
        case 2: return "\(names[0]) and \(names[1]) are typing…"
        default: return "\(names.count) people are typing…"
        }
    }
}

struct TypingDots: View {
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Theme.muted)
                    .frame(width: 5, height: 5)
                    .opacity(0.35 + 0.65 * max(0, sin(phase + Double(index) * 0.8)))
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = .pi * 2 }
        }
    }
}

// MARK: - Media thumbnails

/// Images as rounded thumbnails, videos with a play glyph.
struct MediaThumbnail: View {
    let media: Media
    var onTap: () -> Void

    private var ratio: CGFloat { min(max(media.aspectRatio ?? (media.isVideo ? 16.0 / 9.0 : 4.0 / 3.0), 0.5), 2.2) }
    private var width: CGFloat { ratio >= 1 ? 240 : 190 }

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Theme.surface2
                if media.isVideo {
                    VideoThumbnail(url: media.resolvedURL)
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(.black.opacity(0.45), in: Circle())
                    if let duration = media.durationMs, duration > 0 {
                        Text(Duration.seconds(duration / 1000).formatted(.time(pattern: .minuteSecond)))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.5), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(8)
                    }
                } else {
                    AsyncImage(url: media.resolvedURL, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: Image(systemName: "photo").font(.system(size: 24)).foregroundStyle(Theme.muted)
                        default: ProgressView()
                        }
                    }
                }
            }
            .frame(width: width, height: width / ratio)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(media.isVideo ? "Video" : "Photo")
    }
}

/// First frame of a remote video (the server supports Range requests).
struct VideoThumbnail: View {
    let url: URL?
    @State private var image: UIImage?

    private static let cache = NSCache<NSURL, UIImage>()

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Theme.surface2, Theme.border], startPoint: .top, endPoint: .bottom)
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { return }
        if let cached = Self.cache.object(forKey: url as NSURL) { image = cached; return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        if let frame = try? await generator.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image {
            let thumbnail = UIImage(cgImage: frame)
            Self.cache.setObject(thumbnail, forKey: url as NSURL)
            image = thumbnail
        }
    }
}
