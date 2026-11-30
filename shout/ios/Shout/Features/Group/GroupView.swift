import SwiftUI

/// DESIGN.md §3: the lounge chat with the live space rail pinned under the nav bar.
struct GroupView: View {
    let groupId: String

    @Environment(AppModel.self) private var app
    @State private var showInfo = false
    @State private var showBuilder = false
    @State private var openAfterBuilder: String?

    var body: some View {
        let store = app.store(for: groupId)
        content(store)
            .shoutBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button { showInfo = true } label: {
                        HStack(spacing: 6) {
                            Text(store.group?.emoji ?? app.summary(for: groupId)?.emoji ?? "💬")
                            Text(store.group?.name ?? app.summary(for: groupId)?.name ?? "Group")
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Image(systemName: "chevron.down.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .accessibilityLabel("Group info")
                }
            }
            .sheet(isPresented: $showInfo) {
                GroupInfoView(store: store).environment(app)
            }
            .sheet(isPresented: $showBuilder, onDismiss: {
                if let spaceId = openAfterBuilder {
                    openAfterBuilder = nil
                    app.path.append(.space(groupId, spaceId))
                }
            }) {
                BuilderSheet(store: store, changing: nil) { space in
                    openAfterBuilder = space.id
                }
                .environment(app)
            }
            .onAppear { store.start() }
    }

    @ViewBuilder
    private func content(_ store: GroupStore) -> some View {
        if let lounge = store.lounge {
            ChatScreen(store: store, space: lounge, isLounge: true, onOpenSpace: { spaceId in
                app.path.append(.space(groupId, spaceId))
            })
            .safeAreaInset(edge: .top, spacing: 0) {
                SpaceRail(store: store, onNewSpace: { showBuilder = true })
            }
        } else if let error = store.loadError {
            ErrorStateView(message: error) { Task { await store.loadSnapshot() } }
        } else {
            LoadingStateView()
        }
    }
}

// MARK: - Rail

struct SpaceRail: View {
    let store: GroupStore
    var onNewSpace: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(store.visibleSpaces) { space in
                        NavigationLink(value: Route.space(store.groupId, space.id)) {
                            SpaceRailTile(
                                space: space,
                                summary: store.states[space.id]?.summary ?? "",
                                unread: store.hasUnread(space.id),
                                pulse: store.summaryPulse[space.id] ?? 0
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    NewSpaceTile(action: onNewSpace)
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s)
            }
            HStack {
                Spacer()
                ConnectionBadge(connection: store.connection)
                Spacer()
            }
            .animation(.easeInOut, value: store.connection)
            Divider().overlay(Theme.border)
        }
        .background(Theme.bg)
    }
}

/// 148×84, radius 18, surface. Pulses once (1 → 1.04 → 1, accent border fade) on summary change.
struct SpaceRailTile: View {
    let space: Space
    let summary: String
    let unread: Bool
    let pulse: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Text(space.emoji).font(.system(size: 24))
                Spacer()
                if unread {
                    Circle().fill(Theme.accent).frame(width: 9, height: 9)
                        .accessibilityLabel("Unread")
                }
            }
            Text(space.name)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text(summary.isEmpty ? (space.app == nil ? "Chat" : " ") : summary)
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 148, height: 84, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .phaseAnimator([false, true], trigger: pulse) { content, highlighted in
            content
                .scaleEffect(highlighted ? 1.04 : 1)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(highlighted ? 1 : 0), lineWidth: 2)
                )
        } animation: { highlighted in
            highlighted ? .spring(response: 0.25, dampingFraction: 0.6) : .easeOut(duration: 0.6)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NewSpaceTile: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                Text("New space").font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(Theme.accent)
            .frame(width: 148, height: 84)
            .background(Theme.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New space")
    }
}
