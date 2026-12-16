import Combine
import SwiftUI
import UIKit
import WebKit

enum RemoteKeyShortcut: String, CaseIterable, Identifiable {
    case escape = "Esc"
    case tab = "Tab"
    case ctrlC = "Ctrl+C"
    case windows = "Win"
    case enter = "Enter"

    var id: String { rawValue }
}

@MainActor
final class RemoteDesktopController: ObservableObject {
    @Published var isLoading = true
    @Published var loadError: String?

    fileprivate weak var webView: WKWebView?

    func reload() {
        loadError = nil
        isLoading = true
        webView?.reload()
    }

    func toggleKeyboard() {
        let js = """
        (function() {
            var btn = document.getElementById('noVNC_keyboard_button');
            if (btn) { btn.click(); return; }
            var input = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas');
            if (input) { input.focus(); }
        })();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func sendShortcut(_ shortcut: RemoteKeyShortcut) {
        let js: String
        switch shortcut {
        case .escape:
            js = """
            (function() {
                var btn = document.getElementById('noVNC_send_esc_button');
                if (btn) { btn.click(); return; }
                var target = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas') || document.activeElement || document.body;
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
            })();
            """
        case .tab:
            js = """
            (function() {
                var btn = document.getElementById('noVNC_send_tab_button');
                if (btn) { btn.click(); return; }
                var target = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas') || document.activeElement || document.body;
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', code: 'Tab', keyCode: 9, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Tab', code: 'Tab', keyCode: 9, bubbles: true }));
            })();
            """
        case .ctrlC:
            js = """
            (function() {
                var target = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas') || document.activeElement || document.body;
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Control', code: 'ControlLeft', keyCode: 17, ctrlKey: true, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'c', code: 'KeyC', keyCode: 67, ctrlKey: true, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'c', code: 'KeyC', keyCode: 67, ctrlKey: true, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Control', code: 'ControlLeft', keyCode: 17, ctrlKey: false, bubbles: true }));
            })();
            """
        case .windows:
            js = """
            (function() {
                var btn = document.getElementById('noVNC_toggle_windows_button');
                if (btn) { btn.click(); setTimeout(function() { btn.click(); }, 120); return; }
                var target = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas') || document.activeElement || document.body;
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Meta', code: 'MetaLeft', keyCode: 91, metaKey: true, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Meta', code: 'MetaLeft', keyCode: 91, metaKey: false, bubbles: true }));
            })();
            """
        case .enter:
            js = """
            (function() {
                var target = document.getElementById('noVNC_keyboardinput') || document.querySelector('canvas') || document.activeElement || document.body;
                target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
                target.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
            })();
            """
        }
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

struct RemoteDesktopView: View {
    let session: RemoteScreenSession
    let onClose: () -> Void

    @StateObject private var controller = RemoteDesktopController()
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.09, blue: 0.10)
                .ignoresSafeArea()

            NoVNCWebView(
                url: session.url,
                vncPassword: session.vncPassword,
                controller: controller
            )
            .ignoresSafeArea(edges: .bottom)

            if controller.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("正在连接 \(session.title) 桌面…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text(session.subtitle)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            if let error = controller.loadError {
                VStack(spacing: 12) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(PocketPalette.amber)
                    Text("无法加载远程屏幕")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                    Text("请确认电脑已启动 VNC 与 noVNC（websockify），且端口设置与配置一致。")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("重试") { controller.reload() }
                            .buttonStyle(.borderedProminent)
                            .tint(PocketPalette.accent)
                        Button("返回") { onClose() }
                            .buttonStyle(.bordered)
                            .tint(.white)
                    }
                    .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: 320)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                }
                .padding(24)
            }

            VStack {
                topBar
                Spacer()
                if showControls {
                    shortcutBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .statusBarHidden(!showControls)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Label("返回", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.35)), in: .capsule)
            }
            .buttonStyle(.plain)

            if showControls {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(session.isTunneled ? "SSH 加密隧道" : "Tailscale 直连")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.45), in: Capsule())
            }

            Spacer()

            Button {
                controller.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.35)), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新加载远程屏幕")

            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    showControls.toggle()
                }
            } label: {
                Image(systemName: showControls ? "eye.slash" : "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.35)), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showControls ? "隐藏工具栏" : "显示工具栏")
        }
    }

    private var shortcutBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    controller.toggleKeyboard()
                } label: {
                    Label("键盘", systemImage: "keyboard")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .glassEffect(.regular.tint(PocketPalette.accent.opacity(0.75)), in: .capsule)
                }
                .buttonStyle(.plain)

                ForEach(RemoteKeyShortcut.allCases) { shortcut in
                    Button {
                        controller.sendShortcut(shortcut)
                    } label: {
                        Text(shortcut.rawValue)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .glassEffect(.regular.tint(.black.opacity(0.45)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }
}

private struct NoVNCWebView: UIViewRepresentable {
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

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.10, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.bounces = false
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

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let vncPassword: String?
        private weak var controller: RemoteDesktopController?
        private var didSubmitPassword = false

        init(vncPassword: String?, controller: RemoteDesktopController) {
            self.vncPassword = vncPassword
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                controller?.isLoading = true
                controller?.loadError = nil
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller?.isLoading = false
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
