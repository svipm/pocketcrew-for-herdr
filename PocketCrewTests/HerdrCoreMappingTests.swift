import XCTest
@testable import PocketCrew

final class HerdrCoreMappingTests: XCTestCase {
    func testPreservesExistingTimestampWhenStatusUnchanged() {
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        let hostID = UUID()
        let terminal = HerdrTerminal(
            address: "w2:p2",
            argv: nil,
            cwd: "/Users/alice/Documents/GitHub/pocket",
            createdMilliseconds: nil,
            finishedMilliseconds: nil,
            statusMilliseconds: nil,
            foreground: nil,
            labels: ["agent": "agy", "herdr.workspace_label": "pocket"],
            name: nil,
            reported: nil,
            state: "live",
            status: HerdrProgramStatus(state: "working", title: nil, app: "agy", msg: nil, kind: nil, progress: nil),
            title: "agy-fcd3aa60",
            turn: nil
        )
        let existing = AgentSession(
            title: "agy-fcd3aa60",
            repository: "pocket",
            branch: "w2:p2",
            agent: "Antigravity",
            model: "pocket",
            computer: "Mac",
            status: .running,
            rawStatusWord: "working",
            summary: "运行中",
            updatedAt: originalDate,
            timeline: [],
            terminalText: "existing output",
            terminalAddress: "w2:p2",
            hostProfileID: hostID,
            isLiveSession: true
        )

        let refreshed = AgentSession.from(terminal: terminal, computerName: "Mac", hostProfileID: hostID, existing: existing)
        XCTAssertEqual(refreshed.updatedAt, originalDate)
        XCTAssertEqual(refreshed.terminalText, "existing output")
        XCTAssertEqual(refreshed.agent, "Antigravity")
    }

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
