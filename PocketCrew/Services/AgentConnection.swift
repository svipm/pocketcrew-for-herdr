import Foundation

/// Boundary between the SwiftUI app and a future direct Herdr Core transport.
/// The current implementation is deliberately local-only; it does not claim
/// that a prompt has been delivered to a computer.
@MainActor
protocol AgentConnection {
    var displayName: String { get }
    var isLive: Bool { get }
    func send(_ message: String, to session: AgentSession) async throws
}

@MainActor
final class DemoAgentConnection: AgentConnection {
    let displayName = "Preview only"
    let isLive = false

    func send(_ message: String, to session: AgentSession) async throws {
        // The prototype keeps the message in its local timeline only.
    }
}
