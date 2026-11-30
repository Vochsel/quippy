import SwiftUI
import UIKit

// AGENT.md "Interface": agent rows, cards with buttons, reactions and the busy line.

/// The emoji offered on long-press.
enum ReactionPalette {
    static let emojis = ["👍", "❤️", "😂", "🔥", "⛳", "👏", "🎉"]
}

/// Long-press menu items for reacting: a horizontal palette at the top of the context menu.
struct ReactionMenuItems: View {
    var onReact: (String) -> Void

    var body: some View {
        ControlGroup {
            ForEach(ReactionPalette.emojis, id: \.self) { emoji in
                Button {
                    onReact(emoji)
                } label: {
                    Text(emoji)
                }
                .accessibilityLabel("React \(emoji)")
            }
        }
        .controlGroupStyle(.palette)
    }
}

/// "⛳ 2" pills under a bubble. Mine are highlighted; tap toggles my reaction.
struct ReactionPills: View {
    let reactions: [MessageReaction]
    let myId: String?
    var onToggle: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(reactions) { reaction in
                let mine = reaction.includes(myId)
                Button {
                    Haptics.selection()
                    onToggle(reaction.emoji)
                } label: {
                    HStack(spacing: 3) {
                        Text(reaction.emoji).font(.system(size: 13))
                        Text("\(reaction.count)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(mine ? Theme.accent : Theme.muted)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(mine ? Theme.accent.opacity(0.12) : Theme.surface2, in: Capsule())
                    .overlay(Capsule().strokeBorder(mine ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(reaction.emoji) \(reaction.count)\(mine ? ", including you" : "")")
                .accessibilityHint(mine ? "Removes your reaction" : "Adds your reaction")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: reactions)
    }
}

/// ✦ on the orange → amber gradient (or the group's chosen emoji for its agent).
struct AgentAvatar: View {
    var emoji: String? = nil
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().fill(Theme.aiGradient)
            if let emoji, !emoji.isEmpty, emoji != "✦" {
                Text(emoji).font(.system(size: size * 0.52))
            } else {
                Text("✦")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Agent row

/// `kind: "agent"`: avatar, name in the accent colour, a surface bubble with a 1 pt gradient
/// border holding the text, the card and its buttons; reactions underneath.
struct AgentRow: View {
    let message: Message
    let layout: MessageLayout
    let agentName: String
    var agentEmoji: String?
    let myId: String?
    /// The button of this message waiting for the server, if any.
    var pressing: String?
    /// Turns a card's `by` (a member id) into a name.
    var byName: (String) -> String
    var onOpenMedia: (Media) -> Void
    var onReact: (String) -> Void
    var onPress: (MessageButton) -> Void

    private let avatarSize: CGFloat = 30
    private var isWide: Bool { message.card != nil || !message.buttons.isEmpty }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if layout.firstInRun {
                AgentAvatar(emoji: agentEmoji, size: avatarSize)
                    .padding(.top, layout.showName ? 18 : 0)
            } else {
                Color.clear.frame(width: avatarSize, height: 1)
            }

            VStack(alignment: .leading, spacing: 3) {
                if layout.showName {
                    Text(agentName)
                        .font(Theme.Fonts.captionBold)
                        .foregroundStyle(Theme.accent)
                        .padding(.leading, 6)
                }
                bubble
                    .contextMenu {
                        ReactionMenuItems(onReact: onReact)
                        Section(Formatting.full(message.date)) {
                            if !message.text.isEmpty {
                                Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                            }
                        }
                    }
                if !message.reactions.isEmpty {
                    ReactionPills(reactions: message.reactions, myId: myId, onToggle: onReact)
                }
            }

            Spacer(minLength: isWide ? 16 : 40)
        }
        .padding(.top, layout.firstInRun ? 8 : 2)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.text.isEmpty {
                Text(Linkify.attributed(message.text, linkColor: Theme.accent))
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.text)
                    .tint(Theme.accent)
                    .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
            }
            if let media = message.media {
                MediaThumbnail(media: media) { onOpenMedia(media) }
            }
            if let card = message.card {
                AgentCardView(card: card, statusLabel: card.statusLabel(byName: byName), onOpenMedia: onOpenMedia)
            }
            if !message.buttons.isEmpty {
                CardButtonsRow(buttons: message.buttons, active: message.buttonsActive, pressing: pressing, onPress: onPress)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).strokeBorder(Theme.aiGradient, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(agentName): \(Formatting.preview(message))")
    }
}

// MARK: - Cards

/// An approval / computer / task / result / offer card: title, status pill, site line,
/// detail lines and an optional image (thumbnail; tap → full screen).
struct AgentCardView: View {
    let card: MessageCard
    let statusLabel: String?
    var onOpenMedia: (Media) -> Void

    @State private var showAllLines = false

    private var icon: String {
        switch card.kind {
        case .approval: return "checkmark.shield.fill"
        case .computer: return "macwindow"
        case .task: return "clock.fill"
        case .result: return "sparkles"
        case .offer: return "lightbulb.fill"
        case .other: return "sparkles"
        }
    }

    /// Computer cards are a step log: show the latest steps; other cards their first lines.
    private var lineLimit: Int { card.kind == .computer ? 5 : 8 }
    private var visibleLines: [String] {
        guard !showAllLines, card.lines.count > lineLimit else { return card.lines }
        return card.kind == .computer ? Array(card.lines.suffix(lineLimit)) : Array(card.lines.prefix(lineLimit))
    }

    private var imageURL: URL? {
        card.image.flatMap { ServerConfig.resolve($0, base: ServerConfig.stored) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18, height: 20)
                Text(card.title.isEmpty ? "✦" : card.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let statusLabel {
                    CardStatusPill(text: statusLabel, status: card.status)
                }
            }

            if let site = card.site {
                HStack(spacing: 4) {
                    if card.kind == .approval {
                        Text("🔒")
                        Text("Will act on ").foregroundStyle(Theme.muted) + Text(site).foregroundStyle(Theme.text).fontWeight(.semibold)
                    } else {
                        Image(systemName: "globe").foregroundStyle(Theme.muted)
                        Text(site).foregroundStyle(Theme.muted)
                    }
                }
                .font(Theme.Fonts.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            }

            if !card.lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if card.kind == .computer, !showAllLines, card.lines.count > lineLimit {
                        Text("…").font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                    }
                    ForEach(Array(visibleLines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(card.kind == .computer ? "›" : "•").foregroundStyle(Theme.muted)
                            Text(line).foregroundStyle(Theme.text.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(Theme.Fonts.caption)
                    }
                    if card.lines.count > lineLimit {
                        Button(showAllLines ? "Show less" : "Show all \(card.lines.count)") {
                            withAnimation(.easeInOut(duration: 0.2)) { showAllLines.toggle() }
                        }
                        .font(Theme.Fonts.captionBold)
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
            }

            if let imageURL {
                Button {
                    onOpenMedia(Media(url: imageURL.absoluteString, type: "image", mime: "image/png", size: 0))
                } label: {
                    CardImage(url: imageURL)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(card.kind == .computer ? "Latest screenshot" : "Image")
                .accessibilityHint("Opens full screen")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// Pending / Approved by Ben / Declined / Running / Done / Failed.
struct CardStatusPill: View {
    let text: String
    let status: MessageCard.Status?

    private var color: Color {
        switch status {
        case .pending, .running: return Theme.accent
        case .approved, .done: return Theme.good
        case .declined, .failed: return Theme.bad
        default: return Theme.muted
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if status == .running {
                ProgressView().controlSize(.mini).tint(color)
            }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityLabel("Status: \(text)")
    }
}

/// A card's screenshot / product image. Keeps showing the previous image while the next
/// one loads, so a computer card's live screenshot doesn't flash on every step.
struct CardImage: View {
    let url: URL?

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Theme.surface2
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Theme.muted)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if image != nil {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(.black.opacity(0.45), in: Circle())
                    .padding(6)
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { failed = true; return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let loaded = UIImage(data: data) {
                image = loaded
                failed = false
            } else if image == nil {
                failed = true
            }
        } catch {
            if !(error is CancellationError), image == nil { failed = true }
        }
    }
}

/// The card's buttons in a row (primary = accent fill). Only active while the card is
/// pending (or there's no card), and while no press is waiting for the server.
struct CardButtonsRow: View {
    let buttons: [MessageButton]
    let active: Bool
    var pressing: String?
    var onPress: (MessageButton) -> Void

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(buttons) { button in
                Button {
                    onPress(button)
                } label: {
                    HStack(spacing: 6) {
                        if pressing == button.id {
                            ProgressView()
                                .controlSize(.small)
                                .tint(button.style == .primary ? Theme.accentText : Theme.muted)
                        }
                        Text(button.label).lineLimit(1)
                    }
                }
                .buttonStyle(CardButtonStyle(style: button.style))
                .disabled(!active || pressing != nil)
            }
        }
    }
}

struct CardButtonStyle: ButtonStyle {
    let style: MessageButton.Style
    @Environment(\.isEnabled) private var isEnabled

    private var foreground: Color {
        switch style {
        case .primary: return Theme.accentText
        case .default: return Theme.text
        case .danger: return Theme.bad
        }
    }

    private var fill: Color {
        switch style {
        case .primary: return Theme.accent
        case .default: return Theme.surface2
        case .danger: return Theme.bad.opacity(0.1)
        }
    }

    private var stroke: Color {
        switch style {
        case .primary: return .clear
        case .default: return Theme.border
        case .danger: return Theme.bad.opacity(0.35)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Busy line

/// "✦ Shout is browsing moorepark…" where the typing line goes.
struct AgentBusyLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Text("✦")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.aiGradient)
            Text(text)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            TypingDots()
            Spacer()
        }
        .padding(.leading, 38)
        .padding(.vertical, 6)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}
