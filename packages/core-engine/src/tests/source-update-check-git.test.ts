import fs from "node:fs/promises";
import path from "node:path";
import { pathToFileURL } from "node:url";
import type { Result } from "@skill-flow/domain/types";
import { hashDirectory } from "@skill-flow/integration/utils/fs";
import * as gitUtils from "@skill-flow/integration/utils/git";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { discardGitUpdateCache } from "../services/git-update-checkout.js";
import { SourceAuthorityService } from "../services/source-authority-service.js";
import { SourceCheckoutService } from "../services/source-checkout-service.js";
import { SourceUpdateCheckService } from "../services/source-update-check-service.js";
import { createRepo, skillDoc, useSkillFlowSandbox, writeRepoFiles } from "./test-helpers.js";

function unwrap<T>(result: Result<T>): T {
  if (!result.ok) throw new Error(JSON.stringify(result.errors));
  return result.data;
}

function remoteTransfers(calls: [string[], ...unknown[]][], locator: string) {
  return calls.map(([args]) => args).filter((args) =>
    (["clone", "fetch", "pull"].includes(args[0] ?? "") && args.includes(locator)) ||
    (["fetch", "pull"].includes(args[0] ?? "") && args.includes("origin"))
  );
}

describe.sequential("Git source update checks", () => {
  const sandbox = useSkillFlowSandbox();
  let stateStore: StateStore;
  let checkoutService: SourceCheckoutService;
  let authority: SourceAuthorityService;
  let checker: SourceUpdateCheckService;

  beforeEach(async () => {
    vi.stubEnv("GIT_ALLOW_PROTOCOL", "file");
    stateStore = new StateStore(sandbox.stateRoot);
    await stateStore.init();
    checkoutService = new SourceCheckoutService({ sourceRoot: path.join(sandbox.stateRoot, "source") });
    authority = new SourceAuthorityService({ stateStore, checkoutService });
    checker = new SourceUpdateCheckService({
      stateStore,
      checkoutService,
      cacheStore: new UpdateCheckCacheStore(sandbox.stateRoot),
    });
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllEnvs();
  });

  async function addGitSource(id = "example", originBranch?: string) {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Initial alpha"),
      "skills/beta/SKILL.md": skillDoc("beta", "Initial beta"),
    });
    if (originBranch) await gitUtils.git(["branch", originBranch], { cwd: repo });
    const locator = pathToFileURL(repo).href;
    unwrap(await authority.addSource(locator, { sourceIdOverride: id, ...(originBranch ? { originBranch } : {}) }));
    const lock = (await stateStore.readState()).lockFile.sources[id]!;
    expect(lock.revision.provider).toBe("git");
    expect(lock.revision).toHaveProperty("commit");
    return { repo, locator, lock };
  }

  async function commit(repo: string) {
    await gitUtils.git(["add", "-A"], { cwd: repo });
    await gitUtils.git(["commit", "-m", "upstream change"], { cwd: repo });
    return gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });
  }

  test("checks the locked branch even when the default branch changes, without transferring objects", async () => {
    const { repo, locator, lock } = await addGitSource("example", "release");
    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Default branch only") });
    await commit(repo);
    const git = vi.spyOn(gitUtils, "git");
    const http = vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("Unexpected HTTP request"));

    const check = unwrap(await checker.check());
    expect(check.items[0]).toMatchObject({
      sourceId: "example", status: "up-to-date", added: [], removed: [], changed: [],
      upstreamRevision: { provider: "git", commit: lock.revision.provider === "git" ? lock.revision.commit : "" },
    });
    expect(git.mock.calls.some(([args]) => args[0] === "ls-remote" && args.includes(locator) && args.includes("refs/heads/release"))).toBe(true);
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
    expect(http).not.toHaveBeenCalled();
  });

  test("rechecks an unchanged remote and preserves forceScan behavior without transferring objects", async () => {
    const { locator } = await addGitSource();
    const git = vi.spyOn(gitUtils, "git");
    const http = vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("Unexpected HTTP request"));

    for (const forceScan of [false, false, true]) {
      git.mockClear();
      const check = unwrap(await checker.check({ forceScan }));
      expect(check.items[0]?.status).toBe(forceScan ? "update-available" : "up-to-date");
      expect(git.mock.calls.some(([args]) => args[0] === "ls-remote" && args.includes(locator) && args.includes("HEAD"))).toBe(true);
      expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
    }
    expect(http).not.toHaveBeenCalled();
  });

  test("detects stale inventory and a modified local checkout with the same remote commit", async () => {
    const { lock, locator } = await addGitSource();
    const state = await stateStore.readState();
    const alpha = state.lockFile.leafInventory.find((leaf) => leaf.linkName === "alpha")!;
    alpha.contentHash = "stale-inventory-hash";
    await stateStore.writeLock(state.lockFile);
    const git = vi.spyOn(gitUtils, "git");

    const stale = unwrap(await checker.check()).items[0]!;
    expect(stale.status).toBe("update-available");
    expect(stale.changed).toEqual([expect.objectContaining({ leafId: alpha.id, kind: "changed" })]);
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);

    await writeRepoFiles(lock.localPath, { "skills/beta/SKILL.md": skillDoc("beta", "Local edit") });
    git.mockClear();
    const dirty = unwrap(await checker.check()).items[0]!;
    expect(dirty.status).toBe("changed-here");
    expect(dirty.localChanges).toEqual([expect.objectContaining({ scope: "source-checkout", path: lock.localPath })]);
    expect(dirty.changed.map((change) => change.leafId)).toEqual([alpha.id]);
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
    await expect(fs.readFile(path.join(lock.localPath, "skills/beta/SKILL.md"), "utf8")).resolves.toContain("Local edit");
  });

  test("detects modified copy projections with project filtering when the remote commit is unchanged", async () => {
    const { lock, locator } = await addGitSource();
    const state = await stateStore.readState();
    const leaf = state.lockFile.leafInventory[0]!;
    const paths = ["global", "first-project", "second-project"].map((name) => path.join(sandbox.targetsRoot, name));
    for (const targetPath of paths) {
      await fs.cp(path.join(lock.localPath, leaf.relativePath), targetPath, { recursive: true });
      const contentHash = await hashDirectory(targetPath, { symlinkPolicy: "preserve-safe" });
      state.lockFile.projections.push({
        target: "codex", sourceId: "example", leafId: leaf.id, targetPath,
        strategy: "copy", status: "active", contentHash, updatedAt: new Date().toISOString(),
        ...(targetPath !== paths[0] ? { projectId: path.basename(targetPath) } : {}),
      });
      await fs.appendFile(path.join(targetPath, "SKILL.md"), "\nLocal edit\n");
    }
    await stateStore.writeLock(state.lockFile);
    const git = vi.spyOn(gitUtils, "git");

    const item = unwrap(await checker.check({ projectIds: ["first-project"] })).items[0]!;
    expect(item.status).toBe("changed-here");
    expect(item.localChanges).toEqual([
      expect.objectContaining({ scope: "global-target", path: paths[0] }),
      expect.objectContaining({ scope: "project-target", path: paths[1] }),
    ]);
    expect(item.affectedProjections.map((projection) => projection.targetPath)).toEqual(paths.slice(0, 2));
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
  });

  test("reports remote additions, removals and changes, reusing objects on repeated checks and apply", async () => {
    const { repo, lock, locator } = await addGitSource();
    await writeRepoFiles(repo, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Changed upstream"),
      "skills/gamma/SKILL.md": skillDoc("gamma", "Added upstream"),
    });
    await fs.rm(path.join(repo, "skills/beta"), { recursive: true });
    const upstream = await commit(repo);
    const git = vi.spyOn(gitUtils, "git");
    const first = unwrap(await checker.check()).items[0]!;
    expect(first).toMatchObject({ status: "upstream-removed", upstreamRevision: { commit: upstream } });
    expect(first.changed.map((change) => change.leafId)).toEqual(["example:skills/alpha"]);
    expect(first.added.map((change) => change.leafId)).toEqual(["example:skills/gamma"]);
    expect(first.removed.map((change) => change.leafId)).toEqual(["example:skills/beta"]);
    expect(remoteTransfers(git.mock.calls, locator).length).toBeGreaterThan(0);
    expect((await stateStore.readState()).lockFile.sources.example).toEqual(lock);

    git.mockClear();
    const repeated = unwrap(await checker.check()).items[0]!;
    expect(repeated.status).toBe(first.status);
    expect(repeated.upstreamRevision).toMatchObject({ commit: upstream });
    expect(repeated.changed.map((change) => change.leafId)).toEqual(first.changed.map((change) => change.leafId));
    expect(repeated.added.map((change) => change.leafId)).toEqual(first.added.map((change) => change.leafId));
    expect(repeated.removed.map((change) => change.leafId)).toEqual(first.removed.map((change) => change.leafId));
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);

    git.mockClear();
    const applied = unwrap(await authority.updateSources(["example"]));
    expect(applied.status).toBe("updated");
    expect((await stateStore.readState()).lockFile.sources.example?.revision).toMatchObject({ commit: upstream });
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
  });

  test("reports a missing locked branch and unavailable remote while independent sources succeed", async () => {
    const missingBranch = await addGitSource("missing-branch", "release");
    const offline = await addGitSource("unavailable");
    await addGitSource("healthy");
    await gitUtils.git(["branch", "-D", "release"], { cwd: missingBranch.repo });
    await fs.rename(offline.repo, `${offline.repo}-offline`);
    const git = vi.spyOn(gitUtils, "git");
    const http = vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("Unexpected HTTP request"));

    const result = unwrap(await checker.check());
    expect(result.status).toBe("partial");
    expect(result.items.map((item) => [item.sourceId, item.status])).toEqual([
      ["missing-branch", "check-failed"], ["unavailable", "check-failed"], ["healthy", "up-to-date"],
    ]);
    expect(result.items[0]?.diagnostics.length).toBeGreaterThan(0);
    expect(result.items[1]?.diagnostics.length).toBeGreaterThan(0);
    expect(git.mock.calls.some(([args]) => args[0] === "ls-remote" && args.includes(missingBranch.locator) && args.includes("refs/heads/release"))).toBe(true);
    expect(http).not.toHaveBeenCalled();
  });

  function cacheRoot() {
    return path.join(sandbox.stateRoot, "catalog", "update-checks", "git-objects");
  }

  test("keeps one pending cache per source, drops it on rollback or uninstall, and guards newer cache from stale discard", async () => {
    const git = vi.spyOn(gitUtils, "git");
    const { repo, lock, locator } = await addGitSource();
    const defaultBranch = await gitUtils.git(["branch", "--show-current"], { cwd: repo });
    const initialCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });

    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Pending B") });
    await commit(repo);
    git.mockClear();
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    const slotKeys = await fs.readdir(cacheRoot());
    expect(slotKeys).toHaveLength(1);

    const revisionB = unwrap(await checker.check()).items[0]!.upstreamRevision;
    if (!revisionB || revisionB.provider !== "git" || !revisionB.commit) throw new Error("Expected Git upstream revision");
    const pendingB = revisionB.commit;
    git.mockClear();
    const repeated = unwrap(await checker.check()).items[0]!;
    expect(repeated.status).toBe("update-available");
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);

    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Pending C") });
    await commit(repo);
    const commitC = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toEqual(slotKeys);
    expect((await fs.readFile(path.join(cacheRoot(), slotKeys[0]!, "commit"), "utf8"))).toBe(commitC);
    expect(commitC).not.toBe(pendingB);

    await discardGitUpdateCache({ stateRoot: sandbox.stateRoot, sourceId: "example", commit: pendingB });
    expect((await fs.readFile(path.join(cacheRoot(), slotKeys[0]!, "commit"), "utf8"))).toBe(commitC);
    await discardGitUpdateCache({ stateRoot: sandbox.stateRoot, sourceId: "example", commit: commitC });
    expect(await fs.readdir(cacheRoot())).toEqual([]);

    await gitUtils.git(["checkout", "-B", "release", initialCommit], { cwd: repo });
    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Branch B only") });
    await commit(repo);
    const branchBCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });
    await gitUtils.git(["checkout", "-b", "other-branch", initialCommit], { cwd: repo });
    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Other branch") });
    await commit(repo);
    const otherCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });

    const state = await stateStore.readState();
    await stateStore.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, example: { ...lock, originBranch: "release" } },
    });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toEqual(slotKeys);

    await stateStore.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, example: { ...lock, originBranch: "other-branch" } },
    });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toEqual(slotKeys);
    expect(await fs.readFile(path.join(cacheRoot(), slotKeys[0]!, "commit"), "utf8")).toBe(otherCommit);
    expect(otherCommit).not.toBe(branchBCommit);

    await gitUtils.git(["checkout", defaultBranch], { cwd: repo });
    await gitUtils.git(["reset", "--hard", otherCommit], { cwd: repo });
    await stateStore.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, example: { ...lock } },
    });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toEqual(slotKeys);
    await gitUtils.git(["reset", "--hard", initialCommit], { cwd: repo });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("up-to-date");
    expect(await fs.readdir(cacheRoot())).toEqual([]);

    await stateStore.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, example: { ...lock, originBranch: "other-branch" } },
    });
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toHaveLength(1);
    unwrap(await authority.removeSource(["example"]));
    expect(await fs.readdir(cacheRoot())).toEqual([]);
    await fs.mkdir(path.join(cacheRoot(), "0".repeat(64)), { recursive: true });
    await checker.check();
    expect(await fs.readdir(cacheRoot())).toEqual([]);
  }, 20_000);

  test("verifies remote and caches pending snapshots for a Git source whose lock revision has no commit", async () => {
    const git = vi.spyOn(gitUtils, "git");
    const http = vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("Unexpected HTTP request"));
    const { repo, lock, locator } = await addGitSource();
    const state = await stateStore.readState();
    await stateStore.writeLock({
      ...state.lockFile,
      sources: {
        ...state.lockFile.sources,
        example: { ...lock, revision: { provider: "git", capturedAt: new Date().toISOString() } },
      },
    });
    await writeRepoFiles(repo, { "skills/gamma/SKILL.md": skillDoc("gamma", "Added") });
    await commit(repo);
    const remoteCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });

    const first = unwrap(await checker.check()).items[0]!;
    expect(first.status).toBe("update-available");
    expect(first.upstreamRevision).toMatchObject({ commit: remoteCommit });
    git.mockClear();
    const second = unwrap(await checker.check()).items[0]!;
    expect(second.status).toBe("update-available");
    expect(second.upstreamRevision).toMatchObject({ commit: remoteCommit });
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
    expect(http).not.toHaveBeenCalled();
  });

  test("rebuilds from remote without seeding from an unmanaged lock checkout path even when it has the locked commit", async () => {
    const { repo, lock, locator } = await addGitSource();
    const outside = path.join(sandbox.sandboxRoot, "outside-clone");
    await gitUtils.git(["clone", repo, outside]);
    const symlinkPath = path.join(sandbox.sandboxRoot, "linked-checkout");
    await fs.symlink(outside, symlinkPath);
    const state = await stateStore.readState();
    await stateStore.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, example: { ...lock, localPath: symlinkPath } },
    });
    const git = vi.spyOn(gitUtils, "git");
    const item = unwrap(await checker.check()).items[0]!;
    expect(item.status).toBe("up-to-date");
    expect(remoteTransfers(git.mock.calls, locator).length).toBeGreaterThan(0);
  });

  test("does not create object cache directories during pending previews when no cache exists", async () => {
    const { repo } = await addGitSource();
    await writeRepoFiles(repo, { "skills/preview-only/SKILL.md": skillDoc("preview-only", "Preview") });
    await commit(repo);
    const result = unwrap(await checker.check({ persistCache: false })).items[0]!;
    expect(result.status).toBe("update-available");
    await expect(fs.lstat(path.join(cacheRoot()))).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("reuses a pending SHA-256 shallow pack across repeated checks without transferring objects", async () => {
    const repo = path.join(sandbox.sandboxRoot, "sha256-repo");
    await fs.mkdir(repo, { recursive: true });
    await gitUtils.git(["init", "--object-format=sha256"], { cwd: repo });
    await gitUtils.git(["config", "user.name", "Fixture"], { cwd: repo });
    await gitUtils.git(["config", "user.email", "fixture@example.invalid"], { cwd: repo });
    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "SHA256 initial") });
    await gitUtils.git(["add", "-A"], { cwd: repo });
    await gitUtils.git(["commit", "-m", "initial"], { cwd: repo });
    const locator = pathToFileURL(repo).href;
    unwrap(await authority.addSource(locator, { sourceIdOverride: "sha256" }));
    const before = (await stateStore.readState()).lockFile.sources["sha256"]!;

    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "SHA256 updated") });
    await gitUtils.git(["commit", "-am", "update"], { cwd: repo });
    const remoteCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });
    expect(remoteCommit).toHaveLength(64);

    const git = vi.spyOn(gitUtils, "git");
    const first = unwrap(await checker.check()).items[0]!;
    expect(first.status).toBe("update-available");
    expect(first.upstreamRevision).toMatchObject({ commit: remoteCommit });
    expect(remoteTransfers(git.mock.calls, locator).length).toBeGreaterThan(0);

    git.mockClear();
    const second = unwrap(await checker.check()).items[0]!;
    expect(second.status).toBe("update-available");
    expect(second.upstreamRevision).toMatchObject({ commit: remoteCommit });
    expect(remoteTransfers(git.mock.calls, locator)).toEqual([]);
    expect((await stateStore.readState()).lockFile.sources["sha256"]).toEqual(before);
  });

  test("clears a stale pending cache after rollback even when installed objects are missing", async () => {
    const { repo, lock, locator } = await addGitSource();
    const initialCommit = await gitUtils.git(["rev-parse", "HEAD"], { cwd: repo });
    await writeRepoFiles(repo, { "skills/alpha/SKILL.md": skillDoc("alpha", "Pending then rolled back") });
    await commit(repo);
    expect(unwrap(await checker.check()).items[0]?.status).toBe("update-available");
    expect(await fs.readdir(cacheRoot())).toHaveLength(1);

    await fs.rm(lock.localPath, { recursive: true, force: true });
    await gitUtils.git(["reset", "--hard", initialCommit], { cwd: repo });
    const git = vi.spyOn(gitUtils, "git");
    const after = unwrap(await checker.check()).items[0]!;
    expect(after.status).toBe("up-to-date");
    expect(remoteTransfers(git.mock.calls, locator).length).toBeGreaterThan(0);
    expect(await fs.readdir(cacheRoot())).toEqual([]);
  });
});
