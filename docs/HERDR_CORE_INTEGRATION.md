# Herdr Agent & Remote Control integration

This document tracks the integration of Herdr CLI, Herdr Core compatibility, and full-computer remote control in PocketCrew.

## Implemented (v0.3.0)

1. **局域网 / Tailscale SSH transport (`apple/swift-nio-ssh`)**:
   - `SSHClientSessionManager` manages a multiplexed NIOSSH connection supporting both `exec` byte streams (`SSHExecByteStream: HerdrByteStream`) and local TCP port forwarding (`direct-tcpip` via `SSHLocalPortForward`).
   - `OpenSSHPrivateKeyParser` parses unencrypted OpenSSH v1 private keys (`ssh-ed25519`, `ecdsa-sha2-nistp256/384/521`) into `NIOSSHPrivateKey`.
   - `SSHHostKeyFingerprint` computes OpenSSH-compatible unpadded `SHA256:...` fingerprints matching `ssh-keygen -lf`.
2. **Host-key TOFU verification**:
   - `HostProfileStore.evaluateHostKey(_:for:)` requires explicit approval on first connect (`HostKeyApprovalSheet`) and stops with `HostProfileError.hostKeyChanged` if a previously trusted key changes.
3. **Herdr CLI Agent inbox (default for new computers)**:
   - `LiveHerdrCLIConnection` reuses the authenticated SSH session to call `herdr api snapshot`, `herdr agent read`, `herdr agent prompt`, `herdr agent send-keys`, `herdr agent focus`, `herdr agent rename`, and `herdr tab create` / `herdr workspace create` + `herdr agent start`. It decodes Herdr 0.9.5's `{"result":{"type":"session_snapshot","snapshot":{...}}}` envelope (as well as direct snapshot payloads), enriches agents with workspace labels, maps `pane_id` values to mobile session targets, and preserves the reported `idle / working / blocked / done / unknown` state.
   - `InboxView` exposes workspace filter chips when multiple Herdr workspaces exist and a `+` Liquid Glass button (`LaunchAgentSheet`) to start a new Codex, Claude Code, Antigravity, Gemini CLI, OpenCode, Cursor, Amp, or Grok agent directly from iPhone with an optional working directory and initial prompt.
   - `SessionDetailView` displays an inline live terminal output card (auto-refreshed every 5 seconds while active), interactive key controls (`Enter`, `y`, `n`, `↑`, `↓`, `Tab`, `Esc`, `Ctrl+C`) so blocked approval prompts can be resolved directly from iPhone, and a toolbar menu for focusing, renaming, refreshing, or interrupting the agent.
   - `InboxStore` polls every 10 seconds in the foreground (silently reporting sync warnings in the bottom dock instead of interrupting with modal alerts), pauses in the background, and automatically re-establishes dropped SSH sessions when returning to the foreground.
   - Prompts and key arguments are passed as individually quoted shell arguments for POSIX and Windows PowerShell; the configured SSH user must be the account running Herdr.
   - Herdr refuses prompts to agents already waiting for approval; PocketCrew reports that state and surfaces the interactive key bar instead of attempting a force send.
4. **Herdr Core JSON-RPC compatibility (`hc connect`)**:
   - Existing profiles decoded before the CLI adapter keep their Core backend. `LiveHerdrConnection` connects `SSHExecByteStream` → `FramedHerdrLineTransport` → `HerdrJSONRPCClient` → `HerdrCoreAPI`.
   - Negotiates `hello`, lists terminals (`terminal.list`), reads output (`terminal.read`), sends prompts (`terminal.send`), and interrupts (`terminal.interrupt`). Blocked Core sessions require explicit confirmation before `force: true`.
5. **Embedded Remote Screen (SSH Tunnel / Tailscale noVNC)**:
   - `SSHClientSessionManager.startLocalPortForward` binds `127.0.0.1:0` and forwards traffic over SSH `direct-tcpip` to the host's loopback noVNC/websockify port (default `127.0.0.1:6080`), keeping VNC off external interfaces.
   - Also supports direct Tailscale HTTPS URLs (`tailscale serve`).
   - Herdr CLI's live agent inbox and reply flow are the primary mobile workflow; the noVNC desktop is a secondary, on-demand takeover tool. `RemoteDesktopView` embeds noVNC in `WKWebView` with a Liquid Glass control bar. Tap sends a left click, double-tap sends a double click, a 0.5-second hold sends a right click with haptic feedback, dragging sends remote wheel input (or left-button drag when drag mode is toggled on), and a two-finger pinch zooms the local canvas (with a one-tap zoom reset badge in the top bar); dragging while zoomed pans the canvas.
   - The keyboard button brings up the native iOS keyboard (`BackspaceAwareTextField`). Committed text and Chinese IME input are sent as VNC keysyms to the remote desktop's focused app, and pressing Backspace on an empty input reliably forwards Backspace to the remote host. The control bar also provides one-tap iOS clipboard typing, latched `Ctrl` / `Alt` / `Shift` modifiers, and `Esc`, `Tab`, `Ctrl+C`, `Ctrl+V`, `Win`, `Enter`, and arrow shortcuts directly through the noVNC RFB client.
6. **PocketCrew Host companion (macOS & Windows)**:
   - The Node.js 20+ daemon in `host/` exposes the authenticated snapshot, Agent, Git, clipboard, doctor, and WebSocket event APIs on loopback. `scripts/setup-host-macos.sh` installs a LaunchAgent; `scripts/setup-host-windows.ps1` registers a Windows login task. Both scripts initialize the host, run diagnostics, and print a pairing QR code.
   - File browsing and download stay inside configured workspace roots: `GET /v1/fs/list?includeFiles=1` lists directories and files, `GET /v1/fs/read` returns a bounded text preview, and `GET /v1/fs/download` streams an allowed file for download. Parent traversal and symlink escapes are rejected.
   - The host test suite runs with Node.js 22 on both Ubuntu and Windows in `.github/workflows/ios.yml`; the same workflow keeps Xcode 27.2 XCTest and unsigned IPA packaging.

## Parallel v0.3.1 host capabilities

These host API capabilities are being documented against their delivery contract while implementation proceeds:

1. **Bidirectional file transfer**: in addition to listing, preview, and download, the phone uploads files or photos using `POST /v1/fs/upload?dir=<dir>&name=<filename>&overwrite=<0|1>`. Uploads are limited to 25 MB and destination paths must remain inside configured workspace roots. An existing destination returns `409` unless `overwrite=1`.
2. **Agent approval and completion notifications**: `GET /v1/notifications/config` reads configuration, `POST /v1/notifications/config` updates it, and `POST /v1/notifications/test` sends a test. Providers are Webhook, Bark, and ntfy. Events are `needs_approval`, `completed`, and `error`, with per-event cooldown debouncing. This works without Apple certificates.
3. **Tag release automation**: push `v0.3.1` with `git tag v0.3.1 && git push origin v0.3.1` to produce an unsigned IPA and macOS/Windows host packages.

## Next milestones

1. **Live event stream (`events.subscribe`)**: add a persistent Herdr CLI socket bridge for real-time inbox updates instead of the current 10-second snapshot refresh.
2. **Interactive framed terminal (`terminal.attach`)**: implement the framed attach protocol with terminal emulator rendering, resize, focus, detach, and reconnect.
3. **Larger or resumable transfer**: consider transfer options for files beyond the current 25 MB upload limit.

## Connection and privacy constraints

- Connect directly over SSH (e.g. inside a private Tailscale tailnet); public SSH exposure is never required.
- Never accept an SSH host key silently or use an accept-anything validator.
- Keep SSH credentials, private keys, and optional VNC passwords in Keychain (`WhenUnlockedThisDeviceOnly`). Do not log prompts, terminal data, or credentials.
- Keep network transport, JSON-RPC, Herdr data models, and SwiftUI presentation in separate modules.
- Treat Agent status as reported data; preserve the Core's reported status word.

## Public protocol references

- [herdr-core API and connection modes](https://github.com/herdrdev/herdr-core/blob/master/schema/README.md)
- [Herdr Core OpenRPC schema](https://github.com/herdrdev/herdr-core/tree/master/schema)
- [Community Herdr Mobile](https://github.com/XicuM/herdr-mobile)
- [Heeler](https://github.com/ZingerLittleBee/Heeler)
- [Moshpit](https://github.com/Cluas/moshpit)
