# Windows host setup

PocketCrew connects directly to your Windows PC over Tailscale + SSH. This guide covers both **Herdr Core** (Agent inbox & terminal control) and **VNC + noVNC** (optional remote computer screen over the same SSH tunnel or Tailscale HTTPS).

## 1. Required host components (Agent & terminal control)

- **Herdr Core (`hc.exe`)**, running in the Windows account that owns the terminals.
- **Windows OpenSSH Server**, listening on loopback and the PC's Tailscale IPv4.
- **Tailscale** on both the PC and iPhone, signed into the same tailnet.

Verify Herdr Core locally:

```powershell
hc server status
hc ls
'{"jsonrpc":"2.0","id":1,"method":"hello","params":{"framed":false,"generation":null}}' | hc connect
```

## 2. SSH access & host-key verification

In PocketCrew's **电脑与连接** page, enter:
- **主机名**：PC's Tailscale IPv4（如 `100.x.y.z`）或 MagicDNS 名称
- **SSH 端口**：`22`
- **SSH 用户名**：Windows 账户名（注意：Windows Hello PIN 不能作为 SSH 密码，建议使用 Ed25519 私钥或账户密码）
- **Herdr 命令**：默认 `hc connect`。若远程 SSH PATH 找不到 `hc`，可填写绝对路径，例如（PowerShell 默认 shell）：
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
