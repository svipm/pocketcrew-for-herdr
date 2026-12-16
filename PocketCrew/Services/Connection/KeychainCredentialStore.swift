import Foundation
import Security

enum SSHCredential: Codable, Sendable {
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
            return "Keychain operation failed (status \(status))."
        case .itemNotFound:
            return "No credential is saved for this computer."
        case .invalidCredentialData:
            return "The saved SSH credential could not be read. Save it again."
        }
    }
}

/// Stores SSH authentication material as generic-password Keychain items.
/// Host profiles persist only the item's opaque UUID, never the secret itself.
actor KeychainCredentialStore {
    private let service: String

    init(service: String = "app.pocketcrew.herdr.ssh-credentials") {
        self.service = service
    }

    func save(_ credential: SSHCredential, id: UUID) throws {
        let secret = try JSONEncoder().encode(credential)
        let base = query(for: id)
        let updateStatus = SecItemUpdate(base as CFDictionary, [kSecValueData as String: secret] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainCredentialError.unexpectedStatus(updateStatus) }

        var insert = base
        insert[kSecValueData as String] = secret
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainCredentialError.unexpectedStatus(status) }
    }

    func load(id: UUID) throws -> SSHCredential {
        var itemQuery = query(for: id)
        itemQuery[kSecReturnData as String] = true
        itemQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(itemQuery as CFDictionary, &result)
        if status == errSecItemNotFound { throw KeychainCredentialError.itemNotFound }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainCredentialError.unexpectedStatus(status)
        }
        do {
            return try JSONDecoder().decode(SSHCredential.self, from: data)
        } catch {
            throw KeychainCredentialError.invalidCredentialData
        }
    }

    func delete(id: UUID) throws {
        let status = SecItemDelete(query(for: id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainCredentialError.unexpectedStatus(status)
        }
    }

    private func query(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
    }
}
