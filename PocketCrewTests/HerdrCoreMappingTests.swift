import XCTest
@testable import PocketCrew

final class HerdrCoreMappingTests: XCTestCase {
    func testUnknownAgentStateIsNotReportedAsRunning() {
        XCTAssertEqual(AgentStatus.fromHerdr(programState: "unknown", terminalState: "live"), .unknown)
        XCTAssertEqual(AgentStatus.fromHerdr(programState: "future_state", terminalState: "live"), .unknown)
    }

    func testMapsWindowsTerminalWhilePreservingRawStatusWord() throws {
        let json = Data("""
        {
          "address": "t2n",
          "cwd": "C:\\\\Users\\\\dev\\\\Desktop\\\\GitHub",
          "created_ms": 1797409775143,
          "status_ms": 1797418932029,
          "labels": {"alma.session.by": "codex-3"},
          "state": "live",
          "status": {"app": "codex", "msg": "等待确认迁移", "state": "needs_input"},
          "title": "管理员:C:\\\\Program Files\\\\PowerShell\\\\pwsh.exe",
          "turn": 5
        }
        """.utf8)

        let terminal = try JSONDecoder().decode(HerdrTerminal.self, from: json)
        let session = AgentSession.from(
            terminal: terminal,
            computerName: "工作电脑",
            hostProfileID: UUID()
        )

        XCTAssertEqual(session.repository, "GitHub")
        XCTAssertEqual(session.branch, "t2n")
        XCTAssertEqual(session.terminalAddress, "t2n")
        XCTAssertEqual(session.agent, "Codex")
        XCTAssertEqual(session.status, .needsYou)
        XCTAssertEqual(session.rawStatusWord, "needs_input")
        XCTAssertEqual(session.summary, "等待确认迁移")
        XCTAssertTrue(session.isLiveSession)
    }
}
