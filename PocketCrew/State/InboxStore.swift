import Combine
import Foundation

enum ConnectionState: Equatable {
    case preview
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

@MainActor
final class InboxStore: ObservableObject {
    @Published private(set) var sessions = AgentSession.sampleData()
    @Published private(set) var savedProfiles: [HostProfile] = []
    @Published private(set) var activeProfile: HostProfile?
    @Published private(set) var connectionState: ConnectionState = .preview
    @Published private(set) var isRefreshing = false
    @Published var pendingHostKeyApproval: PendingHostKeyApproval?
    @Published var pendingForceSend: PendingForceSend?
    @Published var activeRemoteScreen: RemoteScreenSession?
    @Published var notice: String?

    let profileStore: HostProfileStore
    let credentialStore: KeychainCredentialStore

    private let fallbackConnection: any AgentConnection
    private var liveConnection: (any LiveAgentConnection)?

    init(
        connection: (any AgentConnection)? = nil,
        profileStore: HostProfileStore = HostProfileStore(),
        credentialStore: KeychainCredentialStore = KeychainCredentialStore()
    ) {
        self.fallbackConnection = connection ?? DemoAgentConnection()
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

    func loadSavedProfiles() async {
        do {
            savedProfiles = try await profileStore.profiles()
            if activeProfile == nil, let activeID = await profileStore.activeProfileID() {
                activeProfile = savedProfiles.first(where: { $0.id == activeID })
            }
        } catch {
            notice = "读取已保存的电脑失败：\(error.localizedDescription)"
        }
    }

    func connect(to profile: HostProfile) async {
        await disconnectInternal(keepPreviewData: false)
        activeProfile = profile
        await profileStore.setActiveProfileID(profile.id)
        connectionState = .connecting(hostName: profile.name)

        do {
            let credential = try await credentialStore.load(id: profile.credentialID)
            let connection: any LiveAgentConnection
            switch profile.integrationMode {
            case .herdrCLI:
                connection = try await LiveHerdrCLIConnection.connect(
                    profile: profile,
                    credential: credential,
                    profileStore: profileStore
                )
            case .herdrCore:
                connection = try await LiveHerdrConnection.connect(
                    profile: profile,
                    credential: credential,
                    profileStore: profileStore
                )
            }
            liveConnection = connection
            connectionState = .connected(
                hostName: profile.name,
                serverName: connection.serverName,
                serverVersion: connection.serverVersion
            )
            await loadSavedProfiles()
            await refreshSessions()
        } catch let sshError as SSHSessionError {
            if case .hostKeyApprovalRequired(_, let fingerprint) = sshError {
                connectionState = .preview
                pendingHostKeyApproval = PendingHostKeyApproval(profile: profile, fingerprint: fingerprint)
                return
            }
            connectionState = .failed(hostName: profile.name, message: sshError.localizedDescription)
            notice = "连接 \(profile.name) 失败：\(sshError.localizedDescription)"
        } catch {
            connectionState = .failed(hostName: profile.name, message: error.localizedDescription)
            notice = "连接 \(profile.name) 失败：\(error.localizedDescription)"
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
        connectionState = .preview
        notice = "已取消连接，未信任该 SSH 主机指纹。"
    }

    func disconnectToPreview() async {
        await disconnectInternal(keepPreviewData: true)
    }

    func refreshSessions() async {
        guard let liveConnection, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let list = try await liveConnection.listTerminals(includeFinished: false)
            let existingByAddress: [String: AgentSession] = Dictionary(
                uniqueKeysWithValues: sessions.compactMap { session in
                    guard let addr = session.terminalAddress else { return nil }
                    return (addr, session)
                }
            )
            sessions = list.terminals.map { terminal in
                AgentSession.from(
                    terminal: terminal,
                    computerName: liveConnection.profile.name,
                    hostProfileID: liveConnection.profile.id,
                    existing: existingByAddress[terminal.address]
                )
            }
        } catch {
            notice = "刷新会话列表失败：\(error.localizedDescription)"
        }
    }

    func refreshTerminalOutput(for id: UUID, lines: Int = 200) async {
        guard let liveConnection,
              let index = sessions.firstIndex(where: { $0.id == id }),
              let address = sessions[index].terminalAddress else {
            return
        }

        do {
            let result = try await liveConnection.readTerminal(address, historyLines: lines)
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            sessions[index].terminalText = trimmed.isEmpty ? "（终端暂无可显示文本）" : result.text
            sessions[index].updatedAt = .now
        } catch {
            notice = "读取终端输出失败：\(error.localizedDescription)"
        }
    }

    func interruptSession(id: UUID) async {
        guard let liveConnection,
              let session = session(id: id),
              let address = session.terminalAddress else {
            return
        }

        do {
            try await liveConnection.interruptTerminal(address)
            notice = "已向终端 \(address) 发送中断信号（Ctrl+C）。"
            await refreshSessions()
        } catch {
            notice = "发送中断信号失败：\(error.localizedDescription)"
        }
    }

    func send(_ text: String, to id: UUID, force: Bool = false) async {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetSession = sessions[index]
        if !force {
            sessions[index].timeline.append(TimelineEntry(kind: .user, text: trimmed, date: .now))
            sessions[index].updatedAt = .now
        }

        do {
            let receipt = try await activeConnection.send(trimmed, to: targetSession, force: force)
            if activeConnection.isLive {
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
                notice = receipt.summary
                if receipt.reportedStatus == nil {
                    await refreshSessions()
                }
            } else {
                notice = receipt.summary
            }
        } catch let liveError as LiveHerdrConnectionError {
            if case .sessionBlocked(let reason) = liveError, !force {
                pendingForceSend = PendingForceSend(
                    sessionID: id,
                    sessionTitle: targetSession.title,
                    message: trimmed,
                    reason: reason
                )
                return
            }
            notice = "发送消息失败：\(liveError.localizedDescription)"
        } catch let cliError as LiveHerdrCLIConnectionError {
            if case .agentBlocked = cliError,
               let currentIndex = sessions.firstIndex(where: { $0.id == id }),
               let pendingIndex = sessions[currentIndex].timeline.lastIndex(where: { $0.kind == .user && $0.text == trimmed }) {
                sessions[currentIndex].timeline.remove(at: pendingIndex)
            }
            notice = "发送消息失败：\(cliError.localizedDescription)"
        } catch {
            notice = "发送消息失败：\(error.localizedDescription)"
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

    private func disconnectInternal(keepPreviewData: Bool) async {
        await closeRemoteScreen()
        if let liveConnection {
            await liveConnection.close()
            self.liveConnection = nil
        }
        connectionState = .preview
        if keepPreviewData {
            sessions = AgentSession.sampleData()
        }
    }
}
