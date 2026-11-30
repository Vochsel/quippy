import SwiftUI
import UIKit

/// Screen state shared by the page, the chat sheet and the `…` menu.
@Observable
@MainActor
final class SpaceScreenModel {
    /// DESIGN.md: peek ≈ 150 pt (grabber, latest message line, chips, composer).
    static let peekHeight: CGFloat = 150
    static let peek = PresentationDetent.height(peekHeight)

    var detent: PresentationDetent = SpaceScreenModel.peek
    var chatPresented = false
    var activeSheet: SpaceSheet?
    var renaming = false
    var renameText = ""

    var isPeek: Bool { detent == Self.peek }

    func raiseChat() {
        if detent == Self.peek { detent = .medium }
    }
}

enum SpaceSheet: String, Identifiable {
    case info, agent, change
    var id: String { rawValue }
}

/// DESIGN.md §4: the pinned page fills the screen; the chat is a persistent bottom sheet.
/// Spaces without an app show the chat full-screen.
struct SpaceView: View {
    let groupId: String
    let spaceId: String

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var screen = SpaceScreenModel()

    var body: some View {
        let store = app.store(for: groupId)
        let space = store.space(spaceId)
        content(store: store, space: space)
            .shoutBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let space {
                    ToolbarItem(placement: .principal) {
                        Button { screen.activeSheet = .info } label: {
                            HStack(spacing: 6) {
                                Text(space.emoji)
                                Text(space.name)
                                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                if app.isMuted(space.id) {
                                    Image(systemName: "bell.slash.fill").font(.system(size: 11)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .accessibilityLabel("\(space.name) info")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        menu(store: store, space: space)
                    }
                }
            }
            .onAppear {
                store.start()
                app.visibleSpace = SpaceRef(groupId: groupId, spaceId: spaceId)
            }
            .task {
                // Let the push transition finish before presenting the chat sheet.
                try? await Task.sleep(nanoseconds: 350_000_000)
                screen.chatPresented = true
            }
            .onDisappear {
                screen.chatPresented = false
                if app.visibleSpace == SpaceRef(groupId: groupId, spaceId: spaceId) { app.visibleSpace = nil }
            }
    }

    @ViewBuilder
    private func content(store: GroupStore, space: Space?) -> some View {
        if let space, !space.archived {
            if space.app != nil {
                AppSpaceBody(store: store, space: space, screen: screen)
            } else {
                ChatScreen(store: store, space: space, isLounge: false)
                    .modifier(SpaceSheetsModifier(store: store, space: space, screen: screen))
            }
        } else if let error = store.loadError {
            ErrorStateView(message: error) { Task { await store.loadSnapshot() } }
        } else if store.hasSnapshot {
            ErrorStateView(message: "This space has been archived or removed.")
        } else {
            LoadingStateView()
        }
    }

    private func menu(store: GroupStore, space: Space) -> some View {
        Menu {
            if space.app != nil {
                Button { screen.activeSheet = .change } label: { Label("Change this app ✦", systemImage: "wand.and.stars") }
                Button { openInBrowser(store: store, space: space) } label: { Label("Open in browser", systemImage: "safari") }
            }
            Button { screen.activeSheet = .agent } label: { Label("Use with an agent", systemImage: "terminal") }
            Button {
                Haptics.light()
                app.toggleMute(groupId: groupId, spaceId: space.id)
                ToastCenter.shared.show(app.isMuted(space.id) ? "Muted \(space.name)" : "Unmuted \(space.name)")
            } label: {
                if app.isMuted(space.id) {
                    Label("Unmute", systemImage: "bell")
                } else {
                    Label("Mute", systemImage: "bell.slash")
                }
            }
            Button {
                screen.renameText = space.name
                screen.renaming = true
            } label: { Label("Rename", systemImage: "pencil") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 18, weight: .semibold))
        }
        .accessibilityLabel("Space menu")
    }

    private func openInBrowser(store: GroupStore, space: Space) {
        let theme = colorScheme == .dark ? "dark" : "light"
        Task {
            do {
                let view = try await app.api.viewURL(groupId: store.groupId, spaceId: space.id, theme: theme, inset: 0)
                openURL(view.url)
            } catch {
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }
}

// MARK: - App space: page + sheet

private struct AppSpaceBody: View {
    let store: GroupStore
    let space: Space
    @Bindable var screen: SpaceScreenModel

    @Environment(AppModel.self) private var app

    /// The sheet covers the peek height plus the home-indicator area.
    private var inset: CGFloat { SpaceScreenModel.peekHeight + UIApplication.bottomSafeArea }

    var body: some View {
        SpacePageView(store: store, space: space, inset: inset, onOpenChat: {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { screen.detent = .medium }
        })
        .overlay {
            // "half: page dimmed slightly but still visible"
            Color.black
                .opacity(screen.detent == .medium ? 0.14 : 0)
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.25), value: screen.detent)
        }
        .ignoresSafeArea(edges: .bottom)
        .sheet(isPresented: $screen.chatPresented) {
            SpaceChatSheet(store: store, space: space, screen: screen)
                .environment(app)
        }
    }
}

/// The persistent chat sheet: peek / medium / large.
struct SpaceChatSheet: View {
    let store: GroupStore
    let space: Space
    @Bindable var screen: SpaceScreenModel

    @State private var composer = ComposerModel()

    var body: some View {
        VStack(spacing: 0) {
            if screen.isPeek {
                PeekLine(store: store, space: space)
                    .onTapGesture {
                        Haptics.light()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { screen.detent = .medium }
                    }
                    .transition(.opacity)
            } else {
                ChatMessagesView(store: store, space: space, isLounge: false)
                    .transition(.opacity)
            }
            ChatInputArea(store: store, space: space, isLounge: false, composer: composer, onNeedsRoom: {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { screen.raiseChat() }
            })
        }
        .padding(.top, screen.isPeek ? 0 : 14)
        .background(Theme.bg)
        .presentationDetents([SpaceScreenModel.peek, .medium, .large], selection: $screen.detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.bg)
        .presentationCornerRadius(24)
        .interactiveDismissDisabled()
        .modifier(SpaceSheetsModifier(store: store, space: space, screen: screen))
    }
}

/// Latest message as one line ("Sam: lol"), or who's typing.
private struct PeekLine: View {
    let store: GroupStore
    let space: Space

    var body: some View {
        let channel = store.channel(space.id)
        let typers = { () -> [String] in
            _ = store.typingTick
            return channel.activeTypers().map { store.name(of: $0) }
        }()
        HStack(spacing: Theme.Spacing.s) {
            if let first = typers.first {
                Text(typers.count == 1 ? "\(first) is typing…" : "\(typers.count) people are typing…")
                    .foregroundStyle(Theme.muted)
                    .italic()
            } else if let busy = store.agent?.busyText(in: space.id) {
                HStack(spacing: 4) {
                    Text("✦").fontWeight(.bold).foregroundStyle(Theme.aiGradient)
                    Text(busy).foregroundStyle(Theme.muted).italic()
                }
            } else if let last = channel.messages.last {
                HStack(spacing: 0) {
                    Text(prefix(last)).fontWeight(.semibold).layoutPriority(1)
                    Text(Formatting.preview(last))
                }
                .foregroundStyle(Theme.text)
            } else {
                Text("No messages yet — say something")
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: Theme.Spacing.s)
            Image(systemName: "chevron.up")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.muted)
        }
        .font(Theme.Fonts.bodySmall)
        .lineLimit(1)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, 20)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onAppear { store.markRead(space.id) }
        .onChange(of: channel.messages.last?.id) { _, _ in store.markRead(space.id) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the chat")
    }

    private func prefix(_ message: Message) -> String {
        switch message.kind {
        case .event: return ""
        case .ai, .agent: return "✦ \(store.agentName): "
        default: return store.isMe(message.userId) ? "You: " : "\(store.name(of: message.userId)): "
        }
    }
}

// MARK: - Secondary sheets

/// Space info / agent / builder sheets and the rename alert. Attached inside the chat sheet
/// for app spaces (a view can present one thing at a time), on the chat otherwise.
struct SpaceSheetsModifier: ViewModifier {
    let store: GroupStore
    let space: Space
    @Bindable var screen: SpaceScreenModel

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .sheet(item: $screen.activeSheet) { sheet in
                Group {
                    switch sheet {
                    case .info:
                        SpaceInfoView(store: store, space: space, screen: screen)
                    case .agent:
                        AgentView(store: store, space: space)
                    case .change:
                        BuilderSheet(store: store, changing: space)
                    }
                }
                .environment(app)
            }
            .alert("Rename space", isPresented: $screen.renaming) {
                TextField("Name", text: $screen.renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let name = screen.renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, name != space.name else { return }
                    Task {
                        do {
                            try await store.renameSpace(space.id, name: name, emoji: nil)
                            Haptics.success()
                        } catch {
                            ToastCenter.shared.show(error.userMessage, style: .bad)
                        }
                    }
                }
            }
    }
}

extension UIApplication {
    /// Bottom safe-area inset of the key window (home indicator).
    static var bottomSafeArea: CGFloat {
        shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.safeAreaInsets.bottom ?? 0
    }
}
