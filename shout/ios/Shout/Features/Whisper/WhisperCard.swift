import SwiftUI

/// DESIGN.md §6: the private AI answer that rises above the composer.
struct WhisperCard: View {
    let state: WhisperState
    var toolTitle: (WhisperAction) -> String
    var spaceLabel: (WhisperAction) -> String? = { _ in nil }
    var agentName = "Shout"
    var onShare: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: 6) {
                Text("✦")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.aiGradient)
                Text("Only you can see this")
                    .font(Theme.Fonts.captionBold)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 26, height: 26)
                        .background(Theme.surface2, in: Circle())
                }
                .accessibilityLabel("Dismiss")
            }

            Text("“\(state.question)”")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
                .lineLimit(2)

            switch state.phase {
            case .thinking:
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 5).fill(Theme.surface2).frame(height: 12)
                    RoundedRectangle(cornerRadius: 5).fill(Theme.surface2).frame(height: 12).padding(.trailing, 60)
                    Text("\(agentName) is thinking…")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                .shimmer()

            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.bad)
                HStack {
                    Spacer()
                    Button("Dismiss", action: onDismiss).buttonStyle(.shoutCapsule)
                }

            case .answered(let whisper):
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text(Linkify.attributed(whisper.text, linkColor: Theme.accent))
                            .font(Theme.Fonts.body)
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(whisper.actions.enumerated()), id: \.offset) { _, action in
                            WhisperActionRow(action: action, title: toolTitle(action), spaceLabel: spaceLabel(action))
                        }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: Theme.Spacing.s) {
                    Spacer()
                    Button("Dismiss", action: onDismiss).buttonStyle(.shoutCapsule)
                    Button(action: onShare) {
                        HStack(spacing: 6) {
                            if state.sharing { ProgressView().controlSize(.small).tint(Theme.accentText) }
                            Text("Share to chat")
                        }
                    }
                    .buttonStyle(.shoutCapsuleFilled)
                    .disabled(state.sharing || whisper.text.isEmpty)
                }
            }
        }
        .padding(Theme.Spacing.l)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.aiGradient, lineWidth: 1))
        .shadow(color: Theme.accent.opacity(0.12), radius: 16, y: 6)
    }
}

/// "✓ Enter score — hole 3, strokes 5" or "✕ Post my video — It's not your turn yet".
struct WhisperActionRow: View {
    let action: WhisperAction
    let title: String
    var spaceLabel: String? = nil

    private var detail: String {
        if !action.ok, let error = action.error { return error }
        guard let params = action.params.object, !params.isEmpty else { return "" }
        return params.pairs.map { "\($0.key.replacingOccurrences(of: "_", with: " ")) \($0.value.displayString)" }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: action.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(action.ok ? Theme.good : Theme.bad)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                if let spaceLabel {
                    Text(spaceLabel).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                }
                if !detail.isEmpty {
                    Text(detail)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(action.ok ? Theme.muted : Theme.bad)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((action.ok ? Theme.good : Theme.bad).opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
