import SwiftUI

/// Space info: name/emoji, the pinned app and what it can do, mute, rename, archive.
struct SpaceInfoView: View {
    let store: GroupStore
    let space: Space
    @Bindable var screen: SpaceScreenModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirmArchive = false
    @State private var editingEmoji = false
    @State private var emoji = ""

    private var state: SpaceState? { store.states[space.id] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    VStack(spacing: Theme.Spacing.s) {
                        Button { editingEmoji = true; emoji = space.emoji } label: {
                            Text(space.emoji)
                                .font(.system(size: 56))
                                .frame(width: 96, height: 96)
                                .background(Theme.surface2, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Change emoji")
                        Text(space.name)
                            .font(Theme.Fonts.title)
                            .foregroundStyle(Theme.text)
                        if let summary = state?.summary, !summary.isEmpty {
                            Text(summary).font(Theme.Fonts.bodySmall).foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    if let appRef = space.app {
                        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                            HStack {
                                Text("\(appRef.emoji) \(appRef.name)")
                                    .font(Theme.Fonts.headline)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Text("v\(appRef.version) · \(appRef.source == "generated" ? "Built with ✦" : "Built-in")")
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                            if !appRef.description.isEmpty {
                                Text(appRef.description).font(Theme.Fonts.bodySmall).foregroundStyle(Theme.muted)
                            }
                            let tools = appRef.tools.runnable
                            if !tools.isEmpty {
                                Text("What it can do").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                                FlowLayout(spacing: 6) {
                                    ForEach(tools) { tool in
                                        HStack(spacing: 4) {
                                            ToolIcon(icon: tool.icon, size: 11).foregroundStyle(Theme.accent)
                                            Text(tool.title)
                                        }
                                        .font(.system(size: 13, weight: .medium, design: .rounded))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Theme.surface2, in: Capsule())
                                    }
                                }
                            }
                            Button {
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 450_000_000)
                                    screen.activeSheet = .change
                                }
                            } label: {
                                Label("Change this app ✦", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.shoutSecondary)
                            NavigationLink {
                                AppSourceView(store: store, space: space)
                            } label: {
                                Label("View source", systemImage: "chevron.left.forwardslash.chevron.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.shoutSecondary)
                        }
                        .card()
                    }

                    VStack(spacing: 0) {
                        row(icon: app.isMuted(space.id) ? "bell" : "bell.slash", title: app.isMuted(space.id) ? "Unmute" : "Mute notifications") {
                            app.toggleMute(groupId: store.groupId, spaceId: space.id)
                        }
                        Divider().overlay(Theme.border)
                        row(icon: "pencil", title: "Rename") {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 450_000_000)
                                screen.renameText = space.name
                                screen.renaming = true
                            }
                        }
                        Divider().overlay(Theme.border)
                        row(icon: "terminal", title: "Use with an agent") {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 450_000_000)
                                screen.activeSheet = .agent
                            }
                        }
                    }
                    .card(padding: Theme.Spacing.s)

                    Button(role: .destructive) { confirmArchive = true } label: {
                        Text("Archive space").frame(maxWidth: .infinity)
                    }
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.bad)
                    .padding(.vertical, Theme.Spacing.m)
                    .card()

                    Text("Created \(Formatting.dayLabel(Formatting.date(ms: space.createdAt))) by \(store.name(of: space.createdBy))")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
                .padding(Theme.Spacing.l)
            }
            .shoutBackground()
            .navigationTitle("Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .confirmationDialog("Archive \(space.name)?", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("Archive", role: .destructive) { archive() }
            } message: {
                Text("It disappears from the group for everyone.")
            }
            .alert("Space emoji", isPresented: $editingEmoji) {
                TextField("Emoji", text: $emoji)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    guard let first = emoji.firstEmoji, first != space.emoji else { return }
                    Task {
                        do { try await store.renameSpace(space.id, name: nil, emoji: first) } catch {
                            ToastCenter.shared.show(error.userMessage, style: .bad)
                        }
                    }
                }
            }
        }
    }

    private func row(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(Theme.accent)
                Text(title).foregroundStyle(Theme.text)
                Spacer()
            }
            .font(Theme.Fonts.bodySmall)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func archive() {
        Task {
            do {
                try await store.archiveSpace(space.id)
                Haptics.success()
                screen.chatPresented = false
                dismiss()
                app.path = [.group(store.groupId)]
                ToastCenter.shared.show("Archived \(space.name)")
            } catch {
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }
}
