# PocketCrew for Herdr

当前版本：**0.3.0**。面向开发者的**电脑端后台伴侣 + 原生 iOS 工作台**双端方案：支持 **macOS 与 Windows** 电脑后台常驻，iPhone 端采用原生 SwiftUI `TabView` 架构、深浅色自适应主题与 iOS 27 Liquid Glass 控件，通过局域网或 Tailscale SSH 加密直连（无需账号或云端中转）。电脑端后台伴侣是 `host/` 下的跨平台 Node.js 守护进程（Node.js 20 及以上），默认只监听 `127.0.0.1:47821`，手机通过已验证的 SSH 隧道访问。

## 双端能力一览

### 1. 电脑端后台伴侣（`host/`，macOS & Windows 跨平台）
零第三方依赖的 Node.js (>=20) 后台守护进程，默认仅监听本机回环 `127.0.0.1:47821`，由手机通过已验证的 SSH 隧道加密访问。`scripts/setup-host-macos.sh` 和 `scripts/setup-host-windows.ps1` 会依次完成初始化、后台自启服务注册、环境自检和配对二维码输出：
- **一键初始化与终端出码**：`pocketcrew-host pair` 自动生成/配置 Ed25519 配对密钥与加密伴侣令牌，并在终端直接打印可扫描二维码（支持 macOS Terminal / iTerm / Windows Terminal / PowerShell）与 `pocketcrew://pair?data=...` 深度链接。
- **毫秒级实时事件流（WebSocket `/v1/events`）**：本地监听 Herdr 状态与活跃面板 ANSI 输出变化并实时推送到手机，彻底告别高频轮询；同时兼容无伴侣时的直接 SSH + Herdr CLI 回退模式。
- **宿主机开发能力**：
  - 受允许根目录边界保护的文件浏览与传输：`GET /v1/fs/list?includeFiles=1` 列出目录和文件，`GET /v1/fs/read` 返回文本预览，`GET /v1/fs/download` 下载文件；手机新建 Agent 时可直接点选电脑目录；
  - 双向文件传输（并行落地）：手机可通过 `POST /v1/fs/upload?dir=<dir>&name=<filename>&overwrite=<0|1>` 上传文件或照片，单个文件上限 25 MB；路径限制在配置的 workspace 根目录内，目标文件已存在且未允许覆盖时返回 `409`；
  - Agent 通知（并行落地）：`GET/POST /v1/notifications/config` 配置 Webhook、Bark 或 ntfy，`POST /v1/notifications/test` 发送测试通知；支持 `needs_approval`、`completed`、`error` 事件和按事件冷却防抖，无需 Apple 证书；
  - Git 状态与 Unified Diff 查看（`/v1/git/status`）；
  - 双向剪贴板同步（`/v1/clipboard`）；
  - 一键环境自检（`pocketcrew-host doctor` / `/v1/doctor`）；
  - 后台自启服务管理（macOS LaunchAgent / Windows 登录计划任务）。

### 2. 原生 iOS 工作台（`PocketCrew/`）
- **标准三标签导航**：`会话`（待处理角标 + 电脑快速切换 + 左滑中断/关闭 + 右滑电脑聚焦）、`电脑`（当前电脑状态 + 宿主机环境自检 + 双向剪贴板 + 一键配对与电脑列表）、`设置`（跟随系统/浅色/深色外观、终端字号滑块与实时预览、触觉反馈、Face ID / 密码应用锁、快捷指令管理）。
- **实时 ANSI 终端 + 对话 + 代码改动**：会话详情页清晰分段切换「实时终端」（完整 ANSI 彩色转义渲染、自动贴底滚动、审批交互按键栏）、「对话记录」与「代码改动」（Git 分支、变更文件与着色 Diff）；发消息失败自动保留草稿、支持自定义快捷指令与轻量 Toast 提示。
- **内嵌远程桌面（直触 / 虚拟触控板双模式）**：复用 SSH 隧道或 Tailscale HTTPS 加载 noVNC，支持**虚拟触控板指针模式**（划动控鼠标指针、轻点左键、双指右键/滚动）与直触模式随时切换、可折叠悬浮工具栏、原生 iOS 键盘与组合快捷键。

### v0.3.0 能力矩阵

| 领域 | 能力 | 接口或入口 |
| --- | --- | --- |
| 连接与安全 | SSH 隧道、主机指纹 TOFU、Bearer Token、局域网/Tailscale 直连 | PocketCrew 配对二维码；`/v1/health` |
| Agent 工作台 | 快照、启动、回复、按键、聚焦、重命名、关闭、实时终端输出 | `/v1/snapshot`、`/v1/agents/*`、WebSocket `/v1/events` |
| 文件与项目 | 受根目录边界保护的目录/文件浏览（可用 `includeFiles=1`）、文本预览、文件下载 | `/v1/fs/list`、`/v1/fs/read`、`/v1/fs/download` |
| 双向文件传输（并行落地） | 手机上传文件或照片，25 MB 上限、路径边界校验、覆盖保护 | `POST /v1/fs/upload?dir=<dir>&name=<filename>&overwrite=<0|1>`；冲突返回 `409` |
| Agent 通知（并行落地） | Webhook、Bark、ntfy；事件冷却防抖；无需 Apple 证书 | `GET/POST /v1/notifications/config`、`POST /v1/notifications/test`；`needs_approval`、`completed`、`error` |
| Git 与协作 | 分支、状态、Unified Diff、双向剪贴板 | `/v1/git/status`、`/v1/clipboard` |
| 运维 | Herdr/SSH/noVNC/IP 自检、后台进程状态、开机自启 | `pocketcrew-host doctor`、`/v1/doctor`；LaunchAgent/Windows 登录计划任务 |
| 远程屏幕 | SSH `direct-tcpip` 隧道或 Tailscale HTTPS 的 noVNC，触控板/键盘/快捷键 | iOS 电脑与会话页面 |

---

## 快速开始

### 电脑端（推荐先启动后台伴侣）

**macOS：**
```bash
bash scripts/setup-host-macos.sh
```

**Windows (PowerShell)：**
```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup-host-windows.ps1
```

运行完成后，终端会直接打印配对二维码，打开手机 **PocketCrew** 扫码即可一步完成 SSH、主机指纹、实时伴侣与远程桌面配置。两份脚本都要求 Node.js 20 或更高版本；macOS 脚本额外安装 LaunchAgent，Windows 脚本注册登录计划任务。更多命令见 [host/README.md](host/README.md)；Windows 宿主机细节见 [docs/WINDOWS_HOST.md](docs/WINDOWS_HOST.md)。

### iOS 端构建（XcodeGen + Xcode）

```bash
brew install xcodegen
xcodegen generate
open PocketCrew.xcodeproj
```

- 部署目标：iOS 27，SwiftPM 自动拉取 `apple/swift-nio-ssh` 与 `apple/swift-nio`。
- 电脑端测试：`npm test --prefix host`（或在 `host/` 目录执行 `npm test`）。
- iOS XCTest、未签名 IPA 打包，以及 macOS/Windows 两平台 Node.js 22 host 测试见 [.github/workflows/ios.yml](.github/workflows/ios.yml)。

### Tag 自动发布

推送版本 tag 会运行发布检查并生成未签名 iOS IPA 与 macOS/Windows Host 配套包（tar.gz 和 zip）：

```bash
git tag v0.3.1
git push origin v0.3.1
```

发布工作流先在 Ubuntu 与 Windows 上运行 Host 测试，再使用与 iOS CI 相同的 Xcode 27.2 配置运行 XCTest 和无签名归档。成功后 GitHub Release 会自动生成发行说明并附上三个安装包资产。也可在 Actions 手动运行工作流并输入 tag/version；手动运行只构建并上传 artifacts，不创建 GitHub Release。见 [.github/workflows/release.yml](.github/workflows/release.yml)。

### CI 自动回归

每次 push 和 pull request 都会触发同一份工作流：

- `test` 在 Xcode 27.2 模拟器运行 iOS XCTest；
- `ipa` 使用 Xcode 27.2 生成未签名 iOS IPA 并上传 artifact；
- `host-test` 使用 Node.js 22，在 `ubuntu-latest` 和 `windows-latest` 矩阵中进入 `host/` 执行 `npm test`。

## 安全与隐私原则

- 局域网或 Tailscale 内网 SSH 直连，不依赖任何第三方账号或云端中转；
- 电脑端伴侣服务默认仅绑定 `127.0.0.1:47821` 并强制 256-bit Bearer Token 认证，经由 SSH 隧道访问；
- SSH 主机指纹采用 TOFU 首次人工核对，变更即阻断；
- SSH 密码、私钥、伴侣令牌与 VNC 密码全部加密保存在 iOS Keychain（`WhenUnlockedThisDeviceOnly`），支持 Face ID / 设备密码应用锁。

## License

MIT. See LICENSE.
