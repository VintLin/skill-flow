import crypto from "node:crypto";
import { execFile } from "node:child_process";
import { lstatSync } from "node:fs";
import fs from "node:fs/promises";
import path from "node:path";
import { git } from "@skill-flow/integration/utils/git";
import { removePath, withFileLock } from "@skill-flow/integration/utils/fs";
import { resolveManagedCheckoutOwnership } from "../internal/managed-checkout-policy.js";

const seedRef = "refs/skill-flow/seed";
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
  if (!stat.isFile() || stat.size > 64) throw new Error("Invalid Git object cache revision.");
  const commit = await fs.readFile(file, "utf8");
  if (!isGitCommitSha(commit)) throw new Error("Invalid Git object cache revision.");
  return commit;
}

async function readCacheCommitOrUndefined(stateRoot: string, sourceId: string): Promise<string | undefined> {
  try {
    return await readCacheCommit(slotPathFor(await cacheRootPath(stateRoot, false), sourceId));
  } catch {
    return undefined;
  }
}

async function withCacheLock<T>(stateRoot: string, task: () => Promise<T>): Promise<T> {
  const root = await cacheRootPath(stateRoot, true);
  return withFileLock(path.join(root, ".cache.lock"), task, {
    timeoutMs: 15_000,
    staleMs: 60_000,
    metadata: { command: "git-update-cache" },
  });
}

export async function discardGitUpdateCache(input: GitUpdateCacheScope & { commit?: string }): Promise<void> {
  if (input.persistCache === false) return;
  try {
    await withCacheLock(input.stateRoot, async () => {
      const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
      if (input.commit !== undefined && await readCacheCommit(cachePath) !== input.commit) return;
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

async function publishCache(input: GitUpdateCheckout, initialCacheCommit: string | undefined): Promise<void> {
  if (input.persistCache === false) return;
  const staging = await fs.mkdtemp(path.join(input.checkoutPath, ".git", "skillflow-objects-"));
  try {
    await packCommit(input.checkoutPath, path.join(staging, "pack"), input.remoteCommit);
    await fs.writeFile(path.join(staging, "commit"), input.remoteCommit);
    const shallow = await fs.readFile(path.join(input.checkoutPath, ".git", "shallow"), "utf8").catch(() => "");
    if (shallow.split(/\r?\n/).includes(input.remoteCommit)) {
      await fs.writeFile(path.join(staging, "shallow"), `${input.remoteCommit}\n`);
    }
    await withCacheLock(input.stateRoot, async () => {
      const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
      if (await readCacheCommitOrUndefined(input.stateRoot, input.sourceId) !== initialCacheCommit) return;
      const previous = await fs.lstat(cachePath).catch(() => undefined);
      if (previous && !previous.isDirectory()) return;
      if (previous) await removePath(cachePath);
      await fs.rename(staging, cachePath);
    });
  } finally {
    await removePath(staging).catch(() => {});
  }
}

async function initializeCheckout(input: GitUpdateCheckout): Promise<void> {
  await removePath(input.checkoutPath);
  await git(["init", "--template=", ...(input.remoteCommit.length === 64 ? ["--object-format=sha256"] : []), input.checkoutPath]);
  await git(["remote", "add", "origin", input.locator], { cwd: input.checkoutPath });
}

async function seedCheckout(input: GitUpdateCheckout, commit: string): Promise<void> {
  const cwd = input.checkoutPath;
  if (await git(["cat-file", "-t", commit], { cwd }) !== "commit") throw new Error("Git seed is not a commit.");
  await git(["update-ref", "--no-deref", "HEAD", commit], { cwd });
  await git(["update-ref", seedRef, commit], { cwd });
}

async function restoreCache(input: GitUpdateCheckout): Promise<string> {
  const restored = await withCacheLock(input.stateRoot, async () => {
    const cachePath = slotPathFor(await cacheRootPath(input.stateRoot, false), input.sourceId);
    const commit = await readCacheCommit(cachePath);
    if (commit.length !== input.remoteCommit.length) throw new Error("Git object format changed.");
    const entries = await fs.readdir(cachePath, { withFileTypes: true });
    const packs = entries.filter((entry) => packFilePattern.test(entry.name));
    if (packs.length !== 2 || packs.some((entry) => !entry.isFile())
      || path.parse(packs[0]!.name).name !== path.parse(packs[1]!.name).name) {
      throw new Error("Invalid Git object cache pack.");
    }
    let shallow: string | undefined;
    if (entries.some((entry) => entry.name === "shallow")) {
      const file = path.join(cachePath, "shallow");
      const stat = await fs.lstat(file);
      if (!stat.isFile() || stat.size > 64 || await fs.readFile(file, "utf8").then((value) => value.trim()) !== commit) {
        throw new Error("Invalid Git shallow boundary.");
      }
      shallow = `${commit}\n`;
    }
    const gitPath = path.join(input.checkoutPath, ".git");
    for (const entry of packs) {
      await fs.copyFile(path.join(cachePath, entry.name), path.join(gitPath, "objects", "pack", entry.name));
    }
    return { commit, shallow };
  });
  if (restored.shallow) await fs.writeFile(path.join(input.checkoutPath, ".git", "shallow"), restored.shallow);
  await seedCheckout(input, restored.commit);
  await git(["fsck", "--no-reflogs"], { cwd: input.checkoutPath });
  return restored.commit;
}

async function seedFromExisting(input: GitUpdateCheckout): Promise<void> {
  if (!input.existingCheckoutPath || !isGitCommitSha(input.lockedCommit)) throw new Error("No installed Git seed.");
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
  await initializeCheckout(input);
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
  const shallow = await fs.readFile(path.join(gitDir, "shallow"), "utf8").catch(() => "");
  if (shallow) await fs.writeFile(path.join(input.checkoutPath, ".git", "shallow"), shallow);
  await seedCheckout(input, input.lockedCommit);
}

async function checkoutCommit(input: GitUpdateCheckout): Promise<void> {
  await git(["update-ref", "-d", seedRef], { cwd: input.checkoutPath });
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

async function tryRestoreCacheSeed(input: GitUpdateCheckout): Promise<string | undefined> {
  let commit: string | undefined;
  const ok = await tryStep(async () => {
    await initializeCheckout(input);
    commit = await restoreCache(input);
  });
  return ok ? commit : undefined;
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
  const initialCacheCommit = await readCacheCommitOrUndefined(input.stateRoot, input.sourceId);
  if (input.lockedCommit && input.remoteCommit === input.lockedCommit) {
    const rebuilt = await tryStep(async () => {
      await seedFromExisting(input);
      await checkoutCommit(input);
    });
    if (rebuilt) {
      await discardGitUpdateCache(input);
      return;
    }
  }

  const cached = await tryRestoreCacheSeed(input);
  if (cached && cached === input.remoteCommit) {
    await checkoutCommit(input);
    return;
  }
  if (!cached) {
    const existingSeeded = await tryStep(() => seedFromExisting(input));
    if (!existingSeeded) await initializeCheckout(input);
  }

  try {
    await fetchAndCheckout(input);
  } catch (error) {
    if (error instanceof RemoteRevisionChangedError) throw error;
    await initializeCheckout(input);
    await fetchAndCheckout(input);
  }
  await publishCache(input, initialCacheCommit).catch(() => {});
}
