import Combine
import Foundation

@MainActor
extension InboxStore {
    func loadSavedProfiles(autoConnectIfPossible: Bool = false) async {
        let expectedGeneration = connectionGeneration
        do {
            let profiles = try await profileStore.profiles()
            savedProfiles = profiles
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }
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
        guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }

        activeProfile = profile
        lastRefreshError = nil
        diagnostics = nil
        await profileStore.setActiveProfileID(profile.id)
        guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }
        connectionState = .connecting(hostName: profile.name)

        do {
            let connection = try await establishLiveConnection(for: profile)
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else {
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
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }
            await refreshSessions(silent: false)
            if connection.supportsHostCompanion {
                diagnosticsTask?.cancel()
                diagnosticsTask = Task { [weak self] in
                    guard let self else { return }
                    await self.runDiagnostics(silent: true)
                }
            }
        } catch let sshError as SSHSessionError {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }
            if case .hostKeyApprovalRequired(_, let fingerprint) = sshError {
                connectionState = .disconnected
                pendingHostKeyApproval = PendingHostKeyApproval(profile: profile, fingerprint: fingerprint)
                return
            }
            connectionState = .failed(hostName: profile.name, message: sshError.localizedDescription)
            showToast("连接 \(profile.name) 失败", detail: sshError.localizedDescription, style: .error)
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) else { return }
            connectionState = .failed(hostName: profile.name, message: error.localizedDescription)
            showToast("连接 \(profile.name) 失败", detail: error.localizedDescription, style: .error)
        }
    }

    /// Reconnects to the active profile if SSH dropped (e.g., after iOS background suspension or network switch).
    func reconnectActiveHostIfNeeded() async {
        guard let profile = activeProfile, !isReconnecting else { return }
        let expectedGeneration = connectionGeneration
        if let liveConnection, await liveConnection.isTransportActive {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == profile.id else { return }
            if liveConnection.supportsHostCompanion && !liveConnection.isRealtimeStreamActive {
                attachRealtimeStream(to: liveConnection)
            }
            return
        }
        guard case .connected = connectionState else { return }

        let reconnectID = UUID()
        reconnectRequestID = reconnectID
        isReconnecting = true
        defer {
            if reconnectRequestID == reconnectID {
                reconnectRequestID = nil
                isReconnecting = false
            }
        }

        do {
            let newConnection = try await establishLiveConnection(for: profile)
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == profile.id else {
                await newConnection.close()
                return
            }
            let oldConnection = liveConnection
            connectionGeneration &+= 1
            let newGeneration = connectionGeneration
            liveConnection = newConnection
            connectionState = .connected(
                hostName: profile.name,
                serverName: newConnection.serverName,
                serverVersion: newConnection.serverVersion
            )
            attachRealtimeStream(to: newConnection)
            if let oldConnection {
                await oldConnection.close()
            }
            guard Self.isCurrentGeneration(newGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == profile.id else { return }
            lastRefreshError = nil
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == profile.id else { return }
            isRealtimeConnected = false
            lastRefreshError = "SSH 重连失败：\(error.localizedDescription)"
        }
    }

    /// Attempts a manual reconnect from a failed or live state.
    func reconnectActiveHost() async {
        guard let profile = activeProfile else { return }
        await connect(to: profile)
    }

    func establishLiveConnection(for profile: HostProfile) async throws -> any LiveAgentConnection {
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

    func attachRealtimeStream(to connection: any LiveAgentConnection) {
        guard connection.supportsHostCompanion else {
            isRealtimeConnected = false
            return
        }
        let expectedGeneration = connectionGeneration
        let expectedProfileID = connection.profile.id
        connection.startRealtimeStream(
            onSnapshot: { [weak self] snapshot in
                guard let self,
                      Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration),
                      self.activeProfile?.id == expectedProfileID,
                      let activeConn = self.liveConnection,
                      activeConn.profile.id == expectedProfileID else { return }
                self.workspaces = snapshot.toHerdrWorkspaces()
                self.applyTerminalList(snapshot.toTerminalListResult(), from: activeConn)
                self.lastRefreshError = nil
                self.lastSyncedAt = .now
                self.isRealtimeConnected = true
            },
            onPaneOutput: { [weak self] paneId, text in
                guard let self,
                      Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration),
                      self.activeProfile?.id == expectedProfileID else { return }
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
                guard let self,
                      Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration),
                      self.activeProfile?.id == expectedProfileID else { return }
                let mapped = AgentStatus.fromHerdr(programState: event.to, terminalState: "running")
                if mapped == .needsYou {
                    self.showToast("\(event.name) 等待你处理", detail: event.summary, style: .warning)
                } else if mapped == .completed {
                    self.showToast("\(event.name) 已完成任务", detail: event.summary, style: .success)
                }
            },
            onWarning: { [weak self] message in
                guard let self,
                      Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration),
                      self.activeProfile?.id == expectedProfileID else { return }
                self.lastRefreshError = message
            },
            onConnectionStateChanged: { [weak self] connected in
                guard let self,
                      Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration),
                      self.activeProfile?.id == expectedProfileID else { return }
                self.isRealtimeConnected = connected
            }
        )

        realtimeSubscriptionTask?.cancel()
        realtimeSubscriptionTask = nil
        if let subscribedSessionID,
           let address = session(id: subscribedSessionID)?.terminalAddress {
            realtimeSubscriptionTask = Task {
                guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: self.connectionGeneration) else { return }
                await connection.subscribeToPane(address)
            }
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
    private func disconnectInternal() async {
        let connectionToClose = liveConnection
        liveConnection = nil
        diagnosticsTask?.cancel()
        diagnosticsTask = nil
        realtimeSubscriptionTask?.cancel()
        realtimeSubscriptionTask = nil
        refreshRequestID = nil
        reconnectRequestID = nil
        isRefreshing = false
        isReconnecting = false
        isCheckingDiagnostics = false
        isRealtimeConnected = false
        diagnostics = nil
        pendingHostKeyApproval = nil
        pendingForceSend = nil
        subscribedSessionID = nil
        lastRefreshError = nil
        lastSyncedAt = nil
        workspaces = []
        sessions = []
        connectionState = .disconnected
        await closeRemoteScreen()
        await connectionToClose?.close()
    }

    static func isDisconnectError(_ error: Error) -> Bool {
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
