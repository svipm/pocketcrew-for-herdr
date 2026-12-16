import Foundation

struct RemoteScreenSession: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let subtitle: String
    let url: URL
    let vncPassword: String?
    let isTunneled: Bool
    private let forwarder: SSHLocalPortForward?

    init(
        title: String,
        subtitle: String,
        url: URL,
        vncPassword: String?,
        isTunneled: Bool,
        forwarder: SSHLocalPortForward?
    ) {
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.vncPassword = vncPassword
        self.isTunneled = isTunneled
        self.forwarder = forwarder
    }

    func close() async {
        await forwarder?.close()
    }
}

enum LiveHerdrConnectionError: Error, LocalizedError {
    case missingTerminalAddress
    case sessionBlocked(message: String)
    case remoteScreenNotConfigured
    case invalidRemoteScreenURL

    var errorDescription: String? {
        switch self {
        case .missingTerminalAddress:
            return "当前会话缺少 Herdr 终端地址，无法发送消息。"
        case .sessionBlocked(let message):
            return message
        case .remoteScreenNotConfigured:
            return "这台电脑尚未启用远程屏幕。请先在电脑配置中开启 SSH 隧道或填写 Tailscale 地址。"
        case .invalidRemoteScreenURL:
            return "无法生成有效的远程屏幕访问地址，请检查端口和路径设置。"
        }
    }
}

/// Owns a live SSH connection to a remote computer, providing both
/// Herdr Core JSON-RPC calls (`hc connect`) and SSH local port forwarding (`direct-tcpip`) for noVNC.
@MainActor
final class LiveHerdrConnection: AgentConnection {
    let profile: HostProfile
    let hello: HerdrHelloResult

    private let sshManager: SSHClientSessionManager
    private let api: HerdrCoreAPI

    var displayName: String { "\(profile.name) · SSH" }
    var isLive: Bool { true }

    private init(
        profile: HostProfile,
        hello: HerdrHelloResult,
        sshManager: SSHClientSessionManager,
        api: HerdrCoreAPI
    ) {
        self.profile = profile
        self.hello = hello
        self.sshManager = sshManager
        self.api = api
    }

    static func connect(
        profile: HostProfile,
        credential: SSHCredential,
        profileStore: HostProfileStore
    ) async throws -> LiveHerdrConnection {
        let profileID = profile.id
        let sshManager = try await SSHClientSessionManager.connect(
            profile: profile,
            credential: credential,
            hostKeyValidator: { fingerprint in
                let decision = try await profileStore.evaluateHostKey(fingerprint, for: profileID)
                switch decision {
                case .trusted:
                    return
                case .needsApproval(let fp):
                    throw SSHSessionError.hostKeyApprovalRequired(profileID: profileID, fingerprint: fp)
                }
            }
        )

        do {
            let byteStream = try await sshManager.openExecByteStream(command: profile.effectiveHerdrCommand)
            let lineTransport = FramedHerdrLineTransport(byteStream: byteStream)
            let rpc = HerdrJSONRPCClient(transport: lineTransport)
            let api = HerdrCoreAPI(rpc: rpc)
            let hello = try await api.start()
            return LiveHerdrConnection(
                profile: profile,
                hello: hello,
                sshManager: sshManager,
                api: api
            )
        } catch {
            await sshManager.close()
            throw error
        }
    }

    func listTerminals(includeFinished: Bool = false) async throws -> HerdrTerminalListResult {
        try await api.listTerminals(includeFinished: includeFinished)
    }

    func readTerminal(_ address: String, historyLines: Int = 200) async throws -> HerdrTerminalReadResult {
        try await api.readTerminal(address, historyLines: historyLines)
    }

    func interruptTerminal(_ address: String) async throws {
        try await api.interruptTerminal(address)
    }

    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt {
        guard let address = session.terminalAddress, !address.isEmpty else {
            throw LiveHerdrConnectionError.missingTerminalAddress
        }

        do {
            let result = try await api.sendMessage(message, to: address, force: force)
            let statusPart = result.status.map { "，状态：\($0)" } ?? ""
            return SendDeliveryReceipt(
                summary: "Herdr Core 已接收（轮次 #\(result.turn)\(statusPart)）。",
                turn: result.turn,
                reportedStatus: result.status
            )
        } catch let error as HerdrJSONRPCError {
            if case .remote(_, let remoteMessage, _) = error,
               !force,
               Self.looksBlockedError(remoteMessage) {
                throw LiveHerdrConnectionError.sessionBlocked(message: remoteMessage)
            }
            throw error
        }
    }

    func openRemoteScreen(vncPassword: String?) async throws -> RemoteScreenSession {
        let config = profile.remoteScreen
        guard config.isEnabled else {
            throw LiveHerdrConnectionError.remoteScreenNotConfigured
        }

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
            guard let rawURL = URL(string: config.directURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
                  var components = URLComponents(url: rawURL, resolvingAgainstBaseURL: false) else {
                throw LiveHerdrConnectionError.invalidRemoteScreenURL
            }
            var items = components.queryItems ?? []
            if !items.contains(where: { $0.name == "autoconnect" }) {
                items.append(URLQueryItem(name: "autoconnect", value: "1"))
            }
            if !items.contains(where: { $0.name == "resize" }) {
                items.append(URLQueryItem(name: "resize", value: "scale"))
            }
            components.queryItems = items
            guard let finalURL = components.url else {
                throw LiveHerdrConnectionError.invalidRemoteScreenURL
            }
            return RemoteScreenSession(
                title: profile.name,
                subtitle: "Tailscale 直连 · \(rawURL.host ?? config.directURLString)",
                url: finalURL,
                vncPassword: vncPassword,
                isTunneled: false,
                forwarder: nil
            )
        }
    }

    func close() async {
        await api.close()
        await sshManager.close()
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

    private static func looksBlockedError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("busy")
            || lower.contains("blocked")
            || lower.contains("force")
            || lower.contains("running")
            || lower.contains("in progress")
    }
}
