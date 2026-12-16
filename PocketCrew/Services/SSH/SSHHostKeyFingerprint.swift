import CryptoKit
import Foundation
import NIOSSH

/// Computes OpenSSH-compatible SHA256 fingerprints (`SHA256:<unpadded-base64>`),
/// matching `ssh-keygen -lf <host_key.pub>`.
enum SSHHostKeyFingerprint {
    static func fingerprint(for hostKey: NIOSSHPublicKey) -> String {
        let openSSHString = String(openSSHPublicKey: hostKey)
        return fingerprint(forOpenSSHPublicKey: openSSHString) ?? openSSHString
    }

    static func fingerprint(forOpenSSHPublicKey openSSHPublicKey: String) -> String? {
        let parts = openSSHPublicKey.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2,
              let keyBlob = Data(base64Encoded: String(parts[1])) else {
            return nil
        }
        let digest = SHA256.hash(data: keyBlob)
        let base64 = Data(digest)
            .base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        return "SHA256:\(base64)"
    }
}
