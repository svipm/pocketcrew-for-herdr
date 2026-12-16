import CryptoKit
import NIOSSH
import XCTest
@testable import PocketCrew

final class OpenSSHPrivateKeyParserTests: XCTestCase {
    func testParsesUnencryptedEd25519OpenSSHPrivateKey() throws {
        let signingKey = Curve25519.Signing.PrivateKey()
        let pem = buildUnencryptedEd25519PEM(seed: signingKey.rawRepresentation, publicKey: signingKey.publicKey.rawRepresentation)

        let parsed = try OpenSSHPrivateKeyParser.parse(pem)
        let expectedOpenSSH = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: signingKey).publicKey)
        XCTAssertEqual(String(openSSHPublicKey: parsed.publicKey), expectedOpenSSH)
    }

    func testRejectsEncryptedOpenSSHPrivateKey() {
        let encryptedPEM = buildEncryptedMarkerPEM()

        XCTAssertThrowsError(try OpenSSHPrivateKeyParser.parse(encryptedPEM)) { error in
            XCTAssertEqual(error as? OpenSSHPrivateKeyError, .encryptedKeyUnsupported)
        }
    }

    func testRejectsNonOpenSSHPEM() {
        XCTAssertThrowsError(try OpenSSHPrivateKeyParser.parse("NOT A KEY")) { error in
            XCTAssertEqual(error as? OpenSSHPrivateKeyError, .invalidPEMFormat)
        }
    }

    private func buildUnencryptedEd25519PEM(seed: Data, publicKey: Data) -> String {
        var pubBlob = Data()
        appendSSHString("ssh-ed25519", to: &pubBlob)
        appendSSHData(publicKey, to: &pubBlob)

        var privSection = Data()
        appendUInt32(0x11223344, to: &privSection)
        appendUInt32(0x11223344, to: &privSection)
        appendSSHString("ssh-ed25519", to: &privSection)
        appendSSHData(publicKey, to: &privSection)
        appendSSHData(seed + publicKey, to: &privSection)
        appendSSHString("test@pocketcrew", to: &privSection)
        var pad: UInt8 = 1
        while privSection.count % 8 != 0 {
            privSection.append(pad)
            pad += 1
        }

        var blob = Data("openssh-key-v1\0".utf8)
        appendSSHString("none", to: &blob)
        appendSSHString("none", to: &blob)
        appendSSHData(Data(), to: &blob)
        appendUInt32(1, to: &blob)
        appendSSHData(pubBlob, to: &blob)
        appendSSHData(privSection, to: &blob)

        let header = "-----BEGIN OPENSSH PRIVATE KEY-----"
        let footer = "-----END OPENSSH PRIVATE KEY-----"
        return "\(header)\n\(blob.base64EncodedString())\n\(footer)\n"
    }

    private func buildEncryptedMarkerPEM() -> String {
        var blob = Data("openssh-key-v1\0".utf8)
        appendSSHString("aes256-ctr", to: &blob)
        appendSSHString("bcrypt", to: &blob)
        appendSSHData(Data([0, 0, 0, 0]), to: &blob)
        appendUInt32(1, to: &blob)
        appendSSHData(Data(), to: &blob)
        appendSSHData(Data(), to: &blob)
        let header = "-----BEGIN OPENSSH PRIVATE KEY-----"
        let footer = "-----END OPENSSH PRIVATE KEY-----"
        return "\(header)\n\(blob.base64EncodedString())\n\(footer)\n"
    }

    private func appendUInt32(_ value: UInt32, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private func appendSSHString(_ value: String, to data: inout Data) {
        appendSSHData(Data(value.utf8), to: &data)
    }

    private func appendSSHData(_ value: Data, to data: inout Data) {
        appendUInt32(UInt32(value.count), to: &data)
        data.append(value)
    }
}
