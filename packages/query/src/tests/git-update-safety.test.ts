import fs from "node:fs/promises";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { describe, expect, test, vi } from "vitest";
import { git } from "@skill-flow/integration/utils/git";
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
});
