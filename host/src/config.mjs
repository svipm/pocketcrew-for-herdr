import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const DEFAULT_HOST_PORT = 47821;
export const DEFAULT_BIND_HOST = "127.0.0.1";
export const HOST_VERSION = "0.3.0";

export function getStateDir(env = process.env) {
  if (env.POCKETCREW_HOME && env.POCKETCREW_HOME.trim()) {
    return path.resolve(env.POCKETCREW_HOME.trim());
  }
  return path.join(os.homedir(), ".pocketcrew");
}

export function getConfigPath(env = process.env) {
  return path.join(getStateDir(env), "host.json");
}

export function getPidPath(env = process.env) {
  return path.join(getStateDir(env), "host.pid");
}

export function getLogPath(env = process.env) {
  return path.join(getStateDir(env), "host.log");
}

export function generateAuthToken() {
  return crypto.randomBytes(32).toString("base64url");
}

export function defaultHostName() {
  const raw = os.hostname() || "My Computer";
  return raw.replace(/\.local$/i, "");
}

export function defaultPlatformShell() {
  return process.platform === "win32" ? "powershell" : "posix";
}

export function defaultSSHKeyPath() {
  return path.join(os.homedir(), ".ssh", "pocketcrew_ed25519");
}

export function createDefaultConfig(overrides = {}) {
  return {
    version: 1,
    hostName: overrides.hostName || defaultHostName(),
    bindHost: overrides.bindHost || DEFAULT_BIND_HOST,
    port: Number(overrides.port ?? DEFAULT_HOST_PORT),
    token: overrides.token || generateAuthToken(),
    herdrCommand: overrides.herdrCommand || "herdr",
    sshPort: Number(overrides.sshPort || 22),
    sshUser: overrides.sshUser || os.userInfo().username,
    sshKeyPath: overrides.sshKeyPath || defaultSSHKeyPath(),
    screenMode: overrides.screenMode || "tunnel",
    screenHost: overrides.screenHost || "127.0.0.1",
    screenPort: Number(overrides.screenPort || 6080),
    screenPath: overrides.screenPath || "/vnc.html",
    screenDirectURL: overrides.screenDirectURL || "",
    vncPassword: overrides.vncPassword || "",
    pollIntervalMs: Number(overrides.pollIntervalMs || 1500),
    activePanePollMs: Number(overrides.activePanePollMs || 800),
    allowedRoots: Array.isArray(overrides.allowedRoots) ? overrides.allowedRoots : [os.homedir()],
  };
}

export function ensureStateDir(env = process.env) {
  const dir = getStateDir(env);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  return dir;
}

export function loadConfig(env = process.env) {
  const configPath = getConfigPath(env);
  if (!fs.existsSync(configPath)) {
    return null;
  }
  const raw = JSON.parse(fs.readFileSync(configPath, "utf8"));
  return createDefaultConfig(raw);
}

export function saveConfig(config, env = process.env) {
  ensureStateDir(env);
  const configPath = getConfigPath(env);
  const normalized = createDefaultConfig(config);
  fs.writeFileSync(configPath, JSON.stringify(normalized, null, 2) + "\n", {
    encoding: "utf8",
    mode: 0o600,
  });
  try {
    if (process.platform !== "win32") {
      fs.chmodSync(configPath, 0o600);
    }
  } catch {
    // Ignore chmod failures on restricted filesystems.
  }
  return normalized;
}

export function loadOrCreateConfig(overrides = {}, env = process.env) {
  const existing = loadConfig(env);
  if (existing) {
    const merged = createDefaultConfig({ ...existing, ...overrides });
    if (Object.keys(overrides).length > 0) {
      return saveConfig(merged, env);
    }
    return existing;
  }
  return saveConfig(createDefaultConfig(overrides), env);
}
