import PhotosUI
import SwiftUI

/// Everything under the messages: whisper card, `/` picker, action chips, upload bar and
/// the composer. Also presents the action form.
struct ChatInputArea: View {
    let store: GroupStore
    let space: Space
    let isLounge: Bool
    @Bindable var composer: ComposerModel
    /// Asks the host to make room (the space sheet raises itself from peek to half).
    var onNeedsRoom: () -> Void = {}
    /// Hide chips (e.g. when the host shows them elsewhere).
    var showChips = true

    @Environment(AppModel.self) private var app

    private var chipTools: [Tool] { isLounge ? [] : space.tools.chipTools }

    private var commandEntries: [CommandEntry] {
        if isLounge {
            return store.toolsBySpace.flatMap { pair in pair.tools.map { CommandEntry(space: pair.space, tool: $0) } }
        }
        return space.tools.runnable.map { CommandEntry(space: space, tool: $0) }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            if let whisper = composer.whisper {
                WhisperCard(
                    state: whisper,
                    toolTitle: toolTitle(for:),
                    spaceLabel: actionSpaceLabel(for:),
                    agentName: store.agentName,
                    onShare: share,
                    onDismiss: { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { composer.whisper = nil } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if composer.showCommands {
                CommandPicker(entries: commandEntries.filter { $0.matches(composer.commandQuery) }, grouped: isLounge) { entry in
                    composer.text = ""
                    run(entry.tool, in: entry.space.id)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let candidates = mentionCandidates {
                MentionPicker(candidates: candidates) { candidate in
                    Haptics.selection()
                    composer.text = Mentions.insert(candidate.name, into: composer.text)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showChips, !chipTools.isEmpty, !composer.askMode {
                ActionChipsRow(tools: chipTools) { tool in run(tool, in: space.id) }
            }

            if let progress = composer.uploadProgress {
                UploadBar(label: composer.uploadLabel, progress: progress) { composer.cancelUpload() }
            }

            ComposerBar(composer: composer, agentName: store.agentName, onSend: send, onFocus: onNeedsRoom, onTyping: {
                store.userIsTyping(in: space.id)
            })
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.s)
        .background(Theme.bg)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: composer.showCommands)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: composer.whisper?.id)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: mentionCandidates?.map(\.id))
        .photosPicker(isPresented: $composer.pickerShown, selection: $composer.pickedItem,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: composer.pickedItem) { _, item in
            if let item { upload(item) }
        }
        .onChange(of: composer.showCommands) { _, showing in
            if showing { onNeedsRoom() }
        }
        .onChange(of: mentionCandidates != nil) { _, showing in
            if showing { onNeedsRoom() }
        }
        .sheet(item: $composer.formTarget) { target in
            ActionFormView(store: store, spaceId: target.spaceId, tool: target.tool)
                .environment(app)
        }
    }

    /// `@` suggestions for what's being typed: the agent first, then members.
    private var mentionCandidates: [MentionCandidate]? {
        guard let query = composer.mentionQuery else { return nil }
        let candidates = store.mentionCandidates(query)
        return candidates.isEmpty ? nil : candidates
    }

    // MARK: Actions

    /// Title for a whisper action; `space` (when the server says where it ran) picks the app.
    private func toolTitle(for action: WhisperAction) -> String {
        let tools: [Tool]
        if let spaceId = action.space, let actedIn = store.space(spaceId) {
            tools = actedIn.tools
        } else {
            tools = isLounge ? store.toolsBySpace.flatMap { $0.tools } : space.tools
        }
        return tools.first { $0.name == action.name }?.title ?? action.name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// "⛳ Golf" when an action ran in a different space than this chat.
    private func actionSpaceLabel(for action: WhisperAction) -> String? {
        guard let spaceId = action.space, spaceId != space.id, let actedIn = store.space(spaceId) else { return nil }
        return "\(actedIn.emoji) \(actedIn.name)"
    }

    /// Chip / command tap: no params → run now; else open the action form.
    private func run(_ tool: Tool, in spaceId: String) {
        Haptics.light()
        guard !tool.hasParams else {
            composer.formTarget = ActionFormTarget(spaceId: spaceId, tool: tool)
            return
        }
        Task {
            do {
                try await store.act(tool.name, params: [:], in: spaceId)
                Haptics.success()
                ToastCenter.shared.done()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    private func send() {
        let text = composer.trimmed
        guard !text.isEmpty else { return }

        if composer.askMode {
            composer.text = ""
            onNeedsRoom()
            ask(text)
            return
        }

        if composer.showCommands {
            let matches = commandEntries.filter { $0.matches(composer.commandQuery) }
            if let first = matches.first {
                composer.text = ""
                run(first.tool, in: first.space.id)
                return
            }
        }

        composer.text = ""
        store.send(text: text, in: space.id)
    }

    private func ask(_ question: String) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            composer.whisper = WhisperState(question: question)
        }
        let id = composer.whisper?.id
        Task {
            do {
                let whisper = try await store.ask(question, in: space.id)
                guard composer.whisper?.id == id else { return }
                composer.whisper?.phase = .answered(whisper)
                if whisper.actions.contains(where: { !$0.ok }) { Haptics.warning() } else { Haptics.success() }
            } catch {
                guard composer.whisper?.id == id else { return }
                composer.whisper?.phase = .failed(error.userMessage)
                Haptics.error()
            }
        }
    }

    private func share() {
        guard case .answered(let whisper) = composer.whisper?.phase else { return }
        composer.whisper?.sharing = true
        Task {
            do {
                try await store.share(whisper, in: space.id)
                Haptics.success()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { composer.whisper = nil }
            } catch {
                composer.whisper?.sharing = false
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    private func upload(_ item: PhotosPickerItem) {
        composer.uploadTask?.cancel()
        composer.uploadLabel = "Preparing…"
        composer.uploadProgress = 0
        let api = app.api
        let groupId = store.groupId
        let spaceId = space.id
        composer.uploadTask = Task {
            do {
                let picked = try await MediaPipeline.load(item)
                try Task.checkCancellation()
                composer.uploadLabel = picked.type == "video" ? "Uploading video…" : "Uploading photo…"
                let media = try await MediaPipeline.upload(picked, groupId: groupId, api: api) { fraction in
                    composer.uploadProgress = fraction
                }
                try Task.checkCancellation()
                store.send(text: "", media: media, in: spaceId)
            } catch is CancellationError {
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            composer.uploadProgress = nil
            composer.pickedItem = nil
            composer.uploadTask = nil
        }
    }
}

// MARK: - Composer bar

/// `＋`, text field, `✦` toggle, send. With ✦ on the field tints and send becomes **Ask**.
struct ComposerBar: View {
    @Bindable var composer: ComposerModel
    var agentName = "Shout"
    var onSend: () -> Void
    var onFocus: () -> Void
    var onTyping: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.s) {
            Button {
                Haptics.light()
                composer.pickerShown = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(composer.askMode ? Theme.muted : Theme.text)
                    .frame(width: 38, height: 38)
                    .background(Theme.surface2, in: Circle())
            }
            .disabled(composer.askMode || composer.uploadProgress != nil)
            .accessibilityLabel("Add photo or video")

            HStack(alignment: .bottom, spacing: 4) {
                TextField(composer.askMode ? "Ask \(agentName) privately…" : "Message", text: $composer.text, axis: .vertical)
                    .font(Theme.Fonts.body)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.vertical, 9)
                    .padding(.leading, 14)
                    .onSubmit(onSend)

                Button {
                    Haptics.selection()
                    withAnimation(.easeOut(duration: 0.2)) { composer.askMode.toggle() }
                } label: {
                    Text("✦")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(composer.askMode ? Theme.accentText : Theme.accent)
                        .frame(width: 30, height: 30)
                        .background(composer.askMode ? Theme.accent : Color.clear, in: Circle())
                }
                .padding(.trailing, 4)
                .padding(.bottom, 4)
                .accessibilityLabel(composer.askMode ? "Private ask on" : "Ask \(agentName) privately")
            }
            .background(composer.askMode ? Theme.accent.opacity(0.08) : Theme.surface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(composer.askMode ? Theme.accent.opacity(0.5) : Theme.border, lineWidth: 1))

            sendButton
        }
        .onChange(of: focused) { _, isFocused in if isFocused { onFocus() } }
        .onChange(of: composer.text) { _, text in
            if !composer.askMode, !text.isEmpty, !text.hasPrefix("/") { onTyping() }
        }
    }

    @ViewBuilder
    private var sendButton: some View {
        let disabled = composer.trimmed.isEmpty
        if composer.askMode {
            Button(action: onSend) {
                Text("Ask")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(Theme.accent.opacity(disabled ? 0.4 : 1), in: Capsule())
            }
            .disabled(disabled)
        } else {
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 38, height: 38)
                    .background(Theme.accent.opacity(disabled ? 0.4 : 1), in: Circle())
            }
            .disabled(disabled)
            .accessibilityLabel("Send")
        }
    }
}

// MARK: - Chips, commands, upload

/// Tools with `chip: true` (else the first three non-system tools) as icon + title capsules.
struct ActionChipsRow: View {
    let tools: [Tool]
    var onTap: (Tool) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(tools) { tool in
                    Button { onTap(tool) } label: {
                        HStack(spacing: 6) {
                            ToolIcon(icon: tool.icon, size: 13)
                                .foregroundStyle(Theme.accent)
                            Text(tool.title).lineLimit(1)
                        }
                    }
                    .buttonStyle(.shoutCapsule)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 36)
    }
}

/// The `/` list: this space's tools, or in the lounge every space's tools grouped by space.
struct CommandPicker: View {
    let entries: [CommandEntry]
    let grouped: Bool
    var onPick: (CommandEntry) -> Void

    private struct CommandGroup: Identifiable {
        let space: Space
        var entries: [CommandEntry]
        var id: String { space.id }
    }

    private var groups: [CommandGroup] {
        var result: [CommandGroup] = []
        for entry in entries {
            if let index = result.firstIndex(where: { $0.space.id == entry.space.id }) {
                result[index].entries.append(entry)
            } else {
                result.append(CommandGroup(space: entry.space, entries: [entry]))
            }
        }
        return result
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if entries.isEmpty {
                    Text(grouped ? "No actions yet — add a space with an app." : "No matching actions.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                        .padding(Theme.Spacing.l)
                } else if grouped {
                    ForEach(groups) { group in
                        Text("\(group.space.emoji) \(group.space.name)")
                            .font(Theme.Fonts.captionBold)
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, Theme.Spacing.l)
                            .padding(.top, Theme.Spacing.m)
                            .padding(.bottom, 4)
                        ForEach(group.entries) { entry in row(entry) }
                    }
                } else {
                    ForEach(entries) { entry in row(entry) }
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private func row(_ entry: CommandEntry) -> some View {
        Button { onPick(entry) } label: {
            HStack(spacing: Theme.Spacing.m) {
                ToolIcon(icon: entry.tool.icon, size: 15)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("/\(entry.tool.name)")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.text)
                    Text(entry.tool.description.isEmpty ? entry.tool.title : entry.tool.description)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// `@` suggestions above the composer: the agent first (✦ avatar), then members.
struct MentionPicker: View {
    let candidates: [MentionCandidate]
    var onPick: (MentionCandidate) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(candidates) { candidate in
                    Button { onPick(candidate) } label: {
                        HStack(spacing: Theme.Spacing.m) {
                            switch candidate.kind {
                            case .agent:
                                AgentAvatar(emoji: candidate.emoji, size: 30)
                            case .member:
                                Avatar(name: candidate.name, color: candidate.color, url: candidate.avatarUrl, size: 30)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(candidate.name)
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(candidate.kind == .agent ? Theme.accent : Theme.text)
                                if candidate.kind == .agent {
                                    Text("The group's agent: it answers when you @mention it")
                                        .font(Theme.Fonts.caption)
                                        .foregroundStyle(Theme.muted)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, Theme.Spacing.l)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mention \(candidate.name)")
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 230)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

struct UploadBar: View {
    let label: String
    let progress: Double
    var onCancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            ProgressView(value: max(0.02, min(progress, 1)))
                .tint(Theme.accent)
            Text(label)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
                .fixedSize()
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
            }
            .accessibilityLabel("Cancel upload")
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 8)
        .background(Theme.surface, in: Capsule())
    }
}
