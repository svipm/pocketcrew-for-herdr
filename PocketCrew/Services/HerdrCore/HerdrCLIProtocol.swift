import Foundation

/// The `herdr api snapshot` response used by Herdr CLI protocol 22.
///
/// Herdr CLI `herdr api snapshot` emits:
/// `{"id":"...","result":{"type":"session_snapshot","snapshot":{"version":...,"protocol":22,"agents":[...],"workspaces":[...]}}}`.
/// For compatibility, the decoder also accepts a direct snapshot object or
/// `{ "result": snapshot }` without the nested `"snapshot"` key.
struct HerdrCLISnapshot: Codable, Equatable, Sendable {
    let version: String?
    let protocolVersion: Int?
    let agents: [HerdrCLIAgent]
    let workspaces: [HerdrCLIWorkspace]

    enum CodingKeys: String, CodingKey {
        case version
        case protocolVersion = "protocol"
        case agents
        case workspaces
        case result
        case snapshot
    }

    init(
        version: String? = nil,
        protocolVersion: Int? = nil,
        agents: [HerdrCLIAgent],
        workspaces: [HerdrCLIWorkspace] = []
    ) {
        self.version = version
        self.protocolVersion = protocolVersion
        self.agents = agents
        self.workspaces = workspaces
    }

    static func decode(data: Data) throws -> HerdrCLISnapshot {
        try JSONDecoder().decode(HerdrCLISnapshot.self, from: data)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if !container.contains(.agents) {
            if container.contains(.snapshot) {
                let nestedDecoder = try container.superDecoder(forKey: .snapshot)
                let decoded = try HerdrCLISnapshot(from: nestedDecoder)
                version = decoded.version
                protocolVersion = decoded.protocolVersion
                agents = decoded.agents
                workspaces = decoded.workspaces
                return
            }
            if container.contains(.result) {
                let nestedDecoder = try container.superDecoder(forKey: .result)
                let decoded = try HerdrCLISnapshot(from: nestedDecoder)
                version = decoded.version
                protocolVersion = decoded.protocolVersion
                agents = decoded.agents
                workspaces = decoded.workspaces
                return
            }
        }

        version = try container.decodeIfPresent(String.self, forKey: .version)
        protocolVersion = try container.decodeIfPresent(Int.self, forKey: .protocolVersion)
        agents = try container.decode([HerdrCLIAgent].self, forKey: .agents)
        workspaces = try container.decodeIfPresent([HerdrCLIWorkspace].self, forKey: .workspaces) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(version, forKey: .version)
        try container.encodeIfPresent(protocolVersion, forKey: .protocolVersion)
        try container.encode(agents, forKey: .agents)
        if !workspaces.isEmpty {
            try container.encode(workspaces, forKey: .workspaces)
        }
    }

    /// All snapshot agents mapped to the app's existing terminal model, enriched with workspace labels.
    var terminals: [HerdrTerminal] {
        let workspaceLabels = Dictionary(
            workspaces.compactMap { ws -> (String, String)? in
                guard let label = ws.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
                    return nil
                }
                return (ws.workspaceID, label)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return agents.map { $0.herdrTerminal(workspaceLabel: $0.workspaceID.flatMap { workspaceLabels[$0] }) }
    }

    /// Converts the CLI snapshot to the app's existing terminal-list model.
    /// Agent completion does not mean that its pane has exited.
    func terminalListResult(includeFinished: Bool = false) -> HerdrTerminalListResult {
        return HerdrTerminalListResult(
            terminals: terminals,
            hiddenFinished: 0
        )
    }
}

/// Supported coding agents that `herdr agent start --kind <kind>` can launch.
enum HerdrAgentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case codex
    case claude
    case agy
    case gemini
    case opencode
    case cursor
    case amp
    case grok

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .agy: return "Antigravity"
        case .gemini: return "Gemini CLI"
        case .opencode: return "OpenCode"
        case .cursor: return "Cursor"
        case .amp: return "Amp"
        case .grok: return "Grok"
        }
    }
}

/// Request payload for launching a new Herdr agent in a new tab or workspace.
struct LaunchAgentRequest: Equatable, Sendable {
    let name: String
    let kind: HerdrAgentKind
    let workspaceID: String?
    let cwd: String?
    let initialPrompt: String?

    /// Validates that `name` matches Herdr's `[a-z][a-z0-9_-]{0,31}` requirement.
    static func isValidAgentName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 else { return false }
        let scalars = Array(trimmed.unicodeScalars)
        guard let first = scalars.first, first >= "a", first <= "z" else { return false }
        return scalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
                || scalar == "-"
        }
    }

    static func defaultName(for kind: HerdrAgentKind) -> String {
        let suffix = String(UUID().uuidString.lowercased().prefix(6))
        return "\(kind.rawValue)-\(suffix)"
    }
}

/// Minimal pane creation envelope emitted by `herdr tab create`, `herdr workspace create`, or `herdr pane split`.
struct HerdrCLICreatedPaneResponse: Decodable, Equatable, Sendable {
    let paneID: String

    enum CodingKeys: String, CodingKey {
        case result
        case rootPane = "root_pane"
        case pane
        case paneID = "pane_id"
    }

    static func decode(data: Data) throws -> HerdrCLICreatedPaneResponse {
        try JSONDecoder().decode(HerdrCLICreatedPaneResponse.self, from: data)
    }

    init(paneID: String) {
        self.paneID = paneID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let direct = try container.decodeIfPresent(String.self, forKey: .paneID) {
            paneID = direct
            return
        }
        if container.contains(.rootPane) {
            let nested = try container.superDecoder(forKey: .rootPane)
            paneID = try HerdrCLICreatedPaneResponse(from: nested).paneID
            return
        }
        if container.contains(.pane) {
            let nested = try container.superDecoder(forKey: .pane)
            paneID = try HerdrCLICreatedPaneResponse(from: nested).paneID
            return
        }
        if container.contains(.result) {
            let nested = try container.superDecoder(forKey: .result)
            paneID = try HerdrCLICreatedPaneResponse(from: nested).paneID
            return
        }
        throw DecodingError.keyNotFound(
            CodingKeys.paneID,
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing pane_id in Herdr CLI response")
        )
    }
}

/// Decodes `herdr agent start` responses (`{"result":{"type":"agent_started","agent":{...}}}`).
struct HerdrCLIStartedAgentResponse: Decodable, Equatable, Sendable {
    let agent: HerdrCLIAgent

    enum CodingKeys: String, CodingKey {
        case result
        case agent
    }

    static func decode(data: Data) throws -> HerdrCLIStartedAgentResponse {
        try JSONDecoder().decode(HerdrCLIStartedAgentResponse.self, from: data)
    }

    init(agent: HerdrCLIAgent) {
        self.agent = agent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.result) {
            let nested = try container.superDecoder(forKey: .result)
            agent = try HerdrCLIStartedAgentResponse(from: nested).agent
            return
        }
        agent = try container.decode(HerdrCLIAgent.self, forKey: .agent)
    }
}

/// A workspace entry from the public Herdr snapshot schema.
struct HerdrCLIWorkspace: Codable, Equatable, Identifiable, Sendable {
    let workspaceID: String
    let label: String?
    let number: Int?
    let agentStatus: String?
    let focused: Bool?
    let cwd: String?

    init(
        workspaceID: String,
        label: String? = nil,
        number: Int? = nil,
        agentStatus: String? = nil,
        focused: Bool? = nil,
        cwd: String? = nil
    ) {
        self.workspaceID = workspaceID
        self.label = label
        self.number = number
        self.agentStatus = agentStatus
        self.focused = focused
        self.cwd = cwd
    }

    var id: String { workspaceID }

    var displayLabel: String {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? workspaceID : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case label
        case number
        case agentStatus = "agent_status"
        case focused
        case cwd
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
        herdrTerminal(workspaceLabel: nil)
    }

    func herdrTerminal(workspaceLabel: String?) -> HerdrTerminal {
        var labels = stateLabels ?? [:]
        if let resolvedAgentName, labels["agent"] == nil { labels["agent"] = resolvedAgentName }
        if let terminalID { labels["herdr.terminal_id"] = terminalID }
        if let workspaceID { labels["herdr.workspace_id"] = workspaceID }
        if let workspaceLabel, !workspaceLabel.isEmpty { labels["herdr.workspace_label"] = workspaceLabel }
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

        let resolvedTitle = [title, terminalTitleStripped, terminalTitle, name]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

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
            title: resolvedTitle,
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
            // macOS/Linux non-interactive SSH exec often has minimal PATH (/usr/bin:/bin),
            // missing ~/.local/bin, /opt/homebrew/bin, and /usr/local/bin.
            let pathBootstrap = "PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\" "
            return pathBootstrap + values.map(quotePOSIX).joined(separator: " ")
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
