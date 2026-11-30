import SwiftUI
import UIKit

/// Brief confirmations ("✓ Done") and errors. Drawn in its own pass-through window so a
/// toast shows once, above sheets (the space chat is a sheet), and never steals taps.
@Observable
@MainActor
final class ToastCenter {
    static let shared = ToastCenter()

    enum Style { case good, bad, neutral }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let style: Style
    }

    private(set) var current: Toast?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func show(_ text: String, style: Style = .neutral, duration: TimeInterval = 1.8) {
        installIfNeeded()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { current = Toast(text: text, style: style) }
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.current = nil }
        }
    }

    func done() { show("✓ Done", style: .good, duration: 1.2) }

    private func installIfNeeded() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = PassthroughWindow(windowScene: scene)
        let host = UIHostingController(rootView: ToastHost(center: self))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        window.isHidden = false
        self.window = window
    }
}

private final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private struct ToastHost: View {
    let center: ToastCenter

    var body: some View {
        VStack {
            if let toast = center.current {
                ToastPill(toast: toast)
                    .id(toast.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private struct ToastPill: View {
    let toast: ToastCenter.Toast

    var body: some View {
        Text(toast.text)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(toast.style == .neutral ? Theme.text : Theme.accentText)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(background, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .padding(.horizontal, 24)
    }

    private var background: Color {
        switch toast.style {
        case .good: return Theme.good
        case .bad: return Theme.bad
        case .neutral: return Theme.surface
        }
    }
}
