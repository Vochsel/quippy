import SwiftUI

/// Full-screen chat: the lounge, and spaces without an app.
struct ChatScreen: View {
    let store: GroupStore
    let space: Space
    let isLounge: Bool
    var onOpenSpace: ((String) -> Void)?

    @State private var composer = ComposerModel()

    var body: some View {
        ChatMessagesView(store: store, space: space, isLounge: isLounge, onOpenSpace: onOpenSpace)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ChatInputArea(store: store, space: space, isLounge: isLounge, composer: composer)
            }
    }
}
