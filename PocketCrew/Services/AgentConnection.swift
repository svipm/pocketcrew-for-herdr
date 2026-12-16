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

@MainActor
protocol LiveAgentConnection: AgentConnection {
    var profile: HostProfile { get }
    var serverName: String { get }
    var serverVersion: String { get }

    func listTerminals(includeFinished: Bool) async throws -> HerdrTerminalListResult
    func readTerminal(_ address: String, historyLines: Int) async throws -> HerdrTerminalReadResult
    func interruptTerminal(_ address: String) async throws
    func openRemoteScreen(vncPassword: String?) async throws -> RemoteScreenSession
    func close() async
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
