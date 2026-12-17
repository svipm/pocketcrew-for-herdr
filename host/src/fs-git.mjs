import { execFile } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export function expandHome(inputPath) {
  const raw = String(inputPath || "").trim();
  if (!raw || raw === "~") return os.homedir();
  if (raw.startsWith("~/") || raw.startsWith("~\\")) {
    return path.join(os.homedir(), raw.slice(2));
  }
  return path.resolve(raw);
}

function normalizeForCompare(p) {
  const resolved = path.resolve(p);
  return process.platform === "win32" ? resolved.toLowerCase() : resolved;
}

export function findMatchingRoot(targetPath, allowedRoots = [os.homedir()]) {
  const targetCmp = normalizeForCompare(targetPath);
  const roots = (allowedRoots && allowedRoots.length > 0 ? allowedRoots : [os.homedir()]).map((r) =>
    path.resolve(expandHome(r))
  );
  for (const root of roots) {
    const rootCmp = normalizeForCompare(root);
    if (targetCmp === rootCmp) return root;
    const rel = path.relative(rootCmp, targetCmp);
    if (rel !== "" && !rel.startsWith("..") && !path.isAbsolute(rel)) {
      return root;
    }
  }
  return null;
}

export function isPathWithinRoots(targetPath, allowedRoots = [os.homedir()]) {
  return findMatchingRoot(targetPath, allowedRoots) !== null;
}

export function listDirectories(requestedPath, allowedRoots = [os.homedir()]) {
  const target = requestedPath ? expandHome(requestedPath) : os.homedir();
  const matchedRoot = findMatchingRoot(target, allowedRoots);
  if (!matchedRoot) {
    const err = new Error("Requested path is outside allowed host directories");
    err.statusCode = 403;
    throw err;
  }
  if (!fs.existsSync(target) || !fs.statSync(target).isDirectory()) {
    const err = new Error("Directory not found");
    err.statusCode = 404;
    throw err;
  }

  const entries = fs.readdirSync(target, { withFileTypes: true });
  const directories = [];

  for (const entry of entries) {
    if (entry.name.startsWith(".")) continue;
    if (!entry.isDirectory()) continue;
    const fullPath = path.join(target, entry.name);
    const isGitRepo = fs.existsSync(path.join(fullPath, ".git"));
    directories.push({
      name: entry.name,
      path: fullPath,
      isGitRepo,
    });
  }

  directories.sort((a, b) => {
    if (a.isGitRepo !== b.isGitRepo) return a.isGitRepo ? -1 : 1;
    return a.name.localeCompare(b.name);
  });

  const parent = path.dirname(target);
  const canGoUp = parent !== target && isPathWithinRoots(parent, allowedRoots);

  return {
    path: target,
    rootPath: matchedRoot,
    parent: canGoUp ? parent : null,
    isGitRepo: fs.existsSync(path.join(target, ".git")),
    directories: directories.slice(0, 200),
  };
}

export async function getGitStatusAndDiff(requestedPath, allowedRoots = [os.homedir()]) {
  const target = expandHome(requestedPath);
  if (!isPathWithinRoots(target, allowedRoots)) {
    const err = new Error("Requested path is outside allowed host directories");
    err.statusCode = 403;
    throw err;
  }

  try {
    const { stdout: topLevel } = await execFileAsync("git", ["-C", target, "rev-parse", "--show-toplevel"], {
      timeout: 5000,
      windowsHide: true,
    });
    const repoRoot = topLevel.trim();

    const [{ stdout: branchOut }, { stdout: statusOut }, { stdout: diffOut }] = await Promise.all([
      execFileAsync("git", ["-C", repoRoot, "rev-parse", "--abbrev-ref", "HEAD"], {
        timeout: 5000,
        windowsHide: true,
      }).catch(() => ({ stdout: "HEAD" })),
      execFileAsync("git", ["-C", repoRoot, "status", "--porcelain=v1", "-uall"], {
        timeout: 5000,
        maxBuffer: 2 * 1024 * 1024,
        windowsHide: true,
      }),
      execFileAsync("git", ["-C", repoRoot, "diff", "--no-color", "HEAD"], {
        timeout: 8000,
        maxBuffer: 4 * 1024 * 1024,
        windowsHide: true,
      }).catch(() =>
        execFileAsync("git", ["-C", repoRoot, "diff", "--no-color"], {
          timeout: 8000,
          maxBuffer: 4 * 1024 * 1024,
          windowsHide: true,
        }).catch(() => ({ stdout: "" }))
      ),
    ]);

    const files = statusOut
      .split(/\r?\n/)
      .filter(Boolean)
      .slice(0, 200)
      .map((line) => ({
        code: line.slice(0, 2).trim() || "M",
        path: line.slice(3).trim(),
      }));

    const maxDiffChars = 120_000;
    const truncated = diffOut.length > maxDiffChars;
    const diff = truncated ? diffOut.slice(0, maxDiffChars) + "\n\n... (diff truncated)" : diffOut;

    return {
      isGitRepo: true,
      repoRoot,
      branch: branchOut.trim() || "HEAD",
      clean: files.length === 0,
      changedCount: files.length,
      files,
      diff,
      truncated,
    };
  } catch {
    return {
      isGitRepo: false,
      repoRoot: null,
      branch: null,
      clean: true,
      changedCount: 0,
      files: [],
      diff: "",
      truncated: false,
    };
  }
}

export async function readHostClipboard() {
  if (process.platform === "darwin") {
    const { stdout } = await execFileAsync("pbpaste", [], { timeout: 3000, maxBuffer: 2 * 1024 * 1024 });
    return String(stdout ?? "");
  }
  if (process.platform === "win32") {
    const { stdout } = await execFileAsync(
      "powershell.exe",
      ["-NoProfile", "-Command", "Get-Clipboard -Raw"],
      { timeout: 4000, maxBuffer: 2 * 1024 * 1024, windowsHide: true }
    );
    return String(stdout ?? "");
  }
  throw new Error(`Clipboard read not supported on platform ${process.platform}`);
}

export async function writeHostClipboard(text) {
  const payload = String(text ?? "");
  if (process.platform === "darwin") {
    await new Promise((resolve, reject) => {
      const child = execFile("pbcopy", [], { timeout: 3000 }, (err) => {
        if (err) reject(err);
        else resolve();
      });
      child.stdin?.end(payload, "utf8");
    });
    return;
  }
  if (process.platform === "win32") {
    const encoded = Buffer.from(payload, "utf8").toString("base64");
    await execFileAsync(
      "powershell.exe",
      [
        "-NoProfile",
        "-Command",
        `$t = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('${encoded}')); Set-Clipboard -Value $t`,
      ],
      { timeout: 4000, windowsHide: true }
    );
    return;
  }
  throw new Error(`Clipboard write not supported on platform ${process.platform}`);
}
