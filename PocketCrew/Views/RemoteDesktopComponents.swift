import SwiftUI
import UIKit
import WebKit

struct RemoteVirtualCursorOverlay: View {
    let normalizedPosition: CGPoint
    let pulseToken: Int
    let pulseKind: RemoteDesktopController.CursorPulseKind
    let isDragging: Bool

    @State private var pulseProgress: CGFloat = 1

    private var pulseColor: Color {
        switch pulseKind {
        case .primary:
            return Color(red: 0.25, green: 0.85, blue: 0.70)
        case .secondary:
            return Color(red: 1.0, green: 0.72, blue: 0.26)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let x = min(max(normalizedPosition.x, 0), 1) * proxy.size.width
            let y = min(max(normalizedPosition.y, 0), 1) * proxy.size.height

            ZStack {
                if pulseToken > 0 {
                    Circle()
                        .stroke(
                            pulseColor.opacity(max(0, 1 - pulseProgress)),
                            lineWidth: max(0.8, 2.2 * (1 - pulseProgress * 0.45))
                        )
                        .frame(width: 28, height: 28)
                        .scaleEffect(0.28 + pulseProgress * 1.25)
                        .position(x: x, y: y)
                }

                if isDragging {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.72, blue: 0.26).opacity(0.25))
                        .overlay {
                            Circle()
                                .strokeBorder(Color(red: 1.0, green: 0.72, blue: 0.26), lineWidth: 1.5)
                        }
                        .frame(width: 16, height: 16)
                        .position(x: x, y: y)
                }

                ZStack {
                    PointerArrowShape()
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                    PointerArrowShape()
                        .fill(Color(white: 0.08))
                }
                .frame(width: 18, height: 27)
                .shadow(color: .black.opacity(0.45), radius: 3.5, x: 0, y: 1.5)
                .position(x: x + 9, y: y + 13.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: pulseToken) { _, _ in
            var resetTransaction = Transaction()
            resetTransaction.disablesAnimations = true
            withTransaction(resetTransaction) {
                pulseProgress = 0
            }
            withAnimation(.easeOut(duration: 0.34)) {
                pulseProgress = 1
            }
        }
    }
}

struct PointerArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16.0
        let sy = rect.height / 24.0
        var path = Path()
        path.move(to: CGPoint(x: 0 * sx, y: 0 * sy))
        path.addLine(to: CGPoint(x: 0 * sx, y: 19.6 * sy))
        path.addLine(to: CGPoint(x: 4.8 * sx, y: 15.2 * sy))
        path.addLine(to: CGPoint(x: 8.6 * sx, y: 23.0 * sy))
        path.addLine(to: CGPoint(x: 11.4 * sx, y: 21.6 * sy))
        path.addLine(to: CGPoint(x: 7.6 * sx, y: 13.8 * sy))
        path.addLine(to: CGPoint(x: 14.2 * sx, y: 13.8 * sy))
        path.closeSubpath()
        return path
    }
}

@MainActor
struct NoVNCWebView: UIViewRepresentable {
    let url: URL
    let vncPassword: String?
    let controller: RemoteDesktopController

    func makeCoordinator() -> Coordinator {
        Coordinator(vncPassword: vncPassword, controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "pocketCrewInteractionMode")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.10, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.bounces = false
        webView.scrollView.isScrollEnabled = false
        webView.allowsBackForwardNavigationGestures = false
        controller.webView = webView

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(request)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        controller.webView = uiView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "pocketCrewInteractionMode")
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private let vncPassword: String?
        private weak var controller: RemoteDesktopController?
        private var didSubmitPassword = false

        init(vncPassword: String?, controller: RemoteDesktopController) {
            self.vncPassword = vncPassword
            self.controller = controller
        }

        func detach() {
            controller?.webView = nil
            controller = nil
            didSubmitPassword = false
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            didSubmitPassword = false
            Task { @MainActor in
                controller?.isLoading = true
                controller?.loadError = nil
                controller?.needsWebPageInput = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller?.isLoading = false
                controller?.installRemoteInputBridge()
            }
            injectPasswordIfNeeded(into: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleError(error)
        }

        private func handleError(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return
            }
            Task { @MainActor in
                controller?.isLoading = false
                controller?.loadError = error.localizedDescription
                controller?.needsWebPageInput = false
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "pocketCrewInteractionMode",
                  let needsInput = message.body as? Bool else {
                return
            }
            Task { @MainActor in
                controller?.needsWebPageInput = needsInput
            }
        }

        private func injectPasswordIfNeeded(into webView: WKWebView) {
            guard !didSubmitPassword,
                  let password = vncPassword,
                  !password.isEmpty,
                  let encoded = try? JSONEncoder().encode(password),
                  let jsonLiteral = String(data: encoded, encoding: .utf8) else {
                return
            }
            didSubmitPassword = true
            let js = """
            (function(pw) {
                var attempts = 0;
                var timer = setInterval(function() {
                    attempts += 1;
                    var dlg = document.getElementById('noVNC_credentials_dlg');
                    var input = document.getElementById('noVNC_password_input');
                    var btn = document.getElementById('noVNC_credentials_button');
                    if (dlg && dlg.classList.contains('noVNC_open') && input && btn) {
                        input.value = pw;
                        btn.click();
                        clearInterval(timer);
                    } else if (attempts >= 20) {
                        clearInterval(timer);
                    }
                }, 300);
            })(\(jsonLiteral));
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
