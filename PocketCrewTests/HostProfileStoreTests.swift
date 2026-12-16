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
        XCTAssertEqual(decoded.remoteScreen.mode, .disabled)
    }
}
