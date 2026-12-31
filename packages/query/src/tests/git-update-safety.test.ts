import fs from "node:fs/promises";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { describe, expect, test, vi } from "vitest";
import { git } from "@skill-flow/integration/utils/git";
import { StateStore } from "@skill-flow/storage/state-store";
import { SkillFlowApp } from "../runtime.js";
import { createRepo, skillDoc, useSkillFlowSandbox, writeRepoFiles } from "./test-helpers.js";

describe.sequential("Git update safety", () => {
  const sandbox = useSkillFlowSandbox();

  async function fixture() {
    const app = new SkillFlowApp();
    const repo = await createRepo(sandbox.sandboxRoot, {
      "alpha/SKILL.md": skillDoc("alpha", "Original"),
    });
    const added = await app.addSource(pathToFileURL(repo).href, { sourceIdOverride: "tracked" });
    if (!added.ok) throw new Error(JSON.stringify(added.errors));
    const checkout = app.store.getSourceCheckoutPath("git", "tracked");
    const initial = await git(["rev-parse", "HEAD"], { cwd: checkout });
    const publish = async (label: string) => {
      await writeRepoFiles(repo, { "alpha/SKILL.md": skillDoc("alpha", label) });
      await git(["commit", "-am", label], { cwd: repo });
    };
    await publish("Checked");
    return { app, publish, checkout, initial };
  }

  test("refuses to apply an upstream revision that moved after the safety check", async () => {
    const { app, publish, checkout, initial } = await fixture();
    const check = app.sourceUpdateCheckService.check.bind(app.sourceUpdateCheckService);
    vi.spyOn(app.sourceUpdateCheckService, "check").mockImplementationOnce(async (options) => {
      const checked = await check(options);
      await publish("Not reviewed");
      return checked;
    });
    const result = await app.updateSources(["tracked"], undefined, { mode: "apply-safe" });
    expect(result.ok).toBe(false);
    expect(await git(["rev-parse", "HEAD"], { cwd: checkout })).toBe(initial);
    expect(await fs.readFile(path.join(checkout, "alpha/SKILL.md"), "utf8")).toContain("Original");
  });

  test("a failed Git check cannot be silently retried as an unchecked update", async () => {
    const { app, checkout, initial } = await fixture();
    const check = app.sourceUpdateCheckService.check.bind(app.sourceUpdateCheckService);
    vi.spyOn(app.sourceUpdateCheckService, "check").mockImplementationOnce(async (options) => {
      const checked = await check(options);
      if (!checked.ok) throw new Error(JSON.stringify(checked.errors));
      const item = checked.data.items[0]!;
      item.status = "check-failed";
      item.diagnostics = [{ code: "UPDATE_CHECK_FAILED", message: "Remote not available" }];
      checked.data.status = "failed";
      return checked;
    });
    const result = await app.updateSources(["tracked"]);
    expect(result.ok).toBe(false);
    expect(await git(["rev-parse", "HEAD"], { cwd: checkout })).toBe(initial);
  });

  test("a failed Git check emits a single failed terminal phase without precheck unchanged progress", async () => {
    const app = new SkillFlowApp();
    const repo = await createRepo(sandbox.sandboxRoot, {
      "alpha/SKILL.md": skillDoc("alpha", "Original"),
    });
    const added = await app.addSource(pathToFileURL(repo).href, { sourceIdOverride: "tracked" });
    if (!added.ok) throw new Error(JSON.stringify(added.errors));
    const sourceId = added.data.manifest.id;
    const phases: string[] = [];
    vi.spyOn(app.sourceUpdateCheckService, "check").mockResolvedValueOnce({
      ok: true,
      warnings: [],
      errors: [],
      data: {
        checkedAt: new Date().toISOString(),
        status: "failed",
        items: [{
          sourceId,
          status: "check-failed",
          added: [],
          removed: [],
          changed: [],
          localChanges: [],
          affectedProjections: [],
          checkedAt: new Date().toISOString(),
          diagnostics: [{ code: "UPDATE_CHECK_FAILED", message: "temporary probe failure" }],
        }],
        warnings: [],
      },
    });
    const result = await app.updateSources(
      [sourceId],
      (progress) => { if (progress.sourceId === sourceId) phases.push(progress.phase); },
      { mode: "apply-safe" },
    );
    expect(result.ok).toBe(false);
    expect(phases).toEqual(["failed"]);
  });

  test("a failed Git check does not bypass full-batch ownership preflight before another source commits", async () => {
    const app = new SkillFlowApp();
    const repoA = await createRepo(sandbox.sandboxRoot, { "alpha/SKILL.md": skillDoc("alpha", "Original A") });
    const repoB = await createRepo(sandbox.sandboxRoot, { "beta/SKILL.md": skillDoc("beta", "Original B") });
    for (const [id, repo] of [["good", repoA], ["bad", repoB]] as const) {
      const added = await app.addSource(pathToFileURL(repo).href, { sourceIdOverride: id });
      if (!added.ok) throw new Error(JSON.stringify(added.errors));
    }
    const goodCheckout = app.store.getSourceCheckoutPath("git", "good");
    const goodInitial = await git(["rev-parse", "HEAD"], { cwd: goodCheckout });
    await writeRepoFiles(repoA, { "alpha/SKILL.md": skillDoc("alpha", "Upstream A") });
    await git(["commit", "-am", "A update"], { cwd: repoA });

    const store = new StateStore(sandbox.stateRoot);
    const state = await store.readState();
    const badLock = state.lockFile.sources["bad"]!;
    await store.writeLock({
      ...state.lockFile,
      sources: { ...state.lockFile.sources, bad: { ...badLock, localPath: path.join(sandbox.sandboxRoot, "outside-managed") } },
    });

    const check = app.sourceUpdateCheckService.check.bind(app.sourceUpdateCheckService);
    vi.spyOn(app.sourceUpdateCheckService, "check").mockImplementationOnce(async (options) => {
      const checked = await check(options);
      if (!checked.ok) throw new Error(JSON.stringify(checked.errors));
      const bad = checked.data.items.find((item) => item.sourceId === "bad")!;
      bad.status = "check-failed";
      bad.diagnostics = [{ code: "UPDATE_CHECK_FAILED", message: "probe failed" }];
      return checked;
    });
    const result = await app.updateSources(["good", "bad"]);
    expect(result.ok).toBe(false);
    expect(await git(["rev-parse", "HEAD"], { cwd: goodCheckout })).toBe(goodInitial);
    await expect(fs.readFile(path.join(goodCheckout, "alpha/SKILL.md"), "utf8")).resolves.toContain("Original A");
  });

  test("an unreachable Git source fails without fallback flags while a healthy source updates", async () => {
    const app = new SkillFlowApp();
    const repoA = await createRepo(sandbox.sandboxRoot, { "alpha/SKILL.md": skillDoc("alpha", "Original A") });
    const repoB = await createRepo(sandbox.sandboxRoot, { "beta/SKILL.md": skillDoc("beta", "Original B") });
    for (const [id, repo] of [["good", repoA], ["offline", repoB]] as const) {
      const added = await app.addSource(pathToFileURL(repo).href, { sourceIdOverride: id });
      if (!added.ok) throw new Error(JSON.stringify(added.errors));
    }
    await writeRepoFiles(repoA, { "alpha/SKILL.md": skillDoc("alpha", "Upstream A") });
    await git(["commit", "-am", "A update"], { cwd: repoA });
    await fs.rename(repoB, `${repoB}-moved-away`);

    const result = await app.updateSources(["good", "offline"]);
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.data.updated.some((item) => item.sourceId === "good" && item.changed)).toBe(true);
    expect(result.data.failed?.map((item) => item.sourceId)).toEqual(["offline"]);
    expect(result.data.precheckFallbackSourceIds ?? []).not.toContain("offline");
    expect(result.warnings.some((warning) => warning.code === "SOURCE_REMOTE_PRECHECK_FALLBACK")).toBe(false);
  });
});
