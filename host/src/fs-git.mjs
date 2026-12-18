import { execFile } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export const FILE_PREVIEW_DEFAULT_BYTES = 262_144;
export const FILE_PREVIEW_MAX_BYTES = 1_048_576;
export const FILE_DOWNLOAD_MAX_BYTES = 26_214_400;
export const FILE_UPLOAD_MAX_BYTES = 26_214_400;

function fsError(message, statusCode, code) {
  const err = new Error(message);
  err.statusCode = statusCode;
  if (code) err.code = code;
  return err;
}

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

function hasParentTraversal(inputPath) {
  return String(inputPath || "").split(/[\\/]+/).some((segment) => segment === "..");
}

function realpathBoundary(targetPath) {
  let current = path.resolve(targetPath);
  const suffix = [];
  while (!fs.existsSync(current)) {
    const parent = path.dirname(current);
    if (parent === current) break;
    suffix.unshift(path.basename(current));
    current = parent;
  }
  let resolved;
  try {
    resolved = fs.realpathSync.native(current);
  } catch {
    resolved = path.resolve(current);
  }
  return suffix.reduce((acc, segment) => path.join(acc, segment), resolved);
}

function pathIsWithinRoot(targetPath, rootPath) {
  const targetCmp = normalizeForCompare(targetPath);
  const rootCmp = normalizeForCompare(rootPath);
  if (targetCmp === rootCmp) return true;
  const rel = path.relative(rootCmp, targetCmp);
  return rel !== "" && !rel.startsWith("..") && !path.isAbsolute(rel);
}

export function findMatchingRoot(targetPath, allowedRoots = [os.homedir()]) {
  if (hasParentTraversal(targetPath)) return null;
  const target = path.resolve(expandHome(targetPath));
  const targetReal = realpathBoundary(target);
  const roots = (allowedRoots && allowedRoots.length > 0 ? allowedRoots : [os.homedir()]).map((r) =>
    path.resolve(expandHome(r))
  );
  for (const root of roots) {
    const rootReal = realpathBoundary(root);
    if (pathIsWithinRoot(targetReal, rootReal)) return root;
  }
  return null;
}

export function isPathWithinRoots(targetPath, allowedRoots = [os.homedir()]) {
  return findMatchingRoot(targetPath, allowedRoots) !== null;
}

export function listDirectories(requestedPath, allowedRoots = [os.homedir()], options = {}) {
  if (hasParentTraversal(requestedPath)) {
    throw fsError("Requested path is outside allowed host directories", 403, "PATH_OUTSIDE_ALLOWED_ROOT");
  }
  const target = requestedPath ? expandHome(requestedPath) : os.homedir();
  const matchedRoot = findMatchingRoot(target, allowedRoots);
  if (!matchedRoot) {
    throw fsError("Requested path is outside allowed host directories", 403, "PATH_OUTSIDE_ALLOWED_ROOT");
  }
  let targetStat;
  try {
    targetStat = fs.statSync(target);
  } catch {
    throw fsError("Directory not found", 404, "DIRECTORY_NOT_FOUND");
  }
  if (!targetStat.isDirectory()) {
    throw fsError("Directory not found", 404, "DIRECTORY_NOT_FOUND");
  }

  const entries = fs.readdirSync(target, { withFileTypes: true });
  const directories = [];
  const files = [];

  for (const entry of entries) {
    const fullPath = path.join(target, entry.name);
    try {
      const stat = fs.statSync(fullPath);
      if (!findMatchingRoot(fullPath, allowedRoots)) continue;
      if (stat.isDirectory()) {
        if (entry.name.startsWith(".")) continue;
        const isGitRepo = fs.existsSync(path.join(fullPath, ".git"));
        directories.push({ name: entry.name, path: fullPath, isGitRepo });
      } else if (stat.isFile() && options.includeFiles) {
        const sample = readFileSampleSync(fullPath, Math.min(stat.size, 8_192));
        files.push({ name: entry.name, path: fullPath, size: stat.size, modifiedAt: stat.mtime.toISOString(), isBinary: detectBinary(sample) });
      }
    } catch {
      // A single unreadable or racing entry must not fail the whole listing.
    }
  }

  directories.sort((a, b) => {
    if (a.isGitRepo !== b.isGitRepo) return a.isGitRepo ? -1 : 1;
    return a.name.localeCompare(b.name);
  });
  files.sort((a, b) => a.name.localeCompare(b.name));

  const parent = path.dirname(target);
  const canGoUp = parent !== target && isPathWithinRoots(parent, allowedRoots);

  return {
    path: target,
    rootPath: matchedRoot,
    parent: canGoUp ? parent : null,
    isGitRepo: fs.existsSync(path.join(target, ".git")),
    directories: directories.slice(0, 200),
    ...(options.includeFiles ? { files } : {}),
  };
}

function detectBinary(buffer) {
  if (!buffer || buffer.length === 0) return false;
  if (buffer.includes(0)) return true;
  try {
    new TextDecoder("utf-8", { fatal: true }).decode(buffer);
    return false;
  } catch {
    return true;
  }
}

function readFileSampleSync(filePath, size) {
  const fd = fs.openSync(filePath, "r");
  try {
    const sample = Buffer.alloc(size);
    const bytesRead = fs.readSync(fd, sample, 0, size, 0);
    return sample.subarray(0, bytesRead);
  } finally {
    fs.closeSync(fd);
  }
}

function mimeTypeForPath(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  const known = {
    ".txt": "text/plain; charset=utf-8",
    ".md": "text/markdown; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".ts": "text/typescript; charset=utf-8",
    ".tsx": "text/typescript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".html": "text/html; charset=utf-8",
    ".htm": "text/html; charset=utf-8",
    ".xml": "application/xml; charset=utf-8",
    ".csv": "text/csv; charset=utf-8",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".gif": "image/gif",
    ".webp": "image/webp",
    ".pdf": "application/pdf",
    ".zip": "application/zip",
  };
  return known[ext] || "application/octet-stream";
}

function resolveFileTarget(requestedPath, allowedRoots) {
  if (hasParentTraversal(requestedPath)) {
    throw fsError("Requested path is outside allowed host directories", 403, "PATH_OUTSIDE_ALLOWED_ROOT");
  }
  const target = expandHome(requestedPath);
  if (!findMatchingRoot(target, allowedRoots)) {
    throw fsError("Requested path is outside allowed host directories", 403, "PATH_OUTSIDE_ALLOWED_ROOT");
  }
  let stat;
  try {
    stat = fs.statSync(target);
  } catch {
    throw fsError("File not found", 404, "FILE_NOT_FOUND");
  }
  if (stat.isDirectory()) throw fsError("Path is a directory", 400, "PATH_IS_DIRECTORY");
  if (!stat.isFile()) throw fsError("File not found", 404, "FILE_NOT_FOUND");
  return { target, stat };
}

export async function readFilePreview(requestedPath, allowedRoots = [os.homedir()], requestedMaxBytes) {
  const { target, stat } = resolveFileTarget(requestedPath, allowedRoots);
  const parsed = Number(requestedMaxBytes);
  const maxBytes = Number.isFinite(parsed) && parsed > 0
    ? Math.min(Math.floor(parsed), FILE_PREVIEW_MAX_BYTES)
    : FILE_PREVIEW_DEFAULT_BYTES;
  const bytesToRead = Math.min(stat.size, maxBytes);
  let sample = Buffer.alloc(0);
  let detectionSample = sample;
  if (bytesToRead > 0) {
    const handle = await fs.promises.open(target, "r");
    try {
      const detectionBytes = Math.min(stat.size, Math.max(bytesToRead, 8_192));
      detectionSample = Buffer.alloc(detectionBytes);
      const { bytesRead } = await handle.read(detectionSample, 0, detectionBytes, 0);
      detectionSample = detectionSample.subarray(0, bytesRead);
      sample = detectionSample.subarray(0, bytesToRead);
    } finally {
      await handle.close();
    }
  }
  const isBinary = detectBinary(detectionSample);
  return {
    path: target,
    name: path.basename(target),
    size: stat.size,
    truncated: stat.size > maxBytes,
    isBinary,
    mimeType: mimeTypeForPath(target),
    content: isBinary ? null : sample.toString("utf8"),
  };
}

export async function readFileForDownload(requestedPath, allowedRoots = [os.homedir()]) {
  const { target, stat } = resolveFileTarget(requestedPath, allowedRoots);
  if (stat.size > FILE_DOWNLOAD_MAX_BYTES) {
    throw fsError("File is too large to download", 413, "FILE_TOO_LARGE");
  }
  const data = await fs.promises.readFile(target);
  return { target, stat, data, mimeType: mimeTypeForPath(target) };
}

export async function writeUploadedFile(directory, name, data, allowedRoots = [os.homedir()], overwrite = false) {
  if (typeof name !== "string" || !name || name === "." || name === ".." || /[\\/\0]/.test(name)) {
    throw fsError("Invalid filename", 400, "INVALID_FILENAME");
  }
  if (hasParentTraversal(directory)) {
    throw fsError("Requested path is outside allowed host directories", 403, "FORBIDDEN_PATH");
  }
  const requestedDir = directory ? expandHome(directory) : expandHome(allowedRoots?.[0] || os.homedir());
  const matchedRoot = findMatchingRoot(requestedDir, allowedRoots);
  if (!matchedRoot) throw fsError("Requested path is outside allowed host directories", 403, "FORBIDDEN_PATH");
  let dirStat;
  try { dirStat = await fs.promises.stat(requestedDir); }
  catch { throw fsError("Directory not found", 404, "DIRECTORY_NOT_FOUND"); }
  if (!dirStat.isDirectory()) throw fsError("Path is not a directory", 400, "PATH_NOT_DIRECTORY");
  const target = path.join(requestedDir, name);
  const targetBoundary = realpathBoundary(target);
  const rootBoundary = realpathBoundary(matchedRoot);
  if (!pathIsWithinRoot(targetBoundary, rootBoundary)) throw fsError("Requested path is outside allowed host directories", 403, "FORBIDDEN_PATH");

  let existing = null;
  try { existing = await fs.promises.lstat(target); } catch (error) { if (error.code !== "ENOENT") throw error; }
  if (existing?.isDirectory()) throw fsError("Target is a directory", 400, "PATH_IS_DIRECTORY");
  if (existing && !overwrite) throw fsError("File already exists", 409, "FILE_EXISTS");
  const tempPath = path.join(requestedDir, `.pocketcrew-upload-${cryptoRandomId()}.tmp`);
  try {
    await fs.promises.writeFile(tempPath, data, { flag: "wx", mode: 0o600 });
    if (overwrite) {
      await fs.promises.rename(tempPath, target);
    } else {
      await fs.promises.link(tempPath, target);
      await fs.promises.unlink(tempPath);
    }
    const stat = await fs.promises.stat(target);
    return { path: target, name, size: stat.size, modifiedAt: stat.mtime.toISOString(), overwritten: Boolean(existing) };
  } catch (error) {
    await fs.promises.unlink(tempPath).catch(() => {});
    if (error.code === "EEXIST") throw fsError("File already exists", 409, "FILE_EXISTS");
    if (error.code === "EISDIR") throw fsError("Target is a directory", 400, "PATH_IS_DIRECTORY");
    throw error;
  }
}

function cryptoRandomId() { return crypto.randomBytes(16).toString("hex"); }

export async function getGitStatusAndDiff(requestedPath, allowedRoots = [os.homedir()]) {
  if (hasParentTraversal(requestedPath)) {
    throw fsError("Requested path is outside allowed host directories", 403, "PATH_OUTSIDE_ALLOWED_ROOT");
  }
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
