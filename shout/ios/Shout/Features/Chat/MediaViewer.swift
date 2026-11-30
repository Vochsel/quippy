import AVKit
import SwiftUI

/// Full-screen photo (pinch / double-tap to zoom, drag down to close) or native video player.
struct MediaViewer: View {
    let media: Media
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if media.isVideo {
                VideoPlayerView(url: media.resolvedURL)
            } else {
                ZoomableImage(url: media.resolvedURL, onDismiss: { dismiss() })
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.5), in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
                if let url = media.resolvedURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                }
            }
            .padding()
        }
        .statusBarHidden()
    }
}

private struct VideoPlayerView: View {
    let url: URL?
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .onAppear {
                guard player == nil, let url else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let player = AVPlayer(url: url)
                self.player = player
                player.play()
            }
            .onDisappear { player?.pause() }
    }
}

private struct ZoomableImage: View {
    let url: URL?
    var onDismiss: () -> Void

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnify.simultaneously(with: drag))
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            if scale > 1 { reset() } else { scale = 2.5; lastScale = 2.5 }
                        }
                    }
            case .failure:
                Label("Couldn't load this photo", systemImage: "photo").foregroundStyle(.white)
            default:
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in scale = max(1, min(lastScale * value.magnification, 6)) }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.01 { withAnimation(.spring()) { reset() } }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
            }
            .onEnded { value in
                if scale <= 1.01 {
                    if abs(value.translation.height) > 120 { onDismiss() } else { withAnimation(.spring()) { reset() } }
                } else {
                    lastOffset = offset
                }
            }
    }

    private func reset() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }
}
