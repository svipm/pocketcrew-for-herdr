import Combine
import Foundation

@MainActor
extension InboxStore {
    func runDiagnostics(silent: Bool = false) async {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            if !silent {
                showToast("当前电脑未启用后台伴侣服务", detail: "在电脑运行 pocketcrew-host pair 可启用自检与实时流", style: .info)
            }
            return
        }
        let expectedGeneration = connectionGeneration
        let expectedProfileID = liveConnection.profile.id
        isCheckingDiagnostics = true
        defer {
            if Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration) {
                isCheckingDiagnostics = false
            }
        }
        do {
            let report = try await liveConnection.fetchDiagnostics()
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID,
                  self.liveConnection?.profile.id == expectedProfileID else { return }
            diagnostics = report
            if !silent {
                showToast("环境自检已更新", style: .success)
            }
        } catch {
            guard Self.isCurrentGeneration(expectedGeneration, currentGeneration: connectionGeneration),
                  activeProfile?.id == expectedProfileID else { return }
            lastRefreshError = "环境自检失败：\(error.localizedDescription)"
            if !silent {
                showToast("环境自检失败", detail: error.localizedDescription, style: .error)
            }
        }
    }

    func listDirectories(at path: String? = nil) async throws -> HostDirectoryListing {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let listing = try await liveConnection.listDirectories(at: path)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return listing
    }

    func listFiles(at path: String) async throws -> HostDirectoryListing {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let listing = try await liveConnection.listFiles(at: path)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return listing
    }

    func readHostFile(at path: String, maxBytes: Int = 262_144) async throws -> HostFileReadResponse {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let file = try await liveConnection.readFile(at: path, maxBytes: maxBytes)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return file
    }

    func downloadHostFile(at path: String) async throws -> Data {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let data = try await liveConnection.downloadFile(at: path)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return data
    }

    func uploadHostFile(data: Data, directory: String, name: String, overwrite: Bool = false) async throws -> HostFileUploadResponse {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let response = try await liveConnection.uploadFile(data: data, directory: directory, name: name, overwrite: overwrite)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return response
    }

    func fetchNotificationConfig() async throws -> HostNotificationConfig {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let config = try await liveConnection.fetchNotificationConfig()
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return config
    }

    func updateNotificationConfig(_ update: HostNotificationConfigUpdate) async throws -> HostNotificationConfig {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let config = try await liveConnection.updateNotificationConfig(update)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return config
    }

    func sendNotificationTest(title: String, body: String) async throws -> HostNotificationTestResponse {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let response = try await liveConnection.sendNotificationTest(title: title, body: body)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return response
    }

    func fetchGitStatus(at path: String) async throws -> HostGitStatusReport {
        guard let liveConnection, liveConnection.supportsHostCompanion else {
            throw LiveHerdrConnectionError.unsupportedControlAction
        }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        let report = try await liveConnection.fetchGitStatus(at: path)
        guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
              activeProfile?.id == profileID,
              self.liveConnection?.profile.id == profileID else { throw CancellationError() }
        return report
    }

    func pullHostClipboard() async -> String? {
        guard let liveConnection, liveConnection.supportsHostCompanion else { return nil }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        do {
            let text = try await liveConnection.readHostClipboard()
            guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
                  activeProfile?.id == profileID else { return nil }
            showToast("已读取电脑剪贴板（\(text.count) 字）", style: .success)
            return text
        } catch {
            guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
                  activeProfile?.id == profileID else { return nil }
            showToast("读取电脑剪贴板失败", detail: error.localizedDescription, style: .error)
            return nil
        }
    }

    func pushHostClipboard(_ text: String) async {
        guard let liveConnection, liveConnection.supportsHostCompanion else { return }
        let generation = connectionGeneration
        let profileID = liveConnection.profile.id
        do {
            try await liveConnection.writeHostClipboard(text)
            guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
                  activeProfile?.id == profileID else { return }
            showToast("已发送到电脑剪贴板", style: .success)
        } catch {
            guard Self.isCurrentGeneration(generation, currentGeneration: connectionGeneration),
                  activeProfile?.id == profileID else { return }
            showToast("同步到电脑剪贴板失败", detail: error.localizedDescription, style: .error)
        }
    }
}
