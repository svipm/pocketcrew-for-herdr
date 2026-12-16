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

    func testDecodesRealHerdr095SessionSnapshotEnvelope() throws {
        let json = Data("""
        {
          "id": "cli:api:snapshot",
          "result": {
            "type": "session_snapshot",
            "snapshot": {
              "version": "0.9.5",
              "protocol": 22,
              "focused_workspace_id": "w2",
              "workspaces": [
                {"workspace_id": "w1", "label": "~", "number": 1, "agent_status": "blocked", "focused": false},
                {"workspace_id": "w2", "label": "pocket", "number": 2, "agent_status": "working", "focused": true}
              ],
              "agents": [
                {
                  "agent": "codex",
                  "agent_status": "done",
                  "cwd": "/Users/alice/Documents/GitHub/pocket",
                  "foreground_cwd": "/Users/alice/Documents/GitHub/pocket",
                  "focused": false,
                  "interactive_ready": true,
                  "name": "codex-38367e78",
                  "pane_id": "w2:p1",
                  "state_change_seq": 197,
                  "tab_id": "w2:t1",
                  "terminal_id": "term_662bf3326f287c",
                  "terminal_title": "拉取并开发 Liquid Glass 手机端 | pocket",
                  "terminal_title_stripped": "拉取并开发 Liquid Glass 手机端 | pocket",
                  "workspace_id": "w2"
                },
                {
                  "agent": "agy",
                  "agent_status": "blocked",
                  "cwd": "/Users/alice",
                  "foreground_cwd": "/Users/alice",
                  "focused": false,
                  "interactive_ready": true,
                  "name": "agy-5b819b17",
                  "pane_id": "w1:pH",
                  "state_change_seq": 215,
                  "tab_id": "w1:tH",
                  "terminal_id": "term_662c6c32ec86910",
                  "workspace_id": "w1"
                }
              ]
            }
          }
        }
        """.utf8)

        let snapshot = try HerdrCLISnapshot.decode(data: json)
        XCTAssertEqual(snapshot.version, "0.9.5")
        XCTAssertEqual(snapshot.protocolVersion, 22)
        XCTAssertEqual(snapshot.workspaces.count, 2)
        XCTAssertEqual(snapshot.agents.count, 2)

        let terminals = snapshot.terminals
        XCTAssertEqual(terminals.map(\.address), ["w2:p1", "w1:pH"])
        XCTAssertEqual(terminals[0].labels?["herdr.workspace_label"], "pocket")
        XCTAssertEqual(terminals[1].title, "agy-5b819b17")

        let hostID = UUID()
        let codexSession = AgentSession.from(terminal: terminals[0], computerName: "Mac", hostProfileID: hostID)
        XCTAssertEqual(codexSession.agent, "Codex")
        XCTAssertEqual(codexSession.repository, "pocket")
        XCTAssertEqual(codexSession.model, "pocket")
        XCTAssertEqual(codexSession.status, .completed)

        let agySession = AgentSession.from(terminal: terminals[1], computerName: "Mac", hostProfileID: hostID)
        XCTAssertEqual(agySession.agent, "Antigravity")
        XCTAssertEqual(agySession.title, "agy-5b819b17")
        XCTAssertEqual(agySession.status, .needsYou)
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
            "PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\" 'herdr' 'agent' 'prompt' 'pane'\\''7' '请执行 $HOME `whoami`，然后回复 \"完成\"'"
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

    func testDecodesTabAndWorkspaceCreatedPaneResponses() throws {
        let tabCreatedJSON = Data("""
        {
          "id": "cli:tab:create",
          "result": {
            "type": "tab_created",
            "tab": {"tab_id": "w2:t3", "workspace_id": "w2"},
            "root_pane": {"pane_id": "w2:p9", "terminal_id": "term_123"}
          }
        }
        """.utf8)
        XCTAssertEqual(try HerdrCLICreatedPaneResponse.decode(data: tabCreatedJSON).paneID, "w2:p9")

        let workspaceCreatedJSON = Data("""
        {
          "id": "cli:workspace:create",
          "result": {
            "type": "workspace_created",
            "workspace": {"workspace_id": "w3", "label": "app"},
            "tab": {"tab_id": "w3:t1", "workspace_id": "w3"},
            "root_pane": {"pane_id": "w3:p1", "terminal_id": "term_456"}
          }
        }
        """.utf8)
        XCTAssertEqual(try HerdrCLICreatedPaneResponse.decode(data: workspaceCreatedJSON).paneID, "w3:p1")

        let paneSplitJSON = Data("""
        {
          "id": "cli:pane:split",
          "result": {
            "type": "pane_info",
            "pane": {"pane_id": "w2:p10"}
          }
        }
        """.utf8)
        XCTAssertEqual(try HerdrCLICreatedPaneResponse.decode(data: paneSplitJSON).paneID, "w2:p10")
    }

    func testDecodesAgentStartedResponse() throws {
        let startedJSON = Data("""
        {
          "id": "cli:agent:start",
          "result": {
            "type": "agent_started",
            "argv": ["codex"],
            "agent": {
              "pane_id": "w2:p9",
              "workspace_id": "w2",
              "tab_id": "w2:t3",
              "terminal_id": "term_123",
              "agent": "codex",
              "agent_status": "idle",
              "name": "codex-fix"
            }
          }
        }
        """.utf8)
        let started = try HerdrCLIStartedAgentResponse.decode(data: startedJSON)
        XCTAssertEqual(started.agent.paneID, "w2:p9")
        XCTAssertEqual(started.agent.name, "codex-fix")
        XCTAssertEqual(started.agent.agentStatus, "idle")
    }

    func testValidatesHerdrAgentNameRules() {
        XCTAssertTrue(LaunchAgentRequest.isValidAgentName("a"))
        XCTAssertTrue(LaunchAgentRequest.isValidAgentName("codex-fix_1"))
        XCTAssertTrue(LaunchAgentRequest.isValidAgentName(LaunchAgentRequest.defaultName(for: .agy)))
        XCTAssertFalse(LaunchAgentRequest.isValidAgentName(""))
        XCTAssertFalse(LaunchAgentRequest.isValidAgentName("1codex"))
        XCTAssertFalse(LaunchAgentRequest.isValidAgentName("Codex"))
        XCTAssertFalse(LaunchAgentRequest.isValidAgentName("bad name"))
        XCTAssertFalse(LaunchAgentRequest.isValidAgentName(String(repeating: "a", count: 33)))
    }

    func testSendKeysCommandUsesLogicalKeyNames() {
        let command = HerdrCLICommandBuilder.command(
            arguments: ["agent", "send-keys", "w2:p1", AgentLogicalKey.enter.rawValue, AgentLogicalKey.escape.rawValue],
            shell: .posix
        )
        XCTAssertEqual(
            command,
            "PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\" 'herdr' 'agent' 'send-keys' 'w2:p1' 'enter' 'esc'"
        )

        let psCommand = HerdrCLICommandBuilder.command(
            executable: "herdr.exe",
            arguments: ["agent", "focus", "w2:p1"],
            shell: .powerShell
        )
        XCTAssertEqual(psCommand, "& 'herdr.exe' 'agent' 'focus' 'w2:p1'")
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
