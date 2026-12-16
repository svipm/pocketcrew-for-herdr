import XCTest
@testable import PocketCrew

final class HerdrJSONValueTests: XCTestCase {
    func testRoundTripsNestedJSONValues() throws {
        let value: HerdrJSONValue = .object([
            "text": .string("hello"),
            "force": .bool(false),
            "count": .integer(12),
            "items": .array([.null, .number(1.5)])
        ])

        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(HerdrJSONValue.self, from: data), value)
    }

    func testDecodesCoreTerminalAndRetainsReportedStatusWord() throws {
        let json = Data("""
        {
          "address": "t7",
          "argv": ["codex"],
          "cwd": "/work/project",
          "created_ms": 1750000000000,
          "labels": {"agent": "codex"},
          "state": "live",
          "status": {"state": "needs_input", "title": "Approve plan", "app": "codex", "msg": "Review the plan"},
          "title": "Fix checkout",
          "turn": 3
        }
        """.utf8)

        let terminal = try JSONDecoder().decode(HerdrTerminal.self, from: json)
        XCTAssertEqual(terminal.address, "t7")
        XCTAssertEqual(terminal.createdMilliseconds, 1_750_000_000_000)
        XCTAssertEqual(terminal.status?.state, "needs_input")
        XCTAssertEqual(terminal.status?.msg, "Review the plan")
        XCTAssertEqual(terminal.status?.progress, nil)
    }

    func testDecodesSendResultWithoutExpectingAnAgentReply() throws {
        let json = Data(#"{"turn":4,"status":"working","started":true}"#.utf8)

        let result = try JSONDecoder().decode(HerdrTerminalSendResult.self, from: json)
        XCTAssertEqual(result.turn, 4)
        XCTAssertEqual(result.status, "working")
        XCTAssertEqual(result.started, true)
    }
}
