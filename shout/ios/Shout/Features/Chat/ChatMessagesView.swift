import SwiftUI

/// The scrolling message list for one space (lounge or space).
///
/// Starts at the bottom, follows new messages while you're at the bottom, loads older
/// messages (`history`) when you scroll to the top and keeps your place when they land.
struct ChatMessagesView: View {
    let store: GroupStore
    let space: Space
    let isLounge: Bool
    var onOpenSpace: ((String) -> Void)?

    @State private var atBottom = true
    @State private var topVisible = false
    @State private var pagingReady = false
    @State private var viewing: Media?

    private var channel: SpaceChannel { store.channel(space.id) }

    var body: some View {
        let channel = channel
        let items = ChatItems.build(messages: channel.messages, pending: channel.pending, myId: store.me?.id)
        let typers = typingNames(channel)

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    header(channel: channel, proxy: proxy)
                    ForEach(items) { item in
                        ChatRow(item: item, store: store, spaceId: space.id, isLounge: isLounge,
                                onOpenMedia: { viewing = $0 }, onOpenSpace: onOpenSpace)
                            .id(item.id)
                    }
                    TypingLine(names: typers)
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s)
                .animation(.easeOut(duration: 0.2), value: typers)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: channel.messages.last?.id) { _, _ in
                let mine = store.isMe(channel.messages.last?.userId)
                if atBottom || mine {
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
                store.markRead(space.id)
            }
            .onChange(of: channel.pending.count) { old, new in
                if new > old { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) } }
            }
            .onChange(of: typers) { _, names in
                if !names.isEmpty, atBottom { withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) } }
            }
            .task(id: space.id) {
                store.markRead(space.id)
                // Let the list settle at the bottom before paging can trigger.
                try? await Task.sleep(nanoseconds: 700_000_000)
                pagingReady = true
                if topVisible { await loadOlder(proxy: proxy) }
            }
        }
        .fullScreenCover(item: $viewing) { media in
            MediaViewer(media: media)
        }
    }

    private static let bottomID = "chat-bottom"

    @ViewBuilder
    private func header(channel: SpaceChannel, proxy: ScrollViewProxy) -> some View {
        if channel.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 44)
                .onAppear {
                    topVisible = true
                    Task { await loadOlder(proxy: proxy) }
                }
                .onDisappear { topVisible = false }
        } else {
            VStack(spacing: 6) {
                Text(space.emoji).font(.system(size: 36))
                Text(isLounge ? "This is the start of the lounge" : "This is the start of \(space.name)")
                    .font(Theme.Fonts.captionBold)
                    .foregroundStyle(Theme.muted)
                if channel.messages.isEmpty {
                    Text(isLounge ? "Say g'day 👋" : "Nothing here yet — say something.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.xl)
        }
    }

    private func loadOlder(proxy: ScrollViewProxy) async {
        guard pagingReady else { return }
        let channel = channel
        guard channel.hasMore, !channel.loadingOlder else { return }
        let anchor = channel.messages.first?.id
        await store.loadOlder(space.id)
        if let anchor {
            proxy.scrollTo(anchor, anchor: .top)
        }
    }

    private func typingNames(_ channel: SpaceChannel) -> [String] {
        _ = store.typingTick // re-evaluate as typing indicators expire
        return channel.activeTypers().map { store.name(of: $0) }
    }
}
