import crypto from "node:crypto";
import { execFile } from "node:child_process";
import { lstatSync } from "node:fs";
import fs from "node:fs/promises";
import path from "node:path";
import { git } from "@skill-flow/integration/utils/git";
import { removePath, withFileLock } from "@skill-flow/integration/utils/fs";
import { resolveManagedCheckoutOwnership } from "../internal/managed-checkout-policy.js";

const seedRefs = ["refs/skill-flow/seed-0", "refs/skill-flow/seed-1"];
const packFilePattern = /^pack-(?:[0-9a-f]{40}|[0-9a-f]{64})\.(?:pack|idx)$/;

export function isGitCommitSha(value: string | undefined): value is string {
  return Boolean(value && /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/i.test(value));
}

type GitUpdateCacheScope = {
  stateRoot: string;
  sourceId: string;
  persistCache?: boolean;
};

type GitUpdateCheckout = GitUpdateCacheScope & {
  locator: string;
  remoteRef: string;
  remoteCommit: string;
  lockedCommit?: string;
  observedAt: number;
  checkoutPath: string;
  existingCheckoutPath?: string;
};

async function cacheRootPath(stateRoot: string, create: boolean): Promise<string> {
  let directory = await fs.realpath(stateRoot);
  for (const part of ["catalog", "update-checks", "git-objects"]) {
    directory = path.join(directory, part);
    if (create) await fs.mkdir(directory).catch((error: NodeJS.ErrnoException) => {
      if (error.code !== "EEXIST") throw error;
    });
    if (!(await fs.lstat(directory)).isDirectory()) throw new Error("Unsafe Git object cache path.");
  }
  return directory;
}

function slotPathFor(root: string, sourceId: string): string {
  return path.join(root, crypto.createHash("sha256").update(sourceId).digest("hex"));
}

async function readCacheCommit(cachePath: string): Promise<string> {
  if (!(await fs.lstat(cachePath)).isDirectory()) throw new Error("Unsafe Git object cache directory.");
  const file = path.join(cachePath, "commit");
  const stat = await fs.lstat(file);
  if (!stat.isFile() || stat.size > 65) throw new Error("Invalid Git object cache revision.");
  const commit = (await fs.readFile(file, "utf8")).trim();
  if (!isGitCommitSha(commit)) throw new Error("Invalid Git object cache revision.");
  return commit;
}

async function readCacheObservedAt(cachePath: string): Promise<number> {
  const file = path.join(cachePath, "observed-at");
  const stat = await fs.lstat(file).catch(() => undefined);
  if (!stat?.isFile() || stat.size > 32) return 0;
  const raw = (await fs.readFile(file, "utf8")).trim();
  return /^\d{1,16}$/.test(raw) ? Number(raw) : 0;
}

async function withCacheLock<T>(stateRoot: string, task: () => Promise<T>): Promise<T> {
  const root = await cacheRootPath(stateRoot, true);
  return withFileLock(path.join(root, ".cache.lock"), task, {
    timeoutMs: 15_000,
    staleMs: 60_000,
    metadata: { command: "git-update-cache" },
  });
}

export async function discardGitUpdateCache(
  input: GitUpdateCacheScope & { commit?: string; observedAt?: number },
): Promise<void> {
  if (input.persistCache === false) return;
  try {
    await withCacheLock(input.stateRoot, async () => {
      const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
      if (input.commit !== undefined) {
        if (await readCacheCommit(cachePath) !== input.commit) return;
      } else if (input.observedAt !== undefined && await readCacheObservedAt(cachePath) > input.observedAt) {
        return;
      }
      await removePath(cachePath);
    });
  } catch {
    return;
  }
}

async function packCommit(checkoutPath: string, packPrefix: string, commit: string): Promise<void> {
  await new Promise<void>((resolve, reject) => {
    const child = execFile(
      "git",
      ["-c", "pack.writeReverseIndex=false", "pack-objects", "--revs", packPrefix],
      { cwd: checkoutPath, timeout: 60_000 },
      (error) => error ? reject(error) : resolve(),
    );
    child.stdin?.on("error", reject);
    child.stdin?.end(`${commit}\n`);
  });
}

async function publishCache(input: GitUpdateCheckout): Promise<void> {
  if (input.persistCache === false) return;
  const staging = await fs.mkdtemp(path.join(input.checkoutPath, ".git", "skillflow-objects-"));
  try {
    await packCommit(input.checkoutPath, path.join(staging, "pack"), input.remoteCommit);
    await fs.writeFile(path.join(staging, "commit"), input.remoteCommit);
    await fs.writeFile(path.join(staging, "observed-at"), String(input.observedAt));
    const shallow = await readShallowLines(input.checkoutPath);
    if (shallow.includes(input.remoteCommit)) {
      await fs.writeFile(path.join(staging, "shallow"), `${input.remoteCommit}\n`);
    }
    await withCacheLock(input.stateRoot, async () => {
      const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
      if (await readCacheObservedAt(cachePath) > input.observedAt) return;
      const previous = await fs.lstat(cachePath).catch(() => undefined);
      if (previous && !previous.isDirectory()) return;
      if (previous) await removePath(cachePath);
      await fs.rename(staging, cachePath);
    });
  } finally {
    await removePath(staging).catch(() => {});
  }
}

export async function pruneGitUpdateCaches(input: { stateRoot: string; activeSourceIds: string[] }): Promise<void> {
  try {
    await withCacheLock(input.stateRoot, async () => {
      const root = await cacheRootPath(input.stateRoot, false);
      const active = new Set(input.activeSourceIds.map((id) => crypto.createHash("sha256").update(id).digest("hex")));
      for (const entry of await fs.readdir(root, { withFileTypes: true })) {
        if (!/^[0-9a-f]{64}$/.test(entry.name) || active.has(entry.name)) continue;
        await removePath(path.join(root, entry.name));
      }
    });
  } catch {
    return;
  }
}

async function initializeCheckout(input: GitUpdateCheckout): Promise<void> {
  await removePath(input.checkoutPath);
  await git(["init", "--template=", ...(input.remoteCommit.length === 64 ? ["--object-format=sha256"] : []), input.checkoutPath]);
  await git(["remote", "add", "origin", input.locator], { cwd: input.checkoutPath });
}

async function readShallowLines(gitOrCheckoutRoot: string): Promise<string[]> {
  const file = path.join(gitOrCheckoutRoot, ".git", "shallow");
  const stat = await fs.lstat(file).catch(() => undefined);
  if (!stat?.isFile() || stat.size > 8192) return [];
  const lines = (await fs.readFile(file, "utf8")).split(/\r?\n/).map((line) => line.trim()).filter(isGitCommitSha);
  return [...new Set(lines)].slice(0, 256);
}

async function writeShallowLines(checkoutPath: string, lines: string[]): Promise<void> {
  const unique = [...new Set(lines.filter(isGitCommitSha))].slice(0, 256);
  const file = path.join(checkoutPath, ".git", "shallow");
  if (unique.length === 0) {
    await fs.rm(file, { force: true });
    return;
  }
  await fs.writeFile(file, `${unique.join("\n")}\n`);
}

async function setupSeedRefs(input: GitUpdateCheckout, candidates: Array<string | undefined>): Promise<void> {
  const valid: string[] = [];
  for (const commit of candidates) {
    if (!commit || valid.includes(commit)) continue;
    if (await git(["cat-file", "-t", commit], { cwd: input.checkoutPath }) === "commit") valid.push(commit);
  }
  if (valid.length === 0) throw new Error("No usable Git seed commit.");
  await git(["update-ref", "--no-deref", "HEAD", valid[0]!], { cwd: input.checkoutPath });
  for (let index = 0; index < seedRefs.length; index += 1) {
    if (index < valid.length) {
      await git(["update-ref", seedRefs[index]!, valid[index]!], { cwd: input.checkoutPath });
    } else {
      await git(["update-ref", "-d", seedRefs[index]!], { cwd: input.checkoutPath });
    }
  }
}

async function restoreCacheObjects(input: GitUpdateCheckout): Promise<{ commit: string; shallow: string[] }> {
  if (input.persistCache === false && !(await cacheRootPath(input.stateRoot, false).catch(() => undefined))) {
    throw new Error("No Git object cache.");
  }
  return withCacheLock(input.stateRoot, async () => {
    const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
    const commit = await readCacheCommit(cachePath);
    if (commit.length !== input.remoteCommit.length) throw new Error("Git object format changed.");
    const entries = await fs.readdir(cachePath, { withFileTypes: true });
    const packs = entries.filter((entry) => packFilePattern.test(entry.name));
    if (packs.length !== 2 || packs.some((entry) => !entry.isFile())
      || path.parse(packs[0]!.name).name !== path.parse(packs[1]!.name).name) {
      throw new Error("Invalid Git object cache pack.");
    }
    let shallow: string[] = [];
    if (entries.some((entry) => entry.name === "shallow")) {
      const file = path.join(cachePath, "shallow");
      const stat = await fs.lstat(file);
      if (!stat.isFile() || stat.size > 65 || (await fs.readFile(file, "utf8")).trim() !== commit) {
        throw new Error("Invalid Git shallow boundary.");
      }
      shallow = [commit];
    }
    const gitPath = path.join(input.checkoutPath, ".git");
    for (const entry of packs) {
      await fs.copyFile(path.join(cachePath, entry.name), path.join(gitPath, "objects", "pack", entry.name));
    }
    return { commit, shallow };
  });
}

async function copyObjectsFromExisting(input: GitUpdateCheckout): Promise<string[]> {
  if (!input.existingCheckoutPath) throw new Error("No installed Git seed.");
  const ownership = await resolveManagedCheckoutOwnership({
    stateRoot: input.stateRoot,
    sourceKind: "git",
    sourceId: input.sourceId,
    localPath: input.existingCheckoutPath,
  });
  if (!ownership.ok) throw new Error("Installed Git checkout is not a managed path.");
  const gitDir = path.join(input.existingCheckoutPath, ".git");
  const sourceObjects = path.join(gitDir, "objects");
  if (!(await fs.lstat(gitDir)).isDirectory() || !(await fs.lstat(sourceObjects)).isDirectory()) {
    throw new Error("Unsafe installed Git object directory.");
  }
  const targetObjects = path.join(input.checkoutPath, ".git", "objects");
  for (const entry of await fs.readdir(sourceObjects, { withFileTypes: true })) {
    const from = path.join(sourceObjects, entry.name);
    const to = path.join(targetObjects, entry.name);
    if (entry.name === "pack" && entry.isDirectory()) {
      for (const pack of await fs.readdir(from, { withFileTypes: true })) {
        if (pack.isFile() && packFilePattern.test(pack.name)) {
          await fs.copyFile(path.join(from, pack.name), path.join(to, pack.name));
        }
      }
    } else if (entry.isDirectory() && /^[0-9a-f]{2}$/i.test(entry.name)) {
      await fs.cp(from, to, {
        recursive: true,
        filter: (source) => {
          const stat = lstatSync(source);
          return stat.isDirectory() || stat.isFile();
        },
      });
    }
  }
  return readShallowLines(input.existingCheckoutPath);
}

async function checkoutCommit(input: GitUpdateCheckout): Promise<void> {
  for (const ref of seedRefs) {
    await git(["update-ref", "-d", ref], { cwd: input.checkoutPath });
  }
  await git(["checkout", "--detach", "--force", input.remoteCommit], { cwd: input.checkoutPath });
  const actual = await git(["rev-parse", "HEAD"], { cwd: input.checkoutPath });
  if (actual !== input.remoteCommit) throw new Error("Git checkout did not match the verified remote revision.");
}

async function tryStep(task: () => Promise<void>): Promise<boolean> {
  try {
    await task();
    return true;
  } catch {
    return false;
  }
}

class RemoteRevisionChangedError extends Error {}

async function fetchAndCheckout(input: GitUpdateCheckout): Promise<void> {
  const cwd = input.checkoutPath;
  await git(["fetch", "--depth", "1", "--no-tags", "origin", input.remoteRef], { cwd });
  const fetched = await git(["rev-parse", "FETCH_HEAD"], { cwd });
  if (fetched !== input.remoteCommit) throw new RemoteRevisionChangedError("Remote Git revision changed during update; check again.");
  await checkoutCommit(input);
}

export async function checkoutGitUpdate(input: GitUpdateCheckout): Promise<void> {
  if (input.lockedCommit && input.remoteCommit === input.lockedCommit) {
    const rebuilt = await tryStep(async () => {
      await initializeCheckout(input);
      const shallow = await copyObjectsFromExisting(input);
      await writeShallowLines(input.checkoutPath, shallow);
      await setupSeedRefs(input, [input.lockedCommit]);
      await git(["fsck", "--no-reflogs"], { cwd: input.checkoutPath });
      await checkoutCommit(input);
    });
    if (rebuilt) {
      await discardGitUpdateCache({
        stateRoot: input.stateRoot,
        sourceId: input.sourceId,
        observedAt: input.observedAt,
        ...(input.persistCache === false ? { persistCache: false } : {}),
      });
      return;
    }
  }

  await initializeCheckout(input);
  const cached = await restoreCacheObjects(input).catch(() => undefined);
  let existingShallow: string[] | undefined;
  if (!cached || cached.commit !== input.remoteCommit) {
    existingShallow = await copyObjectsFromExisting(input).catch(() => undefined);
  }
  await writeShallowLines(input.checkoutPath, [...(cached?.shallow ?? []), ...(existingShallow ?? [])]);

  if (cached?.commit === input.remoteCommit) {
    const ready = await tryStep(async () => {
      await setupSeedRefs(input, [cached.commit]);
      await git(["fsck", "--no-reflogs"], { cwd: input.checkoutPath });
      await checkoutCommit(input);
    });
    if (ready) return;
  }

  if (!await tryStep(async () => {
    await setupSeedRefs(input, [
      existingShallow ? input.lockedCommit : undefined,
      cached?.commit,
    ]);
    await git(["fsck", "--no-reflogs"], { cwd: input.checkoutPath });
  })) {
    await initializeCheckout(input);
  }

  try {
    await fetchAndCheckout(input);
  } catch (error) {
    if (error instanceof RemoteRevisionChangedError) throw error;
    await initializeCheckout(input);
    await fetchAndCheckout(input);
  }
  if (input.remoteCommit === input.lockedCommit) {
    await discardGitUpdateCache({
      stateRoot: input.stateRoot,
      sourceId: input.sourceId,
      observedAt: input.observedAt,
      ...(input.persistCache === false ? { persistCache: false } : {}),
    });
  } else {
    await publishCache(input).catch(() => {});
  }
}
