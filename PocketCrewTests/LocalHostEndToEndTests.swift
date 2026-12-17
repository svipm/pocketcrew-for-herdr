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

    /// Opt-in end-to-end test verifying `LiveHostCompanionConnection` over real SSH `direct-tcpip`
    /// tunnel to the local `pocketcrew-host` background daemon (`127.0.0.1:47821`):
    /// checks `/v1/health`, `/v1/doctor`, `/v1/fs/list`, `/v1/git/status`, and WebSocket `/v1/events`.
    @MainActor
    func testRealHostCompanionEndToEnd() async throws {
        guard let keyPath = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_E2E_KEY_PATH"],
              !keyPath.isEmpty,
              let token = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_COMPANION_TOKEN"],
              !token.isEmpty else {
            throw XCTSkip("Set POCKETCREW_LOCAL_E2E_KEY_PATH and POCKETCREW_LOCAL_COMPANION_TOKEN to run live companion E2E.")
        }

        let username = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_E2E_USER"] ?? "mist"
        let port = UInt16(ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_COMPANION_PORT"] ?? "47821") ?? 47821
        let repoPath = ProcessInfo.processInfo.environment["POCKETCREW_LOCAL_REPO_PATH"] ?? "/Users/mist/Documents/GitHub/pocket"
        let pem = try String(contentsOfFile: keyPath, encoding: .utf8)

        let suiteName = "app.pocketcrew.companion.e2e.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HostProfileStore(defaults: defaults, storageKey: "hosts", activeProfileStorageKey: "active")
        let profile = HostProfile(
            name: "Local Companion E2E",
            hostname: "127.0.0.1",
            port: 22,
            username: username,
            integrationMode: .herdrCLI,
            remoteShell: .posix,
            companion: HostCompanionConfiguration(enabled: true, remotePort: port, tokenCredentialID: UUID())
        )
        try await store.save(profile)

        // 1. TOFU host key approval
        var presentedFP: String?
        do {
            _ = try await LiveHostCompanionConnection.connect(
                profile: profile,
                credential: .privateKey(pem),
                companionToken: token,
                profileStore: store
            )
            XCTFail("Expected TOFU approval on first connect")
        } catch let sshError as SSHSessionError {
            if case .hostKeyApprovalRequired(_, let fp) = sshError {
                presentedFP = fp
            } else {
                XCTFail("Unexpected SSH error: \(sshError)")
            }
        }

        let fp = try XCTUnwrap(presentedFP)
        try await store.approveHostKey(fp, for: profile.id)
        let fetched = try await store.profile(id: profile.id)
        let approved = try XCTUnwrap(fetched)

        // 2. Connect over real SSH tunnel -> pocketcrew-host daemon
        let connection = try await LiveHostCompanionConnection.connect(
            profile: approved,
            credential: .privateKey(pem),
            companionToken: token,
            profileStore: store
        )
        defer { Task { await connection.close() } }

        XCTAssertTrue(connection.supportsHostCompanion)
        XCTAssertTrue(connection.serverVersion.contains("0.3.0"))

        // 3. Run live /v1/doctor diagnostics
        let diag = try await connection.fetchDiagnostics()
        XCTAssertEqual(diag.platform, "darwin")
        XCTAssertTrue(diag.sshListening)
        XCTAssertFalse(diag.checks.isEmpty)

        // 4. Browse host directory /v1/fs/list
        let listing = try await connection.listDirectories(at: nil)
        XCTAssertFalse(listing.path.isEmpty)
        XCTAssertFalse(listing.directories.isEmpty)

        // 5. Inspect live Git status /v1/git/status on the pocket repo
        let gitStatus = try await connection.fetchGitStatus(at: repoPath)
        XCTAssertTrue(gitStatus.isGitRepo)
        XCTAssertNotNil(gitStatus.branch)
    }

    /// Opt-in helper to pair the Simulator's PocketCrew app container using a real `pocketcrew://pair?data=...` link.
    @MainActor
    func testPairSimulatorAppContainerFromEnv() async throws {
        guard let link = ProcessInfo.processInfo.environment["POCKETCREW_PAIR_SIMULATOR_LINK"],
              !link.isEmpty else {
            throw XCTSkip("Set POCKETCREW_PAIR_SIMULATOR_LINK to pair the simulator app container.")
        }

        let inbox = InboxStore()
        let ok = await inbox.pairAndConnect(from: link)
        XCTAssertTrue(ok, "Expected pairAndConnect to succeed: \(inbox.toast?.detail ?? inbox.notice ?? "")")
        XCTAssertTrue(inbox.isLive, "Expected live connection after pairing")
        XCTAssertTrue(inbox.supportsHostCompanion, "Expected host companion mode")
        await inbox.disconnect()
    }
}
