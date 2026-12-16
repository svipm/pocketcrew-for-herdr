import Foundation

struct HostProfile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var hostname: String
    var port: UInt16
    var username: String
    var credentialID: UUID
    var trustedHostKeyFingerprint: String?

    init(
        id: UUID = UUID(),
        name: String,
        hostname: String,
        port: UInt16 = 22,
        username: String,
        credentialID: UUID = UUID(),
        trustedHostKeyFingerprint: String? = nil
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.port = port
        self.username = username
        self.credentialID = credentialID
        self.trustedHostKeyFingerprint = trustedHostKeyFingerprint
    }

    func validate() throws {
        guard !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              port > 0 else {
            throw HostProfileError.invalidFields
        }
    }
}

enum HostProfileError: Error, LocalizedError, Equatable {
    case invalidFields
    case hostKeyChanged(expected: String, received: String)

    var errorDescription: String? {
        switch self {
        case .invalidFields:
            return "Enter a host name, user name, and valid port."
        case .hostKeyChanged(let expected, let received):
            return "The SSH host key changed (saved: \(expected), received: \(received)). Verify the computer before updating its saved key."
        }
    }
}

enum HostKeyTrustDecision: Equatable, Sendable {
    case needsApproval(fingerprint: String)
    case trusted
}
