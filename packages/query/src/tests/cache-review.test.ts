import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test, vi } from "vitest";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { SkillFlowApp } from "../runtime.js";
import { createRepo, pathExists, useSkillFlowSandbox } from "./test-helpers.js";

describe.sequential("Doctor cache review", () => {
  const sandbox = useSkillFlowSandbox();
  const at = (...parts: string[]) => path.join(sandbox.stateRoot, ...parts);
  const checks = (...parts: string[]) => at("catalog", "update-checks", ...parts);
  const dead = 1234567;

  async function put(file: string, data = "{}") {
    await fs.mkdir(path.dirname(file), { recursive: true });
    await fs.writeFile(file, data);
    return file;
  }

  async function checkout(group: "legacy" | "work", pid = dead, recent = false) {
    const name = `check-${pid}-${randomUUID()}`;
    const dir = group === "legacy" ? at("source", "git", "." + name) : checks("work", name);
    await put(path.join(dir, "sub", "payload"), "example");
    if (!recent) await fs.utimes(dir, new Date(0), new Date(0));
    return dir;
  }

  function simulateProcesses() {
    vi.spyOn(process, "kill").mockImplementation((pid, signal) => {
      if (signal !== 0) throw new Error("Unexpected signal");
      if (pid === process.pid) return true;
      throw Object.assign(new Error(), { code: pid === dead ? "ESRCH" : "EPERM" });
    });
  }

  async function preview() {
    const result = await new SkillFlowApp().previewCache();
    if (!result.ok) throw new Error(JSON.stringify(result.errors));
    return result.data;
  }

  test("preview neither initializes state nor recovers a journal", async () => {
    expect(await preview()).toMatchObject({ complete: true, entries: [], eligibleBytes: 0 });
    expect(await pathExists(sandbox.stateRoot)).toBe(false);
    const file = await put(at("catalog", "source-metadata.json"));
    const plan = await preview();
    expect(plan).toMatchObject({ complete: true, eligibleBytes: 2 });
    expect(await fs.readdir(sandbox.stateRoot)).toEqual(["catalog"]);
    const journal = await put(at("recovery", "active.json"), "interrupted");
    const app = new SkillFlowApp();
    for (const result of [await app.previewCache(), await app.clearCache(plan.digest, ["metadata"])]) {
      expect(result).toMatchObject({ ok: false, errors: [{ code: "RECOVERY_REQUIRED" }] });
    }
    expect(await fs.readFile(journal, "utf8")).toBe("interrupted");
    expect(await fs.readFile(file, "utf8")).toBe("{}");
    expect((await fs.readdir(sandbox.stateRoot)).sort()).toEqual(["catalog", "recovery"]);
  });

  test("only selected entries are removed, never legacy checkouts, Git objects or unrelated data", async () => {
    simulateProcesses();
    await new StateStore(sandbox.stateRoot).init();
    const metadata = await put(at("catalog", "import-data.json"));
    const orphan = await checkout("work");
    const review = await checkout("legacy");
    const active = await checkout("work", process.pid);
    const unknown = await checkout("legacy", dead + 1);
    const recent = await checkout("work", dead, true);
    const keep = [
      await put(checks("git-objects", "pack")),
      await put(checks("work", "check-1234567-unrelated", "payload")),
      await put(at("source", "git", "repo", ".git", "HEAD")),
      await put(at("backups", "payload")),
      await put(at("catalog", "import-preparations", "active", "payload")),
    ];
    const plan = await preview();
    expect(plan).toMatchObject({ complete: true, eligibleBytes: 9 });
    expect(plan.entries).toHaveLength(7);
    expect(plan.entries).toEqual(expect.arrayContaining([
      expect.objectContaining({ path: orphan, disposition: "eligible", reason: "EXPIRED_WORK" }),
      expect.objectContaining({ path: review, disposition: "review", pid: dead, bytes: 7, modifiedAt: new Date(0).toISOString() }),
      expect.objectContaining({ path: active, disposition: "protected", reason: "OWNER_ACTIVE" }),
      expect.objectContaining({ path: unknown, disposition: "protected", reason: "OWNER_UNKNOWN" }),
      expect.objectContaining({ path: recent, disposition: "protected", reason: "RECENT_WORK" }),
      expect.objectContaining({ group: "git-objects", disposition: "protected", bytes: 2 }),
    ]));
    const app = new SkillFlowApp();
    expect(await app.clearCache(plan.digest, ["work"])).toMatchObject({
      ok: true, data: { removed: 1, removedBytes: 7, skipped: 0, failed: 0 },
    });
    expect(await pathExists(orphan)).toBe(false);
    expect(await app.clearCache(plan.digest, ["metadata"])).toMatchObject({ ok: false, errors: [{ code: "PLAN_CHANGED" }] });
    expect(await pathExists(metadata)).toBe(true);
    expect(await app.clearCache((await preview()).digest, ["metadata"])).toMatchObject({ ok: true, data: { removedBytes: 2 } });
    expect(await pathExists(metadata)).toBe(false);
    for (const dir of [review, active, unknown, recent]) {
      expect(await fs.readFile(path.join(dir, "sub", "payload"), "utf8")).toBe("example");
    }
    for (const file of keep) expect(await fs.readFile(file, "utf8")).toBe("{}");
  });

  test("only an exact per-source result whose source no longer exists qualifies", async () => {
    const store = new StateStore(sandbox.stateRoot);
    const results = new UpdateCheckCacheStore(sandbox.stateRoot);
    const checkedAt = new Date().toISOString();
    for (const sourceId of ["current", "gone/one", "mismatch"]) {
      await results.write(sourceId, {
        checkedAt, status: "up-to-date", warnings: [],
        items: [{ sourceId, checkedAt, status: "up-to-date", added: [], removed: [], changed: [],
          localChanges: [], affectedProjections: [], diagnostics: [] }],
      });
    }
    await fs.rename(results.getPath("mismatch"), checks("other.json"));
    await put(checks("invalid.json"), "{");
    await put(checks("unrelated.json"));
    expect((await preview()).eligibleBytes).toBe(0);
    const state = await store.readState();
    state.manifest.sources.push({
      id: "current", kind: "git", locator: "https://example.org/current", canonicalLocator: "https://example.org/current",
      displayName: "current", enabled: true, createdAt: checkedAt, updatedAt: checkedAt,
    });
    await store.writeState(state);
    const plan = await preview();
    expect(plan.entries.filter(entry => entry.disposition === "eligible").map(entry => entry.path))
      .toEqual([results.getPath("gone/one")]);
    expect(await new SkillFlowApp().clearCache(plan.digest, ["results"])).toMatchObject({ ok: true, data: { removed: 1 } });
    expect((await fs.readdir(checks())).sort()).toEqual(["current.json", "invalid.json", "other.json", "unrelated.json"]);
  });

  test("source, leaf, projection, observed and import references protect directories and descendants", async () => {
    simulateProcesses();
    const store = new StateStore(sandbox.stateRoot);
    const state = await store.readState();
    const locator = await checkout("legacy");
    const leaf = await checkout("work");
    const observed = await checkout("legacy");
    const projection = await checkout("work");
    const prepared = await checkout("work");
    const now = new Date().toISOString();
    state.manifest.sources.push({
      id: "local", kind: "local", locator: "local", canonicalLocator: locator, displayName: "local", enabled: true,
      createdAt: now, updatedAt: now, observedPaths: [{ path: "/example", realPath: observed, observedAt: now }],
    });
    state.lockFile.leafInventory.push({
      id: "l", sourceId: "local", linkName: "l", title: "", description: "", absolutePath: path.join(leaf, "sub"),
      skillFilePath: path.join(leaf, "sub", "payload"), relativePath: "sub", valid: true, contentHash: "hash",
    });
    state.lockFile.projections.push({
      sourceId: "local", leafId: "l", target: "codex", targetPath: projection, strategy: "copy",
      status: "active", contentHash: "hash", updatedAt: now,
    });
    await store.writeState(state);
    await put(at("catalog", "import-preparations.json"), JSON.stringify({ records: { p: { checkoutPath: prepared } } }));
    const plan = await preview();
    expect(plan).toMatchObject({ complete: true, eligibleBytes: 0 });
    expect(plan.entries).toHaveLength(5);
    for (const entry of plan.entries) expect(entry).toMatchObject({ disposition: "protected", reason: "REFERENCED" });
  });

  test("a changed descendant or replacement invalidates the entire confirmation before any delete", async () => {
    simulateProcesses();
    const file = await put(at("catalog", "source-metadata.json"));
    const work = await checkout("work");
    const app = new SkillFlowApp();
    const first = await preview();
    await fs.writeFile(path.join(work, "sub", "payload"), "changed");
    expect(await app.clearCache(first.digest, ["metadata"])).toMatchObject({ ok: false, errors: [{ code: "PLAN_CHANGED" }] });
    const second = await preview();
    await fs.rename(await put(at("other")), file);
    expect(await app.clearCache(second.digest, ["work"])).toMatchObject({ ok: false, errors: [{ code: "PLAN_CHANGED" }] });
    expect(await pathExists(work)).toBe(true);
    expect(await pathExists(file)).toBe(true);
  });

  test("never follows redirected parents, linked files, or links inside checkouts", async () => {
    simulateProcesses();
    const work = await checkout("work");
    const outside = path.join(sandbox.sandboxRoot, "outside");
    const file = await put(path.join(outside, "import-data.json"));
    await fs.symlink(outside, path.join(work, "sub", "linked"), "junction");
    await fs.link(file, at("catalog", "source-metadata.json"));
    const plan = await preview();
    expect(plan.eligibleBytes).toBe(0);
    expect(plan.entries.map(entry => entry.reason)).toEqual(["UNSAFE_PATH", "UNSAFE_PATH"]);
    await fs.rename(at("catalog"), at("saved"));
    await fs.symlink(outside, at("catalog"), "junction");
    expect(await preview()).toMatchObject({ complete: false, digest: "" });
    expect(await new SkillFlowApp().clearCache(plan.digest, ["metadata"])).toMatchObject({ ok: false });
    expect(await fs.readFile(file, "utf8")).toBe("{}");
  });

  test("incomplete authority invalidates all eligible entries", async () => {
    const metadata = await put(at("catalog", "import-data.json"));
    const { digest } = await preview();
    await put(at("manifest.json"));
    expect(await preview()).toMatchObject({ complete: false, digest: "", eligibleBytes: 0 });
    expect(await new SkillFlowApp().clearCache(digest, ["metadata"])).toMatchObject({ ok: false });
    expect(await fs.readFile(metadata, "utf8")).toBe("{}");
  });

  test("Git hints come from local files without exposing credentials", async () => {
    simulateProcesses();
    const dir = await checkout("legacy");
    const git = path.join(dir, ".git");
    const config = '[remote "origin"]\n  url = https://secret:password@example.org/owner/repo.git?token=token#fragment\n';
    const commit = "a".repeat(40);
    await put(path.join(git, "config"), config);
    await put(path.join(git, "HEAD"), "ref: refs/heads/main\n");
    await put(path.join(git, "refs", "heads", "main"), commit + "\n");
    await fs.utimes(dir, new Date(0), new Date(0));
    const plan = await preview();
    expect(plan.entries).toMatchObject([{ disposition: "review", remote: "https://example.org/owner/repo", commit }]);
    expect(JSON.stringify(plan)).not.toMatch(/secret|password|token|fragment/);
    expect(await fs.readFile(path.join(git, "config"), "utf8")).toBe(config);
  });

  test("a new authority reference through an alias cancels confirmation", async () => {
    simulateProcesses();
    const store = new StateStore(sandbox.stateRoot);
    const state = await store.readState();
    const dir = await checkout("work");
    const alias = path.join(sandbox.sandboxRoot, "alias");
    await fs.symlink(dir, alias, "junction");
    const original = await preview();
    expect(original.eligibleBytes).toBe(7);
    state.preferences.recentProjects.push({
      projectId: "p", title: "project", projectPath: path.join(alias, "missing"), lastActivityAt: new Date().toISOString(),
    });
    await store.writeState(state);
    expect((await preview()).entries).toMatchObject([{ reason: "REFERENCED" }]);
    expect(await new SkillFlowApp().clearCache(original.digest, ["work"])).toMatchObject({
      ok: false, errors: [{ code: "PLAN_CHANGED" }],
    });
    expect(await pathExists(dir)).toBe(true);
  });

  test("retains Git data used by worktrees outside an expired workspace", async () => {
    simulateProcesses();
    const primary = await checkout("work");
    const repo = await createRepo(primary, { "README.md": "worktree" });
    const linked = path.join(sandbox.sandboxRoot, "linked");
    execFileSync("git", ["-C", repo, "worktree", "add", "--quiet", "--detach", linked]);
    const separate = await checkout("work");
    const project = path.join(sandbox.sandboxRoot, "project");
    execFileSync("git", ["init", "--quiet", "--separate-git-dir", path.join(separate, "gitdir"), project]);
    for (const dir of [primary, separate]) await fs.utimes(dir, new Date(0), new Date(0));

    const plan = await preview();
    expect(plan.entries).toMatchObject([
      { disposition: "protected", reason: "REFERENCED" },
      { disposition: "protected", reason: "REFERENCED" },
    ]);
    expect(await new SkillFlowApp().clearCache(plan.digest, ["work"])).toMatchObject({ ok: true, data: { removed: 0 } });
    for (const dir of [linked, project]) {
      expect(execFileSync("git", ["-C", dir, "status", "--porcelain"], { encoding: "utf8" })).toBe("");
    }
  });

  test("a failed directory read prevents all deletion", async () => {
    simulateProcesses();
    const metadata = await put(at("catalog", "import-data.json"));
    const dir = await checkout("work");
    const { digest } = await preview();
    const readdir = fs.readdir.bind(fs);
    vi.spyOn(fs, "readdir").mockImplementation((async (file: unknown, ...args: unknown[]) => {
      if (file === dir) throw Object.assign(new Error(), { code: "EACCES" });
      return Reflect.apply(readdir, fs, [file, ...args]);
    }) as typeof fs.readdir);
    expect(await preview()).toMatchObject({ complete: false, digest: "", eligibleBytes: 0 });
    expect(await new SkillFlowApp().clearCache(digest, ["metadata"])).toMatchObject({ ok: false });
    expect(await fs.readFile(metadata, "utf8")).toBe("{}");
  });

  test("late changes skip a whole workspace and a failed removal does not mask successes", async () => {
    simulateProcesses();
    const metadata = await put(at("catalog", "source-metadata.json"));
    const dir = await checkout("work");
    const denied = await put(at("catalog", "import-data.json"));
    const extra = path.join(dir, "new");
    const { digest } = await preview();
    const unlink = fs.unlink.bind(fs);
    vi.spyOn(fs, "unlink").mockImplementation(async file => {
      if (file === metadata) await put(extra, "preserve");
      if (file === denied) throw Object.assign(new Error(), { code: "EACCES" });
      return unlink(file);
    });
    expect(await new SkillFlowApp().clearCache(digest, ["work", "metadata"])).toMatchObject({
      ok: true, data: { removed: 1, removedBytes: 2, skipped: 1, failed: 1 },
    });
    expect(await fs.readFile(extra, "utf8")).toBe("preserve");
    expect(await fs.readFile(path.join(dir, "sub", "payload"), "utf8")).toBe("example");
    expect(await fs.readFile(denied, "utf8")).toBe("{}");
    expect(await pathExists(metadata)).toBe(false);
  });
});
