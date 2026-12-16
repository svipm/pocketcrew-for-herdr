# Herdr Agent & Remote Control integration

This document tracks the integration of Herdr CLI, Herdr Core compatibility, and full-computer remote control in PocketCrew.

## Implemented (v0.2.0)

1. **局域网 / Tailscale SSH transport (`apple/swift-nio-ssh`)**:
   - `SSHClientSessionManager` manages a multiplexed NIOSSH connection supporting both `exec` byte streams (`SSHExecByteStream: HerdrByteStream`) and local TCP port forwarding (`direct-tcpip` via `SSHLocalPortForward`).
   - `OpenSSHPrivateKeyParser` parses unencrypted OpenSSH v1 private keys (`ssh-ed25519`, `ecdsa-sha2-nistp256/384/521`) into `NIOSSHPrivateKey`.
   - `SSHHostKeyFingerprint` computes OpenSSH-compatible unpadded `SHA256:...` fingerprints matching `ssh-keygen -lf`.
2. **Host-key TOFU verification**:
   - `HostProfileStore.evaluateHostKey(_:for:)` requires explicit approval on first connect (`HostKeyApprovalSheet`) and stops with `HostProfileError.hostKeyChanged` if a previously trusted key changes.
3. **Herdr CLI Agent inbox (default for new computers)**:
   - `LiveHerdrCLIConnection` reuses the authenticated SSH session to call `herdr api snapshot`, `herdr agent read`, `herdr agent prompt`, and `herdr agent send-keys`. It maps Herdr `pane_id` values to mobile session targets and preserves the reported `idle / working / blocked / done / unknown` state.
   - The foreground inbox refreshes every 10 seconds and stops polling in the background. Prompts are passed as individually quoted shell arguments for POSIX and Windows PowerShell; the configured SSH user must be the account running Herdr.
   - Herdr refuses prompts to agents already waiting for approval; PocketCrew reports that state and does not attempt a force send.
4. **Herdr Core JSON-RPC compatibility (`hc connect`)**:
   - Existing profiles decoded before the CLI adapter keep their Core backend. `LiveHerdrConnection` connects `SSHExecByteStream` → `FramedHerdrLineTransport` → `HerdrJSONRPCClient` → `HerdrCoreAPI`.
   - Negotiates `hello`, lists terminals (`terminal.list`), reads output (`terminal.read`), sends prompts (`terminal.send`), and interrupts (`terminal.interrupt`). Blocked Core sessions require explicit confirmation before `force: true`.
5. **Embedded Remote Screen (SSH Tunnel / Tailscale noVNC)**:
   - `SSHClientSessionManager.startLocalPortForward` binds `127.0.0.1:0` and forwards traffic over SSH `direct-tcpip` to the host's loopback noVNC/websockify port (default `127.0.0.1:6080`), keeping VNC off external interfaces.
   - Also supports direct Tailscale HTTPS URLs (`tailscale serve`).
   - Herdr CLI's live agent inbox and reply flow are the primary mobile workflow; the noVNC desktop is a secondary, on-demand takeover tool. `RemoteDesktopView` embeds noVNC in `WKWebView` with a Liquid Glass control bar. Tap sends a left click, a 0.5-second hold sends a right click, dragging sends remote wheel input, and a two-finger pinch zooms the local canvas; dragging while zoomed pans the canvas.
   - The keyboard button brings up the native iOS keyboard. Committed text and Chinese IME input are sent as VNC keysyms to the remote desktop's focused app. The control bar also sends `Esc`, `Tab`, the four arrows, `Ctrl+C`, `Win`, `Enter`, and backspace directly through the noVNC RFB client.

## Next milestones

1. **Live event stream (`events.subscribe`)**: add a persistent Herdr CLI socket bridge for real-time inbox updates instead of the current 10-second snapshot refresh.
2. **Interactive framed terminal (`terminal.attach`)**: implement the framed attach protocol with terminal emulator rendering, resize, focus, detach, and reconnect.
3. **Host-side notifications & file transfer**: SFTP file transfer over the existing SSH session, clipboard sync, and optional host-side push design.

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
