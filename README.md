# PocketCrew for Herdr

当前版本：**0.2.0**。iPhone 界面为简体中文，使用原生 SwiftUI 与 iOS 27 Liquid Glass 控件。

一个面向开发者的原生 iOS 远程控制工作台，通过 **局域网或 Tailscale 上的 SSH** 直连你自己的电脑（无需账号或云端中转），以 Herdr CLI Agent 会话为主、远程桌面接管为辅：

1. **Agent 对话收件箱（Herdr CLI）**：通过同一 SSH 用户账户读取 Herdr 正在运行的 Codex / Claude Code / Antigravity Agent，查看状态、终端输出并发送回复；同时保留 Herdr Core 兼容模式。
2. **终端控制**：实时读取 Herdr 终端快照（`terminal.read`），支持随时刷新和显式确认的 `Ctrl+C` 中断 / `force` 强制发送。
3. **远程电脑屏幕（SSH 隧道 / Tailscale noVNC）**：Agent 会话是主界面，远程桌面作为需要时的接管工具；点按单击、长按右键、拖动滚动、双指捏合缩放。键盘按钮呼出 iOS 原生键盘并把已提交的文字发送到远端当前焦点，另有 `Esc` / `Tab` / `↑↓←→` / `Ctrl+C` / `Win` / `Enter` 快捷键。工具按钮使用 Liquid Glass。

## Product choices

- Herdr: keep the agent inbox and direct-to-host model at the center.
- Alma: make the common path readable as a conversation instead of making the terminal the only view.
- Moshi: treat mobile as an active surface for short replies and attention, with a clear path back to terminal output.
- Paseo: keep sessions and workspaces organized so the app can grow beyond a single terminal.
- Full-computer escape hatch: embed a noVNC screen viewer over the same SSH tunnel (or Tailscale HTTPS) so GUI tasks and browser previews never require switching apps.

## Current state (v0.2.0)

- **局域网 / Tailscale SSH**：集成官方 SwiftPM 库 `apple/swift-nio-ssh`，支持密码和未加密 OpenSSH 私钥（Ed25519 / ECDSA P-256/384/521），凭据保存在 iOS Keychain。
- **SSH 主机指纹安全验证（TOFU）**：首次连接弹出 `SHA256:...` 指纹供人工核对并显式信任；若后续主机密钥发生变化将立即阻断连接。
- **Herdr Agent 主流程**：新配置默认使用 Herdr CLI，解析 Herdr 0.9.x `herdr api snapshot`（`result.snapshot` 包装与直出格式均兼容），支持按工作区筛选、在手机上直接新建并启动 Codex / Claude Code / Antigravity 等 Agent（`tab create` / `workspace create` + `agent start`）、重命名与电脑端聚焦，通过 `herdr agent read/prompt/send-keys` 查看实时终端输出、回复 Agent、处理阻塞审批（支持发送 `Enter / y / n / ↑ / ↓ / Tab / Esc / Ctrl+C`）；支持前台定时刷新与断线自动重连，应用进入后台时暂停轮询。旧配置保留 Herdr Core `hc connect` 模式。
- **内嵌远程电脑屏幕**：支持通过同一条 SSH 连接建立本地回环端口转发（`127.0.0.1:<随机端口>` → 电脑 `127.0.0.1:6080`）在 `WKWebView` 内打开 noVNC，也支持 `tailscale serve` 暴露的 HTTPS 地址；原生触摸层支持点按单击、双击左键、长按右键（带触觉反馈）、左键拖拽模式、自然方向滚动、双指捏合缩放与一键复位；原生键盘代理支持中文输入法提交、空文本退格键透传、iPhone 剪贴板一键输入，以及 `Ctrl / Alt / Shift` 组合修饰键与 `Esc / Tab / Ctrl+C / Ctrl+V / Win / Enter / 方向键`。
- **电脑配置管理**：支持新增、编辑（保留或更新 Keychain 凭据）、重置主机指纹与一键重连。
- **扫码 / 粘贴一键配对**：支持相机扫描电脑端配对二维码、剪贴板一键粘贴配对码以及 `pocketcrew://pair?data=...` 深度链接一键导入 SSH 凭据、主机指纹与远程屏幕配置并立即连接。
- **仅显示真实会话**：移除内置示例/预览数据，打开即自动连接上次配对的电脑，实时展示电脑 Herdr 中真实运行的 Agent 与工作区。

Windows 宿主机准备（Herdr CLI + OpenSSH + Tailscale + VNC/noVNC）详见 [Windows host setup](docs/WINDOWS_HOST.md)；协议集成进展详见 [Herdr integration](docs/HERDR_CORE_INTEGRATION.md)。

## Open in Xcode

This project uses XcodeGen to keep the project definition readable. On a Mac with Xcode installed:

    brew install xcodegen
    xcodegen generate
    open PocketCrew.xcodeproj

The deployment target is iOS 27. SwiftPM resolves `apple/swift-nio-ssh` and `apple/swift-nio`. An XcodeGen-generated `.xcodeproj` is intentionally ignored; generate it locally or in CI.

GitHub Actions uses the `xcode-27` runner with Xcode 27.2 and the iOS 27.2 SDK to run unit tests and archive an unsigned arm64 IPA (`PocketCrew-iOS27-unsigned-IPA`). Sign the IPA with an Apple certificate and provisioning profile before installing on a physical iPhone.

## Privacy direction

- Connects directly to the user's computer over LAN or Tailscale SSH; no account or hosted relay is required.
- SSH host keys are verified via TOFU fingerprint approval and blocked on mismatch; never accept-anything.
- SSH passwords, private keys, and optional VNC passwords are stored in the iOS Keychain (`WhenUnlockedThisDeviceOnly`), never in `UserDefaults`.

## License

MIT. See LICENSE.
