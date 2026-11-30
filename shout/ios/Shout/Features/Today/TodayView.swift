import SwiftUI

/// DESIGN.md §2: "Up to you" (attention across all groups) and the group cards.
struct TodayView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                if let problem = app.authProblem {
                    AuthProblemCard(message: problem)
                        .padding(.horizontal, Theme.Spacing.l)
                }

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    SectionHeader(title: "Up to you", trailing: app.attention.isEmpty ? nil : "\(app.attention.count)")
                        .padding(.horizontal, Theme.Spacing.l)
                    if !app.homeLoaded {
                        AttentionPlaceholder().padding(.horizontal, Theme.Spacing.l)
                    } else if app.attention.isEmpty {
                        EmptyStateCard(emoji: "🌤️", text: "Nothing's on you. Nice.")
                            .padding(.horizontal, Theme.Spacing.l)
                    } else {
                        AttentionCarousel(items: app.attention)
                    }
                }

                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    SectionHeader(title: "Groups")
                    if let error = app.homeError, app.homeGroups.isEmpty {
                        ErrorStateView(message: error) { Task { await app.refreshHome() } }
                            .frame(height: 220)
                    } else if app.homeLoaded && app.homeGroups.isEmpty {
                        NoGroupsCard()
                    } else {
                        ForEach(app.homeGroups) { group in
                            NavigationLink(value: Route.group(group.id)) {
                                GroupCard(group: group)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.l)
            }
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .shoutBackground()
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button { app.sheet = .newGroup } label: { Label("New group", systemImage: "plus.bubble") }
                    Button { app.sheet = .joinGroup(code: nil) } label: { Label("Join with a code", systemImage: "key") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Theme.surface2, in: Circle())
                }
                .accessibilityLabel("New or join group")

                Button { app.sheet = .profile } label: {
                    if let me = app.me {
                        Avatar(user: me, size: 34)
                    } else {
                        Image(systemName: "person.crop.circle").font(.system(size: 26))
                    }
                }
                .accessibilityLabel("Profile and settings")
            }
        }
        .refreshable { await app.refreshHome() }
        .onReceive(NotificationCenter.default.publisher(for: .shoutPushReceived)) { _ in
            Task { await app.refreshHome() }
        }
    }
}

// MARK: - Attention

private struct AttentionCarousel: View {
    let items: [Attention]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Theme.Spacing.m) {
                ForEach(items) { item in
                    AttentionCard(item: item)
                        .containerRelativeFrame(.horizontal) { width, _ in
                            items.count == 1 ? width - 2 * Theme.Spacing.l : width - 2 * Theme.Spacing.l - 24
                        }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, Theme.Spacing.l, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

struct AttentionCard: View {
    let item: Attention

    @Environment(AppModel.self) private var app
    @State private var running: String?

    private var group: GroupSummary? { app.summary(for: item.groupId) }
    private var tile: SpaceTile? { group?.spaces.first { $0.id == item.spaceId } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                EmojiBadge(emoji: item.spaceEmoji ?? tile?.emoji ?? group?.emoji ?? "📌", size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.text)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text([item.groupName ?? group?.name, item.spaceName ?? tile?.name].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                    if let due = item.due {
                        let info = Formatting.due(due)
                        Label(info.text, systemImage: "clock")
                            .font(Theme.Fonts.captionBold)
                            .foregroundStyle(info.overdue ? Theme.bad : Theme.accent)
                    }
                }
                Spacer(minLength: 0)
            }
            if !item.actions.isEmpty {
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(Array(item.actions.enumerated()), id: \.offset) { index, action in
                        Button {
                            run(action)
                        } label: {
                            HStack(spacing: 6) {
                                if running == action.id { ProgressView().controlSize(.small).tint(index == 0 ? Theme.accentText : Theme.text) }
                                Text(action.label)
                            }
                        }
                        .buttonStyle(CapsuleButtonStyle(filled: index == 0))
                        .disabled(running != nil)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .card()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        .onTapGesture {
            Haptics.light()
            app.openSpace(groupId: item.groupId, spaceId: item.spaceId)
        }
    }

    private func run(_ action: QuickAction) {
        Haptics.light()
        running = action.id
        Task {
            do {
                _ = try await app.api.act(groupId: item.groupId, spaceId: item.spaceId, action: action.name, params: action.params)
                Haptics.success()
                ToastCenter.shared.done()
                await app.refreshHome()
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            running = nil
        }
    }
}

private struct AttentionPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 6).fill(Theme.surface2).frame(width: 220, height: 16)
            RoundedRectangle(cornerRadius: 6).fill(Theme.surface2).frame(width: 140, height: 12)
            RoundedRectangle(cornerRadius: 17).fill(Theme.surface2).frame(width: 100, height: 34)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .shimmer()
        .card()
    }
}

// MARK: - Groups

struct GroupCard: View {
    let group: GroupSummary

    private var tiles: [SpaceTile] { group.spaces.filter { !$0.isLounge } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                Text(group.emoji).font(.system(size: 30))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let last = group.lastMessage {
                        Text(last.userName.isEmpty ? last.text : "\(last.userName): \(last.text)")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    } else {
                        Text("\(group.memberCount) \(group.memberCount == 1 ? "member" : "members")")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: Theme.Spacing.s)
                if group.unread > 0 {
                    Text(group.unread > 99 ? "99+" : "\(group.unread)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Theme.accent, in: Capsule())
                        .accessibilityLabel("\(group.unread) unread")
                }
                FacePile(users: group.members, total: group.memberCount, size: 26, max: 4)
            }
            if !tiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.s) {
                        ForEach(tiles) { tile in
                            HStack(spacing: 6) {
                                Text(tile.emoji).font(.system(size: 14))
                                Text(tile.summary.isEmpty ? tile.name : tile.summary)
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Theme.surface2, in: Capsule())
                        }
                    }
                }
                .scrollDisabled(tiles.count < 3)
            }
        }
        .card()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
    }
}

private struct NoGroupsCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Text("👋").font(.system(size: 34))
            Text("No groups yet")
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.text)
            Text("Start one for your crew, or join with a code.")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
            HStack(spacing: Theme.Spacing.s) {
                Button("Create a group") { app.sheet = .newGroup }.buttonStyle(.shoutCapsuleFilled)
                Button("Join with a code") { app.sheet = .joinGroup(code: nil) }.buttonStyle(.shoutCapsule)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.l)
        .card()
    }
}

private struct AuthProblemCard: View {
    let message: String
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label("This server doesn't recognise you", systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.bad)
            Text("\(message) You might be pointed at a different server (\(app.baseURL)).")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.muted)
            HStack {
                Button("Settings") { app.sheet = .profile }.buttonStyle(.shoutCapsule)
                Button("Sign out") { app.signOut() }.buttonStyle(.shoutCapsuleFilled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
