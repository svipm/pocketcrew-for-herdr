import SwiftUI
import UIKit

/// Interaction mode for the remote desktop touch overlay.
enum RemotePointerMode: String, CaseIterable, Identifiable, Sendable {
    case direct = "直触"
    case trackpad = "触控板"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .direct: return "hand.tap"
        case .trackpad: return "cursorarrow.motionlines"
        }
    }
}

/// A normalized touch event emitted by RemoteTouchSurface.
enum RemoteTouchEvent {
    /// A one-finger tap, reported at the normalized target location (touch or virtual cursor).
    case click(point: CGPoint)

    /// A one-finger double tap, reported at the normalized target location.
    case doubleClick(point: CGPoint)

    /// A one-finger long press (or two-finger tap in trackpad mode), reported at the target location.
    case rightClick(point: CGPoint)

    /// Virtual cursor moved to a new normalized position in trackpad mode.
    case cursorMoved(point: CGPoint)

    /// A one-finger mouse drag lifecycle (used when drag mode is active or during trackpad long-press drag).
    case dragBegan(point: CGPoint)
    case dragMoved(point: CGPoint)
    case dragEnded(point: CGPoint)

    /// A one or two-finger scroll. The center is the normalized anchor (touch centroid in direct mode,
    /// virtual cursor in trackpad mode) and delta is incremental movement divided by view size.
    case scroll(center: CGPoint, delta: CGPoint)

    /// A two-finger pinch. The center is normalized and scale is the relative
    /// multiplier since the previous event (values above 1 expand).
    case pinch(center: CGPoint, scale: CGFloat)
}

/// Captures touch gestures in a transparent UIKit view and reports normalized events.
struct RemoteTouchSurface: UIViewRepresentable {
    var pointerMode: RemotePointerMode
    var dragModeEnabled: Bool
    @Binding var cursorPosition: CGPoint
    let onEvent: (RemoteTouchEvent) -> Void

    init(
        pointerMode: RemotePointerMode = .direct,
        dragModeEnabled: Bool = false,
        cursorPosition: Binding<CGPoint> = .constant(CGPoint(x: 0.5, y: 0.5)),
        onEvent: @escaping (RemoteTouchEvent) -> Void
    ) {
        self.pointerMode = pointerMode
        self.dragModeEnabled = dragModeEnabled
        self._cursorPosition = cursorPosition
        self.onEvent = onEvent
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            pointerMode: pointerMode,
            dragModeEnabled: dragModeEnabled,
            cursorBinding: $cursorPosition,
            onEvent: onEvent
        )
    }

    func makeUIView(context: Context) -> RemoteTouchGestureView {
        let view = RemoteTouchGestureView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: RemoteTouchGestureView, context: Context) {
        context.coordinator.pointerMode = pointerMode
        context.coordinator.dragModeEnabled = dragModeEnabled
        context.coordinator.cursorBinding = $cursorPosition
        context.coordinator.syncCursorFromBinding(cursorPosition)
        context.coordinator.onEvent = onEvent
        uiView.coordinator = context.coordinator
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pointerMode: RemotePointerMode
        var dragModeEnabled: Bool
        var cursorBinding: Binding<CGPoint>
        var onEvent: (RemoteTouchEvent) -> Void

        private var cursorPosition: CGPoint
        private weak var twoFingerTap: UITapGestureRecognizer?
        private weak var twoFingerPan: UIPanGestureRecognizer?
        private weak var pinchRecognizer: UIPinchGestureRecognizer?

        private var activePanMode: RemotePointerMode?
        private var lastOneFingerTranslation = CGPoint.zero
        private var isActiveMouseDrag = false

        private var isTrackpadLongPressActive = false
        private var isLongPressDragging = false
        private var longPressAnchor = CGPoint.zero
        private var longPressLastLocation = CGPoint.zero

        private var lastScrollTranslation = CGPoint.zero
        private var lastPinchScale: CGFloat = 1
        private var suppressTwoFingerPanUntilEnd = false

        init(
            pointerMode: RemotePointerMode,
            dragModeEnabled: Bool,
            cursorBinding: Binding<CGPoint>,
            onEvent: @escaping (RemoteTouchEvent) -> Void
        ) {
            self.pointerMode = pointerMode
            self.dragModeEnabled = dragModeEnabled
            self.cursorBinding = cursorBinding
            self.cursorPosition = Self.clamped(cursorBinding.wrappedValue)
            self.onEvent = onEvent
        }

        func syncCursorFromBinding(_ external: CGPoint) {
            guard activePanMode == nil && !isTrackpadLongPressActive else { return }
            cursorPosition = Self.clamped(external)
        }

        func configureRecognizers(
            twoFingerTap: UITapGestureRecognizer,
            twoFingerPan: UIPanGestureRecognizer,
            pinch: UIPinchGestureRecognizer
        ) {
            self.twoFingerTap = twoFingerTap
            self.twoFingerPan = twoFingerPan
            self.pinchRecognizer = pinch
        }

        func handleTap(_ recognizer: UITapGestureRecognizer, in view: UIView) {
            guard recognizer.state == .ended else { return }
            switch pointerMode {
            case .direct:
                let point = normalized(recognizer.location(in: view), in: view)
                setCursor(point)
                onEvent(.click(point: point))
            case .trackpad:
                onEvent(.click(point: cursorPosition))
            }
        }

        func handleDoubleTap(_ recognizer: UITapGestureRecognizer, in view: UIView) {
            guard recognizer.state == .ended else { return }
            switch pointerMode {
            case .direct:
                let point = normalized(recognizer.location(in: view), in: view)
                setCursor(point)
                onEvent(.doubleClick(point: point))
            case .trackpad:
                onEvent(.doubleClick(point: cursorPosition))
            }
        }

        func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer, in view: UIView) {
            guard pointerMode == .trackpad,
                  recognizer.state == .ended,
                  !isPinchActive else { return }
            let feedback = UIImpactFeedbackGenerator(style: .medium)
            feedback.impactOccurred()
            onEvent(.rightClick(point: cursorPosition))
        }

        func handleLongPress(_ recognizer: UILongPressGestureRecognizer, in view: UIView) {
            switch recognizer.state {
            case .began:
                let feedback = UIImpactFeedbackGenerator(style: .medium)
                feedback.impactOccurred()
                switch pointerMode {
                case .direct:
                    let point = normalized(recognizer.location(in: view), in: view)
                    setCursor(point)
                    isTrackpadLongPressActive = false
                    isLongPressDragging = false
                    onEvent(.rightClick(point: point))
                case .trackpad:
                    let location = recognizer.location(in: view)
                    longPressAnchor = location
                    longPressLastLocation = location
                    isTrackpadLongPressActive = true
                    isLongPressDragging = false
                }
            case .changed:
                guard isTrackpadLongPressActive else { return }
                let current = recognizer.location(in: view)
                if !isLongPressDragging {
                    let distance = hypot(current.x - longPressAnchor.x, current.y - longPressAnchor.y)
                    guard distance >= 6 else { return }
                    isLongPressDragging = true
                    let feedback = UIImpactFeedbackGenerator(style: .light)
                    feedback.impactOccurred()
                    onEvent(.dragBegan(point: cursorPosition))
                    let initialDelta = CGPoint(
                        x: current.x - longPressAnchor.x,
                        y: current.y - longPressAnchor.y
                    )
                    longPressLastLocation = current
                    advanceCursor(by: initialDelta, gain: 1.35, in: view)
                    onEvent(.dragMoved(point: cursorPosition))
                } else {
                    let delta = CGPoint(
                        x: current.x - longPressLastLocation.x,
                        y: current.y - longPressLastLocation.y
                    )
                    longPressLastLocation = current
                    advanceCursor(by: delta, gain: 1.35, in: view)
                    onEvent(.dragMoved(point: cursorPosition))
                }
            case .ended:
                guard isTrackpadLongPressActive else { return }
                isTrackpadLongPressActive = false
                if isLongPressDragging {
                    isLongPressDragging = false
                    onEvent(.dragEnded(point: cursorPosition))
                } else {
                    onEvent(.rightClick(point: cursorPosition))
                }
            case .cancelled, .failed:
                if isLongPressDragging {
                    isLongPressDragging = false
                    onEvent(.dragEnded(point: cursorPosition))
                }
                isTrackpadLongPressActive = false
            default:
                break
            }
        }

        func handleOneFingerPan(_ recognizer: UIPanGestureRecognizer, in view: UIView) {
            let mode = activePanMode ?? pointerMode
            switch mode {
            case .direct:
                handleDirectOneFingerPan(recognizer, in: view)
            case .trackpad:
                handleTrackpadOneFingerPan(recognizer, in: view)
            }
        }

        private func handleDirectOneFingerPan(_ recognizer: UIPanGestureRecognizer, in view: UIView) {
            let point = normalized(recognizer.location(in: view), in: view)
            switch recognizer.state {
            case .began:
                activePanMode = .direct
                lastOneFingerTranslation = recognizer.translation(in: view)
                if dragModeEnabled {
                    isActiveMouseDrag = true
                    setCursor(point)
                    onEvent(.dragBegan(point: point))
                } else {
                    isActiveMouseDrag = false
                }
            case .changed:
                if isActiveMouseDrag {
                    setCursor(point)
                    onEvent(.dragMoved(point: point))
                    return
                }
                let translation = recognizer.translation(in: view)
                let delta = CGPoint(
                    x: (translation.x - lastOneFingerTranslation.x) / max(view.bounds.width, 1),
                    y: (translation.y - lastOneFingerTranslation.y) / max(view.bounds.height, 1)
                )
                lastOneFingerTranslation = translation
                onEvent(.scroll(
                    center: point,
                    delta: delta
                ))
            case .ended, .cancelled, .failed:
                if isActiveMouseDrag {
                    isActiveMouseDrag = false
                    setCursor(point)
                    onEvent(.dragEnded(point: point))
                }
                lastOneFingerTranslation = .zero
                activePanMode = nil
            default:
                break
            }
        }

        private func handleTrackpadOneFingerPan(_ recognizer: UIPanGestureRecognizer, in view: UIView) {
            switch recognizer.state {
            case .began:
                activePanMode = .trackpad
                let translation = recognizer.translation(in: view)
                lastOneFingerTranslation = translation
                let gain = trackpadGain(for: recognizer.velocity(in: view))
                if dragModeEnabled {
                    isActiveMouseDrag = true
                    onEvent(.dragBegan(point: cursorPosition))
                    if translation != .zero {
                        advanceCursor(by: translation, gain: gain, in: view)
                        onEvent(.dragMoved(point: cursorPosition))
                    }
                } else {
                    isActiveMouseDrag = false
                    if translation != .zero {
                        advanceCursor(by: translation, gain: gain, in: view)
                    }
                    onEvent(.cursorMoved(point: cursorPosition))
                }
            case .changed:
                let translation = recognizer.translation(in: view)
                let delta = CGPoint(
                    x: translation.x - lastOneFingerTranslation.x,
                    y: translation.y - lastOneFingerTranslation.y
                )
                lastOneFingerTranslation = translation
                let gain = trackpadGain(for: recognizer.velocity(in: view))
                advanceCursor(by: delta, gain: gain, in: view)
                if isActiveMouseDrag {
                    onEvent(.dragMoved(point: cursorPosition))
                } else {
                    onEvent(.cursorMoved(point: cursorPosition))
                }
            case .ended, .cancelled, .failed:
                if isActiveMouseDrag {
                    isActiveMouseDrag = false
                    onEvent(.dragEnded(point: cursorPosition))
                } else {
                    onEvent(.cursorMoved(point: cursorPosition))
                }
                lastOneFingerTranslation = .zero
                activePanMode = nil
            default:
                break
            }
        }

        func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer, in view: UIView) {
            switch recognizer.state {
            case .began:
                lastScrollTranslation = recognizer.translation(in: view)
                suppressTwoFingerPanUntilEnd = suppressTwoFingerPanUntilEnd || isPinchActive
            case .changed:
                let translation = recognizer.translation(in: view)
                if isPinchActive {
                    suppressTwoFingerPanUntilEnd = true
                }
                guard !suppressTwoFingerPanUntilEnd else {
                    lastScrollTranslation = translation
                    return
                }
                let delta = CGPoint(
                    x: (translation.x - lastScrollTranslation.x) / max(view.bounds.width, 1),
                    y: (translation.y - lastScrollTranslation.y) / max(view.bounds.height, 1)
                )
                lastScrollTranslation = translation
                let anchor = pointerMode == .trackpad
                    ? cursorPosition
                    : normalized(recognizer.location(in: view), in: view)
                onEvent(.scroll(
                    center: anchor,
                    delta: delta
                ))
            case .ended, .cancelled, .failed:
                lastScrollTranslation = .zero
                suppressTwoFingerPanUntilEnd = false
            default:
                break
            }
        }

        func handlePinch(_ recognizer: UIPinchGestureRecognizer, in view: UIView) {
            switch recognizer.state {
            case .began:
                suppressTwoFingerPanUntilEnd = true
                synchronizeTwoFingerPanTranslation(in: view)
                lastPinchScale = recognizer.scale
            case .changed:
                suppressTwoFingerPanUntilEnd = true
                synchronizeTwoFingerPanTranslation(in: view)
                let scale = recognizer.scale / max(lastPinchScale, 0.001)
                lastPinchScale = recognizer.scale
                onEvent(.pinch(
                    center: normalized(recognizer.location(in: view), in: view),
                    scale: scale
                ))
            case .ended, .cancelled, .failed:
                synchronizeTwoFingerPanTranslation(in: view)
                lastPinchScale = 1
            default:
                break
            }
        }

        private var isPinchActive: Bool {
            pinchRecognizer?.state == .began || pinchRecognizer?.state == .changed
        }

        private func synchronizeTwoFingerPanTranslation(in view: UIView) {
            guard let twoFingerPan,
                  twoFingerPan.state == .began || twoFingerPan.state == .changed else { return }
            lastScrollTranslation = twoFingerPan.translation(in: view)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === twoFingerTap {
                return pointerMode == .trackpad
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            (gestureRecognizer === twoFingerPan && otherGestureRecognizer === pinchRecognizer)
                || (otherGestureRecognizer === twoFingerPan && gestureRecognizer === pinchRecognizer)
        }

        private func advanceCursor(by deltaPoints: CGPoint, gain: CGFloat, in view: UIView) {
            let width = max(view.bounds.width, 1)
            let height = max(view.bounds.height, 1)
            let next = CGPoint(
                x: cursorPosition.x + (deltaPoints.x / width) * gain,
                y: cursorPosition.y + (deltaPoints.y / height) * gain
            )
            setCursor(next)
        }

        private func setCursor(_ point: CGPoint) {
            let clamped = Self.clamped(point)
            cursorPosition = clamped
            if cursorBinding.wrappedValue != clamped {
                cursorBinding.wrappedValue = clamped
            }
        }

        private func trackpadGain(for velocity: CGPoint) -> CGFloat {
            let speed = hypot(velocity.x, velocity.y)
            if speed < 60 {
                return 1.0
            } else if speed < 260 {
                let progress = (speed - 60) / 200
                return 1.0 + progress * 0.35
            } else {
                let progress = min((speed - 260) / 600, 1.0)
                return 1.35 + progress * 0.45
            }
        }

        private func normalized(_ point: CGPoint, in view: UIView) -> CGPoint {
            Self.clamped(
                CGPoint(
                    x: point.x / max(view.bounds.width, 1),
                    y: point.y / max(view.bounds.height, 1)
                )
            )
        }

        private static func clamped(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: min(max(point.x, 0), 1),
                y: min(max(point.y, 0), 1)
            )
        }
    }
}

final class RemoteTouchGestureView: UIView {
    weak var coordinator: RemoteTouchSurface.Coordinator? {
        didSet { bindActions() }
    }

    private var recognizers: [UIGestureRecognizer] = []
    private var twoFingerTap: UITapGestureRecognizer?
    private var twoFingerPan: UIPanGestureRecognizer?
    private var pinch: UIPinchGestureRecognizer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureView()
        installRecognizers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureView()
        installRecognizers()
    }

    private func configureView() {
        isOpaque = false
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        isAccessibilityElement = false
    }

    private func installRecognizers() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.numberOfTouchesRequired = 1
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTouchesRequired = 1
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.numberOfTouchesRequired = 1
        longPress.minimumPressDuration = 0.5
        longPress.cancelsTouchesInView = false

        let oneFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
        oneFingerPan.minimumNumberOfTouches = 1
        oneFingerPan.maximumNumberOfTouches = 1
        oneFingerPan.cancelsTouchesInView = false

        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        scrollPan.minimumNumberOfTouches = 2
        scrollPan.maximumNumberOfTouches = 2
        scrollPan.cancelsTouchesInView = false

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false

        // A single tap waits for competing one-finger gestures to fail so
        // double-taps, long presses, and drags do not double-fire a click.
        tap.require(toFail: doubleTap)
        tap.require(toFail: longPress)
        tap.require(toFail: oneFingerPan)
        oneFingerPan.require(toFail: longPress)

        self.twoFingerTap = twoFingerTap
        self.twoFingerPan = scrollPan
        self.pinch = pinch
        recognizers = [tap, doubleTap, twoFingerTap, longPress, oneFingerPan, scrollPan, pinch]
        recognizers.forEach(addGestureRecognizer)
    }

    private func bindActions() {
        guard let coordinator else { return }
        recognizers.forEach { $0.delegate = coordinator }
        if let twoFingerTap, let twoFingerPan, let pinch {
            coordinator.configureRecognizers(
                twoFingerTap: twoFingerTap,
                twoFingerPan: twoFingerPan,
                pinch: pinch
            )
        }
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleTap(recognizer, in: self)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleDoubleTap(recognizer, in: self)
    }

    @objc private func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleTwoFingerTap(recognizer, in: self)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        coordinator?.handleLongPress(recognizer, in: self)
    }

    @objc private func handleOneFingerPan(_ recognizer: UIPanGestureRecognizer) {
        coordinator?.handleOneFingerPan(recognizer, in: self)
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        coordinator?.handleTwoFingerPan(recognizer, in: self)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        coordinator?.handlePinch(recognizer, in: self)
    }
}
