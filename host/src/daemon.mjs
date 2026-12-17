import { execFile, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { ensureStateDir, getLogPath, getPidPath } from "./config.mjs";
import { probeTcpPort } from "./doctor.mjs";

const execFileAsync = promisify(execFile);

const MACOS_LAUNCHD_LABEL = "app.pocketcrew.host";
const WINDOWS_TASK_NAME = "PocketCrewHostDaemon";

export function readPid(env = process.env) {
  const pidPath = getPidPath(env);
  if (!fs.existsSync(pidPath)) return null;
  const parsed = Number(fs.readFileSync(pidPath, "utf8").trim());
  return Number.isInteger(parsed) && parsed > 0 ? parsed : null;
}

export function isProcessAlive(pid) {
  if (!pid || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

export function writePid(pid, env = process.env) {
  ensureStateDir(env);
  fs.writeFileSync(getPidPath(env), `${pid}\n`, "utf8");
}

export function removePid(env = process.env) {
  const pidPath = getPidPath(env);
  try {
    if (fs.existsSync(pidPath)) fs.unlinkSync(pidPath);
  } catch {
    // ignore
  }
}

export async function getDaemonStatus(config, env = process.env) {
  const pid = readPid(env);
  const alive = isProcessAlive(pid);
  const reachable = await probeTcpPort(config.bindHost || "127.0.0.1", config.port || 47821, 800);
  return {
    running: alive || reachable,
    pid: alive ? pid : null,
    portReachable: reachable,
    bindHost: config.bindHost,
    port: config.port,
    logPath: getLogPath(env),
  };
}

export async function startDetachedDaemon(cliScriptPath, config, env = process.env) {
  const current = await getDaemonStatus(config, env);
  if (current.running) {
    return { alreadyRunning: true, ...current };
  }

  ensureStateDir(env);
  const logPath = getLogPath(env);
  const outFd = fs.openSync(logPath, "a");
  const errFd = fs.openSync(logPath, "a");

  const child = spawn(process.execPath, [cliScriptPath, "serve"], {
    detached: true,
    stdio: ["ignore", outFd, errFd],
    env: { ...process.env, ...env },
    windowsHide: true,
  });

  child.unref();
  fs.closeSync(outFd);
  fs.closeSync(errFd);

  // Wait up to 3 seconds for port to come alive
  for (let i = 0; i < 15; i++) {
    await new Promise((r) => setTimeout(r, 200));
    const reachable = await probeTcpPort(config.bindHost || "127.0.0.1", config.port || 47821, 400);
    if (reachable) {
      return {
        alreadyRunning: false,
        running: true,
        pid: child.pid,
        portReachable: true,
        bindHost: config.bindHost,
        port: config.port,
        logPath,
      };
    }
  }

  throw new Error(`Daemon failed to start on ${config.bindHost}:${config.port}. Inspect logs at ${logPath}`);
}

export async function stopDetachedDaemon(env = process.env) {
  const pid = readPid(env);
  if (!pid || !isProcessAlive(pid)) {
    removePid(env);
    return { stopped: false, reason: "not_running" };
  }

  try {
    process.kill(pid, "SIGTERM");
  } catch {
    // ignore
  }

  for (let i = 0; i < 20; i++) {
    await new Promise((r) => setTimeout(r, 150));
    if (!isProcessAlive(pid)) {
      removePid(env);
      return { stopped: true, pid };
    }
  }

  try {
    process.kill(pid, "SIGKILL");
  } catch {
    // ignore
  }
  removePid(env);
  return { stopped: true, pid, forced: true };
}

export function readRecentLogs(lines = 80, env = process.env) {
  const logPath = getLogPath(env);
  if (!fs.existsSync(logPath)) return "";
  const content = fs.readFileSync(logPath, "utf8");
  return content.split(/\r?\n/).slice(-lines).join("\n");
}

function macLaunchAgentPlistPath() {
  return path.join(os.homedir(), "Library", "LaunchAgents", `${MACOS_LAUNCHD_LABEL}.plist`);
}

export function buildMacLaunchAgentPlist(cliScriptPath, env = process.env) {
  const logPath = getLogPath(env);
  const esc = (s) =>
    String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");

  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${MACOS_LAUNCHD_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${esc(process.execPath)}</string>
    <string>${esc(cliScriptPath)}</string>
    <string>serve</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${esc(logPath)}</string>
  <key>StandardErrorPath</key>
  <string>${esc(logPath)}</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${esc(`${os.homedir()}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin`)}</string>
  </dict>
</dict>
</plist>
`;
}

export async function installAutoStartService(cliScriptPath, env = process.env) {
  ensureStateDir(env);
  if (process.platform === "darwin") {
    const plistPath = macLaunchAgentPlistPath();
    fs.mkdirSync(path.dirname(plistPath), { recursive: true });
    fs.writeFileSync(plistPath, buildMacLaunchAgentPlist(cliScriptPath, env), "utf8");
    const uid = typeof process.getuid === "function" ? process.getuid() : 501;
    try {
      await execFileAsync("launchctl", ["bootout", `gui/${uid}`, plistPath]);
    } catch {
      // Not loaded yet
    }
    await execFileAsync("launchctl", ["bootstrap", `gui/${uid}`, plistPath]);
    return { platform: "darwin", service: MACOS_LAUNCHD_LABEL, path: plistPath };
  }

  if (process.platform === "win32") {
    const command = `"${process.execPath}" "${cliScriptPath}" serve`;
    await execFileAsync(
      "schtasks.exe",
      ["/Create", "/F", "/SC", "ONLOGON", "/TN", WINDOWS_TASK_NAME, "/TR", command],
      { windowsHide: true }
    );
    try {
      await execFileAsync("schtasks.exe", ["/Run", "/TN", WINDOWS_TASK_NAME], { windowsHide: true });
    } catch {
      // Non-fatal if already running
    }
    return { platform: "win32", service: WINDOWS_TASK_NAME };
  }

  throw new Error(`Auto-start service install is currently supported on macOS and Windows (got ${process.platform})`);
}

export async function uninstallAutoStartService() {
  if (process.platform === "darwin") {
    const plistPath = macLaunchAgentPlistPath();
    const uid = typeof process.getuid === "function" ? process.getuid() : 501;
    try {
      await execFileAsync("launchctl", ["bootout", `gui/${uid}`, plistPath]);
    } catch {
      // ignore
    }
    if (fs.existsSync(plistPath)) fs.unlinkSync(plistPath);
    return { platform: "darwin", removed: true };
  }

  if (process.platform === "win32") {
    try {
      await execFileAsync("schtasks.exe", ["/End", "/TN", WINDOWS_TASK_NAME], { windowsHide: true });
    } catch {
      // ignore
    }
    await execFileAsync("schtasks.exe", ["/Delete", "/F", "/TN", WINDOWS_TASK_NAME], { windowsHide: true });
    return { platform: "win32", removed: true };
  }

  return { platform: process.platform, removed: false };
}
