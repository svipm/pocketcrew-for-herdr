import Combine
import SwiftUI
import UIKit
import WebKit

enum RemoteModifierKey: String, CaseIterable, Identifiable {
    case control = "Ctrl"
    case alt = "Alt"
    case shift = "Shift"

    var id: String { rawValue }

    fileprivate var keyCode: Int {
        switch self {
        case .control: return 17
        case .alt: return 18
        case .shift: return 16
        }
    }

    fileprivate var domCode: String {
        switch self {
        case .control: return "ControlLeft"
        case .alt: return "AltLeft"
        case .shift: return "ShiftLeft"
        }
    }

    fileprivate var domKey: String {
        switch self {
        case .control: return "Control"
        case .alt: return "Alt"
        case .shift: return "Shift"
        }
    }
}

enum RemoteKeyShortcut: String, CaseIterable, Identifiable {
    case escape = "Esc"
    case tab = "Tab"
    case ctrlC = "Ctrl+C"
    case ctrlV = "Ctrl+V"
    case windows = "Win"
    case enter = "Enter"
    case arrowUp = "↑"
    case arrowDown = "↓"
    case arrowLeft = "←"
    case arrowRight = "→"

    var id: String { rawValue }

    var accessibilityLabel: String {
        switch self {
        case .escape: return "Escape"
        case .tab: return "Tab"
        case .ctrlC: return "Ctrl+C"
        case .ctrlV: return "Ctrl+V"
        case .windows: return "Windows 键"
        case .enter: return "Enter"
        case .arrowUp: return "向上"
        case .arrowDown: return "向下"
        case .arrowLeft: return "向左"
        case .arrowRight: return "向右"
        }
    }
}

private struct RemoteKeyStroke: Encodable {
    let code: String
    let down: Bool
    let key: String
    let keyCode: Int
}

private extension RemoteKeyShortcut {
    var keyStrokes: [RemoteKeyStroke] {
        switch self {
        case .escape: return key("Escape", 27)
        case .tab: return key("Tab", 9)
        case .ctrlC:
            return [
                RemoteKeyStroke(code: "ControlLeft", down: true, key: "Control", keyCode: 17),
                RemoteKeyStroke(code: "KeyC", down: true, key: "c", keyCode: 67),
                RemoteKeyStroke(code: "KeyC", down: false, key: "c", keyCode: 67),
                RemoteKeyStroke(code: "ControlLeft", down: false, key: "Control", keyCode: 17)
            ]
        case .ctrlV:
            return [
                RemoteKeyStroke(code: "ControlLeft", down: true, key: "Control", keyCode: 17),
                RemoteKeyStroke(code: "KeyV", down: true, key: "v", keyCode: 86),
                RemoteKeyStroke(code: "KeyV", down: false, key: "v", keyCode: 86),
                RemoteKeyStroke(code: "ControlLeft", down: false, key: "Control", keyCode: 17)
            ]
        // The Windows key is sent through noVNC's own modifier button because
        // its iOS keyboard handler remaps the Super keysym to Alt.
        case .windows: return []
        case .enter: return key("Enter", 13)
        case .arrowUp: return key("ArrowUp", 38)
        case .arrowDown: return key("ArrowDown", 40)
        case .arrowLeft: return key("ArrowLeft", 37)
        case .arrowRight: return key("ArrowRight", 39)
        }
    }

    private func key(_ code: String, _ keyCode: Int, _ key: String? = nil) -> [RemoteKeyStroke] {
        [
            RemoteKeyStroke(code: code, down: true, key: key ?? code, keyCode: keyCode),
            RemoteKeyStroke(code: code, down: false, key: key ?? code, keyCode: keyCode)
        ]
    }
}

@MainActor
final class RemoteDesktopController: ObservableObject {
    enum CursorPulseKind {
        case primary
        case secondary
    }

    @Published var isLoading = true
    @Published var loadError: String?
    @Published var needsWebPageInput = true
    @Published var pointerMode: RemotePointerMode = .direct
    @Published var dragModeEnabled = false
    @Published var cursorPosition = CGPoint(x: 0.5, y: 0.5)
    @Published private(set) var cursorPulseToken = 0
    @Published private(set) var cursorPulseKind: CursorPulseKind = .primary
    @Published private(set) var isCursorDragging = false
    @Published var latchedModifiers: Set<RemoteModifierKey> = []
    @Published private(set) var currentZoomScale: CGFloat = 1
    @Published var transientHint: String?

    fileprivate weak var webView: WKWebView?
    private var zoomScale: CGFloat = 1 {
        didSet {
            currentZoomScale = zoomScale
        }
    }
    private var lastMouseMoveSentAt: TimeInterval = 0
    private var trailingMouseMoveTask: Task<Void, Never>?
    private var transientHintTask: Task<Void, Never>?

    func reload() {
        loadError = nil
        isLoading = true
        zoomScale = 1
        isCursorDragging = false
        trailingMouseMoveTask?.cancel()
        trailingMouseMoveTask = nil
        releaseAllModifiers()
        webView?.reload()
    }

    func resetZoom() {
        zoomScale = 1
        evaluateInputCall("resetZoom()")
    }

    func setPointerMode(_ mode: RemotePointerMode) {
        guard pointerMode != mode else { return }
        pointerMode = mode
        PocketHaptics.selection()
        if mode == .trackpad {
            sendMouseMove(to: cursorPosition, force: true)
            showTransientHint("触控板模式 · 单指移光标 · 轻点左键 · 双指轻点右键")
        } else {
            isCursorDragging = false
            showTransientHint("直触模式 · 直接点按屏幕操作")
        }
    }

    func toggleDragMode() {
        dragModeEnabled.toggle()
        PocketHaptics.selection()
        if !dragModeEnabled {
            isCursorDragging = false
        }
    }

    func cancelPendingTasks() {
        trailingMouseMoveTask?.cancel()
        trailingMouseMoveTask = nil
        transientHintTask?.cancel()
        transientHintTask = nil
        isCursorDragging = false
    }

    func toggleModifier(_ modifier: RemoteModifierKey) {
        PocketHaptics.selection()
        if latchedModifiers.contains(modifier) {
            latchedModifiers.remove(modifier)
            sendKeyStrokes([RemoteKeyStroke(code: modifier.domCode, down: false, key: modifier.domKey, keyCode: modifier.keyCode)])
        } else {
            latchedModifiers.insert(modifier)
            sendKeyStrokes([RemoteKeyStroke(code: modifier.domCode, down: true, key: modifier.domKey, keyCode: modifier.keyCode)])
        }
    }

    func releaseAllModifiers() {
        guard !latchedModifiers.isEmpty else { return }
        let releaseStrokes = latchedModifiers.map {
            RemoteKeyStroke(code: $0.domCode, down: false, key: $0.domKey, keyCode: $0.keyCode)
        }
        latchedModifiers.removeAll()
        sendKeyStrokes(releaseStrokes)
    }

    func pasteFromiOSClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            showTransientHint("iPhone 剪贴板为空")
            return
        }
        sendText(text)
        PocketHaptics.impact(.light)
        showTransientHint("已输入剪贴板文本（\(text.count) 字）")
    }

    private func showTransientHint(_ text: String) {
        transientHintTask?.cancel()
        transientHint = text
        transientHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            if self?.transientHint == text {
                self?.transientHint = nil
            }
        }
    }

    private func triggerCursorPulse(_ kind: CursorPulseKind) {
        cursorPulseKind = kind
        cursorPulseToken &+= 1
    }

    private func sendMouseMove(to point: CGPoint, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        if force || now - lastMouseMoveSentAt >= 0.016 {
            trailingMouseMoveTask?.cancel()
            trailingMouseMoveTask = nil
            lastMouseMoveSentAt = now
            evaluateInputCall("mouseMove(\(point.x),\(point.y))")
        } else {
            trailingMouseMoveTask?.cancel()
            trailingMouseMoveTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(18))
                guard !Task.isCancelled, let self else { return }
                self.lastMouseMoveSentAt = ProcessInfo.processInfo.systemUptime
                self.evaluateInputCall("mouseMove(\(self.cursorPosition.x),\(self.cursorPosition.y))")
            }
        }
    }

    func handleTouch(_ event: RemoteTouchEvent) {
        switch event {
        case .click(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            if pointerMode == .trackpad {
                triggerCursorPulse(.primary)
                PocketHaptics.impact(.light)
            }
            evaluateInputCall("click(\(point.x),\(point.y))")
        case .doubleClick(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            if pointerMode == .trackpad {
                triggerCursorPulse(.primary)
                PocketHaptics.impact(.light)
            }
            evaluateInputCall("doubleClick(\(point.x),\(point.y))")
        case .rightClick(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            if pointerMode == .trackpad {
                triggerCursorPulse(.secondary)
            }
            evaluateInputCall("rightClick(\(point.x),\(point.y))")
        case .cursorMoved(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            sendMouseMove(to: point)
        case .dragBegan(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            isCursorDragging = (pointerMode == .trackpad)
            evaluateInputCall("dragStart(\(point.x),\(point.y))")
        case .dragMoved(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            evaluateInputCall("dragMove(\(point.x),\(point.y))")
        case .dragEnded(let point):
            if cursorPosition != point {
                cursorPosition = point
            }
            isCursorDragging = false
            evaluateInputCall("dragEnd(\(point.x),\(point.y))")
        case .scroll(let center, let delta):
            if zoomScale > 1.01 {
                evaluateInputCall("pan(\(delta.x),\(delta.y))")
            } else {
                evaluateInputCall("scroll(\(center.x),\(center.y),\(delta.x),\(delta.y))")
            }
        case .pinch(let center, let relativeScale):
            let nextScale = min(max(zoomScale * relativeScale, 1), 5)
            let appliedScale = nextScale / zoomScale
            zoomScale = nextScale
            evaluateInputCall("zoom(\(center.x),\(center.y),\(appliedScale))")
        }
    }

    private func evaluateInputCall(_ call: String) {
        let js = "window.__pocketCrewRemoteInput && window.__pocketCrewRemoteInput.\(call);"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    fileprivate func installRemoteInputBridge() {
        zoomScale = 1
        let js = """
        (function() {
            var previous = window.__pocketCrewRemoteInputState;
            var state = window.__pocketCrewRemoteInputState = {
                scale: 1,
                tx: 0,
                ty: 0,
                wheelX: previous ? previous.wheelX || 0 : 0,
                wheelY: previous ? previous.wheelY || 0 : 0,
                pointerMask: 0
            };
            var clamp = function(value, min, max) { return Math.min(Math.max(value, min), max); };
            var viewport = function() {
                return {
                    width: document.documentElement.clientWidth || window.innerWidth,
                    height: document.documentElement.clientHeight || window.innerHeight
                };
            };
            var canvas = function() {
                return document.getElementById('noVNC_canvas') || document.querySelector('#noVNC_screen canvas') || document.querySelector('canvas');
            };
            var updateCanvas = function() {
                var target = canvas();
                if (!target) return null;
                target.style.transformOrigin = '0 0';
                target.style.transform = 'translate(' + state.tx + 'px,' + state.ty + 'px) scale(' + state.scale + ')';
                target.style.touchAction = 'none';
                if (target.parentElement) target.parentElement.style.overflow = 'hidden';
                return target;
            };
            var remotePoint = function(nx, ny) {
                var target = canvas();
                if (!target) return null;
                var view = viewport();
                var rect = target.getBoundingClientRect();
                var px = nx * view.width;
                var py = ny * view.height;
                if (px < rect.left || px > rect.right || py < rect.top || py > rect.bottom || rect.width < 1 || rect.height < 1) return null;
                var x = clamp(Math.round((px - rect.left) / rect.width * target.width), 0, Math.max(target.width - 1, 0));
                var y = clamp(Math.round((py - rect.top) / rect.height * target.height), 0, Math.max(target.height - 1, 0));
                // noVNC converts event coordinates back to framebuffer pixels
                // using its own display scale. Undo our CSS-only zoom here so
                // taps continue to target the same remote pixel.
                return {
                    target: target,
                    x: x,
                    y: y,
                    clientX: rect.left + x * target.offsetWidth / Math.max(target.width, 1),
                    clientY: rect.top + y * target.offsetHeight / Math.max(target.height, 1)
                };
            };
            var sendPointer = function(point, mask) {
                if (!point) return;
                var target = point.target;
                var oldMask = state.pointerMask || 0;
                var remoteMask = mask === 0 ? oldMask : mask;
                var button = (remoteMask & 1) ? 0 : ((remoteMask & 4) ? 2 : 1);
                var type = mask === 0 ? (oldMask === 0 ? 'mousemove' : 'mouseup') : (oldMask === 0 ? 'mousedown' : 'mousemove');
                state.pointerMask = mask;
                var domButtons = ((mask & 1) ? 1 : 0) | ((mask & 4) ? 2 : 0) | ((mask & 2) ? 4 : 0);
                target.dispatchEvent(new MouseEvent(type, {
                    clientX: point.clientX, clientY: point.clientY, button: button,
                    buttons: domButtons, bubbles: true, cancelable: true
                }));
            };
            var click = function(nx, ny, mask) {
                var point = remotePoint(nx, ny);
                if (!point) return;
                sendPointer(point, mask);
                sendPointer(point, 0);
            };
            var sendWheel = function(point, mask) {
                if (!point) return;
                var deltaX = mask === 32 ? -50 : (mask === 64 ? 50 : 0);
                var deltaY = mask === 8 ? -50 : (mask === 16 ? 50 : 0);
                point.target.dispatchEvent(new WheelEvent('wheel', {
                    clientX: point.clientX, clientY: point.clientY,
                    deltaX: deltaX, deltaY: deltaY, bubbles: true, cancelable: true
                }));
            };
            window.__pocketCrewRemoteInput = {
                mouseMove: function(nx, ny) {
                    var point = remotePoint(nx, ny);
                    if (!point) return;
                    var target = point.target;
                    var mask = state.pointerMask || 0;
                    var domButtons = ((mask & 1) ? 1 : 0) | ((mask & 4) ? 2 : 0) | ((mask & 2) ? 4 : 0);
                    if (typeof PointerEvent === 'function') {
                        target.dispatchEvent(new PointerEvent('pointermove', {
                            pointerId: 1,
                            pointerType: 'mouse',
                            isPrimary: true,
                            clientX: point.clientX,
                            clientY: point.clientY,
                            button: 0,
                            buttons: domButtons,
                            bubbles: true,
                            cancelable: true
                        }));
                    }
                    target.dispatchEvent(new MouseEvent('mousemove', {
                        clientX: point.clientX,
                        clientY: point.clientY,
                        button: 0,
                        buttons: domButtons,
                        bubbles: true,
                        cancelable: true
                    }));
                },
                click: function(nx, ny) { click(nx, ny, 1); },
                doubleClick: function(nx, ny) {
                    click(nx, ny, 1);
                    setTimeout(function() { click(nx, ny, 1); }, 45);
                },
                rightClick: function(nx, ny) { click(nx, ny, 4); },
                dragStart: function(nx, ny) {
                    var point = remotePoint(nx, ny);
                    if (!point) return;
                    sendPointer(point, 1);
                },
                dragMove: function(nx, ny) {
                    var point = remotePoint(nx, ny);
                    if (!point) return;
                    sendPointer(point, 1);
                },
                dragEnd: function(nx, ny) {
                    var point = remotePoint(nx, ny);
                    if (!point) return;
                    sendPointer(point, 0);
                },
                resetZoom: function() {
                    state.scale = 1;
                    state.tx = 0;
                    state.ty = 0;
                    updateCanvas();
                },
                scroll: function(nx, ny, dx, dy) {
                    var point = remotePoint(nx, ny);
                    if (!point) return;
                    var view = viewport();
                    // Match a touchscreen drag: the remote content follows the
                    // finger, so wheel deltas use the opposite sign. noVNC
                    // emits one VNC wheel step for each 50 CSS pixels.
                    state.wheelX -= dx * view.width;
                    state.wheelY -= dy * view.height;
                    var horizontalSteps = Math.trunc(state.wheelX / 50);
                    var verticalSteps = Math.trunc(state.wheelY / 50);
                    state.wheelX -= horizontalSteps * 50;
                    state.wheelY -= verticalSteps * 50;
                    for (var x = 0; x < Math.abs(horizontalSteps); x++) {
                        sendWheel(point, horizontalSteps > 0 ? 64 : 32);
                    }
                    for (var y = 0; y < Math.abs(verticalSteps); y++) {
                        sendWheel(point, verticalSteps > 0 ? 16 : 8);
                    }
                },
                pan: function(dx, dy) {
                    var target = updateCanvas();
                    if (!target) return;
                    var view = viewport();
                    state.tx += dx * view.width;
                    state.ty += dy * view.height;
                    var rect = target.getBoundingClientRect();
                    var baseLeft = rect.left - (state.tx - dx * view.width);
                    var baseTop = rect.top - (state.ty - dy * view.height);
                    var minX = Math.min(0, view.width - baseLeft - target.offsetWidth * state.scale);
                    var maxX = Math.max(0, -baseLeft);
                    var minY = Math.min(0, view.height - baseTop - target.offsetHeight * state.scale);
                    var maxY = Math.max(0, -baseTop);
                    state.tx = clamp(state.tx, minX, maxX);
                    state.ty = clamp(state.ty, minY, maxY);
                    updateCanvas();
                },
                zoom: function(nx, ny, factor) {
                    var target = updateCanvas();
                    if (!target) return;
                    var view = viewport();
                    var nextScale = clamp(state.scale * factor, 1, 5);
                    var ratio = nextScale / state.scale;
                    var rect = target.getBoundingClientRect();
                    var centerX = nx * view.width;
                    var centerY = ny * view.height;
                    var baseLeft = rect.left - state.tx;
                    var baseTop = rect.top - state.ty;
                    var nextLeft = centerX - (centerX - rect.left) * ratio;
                    var nextTop = centerY - (centerY - rect.top) * ratio;
                    state.tx = nextLeft - baseLeft;
                    state.ty = nextTop - baseTop;
                    state.scale = nextScale;
                    var minX = Math.min(0, view.width - baseLeft - target.offsetWidth * state.scale);
                    var maxX = Math.max(0, -baseLeft);
                    var minY = Math.min(0, view.height - baseTop - target.offsetHeight * state.scale);
                    var maxY = Math.max(0, -baseTop);
                    state.tx = clamp(state.tx, minX, maxX);
                    state.ty = clamp(state.ty, minY, maxY);
                    updateCanvas();
                }
            };
            document.documentElement.style.overflow = 'hidden';
            document.body.style.overflow = 'hidden';
            var controlBar = document.getElementById('noVNC_control_bar');
            if (controlBar) controlBar.style.display = 'none';
            var reportInteractionMode = function() {
                var connectDialog = document.getElementById('noVNC_connect_dlg');
                var dialog = document.getElementById('noVNC_credentials_dlg');
                var needsInput = !!(
                    (connectDialog && connectDialog.classList.contains('noVNC_open')) ||
                    (dialog && dialog.classList.contains('noVNC_open'))
                );
                var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pocketCrewInteractionMode;
                if (handler) handler.postMessage(needsInput);
                var bar = document.getElementById('noVNC_control_bar');
                if (bar) bar.style.display = 'none';
                updateCanvas();
            };
            if (window.__pocketCrewInteractionObserver) window.__pocketCrewInteractionObserver.disconnect();
            if (document.body) {
                window.__pocketCrewInteractionObserver = new MutationObserver(reportInteractionMode);
                window.__pocketCrewInteractionObserver.observe(document.body, {
                    subtree: true, childList: true, attributes: true, attributeFilter: ['class']
                });
            }
            reportInteractionMode();
            updateCanvas();
        })();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
        if pointerMode == .trackpad {
            sendMouseMove(to: cursorPosition, force: true)
        }
    }

    func sendShortcut(_ shortcut: RemoteKeyShortcut) {
        if shortcut == .windows {
            let js = """
            (function() {
                var button = document.getElementById('noVNC_toggle_windows_button');
                if (!button) return;
                button.click();
                setTimeout(function() { button.click(); }, 120);
            })();
            """
            webView?.evaluateJavaScript(js, completionHandler: nil)
            return
        }

        sendKeyStrokes(shortcut.keyStrokes)
        releaseAllModifiers()
    }

    func sendText(_ text: String) {
        guard !text.isEmpty,
              let data = try? JSONEncoder().encode(text),
              let payload = String(data: data, encoding: .utf8) else {
            return
        }

        // If a modifier like Ctrl or Alt is latched and the user typed a single ASCII key,
        // send it as a keydown/keyup so combinations like Ctrl+A / Ctrl+S work naturally.
        if !latchedModifiers.isEmpty, text.count == 1, let scalar = text.unicodeScalars.first, scalar.isASCII {
            let char = String(scalar)
            let upper = char.uppercased()
            let keyCode = Int(upper.unicodeScalars.first?.value ?? 0)
            let code = (upper >= "A" && upper <= "Z") ? "Key\(upper)" : ((upper >= "0" && upper <= "9") ? "Digit\(upper)" : upper)
            sendKeyStrokes([
                RemoteKeyStroke(code: code, down: true, key: char, keyCode: keyCode),
                RemoteKeyStroke(code: code, down: false, key: char, keyCode: keyCode)
            ])
            releaseAllModifiers()
            return
        }

        let js = """
        (function(committedText) {
            var input = document.getElementById('noVNC_keyboardinput');
            if (!input) return;
            var state = window.__pocketCrewRemoteKeyboard || (window.__pocketCrewRemoteKeyboard = {});
            var filler = new Array(100).join('_');
            var previous = state.value || input.value || filler;
            var next = previous + committedText;
            input.value = next;
            try { input.setSelectionRange(next.length, next.length); } catch (e) {}
            input.dispatchEvent(new Event('input', { bubbles: true }));
            state.value = next.length > 200 ? filler : next;
            input.value = state.value;
            try { input.setSelectionRange(input.value.length, input.value.length); } catch (e) {}
        })(\(payload));
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func sendBackspace() {
        sendKeyStrokes([
            RemoteKeyStroke(code: "Backspace", down: true, key: "Backspace", keyCode: 8),
            RemoteKeyStroke(code: "Backspace", down: false, key: "Backspace", keyCode: 8)
        ])
    }

    private func sendKeyStrokes(_ strokes: [RemoteKeyStroke]) {
        guard !strokes.isEmpty,
              let data = try? JSONEncoder().encode(strokes),
              let payload = String(data: data, encoding: .utf8) else {
            return
        }

        let js = """
        (function(events) {
            var input = document.getElementById('noVNC_keyboardinput');
            if (!input) return;
            events.forEach(function(event) {
                input.dispatchEvent(new KeyboardEvent(event.down ? 'keydown' : 'keyup', {
                    key: event.key, code: event.code, keyCode: event.keyCode,
                    which: event.keyCode, bubbles: true, cancelable: true
                }));
            });
        })(\(payload));
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

struct RemoteDesktopView: View {
    let session: RemoteScreenSession
    let onClose: () -> Void

    @StateObject private var controller = RemoteDesktopController()
    @State private var showControls = true
    @State private var keyboardActive = false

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

            RemoteTouchSurface(
                pointerMode: controller.pointerMode,
                dragModeEnabled: controller.dragModeEnabled,
                cursorPosition: $controller.cursorPosition,
                onEvent: controller.handleTouch
            )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(!controller.needsWebPageInput)
                .accessibilityHidden(true)

            if controller.pointerMode == .trackpad
                && !controller.needsWebPageInput
                && !controller.isLoading
                && controller.loadError == nil {
                RemoteVirtualCursorOverlay(
                    normalizedPosition: controller.cursorPosition,
                    pulseToken: controller.cursorPulseToken,
                    pulseKind: controller.cursorPulseKind,
                    isDragging: controller.isCursorDragging
                )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            RemoteKeyboardInput(
                isActive: $keyboardActive,
                onText: controller.sendText,
                onBackspace: controller.sendBackspace,
                onReturn: { controller.sendShortcut(.enter) }
            )
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)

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
                if showControls {
                    topBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    HStack {
                        Spacer()
                        collapsedControlsPill
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topTrailing)))
                }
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
        .onDisappear {
            keyboardActive = false
            controller.releaseAllModifiers()
            controller.cancelPendingTasks()
        }
    }

    private var collapsedControlsPill: some View {
        Button {
            PocketHaptics.selection()
            withAnimation(.snappy(duration: 0.24)) {
                showControls = true
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: controller.pointerMode.symbol)
                    .font(.system(size: 11, weight: .semibold))
                if controller.currentZoomScale > 1.01 {
                    Text(String(format: "%.1fx", controller.currentZoomScale))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .glassEffect(.regular.tint(.black.opacity(0.42)), in: .capsule)
        }
        .buttonStyle(.plain)
        .opacity(0.78)
        .accessibilityLabel("展开远程桌面工具栏")
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Label("返回", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .capsule)
            }
            .buttonStyle(.plain)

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
            .background(.black.opacity(0.48), in: Capsule())

            Spacer()

            if controller.currentZoomScale > 1.01 {
                Button {
                    PocketHaptics.selection()
                    controller.resetZoom()
                } label: {
                    Text(String(format: "%.1fx", controller.currentZoomScale))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .glassEffect(.regular.tint(PocketPalette.accent.opacity(0.72)), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置缩放为 100%")
            }

            Button {
                PocketHaptics.impact(.light)
                controller.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新加载远程屏幕")

            Button {
                PocketHaptics.selection()
                withAnimation(.snappy(duration: 0.24)) {
                    showControls = false
                }
            } label: {
                Label("收起", systemImage: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起工具栏进入全屏")
        }
    }

    private var pointerModeHintText: String {
        switch controller.pointerMode {
        case .direct:
            return controller.dragModeEnabled
                ? "拖拽模式已开启 · 单指按住拖动选区或窗口（双指仍可滚屏/缩放）"
                : "点按单击 · 双击左键 · 长按右键 · 拖动滚动 · 捏合缩放"
        case .trackpad:
            return controller.dragModeEnabled
                ? "触控板拖拽模式 · 单指拖动选区或窗口 · 双指滚屏/缩放"
                : "单指移光标 · 轻点左键 · 双指轻点右键 · 长按拖动 · 双指滚动/缩放"
        }
    }

    private var pointerModeSwitchPill: some View {
        HStack(spacing: 2) {
            ForEach(RemotePointerMode.allCases) { mode in
                let isSelected = controller.pointerMode == mode
                Button {
                    controller.setPointerMode(mode)
                } label: {
                    Label(mode.rawValue, systemImage: mode.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.74))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(PocketPalette.accent.opacity(0.9))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.rawValue)模式")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .glassEffect(.regular.tint(.black.opacity(0.5)), in: .capsule)
    }

    private var shortcutBar: some View {
        VStack(spacing: 5) {
            if let hint = controller.transientHint {
                Text(hint)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.68), in: Capsule())
                    .transition(.opacity)
            } else {
                Text(pointerModeHintText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(controller.dragModeEnabled ? Color(red: 1.0, green: 0.78, blue: 0.36) : .white.opacity(0.86))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.45), in: Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pointerModeSwitchPill

                    Button {
                        PocketHaptics.selection()
                        keyboardActive.toggle()
                    } label: {
                        Label(keyboardActive ? "收起键盘" : "键盘", systemImage: "keyboard")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .glassEffect(.regular.tint(PocketPalette.accent.opacity(0.75)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开 iOS 键盘，文字将发送到远程电脑当前焦点")

                    Button {
                        controller.toggleDragMode()
                    } label: {
                        Label("拖拽", systemImage: controller.dragModeEnabled ? "hand.draw.fill" : "hand.draw")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .glassEffect(
                                .regular.tint(controller.dragModeEnabled ? PocketPalette.amber.opacity(0.88) : .black.opacity(0.48)),
                                in: .capsule
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.dragModeEnabled ? "关闭左键拖拽模式" : "开启左键拖拽模式")

                    Button {
                        controller.pasteFromiOSClipboard()
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .glassEffect(.regular.tint(.black.opacity(0.48)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("将 iPhone 剪贴板文本发送到远端焦点")

                    ForEach(RemoteModifierKey.allCases) { modifier in
                        let isLatched = controller.latchedModifiers.contains(modifier)
                        Button {
                            controller.toggleModifier(modifier)
                        } label: {
                            Text(modifier.rawValue)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .frame(height: 34)
                                .glassEffect(
                                    .regular.tint(isLatched ? PocketPalette.violet.opacity(0.88) : .black.opacity(0.48)),
                                    in: .capsule
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(modifier.rawValue) 修饰键\(isLatched ? "已按下" : "")")
                    }

                    ForEach(RemoteKeyShortcut.allCases) { shortcut in
                        Button {
                            PocketHaptics.impact(.light)
                            controller.sendShortcut(shortcut)
                        } label: {
                            Group {
                                if ["↑", "↓", "←", "→"].contains(shortcut.rawValue) {
                                    Text(shortcut.rawValue)
                                        .font(.caption.monospaced().weight(.bold))
                                        .frame(width: 34, height: 34)
                                } else {
                                    Text(shortcut.rawValue)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .padding(.horizontal, 11)
                                        .frame(height: 34)
                                }
                            }
                            .foregroundStyle(.white)
                            .glassEffect(.regular.tint(.black.opacity(0.48)), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(shortcut.accessibilityLabel)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
    }
}

private struct RemoteVirtualCursorOverlay: View {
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

private struct PointerArrowShape: Shape {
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
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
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
