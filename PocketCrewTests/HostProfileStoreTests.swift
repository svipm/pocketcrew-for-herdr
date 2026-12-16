import XCTest
@testable import PocketCrew

final class HostProfileStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "app.pocketcrew.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testHostKeyTrustFlowRequiresApprovalAndRejectsChangedKey() async throws {
        let store = HostProfileStore(defaults: defaults, storageKey: "hosts", activeProfileStorageKey: "active")
        let profile = HostProfile(
            name: "开发电脑",
            hostname: "100.94.64.8",
            port: 22,
            username: "tester",
            remoteScreen: RemoteScreenConfiguration(mode: .sshTunnelNoVNC, remoteHost: "127.0.0.1", remotePort: 6080)
        )
        try await store.save(profile)

        let initial = try await store.evaluateHostKey("SHA256:abc", for: profile.id)
        XCTAssertEqual(initial, .needsApproval(fingerprint: "SHA256:abc"))

        try await store.approveHostKey("SHA256:abc", for: profile.id)
        let trusted = try await store.evaluateHostKey("SHA256:abc", for: profile.id)
        XCTAssertEqual(trusted, .trusted)

        do {
            _ = try await store.evaluateHostKey("SHA256:different", for: profile.id)
            XCTFail("Changed host key must throw.")
        } catch {
            XCTAssertEqual(
                error as? HostProfileError,
                .hostKeyChanged(expected: "SHA256:abc", received: "SHA256:different")
            )
        }
    }

    func testDecodesLegacyProfileWithoutHerdrCommandOrRemoteScreen() throws {
        let legacyJSON = Data("""
        {
          "id": "11111111-2222-3333-4444-555555555555",
          "name": "旧配置",
          "hostname": "100.64.0.1",
          "port": 22,
          "username": "alice",
          "credentialID": "66666666-7777-8888-9999-AAAAAAAAAAAA"
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(HostProfile.self, from: legacyJSON)
        XCTAssertEqual(decoded.effectiveHerdrCommand, "hc connect")
        XCTAssertEqual(decoded.integrationMode, .herdrCore)
        XCTAssertEqual(decoded.remoteScreen.mode, .disabled)
    }

    func testNewProfilesDefaultToHerdrCLI() {
        let profile = HostProfile(name: "Herdr 主机", hostname: "workstation.local", username: "alice")
        XCTAssertEqual(profile.integrationMode, .herdrCLI)
        XCTAssertEqual(profile.remoteShell, .posix)
        XCTAssertEqual(profile.effectiveHerdrCommand, "herdr")
    }

    func testDirectRemoteScreenRequiresHTTPSAndAHost() throws {
        let secure = RemoteScreenConfiguration(
            mode: .directURL,
            directURLString: "https://workstation.example.ts.net/vnc.html?autoconnect=0&token=keep"
        )
        XCTAssertTrue(secure.isEnabled)
        XCTAssertNoThrow(try secure.validate())
        let normalizedComponents = URLComponents(url: try XCTUnwrap(secure.normalizedDirectURL), resolvingAgainstBaseURL: false)
        XCTAssertEqual(normalizedComponents?.queryItems?.first(where: { $0.name == "autoconnect" })?.value, "1")
        XCTAssertEqual(normalizedComponents?.queryItems?.first(where: { $0.name == "resize" })?.value, "scale")
        XCTAssertEqual(normalizedComponents?.queryItems?.first(where: { $0.name == "token" })?.value, "keep")

        let insecure = RemoteScreenConfiguration(
            mode: .directURL,
            directURLString: "http://workstation.example.ts.net/vnc.html"
        )
        XCTAssertFalse(insecure.isEnabled)
        XCTAssertThrowsError(try insecure.validate())

        let missingHost = RemoteScreenConfiguration(
            mode: .directURL,
            directURLString: "https:///vnc.html"
        )
        XCTAssertFalse(missingHost.isEnabled)
        XCTAssertThrowsError(try missingHost.validate())
    }
}
