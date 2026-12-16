import SwiftUI
import UIKit

/// A normalized touch event emitted by RemoteTouchSurface.
enum RemoteTouchEvent {
    /// A one-finger tap, reported at the normalized release location.
    case click(point: CGPoint)

    /// A one-finger double tap, reported at the normalized release location.
    case doubleClick(point: CGPoint)

    /// A one-finger long press, reported once after the press is recognized.
    case rightClick(point: CGPoint)

    /// A one-finger mouse drag lifecycle (used when left-button drag mode is active).
    case dragBegan(point: CGPoint)
    case dragMoved(point: CGPoint)
    case dragEnded(point: CGPoint)

    /// A one or two-finger drag. The center is the normalized touch centroid and the
    /// delta is incremental movement divided by the view's width and height.
    case scroll(center: CGPoint, delta: CGPoint)

    /// A two-finger pinch. The center is normalized and scale is the relative
    /// multiplier since the previous event (values above 1 expand).
    case pinch(center: CGPoint, scale: CGFloat)
}

/// Captures touch gestures in a transparent UIKit view and reports normalized events.
struct RemoteTouchSurface: UIViewRepresentable {
    var dragModeEnabled: Bool = false
    let onEvent: (RemoteTouchEvent) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(dragModeEnabled: dragModeEnabled, onEvent: onEvent)
    }

    func makeUIView(context: Context) -> RemoteTouchGestureView {
        let view = RemoteTouchGestureView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: RemoteTouchGestureView, context: Context) {
        context.coordinator.dragModeEnabled = dragModeEnabled
        context.coordinator.onEvent = onEvent
        uiView.coordinator = context.coordinator
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var dragModeEnabled: Bool
        var onEvent: (RemoteTouchEvent) -> Void

        private weak var twoFingerPan: UIPanGestureRecognizer?
        private weak var pinchRecognizer: UIPinchGestureRecognizer?
        private var lastOneFingerTranslation = CGPoint.zero
        private var isActiveMouseDrag = false
        private var lastScrollTranslation = CGPoint.zero
        private var lastPinchScale: CGFloat = 1
        private var suppressTwoFingerPanUntilEnd = false

        init(dragModeEnabled: Bool, onEvent: @escaping (RemoteTouchEvent) -> Void) {
            self.dragModeEnabled = dragModeEnabled
            self.onEvent = onEvent
        }

        func setSimultaneousGesturePair(
            twoFingerPan: UIPanGestureRecognizer,
            pinch: UIPinchGestureRecognizer
        ) {
            self.twoFingerPan = twoFingerPan
            pinchRecognizer = pinch
        }

        func handleTap(_ recognizer: UITapGestureRecognizer, in view: UIView) {
            guard recognizer.state == .ended else { return }
            onEvent(.click(point: normalized(recognizer.location(in: view), in: view)))
        }

        func handleDoubleTap(_ recognizer: UITapGestureRecognizer, in view: UIView) {
            guard recognizer.state == .ended else { return }
            onEvent(.doubleClick(point: normalized(recognizer.location(in: view), in: view)))
        }

        func handleLongPress(_ recognizer: UILongPressGestureRecognizer, in view: UIView) {
            guard recognizer.state == .began else { return }
            let feedback = UIImpactFeedbackGenerator(style: .medium)
            feedback.impactOccurred()
            onEvent(.rightClick(point: normalized(recognizer.location(in: view), in: view)))
        }

        func handleOneFingerPan(_ recognizer: UIPanGestureRecognizer, in view: UIView) {
            let point = normalized(recognizer.location(in: view), in: view)
            switch recognizer.state {
            case .began:
                lastOneFingerTranslation = recognizer.translation(in: view)
                if dragModeEnabled {
                    isActiveMouseDrag = true
                    onEvent(.dragBegan(point: point))
                } else {
                    isActiveMouseDrag = false
                }
            case .changed:
                if isActiveMouseDrag {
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
                    onEvent(.dragEnded(point: point))
                }
                lastOneFingerTranslation = .zero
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
                onEvent(.scroll(
                    center: normalized(recognizer.location(in: view), in: view),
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

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            (gestureRecognizer === twoFingerPan && otherGestureRecognizer === pinchRecognizer)
                || (otherGestureRecognizer === twoFingerPan && gestureRecognizer === pinchRecognizer)
        }

        private func normalized(_ point: CGPoint, in view: UIView) -> CGPoint {
            CGPoint(
                x: min(max(point.x / max(view.bounds.width, 1), 0), 1),
                y: min(max(point.y / max(view.bounds.height, 1), 0), 1)
            )
        }
    }
}

final class RemoteTouchGestureView: UIView {
    weak var coordinator: RemoteTouchSurface.Coordinator? {
        didSet { bindActions() }
    }

    private var recognizers: [UIGestureRecognizer] = []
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

        self.twoFingerPan = scrollPan
        self.pinch = pinch
        recognizers = [tap, doubleTap, longPress, oneFingerPan, scrollPan, pinch]
        recognizers.forEach(addGestureRecognizer)
    }

    private func bindActions() {
        guard let coordinator else { return }
        recognizers.forEach { $0.delegate = coordinator }
        if let twoFingerPan, let pinch {
            coordinator.setSimultaneousGesturePair(twoFingerPan: twoFingerPan, pinch: pinch)
        }
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleTap(recognizer, in: self)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleDoubleTap(recognizer, in: self)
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
