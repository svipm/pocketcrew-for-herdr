import Foundation

struct SendDeliveryReceipt: Sendable, Equatable {
    let summary: String
    let turn: UInt64?
    let reportedStatus: String?
}

/// Boundary between the SwiftUI app and an Agent message transport.
@MainActor
protocol AgentConnection {
    var displayName: String { get }
    var isLive: Bool { get }
    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt
}

/// Logical key presses supported by `herdr agent send-keys` for resolving
/// interactive approval dialogs and TUI controls from mobile.
enum AgentLogicalKey: String, CaseIterable, Identifiable, Sendable {
    case enter = "enter"
    case escape = "esc"
    case tab = "tab"
    case ctrlC = "ctrl+c"
    case arrowUp = "up"
    case arrowDown = "down"
    case yes = "y"
    case no = "n"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .enter: return "Enter"
        case .escape: return "Esc"
        case .tab: return "Tab"
        case .ctrlC: return "Ctrl+C"
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .yes: return "y"
        case .no: return "n"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .enter: return "发送 Enter"
        case .escape: return "发送 Escape"
        case .tab: return "发送 Tab"
        case .ctrlC: return "发送 Ctrl+C 中断"
        case .arrowUp: return "发送向上方向键"
        case .arrowDown: return "发送向下方向键"
        case .yes: return "发送 y 确认"
        case .no: return "发送 n 拒绝"
        }
    }
}

@MainActor
protocol LiveAgentConnection: AgentConnection {
    var profile: HostProfile { get }
    var serverName: String { get }
    var serverVersion: String { get }
    var supportsInteractiveKeys: Bool { get }
    var supportsFocusAgent: Bool { get }
    var supportsAgentManagement: Bool { get }
    var knownWorkspaces: [HerdrCLIWorkspace] { get }
    var isTransportActive: Bool { get async }

    func listTerminals(includeFinished: Bool) async throws -> HerdrTerminalListResult
    func readTerminal(_ address: String, historyLines: Int) async throws -> HerdrTerminalReadResult
    func interruptTerminal(_ address: String) async throws
    func sendKeys(_ keys: [AgentLogicalKey], to address: String) async throws
    func focusTerminal(_ address: String) async throws
    func launchAgent(_ request: LaunchAgentRequest) async throws -> String
    func renameAgent(_ address: String, to name: String) async throws
    func openRemoteScreen(vncPassword: String?) async throws -> RemoteScreenSession
    func close() async
}

extension LiveAgentConnection {
    var supportsInteractiveKeys: Bool { false }
    var supportsFocusAgent: Bool { false }
    var supportsAgentManagement: Bool { false }
    var knownWorkspaces: [HerdrCLIWorkspace] { [] }

    func sendKeys(_ keys: [AgentLogicalKey], to address: String) async throws {
        if keys == [.ctrlC] {
            try await interruptTerminal(address)
            return
        }
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func focusTerminal(_ address: String) async throws {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func launchAgent(_ request: LaunchAgentRequest) async throws -> String {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func renameAgent(_ address: String, to name: String) async throws {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }
}

@MainActor
final class DemoAgentConnection: AgentConnection {
    let displayName = "本机预览"
    let isLive = false

    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt {
        SendDeliveryReceipt(
            summary: "预览模式：消息仅保存在这台设备，没有发送到电脑。",
            turn: nil,
            reportedStatus: nil
        )
    }
}
