import XCTest
@testable import PocketCrew

final class PairingPayloadTests: XCTestCase {
    func testEncodesAndDecodesDeepLinkWithPasswordAndHostFingerprint() throws {
        let original = PairingPayload(
            name: "开发 Mac",
            host: "192.168.113.98",
            port: 22,
            username: "mist",
            password: "secret-password",
            hostKeyFingerprint: "SHA256:JAj7sUjXJ4i6ALAXBLxDxKPQ/gYPeAz98MW7dKltwo0",
            mode: "cli",
            shell: "posix",
            herdrCommand: "herdr",
            screenMode: "tunnel",
            screenHost: "127.0.0.1",
            screenPort: 6080,
            screenPath: "/vnc.html",
            vncPassword: "vnc-secret"
        )

        let link = try original.encodeDeepLink()
        XCTAssertTrue(link.hasPrefix("pocketcrew://pair?data="))

        let parsed = try PairingPayload.parse(link)
        XCTAssertEqual(parsed, original)

        let resolved = try parsed.resolve()
        XCTAssertEqual(resolved.profile.name, "开发 Mac")
        XCTAssertEqual(resolved.profile.hostname, "192.168.113.98")
        XCTAssertEqual(resolved.profile.port, 22)
        XCTAssertEqual(resolved.profile.username, "mist")
        XCTAssertEqual(resolved.profile.trustedHostKeyFingerprint, "SHA256:JAj7sUjXJ4i6ALAXBLxDxKPQ/gYPeAz98MW7dKltwo0")
        XCTAssertEqual(resolved.profile.integrationMode, .herdrCLI)
        XCTAssertEqual(resolved.profile.remoteShell, .posix)
        XCTAssertEqual(resolved.profile.remoteScreen.mode, .sshTunnelNoVNC)
        XCTAssertEqual(resolved.profile.remoteScreen.remotePort, 6080)
        XCTAssertEqual(resolved.vncPassword, "vnc-secret")
        XCTAssertNotNil(resolved.profile.remoteScreen.passwordCredentialID)
        if case .password(let pw) = resolved.sshCredential {
            XCTAssertEqual(pw, "secret-password")
        } else {
            XCTFail("Expected password credential")
        }
    }

    func testParsesRawJSONAndSurroundingTextWithDeepLink() throws {
        let json = """
        {"v":1,"name":"Windows PC","host":"100.88.1.2","port":22,"user":"alice","pw":"pass","mode":"cli","shell":"powershell","screen":"disabled"}
        """
        let fromJSON = try PairingPayload.parse(json)
        let resolved = try fromJSON.resolve()
        XCTAssertEqual(resolved.profile.remoteShell, .powerShell)
        XCTAssertEqual(resolved.profile.remoteScreen.mode, .disabled)
        XCTAssertNil(resolved.profile.trustedHostKeyFingerprint)

        let link = try fromJSON.encodeDeepLink()
        let wrapped = "复制后在 PocketCrew 点粘贴即可配对：\n\(link)\n"
        let fromWrapped = try PairingPayload.parse(wrapped)
        XCTAssertEqual(fromWrapped.host, "100.88.1.2")
    }

    func testRejectsMissingCredentialOrEmptyInput() {
        XCTAssertThrowsError(try PairingPayload.parse("   ")) { error in
            XCTAssertEqual(error as? PairingPayloadError, .emptyInput)
        }
        let noCred = PairingPayload(host: "192.168.1.5", username: "mist")
        XCTAssertThrowsError(try noCred.resolve()) { error in
            XCTAssertEqual(error as? PairingPayloadError, .invalidCredential)
        }
    }

    func testParsesV2CompanionPayload() throws {
        let json = """
        {"v":2,"name":"Mac Studio","host":"100.64.0.10","port":22,"user":"mist","pw":"pass123","mode":"cli","shell":"posix","screen":"tunnel","dport":47821,"dtoken":"companion-secret-token"}
        """
        let parsed = try PairingPayload.parse(json)
        XCTAssertEqual(parsed.version, 2)
        XCTAssertEqual(parsed.companionPort, 47821)
        XCTAssertEqual(parsed.companionToken, "companion-secret-token")

        let resolved = try parsed.resolve()
        XCTAssertTrue(resolved.profile.companion.enabled)
        XCTAssertEqual(resolved.profile.companion.remotePort, 47821)
        XCTAssertNotNil(resolved.profile.companion.tokenCredentialID)
        XCTAssertEqual(resolved.companionToken, "companion-secret-token")
    }
}
