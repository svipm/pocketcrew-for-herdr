# Herdr Core & Remote Control integration

This document tracks the integration of Herdr Core and full-computer remote control in PocketCrew.

## Implemented (v0.2.0)

1. **SwiftPM SSH transport (`apple/swift-nio-ssh`)**:
   - `SSHClientSessionManager` manages a multiplexed NIOSSH connection supporting both `exec` byte streams (`SSHExecByteStream: HerdrByteStream`) and local TCP port forwarding (`direct-tcpip` via `SSHLocalPortForward`).
   - `OpenSSHPrivateKeyParser` parses unencrypted OpenSSH v1 private keys (`ssh-ed25519`, `ecdsa-sha2-nistp256/384/521`) into `NIOSSHPrivateKey`.
   - `SSHHostKeyFingerprint` computes OpenSSH-compatible unpadded `SHA256:...` fingerprints matching `ssh-keygen -lf`.
2. **Host-key TOFU verification**:
   - `HostProfileStore.evaluateHostKey(_:for:)` requires explicit approval on first connect (`HostKeyApprovalSheet`) and stops with `HostProfileError.hostKeyChanged` if a previously trusted key changes.
3. **Live Herdr Core JSON-RPC (`hc connect`)**:
   - `LiveHerdrConnection` connects `SSHExecByteStream` → `FramedHerdrLineTransport` → `HerdrJSONRPCClient` → `HerdrCoreAPI`.
   - Negotiates `hello`, lists live terminals (`terminal.list`), reads terminal snapshots (`terminal.read`), sends prompts (`terminal.send`), and supports `terminal.interrupt`.
   - Preserves reported program status words (`rawStatusWord`) without guessing from terminal text.
   - Blocked sessions require explicit user confirmation before setting `force: true`; never auto-forces.
4. **Embedded Remote Screen (SSH Tunnel / Tailscale noVNC)**:
   - `SSHClientSessionManager.startLocalPortForward` binds `127.0.0.1:0` and forwards traffic over SSH `direct-tcpip` to the host's loopback noVNC/websockify port (default `127.0.0.1:6080`), keeping VNC off external interfaces.
   - Also supports direct Tailscale HTTPS URLs (`tailscale serve`).
   - `RemoteDesktopView` embeds noVNC in `WKWebView` with a collapsible Liquid Glass HUD for virtual keyboard and shortcuts (`Esc`, `Tab`, `Ctrl+C`, `Win`, `Enter`).

## Next milestones

1. **Live event stream (`events.subscribe`)**: dedicate a second SSH `exec` channel to `hc connect` for real-time inbox status updates instead of foreground pull-to-refresh only.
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
