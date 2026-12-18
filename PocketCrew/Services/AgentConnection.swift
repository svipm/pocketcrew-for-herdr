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
    var supportsCloseAgent: Bool { get }
    var supportsHostCompanion: Bool { get }
    var isRealtimeStreamActive: Bool { get }
    var knownWorkspaces: [HerdrCLIWorkspace] { get }
    var isTransportActive: Bool { get async }

    func listTerminals(includeFinished: Bool) async throws -> HerdrTerminalListResult
    func readTerminal(_ address: String, historyLines: Int) async throws -> HerdrTerminalReadResult
    func interruptTerminal(_ address: String) async throws
    func sendKeys(_ keys: [AgentLogicalKey], to address: String) async throws
    func focusTerminal(_ address: String) async throws
    func launchAgent(_ request: LaunchAgentRequest) async throws -> String
    func renameAgent(_ address: String, to name: String) async throws
    func closeAgent(_ address: String) async throws
    func fetchDiagnostics() async throws -> HostDiagnosticsReport
    func listDirectories(at path: String?) async throws -> HostDirectoryListing
    func listFiles(at path: String) async throws -> HostDirectoryListing
    func readFile(at path: String, maxBytes: Int) async throws -> HostFileReadResponse
    func downloadFile(at path: String) async throws -> Data
    func uploadFile(data: Data, directory: String, name: String, overwrite: Bool) async throws -> HostFileUploadResponse
    func fetchNotificationConfig() async throws -> HostNotificationConfig
    func updateNotificationConfig(_ update: HostNotificationConfigUpdate) async throws -> HostNotificationConfig
    func sendNotificationTest(title: String, body: String) async throws -> HostNotificationTestResponse
    func fetchGitStatus(at path: String) async throws -> HostGitStatusReport
    func readHostClipboard() async throws -> String
    func writeHostClipboard(_ text: String) async throws
    func subscribeToPane(_ address: String?) async
    func startRealtimeStream(
        onSnapshot: @escaping @MainActor (HostCompanionSnapshot) -> Void,
        onPaneOutput: @escaping @MainActor (String, String) -> Void,
        onStateChanged: @escaping @MainActor (HostAgentStateEvent) -> Void,
        onWarning: @escaping @MainActor (String) -> Void,
        onConnectionStateChanged: @escaping @MainActor (Bool) -> Void
    )
    func openRemoteScreen(vncPassword: String?) async throws -> RemoteScreenSession
    func close() async
}

extension LiveAgentConnection {
    var supportsInteractiveKeys: Bool { false }
    var supportsFocusAgent: Bool { false }
    var supportsAgentManagement: Bool { false }
    var supportsCloseAgent: Bool { false }
    var supportsHostCompanion: Bool { false }
    var isRealtimeStreamActive: Bool { false }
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

    func closeAgent(_ address: String) async throws {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func fetchDiagnostics() async throws -> HostDiagnosticsReport {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func listDirectories(at path: String?) async throws -> HostDirectoryListing {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func listFiles(at path: String) async throws -> HostDirectoryListing {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func readFile(at path: String, maxBytes: Int = 262_144) async throws -> HostFileReadResponse {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func downloadFile(at path: String) async throws -> Data {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func uploadFile(data: Data, directory: String, name: String, overwrite: Bool) async throws -> HostFileUploadResponse {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func fetchNotificationConfig() async throws -> HostNotificationConfig {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func updateNotificationConfig(_ update: HostNotificationConfigUpdate) async throws -> HostNotificationConfig {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func sendNotificationTest(title: String, body: String) async throws -> HostNotificationTestResponse {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func fetchGitStatus(at path: String) async throws -> HostGitStatusReport {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func readHostClipboard() async throws -> String {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func writeHostClipboard(_ text: String) async throws {
        throw LiveHerdrConnectionError.unsupportedControlAction
    }

    func subscribeToPane(_ address: String?) async {}

    func startRealtimeStream(
        onSnapshot: @escaping @MainActor (HostCompanionSnapshot) -> Void,
        onPaneOutput: @escaping @MainActor (String, String) -> Void,
        onStateChanged: @escaping @MainActor (HostAgentStateEvent) -> Void,
        onWarning: @escaping @MainActor (String) -> Void,
        onConnectionStateChanged: @escaping @MainActor (Bool) -> Void
    ) {}
}

@MainActor
final class DisconnectedAgentConnection: AgentConnection {
    let displayName = "未连接电脑"
    let isLive = false

    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt {
        throw SSHSessionError.disconnected
    }
}
