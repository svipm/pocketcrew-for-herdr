import XCTest
@testable import PocketCrew

final class HerdrCLIProtocolTests: XCTestCase {
    func testDecodesDirectProtocol22SnapshotAndMapsAgentToExistingTerminal() throws {
        let json = Data("""
        {
          "version": "0.9.5",
          "protocol": 22,
          "agents": [{
            "pane_id": "pane-7",
            "terminal_id": "terminal-99",
            "workspace_id": "workspace-a",
            "tab_id": "tab-b",
            "agent_status": "done",
            "agent": "codex",
            "display_agent": "Codex",
            "name": "assistant",
            "title": "完成中文任务",
            "terminal_title": "PowerShell",
            "terminal_title_stripped": "work",
            "cwd": "/workspace",
            "foreground_cwd": "/workspace/project",
            "state_labels": {"phase": "completed", "review": "reviewed"},
            "state_change_seq": 81,
            "focused": true,
            "interactive_ready": false
          }]
        }
        """.utf8)

        let snapshot = try HerdrCLISnapshot.decode(data: json)
        XCTAssertEqual(snapshot.version, "0.9.5")
        XCTAssertEqual(snapshot.protocolVersion, 22)
        XCTAssertEqual(snapshot.agents.count, 1)

        let agent = try XCTUnwrap(snapshot.agents.first)
        XCTAssertEqual(agent.terminalID, "terminal-99")
        XCTAssertEqual(agent.workspaceID, "workspace-a")
        XCTAssertEqual(agent.tabID, "tab-b")
        XCTAssertEqual(agent.agentStatus, "done")
        XCTAssertEqual(agent.resolvedAgentName, "Codex")
        XCTAssertEqual(agent.foregroundCWD, "/workspace/project")
        XCTAssertEqual(agent.stateLabels, ["phase": "completed", "review": "reviewed"])
        XCTAssertEqual(agent.stateChangeSeq, 81)
        XCTAssertEqual(agent.focused, true)
        XCTAssertEqual(agent.interactiveReady, false)

        XCTAssertEqual(snapshot.terminals.map(\.address), ["pane-7"])
        let terminalList = snapshot.terminalListResult()
        XCTAssertEqual(terminalList.hiddenFinished, 0)
        let terminal = try XCTUnwrap(terminalList.terminals.first)
        XCTAssertEqual(snapshot.terminalListResult(includeFinished: false).terminals.count, 1)
        XCTAssertEqual(snapshot.terminalListResult(includeFinished: true).terminals.count, 1)
        XCTAssertEqual(terminal.address, "pane-7")
        XCTAssertEqual(terminal.id, "pane-7")
        XCTAssertEqual(terminal.cwd, "/workspace/project")
        XCTAssertEqual(terminal.state, "live")
        XCTAssertEqual(terminal.status?.state, "done")
        XCTAssertEqual(terminal.status?.app, "Codex")
        XCTAssertEqual(terminal.title, "完成中文任务")
        XCTAssertEqual(terminal.labels?["herdr.terminal_id"], "terminal-99")
        XCTAssertEqual(terminal.labels?["phase"], "completed")

        let session = AgentSession.from(
            terminal: terminal,
            computerName: "开发电脑",
            hostProfileID: UUID()
        )
        XCTAssertEqual(session.status, .completed)
    }

    func testDecodesResultEnvelopeAndAcceptsOptionalAgentFields() throws {
        let json = Data(#"{"result":{"protocol":22,"agents":[{"pane_id":"p1"}]}}"#.utf8)

        let snapshot = try HerdrCLISnapshot.decode(data: json)
        XCTAssertNil(snapshot.version)
        XCTAssertEqual(snapshot.protocolVersion, 22)
        XCTAssertEqual(snapshot.agents.map(\.paneID), ["p1"])
        XCTAssertNil(snapshot.agents[0].terminalID)
        XCTAssertNil(snapshot.agents[0].agentStatus)
        XCTAssertNil(snapshot.agents[0].interactiveReady)

        let roundTrip = try JSONDecoder().decode(
            HerdrCLISnapshot.self,
            from: JSONEncoder().encode(snapshot)
        )
        XCTAssertEqual(roundTrip, snapshot)
    }

    func testRequiresPaneID() {
        let json = Data(#"{"version":"0.9.5","protocol":22,"agents":[{"terminal_id":"t1"}]}"#.utf8)
        XCTAssertThrowsError(try HerdrCLISnapshot.decode(data: json))
    }

    func testPOSIXQuotingKeepsPromptAsOneLiteralArgument() throws {
        let prompt = "请执行 $HOME `whoami`，然后回复 \"完成\""
        let command = HerdrCLICommandBuilder.command(
            arguments: ["agent", "prompt", "pane'7", prompt],
            shell: .posix
        )

        XCTAssertEqual(
            command,
            "'herdr' 'agent' 'prompt' 'pane'\\''7' '请执行 $HOME `whoami`，然后回复 \"完成\"'"
        )
    }

    func testPowerShellUsesCallOperatorAndSingleQuotedLiteralArguments() throws {
        let prompt = "请执行 $HOME `whoami`，然后回复 \"完成\""
        let command = HerdrCLICommandBuilder.command(
            executable: "C:\\Program Files\\Herdr\\herdr.exe",
            arguments: ["agent", "prompt", "pane'7", prompt],
            shell: .powerShell
        )

        XCTAssertEqual(
            command,
            "& 'C:\\Program Files\\Herdr\\herdr.exe' 'agent' 'prompt' 'pane''7' '请执行 $HOME `whoami`，然后回复 \"完成\"'"
        )
    }

    func testNULByteProducesSafeFailingCommand() {
        XCTAssertEqual(
            HerdrCLICommandBuilder.command(
                arguments: ["agent", "prompt", "pane1", "bad\0prompt"],
                shell: .posix
            ),
            "false"
        )
        XCTAssertEqual(
            HerdrCLICommandBuilder.command(
                arguments: ["agent", "prompt", "pane1", "bad\0prompt"],
                shell: .powerShell
            ),
            "exit 1"
        )
    }
}
