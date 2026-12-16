import Foundation

/// The `herdr api snapshot` response used by Herdr CLI protocol 22.
///
/// Herdr CLI versions have emitted both a bare snapshot and a JSON-RPC-like
/// `{ "result": snapshot }` envelope, so the decoder accepts either shape.
struct HerdrCLISnapshot: Codable, Equatable, Sendable {
    let version: String?
    let protocolVersion: Int?
    let agents: [HerdrCLIAgent]

    enum CodingKeys: String, CodingKey {
        case version
        case protocolVersion = "protocol"
        case agents
        case result
    }

    init(version: String? = nil, protocolVersion: Int? = nil, agents: [HerdrCLIAgent]) {
        self.version = version
        self.protocolVersion = protocolVersion
        self.agents = agents
    }

    static func decode(data: Data) throws -> HerdrCLISnapshot {
        try JSONDecoder().decode(HerdrCLISnapshot.self, from: data)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if !container.contains(.agents), container.contains(.result) {
            let nestedDecoder = try container.superDecoder(forKey: .result)
            let snapshot = try HerdrCLISnapshot(from: nestedDecoder)
            version = snapshot.version
            protocolVersion = snapshot.protocolVersion
            agents = snapshot.agents
            return
        }

        version = try container.decodeIfPresent(String.self, forKey: .version)
        protocolVersion = try container.decodeIfPresent(Int.self, forKey: .protocolVersion)
        agents = try container.decode([HerdrCLIAgent].self, forKey: .agents)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(version, forKey: .version)
        try container.encodeIfPresent(protocolVersion, forKey: .protocolVersion)
        try container.encode(agents, forKey: .agents)
    }

    /// All snapshot agents mapped to the app's existing terminal model.
    var terminals: [HerdrTerminal] { agents.map(\.herdrTerminal) }

    /// Converts the CLI snapshot to the app's existing terminal-list model.
    /// Agent completion does not mean that its pane has exited.
    func terminalListResult(includeFinished: Bool = false) -> HerdrTerminalListResult {
        return HerdrTerminalListResult(
            terminals: terminals,
            hiddenFinished: 0
        )
    }
}

/// An agent entry from the public Herdr snapshot schema.
struct HerdrCLIAgent: Codable, Equatable, Sendable {
    let paneID: String
    let terminalID: String?
    let workspaceID: String?
    let tabID: String?
    let agentStatus: String?
    let agent: String?
    let displayAgent: String?
    let name: String?
    let title: String?
    let terminalTitle: String?
    let terminalTitleStripped: String?
    let cwd: String?
    let foregroundCWD: String?
    let stateLabels: [String: String]?
    let stateChangeSeq: Int64?
    let focused: Bool?
    let interactiveReady: Bool?

    enum CodingKeys: String, CodingKey {
        case paneID = "pane_id"
        case terminalID = "terminal_id"
        case workspaceID = "workspace_id"
        case tabID = "tab_id"
        case agentStatus = "agent_status"
        case agent
        case displayAgent = "display_agent"
        case name
        case title
        case terminalTitle = "terminal_title"
        case terminalTitleStripped = "terminal_title_stripped"
        case cwd
        case foregroundCWD = "foreground_cwd"
        case stateLabels = "state_labels"
        case stateChangeSeq = "state_change_seq"
        case focused
        case interactiveReady = "interactive_ready"
    }

    var resolvedAgentName: String? {
        [displayAgent, agent, name]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// `pane_id` is the CLI command target; `terminal_id` is metadata only.
    var herdrTerminal: HerdrTerminal {
        var labels = stateLabels ?? [:]
        if let resolvedAgentName, labels["agent"] == nil { labels["agent"] = resolvedAgentName }
        if let terminalID { labels["herdr.terminal_id"] = terminalID }
        if let workspaceID { labels["herdr.workspace_id"] = workspaceID }
        if let tabID { labels["herdr.tab_id"] = tabID }
        if let stateChangeSeq { labels["herdr.state_change_seq"] = String(stateChangeSeq) }
        if let focused { labels["herdr.focused"] = String(focused) }
        if let interactiveReady { labels["herdr.interactive_ready"] = String(interactiveReady) }

        let programStatus = agentStatus.map { status in
            HerdrProgramStatus(
                state: status,
                title: nil,
                app: resolvedAgentName,
                msg: nil,
                kind: nil,
                progress: nil
            )
        }

        return HerdrTerminal(
            address: paneID,
            argv: nil,
            cwd: foregroundCWD ?? cwd,
            createdMilliseconds: nil,
            finishedMilliseconds: nil,
            statusMilliseconds: nil,
            foreground: nil,
            labels: labels.isEmpty ? nil : labels,
            name: nil,
            reported: nil,
            state: "live",
            status: programStatus,
            title: title ?? terminalTitleStripped ?? terminalTitle,
            turn: nil
        )
    }
}

/// Builds shell-safe commands for invoking Herdr over an SSH exec channel.
enum HerdrCLICommandBuilder {
    static func command(
        executable: String = "herdr",
        arguments: [String],
        shell: RemoteShellKind
    ) -> String {
        let values = [executable] + arguments
        guard values.allSatisfy({ !$0.unicodeScalars.contains(where: { $0.value == 0 }) }) else {
            switch shell {
            case .posix: return "false"
            case .powerShell: return "exit 1"
            }
        }

        switch shell {
        case .posix:
            return values.map(quotePOSIX).joined(separator: " ")
        case .powerShell:
            return "& " + values.map(quotePowerShell).joined(separator: " ")
        }
    }

    private static func quotePOSIX(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func quotePowerShell(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
