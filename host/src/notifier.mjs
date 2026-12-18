import fs from "node:fs";
import path from "node:path";

export const NOTIFICATION_EVENTS = ["needs_approval", "completed", "error"];
const PROVIDERS = ["webhook", "bark", "ntfy"];

export function mapAgentStateToNotificationEvent(rawState) {
  const state = String(rawState || "").trim().toLowerCase();
  if (!state) return null;
  if (["needs_approval", "needs_input", "waiting", "attention", "blocked", "approval", "confirm"].includes(state)) {
    return "needs_approval";
  }
  if (["completed", "done", "finished", "success"].includes(state)) {
    return "completed";
  }
  if (["error", "failed", "stuck"].includes(state)) {
    return "error";
  }
  return null;
}

export function encodeRFC2047Header(value) {
  const raw = String(value ?? "").replace(/[\r\n]+/g, " ").trim();
  if (!raw) return "PocketCrew";
  if (/^[\x20-\x7e]+$/.test(raw)) return raw;
  return `=?UTF-8?B?${Buffer.from(raw, "utf8").toString("base64")}?=`;
}
export const DEFAULT_NOTIFICATION_CONFIG = Object.freeze({
  enabled: false, provider: "webhook", endpointUrl: "", topic: "", bearerToken: "",
  events: ["needs_approval", "completed", "error"], cooldownSeconds: 30,
});

function error(message, code = "INVALID_NOTIFICATION_CONFIG") {
  const value = new Error(message); value.statusCode = 400; value.code = code; return value;
}

export function validateNotificationConfig(config) {
  if (!PROVIDERS.includes(config.provider)) throw error("provider must be webhook, bark, or ntfy");
  if (config.endpointUrl) {
    let endpoint;
    try { endpoint = new URL(config.endpointUrl); } catch { throw error("endpointUrl must use http:// or https://"); }
    if (!["http:", "https:"].includes(endpoint.protocol)) throw error("endpointUrl must use http:// or https://");
  }
  if (!Array.isArray(config.events) || config.events.some((event) => !NOTIFICATION_EVENTS.includes(event))) throw error("events contains an unsupported event");
  if (!Number.isInteger(config.cooldownSeconds) || config.cooldownSeconds < 0 || config.cooldownSeconds > 3600) throw error("cooldownSeconds must be an integer from 0 to 3600");
  if (typeof config.enabled !== "boolean" || typeof config.endpointUrl !== "string" || typeof config.topic !== "string" || typeof config.bearerToken !== "string") throw error("Invalid notification configuration field type");
  return config;
}

export class NotificationEngine {
  constructor(stateDir) {
    this.filePath = path.join(stateDir, "notifications.json");
    this.lastSent = new Map();
    this.config = this._load();
  }
  _load() {
    try { return validateNotificationConfig({ ...DEFAULT_NOTIFICATION_CONFIG, ...JSON.parse(fs.readFileSync(this.filePath, "utf8")) }); }
    catch { return { ...DEFAULT_NOTIFICATION_CONFIG, events: [...DEFAULT_NOTIFICATION_CONFIG.events] }; }
  }
  publicConfig() { return { ...this.config, events: [...this.config.events], bearerToken: "", hasBearerToken: Boolean(this.config.bearerToken) }; }
  update(body) {
    const next = { ...this.config };
    for (const key of ["enabled", "provider", "endpointUrl", "topic", "events", "cooldownSeconds"]) if (Object.hasOwn(body, key)) next[key] = body[key];
    if (body.clearBearerToken === true) next.bearerToken = "";
    else if (typeof body.bearerToken === "string" && body.bearerToken.length) next.bearerToken = body.bearerToken;
    validateNotificationConfig(next);
    fs.mkdirSync(path.dirname(this.filePath), { recursive: true, mode: 0o700 });
    const temp = this.filePath + ".tmp";
    fs.writeFileSync(temp, JSON.stringify(next, null, 2) + "\n", { mode: 0o600 });
    if (process.platform !== "win32") fs.chmodSync(temp, 0o600);
    fs.renameSync(temp, this.filePath);
    this.config = next;
    return this.publicConfig();
  }
  async send({ title = "PocketCrew", body = "Notification test", event = "test", sessionId = null } = {}) {
    const config = this.config;
    if (!config.endpointUrl) return { ok: false, provider: config.provider, statusCode: null, message: "Notification endpointUrl is not configured" };
    let endpoint = config.endpointUrl;
    const headers = { "Content-Type": "application/json" };
    let payload = { title, body, event, sessionId };
    if (config.provider === "ntfy") {
      if (config.topic && !endpoint.replace(/\/$/, "").endsWith("/" + encodeURIComponent(config.topic))) endpoint = endpoint.replace(/\/$/, "") + "/" + encodeURIComponent(config.topic);
      headers["Content-Type"] = "text/plain; charset=utf-8"; headers.Title = encodeRFC2047Header(title); payload = body;
    } else if (config.provider === "bark") {
      payload = { title, body, group: "PocketCrew", event, sessionId };
    }
    if (config.bearerToken) headers.Authorization = `Bearer ${config.bearerToken}`;
    try {
      const response = await fetch(endpoint, { method: "POST", headers, body: typeof payload === "string" ? payload : JSON.stringify(payload), signal: AbortSignal.timeout(5000) });
      return { ok: response.ok, provider: config.provider, statusCode: response.status, message: response.ok ? "Notification sent" : `Notification endpoint returned HTTP ${response.status}` };
    } catch (err) { return { ok: false, provider: config.provider, statusCode: null, message: err?.name === "TimeoutError" || err?.name === "AbortError" ? "Notification request timed out" : "Notification request failed" }; }
  }
  async notifyTransition(sessionId, event, agent) {
    const config = this.config;
    if (!config.enabled || !config.events.includes(event) || !config.endpointUrl) return;
    const key = `${sessionId}:${event}`; const now = Date.now();
    const previous = this.lastSent.get(key) || 0;
    if (config.cooldownSeconds > 0 && now - previous < config.cooldownSeconds * 1000) return;
    this.lastSent.set(key, now);
    await this.send({ title: agent.name || "PocketCrew agent", body: agent.summary || `Agent state changed to ${event}`, event, sessionId });
  }
}
