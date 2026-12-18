import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { createDefaultConfig, loadOrCreateConfig } from "../src/config.mjs";
import { getGitStatusAndDiff, isPathWithinRoots, listDirectories } from "../src/fs-git.mjs";
import { HerdrBridge, normalizeHerdrSnapshot } from "../src/herdr.mjs";
import { encodeRFC2047Header, mapAgentStateToNotificationEvent } from "../src/notifier.mjs";
import { buildPairingPayload, encodePairingLink } from "../src/pairing.mjs";
import { encodeQRMatrix, renderQRSVG, renderQRTerminal } from "../src/qr.mjs";
import { PocketCrewHostServer } from "../src/server.mjs";
import { NotificationEngine } from "../src/notifier.mjs";

function makeTempDir(prefix = "pocketcrew-host-test-") {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

function makeMockHerdr() {
  const calls = [];
  let closed = false;
  let renamed = "codex-main";
  let outputText = "\x1b[32m✓ All 12 tests passed\x1b[0m\nReady for next task.";

  const bridge = new HerdrBridge({
    runner: async (args) => {
      calls.push(args);
      const [cmd, sub, arg2] = args;

      if (cmd === "--version") {
        return { stdout: "herdr 0.9.5\n", stderr: "" };
      }
      if (cmd === "status" && sub === "server") {
        return { stdout: "running (pid 1234)\n", stderr: "" };
      }
      if (cmd === "api" && sub === "snapshot") {
        return {
          stdout: JSON.stringify({
            result: {
              type: "session_snapshot",
              snapshot: {
                version: "0.9.5",
                workspaces: [
                  {
                    workspace_id: "ws-1",
                    title: "pocket",
                    cwd: process.cwd(),
                    focused: true,
                    tabs: [
                      {
                        tab_id: "tab-1",
                        title: "Main",
                        panes: [{ pane_id: "pane-1", cwd: process.cwd(), git_branch: "main" }],
                      },
                    ],
                  },
                ],
                agents: closed
                  ? []
                  : [
                      {
                        pane_id: "pane-1",
                        name: renamed,
                        kind: "codex",
                        state: "idle",
                        workspace_id: "ws-1",
                        summary: "Waiting for prompt",
                      },
                    ],
              },
            },
          }),
          stderr: "",
        };
      }
      if (cmd === "agent" && sub === "read") {
        return { stdout: outputText, stderr: "" };
      }
      if (cmd === "agent" && sub === "prompt") {
        if (args[3] === "__BLOCKED__") {
          const err = new Error("Agent is blocked waiting for approval");
          err.stderr = "Agent is blocked waiting for approval";
          throw err;
        }
        outputText += `\nUser: ${args[3]}`;
        return { stdout: "ok\n", stderr: "" };
      }
      if (cmd === "agent" && sub === "send-keys") {
        return { stdout: "ok\n", stderr: "" };
      }
      if (cmd === "agent" && sub === "focus") {
        return { stdout: "ok\n", stderr: "" };
      }
      if (cmd === "agent" && sub === "rename") {
        renamed = args[3];
        return { stdout: "ok\n", stderr: "" };
      }
      if (cmd === "pane" && sub === "close") {
        closed = true;
        return { stdout: "ok\n", stderr: "" };
      }
      if (cmd === "tab" && sub === "create") {
        return { stdout: JSON.stringify({ result: { pane_id: "pane-new-1" } }), stderr: "" };
      }
      if (cmd === "agent" && sub === "start") {
        return { stdout: JSON.stringify({ result: { agent: { pane_id: "pane-new-1" } } }), stderr: "" };
      }
      throw new Error(`Unexpected mock herdr args: ${args.join(" ")}`);
    },
  });

  return { bridge, calls };
}

test("config creates secure defaults and persists overrides", () => {
  const tmp = makeTempDir();
  const env = { POCKETCREW_HOME: tmp };
  const cfg = loadOrCreateConfig({ hostName: "Studio-Mac", port: 48888 }, env);
  assert.equal(cfg.hostName, "Studio-Mac");
  assert.equal(cfg.port, 48888);
  assert.ok(cfg.token.length >= 32);

  const reloaded = loadOrCreateConfig({}, env);
  assert.equal(reloaded.token, cfg.token);
  assert.equal(reloaded.hostName, "Studio-Mac");
});

test("normalizeHerdrSnapshot parses Herdr 0.9.5 envelope with workspace & pane metadata", () => {
  const snap = normalizeHerdrSnapshot({
    result: {
      type: "session_snapshot",
      snapshot: {
        version: "0.9.5",
        workspaces: [
          {
            workspace_id: "w1",
            title: "PocketRepo",
            cwd: "/tmp/pocket",
            focused: true,
            tabs: [{ tab_id: "t1", panes: [{ pane_id: "p1", cwd: "/tmp/pocket", git_branch: "feat/host" }] }],
          },
        ],
        agents: [{ pane_id: "p1", name: "claude-ui", kind: "claude", state: "working", workspace_id: "w1" }],
      },
    },
  });

  assert.equal(snap.version, "0.9.5");
  assert.equal(snap.workspaces.length, 1);
  assert.equal(snap.agents.length, 1);
  assert.equal(snap.agents[0].paneId, "p1");
  assert.equal(snap.agents[0].workspaceLabel, "PocketRepo");
  assert.equal(snap.agents[0].branch, "feat/host");
  assert.equal(snap.agents[0].cwd, "/tmp/pocket");
});

test("fs-git enforces root boundary and lists directories cleanly", async () => {
  const tmp = makeTempDir();
  const repoDir = path.join(tmp, "alpha-repo");
  const plainDir = path.join(tmp, "beta-dir");
  fs.mkdirSync(path.join(repoDir, ".git"), { recursive: true });
  fs.mkdirSync(plainDir, { recursive: true });

  assert.equal(isPathWithinRoots(repoDir, [tmp]), true);
  assert.equal(isPathWithinRoots(path.dirname(tmp), [tmp]), false);

  const listed = listDirectories(tmp, [tmp]);
  assert.equal(listed.rootPath, path.resolve(tmp));
  assert.equal(listed.directories.length, 2);
  // Git repos sorted first
  assert.equal(listed.directories[0].name, "alpha-repo");
  assert.equal(listed.directories[0].isGitRepo, true);
  assert.equal(listed.directories[1].name, "beta-dir");

  const nonGit = await getGitStatusAndDiff(plainDir, [tmp]);
  assert.equal(nonGit.isGitRepo, false);
});

test("normalizeHerdrSnapshot handles Herdr 0.9.5 top-level panes, real title summary, and non-git branch null", () => {
  const tmp = makeTempDir();
  const snap = normalizeHerdrSnapshot({
    result: {
      type: "session_snapshot",
      snapshot: {
        version: "0.9.5",
        workspaces: [{ workspace_id: "w1", label: "~", focused: true }],
        tabs: [{ tab_id: "w1:t1", workspace_id: "w1", label: "Work" }],
        panes: [{ pane_id: "w1:p1", workspace_id: "w1", tab_id: "w1:t1", cwd: tmp, foreground_cwd: tmp }],
        agents: [
          {
            pane_id: "w1:p1",
            workspace_id: "w1",
            name: "codex-abc",
            agent: "codex",
            agent_status: "idle",
            cwd: tmp,
            terminal_title_stripped: "Fixing login bug",
            revision: 7,
          },
        ],
      },
    },
  });

  assert.equal(snap.workspaces[0].cwd, tmp);
  assert.equal(snap.agents[0].summary, "Fixing login bug");
  assert.equal(snap.agents[0].branch, null);
  assert.equal(snap.agents[0].revision, 7);
});

test("pairing payload v2 includes companion port and token", () => {
  const cfg = createDefaultConfig({
    hostName: "Work-PC",
    port: 47821,
    token: "secret-companion-token",
    sshUser: "mist",
  });
  const payload = buildPairingPayload({
    config: cfg,
    host: "100.64.0.10",
    privateKey: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----",
    fingerprint: "SHA256:TestFingerprint",
  });
  assert.equal(payload.v, 2);
  assert.equal(payload.dport, 47821);
  assert.equal(payload.dtoken, "secret-companion-token");

  const link = encodePairingLink(payload);
  assert.ok(link.startsWith("pocketcrew://pair?data="));
  const decoded = JSON.parse(Buffer.from(link.split("data=")[1], "base64url").toString("utf8"));
  assert.equal(decoded.dtoken, "secret-companion-token");
});

test("QR encoder handles long v2 pairing URLs cleanly", () => {
  const longPayload = "pocketcrew://pair?data=" + "A".repeat(720);
  const matrix = encodeQRMatrix(longPayload);
  assert.ok(matrix.version >= 10 && matrix.version <= 25);
  assert.equal(matrix.size, matrix.version * 4 + 17);

  const term = renderQRTerminal(longPayload);
  assert.ok(term.includes("█") || term.includes("▀") || term.includes("▄"));

  const svg = renderQRSVG(longPayload);
  assert.ok(svg.startsWith("<svg "));
  assert.ok(svg.includes("</svg>"));
});

test("PocketCrewHostServer serves authenticated REST endpoints and real-time WebSocket stream", async () => {
  const tmp = makeTempDir();
  const { bridge } = makeMockHerdr();
  const cfg = createDefaultConfig({
    hostName: "Test-Mac",
    port: 0,
    token: "test-bearer-token-1234567890",
    allowedRoots: [tmp, process.cwd()],
    pollIntervalMs: 500,
    activePanePollMs: 400,
  });

  const server = new PocketCrewHostServer(cfg, { herdr: bridge });
  const addr = await server.start();
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  const headers = { Authorization: `Bearer ${cfg.token}` };

  try {
    // 1. Unauthenticated ping works; protected endpoints reject 401
    const pingRes = await fetch(`${baseUrl}/ping`);
    assert.equal(pingRes.status, 200);
    await pingRes.text();
    const unauthRes = await fetch(`${baseUrl}/v1/snapshot`);
    assert.equal(unauthRes.status, 401);
    await unauthRes.text();

    // 2. Snapshot + ANSI output
    const snapRes = await fetch(`${baseUrl}/v1/snapshot`, { headers });
    assert.equal(snapRes.status, 200);
    const snap = await snapRes.json();
    assert.equal(snap.agents.length, 1);
    assert.equal(snap.agents[0].paneId, "pane-1");

    const outRes = await fetch(`${baseUrl}/v1/agents/pane-1/output?format=ansi`, { headers });
    assert.equal(outRes.status, 200);
    const out = await outRes.json();
    assert.ok(out.text.includes("\x1b[32m"));

    // 3. Blocked prompt returns 409 AGENT_BLOCKED
    const blockedRes = await fetch(`${baseUrl}/v1/agents/pane-1/prompt`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ prompt: "__BLOCKED__" }),
    });
    assert.equal(blockedRes.status, 409);
    await blockedRes.text();

    // 4. Rename + Launch + WebSocket subscription
    const renameRes = await fetch(`${baseUrl}/v1/agents/pane-1/rename`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ name: "codex-renamed" }),
    });
    assert.equal(renameRes.status, 200);
    await renameRes.text();

    const launchRes = await fetch(`${baseUrl}/v1/agents`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ name: "claude-fix", kind: "claude", workspaceId: "ws-1" }),
    });
    assert.equal(launchRes.status, 201);
    const launched = await launchRes.json();
    assert.equal(launched.paneId, "pane-new-1");

    // 5. WebSocket real-time events test using Node's native RFC 6455 WebSocket client
    const wsEvents = await new Promise((resolve, reject) => {
      const received = [];
      const ws = new WebSocket(`ws://127.0.0.1:${addr.port}/v1/events?token=${encodeURIComponent(cfg.token)}`);
      const timer = setTimeout(() => {
        ws.close();
        reject(new Error(`WS timeout, got: ${JSON.stringify(received)}`));
      }, 4000);
      ws.onmessage = (event) => {
        const msg = JSON.parse(String(event.data));
        received.push(msg);
        if (msg.type === "hello") {
          ws.send(JSON.stringify({ type: "subscribe_pane", paneId: "pane-1" }));
        }
        if (received.some((m) => m.type === "snapshot") && received.some((m) => m.type === "pane_output")) {
          clearTimeout(timer);
          ws.close();
          resolve(received);
        }
      };
      ws.onerror = (err) => {
        clearTimeout(timer);
        reject(err);
      };
    });

    assert.ok(wsEvents.some((e) => e.type === "hello"));
    assert.ok(wsEvents.some((e) => e.type === "snapshot"));
    assert.ok(wsEvents.some((e) => e.type === "pane_output" && e.paneId === "pane-1"));

    // 6. Close agent pane via DELETE
    const closeRes = await fetch(`${baseUrl}/v1/agents/pane-1`, { method: "DELETE", headers });
    assert.equal(closeRes.status, 200);
    await closeRes.text();
    const snapAfter = await (await fetch(`${baseUrl}/v1/snapshot`, { headers })).json();
    assert.equal(snapAfter.agents.length, 0);
  } finally {
    await server.stop();
  }
});

test("PocketCrewHostServer browses, previews, and downloads files within allowed roots", async () => {
  const tmp = makeTempDir();
  const textPath = path.join(tmp, "alpha.txt");
  const binaryPath = path.join(tmp, "binary.bin");
  const oversizedPath = path.join(tmp, "oversized.dat");
  fs.writeFileSync(textPath, "hello world\\nsecond line", "utf8");
  fs.writeFileSync(binaryPath, Buffer.from([0x00, 0x01, 0x02, 0xff, 0x10]));
  fs.writeFileSync(oversizedPath, Buffer.from([0x01]));
  fs.truncateSync(oversizedPath, 26_214_401);

  const cfg = createDefaultConfig({
    hostName: "File-Test",
    port: 0,
    token: "{{SECRET_fs_test_token}}",
    allowedRoots: [tmp],
  });
  const server = new PocketCrewHostServer(cfg, { herdr: makeMockHerdr().bridge });
  const addr = await server.start();
  const baseUrl = "http://127.0.0.1:" + addr.port;
  const headers = { Authorization: "Bearer " + cfg.token };
  const queryPath = (filePath) => encodeURIComponent(filePath);

  try {
    const unauth = await fetch(baseUrl + "/v1/fs/list?path=" + queryPath(tmp));
    assert.equal(unauth.status, 401);
    await unauth.text();

    const legacyListRes = await fetch(baseUrl + "/v1/fs/list?path=" + queryPath(tmp), { headers });
    assert.equal(legacyListRes.status, 200);
    const legacyList = await legacyListRes.json();
    assert.equal(Object.hasOwn(legacyList, "files"), false);

    const listRes = await fetch(baseUrl + "/v1/fs/list?path=" + queryPath(tmp) + "&includeFiles=1", { headers });
    assert.equal(listRes.status, 200);
    const listing = await listRes.json();
    assert.deepEqual(listing.files.map((file) => file.name), ["alpha.txt", "binary.bin", "oversized.dat"]);
    assert.equal(listing.files[0].isBinary, false);
    assert.equal(listing.files[1].isBinary, true);
    assert.equal(listing.files[0].size, Buffer.byteLength("hello world\\nsecond line"));
    assert.ok(listing.files[0].modifiedAt);

    const previewRes = await fetch(
      baseUrl + "/v1/fs/read?path=" + queryPath(textPath) + "&maxBytes=5",
      { headers }
    );
    assert.equal(previewRes.status, 200);
    const preview = await previewRes.json();
    assert.deepEqual(preview, {
      path: textPath,
      name: "alpha.txt",
      size: Buffer.byteLength("hello world\\nsecond line"),
      truncated: true,
      isBinary: false,
      mimeType: "text/plain; charset=utf-8",
      content: "hello",
    });

    const binaryPreviewRes = await fetch(baseUrl + "/v1/fs/read?path=" + queryPath(binaryPath), { headers });
    assert.equal(binaryPreviewRes.status, 200);
    const binaryPreview = await binaryPreviewRes.json();
    assert.equal(binaryPreview.isBinary, true);
    assert.equal(binaryPreview.content, null);

    const downloadRes = await fetch(baseUrl + "/v1/fs/download?path=" + queryPath(textPath), { headers });
    assert.equal(downloadRes.status, 200);
    assert.equal(downloadRes.headers.get("content-type"), "text/plain; charset=utf-8");
    assert.equal(downloadRes.headers.get("content-disposition"), 'attachment; filename="alpha.txt"');
    assert.equal(Number(downloadRes.headers.get("content-length")), Buffer.byteLength("hello world\\nsecond line"));
    assert.equal(Buffer.from(await downloadRes.arrayBuffer()).toString("utf8"), "hello world\\nsecond line");

    const traversalRes = await fetch(
      baseUrl + "/v1/fs/read?path=" + queryPath(path.join(tmp, "..", "outside.txt")),
      { headers }
    );
    assert.equal(traversalRes.status, 403);
    await traversalRes.text();

    const directoryRes = await fetch(baseUrl + "/v1/fs/read?path=" + queryPath(tmp), { headers });
    assert.equal(directoryRes.status, 400);
    await directoryRes.text();

    const downloadDirectoryRes = await fetch(baseUrl + "/v1/fs/download?path=" + queryPath(tmp), { headers });
    assert.equal(downloadDirectoryRes.status, 400);
    await downloadDirectoryRes.text();

    const missingRes = await fetch(baseUrl + "/v1/fs/download?path=" + queryPath(path.join(tmp, "missing.txt")), { headers });
    assert.equal(missingRes.status, 404);
    await missingRes.text();

    const readMissingRes = await fetch(baseUrl + "/v1/fs/read?path=" + queryPath(path.join(tmp, "missing.txt")), { headers });
    assert.equal(readMissingRes.status, 404);
    await readMissingRes.text();

    const missingPathRes = await fetch(baseUrl + "/v1/fs/read", { headers });
    assert.equal(missingPathRes.status, 400);
    await missingPathRes.text();

    const oversizedRes = await fetch(baseUrl + "/v1/fs/download?path=" + queryPath(oversizedPath), { headers });
    assert.equal(oversizedRes.status, 413);
    await oversizedRes.text();
  } finally {
    await server.stop();
  }
});

test("PocketCrewHostServer uploads files safely and enforces the binary size limit", async () => {
  const root = makeTempDir(); const outside = makeTempDir(); const stateDir = makeTempDir();
  const cfg = createDefaultConfig({ port: 0, token: "upload-token", allowedRoots: [root] });
  const server = new PocketCrewHostServer(cfg, { herdr: makeMockHerdr().bridge, stateDir });
  const addr = await server.start(); const base = `http://127.0.0.1:${addr.port}/v1/fs/upload`;
  const headers = { Authorization: `Bearer ${cfg.token}`, "Content-Type": "application/octet-stream" };
  const query = (dir, name, overwrite) => `${base}?dir=${encodeURIComponent(dir)}&name=${encodeURIComponent(name)}${overwrite ? "&overwrite=1" : ""}`;
  try {
    const unauth = await fetch(query(root, "unauth.bin"), { method: "POST", body: "x" });
    assert.equal(unauth.status, 401); await unauth.text();
    const uploaded = await fetch(query(root, "payload.bin"), { method: "POST", headers, body: Buffer.from([0, 1, 255, 4]) });
    assert.equal(uploaded.status, 201);
    const info = await uploaded.json(); assert.equal(info.path, path.join(root, "payload.bin")); assert.equal(info.size, 4); assert.equal(info.overwritten, false); assert.ok(info.modifiedAt);
    assert.deepEqual(fs.readFileSync(info.path), Buffer.from([0, 1, 255, 4]));
    const defaultDir = await fetch(`${base}?name=default-root.bin`, { method: "POST", headers, body: "root" });
    assert.equal(defaultDir.status, 201); assert.equal((await defaultDir.json()).path, path.join(root, "default-root.bin"));
    const conflict = await fetch(query(root, "payload.bin"), { method: "POST", headers, body: "next" });
    assert.equal(conflict.status, 409); assert.equal((await conflict.json()).code, "FILE_EXISTS");
    const overwrite = await fetch(query(root, "payload.bin", true), { method: "POST", headers, body: "next" });
    assert.equal(overwrite.status, 201); assert.equal((await overwrite.json()).overwritten, true); assert.equal(fs.readFileSync(path.join(root, "payload.bin"), "utf8"), "next");
    const invalid = await fetch(query(root, ".."), { method: "POST", headers, body: "x" });
    assert.equal(invalid.status, 400); assert.equal((await invalid.json()).code, "INVALID_FILENAME");
    const traversal = await fetch(query(path.join(root, "..", path.basename(outside)), "escape.bin"), { method: "POST", headers, body: "x" });
    assert.equal(traversal.status, 403); assert.equal((await traversal.json()).code, "FORBIDDEN_PATH");
    const tooLarge = await fetch(query(root, "huge.bin"), { method: "POST", headers, body: Buffer.alloc(26_214_401) });
    assert.equal(tooLarge.status, 413); assert.equal((await tooLarge.json()).code, "FILE_TOO_LARGE");
  } finally { await server.stop(); fs.rmSync(root, { recursive: true, force: true }); fs.rmSync(outside, { recursive: true, force: true }); fs.rmSync(stateDir, { recursive: true, force: true }); }
});

test("notification routes persist redacted config and deliver test and transition notifications with cooldown", async () => {
  const stateDir = makeTempDir(); const received = [];
  const mock = http.createServer(async (req, res) => { const chunks = []; for await (const chunk of req) chunks.push(chunk); received.push({ url: req.url, headers: req.headers, body: Buffer.concat(chunks).toString("utf8") }); res.writeHead(204); res.end(); });
  await new Promise((resolve) => mock.listen(0, "127.0.0.1", resolve));
  let state = "idle";
  const herdr = { getSnapshot: async () => ({ version: "test", workspaces: [], agents: [{ paneId: "session-1", sessionId: "session-1", name: "agent", state, summary: "summary" }] }) };
  const cfg = createDefaultConfig({ port: 0, token: "notify-token", allowedRoots: [stateDir] });
  const engine = new NotificationEngine(stateDir);
  const server = new PocketCrewHostServer(cfg, { herdr, stateDir, notifier: engine });
  const addr = await server.start(); const base = `http://127.0.0.1:${addr.port}`; const headers = { Authorization: `Bearer ${cfg.token}`, "Content-Type": "application/json" };
  const mockUrl = `http://127.0.0.1:${mock.address().port}/hook`;
  try {
    const initial = await fetch(base + "/v1/notifications/config", { headers }); const initialConfig = await initial.json();
    assert.equal(initial.status, 200); assert.equal(initialConfig.bearerToken, ""); assert.equal(initialConfig.hasBearerToken, false);
    const invalid = await fetch(base + "/v1/notifications/config", { method: "POST", headers, body: JSON.stringify({ provider: "bad" }) });
    assert.equal(invalid.status, 400);
    const saved = await fetch(base + "/v1/notifications/config", { method: "POST", headers, body: JSON.stringify({ enabled: true, provider: "webhook", endpointUrl: mockUrl, bearerToken: "secret", events: ["needs_approval", "completed"], cooldownSeconds: 60 }) });
    assert.equal(saved.status, 200); const safe = await saved.json(); assert.equal(safe.bearerToken, ""); assert.equal(safe.hasBearerToken, true);
    assert.equal(JSON.parse(fs.readFileSync(path.join(stateDir, "notifications.json"), "utf8")).bearerToken, "secret");
    const retained = await fetch(base + "/v1/notifications/config", { method: "POST", headers, body: JSON.stringify({ cooldownSeconds: 0 }) });
    assert.equal((await retained.json()).hasBearerToken, true);
    const resetCooldown = await fetch(base + "/v1/notifications/config", { method: "POST", headers, body: JSON.stringify({ cooldownSeconds: 60 }) });
    await resetCooldown.json();
    const testSend = await fetch(base + "/v1/notifications/test", { method: "POST", headers, body: JSON.stringify({ title: "Hello", body: "World" }) });
    assert.equal(testSend.status, 200); assert.equal((await testSend.json()).ok, true);
    assert.deepEqual(JSON.parse(received[0].body), { title: "Hello", body: "World", event: "test", sessionId: null });
    assert.equal(received[0].headers.authorization, "Bearer secret");
    state = "idle"; await server._pollSnapshot(true);
    state = "needs_approval"; await server._pollSnapshot(true);
    await new Promise((resolve) => setTimeout(resolve, 30));
    state = "idle"; await server._pollSnapshot(true);
    state = "needs_approval"; await server._pollSnapshot(true);
    state = "completed"; await server._pollSnapshot(true);
    await new Promise((resolve) => setTimeout(resolve, 30));
    assert.equal(received.filter((item) => JSON.parse(item.body).event === "needs_approval").length, 1);
    assert.equal(received.filter((item) => JSON.parse(item.body).event === "completed").length, 1);
    const after = new NotificationEngine(stateDir); assert.equal(after.publicConfig().hasBearerToken, true);
    const cleared = await fetch(base + "/v1/notifications/config", { method: "POST", headers, body: JSON.stringify({ clearBearerToken: true }) });
    assert.equal((await cleared.json()).hasBearerToken, false);
  } finally { await server.stop(); await new Promise((resolve) => mock.close(resolve)); fs.rmSync(stateDir, { recursive: true, force: true }); }
});

test("PocketCrewHostServer rejects malformed and oversized JSON requests with structured errors", async () => {
  const tmp = makeTempDir();
  const { bridge } = makeMockHerdr();
  const cfg = createDefaultConfig({
    hostName: "Body-Test",
    port: 0,
    token: "{{SECRET_body_test_token}}",
    allowedRoots: [tmp],
  });
  const server = new PocketCrewHostServer(cfg, { herdr: bridge });
  const addr = await server.start();
  const baseUrl = "http://127.0.0.1:" + addr.port;
  const headers = { Authorization: "Bearer " + cfg.token, "Content-Type": "application/json" };

  try {
    const malformed = await fetch(baseUrl + "/v1/agents/pane-1/prompt", {
      method: "POST",
      headers,
      body: "{ definitely-not-json",
    });
    assert.equal(malformed.status, 400);
    assert.deepEqual(await malformed.json(), { error: "Invalid JSON request body", code: "INVALID_JSON" });

    const arrayBody = await fetch(baseUrl + "/v1/agents/pane-1/prompt", {
      method: "POST",
      headers,
      body: "[]",
    });
    assert.equal(arrayBody.status, 400);
    assert.deepEqual(await arrayBody.json(), { error: "JSON request body must be an object", code: "INVALID_JSON_BODY" });

    const oversized = await fetch(baseUrl + "/v1/agents/pane-1/prompt", {
      method: "POST",
      headers,
      body: JSON.stringify({ prompt: "x".repeat(1_100_000) }),
    });
    assert.equal(oversized.status, 413);
    assert.deepEqual(await oversized.json(), { error: "Request body too large", code: "REQUEST_BODY_TOO_LARGE" });
  } finally {
    await server.stop();
  }
});

test("notifier maps real Herdr states and RFC-2047 encodes Chinese ntfy titles", () => {
  assert.equal(mapAgentStateToNotificationEvent("blocked"), "needs_approval");
  assert.equal(mapAgentStateToNotificationEvent("waiting"), "needs_approval");
  assert.equal(mapAgentStateToNotificationEvent("needs_input"), "needs_approval");
  assert.equal(mapAgentStateToNotificationEvent("done"), "completed");
  assert.equal(mapAgentStateToNotificationEvent("failed"), "error");
  assert.equal(mapAgentStateToNotificationEvent("working"), null);

  assert.equal(encodeRFC2047Header("PocketCrew"), "PocketCrew");
  const encoded = encodeRFC2047Header("PocketCrew 测试通知");
  assert.ok(encoded.startsWith("=?UTF-8?B?") && encoded.endsWith("?="));
  assert.ok(/^[\x20-\x7e]+$/.test(encoded));
  const decoded = Buffer.from(encoded.slice(10, -2), "base64").toString("utf8");
  assert.equal(decoded, "PocketCrew 测试通知");
});

test("PocketCrewHostServer rejects unauthorized WebSocket upgrades and cleans clients on close", async () => {

  const tmp = makeTempDir();
  const { bridge } = makeMockHerdr();
  const cfg = createDefaultConfig({
    hostName: "WebSocket-Test",
    port: 0,
    token: "{{SECRET_ws_test_token}}",
    allowedRoots: [tmp],
    pollIntervalMs: 500,
    activePanePollMs: 400,
  });
  const server = new PocketCrewHostServer(cfg, { herdr: bridge });
  const addr = await server.start();

  const unauthorized = await new Promise((resolve, reject) => {
    const socket = net.connect(addr.port, "127.0.0.1");
    let data = "";
    const timer = setTimeout(() => {
      socket.destroy();
      reject(new Error("unauthorized WebSocket upgrade timed out"));
    }, 2000);
    socket.on("connect", () => {
      socket.write([
        "GET /v1/events?token=wrong HTTP/1.1",
        "Host: 127.0.0.1",
        "Connection: Upgrade",
        "Upgrade: websocket",
        "Sec-WebSocket-Version: 13",
        "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
        "",
        "",
      ].join("\r\n"));
    });
    socket.on("data", (chunk) => {
      data += chunk.toString("utf8");
      if (data.includes("401 Unauthorized")) {
        clearTimeout(timer);
        resolve(data);
        socket.destroy();
      }
    });
    socket.on("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
  });
  assert.match(unauthorized, /401 Unauthorized/);

  try {
    const wsEvents = await new Promise((resolve, reject) => {
      const received = [];
      const ws = new WebSocket("ws://127.0.0.1:" + addr.port + "/v1/events?token=" + encodeURIComponent(cfg.token));
      const timer = setTimeout(() => {
        ws.close();
        reject(new Error("authorized WebSocket timed out"));
      }, 4000);
      ws.onmessage = (event) => {
        const msg = JSON.parse(String(event.data));
        received.push(msg);
        if (msg.type === "hello") ws.send(JSON.stringify({ type: "subscribe_pane", paneId: "pane-1" }));
        if (received.some((m) => m.type === "pane_output")) {
          clearTimeout(timer);
          ws.close();
          resolve({ received, ws });
        }
      };
      ws.onerror = (error) => {
        clearTimeout(timer);
        reject(error);
      };
    });
    assert.ok(wsEvents.received.some((event) => event.type === "hello"));
    assert.ok(wsEvents.received.some((event) => event.type === "pane_output"));

    await new Promise((resolve) => setTimeout(resolve, 50));
    assert.equal(server.clients.size, 0);
  } finally {
    await server.stop();
    assert.equal(server.clients.size, 0);
    assert.equal(server.pendingTimers.size, 0);
  }
});
