import XCTest
@testable import PocketCrew

/// Opt-in end-to-end test against the local macOS host (`127.0.0.1:22`), verifying
/// real NIOSSH authentication, host-key TOFU approval, `LiveHerdrCLIConnection`
/// (`api snapshot`, `agent read`), and SSH `direct-tcpip` port forwarding to local noVNC (`127.0.0.1:6080`).
///
/// Only runs when `POCKETCREW_LOCAL_E2E_KEY_PATH` is provided via environment variables so
/// regular CI and offline test runs remain hermetic.
final class LocalHostEndToEndTests: XCTestCase {
    @MainActor
    func testRealSSHHerdrCLIAndNoVNCTunnelEndToEnd() async throws {
        guard let keyPath = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_E2E_KEY_PATH"],
              !keyPath.isEmpty else {
            throw XCTSkip("Set POCKETCREW_LOCAL_E2E_KEY_PATH to run local SSH/Herdr/noVNC end-to-end verification.")
        }

        let username = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_E2E_USER"] ?? "mist"
        let herdrPath = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_E2E_HERDR"] ?? "herdr"
        let pem = try String(contentsOfFile: keyPath, encoding: .utf8)

        let suiteName = "app.pocketcrew.e2e.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HostProfileStore(defaults: defaults, storageKey: "hosts", activeProfileStorageKey: "active")
        let profile = HostProfile(
            name: "Local Mac E2E",
            hostname: "127.0.0.1",
            port: 22,
            username: username,
            integrationMode: .herdrCLI,
            remoteShell: .posix,
            herdrCommand: herdrPath,
            remoteScreen: RemoteScreenConfiguration(
                mode: .sshTunnelNoVNC,
                remoteHost: "127.0.0.1",
                remotePort: 6080,
                path: "/vnc.html"
            )
        )
        try await store.save(profile)

        // 1. First connect must require explicit TOFU host-key approval.
        var presentedFingerprint: String?
        do {
            _ = try await LiveHerdrCLIConnection.connect(
                profile: profile,
                credential: .privateKey(pem),
                profileStore: store
            )
            XCTFail("Expected first SSH connect to require host-key approval.")
        } catch let sshError as SSHSessionError {
            guard case .hostKeyApprovalRequired(_, let fp) = sshError else {
                XCTFail("Unexpected SSHSessionError: \(sshError)")
                return
            }
            XCTAssertTrue(fp.hasPrefix("SHA256:"), "Unexpected fingerprint format: \(fp)")
            presentedFingerprint = fp
        }

        let approvedFingerprint = try XCTUnwrap(presentedFingerprint)
        try await store.approveHostKey(approvedFingerprint, for: profile.id)
        let fetchedProfile = try await store.profile(id: profile.id)
        let approvedProfile = try XCTUnwrap(fetchedProfile)

        // 2. Second connect succeeds over real NIOSSH and decodes real Herdr 0.9.5 snapshot.
        let connection = try await LiveHerdrCLIConnection.connect(
            profile: approvedProfile,
            credential: .privateKey(pem),
            profileStore: store
        )
        defer {
            Task { await connection.close() }
        }

        XCTAssertFalse(connection.serverVersion.isEmpty)
        let list = try await connection.listTerminals(includeFinished: false)
        XCTAssertFalse(list.terminals.isEmpty, "Expected at least one live Herdr agent on this Mac.")
        XCTAssertFalse(connection.knownWorkspaces.isEmpty, "Expected Herdr workspaces to be decoded.")

        // 3. Read live terminal output from the first agent over SSH.
        let firstAddress = try XCTUnwrap(list.terminals.first?.address)
        let readResult = try await connection.readTerminal(firstAddress, historyLines: 30)
        XCTAssertFalse(readResult.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // 4. Open SSH direct-tcpip tunnel to local noVNC (127.0.0.1:6080) and fetch /vnc.html through the tunnel!
        let screen = try await connection.openRemoteScreen(vncPassword: nil)
        defer {
            Task { await screen.close() }
        }
        XCTAssertTrue(screen.isTunneled)

        let (htmlData, response) = try await URLSession.shared.data(from: screen.url)
        let httpResponse = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(httpResponse.statusCode, 200)
        let html = try XCTUnwrap(String(data: htmlData, encoding: .utf8))
        XCTAssertTrue(html.contains("noVNC_screen"))

        // 5. Verify WebSocket handshake through the SSH direct-tcpip tunnel receives real VNC RFB banner!
        var wsComponents = URLComponents(url: screen.url, resolvingAgainstBaseURL: false)!
        wsComponents.scheme = "ws"
        wsComponents.path = "/websockify"
        wsComponents.query = nil
        let wsURL = try XCTUnwrap(wsComponents.url)
        let wsTask = URLSession.shared.webSocketTask(with: wsURL)
        wsTask.resume()
        let firstMessage = try await wsTask.receive()
        wsTask.cancel(with: .normalClosure, reason: nil)
        switch firstMessage {
        case .data(let data):
            let banner = String(data: data, encoding: .utf8) ?? ""
            XCTAssertTrue(banner.hasPrefix("RFB "), "Expected RFB banner over SSH tunnel, got: \(banner)")
        case .string(let text):
            XCTAssertTrue(text.hasPrefix("RFB "), "Expected RFB banner over SSH tunnel, got: \(text)")
        @unknown default:
            XCTFail("Unexpected WebSocket message case")
        }
    }
}
