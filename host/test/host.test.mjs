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
import { buildPairingPayload, encodePairingLink } from "../src/pairing.mjs";
import { encodeQRMatrix, renderQRSVG, renderQRTerminal } from "../src/qr.mjs";
import { PocketCrewHostServer } from "../src/server.mjs";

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
