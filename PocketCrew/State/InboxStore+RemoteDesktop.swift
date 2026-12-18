import Combine
import Foundation

@MainActor
extension InboxStore {
    func openRemoteScreen() async {
        await closeRemoteScreen()
        let requestGeneration = connectionGeneration

        guard let profile = activeProfile ?? savedProfiles.first(where: { $0.remoteScreen.isEnabled }) else {
            notice = "请先添加并配置一台启用了远程屏幕的电脑。"
            return
        }
        guard profile.remoteScreen.isEnabled else {
            notice = "远程屏幕配置无效，请检查 HTTPS 地址或 SSH 转发端口。"
            return
        }

        let vncPassword = await loadVNCPassword(for: profile)
        guard Self.isCurrentGeneration(requestGeneration, currentGeneration: connectionGeneration),
              (activeProfile ?? savedProfiles.first(where: { $0.id == profile.id }))?.id == profile.id else { return }

        if let liveConnection {
            do {
                let screen = try await liveConnection.openRemoteScreen(vncPassword: vncPassword)
                guard Self.isCurrentGeneration(requestGeneration, currentGeneration: connectionGeneration),
                      activeProfile?.id == profile.id,
                      self.liveConnection?.profile.id == profile.id else {
                    await screen.close()
                    return
                }
                activeRemoteScreen = screen
            } catch {
                guard Self.isCurrentGeneration(requestGeneration, currentGeneration: connectionGeneration),
                      activeProfile?.id == profile.id else { return }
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

    func loadVNCPassword(for profile: HostProfile) async -> String? {
        guard let credID = profile.remoteScreen.passwordCredentialID else { return nil }
        guard let credential = try? await credentialStore.load(id: credID) else { return nil }
        if case .password(let value) = credential {
            return value
        }
        return nil
    }
}
