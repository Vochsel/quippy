import SwiftUI

/// The pinned page for a space: asks the server for a short-lived view URL
/// (`POST …/spaces/:sid/view {theme, inset}`) and shows it.
///
/// Reloads when the app version changes (a new `space` event), when light/dark changes,
/// and when we return to the foreground after the view token has expired.
struct SpacePageView: View {
    let store: GroupStore
    let space: Space
    /// Height in points covered by the chat sheet (page adds it as bottom padding).
    let inset: CGFloat
    var onOpenChat: @MainActor () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var url: URL?
    @State private var expiresAt: Double?
    @State private var loading = true
    @State private var error: String?
    @State private var attempt = 0

    private var theme: String { colorScheme == .dark ? "dark" : "light" }
    private var version: Int { space.app?.version ?? 0 }
    private var loadKey: String { "\(space.id)|\(version)|\(theme)|\(Int(inset))|\(attempt)" }

    var body: some View {
        ZStack {
            Theme.bg
            ShoutWebView(
                url: url,
                reloadKey: "\(version)|\(attempt)",
                onOpenChat: onOpenChat,
                onLoadingChange: { value in loading = value },
                onError: { message in error = message }
            )
            .opacity(error == nil ? 1 : 0)

            if loading && error == nil {
                VStack(spacing: Theme.Spacing.m) {
                    Text(space.emoji).font(.system(size: 44))
                    ProgressView()
                }
                .padding(.bottom, inset)
                .transition(.opacity)
            }

            if let error {
                ErrorStateView(message: "Couldn't load \(space.name). \(error)") {
                    self.error = nil
                    attempt += 1
                }
                .padding(.bottom, inset)
            }
        }
        .animation(.easeOut(duration: 0.2), value: loading)
        .task(id: loadKey) { await load() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let expiresAt else { return }
            if Formatting.ms(Date()) > expiresAt - 30_000 { attempt += 1 }
        }
    }

    private func load() async {
        error = nil
        loading = true
        do {
            let view = try await app.api.viewURL(groupId: store.groupId, spaceId: space.id, theme: theme, inset: Int(inset.rounded()))
            url = view.url
            expiresAt = view.expiresAt
        } catch is CancellationError {
        } catch {
            self.error = error.userMessage
            loading = false
        }
    }
}
