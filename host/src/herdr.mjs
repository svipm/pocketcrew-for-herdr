import { execFile } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

const VALID_AGENT_NAME = /^[a-z][a-z0-9_-]{0,31}$/;

const SUPPORTED_AGENT_KINDS = new Set([
  "codex",
  "claude",
  "agy",
  "antigravity",
  "gemini",
  "opencode",
  "cursor",
  "amp",
  "grok",
]);

function augmentedEnv() {
  const env = { ...process.env };
  const sep = process.platform === "win32" ? ";" : ":";
  const current = env.PATH || env.Path || "";
  const home = os.homedir();
  const extras =
    process.platform === "win32"
      ? [
          path.join(home, ".local", "bin"),
          path.join(home, ".cargo", "bin"),
          path.join(home, "AppData", "Local", "Programs", "herdr"),
          path.join(home, "AppData", "Local", "Programs", "herdr-core"),
        ]
      : [
          path.join(home, ".local", "bin"),
          path.join(home, ".cargo", "bin"),
          "/opt/homebrew/bin",
          "/usr/local/bin",
          "/usr/bin",
          "/bin",
        ];

  const merged = [...extras, ...current.split(sep).filter(Boolean)];
  const deduped = [...new Set(merged)].join(sep);
  env.PATH = deduped;
  if (process.platform === "win32") {
    env.Path = deduped;
  }
  return env;
}

export function resolveHerdrBinary(configured = "herdr") {
  const trimmed = String(configured || "herdr").trim();
  if (trimmed && (path.isAbsolute(trimmed) || trimmed.includes(path.sep) || trimmed.includes("/"))) {
    return trimmed;
  }

  const exeNames = process.platform === "win32" ? [`${trimmed}.exe`, trimmed] : [trimmed];
  const env = augmentedEnv();
  const sep = process.platform === "win32" ? ";" : ":";
  for (const dir of (env.PATH || "").split(sep)) {
    if (!dir) continue;
    for (const name of exeNames) {
      const candidate = path.join(dir, name);
      if (fs.existsSync(candidate)) {
        return candidate;
      }
    }
  }
  return trimmed || "herdr";
}

export function isValidAgentName(name) {
  return VALID_AGENT_NAME.test(String(name || "").trim());
}

export class HerdrBridge {
  constructor(options = {}) {
    this.configuredCommand = options.herdrCommand || "herdr";
    this.runner = options.runner || null;
  }

  get binary() {
    return resolveHerdrBinary(this.configuredCommand);
  }

  async exec(args, timeoutMs = 15000) {
    const timeout = Number.isFinite(Number(timeoutMs)) && Number(timeoutMs) > 0 ? Number(timeoutMs) : 15000;
    if (this.runner) {
      let timer;
      try {
        return await Promise.race([
          Promise.resolve().then(() => this.runner(args, timeout)),
          new Promise((_, reject) => {
            timer = setTimeout(() => {
              const timeoutError = new Error("herdr command timed out");
              timeoutError.code = "ETIMEDOUT";
              timeoutError.killed = true;
              reject(timeoutError);
            }, timeout);
          }),
        ]);
      } finally {
        if (timer) clearTimeout(timer);
      }
    }
    try {
      const { stdout, stderr } = await execFileAsync(this.binary, args, {
        env: augmentedEnv(),
        timeout,
        maxBuffer: 8 * 1024 * 1024,
        encoding: "utf8",
        killSignal: "SIGTERM",
        windowsHide: true,
      });
      return { stdout: String(stdout ?? ""), stderr: String(stderr ?? "") };
    } catch (error) {
      const stderr = String(error?.stderr || error?.message || "").trim();
      const stdout = String(error?.stdout || "").trim();
      const wrapped = new Error(stderr || stdout || `herdr ${args.join(" ")} failed`);
      wrapped.code = error?.code;
      wrapped.stderr = stderr;
      wrapped.stdout = stdout;
      throw wrapped;
    }
  }

  async getVersion() {
    try {
      const { stdout } = await this.exec(["--version"], 5000);
      return stdout.trim() || null;
    } catch {
      return null;
    }
  }

  async getServerStatus() {
    try {
      const { stdout } = await this.exec(["status", "server"], 5000);
      const detail = stdout.trim();
      const lower = detail.toLowerCase();
      const ok = !lower.includes("not running") && !lower.includes("stopped") && !lower.includes("offline");
      return { ok, detail };
    } catch (error) {
      return { ok: false, detail: error.message };
    }
  }

  async getSnapshot() {
    const { stdout } = await this.exec(["api", "snapshot"], 12000);
    return normalizeHerdrSnapshot(parseJSONOutput(stdout));
  }

  async readAgentOutput(paneId, { lines = 200, format = "ansi", source = "recent-unwrapped" } = {}) {
    const safeLines = Math.max(10, Math.min(Number(lines) || 200, 1000));
    const safeFormat = format === "text" ? "text" : "ansi";
    const safeSource = ["visible", "recent", "recent-unwrapped", "detection"].includes(source)
      ? source
      : "recent-unwrapped";
    const { stdout } = await this.exec(
      ["agent", "read", String(paneId), "--source", safeSource, "--lines", String(safeLines), "--format", safeFormat],
      12000
    );
    return {
      paneId: String(paneId),
      format: safeFormat,
      lines: safeLines,
      text: stdout,
      fetchedAt: new Date().toISOString(),
    };
  }

  async sendPrompt(paneId, prompt) {
    const text = String(prompt ?? "");
    if (!text.trim()) {
      throw new Error("Prompt cannot be empty");
    }
    try {
      await this.exec(["agent", "prompt", String(paneId), text], 20000);
      return { ok: true };
    } catch (error) {
      const msg = String(error.stderr || error.message || "");
      if (isBlockedMessage(msg)) {
        const blocked = new Error(msg);
        blocked.statusCode = 409;
        blocked.code = "AGENT_BLOCKED";
        throw blocked;
      }
      throw error;
    }
  }

  async sendKeys(paneId, keys) {
    const list = Array.isArray(keys) ? keys.map(String).filter(Boolean) : [];
    if (list.length === 0) {
      throw new Error("Keys cannot be empty");
    }
    await this.exec(["agent", "send-keys", String(paneId), ...list], 10000);
    return { ok: true };
  }

  async sendLiteralText(paneId, text) {
    const raw = String(text ?? "");
    if (!raw) return { ok: true };
    await this.exec(["pane", "send-text", String(paneId), raw], 10000);
    return { ok: true };
  }

  async focusAgent(paneId) {
    await this.exec(["agent", "focus", String(paneId)], 8000);
    return { ok: true };
  }

  async renameAgent(paneId, name) {
    const trimmed = String(name || "").trim();
    if (!isValidAgentName(trimmed)) {
      const err = new Error("Agent name must start with a lowercase letter and use only [a-z0-9_-] (max 32 chars)");
      err.statusCode = 400;
      throw err;
    }
    await this.exec(["agent", "rename", String(paneId), trimmed], 10000);
    return { ok: true, name: trimmed };
  }

  async closeAgent(paneId) {
    await this.exec(["pane", "close", String(paneId)], 10000);
    return { ok: true, paneId: String(paneId) };
  }

  async launchAgent({ name, kind, workspaceId, cwd, initialPrompt }) {
    const trimmedName = String(name || "").trim();
    if (!isValidAgentName(trimmedName)) {
      const err = new Error("Invalid agent name");
      err.statusCode = 400;
      throw err;
    }
    const normalizedKind = String(kind || "codex").trim().toLowerCase();
    if (!SUPPORTED_AGENT_KINDS.has(normalizedKind)) {
      const err = new Error(`Unsupported agent kind: ${normalizedKind}`);
      err.statusCode = 400;
      throw err;
    }
    const cliKind = normalizedKind === "antigravity" ? "agy" : normalizedKind;

    const createArgs = workspaceId
      ? ["tab", "create", "--workspace", String(workspaceId), "--no-focus"]
      : ["workspace", "create", "--no-focus"];
    if (cwd && String(cwd).trim()) {
      createArgs.push("--cwd", String(cwd).trim());
    }

    const { stdout: createStdout } = await this.exec(createArgs, 20000);
    const createdPaneId = extractPaneId(parseJSONOutput(createStdout));
    if (!createdPaneId) {
      throw new Error("Herdr did not return a pane_id when creating tab/workspace");
    }

    const { stdout: startStdout } = await this.exec(
      ["agent", "start", trimmedName, "--kind", cliKind, "--pane", createdPaneId, "--timeout", "30000"],
      40000
    );

    let startedPaneId = createdPaneId;
    try {
      const parsedStart = parseJSONOutput(startStdout);
      startedPaneId = extractPaneId(parsedStart) || createdPaneId;
    } catch {
      // Fallback to createdPaneId
    }

    if (initialPrompt && String(initialPrompt).trim()) {
      await this.exec(["agent", "prompt", startedPaneId, String(initialPrompt).trim()], 20000);
    }

    return {
      ok: true,
      paneId: startedPaneId,
      name: trimmedName,
      kind: cliKind,
    };
  }
}

function parseJSONOutput(raw) {
  const trimmed = String(raw || "").trim();
  try {
    return JSON.parse(trimmed);
  } catch {
    const start = trimmed.indexOf("{");
    const end = trimmed.lastIndexOf("}");
    if (start >= 0 && end > start) {
      return JSON.parse(trimmed.slice(start, end + 1));
    }
    throw new Error("Invalid JSON output from Herdr CLI");
  }
}

function isBlockedMessage(stderr) {
  const lower = String(stderr || "").toLowerCase();
  return (
    lower.includes("blocked") ||
    lower.includes("approval") ||
    lower.includes("confirm") ||
    lower.includes("waiting for user") ||
    lower.includes("needs_input")
  );
}

function extractPaneId(payload) {
  if (!payload || typeof payload !== "object") return null;
  if (typeof payload.pane_id === "string") return payload.pane_id;
  if (typeof payload.paneId === "string") return payload.paneId;
  if (payload.result) {
    return extractPaneId(payload.result);
  }
  if (payload.agent) {
    return extractPaneId(payload.agent);
  }
  if (payload.tab) {
    return extractPaneId(payload.tab);
  }
  if (payload.workspace) {
    return extractPaneId(payload.workspace);
  }
  return null;
}

function readGitBranchFast(dirPath) {
  if (!dirPath || typeof dirPath !== "string") return null;
  let current = dirPath;
  for (let depth = 0; depth < 6; depth++) {
    const dotGit = path.join(current, ".git");
    try {
      if (fs.existsSync(dotGit)) {
        let headPath = path.join(dotGit, "HEAD");
        const stat = fs.statSync(dotGit);
        if (stat.isFile()) {
          // Git worktree or submodule pointer: "gitdir: ..."
          const pointer = fs.readFileSync(dotGit, "utf8").trim();
          const match = pointer.match(/^gitdir:\s*(.+)$/i);
          if (match) {
            const gitDir = path.resolve(current, match[1].trim());
            headPath = path.join(gitDir, "HEAD");
          }
        }
        if (fs.existsSync(headPath)) {
          const head = fs.readFileSync(headPath, "utf8").trim();
          if (head.startsWith("ref: refs/heads/")) {
            return head.slice("ref: refs/heads/".length);
          }
          if (head.length >= 7) {
            return head.slice(0, 7);
          }
        }
        return null;
      }
    } catch {
      return null;
    }
    const parent = path.dirname(current);
    if (parent === current) break;
    current = parent;
  }
  return null;
}

export function normalizeHerdrSnapshot(raw) {
  const root = raw?.result?.snapshot || raw?.snapshot || raw?.result || raw || {};
  const version = root.version || raw?.result?.version || raw?.version || "unknown";
  const workspacesRaw = Array.isArray(root.workspaces) ? root.workspaces : [];
  const agentsRaw = Array.isArray(root.agents) ? root.agents : [];
  const topTabsRaw = Array.isArray(root.tabs) ? root.tabs : [];
  const topPanesRaw = Array.isArray(root.panes) ? root.panes : [];

  const tabMeta = new Map();
  for (const tab of topTabsRaw) {
    const tid = String(tab.tab_id ?? tab.id ?? "");
    if (!tid) continue;
    tabMeta.set(tid, {
      workspaceId: String(tab.workspace_id ?? ""),
      label: tab.label || tab.title || null,
      number: tab.number ?? null,
    });
  }

  // Collect pane metadata from both Herdr 0.9.5 top-level `panes` AND nested `workspaces[].tabs[].panes[]`
  const paneMeta = new Map();
  const workspaceCwdHint = new Map();

  for (const pane of topPanesRaw) {
    const pid = String(pane.pane_id ?? pane.id ?? "");
    if (!pid) continue;
    const wsId = String(pane.workspace_id ?? "");
    const tid = String(pane.tab_id ?? "");
    const cwd = pane.foreground_cwd || pane.cwd || null;
    if (wsId && cwd && !workspaceCwdHint.has(wsId)) {
      workspaceCwdHint.set(wsId, cwd);
    }
    paneMeta.set(pid, {
      workspaceId: wsId,
      tabId: tid,
      tabTitle: tabMeta.get(tid)?.label || null,
      cwd,
      title: pane.terminal_title_stripped || pane.terminal_title || pane.title || tabMeta.get(tid)?.label || null,
      branch: pane.git_branch || null,
    });
  }

  for (const ws of workspacesRaw) {
    const wsId = String(ws.workspace_id ?? ws.id ?? "");
    const tabs = Array.isArray(ws.tabs) ? ws.tabs : [];
    for (const tab of tabs) {
      const panes = Array.isArray(tab.panes) ? tab.panes : [];
      for (const pane of panes) {
        const pid = String(pane.pane_id ?? pane.id ?? "");
        if (!pid) continue;
        const cwd = pane.foreground_cwd || pane.cwd || tab.cwd || ws.cwd || null;
        if (wsId && cwd && !workspaceCwdHint.has(wsId)) {
          workspaceCwdHint.set(wsId, cwd);
        }
        paneMeta.set(pid, {
          workspaceId: wsId,
          tabId: String(tab.tab_id ?? tab.id ?? ""),
          tabTitle: tab.title || tab.label || null,
          cwd,
          title: pane.terminal_title_stripped || pane.title || tab.title || tab.label || null,
          branch: pane.git_branch || ws.git_branch || null,
        });
      }
    }
  }

  const workspaceMap = new Map();
  const workspaces = workspacesRaw.map((ws) => {
    const id = String(ws.workspace_id ?? ws.id ?? "");
    const title = ws.title || ws.name || ws.label || id;
    const cwd = ws.cwd || ws.root_dir || workspaceCwdHint.get(id) || null;
    const normalized = {
      workspaceId: id,
      title,
      cwd,
      focused: Boolean(ws.focused),
    };
    workspaceMap.set(id, normalized);
    return normalized;
  });

  const agents = agentsRaw.map((ag) => {
    const paneId = String(ag.pane_id ?? ag.paneId ?? ag.id ?? "");
    const meta = paneMeta.get(paneId) || {};
    const workspaceId = String(ag.workspace_id ?? ag.workspaceId ?? meta.workspaceId ?? "");
    const ws = workspaceMap.get(workspaceId);
    const cwd = ag.foreground_cwd || ag.cwd || meta.cwd || ws?.cwd || null;
    const state = String(ag.agent_status ?? ag.state ?? ag.status ?? ag.program_state ?? "unknown");
    const kind = String(ag.display_agent ?? ag.agent ?? ag.kind ?? ag.program ?? "agent");
    const name = String(ag.name ?? ag.title ?? meta.title ?? paneId);
    const terminalTitle = String(ag.terminal_title_stripped || ag.terminal_title || "").trim();
    const repository = ag.repository || (cwd ? path.basename(cwd) : ws?.title || "Workspace");
    const detectedBranch = ag.branch || ag.git_branch || meta.branch || readGitBranchFast(cwd);
    const summary =
      ag.summary ||
      ag.detail ||
      ag.last_message ||
      ag.reason ||
      (terminalTitle && terminalTitle !== name ? terminalTitle : null) ||
      `${kind} · ${state}`;

    return {
      paneId,
      name,
      kind,
      model: ag.model || kind,
      state,
      terminalState: ag.terminal_state || (state === "done" || state === "exited" ? "finished" : "running"),
      summary,
      workspaceId: workspaceId || null,
      workspaceLabel: ws?.title || null,
      cwd,
      repository,
      branch: detectedBranch || null,
      revision: ag.revision ?? ag.state_change_seq ?? null,
      updatedAt: ag.updated_at || ag.updatedAt || null,
    };
  });

  return {
    version: String(version),
    capturedAt: new Date().toISOString(),
    workspaces,
    agents,
  };
}
