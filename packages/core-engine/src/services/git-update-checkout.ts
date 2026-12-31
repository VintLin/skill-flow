import crypto from "node:crypto";
import { execFile } from "node:child_process";
import fs from "node:fs/promises";
import path from "node:path";
import { git } from "@skill-flow/integration/utils/git";
import { removePath } from "@skill-flow/integration/utils/fs";

export function isGitCommitSha(value: string | undefined): value is string {
  return Boolean(value && /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/i.test(value));
}

type GitUpdateCacheKey = {
  stateRoot: string;
  sourceId: string;
  locator: string;
  remoteRef: string;
  remoteCommit: string;
  persistCache?: boolean;
};

type GitUpdateCheckout = GitUpdateCacheKey & {
  lockedCommit: string;
  checkoutPath: string;
  existingCheckoutPath?: string;
};

async function safeCachePath(input: GitUpdateCacheKey, create: boolean): Promise<string> {
  let directory = await fs.realpath(input.stateRoot);
  for (const part of ["catalog", "update-checks", "git-objects"]) {
    directory = path.join(directory, part);
    if (create) await fs.mkdir(directory).catch((error: NodeJS.ErrnoException) => {
      if (error.code !== "EEXIST") throw error;
    });
    if (!(await fs.lstat(directory)).isDirectory()) throw new Error("Unsafe Git object cache path.");
  }
  const key = crypto.createHash("sha256")
    .update(JSON.stringify([input.sourceId, input.locator, input.remoteRef])).digest("hex");
  return path.join(directory, key);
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

export async function discardGitUpdateCache(input: GitUpdateCacheKey): Promise<void> {
  if (input.persistCache === false) return;
  const cachePath = await safeCachePath(input, false);
  if (await readCacheCommit(cachePath) === input.remoteCommit) await removePath(cachePath);
}

async function packCommit(checkoutPath: string, packPrefix: string, commit: string): Promise<void> {
  await new Promise<void>((resolve, reject) => {
    const child = execFile("git", ["-c", "pack.writeReverseIndex=false", "pack-objects", "--revs", packPrefix], { cwd: checkoutPath }, (error) => {
      if (error) reject(error);
      else resolve();
    });
    child.stdin?.on("error", reject);
    child.stdin?.end(`${commit}\n`);
  });
}

async function publishCache(input: GitUpdateCheckout): Promise<void> {
  if (input.persistCache === false) return;
  const cachePath = await safeCachePath(input, true);
  const staging = await fs.mkdtemp(path.join(input.checkoutPath, ".git", "skillflow-objects-"));
  try {
    await packCommit(input.checkoutPath, path.join(staging, "pack"), input.remoteCommit);
    await fs.writeFile(path.join(staging, "commit"), input.remoteCommit);
    const shallow = await fs.readFile(path.join(input.checkoutPath, ".git", "shallow"), "utf8").catch(() => "");
    if (shallow.split(/\r?\n/).includes(input.remoteCommit)) {
      await fs.writeFile(path.join(staging, "shallow"), input.remoteCommit);
    }
    const previous = await fs.lstat(cachePath).catch(() => undefined);
    if (previous && !previous.isDirectory()) return;
    if (previous) await removePath(cachePath);
    await fs.rename(staging, cachePath);
  } finally {
    await removePath(staging).catch(() => {});
  }
}

async function initializeCheckout(input: GitUpdateCheckout): Promise<void> {
  await removePath(input.checkoutPath);
  await git(["init", "--template=", ...(input.remoteCommit.length === 64 ? ["--object-format=sha256"] : []), input.checkoutPath]);
  await git(["remote", "add", "origin", input.locator], { cwd: input.checkoutPath });
}

const seedRef = "refs/skill-flow/seed";

async function seedCheckout(input: GitUpdateCheckout, commit: string, forFetch = false): Promise<void> {
  const cwd = input.checkoutPath;
  if (await git(["cat-file", "-t", commit], { cwd }) !== "commit") throw new Error("Git seed is not a commit.");
  await git(["update-ref", "--no-deref", "HEAD", commit], { cwd });
  if (forFetch) await git(["update-ref", seedRef, commit], { cwd });
}

async function restoreCache(input: GitUpdateCheckout): Promise<string> {
  const cachePath = await safeCachePath(input, false);
  const commit = await readCacheCommit(cachePath);
  if (commit.length !== input.remoteCommit.length) throw new Error("Git object format changed.");
  const gitPath = path.join(input.checkoutPath, ".git");
  const entries = await fs.readdir(cachePath, { withFileTypes: true });
  const packs = entries.filter((entry) => /^pack-(?:[0-9a-f]{40}|[0-9a-f]{64})\.(pack|idx)$/.test(entry.name));
  if (packs.length !== 2 || packs.some((entry) => !entry.isFile())
    || path.parse(packs[0]!.name).name !== path.parse(packs[1]!.name).name) {
    throw new Error("Invalid Git object cache pack.");
  }
  if (entries.some((entry) => entry.name === "shallow")) {
    const file = path.join(cachePath, "shallow");
    const stat = await fs.lstat(file);
    if (!stat.isFile() || stat.size > 64 || await fs.readFile(file, "utf8") !== commit) throw new Error("Invalid Git shallow boundary.");
    await fs.writeFile(path.join(gitPath, "shallow"), `${commit}\n`);
  }
  for (const entry of packs) {
    await fs.copyFile(path.join(cachePath, entry.name), path.join(gitPath, "objects", "pack", entry.name));
  }
  await seedCheckout(input, commit, true);
  await git(["fsck", "--connectivity-only", "--no-reflogs"], { cwd: input.checkoutPath });
  return commit;
}

async function seedFromExisting(input: GitUpdateCheckout): Promise<void> {
  if (!input.existingCheckoutPath || !isGitCommitSha(input.lockedCommit)) throw new Error("No installed Git seed.");
  const sourceObjects = path.join(input.existingCheckoutPath, ".git", "objects");
  if (!(await fs.lstat(sourceObjects)).isDirectory()) throw new Error("Unsafe installed Git object directory.");
  await initializeCheckout(input);
  const targetObjects = path.join(input.checkoutPath, ".git", "objects");
  for (const entry of await fs.readdir(sourceObjects, { withFileTypes: true })) {
    const from = path.join(sourceObjects, entry.name);
    const to = path.join(targetObjects, entry.name);
    if (entry.name === "pack" && entry.isDirectory()) {
      for (const pack of await fs.readdir(from, { withFileTypes: true })) {
        if (pack.isFile() && /^pack-(?:[0-9a-f]{40}|[0-9a-f]{64})\.(?:pack|idx)$/.test(pack.name)) {
          await fs.copyFile(path.join(from, pack.name), path.join(to, pack.name));
        }
      }
    } else if (entry.isDirectory() && /^[0-9a-f]{2}$/i.test(entry.name)) {
      await fs.cp(from, to, { recursive: true });
    }
  }
  const shallow = await fs.readFile(path.join(input.existingCheckoutPath, ".git", "shallow"), "utf8").catch(() => "");
  if (shallow) await fs.writeFile(path.join(input.checkoutPath, ".git", "shallow"), shallow);
  await seedCheckout(input, input.lockedCommit, true);
}

async function checkoutCommit(input: GitUpdateCheckout): Promise<void> {
  await git(["update-ref", "-d", seedRef], { cwd: input.checkoutPath });
  await git(["checkout", "--detach", "--force", input.remoteCommit], { cwd: input.checkoutPath });
  const actual = await git(["rev-parse", "HEAD"], { cwd: input.checkoutPath });
  if (actual !== input.remoteCommit) throw new Error("Git checkout did not match the verified remote revision.");
}

export async function checkoutGitUpdate(input: GitUpdateCheckout): Promise<void> {
  if (input.remoteCommit === input.lockedCommit) {
    try {
      await seedFromExisting(input);
      await checkoutCommit(input);
      await discardGitUpdateCache(input).catch(() => {});
      return;
    } catch {
      // A missing or damaged managed checkout can still be rebuilt from cached objects.
    }
  }

  let seeded = false;
  try {
    await initializeCheckout(input);
    const cached = await restoreCache(input);
    if (cached === input.remoteCommit) {
      await checkoutCommit(input);
      return;
    }
    seeded = true;
  } catch {
    // An incomplete cache must never be the basis of a remote comparison.
  }
  if (!seeded) {
    try {
      await seedFromExisting(input);
    } catch {
      await initializeCheckout(input);
    }
  }

  const cwd = input.checkoutPath;
  await git(["fetch", "--depth", "1", "--no-tags", "origin", input.remoteRef], { cwd });
  const fetched = await git(["rev-parse", "FETCH_HEAD"], { cwd });
  if (fetched !== input.remoteCommit) throw new Error("Remote Git revision changed during update; check again.");
  await checkoutCommit(input);
  await publishCache(input).catch(() => {});
}
