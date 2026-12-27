import crypto from "node:crypto";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";

export const IGNORED_LOCAL_SKILL_DIRECTORIES = new Set([
  ".git",
  "node_modules",
  ".DS_Store",
  ".venv",
  "dist",
  ".build",
]);

export function expandHomePath(inputPath: string, homeDir?: string): string {
  const resolvedHome = homeDir ?? process.env.HOME ?? os.homedir();
  if (inputPath === "~") {
    return resolvedHome;
  }
  if (inputPath.startsWith("~/") || inputPath.startsWith("~\\")) {
    return path.join(resolvedHome, inputPath.slice(2));
  }
  return inputPath;
}

export function normalizePortableHomePath(inputPath: string, homeDir?: string): string {
  const resolvedHome = path.resolve(homeDir ?? process.env.HOME ?? os.homedir());
  const resolvedInput = path.resolve(expandHomePath(inputPath, resolvedHome));
  if (resolvedInput === resolvedHome) {
    return "~";
  }
  const relative = path.relative(resolvedHome, resolvedInput);
  if (relative.length > 0 && !relative.startsWith("..") && !path.isAbsolute(relative)) {
    return `~/${relative.split(path.sep).join("/")}`;
  }
  return resolvedInput;
}

export async function pathExists(targetPath: string): Promise<boolean> {
  try {
    await fs.lstat(targetPath);
    return true;
  } catch {
    return false;
  }
}

export async function ensureDir(targetPath: string): Promise<void> {
  await fs.mkdir(targetPath, { recursive: true });
}

export async function readJsonFile<T>(filePath: string, fallback: T): Promise<T> {
  try {
    const raw = await fs.readFile(filePath, "utf8");
    return JSON.parse(stripUtf8Bom(raw)) as T;
  } catch {
    return fallback;
  }
}

export async function writeJsonFile(filePath: string, value: unknown): Promise<void> {
  await ensureDir(path.dirname(filePath));
  const tempPath = `${filePath}.${process.pid}.${crypto.randomUUID()}.tmp`;
  await fs.writeFile(tempPath, `${JSON.stringify(value, null, 2)}\n`, "utf8");
  await fs.rename(tempPath, filePath);
}

export type FileLockMetadata = {
  command?: string;
  pid?: number;
  token?: string;
  startedAt?: string;
};

type FileLockOptions = {
  pollMs?: number;
  staleMs?: number;
  timeoutMs?: number;
  metadata?: FileLockMetadata;
};

export async function withFileLock<T>(
  lockPath: string,
  task: () => Promise<T>,
  options: FileLockOptions = {},
): Promise<T> {
  const pollMs = options.pollMs ?? 25;
  const staleMs = options.staleMs ?? 5 * 60_000;
  const timeoutMs = options.timeoutMs ?? 120_000;
  const start = Date.now();
  const ownerToken = crypto.randomUUID();
  let acquired = false;

  while (true) {
    try {
      await fs.mkdir(lockPath);
      acquired = true;
      break;
    } catch (error) {
      if (!isAlreadyExistsError(error)) {
        throw error;
      }

      const ownerState = await readLockOwnerState(lockPath);
      const reclaimable = ownerState === "dead"
        || (ownerState === "unknown" && await isLockStale(lockPath, staleMs));
      if (reclaimable) {
        await reclaimFileLockSafely(lockPath, staleMs);
        continue;
      }

      if (Date.now() - start >= timeoutMs) {
        throw new Error(`Timed out waiting for state lock at ${lockPath}`);
      }

      await sleep(pollMs);
    }
  }

  let wroteOwner = false;
  try {
    await fs.writeFile(
      path.join(lockPath, "owner.json"),
      `${JSON.stringify({
        ...options.metadata,
        pid: process.pid,
        token: ownerToken,
        acquiredAt: new Date().toISOString(),
      }, null, 2)}\n`,
      "utf8",
    );
    wroteOwner = true;
    return await task();
  } finally {
    if (acquired) {
      const currentOwner = wroteOwner
        ? await readJsonFile<FileLockMetadata | null>(path.join(lockPath, "owner.json"), null)
        : null;
      if (!wroteOwner || currentOwner?.token === ownerToken) {
        await fs.rm(lockPath, { recursive: true, force: true });
      }
    }
  }
}

export async function removePath(targetPath: string): Promise<void> {
  await fs.rm(targetPath, { recursive: true, force: true });
}

export function isPathInside(rootPath: string, targetPath: string): boolean {
  const relative = path.relative(path.resolve(rootPath), path.resolve(targetPath));
  return relative.length > 0 && !relative.startsWith("..") && !path.isAbsolute(relative);
}

export async function copyDirectory(
  sourcePath: string,
  targetPath: string,
  options: { filterIgnored?: boolean } = {},
): Promise<void> {
  await removePath(targetPath);
  if (!options.filterIgnored) {
    await fs.cp(sourcePath, targetPath, { recursive: true, dereference: false });
    return;
  }
  const resolvedSource = path.resolve(sourcePath);
  await fs.cp(sourcePath, targetPath, {
    recursive: true,
    dereference: false,
    filter: (src) => {
      const resolvedSrc = path.resolve(src);
      if (resolvedSrc === resolvedSource) {
        return true;
      }
      const relative = path.relative(resolvedSource, resolvedSrc);
      const segments = relative.split(path.sep);
      return !segments.some((segment) => IGNORED_LOCAL_SKILL_DIRECTORIES.has(segment));
    },
  });
}

export async function createSymlink(
  sourcePath: string,
  targetPath: string,
): Promise<void> {
  await removePath(targetPath);
  await ensureDir(path.dirname(targetPath));
  await fs.symlink(sourcePath, targetPath, "junction");
}

export async function isBrokenSymlink(targetPath: string): Promise<boolean> {
  try {
    const stats = await fs.lstat(targetPath);
    if (!stats.isSymbolicLink()) {
      return false;
    }
    try {
      await fs.stat(targetPath);
      return false;
    } catch {
      return true;
    }
  } catch {
    return false;
  }
}

export async function hashDirectory(
  rootPath: string,
  options: { symlinkPolicy?: "ignore" | "preserve-safe" } = {},
): Promise<string> {
  const hash = crypto.createHash("sha256");
  const resolvedRootPath = path.resolve(rootPath);
  const realRootPath = await fs.realpath(resolvedRootPath).catch(() => resolvedRootPath);

  async function walk(currentPath: string): Promise<void> {
    const entries = await fs.readdir(currentPath, { withFileTypes: true });
    entries.sort((left, right) => left.name.localeCompare(right.name));

    for (const entry of entries) {
      if (IGNORED_LOCAL_SKILL_DIRECTORIES.has(entry.name)) {
        continue;
      }

      const entryPath = path.join(currentPath, entry.name);
      const relativePath = path.relative(rootPath, entryPath);

      hash.update(relativePath);
      if (entry.isDirectory()) {
        hash.update("dir");
        await walk(entryPath);
      } else if (entry.isFile()) {
        hash.update("file");
        hash.update(await fs.readFile(entryPath));
      } else if (entry.isSymbolicLink()) {
        if (options.symlinkPolicy !== "preserve-safe") {
          continue;
        }
        const target = await fs.readlink(entryPath);
        const resolvedTarget = path.resolve(path.dirname(entryPath), target);
        if (
          path.isAbsolute(target)
          || (resolvedTarget !== resolvedRootPath && !isPathInside(resolvedRootPath, resolvedTarget))
        ) {
          throw new Error(`Unsafe symbolic link '${relativePath}' escapes '${rootPath}'.`);
        }
        const realTarget = await fs.realpath(entryPath).catch(() => undefined);
        if (
          realTarget !== undefined
          && realTarget !== realRootPath
          && !isPathInside(realRootPath, realTarget)
        ) {
          throw new Error(`Unsafe symbolic link '${relativePath}' escapes '${rootPath}'.`);
        }
        hash.update("symlink");
        hash.update(target);
      }
    }
  }

  await walk(rootPath);
  return hash.digest("hex");
}

export function slugify(value: string): string {
  return value
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80);
}

async function isLockStale(lockPath: string, staleMs: number) {
  try {
    const stats = await fs.stat(lockPath);
    return Date.now() - stats.mtimeMs > staleMs;
  } catch {
    return false;
  }
}

async function readLockOwnerState(
  lockPath: string,
): Promise<"alive" | "dead" | "unknown"> {
  const owner = await readJsonFile<FileLockMetadata | null>(
    path.join(lockPath, "owner.json"),
    null,
  );
  const pid = owner?.pid;
  if (!Number.isSafeInteger(pid) || !pid || pid <= 0) {
    return "unknown";
  }

  try {
    process.kill(pid, 0);
    return "alive";
  } catch (error) {
    if (
      typeof error === "object"
      && error !== null
      && "code" in error
    ) {
      if (error.code === "ESRCH") {
        return "dead";
      }
      if (error.code === "EPERM") {
        return "alive";
      }
    }
    return "unknown";
  }
}

async function reclaimFileLockSafely(lockPath: string, staleMs: number): Promise<void> {
  const reclaimGuardPath = `${lockPath}.reclaim-guard`;
  try {
    await fs.mkdir(reclaimGuardPath);
  } catch (error) {
    if (isAlreadyExistsError(error)) {
      if (await isLockStale(reclaimGuardPath, Math.min(staleMs, 10_000))) {
        await fs.rm(reclaimGuardPath, { recursive: true, force: true }).catch(() => undefined);
      }
      return;
    }
    throw error;
  }

  try {
    const currentOwnerState = await readLockOwnerState(lockPath);
    const stillReclaimable = currentOwnerState === "dead"
      || (currentOwnerState === "unknown" && await isLockStale(lockPath, staleMs));
    if (!stillReclaimable) {
      return;
    }
    const quarantinePath = `${lockPath}.reclaim-${process.pid}-${crypto.randomUUID()}`;
    try {
      await fs.rename(lockPath, quarantinePath);
    } catch (error) {
      if (
        typeof error === "object"
        && error !== null
        && "code" in error
        && (error.code === "ENOENT" || error.code === "EEXIST")
      ) {
        return;
      }
      throw error;
    }
    await fs.rm(quarantinePath, { recursive: true, force: true });
  } finally {
    await fs.rm(reclaimGuardPath, { recursive: true, force: true }).catch(() => undefined);
  }
}

function isAlreadyExistsError(error: unknown) {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    error.code === "EEXIST"
  );
}

function sleep(ms: number) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function stripUtf8Bom(text: string): string {
  return text.charCodeAt(0) === 0xFEFF ? text.slice(1) : text;
}
