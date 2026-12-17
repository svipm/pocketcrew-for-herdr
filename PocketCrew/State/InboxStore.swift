import Combine
import Foundation

enum ConnectionState: Equatable {
    case disconnected
    case connecting(hostName: String)
    case connected(hostName: String, serverName: String, serverVersion: String)
    case failed(hostName: String, message: String)

    var isLive: Bool {
        if case .connected = self { return true }
        return false
    }
}

struct PendingHostKeyApproval: Identifiable, Equatable {
    let id = UUID()
    let profile: HostProfile
    let fingerprint: String
}

struct PendingForceSend: Identifiable, Equatable {
    let id = UUID()
    let sessionID: UUID
    let sessionTitle: String
    let message: String
    let reason: String
}

enum LaunchAgentOutcome: Equatable {
    case launched(sessionID: UUID?)
    case failed(String)
}

@MainActor
final class InboxStore: ObservableObject {
    @Published private(set) var sessions: [AgentSession] = []
    @Published private(set) var workspaces: [HerdrCLIWorkspace] = []
    @Published private(set) var savedProfiles: [HostProfile] = []
    @Published private(set) var activeProfile: HostProfile?
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLaunchingAgent = false
    @Published private(set) var isReconnecting = false
    @Published private(set) var isCheckingDiagnostics = false
    @Published private(set) var isRealtimeConnected = false
    @Published private(set) var diagnostics: HostDiagnosticsReport?
    @Published private(set) var lastRefreshError: String?
    @Published private(set) var lastSyncedAt: Date?
    @Published var pendingHostKeyApproval: PendingHostKeyApproval?
    @Published var pendingForceSend: PendingForceSend?
    @Published var activeRemoteScreen: RemoteScreenSession?
    @Published var toast: ToastMessage?
    @Published var notice: String?

    let profileStore: HostProfileStore
    let credentialStore: KeychainCredentialStore

    private let fallbackConnection: any AgentConnection
    private var liveConnection: (any LiveAgentConnection)?
    private var didAttemptInitialAutoConnect = false
    private var subscribedSessionID: UUID?
    private var connectionGeneration: UInt64 = 0

    init(
        connection: (any AgentConnection)? = nil,
        profileStore: HostProfileStore = HostProfileStore(),
        credentialStore: KeychainCredentialStore = KeychainCredentialStore()
    ) {
        self.fallbackConnection = connection ?? DisconnectedAgentConnection()
        self.profileStore = profileStore
        self.credentialStore = credentialStore
    }

    var activeConnection: any AgentConnection {
        if let liveConnection { return liveConnection }
        return fallbackConnection
    }

    var connectionName: String {
        activeConnection.displayName
    }

    var isLive: Bool {
        liveConnection != nil
    }

    var supportsInteractiveKeys: Bool {
        liveConnection?.supportsInteractiveKeys ?? false
    }

    var supportsFocusAgent: Bool {
        liveConnection?.supportsFocusAgent ?? false
    }

    var supportsAgentManagement: Bool {
        liveConnection?.supportsAgentManagement ?? false
    }

    var supportsCloseAgent: Bool {
        liveConnection?.supportsCloseAgent ?? false
    }

    var supportsHostCompanion: Bool {
        liveConnection?.supportsHostCompanion ?? false
    }

    var activeBackendTitle: String {
        guard let liveConnection else { return "未连接" }
        if liveConnection.supportsHostCompanion {
            return "实时伴侣"
        }
        switch liveConnection.profile.integrationMode {
        case .herdrCLI: return "Herdr CLI"
        case .herdrCore: return "Herdr Core"
        }
    }

    func showToast(_ title: String, detail: String? = nil, style: ToastMessage.Style = .info) {
        toast = ToastMessage(style: style, title: title, detail: detail)
        switch style {
        case .success: PocketHaptics.notify(.success)
        case .warning: PocketHaptics.notify(.warning)
        case .error: PocketHaptics.notify(.error)
        case .info: PocketHaptics.impact(.light)
        }
    }

    var canOpenRemoteScreen: Bool {
        if let activeProfile, activeProfile.remoteScreen.isEnabled {
            switch activeProfile.remoteScreen.mode {
            case .disabled:
                return false
            case .sshTunnelNoVNC:
                return liveConnection != nil
            case .directURL:
                return true
            }
        }
        return false
    }

    func session(id: UUID) -> AgentSession? {
        sessions.first { $0.id == id }
    }

    func loadSavedProfiles(autoConnectIfPossible: Bool = false) async {
        do {
            savedProfiles = try await profileStore.profiles()
            if activeProfile == nil, let activeID = await profileStore.activeProfileID() {
                activeProfile = savedProfiles.first(where: { $0.id == activeID })
            }
            if activeProfile == nil {
                activeProfile = savedProfiles.first
            }

            if autoConnectIfPossible,
               !didAttemptInitialAutoConnect,
               !isLive,
               case .disconnected = connectionState,
               let target = activeProfile {
                didAttemptInitialAutoConnect = true
                await connect(to: target)
            }
        } catch {
            notice = "读取已保存的电脑失败：\(error.localizedDescription)"
        }
    }

    /// One-tap pairing from a scanned QR code, pasted pairing string, or `pocketcrew://pair?...` deep link.
    /// Saves the HostProfile + Keychain credentials (updating any existing host with the same endpoint) and connects immediately.
    @discardableResult
    func pairAndConnect(from rawInput: String) async -> Bool {
        do {
            let payload = try PairingPayload.parse(rawInput)
            let existingProfiles = (try? await profileStore.profiles()) ?? savedProfiles
            let existing = existingProfiles.first {
                $0.hostname.caseInsensitiveCompare(payload.host.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
                    && $0.port == (payload.port ?? 22)
                    && $0.username == payload.username.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let resolved = try payload.resolve(
                existingProfileID: existing?.id,
                existingCredentialID: existing?.credentialID
            )

            try await credentialStore.save(resolved.sshCredential, id: resolved.profile.credentialID)
            if let vncID = resolved.profile.remoteScreen.passwordCredentialID,
               let vncPW = resolved.vncPassword {
                try await credentialStore.save(.password(vncPW), id: vncID)
            }
            if let oldVNCID = existing?.remoteScreen.passwordCredentialID,
               oldVNCID != resolved.profile.remoteScreen.passwordCredentialID {
                try? await credentialStore.delete(id: oldVNCID)
            }
            if let companionCredID = resolved.profile.companion.tokenCredentialID,
               let companionToken = resolved.companionToken {
                try await credentialStore.save(.password(companionToken), id: companionCredID)
            }
            if let oldCompanionCredID = existing?.companion.tokenCredentialID,
               oldCompanionCredID != resolved.profile.companion.tokenCredentialID {
                try? await credentialStore.delete(id: oldCompanionCredID)
            }
            try await profileStore.save(resolved.profile)
            await loadSavedProfiles(autoConnectIfPossible: false)
            showToast("配对成功，正在连接 \(resolved.profile.name)", style: .success)
            await connect(to: resolved.profile)
            return true
        } catch {
            showToast("一键配对失败", detail: error.localizedDescription, style: .error)
            return false
        }
    }

    func connect(to profile: HostProfile) async {
        connectionGeneration &+= 1
        let expectedGeneration = connectionGeneration
        await disconnectInternal()
        guard connectionGeneration == expectedGeneration else { return }

        activeProfile = profile
        lastRefreshError = nil
        diagnostics = nil
        await profileStore.setActiveProfileID(profile.id)
        connectionState = .connecting(hostName: profile.name)

        do {
            let connection = try await establishLiveConnection(for: profile)
            guard connectionGeneration == expectedGeneration else {
                await connection.close()
                return
            }
            liveConnection = connection
            connectionState = .connected(
                hostName: profile.name,
                serverName: connection.serverName,
                serverVersion: connection.serverVersion
            )
            attachRealtimeStream(to: connection)
            await loadSavedProfiles(autoConnectIfPossible: false)
            await refreshSessions(silent: false)
            if connection.supportsHostCompanion {
                Task { await self.runDiagnostics(silent: true) }
            }
        } catch let sshError as SSHSessionError {
            guard connectionGeneration == expectedGeneration else { return }
            if case .hostKeyApprovalRequired(_, let fingerprint) = sshError {
                connectionState = .disconnected
                pendingHostKeyApproval = PendingHostKeyApproval(profile: profile, fingerprint: fingerprint)
                return
            }
            connectionState = .failed(hostName: profile.name, message: sshError.localizedDescription)
            showToast("连接 \(profile.name) 失败", detail: sshError.localizedDescription, style: .error)
        } catch {
            guard connectionGeneration == expectedGeneration else { return }
            connectionState = .failed(hostName: profile.name, message: error.localizedDescription)
            showToast("连接 \(profile.name) 失败", detail: error.localizedDescription, style: .error)
        }
    }

    /// Reconnects to the active profile if SSH dropped (e.g., after iOS background suspension or network switch).
    func reconnectActiveHostIfNeeded() async {
        guard let profile = activeProfile, !isReconnecting else { return }
        if let liveConnection, await liveConnection.isTransportActive {
            if liveConnection.supportsHostCompanion && !liveConnection.isRealtimeStreamActive {
                attachRealtimeStream(to: liveConnection)
            }
            return
        }
        guard case .connected = connectionState else { return }

        isReconnecting = true
        defer { isReconnecting = false }

        do {
            let newConnection = try await establishLiveConnection(for: profile)
            let oldConnection = liveConnection
            liveConnection = newConnection
            if let oldConnection {
                await oldConnection.close()
            }
            connectionState = .connected(
                hostName: profile.name,
                serverName: newConnection.serverName,
                serverVersion: newConnection.serverVersion
            )
            attachRealtimeStream(to: newConnection)
            lastRefreshError = nil
        } catch {
            isRealtimeConnected = false
            lastRefreshError = "SSH 重连失败：\(error.localizedDescription)"
        }
    }

    /// Attempts a manual reconnect from a failed or live state.
    func reconnectActiveHost() async {
        guard let profile = activeProfile else { return }
        await connect(to: profile)
    }

    private func establishLiveConnection(for profile: HostProfile) async throws -> any LiveAgentConnection {
        let credential = try await credentialStore.load(id: profile.credentialID)

        if profile.companion.enabled,
           let tokenCredID = profile.companion.tokenCredentialID,
           let tokenCred = try? await credentialStore.load(id: tokenCredID),
           case .password(let token) = tokenCred,
           !token.isEmpty {
            do {
                return try await LiveHostCompanionConnection.connect(
                    profile: profile,
                    credential: credential,
                    companionToken: token,
                    profileStore: profileStore
                )
            } catch let sshError as SSHSessionError {
                // Propagate host-key approval / auth errors directly instead of masking them
                throw sshError
            } catch {
                // Companion daemon may be stopped on host — gracefully fall back to direct Herdr CLI over SSH
                showToast("后台伴侣未运行，已回退到 SSH 直连模式", detail: "在电脑运行 pocketcrew-host start 可开启实时推送", style: .warning)
            }
        }

        switch profile.integrationMode {
        case .herdrCLI:
            return try await LiveHerdrCLIConnection.connect(
                profile: profile,
                credential: credential,
                profileStore: profileStore
            )
        case .herdrCore:
            return try await LiveHerdrConnection.connect(
                profile: profile,
                credential: credential,
                profileStore: profileStore
            )
        }
    }

    private func attachRealtimeStream(to connection: any LiveAgentConnection) {
        guard connection.supportsHostCompanion else {
            isRealtimeConnected = false
            return
        }
        connection.startRealtimeStream(
            onSnapshot: { [weak self] snapshot in
                guard let self, let activeConn = self.liveConnection else { return }
                self.workspaces = snapshot.toHerdrWorkspaces()
                self.applyTerminalList(snapshot.toTerminalListResult(), from: activeConn)
                self.lastRefreshError = nil
                self.lastSyncedAt = .now
                self.isRealtimeConnected = true
            },
            onPaneOutput: { [weak self] paneId, text in
                guard let self else { return }
                if let idx = self.sessions.firstIndex(where: { $0.terminalAddress == paneId }) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalized = trimmed.isEmpty ? "（终端暂无可显示文本）" : text
                    if self.sessions[idx].terminalText != normalized {
                        self.sessions[idx].terminalText = normalized
                        self.sessions[idx].updatedAt = .now
                    }
                    self.lastSyncedAt = .now
                }
            },
            onStateChanged: { [weak self] event in
                guard let self else { return }
                let mapped = AgentStatus.fromHerdr(programState: event.to, terminalState: "running")
                if mapped == .needsYou {
                    self.showToast("\(event.name) 等待你处理", detail: event.summary, style: .warning)
                } else if mapped == .completed {
                    self.showToast("\(event.name) 已完成任务", detail: event.summary, style: .success)
                }
            },
            onWarning: { [weak self] message in
                self?.lastRefreshError = message
            },
            onConnectionStateChanged: { [weak self] connected in
                self?.isRealtimeConnected = connected
            }
        )

        if let subscribedSessionID,
           let address = session(id: subscribedSessionID)?.terminalAddress {
            Task { await connection.subscribeToPane(address) }
        }
    }

    func approveHostKeyAndConnect(_ approval: PendingHostKeyApproval) async {
        pendingHostKeyApproval = nil
        do {
            try await profileStore.approveHostKey(approval.fingerprint, for: approval.profile.id)
            await loadSavedProfiles()
            if let updated = savedProfiles.first(where: { $0.id == approval.profile.id }) {
                await connect(to: updated)
            } else {
                var updated = approval.profile
                updated.trustedHostKeyFingerprint = approval.fingerprint
                await connect(to: updated)
            }
        } catch {
            notice = "保存主机指纹失败：\(error.localizedDescription)"
        }
    }

    func rejectHostKeyApproval() {
        pendingHostKeyApproval = nil
        connectionState = .disconnected
        notice = "已取消连接，未信任该 SSH 主机指纹。"
    }

    func disconnect() async {
        connectionGeneration &+= 1
        await disconnectInternal()
    }

    func refreshSessions(silent: Bool = false) async {
        guard !isRefreshing else { return }
        if liveConnection == nil {
            await reconnectActiveHostIfNeeded()
        } else if let liveConnection, !(await liveConnection.isTransportActive) {
            await reconnectActiveHostIfNeeded()
        }
        guard let liveConnection else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let list = try await liveConnection.listTerminals(includeFinished: false)
            applyTerminalList(list, from: liveConnection)
            lastRefreshError = nil
            lastSyncedAt = .now
        } catch {
            if Self.isDisconnectError(error) {
                await reconnectActiveHostIfNeeded()
                if let reconnected = self.liveConnection {
                    do {
                        let list = try await reconnected.listTerminals(includeFinished: false)
                        applyTerminalList(list, from: reconnected)
                        lastRefreshError = nil
                        lastSyncedAt = .now
                        return
                    } catch {
                        lastRefreshError = error.localizedDescription
                        if !silent {
                            notice = "刷新会话列表失败：\(error.localizedDescription)"
                        }
                        return
                    }
                }
            }
            lastRefreshError = error.localizedDescription
            if !silent {
                notice = "刷新会话列表失败：\(error.localizedDescription)"
            }
        }
    }

    private func applyTerminalList(_ list: HerdrTerminalListResult, from connection: any LiveAgentConnection) {
        workspaces = connection.knownWorkspaces
        let existingByAddress: [String: AgentSession] = Dictionary(
            uniqueKeysWithValues: sessions.compactMap { session in
                guard let addr = session.terminalAddress else { return nil }
                return (addr, session)
            }
        )
        sessions = list.terminals.map { terminal in
            AgentSession.from(
                terminal: terminal,
                computerName: connection.profile.name,
                hostProfileID: connection.profile.id,
                existing: existingByAddress[terminal.address]
            )
        }
    }

    func refreshTerminalOutput(for id: UUID, lines: Int = 200, silent: Bool = false) async {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let index = sessions.firstIndex(where: { $0.id == id }),
              let address = sessions[index].terminalAddress else {
            return
        }

        do {
            let result = try await liveConnection.readTerminal(address, historyLines: lines)
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let currentIndex = sessions.firstIndex(where: { $0.id == id }) {
                sessions[currentIndex].terminalText = trimmed.isEmpty ? "（终端暂无可显示文本）" : result.text
                sessions[currentIndex].updatedAt = .now
            }
            lastRefreshError = nil
            lastSyncedAt = .now
        } catch {
            lastRefreshError = error.localizedDescription
            if !silent {
                notice = "读取终端输出失败：\(error.localizedDescription)"
            }
        }
    }

    func sendKeys(_ keys: [AgentLogicalKey], to id: UUID) async {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return
        }

        do {
            try await liveConnection.sendKeys(keys, to: address)
            let keyLabel = keys.map(\.label).joined(separator: " ")
            if let currentIndex = sessions.firstIndex(where: { $0.id == id }) {
                sessions[currentIndex].timeline.append(
                    TimelineEntry(kind: .system, text: "已向 \(address) 发送按键：\(keyLabel)", date: .now)
                )
            }
            await refreshTerminalOutput(for: id, silent: true)
            await refreshSessions(silent: true)
        } catch {
            notice = "发送按键失败：\(error.localizedDescription)"
        }
    }

    func focusSession(id: UUID) async {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return
        }

        do {
            try await liveConnection.focusTerminal(address)
            showToast("已在电脑 Herdr 中聚焦 \(session.title)", style: .success)
        } catch {
            showToast("聚焦 Agent 失败", detail: error.localizedDescription, style: .error)
        }
    }

    func closeSession(id: UUID) async -> Bool {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return false
        }

        do {
            try await liveConnection.closeAgent(address)
            sessions.removeAll { $0.id == id }
            showToast("已关闭 \(session.title)", style: .success)
            await refreshSessions(silent: true)
            return true
        } catch {
            showToast("关闭 Agent 失败", detail: error.localizedDescription, style: .error)
            return false
        }
    }

    func subscribeActiveSession(id: UUID?) async {
        subscribedSessionID = id
        guard let liveConnection else { return }
        let address = id.flatMap { session(id: $0)?.terminalAddress }
        await liveConnection.subscribeToPane(address)
    }

    func runDiagnostics(silent: Bool = false) async {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            if !silent {
                showToast("当前电脑未启用后台伴侣服务", detail: "在电脑运行 pocketcrew-host pair 可启用自检与实时流", style: .info)
            }
            return
        }
        isCheckingDiagnostics = true
        defer { isCheckingDiagnostics = false }
        do {
            diagnostics = try await liveConnection.fetchDiagnostics()
            if !silent {
                showToast("环境自检已更新", style: .success)
            }
        } catch {
            if !silent {
                showToast("环境自检失败", detail: error.localizedDescription, style: .error)
            }
        }
    }

    func listDirectories(at path: String? = nil) async throws -> HostDirectoryListing {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        return try await liveConnection.listDirectories(at: path)
    }

    func fetchGitStatus(at path: String) async throws -> HostGitStatusReport {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        return try await liveConnection.fetchGitStatus(at: path)
    }

    func pullHostClipboard() async -> String? {
        guard let liveConnection, liveConnection.supportsHostCompanion else { return nil }
        do {
            let text = try await liveConnection.readHostClipboard()
            showToast("已读取电脑剪贴板（\(text.count) 字）", style: .success)
            return text
        } catch {
            showToast("读取电脑剪贴板失败", detail: error.localizedDescription, style: .error)
            return nil
        }
    }

    func pushHostClipboard(_ text: String) async {
        guard let liveConnection, liveConnection.supportsHostCompanion else { return }
        do {
            try await liveConnection.writeHostClipboard(text)
            showToast("已发送到电脑剪贴板", style: .success)
        } catch {
            showToast("同步到电脑剪贴板失败", detail: error.localizedDescription, style: .error)
        }
    }

    /// Launches a new Herdr Agent and returns explicit success/failure so the launcher sheet
    /// preserves user input when launch fails.
    func launchAgent(_ request: LaunchAgentRequest) async -> LaunchAgentOutcome {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection else {
            let msg = "请先连接到电脑。"
            showToast(msg, style: .warning)
            return .failed(msg)
        }

        isLaunchingAgent = true
        defer { isLaunchingAgent = false }

        do {
            let paneID = try await liveConnection.launchAgent(request)
            await refreshSessions(silent: true)
            let createdID = sessions.first(where: { $0.terminalAddress == paneID })?.id
            showToast("已启动 \(request.kind.displayName)", detail: "\(request.name) · \(paneID)", style: .success)
            return .launched(sessionID: createdID)
        } catch {
            let msg = error.localizedDescription
            showToast("启动新 Agent 失败", detail: msg, style: .error)
            return .failed(msg)
        }
    }

    func renameSession(id: UUID, to newName: String) async {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return
        }

        do {
            try await liveConnection.renameAgent(address, to: newName)
            await refreshSessions(silent: true)
            showToast("已重命名为 \(newName)", style: .success)
        } catch {
            showToast("重命名 Agent 失败", detail: error.localizedDescription, style: .error)
        }
    }

    func interruptSession(id: UUID) async {
        await reconnectActiveHostIfNeeded()
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return
        }

        do {
            try await liveConnection.interruptTerminal(address)
            showToast("已发送中断信号 Ctrl+C", detail: session.title, style: .warning)
            await refreshSessions(silent: true)
        } catch {
            showToast("发送中断信号失败", detail: error.localizedDescription, style: .error)
        }
    }

    @discardableResult
    func send(_ text: String, to id: UUID, force: Bool = false) async -> Bool {
        if isLive {
            await reconnectActiveHostIfNeeded()
        }
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let targetSession = sessions[index]
        if !force {
            sessions[index].timeline.append(TimelineEntry(kind: .user, text: trimmed, date: .now))
            sessions[index].updatedAt = .now
        }

        do {
            let receipt = try await activeConnection.send(trimmed, to: targetSession, force: force)
            if activeConnection.isLive {
                PocketHaptics.impact(.light)
                if let currentIndex = sessions.firstIndex(where: { $0.id == id }) {
                    sessions[currentIndex].timeline.append(
                        TimelineEntry(kind: .system, text: receipt.summary, date: .now)
                    )
                    if let reportedStatus = receipt.reportedStatus {
                        sessions[currentIndex].rawStatusWord = reportedStatus
                        sessions[currentIndex].status = AgentStatus.fromHerdr(
                            programState: reportedStatus,
                            terminalState: "live"
                        )
                    }
                }
                if receipt.reportedStatus == nil && !isRealtimeConnected {
                    await refreshSessions(silent: true)
                    await refreshTerminalOutput(for: id, silent: true)
                }
                return true
            } else {
                showToast(receipt.summary, style: .info)
                return false
            }
        } catch let liveError as LiveHerdrConnectionError {
            if case .sessionBlocked(let reason) = liveError, !force {
                pendingForceSend = PendingForceSend(
                    sessionID: id,
                    sessionTitle: targetSession.title,
                    message: trimmed,
                    reason: reason
                )
                return true
            }
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: liveError.localizedDescription, style: .error)
            return false
        } catch let cliError as LiveHerdrCLIConnectionError {
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: cliError.localizedDescription, style: .error)
            return false
        } catch let companionError as HostCompanionError {
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: companionError.localizedDescription, style: .error)
            return false
        } catch {
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: error.localizedDescription, style: .error)
            return false
        }
    }

    private func rollbackOptimisticUserEntry(_ text: String, sessionID: UUID) {
        if let currentIndex = sessions.firstIndex(where: { $0.id == sessionID }),
           let pendingIndex = sessions[currentIndex].timeline.lastIndex(where: { $0.kind == .user && $0.text == text }) {
            sessions[currentIndex].timeline.remove(at: pendingIndex)
        }
    }

    func confirmForceSend() async {
        guard let pending = pendingForceSend else { return }
        pendingForceSend = nil
        await send(pending.message, to: pending.sessionID, force: true)
    }

    func cancelForceSend() {
        pendingForceSend = nil
    }

    func openRemoteScreen() async {
        await closeRemoteScreen()

        guard let profile = activeProfile ?? savedProfiles.first(where: { $0.remoteScreen.isEnabled }) else {
            notice = "请先添加并配置一台启用了远程屏幕的电脑。"
            return
        }
        guard profile.remoteScreen.isEnabled else {
            notice = "远程屏幕配置无效，请检查 HTTPS 地址或 SSH 转发端口。"
            return
        }

        let vncPassword = await loadVNCPassword(for: profile)

        if let liveConnection {
            do {
                activeRemoteScreen = try await liveConnection.openRemoteScreen(vncPassword: vncPassword)
            } catch {
                notice = "打开远程屏幕失败：\(error.localizedDescription)"
            }
            return
        }

        if profile.remoteScreen.mode == .directURL,
           let finalURL = profile.remoteScreen.normalizedDirectURL {
            activeRemoteScreen = RemoteScreenSession(
                title: profile.name,
                subtitle: "Tailscale 直连 · \(finalURL.host ?? profile.hostname)",
                url: finalURL,
                vncPassword: vncPassword,
                isTunneled: false,
                forwarder: nil
            )
            return
        }

        notice = "SSH 隧道屏幕需要先连接到电脑。请在“添加/管理电脑”中点击连接。"
    }

    func closeRemoteScreen() async {
        if let screen = activeRemoteScreen {
            activeRemoteScreen = nil
            await screen.close()
        }
    }

    func dismissNotice() {
        notice = nil
    }

    private func loadVNCPassword(for profile: HostProfile) async -> String? {
        guard let credID = profile.remoteScreen.passwordCredentialID else { return nil }
        guard let credential = try? await credentialStore.load(id: credID) else { return nil }
        if case .password(let value) = credential {
            return value
        }
        return nil
    }

    private func disconnectInternal() async {
        await closeRemoteScreen()
        if let liveConnection {
            await liveConnection.close()
            self.liveConnection = nil
        }
        isRealtimeConnected = false
        diagnostics = nil
        pendingForceSend = nil
        subscribedSessionID = nil
        lastRefreshError = nil
        lastSyncedAt = nil
        workspaces = []
        sessions = []
        connectionState = .disconnected
    }

    private static func isDisconnectError(_ error: Error) -> Bool {
        if let sshError = error as? SSHSessionError {
            switch sshError {
            case .disconnected, .channelCreationFailed, .connectionTimedOut:
                return true
            default:
                return false
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotFindHost:
                return true
            default:
                return false
            }
        }
        return false
    }
}
