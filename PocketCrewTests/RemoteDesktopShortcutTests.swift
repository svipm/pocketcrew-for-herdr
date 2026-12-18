import Foundation
import XCTest
@testable import PocketCrew

final class RemoteDesktopShortcutTests: XCTestCase {
    func testShortcutLabelsAndAccessibilityRemainStable() {
        XCTAssertEqual(RemoteModifierKey.allCases.map(\.rawValue), ["Ctrl", "Alt", "Shift"])
        XCTAssertEqual(RemoteKeyShortcut.allCases.map(\.rawValue), ["Esc", "Tab", "Ctrl+C", "Ctrl+V", "Win", "Enter", "↑", "↓", "←", "→"])
        XCTAssertEqual(RemoteKeyShortcut.windows.accessibilityLabel, "Windows 键")
        XCTAssertEqual(RemoteKeyShortcut.arrowLeft.accessibilityLabel, "向左")
    }

    func testShortcutStrokePayloadContainsBalancedKeyDownAndKeyUpEvents() throws {
        let strokes = RemoteKeyShortcut.ctrlC.keyStrokes
        XCTAssertEqual(strokes.count, 4)
        XCTAssertEqual(strokes.map(\.code), ["ControlLeft", "KeyC", "KeyC", "ControlLeft"])
        XCTAssertEqual(strokes.map(\.down), [true, true, false, false])
        XCTAssertEqual(strokes.map(\.keyCode), [17, 67, 67, 17])

        let data = try JSONEncoder().encode(strokes)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("ControlLeft"))
        XCTAssertTrue(json.contains("KeyC"))
        XCTAssertTrue(json.contains("\"down\":true"))
        XCTAssertTrue(json.contains("\"down\":false"))
    }

    func testWindowsShortcutUsesDedicatedNoVNCButton() {
        XCTAssertTrue(RemoteKeyShortcut.windows.keyStrokes.isEmpty)
    }
}
