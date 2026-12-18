import Foundation

enum HostCompanionError: Error, LocalizedError {
    case invalidEndpoint
    case unauthorized
    case agentBlocked(String)
    case fileExists
    case fileTooLarge
    case accessDenied(String)
    case httpError(Int, String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "电脑端伴侣服务地址无效。"
        case .unauthorized:
            return "电脑端伴侣认证令牌无效，请重新扫码配对。"
        case .agentBlocked(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "Agent 正在等待审批确认，请先在下方快捷按键栏处理。"
                : "Agent 正在等待审批确认：\(trimmed)"
        case .fileExists:
            return "电脑端已有同名文件，请选择覆盖上传。"
        case .fileTooLarge:
            return "文件超过电脑端允许的 25 MB 上传限制。"
        case .accessDenied(let detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "电脑端拒绝访问该路径。" : "电脑端拒绝访问该路径：\(trimmed)"
        case .httpError(let code, let message):
            return message.isEmpty ? "电脑端伴侣返回错误（HTTP \(code)）。" : message
        case .decodingFailed(let detail):
            return "解析电脑端伴侣响应失败：\(detail)"
        }
    }
}

private struct HostCompanionErrorEnvelope: Decodable {
    let error: String?
    let code: String?
}

private struct HostCompanionWSMessage: Decodable {
    let type: String
    let snapshot: HostCompanionSnapshot?
    let paneId: String?
    let text: String?
    let name: String?
    let from: String?
    let to: String?
    let summary: String?
    let message: String?
}

/// Connects to the cross-platform `pocketcrew-host` background daemon running on macOS or Windows
/// through a verified SSH `direct-tcpip` local loopback tunnel (`127.0.0.1:<local> -> 127.0.0.1:<companionPort>`).
@MainActor
final class LiveHostCompanionConnection: LiveAgentConnection {
    let profile: HostProfile
    let serverName = "PocketCrew Host"
    private(set) var serverVersion: String
    private(set) var knownWorkspaces: [HerdrCLIWorkspace] = []
    private(set) var isRealtimeStreamActive = false

    private let sshManager: SSHClientSessionManager
    private let tunnel: SSHLocalPortForward
    private let token: String
    private let baseURL: URL
    private let session: URLSession

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var subscribedPaneID: String?
    private var isClosed = false

    var displayName: String { "\(profile.name) · 实时伴侣" }
    var isLive: Bool { true }
    var supportsInteractiveKeys: Bool { true }
    var supportsFocusAgent: Bool { true }
    var supportsAgentManagement: Bool { true }
    var supportsCloseAgent: Bool { true }
    var supportsHostCompanion: Bool { true }

    var isTransportActive: Bool {
        get async { await sshManager.isActive }
    }

    private init(
        profile: HostProfile,
        sshManager: SSHClientSessionManager,
        tunnel: SSHLocalPortForward,
        token: String,
        serverVersion: String
    ) {
        self.profile = profile
        self.sshManager = sshManager
        self.tunnel = tunnel
        self.token = token
        self.serverVersion = serverVersion
        self.baseURL = URL(string: "http://127.0.0.1:\(tunnel.localPort)")!
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
    }

    static func connect(
        profile: HostProfile,
        credential: SSHCredential,
        companionToken: String,
        profileStore: HostProfileStore
    ) async throws -> LiveHostCompanionConnection {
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

        do {
            let tunnel = try await sshManager.startLocalPortForward(
                remoteHost: "127.0.0.1",
                remotePort: Int(profile.companion.remotePort)
            )
            let connection = LiveHostCompanionConnection(
                profile: profile,
                sshManager: sshManager,
                tunnel: tunnel,
                token: companionToken,
                serverVersion: "0.3.0"
            )
            do {
                let health: HostCompanionHealth = try await connection.requestJSON(method: "GET", path: "/v1/health")
                let herdrPart = health.herdrVersion ?? "Herdr"
                connection.serverVersion = "v\(health.daemonVersion) · \(herdrPart)"
                return connection
            } catch {
                await connection.close()
                throw error
            }
        } catch {
            await sshManager.close()
            throw error
        }
    }

    func listTerminals(includeFinished: Bool = false) async throws -> HerdrTerminalListResult {
        let snapshot: HostCompanionSnapshot = try await requestJSON(method: "GET", path: "/v1/snapshot")
        knownWorkspaces = snapshot.toHerdrWorkspaces()
        let result = snapshot.toTerminalListResult()
        if includeFinished { return result }
        let active = result.terminals.filter { $0.state.lowercased() != "finished" && $0.state.lowercased() != "exited" }
        let hidden = max(0, result.terminals.count - active.count)
        return HerdrTerminalListResult(terminals: active, hiddenFinished: hidden)
    }

    func readTerminal(_ address: String, historyLines: Int = 200) async throws -> HerdrTerminalReadResult {
        let encoded = Self.encodePathSegment(address)
        let response: HostCompanionOutputResponse = try await requestJSON(
            method: "GET",
            path: "/v1/agents/\(encoded)/output",
            queryItems: [
                URLQueryItem(name: "lines", value: String(max(historyLines, 20))),
                URLQueryItem(name: "format", value: "ansi")
            ]
        )
        return HerdrTerminalReadResult(text: response.text, complete: true, how: "pocketcrew-host", why: nil)
    }

    func send(_ message: String, to session: AgentSession, force: Bool) async throws -> SendDeliveryReceipt {
        guard let paneID = session.terminalAddress, !paneID.isEmpty else {
            throw LiveHerdrConnectionError.missingTerminalAddress
        }
        guard !force else {
            throw LiveHerdrCLIConnectionError.forceNotSupported
        }
        let encoded = Self.encodePathSegment(paneID)
        let body = try JSONSerialization.data(withJSONObject: ["prompt": message])
        try await requestEmpty(method: "POST", path: "/v1/agents/\(encoded)/prompt", body: body)
        return SendDeliveryReceipt(summary: "已通过实时伴侣发送到 \(paneID)。", turn: nil, reportedStatus: nil)
    }

    func interruptTerminal(_ address: String) async throws {
        try await sendKeys([.ctrlC], to: address)
    }

    func sendKeys(_ keys: [AgentLogicalKey], to address: String) async throws {
        guard !keys.isEmpty else { return }
        let encoded = Self.encodePathSegment(address)
        let body = try JSONSerialization.data(withJSONObject: ["keys": keys.map(\.rawValue)])
        try await requestEmpty(method: "POST", path: "/v1/agents/\(encoded)/keys", body: body)
    }

    func focusTerminal(_ address: String) async throws {
        let encoded = Self.encodePathSegment(address)
        try await requestEmpty(method: "POST", path: "/v1/agents/\(encoded)/focus")
    }

    func renameAgent(_ address: String, to name: String) async throws {
        let encoded = Self.encodePathSegment(address)
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        try await requestEmpty(method: "POST", path: "/v1/agents/\(encoded)/rename", body: body)
    }

    func closeAgent(_ address: String) async throws {
        let encoded = Self.encodePathSegment(address)
        try await requestEmpty(method: "DELETE", path: "/v1/agents/\(encoded)")
    }

    func launchAgent(_ request: LaunchAgentRequest) async throws -> String {
        var payload: [String: Any] = [
            "name": request.name.trimmingCharacters(in: .whitespacesAndNewlines),
            "kind": request.kind.rawValue
        ]
        if let ws = request.workspaceID, !ws.isEmpty { payload["workspaceId"] = ws }
        if let cwd = request.cwd, !cwd.isEmpty { payload["cwd"] = cwd }
        if let prompt = request.initialPrompt, !prompt.isEmpty { payload["initialPrompt"] = prompt }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response: HostCompanionLaunchResponse = try await requestJSON(
            method: "POST",
            path: "/v1/agents",
            body: body,
            timeout: 45
        )
        return response.paneId
    }

    func fetchDiagnostics() async throws -> HostDiagnosticsReport {
        try await requestJSON(method: "GET", path: "/v1/doctor")
    }

    func listDirectories(at path: String?) async throws -> HostDirectoryListing {
        var items: [URLQueryItem] = []
        if let path, !path.isEmpty {
            items.append(URLQueryItem(name: "path", value: path))
        }
        return try await requestJSON(method: "GET", path: "/v1/fs/list", queryItems: items)
    }

    func listFiles(at path: String) async throws -> HostDirectoryListing {
        try await requestJSON(method: "GET", path: "/v1/fs/list", queryItems: [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "includeFiles", value: "1")
        ])
    }

    func readFile(at path: String, maxBytes: Int = 262_144) async throws -> HostFileReadResponse {
        try await requestJSON(method: "GET", path: "/v1/fs/read", queryItems: [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "maxBytes", value: String(maxBytes))
        ])
    }

    func downloadFile(at path: String) async throws -> Data {
        try await executeRequest(method: "GET", path: "/v1/fs/download", queryItems: [
            URLQueryItem(name: "path", value: path)
        ], body: nil, timeout: 45)
    }

    func uploadFile(data: Data, directory: String, name: String, overwrite: Bool) async throws -> HostFileUploadResponse {
        try await requestJSON(
            method: "POST",
            path: "/v1/fs/upload",
            queryItems: [
                URLQueryItem(name: "dir", value: directory),
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "overwrite", value: overwrite ? "1" : "0")
            ],
            body: data,
            timeout: 45,
            contentType: "application/octet-stream"
        )
    }

    func fetchNotificationConfig() async throws -> HostNotificationConfig {
        try await requestJSON(method: "GET", path: "/v1/notifications/config")
    }

    func updateNotificationConfig(_ update: HostNotificationConfigUpdate) async throws -> HostNotificationConfig {
        let body = try JSONEncoder().encode(update)
        return try await requestJSON(method: "POST", path: "/v1/notifications/config", body: body)
    }

    func sendNotificationTest(title: String, body: String) async throws -> HostNotificationTestResponse {
        let payload = try JSONSerialization.data(withJSONObject: ["title": title, "body": body])
        return try await requestJSON(method: "POST", path: "/v1/notifications/test", body: payload, timeout: 15)
    }

    func fetchGitStatus(at path: String) async throws -> HostGitStatusReport {
        try await requestJSON(
            method: "GET",
            path: "/v1/git/status",
            queryItems: [URLQueryItem(name: "path", value: path)]
        )
    }

    func readHostClipboard() async throws -> String {
        let response: HostCompanionClipboardResponse = try await requestJSON(method: "GET", path: "/v1/clipboard")
        return response.text
    }

    func writeHostClipboard(_ text: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["text": text])
        try await requestEmpty(method: "POST", path: "/v1/clipboard", body: body)
    }

    func subscribeToPane(_ address: String?) async {
        subscribedPaneID = address
        guard let ws = webSocketTask else { return }
        let payload: [String: Any] = address != nil
            ? ["type": "subscribe_pane", "paneId": address!]
            : ["type": "unsubscribe_pane"]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let text = String(data: data, encoding: .utf8) {
            try? await ws.send(.string(text))
        }
    }

    func startRealtimeStream(
        onSnapshot: @escaping @MainActor (HostCompanionSnapshot) -> Void,
        onPaneOutput: @escaping @MainActor (String, String) -> Void,
        onStateChanged: @escaping @MainActor (HostAgentStateEvent) -> Void,
        onWarning: @escaping @MainActor (String) -> Void,
        onConnectionStateChanged: @escaping @MainActor (Bool) -> Void
    ) {
        stopRealtimeStream()
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return }
        components.scheme = "ws"
        components.path = "/v1/events"
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let wsURL = components.url else { return }

        receiveTask = Task { [weak self] in
            var backoffSeconds: UInt64 = 1
            while !Task.isCancelled {
                guard let self, !self.isClosed else { break }
                guard await self.sshManager.isActive else {
                    self.isRealtimeStreamActive = false
                    onConnectionStateChanged(false)
                    break
                }

                var req = URLRequest(url: wsURL)
                req.setValue("Bearer \(self.token)", forHTTPHeaderField: "Authorization")
                let task = self.session.webSocketTask(with: req)
                self.webSocketTask = task
                task.resume()

                while !Task.isCancelled && !self.isClosed {
                    do {
                        let message = try await task.receive()
                        let text: String
                        switch message {
                        case .string(let s): text = s
                        case .data(let d): text = String(data: d, encoding: .utf8) ?? ""
                        @unknown default: continue
                        }
                        guard let data = text.data(using: .utf8),
                              let decoded = try? JSONDecoder().decode(HostCompanionWSMessage.self, from: data) else {
                            continue
                        }

                        switch decoded.type {
                        case "hello":
                            backoffSeconds = 1
                            self.isRealtimeStreamActive = true
                            onConnectionStateChanged(true)
                            if let subscribed = self.subscribedPaneID {
                                await self.subscribeToPane(subscribed)
                            }
                        case "snapshot":
                            if let snap = decoded.snapshot {
                                self.knownWorkspaces = snap.toHerdrWorkspaces()
                                onSnapshot(snap)
                            }
                        case "pane_output":
                            if let paneId = decoded.paneId, let outText = decoded.text {
                                onPaneOutput(paneId, outText)
                            }
                        case "agent_state_changed":
                            if let paneId = decoded.paneId,
                               let name = decoded.name,
                               let from = decoded.from,
                               let to = decoded.to {
                                onStateChanged(HostAgentStateEvent(
                                    paneId: paneId,
                                    name: name,
                                    from: from,
                                    to: to,
                                    summary: decoded.summary
                                ))
                            }
                        case "sync_warning":
                            if let msg = decoded.message {
                                onWarning(msg)
                            }
                        default:
                            break
                        }
                    } catch {
                        break
                    }
                }

                task.cancel(with: .goingAway, reason: nil)
                if self.webSocketTask === task {
                    self.webSocketTask = nil
                }
                self.isRealtimeStreamActive = false
                onConnectionStateChanged(false)

                guard !Task.isCancelled, !self.isClosed, await self.sshManager.isActive else {
                    break
                }
                try? await Task.sleep(for: .seconds(backoffSeconds))
                backoffSeconds = min(backoffSeconds * 2, 6)
            }
        }
    }

    private func stopRealtimeStream() {
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isRealtimeStreamActive = false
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
            var components = URLComponents()
            components.scheme = "http"
            components.host = "127.0.0.1"
            components.port = Int(forward.localPort)
            components.path = config.normalizedPath
            components.queryItems = [
                URLQueryItem(name: "autoconnect", value: "1"),
                URLQueryItem(name: "resize", value: "scale"),
                URLQueryItem(name: "reconnect", value: "1"),
                URLQueryItem(name: "reconnect_delay", value: "1500")
            ]
            guard let url = components.url else {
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
        isClosed = true
        stopRealtimeStream()
        session.invalidateAndCancel()
        await tunnel.close()
        await sshManager.close()
    }

    private func buildRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval = 20,
        contentType: String = "application/json"
    ) throws -> URLRequest {
        guard let url = HostCompanionFileURL.requestURL(baseURL: baseURL, path: path, queryItems: queryItems) else {
            throw HostCompanionError.invalidEndpoint
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func requestJSON<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval = 20,
        contentType: String = "application/json"
    ) async throws -> T {
        let data = try await executeRequest(method: method, path: path, queryItems: queryItems, body: body, timeout: timeout, contentType: contentType)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw HostCompanionError.decodingFailed(error.localizedDescription)
        }
    }

    private func requestEmpty(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeout: TimeInterval = 20,
        contentType: String = "application/json"
    ) async throws {
        _ = try await executeRequest(method: method, path: path, queryItems: queryItems, body: body, timeout: timeout, contentType: contentType)
    }

    private func executeRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        body: Data?,
        timeout: TimeInterval,
        contentType: String = "application/json"
    ) async throws -> Data {
        let req = try buildRequest(method: method, path: path, queryItems: queryItems, body: body, timeout: timeout, contentType: contentType)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw HostCompanionError.invalidEndpoint
        }
        guard (200...299).contains(http.statusCode) else {
            let env = try? JSONDecoder().decode(HostCompanionErrorEnvelope.self, from: data)
            let msg = env?.error ?? String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 401 {
                throw HostCompanionError.unauthorized
            }
            if env?.code == "FILE_EXISTS" {
                throw HostCompanionError.fileExists
            }
            if env?.code == "FILE_TOO_LARGE" || http.statusCode == 413 {
                throw HostCompanionError.fileTooLarge
            }
            if http.statusCode == 403 {
                throw HostCompanionError.accessDenied(msg)
            }
            if http.statusCode == 409 || env?.code == "AGENT_BLOCKED" {
                throw HostCompanionError.agentBlocked(msg)
            }
            throw HostCompanionError.httpError(http.statusCode, msg)
        }
        return data
    }

    private static func encodePathSegment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}
