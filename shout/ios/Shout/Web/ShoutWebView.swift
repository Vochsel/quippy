import SwiftUI
import UIKit
import WebKit

/// A WKWebView for pinned pages and draft previews.
///
/// - Registers the `shout` message handler the page SDK posts to:
///   `{type: "haptic", style}` and `{type: "openChat"}` (APPS.md, "Native host bridge").
/// - JavaScript `alert()` / `confirm()` / `prompt()` show native dialogs (WKWebView
///   otherwise drops them and `confirm()` returns false).
/// - Inline video, file inputs (`<input type=file accept=video/*>` uses the system picker,
///   which needs the camera / microphone / photo usage strings), links to other hosts
///   open in Safari.
struct ShoutWebView: UIViewRepresentable {
    /// Changing `url` or `reloadKey` loads the page again.
    let url: URL?
    var reloadKey: String = ""
    var onHaptic: @MainActor (String) -> Void = { style in Haptics.play(style) }
    var onOpenChat: @MainActor () -> Void = {}
    var onLoadingChange: @MainActor (Bool) -> Void = { _ in }
    var onError: @MainActor (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsPictureInPictureMediaPlayback = true
        let controller = WKUserContentController()
        controller.add(WeakScriptHandler(context.coordinator), name: "shout")
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        // The page pads itself with --inset; don't let UIKit add safe-area insets too.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard let url else { return }
        let key = url.absoluteString + "|" + reloadKey
        if context.coordinator.loadedKey != key {
            context.coordinator.loadedKey = key
            context.coordinator.allowedHost = url.host
            webView.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "shout")
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        var parent: ShoutWebView
        var loadedKey: String?
        var allowedHost: String?

        init(parent: ShoutWebView) { self.parent = parent }

        // Bridge: window.webkit.messageHandlers.shout.postMessage(...)
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            var body: [String: Any]?
            if let dictionary = message.body as? [String: Any] {
                body = dictionary
            } else if let text = message.body as? String, let data = text.data(using: .utf8) {
                body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
            guard let body, let type = body["type"] as? String else { return }
            switch type {
            case "haptic": parent.onHaptic(body["style"] as? String ?? "light")
            case "openChat": parent.onOpenChat()
            default: break
            }
        }

        // Navigation: stay on our page; anything else goes to Safari.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            let scheme = url.scheme?.lowercased() ?? ""
            if ["about", "data", "blob", "javascript"].contains(scheme) || url.host == allowedHost || navigationAction.targetFrame?.isMainFrame == false {
                decisionHandler(.allow)
                return
            }
            if navigationAction.navigationType == .linkActivated || scheme != "http" && scheme != "https" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.onLoadingChange(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoadingChange(false)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            guard !(nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) else { return }
            parent.onLoadingChange(false)
            parent.onError(nsError.localizedDescription)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        // target=_blank / window.open → Safari.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { UIApplication.shared.open(url) }
            return nil
        }

        // MARK: JavaScript dialogs

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            present(alert, from: webView, orElse: completionHandler)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            present(alert, from: webView) { completionHandler(false) }
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
                completionHandler(alert?.textFields?.first?.text ?? "")
            })
            present(alert, from: webView) { completionHandler(nil) }
        }

        private func present(_ alert: UIAlertController, from webView: WKWebView, orElse fallback: @escaping () -> Void) {
            guard let presenter = UIApplication.topViewController(from: webView.window?.rootViewController) else {
                fallback()
                return
            }
            presenter.present(alert, animated: true)
        }
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle with the coordinator.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

extension UIApplication {
    /// The view controller currently on top (to present alerts from inside sheets).
    static func topViewController(from root: UIViewController? = nil) -> UIViewController? {
        let start = root ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController
        var top = start
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
