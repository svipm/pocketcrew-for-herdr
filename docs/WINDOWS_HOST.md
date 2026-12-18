# Windows host setup

PocketCrew connects directly to your Windows PC over LAN or Tailscale SSH. This guide covers the **PocketCrew Host** Node.js daemon, **Herdr CLI** (Agent inbox & terminal control), and **VNC + noVNC** (optional remote computer screen over the same SSH tunnel or Tailscale HTTPS). Existing Herdr Core installations remain supported.

## 0. Install the PocketCrew Host daemon

Install Node.js 20 or newer, clone or copy this repository, then run the one-click PowerShell setup from the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup-host-windows.ps1
```

The script runs `host/bin/pocketcrew-host.mjs init`, registers the Windows login scheduled task, runs `doctor`, and prints a pairing QR code. Scan it in PocketCrew on iPhone. To run the daemon tests locally, execute `npm test` inside `host/` (or `npm test --prefix host` from the repository root).

The daemon listens on `127.0.0.1:47821` and is reached through the authenticated SSH tunnel. Its host API is protected by the pairing Bearer token. The v0.3.0 file API keeps every path inside configured workspace roots (including symlink and parent traversal checks):

| Endpoint | Purpose |
| --- | --- |
| `GET /v1/fs/list?path=<dir>&includeFiles=1` | List allowed child directories and files; omit `includeFiles` when only directories are needed. |
| `GET /v1/fs/read?path=<file>` | Return bounded text preview metadata and content; binary files are identified without returning text. |
| `GET /v1/fs/download?path=<file>` | Download an allowed file as an attachment, subject to the daemon's size limit. |
| `POST /v1/fs/upload?dir=<dir>&name=<filename>&overwrite=<0|1>` | Upload a file or photo from the phone, up to 25 MB. |

These endpoints require the pairing token and reject paths outside the configured roots. Upload checks the destination against the configured workspace roots, including path boundaries. If the destination already exists and `overwrite=0`, the daemon returns `409`; set `overwrite=1` to allow replacement.

## Agent approval and completion notifications (parallel implementation)

The host notification API is being delivered alongside v0.3.1. `GET /v1/notifications/config` reads settings, `POST /v1/notifications/config` saves settings, and `POST /v1/notifications/test` sends a test notification. Supported providers are Webhook, Bark, and ntfy. Notifications cover `needs_approval`, `completed`, and `error` events, with per-event cooldown debouncing. This host-side delivery works without Apple certificates. All endpoints use the paired host API authentication.

## Tag releases

Pushing a version tag starts the release workflow, which runs the host checks and iOS XCTest, then publishes an unsigned IPA and Windows/macOS host bundles: `git tag v0.3.1 && git push origin v0.3.1`. The host bundles are provided as `.tar.gz` and `.zip` and include both setup scripts and `SHA256SUMS.txt`.

## 1. Required host components (Agent & terminal control)

- **Herdr CLI (`herdr.exe`)**, running in the Windows account that owns the Herdr server and agent panes.
- **Herdr Core (`hc.exe`)** only when selecting the legacy Core backend in PocketCrew.
- **Windows OpenSSH Server**, listening on loopback and the PC's Tailscale IPv4.
- **Tailscale** on both the PC and iPhone, signed into the same tailnet, when connecting from outside the LAN.

Verify Herdr locally:

```powershell
herdr status server
herdr api snapshot
herdr agent list
```

For the legacy Herdr Core backend only:

```powershell
hc server status
hc ls
'{"jsonrpc":"2.0","id":1,"method":"hello","params":{"framed":false,"generation":null}}' | hc connect
```

## 2. SSH access & host-key verification

In PocketCrew's **电脑与连接** page, enter:
- **主机名**：PC's LAN IPv4 / hostname, or its Tailscale IPv4（如 `100.x.y.z`）/ MagicDNS 名称
- **SSH 端口**：`22`
- **SSH 用户名**：Windows 账户名（注意：Windows Hello PIN 不能作为 SSH 密码，建议使用 Ed25519 私钥或账户密码）
- **Agent 接入方式**：新配置选择 **Herdr CLI（推荐）**，远端 Shell 选择 **Windows PowerShell**。SSH 用户必须与 Herdr 服务运行账户相同。
- **Herdr CLI 路径**：默认 `herdr`。SSH exec 使用非交互 Shell，不会加载用户 PATH 配置；如果找不到命令，填写 exe 的完整路径，例如：
  ```powershell
  C:/Users/<用户名>/.local/bin/herdr.exe
  ```
- 只有使用旧版 Herdr Core 时才选择兼容模式并填写 `hc connect`。如果 SSH PATH 找不到 `hc`，可填写完整命令，例如：
  ```powershell
  & "C:/Users/<用户名>/AppData/Local/Programs/herdr-core/hc.exe" connect
  ```

首次连接时，PocketCrew 会弹出 SSH 主机指纹，请在电脑上运行以下命令核对一致后再点“信任并连接”：

```powershell
ssh-keygen -lf C:\ProgramData\ssh\ssh_host_ed25519_key.pub
```

> 安全建议：在 `C:\ProgramData\ssh\sshd_config` 中将 `ListenAddress` 限制为 `127.0.0.1` 和本机 Tailscale IP，并在 Windows 防火墙将 22 端口入站规则限定在 `100.64.0.0/10`。修改前做好备份并用 `sshd -t` 校验。

## 3. Optional: Remote computer screen (VNC + noVNC)

PocketCrew supports viewing and controlling the full Windows desktop inside the app without exposing VNC to the LAN or Internet.

### 推荐方式：SSH 隧道 + 本机回环 noVNC（Windows 无需额外开放端口）

1. **安装轻量 VNC 服务端（如 TightVNC Server 或 TigerVNC）**：
   - 设置强 VNC 访问密码；
   - **仅允许本机回环连接**（勾选 *Allow loopback connections* + *Only allow loopback connections*，监听 `127.0.0.1:5900`）。
2. **启动本地 noVNC / websockify 代理（监听 `127.0.0.1:6080`）**：
   下载 [noVNC](https://github.com/novnc/noVNC) 并安装 Python `websockify`：
   ```powershell
   pip install websockify
   python -m websockify --web C:\path\to\noVNC 127.0.0.1:6080 127.0.0.1:5900
   ```
3. **在 PocketCrew 中配置**：
   - 屏幕连接方式选择 **SSH 隧道（noVNC，推荐）**
   - 目标地址：`127.0.0.1`，端口：`6080`，入口路径：`/vnc.html`
   - 可选填入 VNC 密码（安全存入 iOS 钥匙串）
   - 连接电脑后，点击首页或会话详情页右上角的 **屏幕图标**，PocketCrew 会自动通过现有 SSH 连接建立加密隧道并打开桌面。
   - Herdr Agent 会话是 PocketCrew 的主流程，远程桌面用于需要时接管电脑。点按可单击，长按可右键，拖动可滚动，双指捏合可放大/缩小；放大后拖动画面可平移。底部 Liquid Glass 键盘按钮会打开 iOS 键盘，文字发送到远端当前焦点，Esc、Tab、方向键等快捷键可直接发送。

### 备选方式：Tailscale HTTPS (`tailscale serve`)

如果你希望即使未建立 SSH 会话也能直接打开屏幕，可以用 Tailscale 自动签发 HTTPS 证书挂载本地 noVNC：

```powershell
tailscale serve --bg http://127.0.0.1:6080
```

然后在 PocketCrew 屏幕配置中选择 **Tailscale HTTPS 地址**，填入 `https://<你的电脑>.<你的tailnet>.ts.net/vnc.html`。

## 4. Security notes

- VNC 仅绑定 `127.0.0.1:5900`，`websockify` 仅绑定 `127.0.0.1:6080`，绝不暴露在 `0.0.0.0`。
- 不要把电脑上的主机私钥复制到手机上。
- 如果使用 Windows 计划任务在登录时自动运行 `hc.exe server start` 和 `websockify`，注销或关机后会话不会继续运行。
