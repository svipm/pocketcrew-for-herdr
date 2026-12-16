import CryptoKit
import NIOSSH
import XCTest
@testable import PocketCrew

final class SSHHostKeyFingerprintTests: XCTestCase {
    func testComputesUnpaddedSHA256FingerprintMatchingOpenSSHFormat() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = NIOSSHPrivateKey(ed25519Key: key).publicKey
        let openSSHString = String(openSSHPublicKey: publicKey)

        let fingerprint = SSHHostKeyFingerprint.fingerprint(for: publicKey)
        XCTAssertTrue(fingerprint.hasPrefix("SHA256:"))
        XCTAssertFalse(fingerprint.contains("="))
        XCTAssertEqual(fingerprint, SSHHostKeyFingerprint.fingerprint(forOpenSSHPublicKey: openSSHString))
    }

    func testReturnsNilForMalformedPublicKeyString() {
        XCTAssertNil(SSHHostKeyFingerprint.fingerprint(forOpenSSHPublicKey: "invalid"))
    }
}
