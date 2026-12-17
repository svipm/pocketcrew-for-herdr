import fs from "node:fs";
import { defaultPlatformShell } from "./config.mjs";
import { detectNetworkAddresses, detectSSHHostKeyFingerprint, ensureSSHPrivateKey } from "./doctor.mjs";

export function buildPairingPayload({
  config,
  host,
  privateKey,
  password,
  fingerprint,
  includeCompanion = true,
}) {
  const payload = {
    v: 2,
    name: config.hostName,
    host: host || detectNetworkAddresses().preferredHost,
    port: Number(config.sshPort || 22),
    user: config.sshUser,
    mode: "cli",
    shell: defaultPlatformShell(),
    cmd: config.herdrCommand || "herdr",
    screen: config.screenMode || "tunnel",
  };

  if (privateKey) {
    payload.key = privateKey.trim();
  } else if (password) {
    payload.pw = password;
  }

  if (fingerprint) {
    payload.fp = fingerprint;
  }

  if (payload.screen === "tunnel") {
    payload.shost = config.screenHost || "127.0.0.1";
    payload.sport = Number(config.screenPort || 6080);
    payload.spath = config.screenPath || "/vnc.html";
  } else if (payload.screen === "url" && config.screenDirectURL) {
    payload.surl = config.screenDirectURL;
  }

  if (config.vncPassword) {
    payload.vncpw = config.vncPassword;
  }

  if (includeCompanion && config.token) {
    payload.dport = Number(config.port || 47821);
    payload.dtoken = config.token;
  }

  return payload;
}

export function encodePairingLink(payload) {
  const raw = Buffer.from(JSON.stringify(payload), "utf8");
  return `pocketcrew://pair?data=${raw.toString("base64url")}`;
}

export async function generateHostPairingBundle(config, options = {}) {
  const network = detectNetworkAddresses();
  const host = options.host || network.preferredHost;
  const fingerprint = options.fingerprint ?? (await detectSSHHostKeyFingerprint());

  let privateKey = null;
  let password = options.password || null;
  if (!password) {
    if (options.ensureKey !== false) {
      const ensured = await ensureSSHPrivateKey(config.sshKeyPath);
      privateKey = ensured.privateKey;
    } else if (fs.existsSync(config.sshKeyPath)) {
      privateKey = fs.readFileSync(config.sshKeyPath, "utf8").trim();
    }
  }

  const payload = buildPairingPayload({
    config,
    host,
    privateKey,
    password,
    fingerprint,
    includeCompanion: true,
  });

  return {
    host,
    network,
    fingerprint,
    payload,
    link: encodePairingLink(payload),
  };
}
