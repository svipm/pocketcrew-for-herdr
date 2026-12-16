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
            branch: terminal.address,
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

    static func sampleData(now: Date = .now) -> [AgentSession] {
        [
            AgentSession(
                id: UUID(),
                title: "结账流程优化",
                repository: "storefront-ios",
                branch: "feat/checkout-refresh",
                agent: "Claude Code",
                model: "Claude Sonnet",
                computer: "工作电脑",
                status: .needsYou,
                rawStatusWord: "needs_input",
                summary: "数据库迁移已准备好。要现在在本地数据库上执行吗？",
                updatedAt: now.addingTimeInterval(-150),
                timeline: [
                    TimelineEntry(kind: .system, text: "Claude Code · storefront-ios · feat/checkout-refresh", date: now.addingTimeInterval(-1800)),
                    TimelineEntry(kind: .user, text: "完成结账流程改版并运行相关测试。修改数据库前先问我。", date: now.addingTimeInterval(-1600)),
                    TimelineEntry(kind: .agent, text: "结账流程修改已完成，24 项单元测试全部通过。接下来发现一项本地数据库迁移，需要现在执行吗？", date: now.addingTimeInterval(-150))
                ],
                terminalText: "✓ 已更新 CheckoutView.swift\n✓ 已更新 CheckoutViewModel.swift\n✓ 测试：24 项通过，0 项失败\n\n可执行数据库迁移：\n  2026_12_add_saved_addresses.sql\n\n等待你的决定…"
            ),
            AgentSession(
                id: UUID(),
                title: "远程会话连接",
                repository: "pocketcrew",
                branch: "main",
                agent: "Codex",
                model: "GPT-5 Codex",
                computer: "开发电脑",
                status: .running,
                rawStatusWord: "working",
                summary: "正在梳理 SSH 数据流与会话消息的对应关系。",
                updatedAt: now.addingTimeInterval(-420),
                timeline: [
                    TimelineEntry(kind: .system, text: "Codex · pocketcrew · main", date: now.addingTimeInterval(-2500)),
                    TimelineEntry(kind: .user, text: "规划 SSH 直连流程，并将登录凭据保存在钥匙串中。", date: now.addingTimeInterval(-2200)),
                    TimelineEntry(kind: .agent, text: "连接流程已经梳理完成，我正在研究如何将 SSH 数据流与 SwiftUI 会话模型分开。", date: now.addingTimeInterval(-420))
                ],
                terminalText: "正在检查连接适配器…\n\n› 检查主机密钥验证流程\n› 检查会话消息分帧\n\n智能体正在处理任务。\n"
            ),
            AgentSession(
                id: UUID(),
                title: "完善认证文档",
                repository: "api-gateway",
                branch: "docs/auth-guide",
                agent: "Codex",
                model: "GPT-5 Codex",
                computer: "工作电脑",
                status: .completed,
                rawStatusWord: "done",
                summary: "认证指南已更新，相关示例链接也已检查。",
                updatedAt: now.addingTimeInterval(-3600),
                timeline: [
                    TimelineEntry(kind: .system, text: "Codex · api-gateway · docs/auth-guide", date: now.addingTimeInterval(-7000)),
                    TimelineEntry(kind: .user, text: "更新认证指南，并检查其中的代码示例。", date: now.addingTimeInterval(-6800)),
                    TimelineEntry(kind: .agent, text: "已完成。指南已经更新，所有示例链接均可正常访问。", date: now.addingTimeInterval(-3600))
                ],
                terminalText: "✓ 已更新 docs/authentication.md\n✓ 已检查 8 个示例链接\n\n任务已完成。\n"
            )
        ]
    }
}
