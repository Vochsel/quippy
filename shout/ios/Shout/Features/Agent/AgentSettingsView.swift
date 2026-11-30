import SwiftUI

/// AGENT.md "Agent settings" (Group info → "✦ <name>"): name + emoji, mode, allowed sites,
/// the Vault, scheduled tasks, recent activity and the agent's memory.
struct AgentSettingsView: View {
    let store: GroupStore

    @Environment(AppModel.self) private var app

    @State private var settings: AgentSettings?
    @State private var settingsError: String?
    @State private var loadingSettings = true
    @State private var name = ""
    @State private var emoji = ""
    @State private var savingIdentity = false
    @State private var newHost = ""
    @State private var hostProblem: String?

    @State private var secrets: [VaultSecret] = []
    @State private var secretsError: String?
    @State private var tasks: [AgentTask] = []
    @State private var tasksError: String?
    @State private var runs: [AgentRun] = []
    @State private var runsError: String?

    @State private var showAddSecret = false
    @State private var secretToDelete: VaultSecret?
    @State private var taskToCancel: AgentTask?
    @State private var expandedRuns: Set<String> = []

    private var agentName: String { settings?.name ?? store.agentName }
    /// The emoji field's value when it's usable as the agent's emoji (an emoji, or ✦).
    private var pickedEmoji: String? {
        if let first = emoji.firstEmoji { return first }
        let trimmed = emoji.trimmingCharacters(in: .whitespaces)
        return trimmed == "✦" ? trimmed : nil
    }
    private func mentionName(_ settings: AgentSettings) -> String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? settings.name : typed
    }
    private var identityChanged: Bool {
        guard let settings else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameChanged = !trimmed.isEmpty && trimmed != settings.name
        let emojiChanged = pickedEmoji.map { $0 != settings.emoji } ?? false
        return nameChanged || emojiChanged
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                if let settings {
                    if !settings.available {
                        HStack(alignment: .top, spacing: Theme.Spacing.s) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
                            Text("AI isn't set up on this server yet, so \(settings.name) can't run. Your settings are kept for when it is.")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.text)
                        }
                        .padding(Theme.Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                    }
                    identitySection(settings)
                    modeSection(settings)
                    sitesSection(settings)
                } else if loadingSettings {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.Spacing.xl)
                } else if let settingsError {
                    ErrorStateView(message: settingsError) { Task { await loadSettings() } }
                        .card()
                }
                vaultSection
                scheduledSection
                activitySection
                if let settings { memorySection(settings) }
            }
            .padding(Theme.Spacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .shoutBackground()
        .navigationTitle("✦ \(agentName)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll() }
        .refreshable { await loadAll() }
        .sheet(isPresented: $showAddSecret) {
            AddSecretSheet(groupId: store.groupId, agentName: agentName) {
                Task { await loadSecrets() }
            }
            .environment(app)
        }
        .confirmationDialog("Delete \(secretToDelete?.name ?? "this secret")?",
                            isPresented: Binding(get: { secretToDelete != nil }, set: { if !$0 { secretToDelete = nil } }),
                            titleVisibility: .visible, presenting: secretToDelete) { secret in
            Button("Delete secret", role: .destructive) { delete(secret) }
        } message: { _ in
            Text("\(agentName) won't be able to use it any more. Tasks that need it will fail.")
        }
        .confirmationDialog("Cancel this task?",
                            isPresented: Binding(get: { taskToCancel != nil }, set: { if !$0 { taskToCancel = nil } }),
                            titleVisibility: .visible, presenting: taskToCancel) { task in
            Button("Cancel task", role: .destructive) { cancel(task) }
            Button("Keep it", role: .cancel) {}
        } message: { task in
            Text("“\(task.prompt)” won't run again.")
        }
    }

    // MARK: Identity & mode

    private func identitySection(_ settings: AgentSettings) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                ZStack {
                    Circle().fill(Theme.aiGradient)
                    TextField("✦", text: $emoji)
                        .font(.system(size: 30))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .onChange(of: emoji) { _, value in
                            // Keep the newest character typed (tapping in and typing replaces it).
                            if value.count > 1, let last = value.last { emoji = String(last) }
                        }
                }
                .frame(width: 64, height: 64)
                .accessibilityLabel("Agent emoji")

                VStack(alignment: .leading, spacing: 4) {
                    Text("Name").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                    TextField("Shout", text: $name)
                        .font(Theme.Fonts.headline)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { saveIdentity() }
                        .shoutField()
                }
            }
            Text("People talk to it with @\(mentionName(settings)) in any chat.")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
            if identityChanged || savingIdentity {
                Button(action: saveIdentity) {
                    HStack {
                        if savingIdentity { ProgressView().tint(Theme.accentText) }
                        Text("Save")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.shoutCapsuleFilled)
                .disabled(savingIdentity)
                .transition(.opacity)
            }
        }
        .card()
        .animation(.easeOut(duration: 0.2), value: identityChanged)
    }

    private func modeSection(_ settings: AgentSettings) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Mode")
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Picker("Mode", selection: Binding(get: { settings.mode }, set: { setMode($0) })) {
                    ForEach(AgentMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.mode.blurb)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
            }
            .card()
        }
    }

    // MARK: Allowed sites

    private func sitesSection(_ settings: AgentSettings) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Allowed sites", trailing: settings.allowedHosts.isEmpty ? "Any site" : "\(settings.allowedHosts.count)")
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if settings.allowedHosts.isEmpty {
                    Text("Its computer may read any site. It only ever acts (books, buys, submits) on a site someone approves in the chat.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(settings.allowedHosts, id: \.self) { host in
                            HStack(spacing: Theme.Spacing.m) {
                                Image(systemName: "globe").foregroundStyle(Theme.accent)
                                Text(host)
                                    .font(.system(size: 15, design: .monospaced))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button { removeHost(host) } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(host)")
                            }
                            .padding(.vertical, 9)
                            if host != settings.allowedHosts.last { Divider().overlay(Theme.border) }
                        }
                    }
                    Text("Its computer can only open these sites.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                HStack(spacing: Theme.Spacing.s) {
                    TextField("moorepark.example", text: $newHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit { addHost() }
                        .shoutField()
                    Button("Add", action: addHost)
                        .buttonStyle(.shoutCapsuleFilled)
                        .disabled(newHost.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let hostProblem {
                    Text(hostProblem).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                }
            }
            .card()
        }
    }

    // MARK: Vault

    private var vaultSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Vault", trailing: secrets.isEmpty ? nil : "\(secrets.count)")
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("Member numbers, logins and the like. \(agentName) can type them into a site but can never read them, and nobody can view a value again once it's saved.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
                if let secretsError {
                    Text(secretsError).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                }
                if !secrets.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(secrets) { secret in
                            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                                Image(systemName: "key.fill")
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 22)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(secret.name)
                                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.text)
                                    if !secret.description.isEmpty {
                                        Text(secret.description).font(Theme.Fonts.caption).foregroundStyle(Theme.text.opacity(0.8))
                                    }
                                    Text(secretMeta(secret)).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Text("••••••").font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.muted)
                                    .accessibilityHidden(true)
                                Button { secretToDelete = secret } label: {
                                    Image(systemName: "trash").foregroundStyle(Theme.bad)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete \(secret.name)")
                            }
                            .padding(.vertical, 9)
                            if secret.id != secrets.last?.id { Divider().overlay(Theme.border) }
                        }
                    }
                }
                Button {
                    Haptics.light()
                    showAddSecret = true
                } label: {
                    Label("Add a secret", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.shoutCapsule)
            }
            .card()
        }
    }

    private func secretMeta(_ secret: VaultSecret) -> String {
        var parts: [String] = []
        if let by = secret.createdBy { parts.append("Added by \(store.isMe(by) ? "you" : store.name(of: by))") }
        if secret.createdAt > 0 { parts.append(Formatting.dayLabel(Formatting.date(ms: secret.createdAt))) }
        return parts.isEmpty ? "Saved" : parts.joined(separator: " · ")
    }

    // MARK: Scheduled

    private var scheduledSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Scheduled", trailing: tasks.isEmpty ? nil : "\(tasks.count)")
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if let tasksError {
                    Text(tasksError).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                } else if tasks.isEmpty {
                    Text("Nothing scheduled. Ask “@\(agentName) check tee times every Thursday at 9” and it'll show up here.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                ForEach(tasks) { task in
                    HStack(alignment: .top, spacing: Theme.Spacing.m) {
                        Image(systemName: "clock.fill").foregroundStyle(Theme.accent).frame(width: 22).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.prompt.isEmpty ? "Task" : task.prompt)
                                .font(Theme.Fonts.bodySmall)
                                .foregroundStyle(Theme.text)
                                .lineLimit(3)
                            Text(taskMeta(task)).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button { taskToCancel = task } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancel task")
                    }
                    .padding(.vertical, 4)
                    if task.id != tasks.last?.id { Divider().overlay(Theme.border) }
                }
            }
            .card()
        }
    }

    private func taskMeta(_ task: AgentTask) -> String {
        var parts = [task.schedule.label]
        if let next = task.next, next > 0 { parts.append("next \(Formatting.relative(Formatting.date(ms: next)))") }
        if let space = store.space(task.spaceId) { parts.append("\(space.emoji) \(space.isLounge ? "Lounge" : space.name)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Activity

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Activity")
            VStack(alignment: .leading, spacing: 0) {
                if let runsError {
                    Text(runsError).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                } else if runs.isEmpty {
                    Text("Nothing yet. Everything \(agentName) does, and every secret it uses, shows up here.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                ForEach(runs.prefix(40)) { run in
                    runRow(run)
                    if run.id != runs.prefix(40).last?.id { Divider().overlay(Theme.border) }
                }
            }
            .card()
        }
    }

    private func runRow(_ run: AgentRun) -> some View {
        let expanded = expandedRuns.contains(run.id)
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if expanded { expandedRuns.remove(run.id) } else { expandedRuns.insert(run.id) }
                }
            } label: {
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    Image(systemName: run.steps.contains(where: { !$0.ok }) ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(run.steps.contains(where: { !$0.ok }) ? Theme.bad : Theme.good)
                        .frame(width: 22)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.summary.isEmpty ? "Run" : run.summary)
                            .font(Theme.Fonts.bodySmall)
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .lineLimit(expanded ? nil : 2)
                        Text(runMeta(run)).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    if !run.steps.isEmpty {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 4)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded, !run.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: step.ok ? "checkmark" : "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(step.ok ? Theme.good : Theme.bad)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.tool)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.text)
                                if !step.detail.isEmpty {
                                    Text(step.detail)
                                        .font(Theme.Fonts.caption)
                                        .foregroundStyle(Theme.muted)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                .padding(Theme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                .padding(.leading, 34)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 9)
    }

    private func runMeta(_ run: AgentRun) -> String {
        var parts: [String] = []
        let trigger = Self.triggerLabel(run.trigger)
        if !trigger.isEmpty { parts.append(trigger) }
        if let by = run.by, !by.isEmpty, by != "system" { parts.append(store.isMe(by) ? "you" : store.name(of: by)) }
        if run.at > 0 { parts.append(Formatting.relative(Formatting.date(ms: run.at))) }
        if let spaceId = run.spaceId, let space = store.space(spaceId) {
            parts.append("\(space.emoji) \(space.isLounge ? "Lounge" : space.name)")
        }
        return parts.joined(separator: " · ")
    }

    private static func triggerLabel(_ trigger: String) -> String {
        switch trigger {
        case "mention": return "Mentioned"
        case "ask": return "Private ask"
        case "offer": return "Offer accepted"
        case "task", "schedule", "scheduled": return "Scheduled"
        case "approval", "approve", "approved": return "Approved"
        case "reaction", "react": return "Reaction"
        case "": return ""
        default: return trigger.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    // MARK: Memory

    private func memorySection(_ settings: AgentSettings) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "Memory", trailing: settings.memory.isEmpty ? nil : "\(settings.memory.count)")
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                if settings.memory.isEmpty {
                    Text("No notes yet. \(agentName) jots down things worth remembering about the group as it helps.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                } else {
                    ForEach(Array(settings.memory.enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("✦").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.aiGradient)
                            Text(note)
                                .font(Theme.Fonts.bodySmall)
                                .foregroundStyle(Theme.text)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    // MARK: Loading

    private func loadAll() async {
        async let a: Void = loadSettings()
        async let b: Void = loadSecrets()
        async let c: Void = loadTasks()
        async let d: Void = loadActivity()
        _ = await (a, b, c, d)
    }

    private func loadSettings() async {
        do {
            let loaded = try await app.api.agentSettings(groupId: store.groupId)
            apply(loaded)
            settingsError = nil
        } catch is CancellationError {
        } catch {
            if settings == nil { settingsError = Self.message(for: error, what: "Agent settings") }
        }
        loadingSettings = false
    }

    private func loadSecrets() async {
        do {
            secrets = try await app.api.secrets(groupId: store.groupId)
            secretsError = nil
        } catch is CancellationError {
        } catch {
            secretsError = Self.message(for: error, what: "The vault")
        }
    }

    private func loadTasks() async {
        do {
            tasks = try await app.api.agentTasks(groupId: store.groupId).sorted { ($0.next ?? .infinity) < ($1.next ?? .infinity) }
            tasksError = nil
        } catch is CancellationError {
        } catch {
            tasksError = Self.message(for: error, what: "Scheduled tasks")
        }
    }

    private func loadActivity() async {
        do {
            runs = try await app.api.agentActivity(groupId: store.groupId)
            runsError = nil
        } catch is CancellationError {
        } catch {
            runsError = Self.message(for: error, what: "Activity")
        }
    }

    /// A 404 means an older server without the agent.
    private static func message(for error: Error, what: String) -> String {
        if let api = error as? APIError, case .server(let status, _) = api, status == 404 {
            return "\(what) isn't available on this server yet."
        }
        return error.userMessage
    }

    private func apply(_ loaded: AgentSettings) {
        let previous = settings
        settings = loaded
        // Keep what's being typed unless it still matches what we had.
        if previous == nil || name == previous?.name { name = loaded.name }
        if previous == nil || emoji == previous?.emoji { emoji = loaded.emoji }
        if var agent = store.agent {
            agent.name = loaded.name
            agent.emoji = loaded.emoji
            // The live info says "off" while the server has no AI, whatever the setting.
            agent.rawMode = loaded.available ? loaded.rawMode : AgentMode.off.rawValue
            store.agent = agent
        }
    }

    // MARK: Changes

    private func saveIdentity() {
        guard let settings, identityChanged, !savingIdentity else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = trimmed.isEmpty || trimmed == settings.name ? nil : trimmed
        let newEmoji = pickedEmoji == settings.emoji ? nil : pickedEmoji
        guard newName != nil || newEmoji != nil else { return }
        savingIdentity = true
        Task {
            do {
                let updated = try await app.api.updateAgent(groupId: store.groupId, name: newName, emoji: newEmoji)
                var next = updated ?? settings
                if updated == nil {
                    if let newName { next.name = newName }
                    if let newEmoji { next.emoji = newEmoji }
                }
                name = next.name
                emoji = next.emoji
                apply(next)
                Haptics.success()
                ToastCenter.shared.show("Saved", style: .good, duration: 1.2)
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            savingIdentity = false
        }
    }

    private func setMode(_ mode: AgentMode) {
        guard let previous = settings, previous.mode != mode else { return }
        Haptics.selection()
        var optimistic = previous
        optimistic.rawMode = mode.rawValue
        apply(optimistic)
        Task {
            do {
                if let updated = try await app.api.updateAgent(groupId: store.groupId, mode: mode) { apply(updated) }
            } catch {
                apply(previous)
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    private func addHost() {
        guard let settings else { return }
        guard let host = AgentSettings.normalizedHost(newHost) else {
            hostProblem = "That doesn't look like a site — try something like moorepark.example."
            Haptics.error()
            return
        }
        hostProblem = nil
        guard !settings.allowedHosts.contains(host) else { newHost = ""; return }
        updateHosts(settings.allowedHosts + [host]) { newHost = "" }
    }

    private func removeHost(_ host: String) {
        guard let settings else { return }
        Haptics.light()
        updateHosts(settings.allowedHosts.filter { $0 != host })
    }

    private func updateHosts(_ hosts: [String], onSuccess: @escaping () -> Void = {}) {
        guard let previous = settings else { return }
        var optimistic = previous
        optimistic.allowedHosts = hosts
        withAnimation(.easeInOut(duration: 0.2)) { settings = optimistic }
        Task {
            do {
                let updated = try await app.api.updateAgent(groupId: store.groupId, allowedHosts: hosts)
                if let updated { withAnimation(.easeInOut(duration: 0.2)) { apply(updated) } }
                onSuccess()
            } catch {
                withAnimation(.easeInOut(duration: 0.2)) { settings = previous }
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    private func delete(_ secret: VaultSecret) {
        Task {
            do {
                try await app.api.deleteSecret(groupId: store.groupId, name: secret.name)
                withAnimation { secrets.removeAll { $0.name == secret.name } }
                Haptics.success()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    private func cancel(_ task: AgentTask) {
        Task {
            do {
                try await app.api.cancelTask(groupId: store.groupId, taskId: task.id)
                withAnimation { tasks.removeAll { $0.id == task.id } }
                Haptics.success()
                ToastCenter.shared.show("Cancelled", style: .good, duration: 1.2)
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }
}

// MARK: - Add a secret

/// Name, description and a secure value field. The value is sent once and never shown again.
private struct AddSecretSheet: View {
    let groupId: String
    let agentName: String
    var onSaved: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var value = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Field?

    private enum Field { case name, description, value }

    private var normalized: String { VaultSecret.normalizedName(name) }
    private var canSave: Bool { !normalized.isEmpty && !value.isEmpty && !saving }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("Name").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        TextField("moorepark_member", text: $name)
                            .font(.system(size: 17, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { focused = .description }
                            .shoutField()
                        if !name.isEmpty, normalized != name {
                            Text(normalized.isEmpty ? "Use letters, numbers and _" : "Saved as \(normalized)")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(normalized.isEmpty ? Theme.bad : Theme.muted)
                        }
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("What is it?").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        TextField("Ben's Moore Park member number", text: $description)
                            .focused($focused, equals: .description)
                            .submitLabel(.next)
                            .onSubmit { focused = .value }
                            .shoutField()
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("Value").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        SecureField("Secret value", text: $value)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .value)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .shoutField()
                    }

                    HStack(alignment: .top, spacing: Theme.Spacing.s) {
                        Image(systemName: "lock.fill").foregroundStyle(Theme.accent)
                        Text("Encrypted on the server. Nobody can view it again: not you, not the group, and not \(agentName), which can only type it into a site by name.")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(Theme.Spacing.m)
                    .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))

                    if let error {
                        Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                    }
                }
                .padding(Theme.Spacing.l)
            }
            .scrollDismissesKeyboard(.interactively)
            .shoutBackground()
            .navigationTitle("Add a secret")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        value = ""
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save", action: save).fontWeight(.semibold).disabled(!canSave)
                    }
                }
            }
            .onAppear { focused = .name }
            .onDisappear { value = "" }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        guard canSave else { return }
        saving = true
        error = nil
        let secretName = normalized
        let secretValue = value
        let note = description.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await app.api.addSecret(groupId: groupId, name: secretName, value: secretValue, description: note)
                value = ""
                Haptics.success()
                ToastCenter.shared.show("Saved to the vault", style: .good, duration: 1.4)
                onSaved()
                dismiss()
            } catch {
                self.error = error.userMessage
                Haptics.error()
            }
            saving = false
        }
    }
}
