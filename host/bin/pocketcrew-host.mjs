#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  getConfigPath,
  HOST_VERSION,
  loadOrCreateConfig,
} from "../src/config.mjs";
import {
  getDaemonStatus,
  installAutoStartService,
  readRecentLogs,
  removePid,
  startDetachedDaemon,
  stopDetachedDaemon,
  uninstallAutoStartService,
  writePid,
} from "../src/daemon.mjs";
import { ensureSSHPrivateKey, runHostDiagnostics } from "../src/doctor.mjs";
import { HerdrBridge } from "../src/herdr.mjs";
import { generateHostPairingBundle } from "../src/pairing.mjs";
import { renderQRSVG, renderQRTerminal } from "../src/qr.mjs";
import { PocketCrewHostServer } from "../src/server.mjs";

const __filename = fileURLToPath(import.meta.url);

function parseArgs(argv) {
  const positionals = [];
  const flags = {};
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i];
    if (token.startsWith("--")) {
      const key = token.slice(2);
      const next = argv[i + 1];
      if (next && !next.startsWith("--")) {
        flags[key] = next;
        i++;
      } else {
        flags[key] = true;
      }
    } else {
      positionals.push(token);
    }
  }
  return { command: positionals[0] || "help", positionals, flags };
}

function printHelp() {
  console.log(`PocketCrew Host v${HOST_VERSION} — 跨平台 (macOS / Windows) 后台伴侣服务

用法:
  pocketcrew-host init [--name 电脑名] [--port 47821] [--herdr 路径] [--vnc-password 密码]
      初始化配置与本机 SSH 配对密钥（写入 ~/.pocketcrew/host.json）

  pocketcrew-host start
      以后台进程模式启动伴侣服务（仅监听 127.0.0.1:47821）

  pocketcrew-host stop | restart | status | logs
      管理后台进程与查看日志

  pocketcrew-host pair [--host IP] [--svg 输出路径.svg] [--no-qr]
      在终端直接打印可扫描的配对二维码与 pocketcrew://pair?... 一键链接

  pocketcrew-host doctor
      一键检查 Herdr、SSH、Tailscale、远程桌面与后台服务状态

  pocketcrew-host install-service | uninstall-service
      安装 / 卸载开机自启后台服务（macOS LaunchAgent / Windows 计划任务）

  pocketcrew-host serve
      前台运行服务（供 LaunchAgent / 计划任务 / 调试使用）
`);
}

async function cmdInit(flags) {
  const overrides = {};
  if (flags.name) overrides.hostName = String(flags.name);
  if (flags.port) overrides.port = Number(flags.port);
  if (flags.herdr) overrides.herdrCommand = String(flags.herdr);
  if (flags["ssh-port"]) overrides.sshPort = Number(flags["ssh-port"]);
  if (flags["ssh-user"]) overrides.sshUser = String(flags["ssh-user"]);
  if (flags["vnc-password"]) overrides.vncPassword = String(flags["vnc-password"]);
  if (flags["screen-mode"]) overrides.screenMode = String(flags["screen-mode"]);

  const config = loadOrCreateConfig(overrides);
  let keyNote = "";
  try {
    const keyInfo = await ensureSSHPrivateKey(config.sshKeyPath);
    keyNote = `SSH 密钥已就绪: ${keyInfo.privateKeyPath}`;
  } catch (err) {
    keyNote = `SSH 密钥自动生成跳过（可使用密码配对）: ${err.message}`;
  }

  console.log(`PocketCrew Host 配置已就绪: ${getConfigPath()}`);
  console.log(`  电脑名称: ${config.hostName}`);
  console.log(`  监听地址: ${config.bindHost}:${config.port}`);
  console.log(`  ${keyNote}`);
  console.log("");
  console.log("下一步:");
  console.log("  1. 启动后台服务: node host/bin/pocketcrew-host.mjs start");
  console.log("  2. 显示手机配对码: node host/bin/pocketcrew-host.mjs pair");
}

async function cmdServe() {
  const config = loadOrCreateConfig();
  const server = new PocketCrewHostServer(config);
  const addr = await server.start();
  writePid(process.pid);

  const shutdown = async (signal) => {
    console.log(`[pocketcrew-host] received ${signal}, shutting down...`);
    try {
      await server.stop();
    } finally {
      removePid();
      process.exit(0);
    }
  };

  process.on("SIGINT", () => shutdown("SIGINT"));
  process.on("SIGTERM", () => shutdown("SIGTERM"));

  console.log(
    `[pocketcrew-host] v${HOST_VERSION} listening on http://${addr.host}:${addr.port} (${process.platform}/${process.arch})`
  );
}

async function cmdStart() {
  const config = loadOrCreateConfig();
  const result = await startDetachedDaemon(__filename, config);
  if (result.alreadyRunning) {
    console.log(`PocketCrew Host 已在后台运行 (PID ${result.pid ?? "service"}, ${result.bindHost}:${result.port})`);
  } else {
    console.log(`PocketCrew Host 已启动为后台进程 (PID ${result.pid}, ${result.bindHost}:${result.port})`);
    console.log(`日志文件: ${result.logPath}`);
  }
}

async function cmdStop() {
  const result = await stopDetachedDaemon();
  if (result.stopped) {
    console.log(`PocketCrew Host 已停止 (PID ${result.pid})`);
  } else {
    console.log("PocketCrew Host 当前未运行。");
  }
}

async function cmdRestart() {
  await stopDetachedDaemon();
  await cmdStart();
}

async function cmdStatus() {
  const config = loadOrCreateConfig();
  const status = await getDaemonStatus(config);
  console.log(`服务状态: ${status.running ? "运行中" : "未运行"}`);
  console.log(`监听地址: ${status.bindHost}:${status.port} (${status.portReachable ? "端口可达" : "未监听"})`);
  if (status.pid) console.log(`进程 PID: ${status.pid}`);
  console.log(`配置文件: ${getConfigPath()}`);
  console.log(`日志文件: ${status.logPath}`);
}

async function cmdLogs(flags) {
  const lines = Number(flags.lines || 80);
  const out = readRecentLogs(lines);
  if (!out) {
    console.log("暂无日志输出。");
  } else {
    console.log(out);
  }
}

async function cmdDoctor(flags) {
  const config = loadOrCreateConfig();
  const herdr = new HerdrBridge({ herdrCommand: config.herdrCommand });
  const [daemonStatus, diag] = await Promise.all([
    getDaemonStatus(config),
    runHostDiagnostics(config, herdr),
  ]);

  if (flags.json) {
    console.log(JSON.stringify({ daemonStatus, ...diag }, null, 2));
    return;
  }

  const icons = { ok: "✓", warning: "!", error: "✗", info: "·" };
  console.log(`PocketCrew Host 环境诊断 (${diag.hostName} · ${diag.platform}/${diag.arch})`);
  console.log("------------------------------------------------------------");
  console.log(`  [${daemonStatus.running ? "✓" : "!"}] 后台守护进程: ${daemonStatus.running ? `运行中 (${config.bindHost}:${config.port})` : "未运行（可执行 start 启动）"}`);
  for (const check of diag.checks) {
    if (check.id === "daemon") continue;
    console.log(`  [${icons[check.status] || "·"}] ${check.title}: ${check.detail}`);
  }
  console.log("------------------------------------------------------------");
  if (diag.network.tailscaleIPs.length > 0) {
    console.log(`  Tailscale IP: ${diag.network.tailscaleIPs.join(", ")}`);
  }
  if (diag.network.lanIPs.length > 0) {
    console.log(`  局域网 IP:    ${diag.network.lanIPs.join(", ")}`);
  }
  if (diag.sshFingerprint) {
    console.log(`  SSH 主机指纹: ${diag.sshFingerprint}`);
  }
}

async function cmdPair(flags) {
  const config = loadOrCreateConfig();
  const daemonStatus = await getDaemonStatus(config);
  if (!daemonStatus.running && !flags["no-autostart"]) {
    try {
      await startDetachedDaemon(__filename, config);
    } catch (err) {
      console.error(`提示: 自动启动后台伴侣失败 (${err.message})，仍可先生成配对码。`);
    }
  }

  const bundle = await generateHostPairingBundle(config, {
    host: flags.host ? String(flags.host) : undefined,
    password: flags.password ? String(flags.password) : undefined,
    ensureKey: !flags.password,
  });

  if (flags.svg) {
    const svgPath = path.resolve(String(flags.svg));
    fs.writeFileSync(svgPath, renderQRSVG(bundle.link), "utf8");
    console.log(`已保存二维码 SVG: ${svgPath}`);
  }

  if (!flags["no-qr"]) {
    console.log(renderQRTerminal(bundle.link));
    console.log("");
  }

  console.log(`电脑名称: ${config.hostName}`);
  console.log(`目标地址: ${bundle.host}:${config.sshPort} (用户: ${config.sshUser})`);
  console.log(`伴侣服务: 127.0.0.1:${config.port} (已自动注入加密令牌)`);
  if (bundle.fingerprint) {
    console.log(`主机指纹: ${bundle.fingerprint}`);
  }
  console.log("");
  console.log("也可复制以下一键配对链接，在手机 PocketCrew 中点「粘贴配对码」:");
  console.log(bundle.link);
}

async function cmdInstallService() {
  loadOrCreateConfig();
  const res = await installAutoStartService(__filename);
  console.log(`已安装开机自启后台服务 (${res.platform}): ${res.service}`);
  if (res.path) console.log(`服务文件: ${res.path}`);
}

async function cmdUninstallService() {
  await stopDetachedDaemon();
  const res = await uninstallAutoStartService();
  console.log(`已卸载开机自启后台服务 (${res.platform})`);
}

async function main() {
  const { command, flags } = parseArgs(process.argv.slice(2));
  switch (command) {
    case "init":
      await cmdInit(flags);
      break;
    case "serve":
      await cmdServe();
      break;
    case "start":
      await cmdStart();
      break;
    case "stop":
      await cmdStop();
      break;
    case "restart":
      await cmdRestart();
      break;
    case "status":
      await cmdStatus();
      break;
    case "logs":
      await cmdLogs(flags);
      break;
    case "doctor":
      await cmdDoctor(flags);
      break;
    case "pair":
      await cmdPair(flags);
      break;
    case "install-service":
      await cmdInstallService();
      break;
    case "uninstall-service":
      await cmdUninstallService();
      break;
    case "help":
    case "-h":
    case "--help":
    default:
      printHelp();
      break;
  }
}

main().catch((err) => {
  console.error(`错误: ${err?.message || err}`);
  process.exit(1);
});
