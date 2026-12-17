# PocketCrew Host Companion (macOS & Windows)

跨平台、零第三方依赖的电脑端后台伴侣进程，为 PocketCrew iOS 提供：
- **毫秒级实时状态与终端输出推送**（WebSocket `/v1/events` + ANSI 彩色终端）
- **完整 Agent 生命周期控制**（启动、回复、按键、聚焦、重命名、关闭）
- **宿主机开发能力**（安全项目目录浏览、Git 状态与 Diff、双向剪贴板、环境自检 `/v1/doctor`）
- **一键生成终端可扫描二维码**（自动包含 SSH 密钥、主机指纹、伴侣服务加密令牌与远程屏幕配置）

默认仅监听 `127.0.0.1:47821`，由手机端通过已验证的 **SSH 隧道（`direct-tcpip`）** 加密访问，无需向公网暴露任何额外端口。

## 快速开始

### macOS
```bash
bash scripts/setup-host-macos.sh
```

### Windows (PowerShell)
```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup-host-windows.ps1
```

## 常用命令
```bash
node host/bin/pocketcrew-host.mjs init              # 初始化配置与配对 SSH 密钥
node host/bin/pocketcrew-host.mjs start             # 启动后台守护进程
node host/bin/pocketcrew-host.mjs stop              # 停止后台进程
node host/bin/pocketcrew-host.mjs status            # 查看后台状态
node host/bin/pocketcrew-host.mjs doctor            # 一键诊断 Herdr / SSH / noVNC / IP
node host/bin/pocketcrew-host.mjs pair              # 在终端打印一键配对二维码与链接
node host/bin/pocketcrew-host.mjs install-service   # 注册开机自启 (LaunchAgent / Windows 计划任务)
node host/bin/pocketcrew-host.mjs uninstall-service # 卸载开机自启
```

## 运行单元测试
```bash
node --test host/test/*.test.mjs
```
