import XCTest
@testable import PocketCrew

@MainActor
final class RemoteDesktopControllerTests: XCTestCase {
    func testPinchZoomIsClampedAndReset() {
        let controller = RemoteDesktopController()

        controller.handleTouch(.pinch(center: CGPoint(x: 0.5, y: 0.5), scale: 99))
        XCTAssertEqual(controller.currentZoomScale, 5, accuracy: 0.001)

        controller.handleTouch(.pinch(center: CGPoint(x: 0.5, y: 0.5), scale: 0.001))
        XCTAssertEqual(controller.currentZoomScale, 1, accuracy: 0.001)

        controller.handleTouch(.pinch(center: CGPoint(x: 0.5, y: 0.5), scale: 2))
        XCTAssertEqual(controller.currentZoomScale, 2, accuracy: 0.001)
        controller.resetZoom()
        XCTAssertEqual(controller.currentZoomScale, 1, accuracy: 0.001)
    }

    func testPointerModeAndDragStateTransitions() {
        let controller = RemoteDesktopController()
        XCTAssertEqual(controller.pointerMode, .direct)
        XCTAssertFalse(controller.dragModeEnabled)

        controller.setPointerMode(.trackpad)
        controller.toggleDragMode()
        XCTAssertEqual(controller.pointerMode, .trackpad)
        XCTAssertTrue(controller.dragModeEnabled)

        controller.toggleDragMode()
        XCTAssertFalse(controller.dragModeEnabled)
        controller.setPointerMode(.direct)
        XCTAssertEqual(controller.pointerMode, .direct)
    }
}
