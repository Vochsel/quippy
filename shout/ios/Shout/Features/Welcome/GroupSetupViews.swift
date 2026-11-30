import SwiftUI
import UIKit

/// Create: name + emoji, then "Start with" toggles (⛳ Golf, 🎥 Weekly video, both off).
struct CreateGroupView: View {
    var onCreated: (GroupSummary) -> Void

    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var emoji = "🍻"
    @State private var golf = false
    @State private var weeklyVideo = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private static let emojis = ["🍻", "⛳", "🎥", "🏉", "🏖️", "🎮", "🍕", "🎸", "🏠", "🔥", "🐐", "💬"]
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                Text("Create a group")
                    .font(Theme.Fonts.largeTitle)
                    .foregroundStyle(Theme.text)

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    HStack(spacing: Theme.Spacing.m) {
                        Text(emoji)
                            .font(.system(size: 34))
                            .frame(width: 60, height: 60)
                            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        TextField("Group name (e.g. The Boys)", text: $name)
                            .textInputAutocapitalization(.words)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .shoutField()
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Spacing.s) {
                            ForEach(Self.emojis, id: \.self) { option in
                                Button {
                                    Haptics.selection()
                                    emoji = option
                                } label: {
                                    Text(option)
                                        .font(.system(size: 24))
                                        .frame(width: 44, height: 44)
                                        .background(option == emoji ? Theme.accent.opacity(0.15) : Theme.surface,
                                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(option == emoji ? Theme.accent : Theme.border, lineWidth: option == emoji ? 2 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    Text("Start with")
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.text)
                    StarterToggle(emoji: "⛳", title: "Golf", subtitle: "Tee times, who's in, live scorecard", isOn: $golf)
                    StarterToggle(emoji: "🎥", title: "Weekly video", subtitle: "A rotating weekly video, with reminders", isOn: $weeklyVideo)
                    Text("You can add spaces any time — or describe one and Shout builds it.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }

                if let error {
                    Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: create) {
                HStack {
                    if busy { ProgressView().tint(Theme.accentText) }
                    Text("Create group")
                }
            }
            .buttonStyle(.shoutPrimary)
            .disabled(trimmed.isEmpty || busy)
            .padding(Theme.Spacing.l)
            .background(Theme.bg)
        }
        .shoutBackground()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { nameFocused = true }
    }

    private func create() {
        guard !trimmed.isEmpty, !busy else { return }
        busy = true
        error = nil
        var starters: [String] = []
        if golf { starters.append("golf") }
        if weeklyVideo { starters.append("weekly-video") }
        Task {
            do {
                let group = try await app.api.createGroup(name: String(trimmed.prefix(60)), emoji: emoji, starters: starters)
                Haptics.success()
                Task { await app.refreshHome() }
                onCreated(group)
            } catch {
                self.error = error.userMessage
                Haptics.error()
            }
            busy = false
        }
    }
}

private struct StarterToggle: View {
    let emoji: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            Haptics.light()
            isOn.toggle()
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Text(emoji).font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                    Text(subtitle).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(isOn ? Theme.accent : Theme.border)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Theme.Spacing.m)
            .background(isOn ? Theme.accent.opacity(0.08) : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(isOn ? Theme.accent : Theme.border, lineWidth: isOn ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Join: 6-character code, auto-uppercased, paste-friendly (accepts a pasted invite link).
struct JoinGroupView: View {
    let initialCode: String?
    var onJoined: (GroupSummary) -> Void

    @Environment(AppModel.self) private var app
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("Join with a code")
                    .font(Theme.Fonts.largeTitle)
                    .foregroundStyle(Theme.text)
                Text("Ask whoever made the group for its code — or paste the invite link.")
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.muted)
            }

            ZStack {
                // Visible boxes…
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { index in
                        let character = index < code.count ? String(Array(code)[index]) : ""
                        Text(character)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous)
                                .strokeBorder(index == code.count && focused ? Theme.accent : Theme.border, lineWidth: index == code.count && focused ? 2 : 1))
                    }
                }
                // …over a real text field that takes typing and pasting.
                TextField("", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .textContentType(.oneTimeCode)
                    .focused($focused)
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .onChange(of: code) { _, newValue in
                        let cleaned = DeepLink.code(fromPasted: newValue) ?? ""
                        if cleaned != newValue { code = cleaned }
                        error = nil
                        if cleaned.count == 6 { join() }
                    }
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }

            HStack {
                Button {
                    if let pasted = UIPasteboard.general.string, let cleaned = DeepLink.code(fromPasted: pasted) {
                        code = cleaned
                    }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.shoutCapsule)
                Spacer()
            }

            if let error {
                Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
            }
            Spacer()
        }
        .padding(Theme.Spacing.l)
        .safeAreaInset(edge: .bottom) {
            Button(action: join) {
                HStack {
                    if busy { ProgressView().tint(Theme.accentText) }
                    Text("Join")
                }
            }
            .buttonStyle(.shoutPrimary)
            .disabled(code.count < 6 || busy)
            .padding(Theme.Spacing.l)
        }
        .shoutBackground()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let initialCode, code.isEmpty { code = DeepLink.cleanCode(initialCode) ?? "" }
            focused = true
        }
    }

    private func join() {
        guard code.count == 6, !busy else { return }
        busy = true
        error = nil
        let attempt = code
        Task {
            do {
                let group = try await app.api.joinGroup(code: attempt)
                Haptics.success()
                onJoined(group)
            } catch {
                self.error = error.userMessage
                Haptics.error()
            }
            busy = false
        }
    }
}

/// The invite card: big code + Share (text includes `<BASE>/j/<CODE>`).
struct InviteCardView: View {
    let group: GroupSummary
    var onDone: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Theme.Spacing.xl) {
            Spacer()
            VStack(spacing: Theme.Spacing.l) {
                Text(group.emoji).font(.system(size: 56))
                Text(group.name)
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.text)
                Text("Invite the crew with this code")
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.muted)
                InviteCodeBlock(code: group.inviteCode)
                ShareLink(item: InviteText.make(group: group, base: app.baseURL)) {
                    Label("Share invite", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.shoutPrimary)
            }
            .card(padding: Theme.Spacing.xl)
            .padding(.horizontal, Theme.Spacing.l)
            Spacer()
            Button("Open \(group.name)", action: onDone)
                .buttonStyle(.shoutSecondary)
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.bottom, Theme.Spacing.l)
        }
        .shoutBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The big, tappable-to-copy invite code.
struct InviteCodeBlock: View {
    let code: String

    var body: some View {
        Button {
            Clipboard.copy(code, toast: "Code copied")
        } label: {
            HStack(spacing: 6) {
                ForEach(Array(code.enumerated()), id: \.offset) { _, character in
                    Text(String(character))
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 40, height: 54)
                        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Invite code \(code). Tap to copy.")
    }
}

enum InviteText {
    static func make(group: GroupSummary, base: String) -> String {
        make(name: group.name, emoji: group.emoji, code: group.inviteCode, base: base)
    }

    static func make(name: String, emoji: String, code: String, base: String) -> String {
        "Join \(emoji) \(name) on Shout — code \(code)\n\(ServerConfig.inviteLink(base: base, code: code))"
    }
}
