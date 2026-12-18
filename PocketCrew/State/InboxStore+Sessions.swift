import Combine
import Foundation

@MainActor
extension InboxStore {
    func refreshSessions(silent: Bool = false) async {
        guard !isRefreshing else { return }
        let requestProfileID = activeProfile?.id
        let requestID = UUID()
        refreshRequestID = requestID
        isRefreshing = true
        defer {
            if refreshRequestID == requestID {
                refreshRequestID = nil
                isRefreshing = false
            }
        }

        if liveConnection == nil {
            await reconnectActiveHostIfNeeded()
        } else if let liveConnection, !(await liveConnection.isTransportActive) {
            await reconnectActiveHostIfNeeded()
        }
        guard activeProfile?.id == requestProfileID else { return }
        guard let liveConnection else {
            if case .connected = connectionState {
                reportRefreshFailure(lastRefreshError ?? "电脑连接不可用，请重连后重试。", silent: silent)
            }
            return
        }
        let expectedGeneration = connectionGeneration
        let expectedProfileID = liveConnection.profile.id

        do {
            let list = try await liveConnection.listTerminals(includeFinished: false)
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID,
                  self.liveConnection?.profile.id == expectedProfileID else { return }
            applyTerminalList(list, from: liveConnection)
            lastRefreshError = nil
            lastSyncedAt = .now
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return }
            if Self.isDisconnectError(error) {
                await reconnectActiveHostIfNeeded()
                guard activeProfile?.id == requestProfileID else { return }
                if let reconnected = self.liveConnection {
                    let retryGeneration = connectionGeneration
                    let retryProfileID = reconnected.profile.id
                    do {
                        let list = try await reconnected.listTerminals(includeFinished: false)
                        guard Self.isCurrentGeneration(retryGeneration, currentGeneration: connectionGeneration),
                              activeProfile?.id == retryProfileID,
                              self.liveConnection?.profile.id == retryProfileID else { return }
                        applyTerminalList(list, from: reconnected)
                        lastRefreshError = nil
                        lastSyncedAt = .now
                        return
                    } catch {
                        guard Self.isCurrentGeneration(retryGeneration, currentGeneration: connectionGeneration),
                              activeProfile?.id == retryProfileID else { return }
                        reportRefreshFailure(error.localizedDescription, silent: silent)
                        return
                    }
                }
                reportRefreshFailure(lastRefreshError ?? error.localizedDescription, silent: silent)
                return
            }
            reportRefreshFailure(error.localizedDescription, silent: silent)
        }
    }

    func reportRefreshFailure(_ message: String, silent: Bool) {
        lastRefreshError = message
        if !silent {
            notice = "刷新会话列表失败：\(message)"
        }
    }

    func applyTerminalList(_ list: HerdrTerminalListResult, from connection: any LiveAgentConnection) {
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
        let expectedGeneration = connectionGeneration
        let expectedProfileID = liveConnection.profile.id

        do {
            let result = try await liveConnection.readTerminal(address, historyLines: lines)
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID,
                  self.liveConnection?.profile.id == expectedProfileID else { return }
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let currentIndex = sessions.firstIndex(where: { $0.id == id }) {
                sessions[currentIndex].terminalText = trimmed.isEmpty ? "（终端暂无可显示文本）" : result.text
                sessions[currentIndex].updatedAt = .now
            }
            lastRefreshError = nil
            lastSyncedAt = .now
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return }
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
        if let sessionProfileID = sessions[index].hostProfileID,
           sessionProfileID != activeProfile?.id {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let targetSession = sessions[index]
        let expectedGeneration = connectionGeneration
        let expectedProfileID = activeProfile?.id
        if !force {
            sessions[index].timeline.append(TimelineEntry(kind: .user, text: trimmed, date: .now))
            sessions[index].updatedAt = .now
        }

        do {
            let receipt = try await activeConnection.send(trimmed, to: targetSession, force: force)
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else {
                rollbackOptimisticUserEntry(trimmed, sessionID: id)
                return false
            }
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
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return false }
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
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return false }
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: cliError.localizedDescription, style: .error)
            return false
        } catch let companionError as HostCompanionError {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return false }
            rollbackOptimisticUserEntry(trimmed, sessionID: id)
            showToast("发送失败，草稿已保留", detail: companionError.localizedDescription, style: .error)
            return false
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return false }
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
}
