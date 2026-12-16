import Foundation

enum AgentStatus: String, CaseIterable, Identifiable {
    case needsYou = "待你处理"
    case running = "运行中"
    case completed = "已完成"
    case idle = "已暂停"

    var id: String { rawValue }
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
    var summary: String
    var updatedAt: Date
    var timeline: [TimelineEntry]
    var terminalText: String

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
