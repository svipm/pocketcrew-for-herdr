import crypto from "node:crypto";
import http from "node:http";
import { HOST_VERSION } from "./config.mjs";
import { runHostDiagnostics } from "./doctor.mjs";
import { getGitStatusAndDiff, listDirectories, readHostClipboard, writeHostClipboard } from "./fs-git.mjs";
import { HerdrBridge } from "./herdr.mjs";
import { acceptWebSocketUpgrade } from "./ws.mjs";

function constantTimeTokenEqual(a, b) {
  const bufA = Buffer.from(String(a || ""), "utf8");
  const bufB = Buffer.from(String(b || ""), "utf8");
  if (bufA.length === 0 || bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function sendJSON(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(body),
    "Cache-Control": "no-store",
  });
  res.end(body);
}

async function readJSONBody(req, maxBytes = 1024 * 1024) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) {
      const err = new Error("Request body too large");
      err.statusCode = 413;
      throw err;
    }
    chunks.push(chunk);
  }
  const raw = Buffer.concat(chunks).toString("utf8").trim();
  if (!raw) return {};
  try {
    return JSON.parse(raw);
  } catch {
    const err = new Error("Invalid JSON request body");
    err.statusCode = 400;
    throw err;
  }
}

export class PocketCrewHostServer {
  constructor(config, options = {}) {
    this.config = config;
    this.herdr = options.herdr || new HerdrBridge({ herdrCommand: config.herdrCommand });
    this.clients = new Set();
    this.lastSnapshot = null;
    this.lastSnapshotHash = "";
    this.paneOutputCache = new Map();
    this.pollTimer = null;
    this.panePollTimer = null;
    this.heartbeatTimer = null;
    this.isPollingSnapshot = false;
    this.isPollingPanes = false;

    this.server = http.createServer((req, res) => {
      this._handleHttp(req, res).catch((err) => {
        const status = err?.statusCode || 500;
        sendJSON(res, status, {
          error: err?.message || "Internal host error",
          code: err?.code || "HOST_ERROR",
        });
      });
    });

    this.server.on("upgrade", (req, socket) => {
      this._handleUpgrade(req, socket);
    });
  }

  _effectiveAllowedRoots() {
    const roots = new Set(Array.isArray(this.config.allowedRoots) ? this.config.allowedRoots : []);
    if (this.lastSnapshot) {
      for (const ws of this.lastSnapshot.workspaces || []) {
        if (ws.cwd) roots.add(ws.cwd);
      }
      for (const ag of this.lastSnapshot.agents || []) {
        if (ag.cwd) roots.add(ag.cwd);
      }
    }
    return [...roots];
  }

  _extractToken(req, url) {
    const auth = req.headers.authorization || "";
    if (auth.toLowerCase().startsWith("bearer ")) {
      return auth.slice(7).trim();
    }
    return url.searchParams.get("token") || "";
  }

  _isAuthorized(req, url) {
    const provided = this._extractToken(req, url);
    return constantTimeTokenEqual(provided, this.config.token);
  }

  async _handleHttp(req, res) {
    const url = new URL(req.url || "/", `http://${req.headers.host || "127.0.0.1"}`);
    const pathname = url.pathname;
    const method = (req.method || "GET").toUpperCase();

    // Minimal unauthenticated liveness probe (reveals no host secrets)
    if (method === "GET" && pathname === "/ping") {
      sendJSON(res, 200, { ok: true, service: "pocketcrew-host", version: HOST_VERSION });
      return;
    }

    if (!this._isAuthorized(req, url)) {
      sendJSON(res, 401, { error: "Unauthorized", code: "UNAUTHORIZED" });
      return;
    }

    if (method === "GET" && pathname === "/v1/health") {
      const version = await this.herdr.getVersion();
      const serverStatus = await this.herdr.getServerStatus();
      sendJSON(res, 200, {
        ok: true,
        hostName: this.config.hostName,
        platform: process.platform,
        arch: process.arch,
        daemonVersion: HOST_VERSION,
        herdrVersion: version,
        herdrServerRunning: serverStatus.ok,
        uptimeSeconds: Math.floor(process.uptime()),
        connectedClients: this.clients.size,
      });
      return;
    }

    if (method === "GET" && pathname === "/v1/doctor") {
      const diagnostics = await runHostDiagnostics(this.config, this.herdr);
      sendJSON(res, 200, diagnostics);
      return;
    }

    if (method === "GET" && pathname === "/v1/snapshot") {
      const snapshot = await this.herdr.getSnapshot();
      this.lastSnapshot = snapshot;
      sendJSON(res, 200, snapshot);
      return;
    }

    if (method === "POST" && pathname === "/v1/agents") {
      const body = await readJSONBody(req);
      const created = await this.herdr.launchAgent({
        name: body.name,
        kind: body.kind,
        workspaceId: body.workspaceId,
        cwd: body.cwd,
        initialPrompt: body.initialPrompt,
      });
      this._triggerSnapshotBroadcast();
      sendJSON(res, 201, created);
      return;
    }

    // Match /v1/agents/:paneId[/action]
    const agentMatch = pathname.match(/^\/v1\/agents\/([^/]+)(?:\/([^/]+))?$/);
    if (agentMatch) {
      const paneId = decodeURIComponent(agentMatch[1]);
      const action = agentMatch[2] || "";

      if (method === "GET" && action === "output") {
        const lines = Number(url.searchParams.get("lines") || 200);
        const format = url.searchParams.get("format") || "ansi";
        const source = url.searchParams.get("source") || "recent-unwrapped";
        const output = await this.herdr.readAgentOutput(paneId, { lines, format, source });
        sendJSON(res, 200, output);
        return;
      }

      if (method === "POST" && action === "prompt") {
        const body = await readJSONBody(req);
        const result = await this.herdr.sendPrompt(paneId, body.prompt ?? body.message);
        this._triggerSnapshotBroadcast();
        sendJSON(res, 200, result);
        return;
      }

      if (method === "POST" && action === "keys") {
        const body = await readJSONBody(req);
        if (typeof body.text === "string" && body.text.length > 0) {
          await this.herdr.sendLiteralText(paneId, body.text);
        }
        if (Array.isArray(body.keys) && body.keys.length > 0) {
          await this.herdr.sendKeys(paneId, body.keys);
        }
        this._triggerPaneBroadcast(paneId);
        sendJSON(res, 200, { ok: true });
        return;
      }

      if (method === "POST" && action === "focus") {
        const result = await this.herdr.focusAgent(paneId);
        sendJSON(res, 200, result);
        return;
      }

      if (method === "POST" && action === "rename") {
        const body = await readJSONBody(req);
        const result = await this.herdr.renameAgent(paneId, body.name);
        this._triggerSnapshotBroadcast();
        sendJSON(res, 200, result);
        return;
      }

      if (method === "DELETE" && action === "") {
        const result = await this.herdr.closeAgent(paneId);
        this.paneOutputCache.delete(paneId);
        this._triggerSnapshotBroadcast();
        sendJSON(res, 200, result);
        return;
      }
    }

    if (method === "GET" && pathname === "/v1/fs/list") {
      const requested = url.searchParams.get("path") || "";
      const listing = listDirectories(requested, this._effectiveAllowedRoots());
      sendJSON(res, 200, listing);
      return;
    }

    if (method === "GET" && pathname === "/v1/git/status") {
      const requested = url.searchParams.get("path") || "";
      if (!requested.trim()) {
        sendJSON(res, 400, { error: "Missing path parameter", code: "MISSING_PATH" });
        return;
      }
      const status = await getGitStatusAndDiff(requested, this._effectiveAllowedRoots());
      sendJSON(res, 200, status);
      return;
    }

    if (method === "GET" && pathname === "/v1/clipboard") {
      const text = await readHostClipboard();
      sendJSON(res, 200, { text });
      return;
    }

    if (method === "POST" && pathname === "/v1/clipboard") {
      const body = await readJSONBody(req);
      await writeHostClipboard(body.text ?? "");
      sendJSON(res, 200, { ok: true });
      return;
    }

    sendJSON(res, 404, { error: "Not found", code: "NOT_FOUND" });
  }

  _handleUpgrade(req, socket) {
    const url = new URL(req.url || "/", `http://${req.headers.host || "127.0.0.1"}`);
    if (url.pathname !== "/v1/events") {
      socket.write("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }

    if (!this._isAuthorized(req, url)) {
      socket.write("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }

    const client = acceptWebSocketUpgrade(req, socket);
    if (!client) return;

    this.clients.add(client);
    client.sendJSON({
      type: "hello",
      hostName: this.config.hostName,
      daemonVersion: HOST_VERSION,
      platform: process.platform,
    });

    if (this.lastSnapshot) {
      client.sendJSON({ type: "snapshot", snapshot: this.lastSnapshot });
    } else {
      this._pollSnapshot(true);
    }

    client.on("message", (raw) => {
      try {
        const msg = JSON.parse(raw);
        if (msg.type === "subscribe_pane") {
          client.subscribedPaneId = msg.paneId ? String(msg.paneId) : null;
          if (client.subscribedPaneId) {
            this._triggerPaneBroadcast(client.subscribedPaneId, true);
          }
        } else if (msg.type === "unsubscribe_pane") {
          client.subscribedPaneId = null;
        } else if (msg.type === "refresh") {
          this._pollSnapshot(true);
        } else if (msg.type === "ping") {
          client.sendJSON({ type: "pong", ts: Date.now() });
        }
      } catch {
        // Ignore malformed client frames
      }
    });

    client.on("close", () => {
      this.clients.delete(client);
    });
  }

  _broadcast(payload) {
    if (this.clients.size === 0) return;
    const serialized = JSON.stringify(payload);
    for (const client of this.clients) {
      client.sendText(serialized);
    }
  }

  _triggerSnapshotBroadcast() {
    setTimeout(() => {
      this._pollSnapshot(true);
    }, 150);
  }

  _triggerPaneBroadcast(paneId, force = false) {
    setTimeout(() => {
      this._pollPane(paneId, force);
    }, 120);
  }

  async _pollSnapshot(force = false) {
    if (this.clients.size === 0 || this.isPollingSnapshot) return;
    this.isPollingSnapshot = true;
    try {
      const snapshot = await this.herdr.getSnapshot();
      const comparable = JSON.stringify({
        version: snapshot.version,
        workspaces: snapshot.workspaces,
        agents: snapshot.agents,
      });
      const hash = crypto.createHash("sha256").update(comparable).digest("hex");
      const previousAgents = new Map((this.lastSnapshot?.agents || []).map((a) => [a.paneId, a]));

      this.lastSnapshot = snapshot;
      if (force || hash !== this.lastSnapshotHash) {
        this.lastSnapshotHash = hash;
        this._broadcast({ type: "snapshot", snapshot });

        // Emit targeted status transition notifications for attention/completion
        for (const agent of snapshot.agents) {
          const prev = previousAgents.get(agent.paneId);
          if (prev && prev.state !== agent.state) {
            this._broadcast({
              type: "agent_state_changed",
              paneId: agent.paneId,
              name: agent.name,
              from: prev.state,
              to: agent.state,
              summary: agent.summary,
            });
          }
        }
      }
    } catch (error) {
      this._broadcast({
        type: "sync_warning",
        message: error?.message || "Herdr snapshot failed",
      });
    } finally {
      this.isPollingSnapshot = false;
    }
  }

  async _pollSubscribedPanes() {
    if (this.clients.size === 0 || this.isPollingPanes) return;
    const paneIds = new Set();
    for (const client of this.clients) {
      if (client.subscribedPaneId) paneIds.add(client.subscribedPaneId);
    }
    if (paneIds.size === 0) return;

    this.isPollingPanes = true;
    try {
      for (const paneId of paneIds) {
        await this._pollPane(paneId, false);
      }
    } finally {
      this.isPollingPanes = false;
    }
  }

  async _pollPane(paneId, force = false) {
    try {
      const output = await this.herdr.readAgentOutput(paneId, { lines: 220, format: "ansi" });
      const hash = crypto.createHash("sha256").update(output.text).digest("hex");
      if (!force && this.paneOutputCache.get(paneId) === hash) return;
      this.paneOutputCache.set(paneId, hash);

      const frame = JSON.stringify({
        type: "pane_output",
        paneId,
        format: output.format,
        text: output.text,
        fetchedAt: output.fetchedAt,
      });
      for (const client of this.clients) {
        if (client.subscribedPaneId === paneId) {
          client.sendText(frame);
        }
      }
    } catch {
      // Non-fatal; snapshot loop will reflect closed panes
    }
  }

  async start() {
    await new Promise((resolve, reject) => {
      this.server.once("error", reject);
      this.server.listen(this.config.port, this.config.bindHost, () => {
        this.server.removeListener("error", reject);
        resolve();
      });
    });

    const pollMs = Math.max(500, Number(this.config.pollIntervalMs || 1500));
    const panePollMs = Math.max(400, Number(this.config.activePanePollMs || 800));

    this.pollTimer = setInterval(() => {
      this._pollSnapshot(false);
    }, pollMs);
    this.panePollTimer = setInterval(() => {
      this._pollSubscribedPanes();
    }, panePollMs);
    this.heartbeatTimer = setInterval(() => {
      for (const client of this.clients) {
        client.ping();
      }
    }, 20000);

    return this.address();
  }

  address() {
    const addr = this.server.address();
    if (!addr || typeof addr === "string") {
      return { host: this.config.bindHost, port: this.config.port };
    }
    return { host: addr.address, port: addr.port };
  }

  async stop() {
    if (this.pollTimer) clearInterval(this.pollTimer);
    if (this.panePollTimer) clearInterval(this.panePollTimer);
    if (this.heartbeatTimer) clearInterval(this.heartbeatTimer);
    for (const client of this.clients) {
      client.close(1001, "Host shutting down");
    }
    this.clients.clear();
    this.server.closeIdleConnections?.();
    this.server.closeAllConnections?.();
    await new Promise((resolve) => this.server.close(() => resolve()));
  }
}
