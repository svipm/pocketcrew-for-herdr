import Foundation

struct HostCompanionConfiguration: Codable, Equatable, Sendable {
    var enabled: Bool
    var remotePort: UInt16
    var tokenCredentialID: UUID?

    init(
        enabled: Bool = false,
        remotePort: UInt16 = 47821,
        tokenCredentialID: UUID? = nil
    ) {
        self.enabled = enabled
        self.remotePort = remotePort
        self.tokenCredentialID = tokenCredentialID
    }
}

struct HostDiagnosticCheck: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let status: String // "ok" | "warning" | "error" | "info"
    let detail: String
}

struct HostNetworkAddresses: Codable, Equatable, Sendable {
    let tailscaleIPs: [String]
    let lanIPs: [String]
    let preferredHost: String
}

struct HostDiagnosticsReport: Codable, Equatable, Sendable {
    let hostName: String
    let platform: String
    let arch: String
    let nodeVersion: String?
    let daemonVersion: String
    let uptimeSeconds: Int
    let herdrVersion: String?
    let herdrServerRunning: Bool
    let sshListening: Bool
    let sshFingerprint: String?
    let screenReachable: Bool
    let network: HostNetworkAddresses?
    let checks: [HostDiagnosticCheck]
}

struct HostDirectoryEntry: Codable, Identifiable, Equatable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let isGitRepo: Bool
}

struct HostDirectoryListing: Codable, Equatable, Sendable {
    let path: String
    let rootPath: String?
    let parent: String?
    let isGitRepo: Bool
    let directories: [HostDirectoryEntry]
}

struct HostGitChangedFile: Codable, Identifiable, Equatable, Sendable {
    var id: String { "\(code):\(path)" }
    let code: String
    let path: String
}

struct HostGitStatusReport: Codable, Equatable, Sendable {
    let isGitRepo: Bool
    let repoRoot: String?
    let branch: String?
    let clean: Bool
    let changedCount: Int
    let files: [HostGitChangedFile]
    let diff: String
    let truncated: Bool
}

struct HostCompanionWorkspace: Codable, Equatable, Sendable {
    let workspaceId: String
    let title: String
    let cwd: String?
    let focused: Bool
}

struct HostCompanionAgent: Codable, Equatable, Sendable {
    let paneId: String
    let name: String
    let kind: String
    let model: String?
    let state: String
    let terminalState: String?
    let summary: String?
    let workspaceId: String?
    let workspaceLabel: String?
    let cwd: String?
    let repository: String?
    let branch: String?
    let updatedAt: String?
}

struct HostCompanionSnapshot: Codable, Equatable, Sendable {
    let version: String
    let capturedAt: String?
    let workspaces: [HostCompanionWorkspace]
    let agents: [HostCompanionAgent]

    func toHerdrWorkspaces() -> [HerdrCLIWorkspace] {
        workspaces.map { ws in
            HerdrCLIWorkspace(
                workspaceID: ws.workspaceId,
                label: ws.title,
                number: nil,
                agentStatus: nil,
                focused: ws.focused,
                cwd: ws.cwd
            )
        }
    }

    func toTerminalListResult() -> HerdrTerminalListResult {
        let terminals: [HerdrTerminal] = agents.map { agent in
            var labels: [String: String] = ["agent": agent.kind]
            if let wsID = agent.workspaceId {
                labels["herdr.workspace_id"] = wsID
            }
            if let wsLabel = agent.workspaceLabel {
                labels["herdr.workspace_label"] = wsLabel
            }
            if let branch = agent.branch, !branch.isEmpty {
                labels["git.branch"] = branch
            }
            return HerdrTerminal(
                address: agent.paneId,
                argv: nil,
                cwd: agent.cwd,
                createdMilliseconds: nil,
                finishedMilliseconds: nil,
                statusMilliseconds: nil,
                foreground: nil,
                labels: labels,
                name: agent.name,
                reported: true,
                state: agent.terminalState ?? "running",
                status: HerdrProgramStatus(
                    state: agent.state,
                    title: agent.name,
                    app: agent.kind,
                    msg: agent.summary,
                    kind: agent.model ?? agent.kind,
                    progress: nil
                ),
                title: agent.name,
                turn: nil
            )
        }
        return HerdrTerminalListResult(terminals: terminals, hiddenFinished: 0)
    }
}

struct HostAgentStateEvent: Codable, Equatable, Sendable {
    let paneId: String
    let name: String
    let from: String
    let to: String
    let summary: String?
}

struct HostCompanionHealth: Codable, Equatable, Sendable {
    let ok: Bool
    let hostName: String
    let platform: String
    let arch: String
    let daemonVersion: String
    let herdrVersion: String?
    let herdrServerRunning: Bool
    let uptimeSeconds: Int
    let connectedClients: Int?
}

struct HostCompanionOutputResponse: Codable, Equatable, Sendable {
    let paneId: String
    let format: String
    let lines: Int
    let text: String
    let fetchedAt: String?
}

struct HostCompanionLaunchResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let paneId: String
    let name: String
    let kind: String
}

struct HostCompanionClipboardResponse: Codable, Equatable, Sendable {
    let text: String
}
