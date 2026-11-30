import SwiftUI

/// DESIGN.md §7: New space / Change this app.
///
/// Compose (templates or a description) → building (steps tick over on a timer while the
/// 1–5 minute draft request runs) → result (editable name/emoji, live preview, tools,
/// playtest badge) → publish. With `changing`, publish updates that space in place.
/// AGENT.md: picking a template with no description creates it as-is; with a description it
/// remixes the template (`POST …/drafts {prompt, templateId}`) through the same draft flow.
struct BuilderSheet: View {
    let store: GroupStore
    let changing: Space?
    var onPublished: (Space) -> Void = { _ in }

    enum Phase {
        case compose
        case building(started: Date)
        case result(Draft)
        case failed(String)
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var phase: Phase = .compose
    @State private var prompt = ""
    @State private var builtins: [AppRef] = []
    @State private var name = ""
    @State private var emoji = ""
    @State private var publishing = false
    @State private var creating: String?
    @State private var buildTask: Task<Void, Never>?
    @State private var askChatName = false
    @State private var chatName = ""
    /// "⛳ Golf" while remixing a template.
    @State private var remixLabel: String?
    @FocusState private var promptFocused: Bool

    private var groupName: String { store.group?.name ?? "the group" }
    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// With a description, tapping a template remixes it instead of adding it as-is.
    private var remixes: Bool { !trimmedPrompt.isEmpty }
    private var isBuilding: Bool { if case .building = phase { return true } else { return false } }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .compose:
                    compose
                case .building(let started):
                    BuildingView(started: started, changing: changing != nil, remixing: remixLabel) { cancelBuild() }
                case .result(let draft):
                    result(draft)
                case .failed(let message):
                    failed(message)
                }
            }
            .shoutBackground()
            .navigationTitle(changing == nil ? "New space" : "Change this app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        cancelBuild()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(isBuilding || publishing)
        .task {
            if changing == nil, builtins.isEmpty { builtins = (try? await app.api.apps()) ?? [] }
        }
        .onDisappear { buildTask?.cancel() }
        .alert("Name this chat", isPresented: $askChatName) {
            TextField("e.g. Trip planning", text: $chatName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { createPlainChat() }
        }
    }

    // MARK: Compose

    private struct Template: Identifiable {
        let appId: String?
        let emoji: String
        let name: String
        let blurb: String
        var id: String { appId ?? "chat" }
    }

    private struct Example: Identifiable {
        let label: String
        let prompt: String
        var id: String { label }
    }

    private var templates: [Template] {
        var items = builtins.map { Template(appId: $0.id, emoji: $0.emoji, name: $0.name, blurb: $0.description) }
        if items.isEmpty {
            items = [Template(appId: "golf", emoji: "⛳", name: "Golf", blurb: "Tee times, who's in, live scorecard"),
                     Template(appId: "weekly-video", emoji: "🎥", name: "Weekly video", blurb: "A rotating weekly video with reminders")]
        }
        items.append(Template(appId: nil, emoji: "💬", name: "Just chat", blurb: "A plain chat space, no app"))
        return items
    }

    private var examples: [Example] {
        if changing != nil {
            return [Example(label: "Add a leaderboard", prompt: "Add a leaderboard that ranks everyone, with a little trophy for the leader."),
                    Example(label: "Weekly reminders", prompt: "Remind whoever needs to act every Friday at 5pm."),
                    Example(label: "Bigger buttons", prompt: "Make the buttons bigger and easier to tap, with more emoji."),
                    Example(label: "Undo", prompt: "Add an undo for the last action.")]
        }
        return [Example(label: "Footy tipping", prompt: "Footy tipping for the boys, $10 a week, ladder and a wooden spoon"),
                Example(label: "Secret Santa", prompt: "Secret Santa: everyone joins, draw names privately, $50 limit, wishlist for each person"),
                Example(label: "Trip planner + kitty", prompt: "Trip planner with an itinerary, a shared kitty, who owes who, and a packing list"),
                Example(label: "Who's driving", prompt: "Who's driving this weekend: rotate drivers fairly, track seats and who's in each car")]
    }

    private var compose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                if let changing, let appRef = changing.app {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        HStack(spacing: Theme.Spacing.m) {
                            EmojiBadge(emoji: appRef.emoji, size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appRef.name).font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                                Text("Starting point · v\(appRef.version)").font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                            }
                        }
                        if !appRef.description.isEmpty {
                            Text(appRef.description).font(Theme.Fonts.bodySmall).foregroundStyle(Theme.muted)
                        }
                        Text("Its state is kept when you publish the change.")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    .card()
                } else {
                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start from a template").font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                            Text(remixes ? "Tap one to remix it with your description below ✦"
                                         : "Tap one to add it as-is, or describe a twist below first to remix it.")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(remixes ? Theme.accent : Theme.muted)
                                .animation(.easeOut(duration: 0.2), value: remixes)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(templates) { template in
                                TemplateTile(emoji: template.emoji, name: template.name, blurb: template.blurb,
                                             busy: creating == template.id,
                                             remix: remixes && template.appId != nil) {
                                    pickTemplate(template)
                                }
                                .disabled(creating != nil)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    Text(changing == nil ? "Or describe it" : "What should change?")
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.text)
                    TextField(changing == nil ? "Footy tipping for the boys, $10 a week, ladder and a wooden spoon"
                                              : "Add a handicap column and a ladder…",
                              text: $prompt, axis: .vertical)
                        .lineLimit(4...8)
                        .focused($promptFocused)
                        .shoutField()
                    FlowLayout(spacing: 8) {
                        ForEach(examples) { example in
                            Button(example.label) {
                                Haptics.light()
                                prompt = example.prompt
                            }
                            .buttonStyle(.shoutCapsule)
                        }
                    }
                }
            }
            .padding(Theme.Spacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button { build() } label: {
                Text(changing == nil ? "Build it ✦" : "Rebuild it ✦")
            }
            .buttonStyle(.shoutPrimary)
            .disabled(trimmedPrompt.count < 4)
            .padding(Theme.Spacing.l)
            .background(Theme.bg)
        }
    }

    // MARK: Result

    private func result(_ draft: Draft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                HStack(spacing: Theme.Spacing.m) {
                    TextField("✨", text: $emoji)
                        .font(.system(size: 34))
                        .multilineTextAlignment(.center)
                        .frame(width: 60, height: 60)
                        .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .onChange(of: emoji) { _, value in
                            if let first = value.firstEmoji, first != value { emoji = first }
                        }
                    TextField("Name", text: $name)
                        .font(Theme.Fonts.title)
                        .shoutField()
                }
                if !draft.description.isEmpty {
                    Text(draft.description).font(Theme.Fonts.bodySmall).foregroundStyle(Theme.muted)
                }

                PreviewCard(draft: draft, base: app.baseURL)
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.6 }

                let tools = draft.tools.runnable
                if !tools.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("What it can do").font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                        FlowLayout(spacing: 6) {
                            ForEach(tools) { tool in
                                HStack(spacing: 4) {
                                    ToolIcon(icon: tool.icon, size: 11).foregroundStyle(Theme.accent)
                                    Text(tool.title)
                                }
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.surface2, in: Capsule())
                            }
                        }
                    }
                }

                PlaytestBadge(playtest: draft.playtest)
            }
            .padding(Theme.Spacing.l)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: Theme.Spacing.m) {
                Button("Try again") {
                    withAnimation { phase = .compose }
                }
                .buttonStyle(.shoutSecondary)
                .frame(maxWidth: 140)
                Button {
                    publish(draft)
                } label: {
                    HStack {
                        if publishing { ProgressView().tint(Theme.accentText) }
                        Text(changing == nil ? "Publish to \(groupName)" : "Update \(changing?.name ?? "space")")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(.shoutPrimary)
                .disabled(publishing)
            }
            .padding(Theme.Spacing.l)
            .background(Theme.bg)
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer()
            Text("🛠️").font(.system(size: 48))
            Text("That build didn't work out")
                .font(Theme.Fonts.title)
                .foregroundStyle(Theme.text)
            Text(message)
                .font(Theme.Fonts.bodySmall)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button("Try again") { withAnimation { phase = .compose } }
                .buttonStyle(.shoutPrimary)
                .padding(.horizontal, Theme.Spacing.xxl)
            Spacer()
        }
        .padding(Theme.Spacing.l)
    }

    // MARK: Work

    private func pickTemplate(_ template: Template) {
        Haptics.light()
        guard let appId = template.appId else {
            chatName = ""
            askChatName = true
            return
        }
        if remixes {
            build(templateId: appId, label: "\(template.emoji) \(template.name)")
            return
        }
        creating = appId
        Task {
            do {
                let space = try await store.createSpace(name: nil, emoji: nil, appId: appId)
                Haptics.success()
                onPublished(space)
                dismiss()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            creating = nil
        }
    }

    private func createPlainChat() {
        let trimmed = chatName.trimmingCharacters(in: .whitespacesAndNewlines)
        creating = "chat"
        Task {
            do {
                let space = try await store.createSpace(name: trimmed.isEmpty ? "Chat" : trimmed, emoji: "💬", appId: nil)
                Haptics.success()
                onPublished(space)
                dismiss()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            creating = nil
        }
    }

    /// Builds a draft from the description; with `templateId`, remixes that template.
    private func build(templateId: String? = nil, label: String? = nil) {
        let text = trimmedPrompt
        guard !text.isEmpty else { return }
        promptFocused = false
        Haptics.medium()
        remixLabel = templateId == nil ? nil : label
        withAnimation { phase = .building(started: Date()) }
        let api = app.api
        let groupId = store.groupId
        let spaceId = changing?.id
        let theme = colorScheme == .dark ? "dark" : "light"
        buildTask = Task {
            do {
                let draft = try await api.createDraft(groupId: groupId, prompt: text, spaceId: spaceId,
                                                      templateId: templateId, theme: theme)
                guard !Task.isCancelled else { return }
                name = changing?.name ?? draft.name
                emoji = changing?.emoji ?? draft.emoji
                Haptics.success()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { phase = .result(draft) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                Haptics.error()
                withAnimation { phase = .failed(error.userMessage) }
            }
        }
    }

    private func cancelBuild() {
        buildTask?.cancel()
        buildTask = nil
        if isBuilding { phase = .compose }
    }

    private func publish(_ draft: Draft) {
        publishing = true
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let space = try await app.api.publishDraft(groupId: store.groupId, draftId: draft.id, spaceId: changing?.id,
                                                           name: trimmedName.isEmpty ? nil : trimmedName, emoji: emoji.firstEmoji)
                store.upsert(space)
                Haptics.success()
                ToastCenter.shared.show(changing == nil ? "\(space.emoji) \(space.name) is live" : "Updated ✓", style: .good)
                onPublished(space)
                dismiss()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            publishing = false
        }
    }
}

// MARK: - Pieces

private struct TemplateTile: View {
    let emoji: String
    let name: String
    let blurb: String
    let busy: Bool
    /// Tapping remixes it (there's a description) rather than adding it as-is.
    var remix = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(emoji).font(.system(size: 28))
                    Spacer()
                    if busy {
                        ProgressView()
                    } else if remix {
                        Text("Remix ✦")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.aiGradient, in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                Text(name).font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                Text(blurb)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2, reservesSpace: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: Theme.Spacing.m)
            .overlay {
                if remix {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.aiGradient, lineWidth: 1.5)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: remix)
        }
        .buttonStyle(.plain)
        .accessibilityHint(remix ? "Remixes this template with your description" : "Adds it as-is")
    }
}

/// Steps that tick over while the draft builds: Designing the state → Writing the actions →
/// Drawing the page → Bots are playtesting… (the last one waits for the server).
private struct BuildingView: View {
    let started: Date
    let changing: Bool
    /// "⛳ Golf" when remixing a template.
    var remixing: String? = nil
    var onCancel: () -> Void

    private static let steps = ["Designing the state", "Writing the actions", "Drawing the page", "Bots are playtesting…"]
    /// Seconds after which each step (except the last) shows as done. Real builds take
    /// 1–5 minutes; the last step keeps spinning until the server answers.
    private static let doneAt: [TimeInterval] = [20, 55, 95]

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var body: some View {
        TimelineView(.periodic(from: started, by: 0.5)) { context in
            let elapsed = context.date.timeIntervalSince(started)
            let current = Self.doneAt.firstIndex { elapsed < $0 } ?? Self.steps.count - 1
            VStack(spacing: Theme.Spacing.xl) {
                Spacer()
                ZStack {
                    AnimatedGradient()
                        .clipShape(Circle())
                        .frame(width: 140, height: 140)
                        .blur(radius: 18)
                    Text("✦")
                        .font(.system(size: 54, weight: .bold))
                        .foregroundStyle(Theme.aiGradient)
                }
                Text(changing ? "Reworking your app" : remixing.map { "Remixing \($0)" } ?? "Building your space")
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.text)

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                        HStack(spacing: Theme.Spacing.m) {
                            ZStack {
                                if index < current {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.good)
                                        .transition(.scale.combined(with: .opacity))
                                } else if index == current {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Circle().strokeBorder(Theme.border, lineWidth: 2).frame(width: 18, height: 18)
                                }
                            }
                            .frame(width: 24, height: 24)
                            Text(step)
                                .font(.system(size: 17, weight: index == current ? .semibold : .regular, design: .rounded))
                                .foregroundStyle(index <= current ? Theme.text : Theme.muted)
                        }
                        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: current)
                    }
                }
                .padding(Theme.Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AnimatedGradient()
                        .opacity(0.35)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                )
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .padding(.horizontal, Theme.Spacing.l)

                Text(elapsed < 150 ? "Usually 1–5 minutes. Keep Shout open while it builds." : "Still going — bots are being thorough · \(Self.clock(elapsed))")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                    .contentTransition(.numericText())
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.shoutCapsule)
                    .padding(.bottom, Theme.Spacing.l)
            }
        }
    }
}

/// Interactive preview of the draft's page in a rounded card.
private struct PreviewCard: View {
    let draft: Draft
    let base: String

    @State private var loading = true
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.surface
            if let url = ServerConfig.resolve(draft.previewUrl, base: base), !draft.previewUrl.isEmpty {
                ShoutWebView(url: url, reloadKey: draft.id,
                             onLoadingChange: { loading = $0 },
                             onError: { error = $0 })
                if loading { ProgressView() }
                if let error {
                    Text("Preview didn't load: \(error)")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                        .padding()
                }
            } else {
                VStack(spacing: 6) {
                    Text(draft.emoji).font(.system(size: 40))
                    Text("Preview unavailable — publish to try it.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Text("Preview")
                .font(Theme.Fonts.captionBold)
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Theme.accent, in: Capsule())
                .padding(10)
        }
    }
}

/// "✓ 40 bot moves, no crashes" or the errors.
struct PlaytestBadge: View {
    let playtest: Playtest
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if playtest.ok && playtest.errors.isEmpty {
                Label("\(playtest.moves) bot moves, no crashes", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.good)
            } else {
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    HStack {
                        Label("\(playtest.errors.count) \(playtest.errors.count == 1 ? "problem" : "problems") in \(playtest.moves) bot moves",
                              systemImage: "exclamationmark.triangle.fill")
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.bad)
                }
                .buttonStyle(.plain)
                if expanded {
                    ForEach(Array(playtest.errors.enumerated()), id: \.offset) { _, error in
                        Text("• \(error)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((playtest.ok && playtest.errors.isEmpty ? Theme.good : Theme.bad).opacity(0.1),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
    }
}
