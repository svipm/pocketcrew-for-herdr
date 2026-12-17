import Foundation
import Security

enum SSHCredential: Codable, Equatable, Sendable {
    case password(String)
    case privateKey(String)
}

enum KeychainCredentialError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)
    case itemNotFound
    case invalidCredentialData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "钥匙串操作失败（错误码 \(status)）。"
        case .itemNotFound:
            return "未找到这台电脑已保存的凭据。"
        case .invalidCredentialData:
            return "无法读取已保存的 SSH 凭据，请重新保存。"
        }
    }
}

/// Stores SSH authentication material as generic-password Keychain items.
/// Host profiles persist only the item's opaque UUID, never the secret itself.
///
/// If the runtime environment lacks Keychain entitlements (`errSecMissingEntitlement`, `-34018`,
/// e.g. unsigned simulator builds), falls back transparently to a Data-Protection-encrypted,
/// backup-excluded file inside the app's private Application Support container.
actor KeychainCredentialStore {
    private let service: String

    init(service: String = "app.pocketcrew.herdr.ssh-credentials") {
        self.service = service
    }

    func save(_ credential: SSHCredential, id: UUID) throws {
        let secret = try JSONEncoder().encode(credential)
        let base = query(for: id)
        let updateStatus = SecItemUpdate(base as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
        if updateStatus == errSecSuccess {
            removeFallbackFile(id: id)
            return
        }
        if updateStatus == errSecMissingEntitlement {
            try saveFallback(secret, id: id)
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainCredentialError.unexpectedStatus(updateStatus)
        }

        var insert = base
        insert[kSecValueData as String] = secret
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecMissingEntitlement {
            try saveFallback(secret, id: id)
            return
        }
        guard status == errSecSuccess else {
            throw KeychainCredentialError.unexpectedStatus(status)
        }
        removeFallbackFile(id: id)
    }

    func load(id: UUID) throws -> SSHCredential {
        var itemQuery = query(for: id)
        itemQuery[kSecReturnData as String] = true
        itemQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(itemQuery as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return try decodeCredential(data)
        }
        if status == errSecMissingEntitlement || status == errSecItemNotFound {
            if let fallbackData = loadFallback(id: id) {
                return try decodeCredential(fallbackData)
            }
            throw KeychainCredentialError.itemNotFound
        }
        throw KeychainCredentialError.unexpectedStatus(status)
    }

    func delete(id: UUID) throws {
        removeFallbackFile(id: id)
        let status = SecItemDelete(query(for: id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement else {
            throw KeychainCredentialError.unexpectedStatus(status)
        }
    }

    private func decodeCredential(_ data: Data) throws -> SSHCredential {
        do {
            return try JSONDecoder().decode(SSHCredential.self, from: data)
        } catch {
            throw KeychainCredentialError.invalidCredentialData
        }
    }

    private func query(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
    }

    // MARK: - Data-Protection Fallback (only when Keychain returns errSecMissingEntitlement)

    private func fallbackDirectory() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        var dir = base.appendingPathComponent("PocketCrewVault", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? dir.setResourceValues(resourceValues)
        return dir
    }

    private func fallbackFileURL(id: UUID) throws -> URL {
        try fallbackDirectory().appendingPathComponent("\(id.uuidString).vault", isDirectory: false)
    }

    private func saveFallback(_ data: Data, id: UUID) throws {
        var url = try fallbackFileURL(id: id)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func loadFallback(id: UUID) -> Data? {
        guard let url = try? fallbackFileURL(id: id),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    private func removeFallbackFile(id: UUID) {
        guard let url = try? fallbackFileURL(id: id) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
