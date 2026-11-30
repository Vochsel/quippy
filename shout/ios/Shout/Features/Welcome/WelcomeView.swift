import SwiftUI

/// DESIGN.md §1: wordmark, one line, "What do your mates call you?" → Let's go.
struct WelcomeView: View {
    var onRegistered: () -> Void

    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?
    @State private var showServer = false
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            VStack(spacing: Theme.Spacing.m) {
                Text("Shout")
                    .font(Theme.Fonts.wordmark)
                    .foregroundStyle(Theme.accent)
                    .shadow(color: Theme.accent.opacity(0.25), radius: 18, y: 8)
                Text("Your groups, with a little AI that builds you things.")
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Spacing.xl)
            }
            Spacer(minLength: 40)

            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("What do your mates call you?")
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.text)
                TextField("Your name", text: $name)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(go)
                    .shoutField()
                if let error {
                    Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                }
                Button(action: go) {
                    HStack {
                        if busy { ProgressView().tint(Theme.accentText) }
                        Text("Let's go")
                    }
                }
                .buttonStyle(.shoutPrimary)
                .disabled(trimmed.isEmpty || busy)
            }
            .card(padding: Theme.Spacing.xl)
            .padding(.horizontal, Theme.Spacing.l)

            Button {
                showServer = true
            } label: {
                Text("Server: \(app.baseURL)")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.top, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.s)
        }
        .shoutBackground()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showServer) {
            NavigationStack { ServerSettingsView() }
                .environment(app)
        }
    }

    private func go() {
        guard !trimmed.isEmpty, !busy else { return }
        busy = true
        error = nil
        focused = false
        Task {
            do {
                try await app.register(name: String(trimmed.prefix(40)))
                Haptics.success()
                onRegistered()
            } catch {
                self.error = error.userMessage
                Haptics.error()
            }
            busy = false
        }
    }
}

/// "Hey Ben 👋" — create a group or join one with a code.
struct GroupChoiceView: View {
    let name: String?
    var onCreate: () -> Void
    var onJoin: () -> Void
    var onSkip: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text(name.map { "Hey \($0) 👋" } ?? "New group")
                    .font(Theme.Fonts.largeTitle)
                    .foregroundStyle(Theme.text)
                Text("Start a group for your crew, or join one with the 6-letter code a mate sent you.")
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.muted)
            }
            VStack(spacing: Theme.Spacing.m) {
                ChoiceTile(emoji: "✨", title: "Create a group", subtitle: "Name it, pick an emoji, invite the crew", action: onCreate)
                ChoiceTile(emoji: "🔑", title: "Join with a code", subtitle: "Got a code like K7Q2PX? Pop it in", action: onJoin)
            }
            Spacer()
            if let onSkip {
                Button("Skip for now", action: onSkip)
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(Theme.Spacing.l)
        .padding(.top, Theme.Spacing.xl)
        .shoutBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ChoiceTile: View {
    let emoji: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: Theme.Spacing.l) {
                EmojiBadge(emoji: emoji, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                    Text(subtitle).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}
