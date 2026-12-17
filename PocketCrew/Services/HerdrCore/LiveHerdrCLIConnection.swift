import Foundation

enum LiveHerdrCLIConnectionError: Error, LocalizedError {
    case agentBlocked(String)
    case invalidAgentName
    case forceNotSupported
    case invalidOutput
    case outputTooLarge
    case requestTimedOut

    var errorDescription: String? {
        switch self {
        case .agentBlocked(let message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "Herdr Agent 正在等待你处理确认或问题，请先在 Herdr 中完成处理。"
                : "Herdr Agent 正在等待你处理确认或问题：\(detail)"
        case .invalidAgentName:
            return "Agent 名称需以小写字母开头，仅包含小写字母、数字、下划线或连字符（最长 32 位）。"
        case .forceNotSupported:
            return "Herdr CLI 不支持强制向等待确认的 Agent 发送消息，请先在 Herdr 中处理它的请求。"
        case .invalidOutput:
            return "Herdr CLI 返回了无法解析的数据，请确认远端 Herdr 已启动并更新到兼容版本。"
        case .outputTooLarge:
            return "Herdr CLI 返回的数据超过 PocketCrew 的读取上限。"
        case .requestTimedOut:
            return "Herdr CLI 请求超时，请确认电脑上的 Herdr 服务仍在运行。"
        }
    }
}

/// Connects to the Herdr terminal manager CLI over the authenticated SSH session.
/// This is separate from Herdr Core's `hc connect` JSON-RPC protocol.
@MainActor
final class LiveHerdrCLIConnection: LiveAgentConnection {
    let profile: HostProfile
    let serverName = "Herdr"
    private(set) var serverVersion = ""
    private(set) var knownWorkspaces: [HerdrCLIWorkspace] = []

    private let sshManager: SSHClientSessionManager
    private let maximumOutputBytes = 8 * 1024 * 1024

    private init(profile: HostProfile, sshManager: SSHClientSessionManager) {
        self.profile = profile
        self.sshManager = sshManager
    }

    var displayName: String { "\(profile.name) · Herdr CLI" }
    var isLive: Bool { true }
    var supportsInteractiveKeys: Bool { true }
    var supportsFocusAgent: Bool { true }
    var supportsAgentManagement: Bool { true }
    var supportsCloseAgent: Bool { true }

    static func connect(
        profile: HostProfile,
        credential: SSHCredential,
        profileStore: HostProfileStore
    ) async throws -> LiveHerdrCLIConnection {
        let profileID = profile.id
        let sshManager = try await SSHClientSessionManager.connect(
            profile: profile,
            credential: credential,
            hostKeyValidator: { fingerprint in
                let decision = try await profileStore.evaluateHostKey(fingerprint, for: profileID)
                switch decision {
                case .trusted:
                    return
                case .needsApproval(let pendingFingerprint):
                    throw SSHSessionError.hostKeyApprovalRequired(
                        profileID: profileID,
                        fingerprint: pendingFingerprint
                    )
                }
            }
        )

        let connection = LiveHerdrCLIConnection(profile: profile, sshManager: sshManager)
        do {
            let snapshot = try await connection.loadSnapshot()
            connection.serverVersion = snapshot.version ?? "未知版本"
            return connection
        } catch {
            await sshManager.close()
            throw error
        }
    }

    func listTerminals(includeFinished: Bool = false) async throws -> HerdrTerminalListResult {
        let snapshot = try await loadSnapshot()
        return snapshot.terminalListResult(includeFinished: includeFinished)
    }

    func readTerminal(_ address: String, historyLines: Int = 200) async throws -> HerdrTerminalReadResult {
        let data = try await execute([
            "agent", "read", address,
            "--source", "recent-unwrapped",
            "--lines", String(max(historyLines, 0)),
            "--format", "ansi"
        ])
        guard let text = String(data: data, encoding: .utf8) else {
            throw LiveHerdrCLIConnectionError.invalidOutput
        }
        return HerdrTerminalReadResult(text: text, complete: true, how: "herdr agent read", why: nil)
    }

    func interruptTerminal(_ address: String) async throws {
        _ = try await execute(["agent", "send-keys", address, "ctrl+c"])
    }

    func sendKeys(_ keys: [AgentLogicalKey], to address: String) async throws {
        guard !keys.isEmpty else { return }
        _ = try await execute(["agent", "send-keys", address] + keys.map(\.rawValue))
    }

    func focusTerminal(_ address: String) async throws {
        _ = try await execute(["agent", "focus", address])
    }

    func launchAgent(_ request: LaunchAgentRequest) async throws -> String {
        let trimmedName = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LaunchAgentRequest.isValidAgentName(trimmedName) else {
            throw LiveHerdrCLIConnectionError.invalidAgentName
        }

        let trimmedCWD = request.cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
        var createArgs: [String]
        if let workspaceID = request.workspaceID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspaceID.isEmpty {
            createArgs = ["tab", "create", "--workspace", workspaceID, "--no-focus"]
        } else {
            createArgs = ["workspace", "create", "--no-focus"]
        }
        if let trimmedCWD, !trimmedCWD.isEmpty {
            createArgs += ["--cwd", trimmedCWD]
        }

        let createdData = try await execute(createArgs, timeoutSeconds: 20)
        let createdPane = try HerdrCLICreatedPaneResponse.decode(data: createdData)

        let startData = try await execute(
            ["agent", "start", trimmedName, "--kind", request.kind.rawValue, "--pane", createdPane.paneID, "--timeout", "30000"],
            timeoutSeconds: 40
        )
        let startedPaneID: String
        if let started = try? HerdrCLIStartedAgentResponse.decode(data: startData) {
            startedPaneID = started.agent.paneID
        } else {
            startedPaneID = createdPane.paneID
        }

        if let initialPrompt = request.initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !initialPrompt.isEmpty {
            _ = try await execute(["agent", "prompt", startedPaneID, initialPrompt], timeoutSeconds: 20)
        }

        return startedPaneID
    }

    func renameAgent(_ address: String, to name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LaunchAgentRequest.isValidAgentName(trimmed) else {
            throw LiveHerdrCLIConnectionError.invalidAgentName
        }
        _ = try await execute(["agent", "rename", address, trimmed])
    }

    func closeAgent(_ address: String) async throws {
        _ = try await execute(["pane", "close", address])
    }

    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt {
        guard let paneID = session.terminalAddress, !paneID.isEmpty else {
            throw LiveHerdrConnectionError.missingTerminalAddress
        }
        guard !force else { throw LiveHerdrCLIConnectionError.forceNotSupported }

        do {
            _ = try await execute(["agent", "prompt", paneID, message])
        } catch let error as SSHSessionError {
            if case .remoteCommandExited(_, let stderr) = error, Self.isBlockedResponse(stderr) {
                throw LiveHerdrCLIConnectionError.agentBlocked(stderr)
            }
            throw error
        }

        return SendDeliveryReceipt(
            summary: "已发送到 Herdr Agent（\(paneID)）。",
            turn: nil,
            reportedStatus: nil
        )
    }

    func openRemoteScreen(vncPassword: String?) async throws -> RemoteScreenSession {
        let config = profile.remoteScreen
        guard config.isEnabled else { throw LiveHerdrConnectionError.remoteScreenNotConfigured }

        switch config.mode {
        case .disabled:
            throw LiveHerdrConnectionError.remoteScreenNotConfigured
        case .sshTunnelNoVNC:
            let forward = try await sshManager.startLocalPortForward(
                remoteHost: config.remoteHost.trimmingCharacters(in: .whitespacesAndNewlines),
                remotePort: Int(config.remotePort)
            )
            guard let url = Self.buildNoVNCURL(
                scheme: "http",
                host: "127.0.0.1",
                port: Int(forward.localPort),
                path: config.normalizedPath
            ) else {
                await forward.close()
                throw LiveHerdrConnectionError.invalidRemoteScreenURL
            }
            return RemoteScreenSession(
                title: profile.name,
                subtitle: "SSH 隧道 · 127.0.0.1:\(forward.localPort) → \(config.remoteHost):\(config.remotePort)",
                url: url,
                vncPassword: vncPassword,
                isTunneled: true,
                forwarder: forward
            )
        case .directURL:
            guard let url = config.normalizedDirectURL else {
                throw LiveHerdrConnectionError.invalidRemoteScreenURL
            }
            return RemoteScreenSession(
                title: profile.name,
                subtitle: "Tailscale 直连 · \(url.host ?? config.directURLString)",
                url: url,
                vncPassword: vncPassword,
                isTunneled: false,
                forwarder: nil
            )
        }
    }

    func close() async {
        await sshManager.close()
    }

    private func loadSnapshot() async throws -> HerdrCLISnapshot {
        let data = try await execute(["api", "snapshot"])
        let snapshot = try HerdrCLISnapshot.decode(data: data)
        knownWorkspaces = snapshot.workspaces
        return snapshot
    }

    private func execute(_ arguments: [String], timeoutSeconds: Int = 20) async throws -> Data {
        let command = HerdrCLICommandBuilder.command(
            executable: profile.effectiveHerdrCommand,
            arguments: arguments,
            shell: profile.remoteShell
        )
        let stream = try await sshManager.openExecByteStream(command: command)
        let timeoutTask = Task {
            do {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                await stream.close()
                return true
            } catch {
                return false
            }
        }

        do {
            let incoming = await stream.incomingBytes()
            var output = Data()
            for try await chunk in incoming {
                guard output.count <= maximumOutputBytes - chunk.count else {
                    throw LiveHerdrCLIConnectionError.outputTooLarge
                }
                output.append(chunk)
            }
            timeoutTask.cancel()
            let timedOut = await timeoutTask.value
            await stream.close()
            if timedOut { throw LiveHerdrCLIConnectionError.requestTimedOut }
            return output
        } catch {
            timeoutTask.cancel()
            await stream.close()
            throw error
        }
    }

    var isTransportActive: Bool {
        get async { await sshManager.isActive }
    }

    private static func isBlockedResponse(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("agent_blocked")
            || lower.contains("agent is blocked")
            || lower.contains("already blocked")
            || lower.contains("blocked at an approval")
    }

    private static func buildNoVNCURL(scheme: String, host: String, port: Int, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "autoconnect", value: "1"),
            URLQueryItem(name: "resize", value: "scale"),
            URLQueryItem(name: "reconnect", value: "1"),
            URLQueryItem(name: "reconnect_delay", value: "1500")
        ]
        return components.url
    }
}
