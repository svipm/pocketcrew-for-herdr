import Foundation

enum AgentStatus: String, CaseIterable, Identifiable {
    case needsYou = "待你处理"
    case running = "运行中"
    case completed = "已完成"
    case idle = "已暂停"
    case unknown = "状态未知"

    var id: String { rawValue }

    /// Maps a reported Herdr status word + terminal state into a display bucket,
    /// without guessing from raw terminal text.
    static func fromHerdr(programState: String?, terminalState: String) -> AgentStatus {
        let normalizedTerminal = terminalState.lowercased()
        if normalizedTerminal == "finished" || normalizedTerminal == "exited" {
            return .completed
        }

        guard let raw = programState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return .unknown
        }

        switch raw {
        case "needs_input", "waiting", "attention", "blocked", "approval", "confirm", "error", "failed", "stuck":
            return .needsYou
        case "working", "running", "busy", "thinking", "streaming", "active":
            return .running
        case "done", "completed", "finished", "success":
            return .completed
        case "idle", "paused", "ready", "stopped":
            return .idle
        case "unknown":
            return .unknown
        default:
            return .unknown
        }
    }
}

enum EntryKind {
    case agent
    case user
    case system
}

struct TimelineEntry: Identifiable {
    let id = UUID()
    let kind: EntryKind
    let text: String
    let date: Date
}

struct AgentSession: Identifiable {
    let id: UUID
    var title: String
    var repository: String
    var branch: String
    var agent: String
    var model: String
    var computer: String
    var status: AgentStatus
    var rawStatusWord: String?
    var summary: String
    var updatedAt: Date
    var timeline: [TimelineEntry]
    var terminalText: String
    var terminalAddress: String?
    var workspaceID: String?
    var workspaceLabel: String?
    var cwd: String?
    var hostProfileID: UUID?
    var isLiveSession: Bool

    init(
        id: UUID = UUID(),
        title: String,
        repository: String,
        branch: String,
        agent: String,
        model: String,
        computer: String,
        status: AgentStatus,
        rawStatusWord: String? = nil,
        summary: String,
        updatedAt: Date,
        timeline: [TimelineEntry],
        terminalText: String,
        terminalAddress: String? = nil,
        workspaceID: String? = nil,
        workspaceLabel: String? = nil,
        cwd: String? = nil,
        hostProfileID: UUID? = nil,
        isLiveSession: Bool = false
    ) {
        self.id = id
        self.title = title
        self.repository = repository
        self.branch = branch
        self.agent = agent
        self.model = model
        self.computer = computer
        self.status = status
        self.rawStatusWord = rawStatusWord
        self.summary = summary
        self.updatedAt = updatedAt
        self.timeline = timeline
        self.terminalText = terminalText
        self.terminalAddress = terminalAddress
        self.workspaceID = workspaceID
        self.workspaceLabel = workspaceLabel
        self.cwd = cwd
        self.hostProfileID = hostProfileID
        self.isLiveSession = isLiveSession
    }

    static func from(
        terminal: HerdrTerminal,
        computerName: String,
        hostProfileID: UUID,
        existing: AgentSession? = nil
    ) -> AgentSession {
        let workspaceName = extractWorkspaceName(from: terminal.cwd)
            ?? terminal.labels?["herdr.workspace_label"]
            ?? terminal.address
        let agentName = resolveAgentName(from: terminal)
        let mappedStatus = AgentStatus.fromHerdr(
            programState: terminal.status?.state,
            terminalState: terminal.state
        )
        let title = resolveTitle(from: terminal, fallback: workspaceName)
        let summary = resolveSummary(from: terminal, status: mappedStatus)
        let updatedAt = resolveUpdatedDate(from: terminal, existing: existing, mappedStatus: mappedStatus)

        var timeline = existing?.timeline ?? [
            TimelineEntry(
                kind: .system,
                text: "\(agentName) · \(workspaceName) · 终端 \(terminal.address)",
                date: resolveCreatedDate(from: terminal) ?? updatedAt
            )
        ]

        if let msg = terminal.status?.msg?.trimmingCharacters(in: .whitespacesAndNewlines),
           !msg.isEmpty,
           timeline.last(where: { $0.kind == .agent })?.text != msg {
            timeline.append(TimelineEntry(kind: .agent, text: msg, date: updatedAt))
        }

        let terminalText = existing?.terminalText ?? "点击右上角刷新，或打开终端查看 \(terminal.address) 的实时输出。"
        let modelLabel = terminal.labels?["alma.session.by"]
            ?? terminal.status?.kind
            ?? terminal.labels?["herdr.workspace_label"]
            ?? terminal.state

        return AgentSession(
            id: existing?.id ?? deterministicUUID(hostID: hostProfileID, address: terminal.address),
            title: title,
            repository: workspaceName,
            branch: terminal.labels?["git.branch"] ?? terminal.address,
            agent: agentName,
            model: modelLabel,
            computer: computerName,
            status: mappedStatus,
            rawStatusWord: terminal.status?.state,
            summary: summary,
            updatedAt: updatedAt,
            timeline: timeline,
            terminalText: terminalText,
            terminalAddress: terminal.address,
            workspaceID: terminal.labels?["herdr.workspace_id"],
            workspaceLabel: terminal.labels?["herdr.workspace_label"],
            cwd: terminal.cwd ?? existing?.cwd,
            hostProfileID: hostProfileID,
            isLiveSession: true
        )
    }

    private static func extractWorkspaceName(from cwd: String?) -> String? {
        guard let cwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty else {
            return nil
        }
        let separators = CharacterSet(charactersIn: "/\\")
        let components = cwd.components(separatedBy: separators).filter { !$0.isEmpty }
        return components.last
    }

    private static func resolveAgentName(from terminal: HerdrTerminal) -> String {
        if let app = terminal.status?.app?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            return displayAgentName(app)
        }
        if let labelAgent = terminal.labels?["agent"]?.trimmingCharacters(in: .whitespacesAndNewlines), !labelAgent.isEmpty {
            return displayAgentName(labelAgent)
        }
        if let by = terminal.labels?["alma.session.by"]?.trimmingCharacters(in: .whitespacesAndNewlines), !by.isEmpty {
            return displayAgentName(by)
        }
        if let foreground = terminal.foreground, case .object(let dict) = foreground,
           case .string(let name) = dict["name"], !name.isEmpty {
            return name
        }
        return "终端会话"
    }

    private static func displayAgentName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("claude") { return "Claude Code" }
        if lower.contains("codex") { return "Codex" }
        if lower == "agy" || lower.contains("antigravity") { return "Antigravity" }
        if lower == "gemini" { return "Gemini CLI" }
        if lower == "opencode" { return "OpenCode" }
        if lower == "cursor" { return "Cursor" }
        if lower == "amp" { return "Amp" }
        if lower == "grok" { return "Grok" }
        return raw
    }

    private static func resolveTitle(from terminal: HerdrTerminal, fallback: String) -> String {
        if let statusTitle = terminal.status?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !statusTitle.isEmpty {
            return statusTitle
        }
        if let name = terminal.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let msg = terminal.status?.msg?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
            return msg
        }
        if let title = terminal.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty,
           !title.lowercased().contains("pwsh.exe"),
           !title.lowercased().contains("powershell") {
            return title
        }
        return "\(fallback) (\(terminal.address))"
    }

    private static func resolveSummary(from terminal: HerdrTerminal, status: AgentStatus) -> String {
        if let msg = terminal.status?.msg?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
            return msg
        }
        if let raw = terminal.status?.state, !raw.isEmpty {
            if let turn = terminal.turn {
                return "状态：\(status.rawValue)（\(raw) · 轮次 \(turn)）"
            }
            if let cwd = terminal.cwd, !cwd.isEmpty {
                return "\(status.rawValue)（\(raw)）· \(cwd)"
            }
            return "状态：\(status.rawValue)（\(raw)）"
        }
        if let cwd = terminal.cwd, !cwd.isEmpty {
            return cwd
        }
        return status.rawValue
    }

    private static func resolveUpdatedDate(
        from terminal: HerdrTerminal,
        existing: AgentSession?,
        mappedStatus: AgentStatus
    ) -> Date {
        if let ms = terminal.statusMilliseconds ?? terminal.finishedMilliseconds ?? terminal.createdMilliseconds {
            return Date(timeIntervalSince1970: Double(ms) / 1000.0)
        }
        if let existing,
           existing.rawStatusWord == terminal.status?.state,
           existing.status == mappedStatus {
            return existing.updatedAt
        }
        return .now
    }

    private static func resolveCreatedDate(from terminal: HerdrTerminal) -> Date? {
        guard let ms = terminal.createdMilliseconds else { return nil }
        return Date(timeIntervalSince1970: Double(ms) / 1000.0)
    }

    private static func deterministicUUID(hostID: UUID, address: String) -> UUID {
        let seed = "\(hostID.uuidString)::\(address)"
        var bytes = [UInt8](repeating: 0, count: 16)
        let utf8 = Array(seed.utf8)
        for (idx, byte) in utf8.enumerated() {
            bytes[idx % 16] = bytes[idx % 16] ^ byte ^ UInt8((idx * 31) & 0xFF)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
