import { execFile } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { HOST_VERSION } from "./config.mjs";

const execFileAsync = promisify(execFile);

export function probeTcpPort(host, port, timeoutMs = 1200) {
  return new Promise((resolve) => {
    const socket = new net.Socket();
    let settled = false;
    const finish = (reachable) => {
      if (settled) return;
      settled = true;
      try {
        socket.destroy();
      } catch {
        // ignore
      }
      resolve(reachable);
    };

    socket.setTimeout(timeoutMs);
    socket.once("connect", () => finish(true));
    socket.once("timeout", () => finish(false));
    socket.once("error", () => finish(false));
    try {
      socket.connect(Number(port), host);
    } catch {
      finish(false);
    }
  });
}

export function detectNetworkAddresses() {
  const interfaces = os.networkInterfaces();
  const lanIPs = [];
  const tailscaleIPs = [];

  for (const [name, entries] of Object.entries(interfaces)) {
    for (const entry of entries || []) {
      if (entry.family !== "IPv4" || entry.internal) continue;
      const ip = entry.address;
      // Tailscale uses CGNAT 100.64.0.0/10
      const parts = ip.split(".").map(Number);
      const isCGNAT = parts[0] === 100 && parts[1] >= 64 && parts[1] <= 127;
      if (isCGNAT || name.toLowerCase().includes("tailscale") || name.toLowerCase().includes("utun")) {
        if (isCGNAT) {
          tailscaleIPs.push(ip);
          continue;
        }
      }
      lanIPs.push(ip);
    }
  }

  return {
    tailscaleIPs: [...new Set(tailscaleIPs)],
    lanIPs: [...new Set(lanIPs)],
    preferredHost: tailscaleIPs[0] || lanIPs[0] || os.hostname(),
  };
}

export async function detectSSHHostKeyFingerprint() {
  const candidates =
    process.platform === "win32"
      ? [
          "C:\\ProgramData\\ssh\\ssh_host_ed25519_key.pub",
          "C:\\ProgramData\\ssh\\ssh_host_ecdsa_key.pub",
        ]
      : [
          "/etc/ssh/ssh_host_ed25519_key.pub",
          "/etc/ssh/ssh_host_ecdsa_key.pub",
        ];

  for (const keyFile of candidates) {
    if (!fs.existsSync(keyFile)) continue;
    try {
      const { stdout } = await execFileAsync("ssh-keygen", ["-lf", keyFile], {
        timeout: 3000,
        encoding: "utf8",
        killSignal: "SIGTERM",
        windowsHide: true,
      });
      const match = stdout.match(/(SHA256:[A-Za-z0-9+/=]+)/);
      if (match) return match[1].replace(/=+$/, "");
    } catch {
      // Try next key file
    }
  }
  return null;
}

export async function ensureSSHPrivateKey(keyPath) {
  const resolved = path.resolve(keyPath);
  const pubPath = `${resolved}.pub`;
  const sshDir = path.dirname(resolved);
  fs.mkdirSync(sshDir, { recursive: true, mode: 0o700 });

  if (!fs.existsSync(resolved)) {
    await execFileAsync(
      "ssh-keygen",
      ["-t", "ed25519", "-N", "", "-C", `pocketcrew-${os.hostname()}`, "-f", resolved],
      { timeout: 10000, encoding: "utf8", killSignal: "SIGTERM", windowsHide: true }
    );
  }

  if (fs.existsSync(pubPath)) {
    const pubKey = fs.readFileSync(pubPath, "utf8").trim();
    const authKeysPath = path.join(sshDir, "authorized_keys");
    const existing = fs.existsSync(authKeysPath) ? fs.readFileSync(authKeysPath, "utf8") : "";
    if (!existing.includes(pubKey)) {
      const prefix = existing.length > 0 && !existing.endsWith("\n") ? "\n" : "";
      fs.appendFileSync(authKeysPath, `${prefix}${pubKey}\n`, { encoding: "utf8", mode: 0o600 });
      if (process.platform !== "win32") {
        try {
          fs.chmodSync(authKeysPath, 0o600);
        } catch {
          // ignore
        }
      }
    }
  }

  return {
    privateKeyPath: resolved,
    publicKeyPath: pubPath,
    privateKey: fs.readFileSync(resolved, "utf8").trim(),
  };
}

function summarizeHerdrServerDetail(rawDetail) {
  const text = String(rawDetail || "").trim();
  if (!text) return "运行中";
  const versionMatch = text.match(/version:\s*([^\s\r\n]+)/i);
  const protoMatch = text.match(/private_protocol:\s*([^\s\r\n]+)/i);
  if (versionMatch) {
    return protoMatch
      ? `运行中 · v${versionMatch[1]} (protocol ${protoMatch[1]})`
      : `运行中 · v${versionMatch[1]}`;
  }
  return text.split(/\r?\n/)[0];
}

export async function runHostDiagnostics(config, herdrBridge) {
  const [herdrVersion, herdrServer, sshListening, screenReachable, fingerprint] = await Promise.all([
    herdrBridge.getVersion(),
    herdrBridge.getServerStatus(),
    probeTcpPort("127.0.0.1", config.sshPort || 22),
    config.screenMode === "tunnel"
      ? probeTcpPort(config.screenHost || "127.0.0.1", config.screenPort || 6080)
      : Promise.resolve(Boolean(config.screenDirectURL)),
    detectSSHHostKeyFingerprint(),
  ]);

  const network = detectNetworkAddresses();
  const checks = [
    {
      id: "daemon",
      title: "PocketCrew 后台伴侣",
      status: "ok",
      detail: `v${HOST_VERSION} · ${config.bindHost}:${config.port}`,
    },
    {
      id: "herdr_cli",
      title: "Herdr CLI",
      status: herdrVersion ? "ok" : "error",
      detail: herdrVersion ? `${herdrVersion} (${herdrBridge.binary})` : `未找到 ${config.herdrCommand}`,
    },
    {
      id: "herdr_server",
      title: "Herdr 服务进程",
      status: herdrServer.ok ? "ok" : "warning",
      detail: herdrServer.ok
        ? summarizeHerdrServerDetail(herdrServer.detail)
        : "未检测到运行中的 Herdr 服务，请在电脑上启动 herdr",
    },
    {
      id: "ssh",
      title: "本机 SSH 服务",
      status: sshListening ? "ok" : "error",
      detail: sshListening
        ? `127.0.0.1:${config.sshPort || 22} 已监听`
        : process.platform === "darwin"
          ? "22 端口未监听，请在系统设置 → 通用 → 共享中开启「远程登录」"
          : "22 端口未监听，请启动 Windows OpenSSH Server (sshd)",
    },
    {
      id: "screen",
      title: "远程桌面 (noVNC)",
      status: config.screenMode === "disabled" ? "info" : screenReachable ? "ok" : "warning",
      detail:
        config.screenMode === "disabled"
          ? "已关闭"
          : config.screenMode === "url"
            ? config.screenDirectURL || "未配置 HTTPS 地址"
            : screenReachable
              ? `${config.screenHost}:${config.screenPort} 可连接`
              : `${config.screenHost}:${config.screenPort} 未启动（不影响 Agent 对话，需远程桌面时再启动 noVNC）`,
    },
  ];

  return {
    hostName: config.hostName,
    platform: process.platform,
    arch: process.arch,
    nodeVersion: process.version,
    daemonVersion: HOST_VERSION,
    uptimeSeconds: Math.floor(process.uptime()),
    herdrVersion,
    herdrServerRunning: herdrServer.ok,
    sshListening,
    sshFingerprint: fingerprint,
    screenReachable,
    network,
    checks,
  };
}
