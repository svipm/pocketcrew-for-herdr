# PocketCrew for Herdr

当前版本：**0.2.0**。iPhone 界面为简体中文，使用原生 SwiftUI 与 iOS 27 Liquid Glass 控件。

一个面向开发者的原生 iOS 远程控制工作台，通过 **Tailscale + SSH** 直连你自己的电脑（无需账号或云端中转），把三层控制放进同一个应用里：

1. **Agent 对话收件箱（Herdr Core）**：以对话流和状态卡片查看 Codex / Claude Code / Antigravity 等会话，审批并发送回复。
2. **终端控制**：实时读取 Herdr 终端快照（`terminal.read`），支持随时刷新和显式确认的 `Ctrl+C` 中断 / `force` 强制发送。
3. **远程电脑屏幕（SSH 隧道 / Tailscale noVNC）**：一键打开电脑桌面，支持悬浮 Liquid Glass 虚拟键盘与 `Esc` / `Tab` / `Ctrl+C` / `Win` / `Enter` 快捷键，用于查看前端预览、处理弹窗或接管鼠标。

## Product choices

- Herdr: keep the agent inbox and direct-to-host model at the center.
- Alma: make the common path readable as a conversation instead of making the terminal the only view.
- Moshi: treat mobile as an active surface for short replies and attention, with a clear path back to terminal output.
- Paseo: keep sessions and workspaces organized so the app can grow beyond a single terminal.
- Full-computer escape hatch: embed a noVNC screen viewer over the same SSH tunnel (or Tailscale HTTPS) so GUI tasks and browser previews never require switching apps.

## Current state (v0.2.0)

- **实时 SSH + Herdr Core 连接**：集成官方 SwiftPM 库 `apple/swift-nio-ssh`，支持密码和未加密 OpenSSH 私钥（Ed25519 / ECDSA P-256/384/521），凭据保存在 iOS Keychain。
- **SSH 主机指纹安全验证（TOFU）**：首次连接弹出 `SHA256:...` 指纹供人工核对并显式信任；若后续主机密钥发生变化将立即阻断连接。
- **Herdr 实时会话与消息**：通过 SSH `exec` 运行 `hc connect`，完成 `hello` 协商、拉取 `terminal.list`、读取 `terminal.read`、发送 `terminal.send`（对阻塞会话要求二次确认 `force`）以及 `terminal.interrupt`。
- **内嵌远程电脑屏幕**：支持通过同一条 SSH 连接建立本地回环端口转发（`127.0.0.1:<随机端口>` → 电脑 `127.0.0.1:6080`）在 `WKWebView` 内打开 noVNC，也支持 `tailscale serve` 暴露的 HTTPS 地址。
- **保留本机预览模式**：未连接电脑时仍可浏览演示会话，连接与预览随时可切换。

Windows 宿主机准备（Herdr Core + OpenSSH + Tailscale + VNC/noVNC）详见 [Windows host setup](docs/WINDOWS_HOST.md)；协议集成进展详见 [Herdr Core integration](docs/HERDR_CORE_INTEGRATION.md)。

## Open in Xcode

This project uses XcodeGen to keep the project definition readable. On a Mac with Xcode installed:

    brew install xcodegen
    xcodegen generate
    open PocketCrew.xcodeproj

The deployment target is iOS 27. SwiftPM resolves `apple/swift-nio-ssh` and `apple/swift-nio`. An XcodeGen-generated `.xcodeproj` is intentionally ignored; generate it locally or in CI.

GitHub Actions uses the `xcode-27` runner with Xcode 27.2 and the iOS 27.2 SDK to run unit tests and archive an unsigned arm64 IPA (`PocketCrew-iOS27-unsigned-IPA`). Sign the IPA with an Apple certificate and provisioning profile before installing on a physical iPhone.

## Privacy direction

- Connects directly to the user's computer over Tailscale / private SSH; no account or hosted relay is required.
- SSH host keys are verified via TOFU fingerprint approval and blocked on mismatch; never accept-anything.
- SSH passwords, private keys, and optional VNC passwords are stored in the iOS Keychain (`WhenUnlockedThisDeviceOnly`), never in `UserDefaults`.

## License

MIT. See LICENSE.
