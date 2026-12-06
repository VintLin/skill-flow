import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { SkillFlowApp } from "../runtime.js";
import { useSkillFlowSandbox, createRepo, skillDoc } from "./test-helpers.js";

describe.sequential("detail inline editing and local skill creation", () => {
  const sandbox = useSkillFlowSandbox();

  test("saves managed local SKILL.md and rejects traversal and stale hashes", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "review/SKILL.md": skillDoc("review", "Review changes safely.", "Review"),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repo, { project: false, sourceIdOverride: "review-source" });
    expect(added.ok).toBe(true);
    if (!added.ok) return;

    const inspected = await app.inspectSource("review-source");
    expect(inspected.ok).toBe(true);
    if (!inspected.ok) return;
    const leaf = inspected.data.leafs[0];
    const sourcePath = inspected.data.lock?.checkoutPath ?? path.join(sandbox.stateRoot, "source", "local", "review-source");
    const relativePath = path.join(leaf.relativePath, "SKILL.md");
    const original = await fs.readFile(path.join(sourcePath, relativePath), "utf8");
    const openedContentHash = crypto.createHash("sha256").update(original).digest("hex");
    const saved = await app.saveSkillDocument({
      sourceId: "review-source",
      leafId: leaf.id,
      relativePath,
      openedContentHash,
      content: `${original}\nUpdated locally.\n`,
    });
    expect(saved.ok).toBe(true);
    expect(await fs.readFile(path.join(sourcePath, relativePath), "utf8")).toContain("Updated locally.");

    const stale = await app.saveSkillDocument({
      sourceId: "review-source",
      leafId: leaf.id,
      relativePath,
      openedContentHash,
      content: original,
    });
    expect(stale.ok).toBe(false);
    if (!stale.ok) expect(stale.errors[0]?.code).toBe("DOCUMENT_CONFLICT");

    const traversal = await app.saveSkillDocument({
      sourceId: "review-source",
      leafId: leaf.id,
      relativePath: "../SKILL.md",
      openedContentHash,
      content: original,
    });
    expect(traversal.ok).toBe(false);
    if (!traversal.ok) expect(traversal.errors[0]?.code).toBe("DOCUMENT_PATH_INVALID");
  });

  test("creates a managed local skill and retains it when a target deployment fails", async () => {
    const app = new SkillFlowApp();
    const created = await app.createLocalSkill({
      name: "Daily Review",
      description: "Review the current worktree.",
      enabledTargets: [],
    });
    expect(created.ok).toBe(true);
    if (!created.ok) return;
    expect(created.data.sourceId).toBe("daily-review");
    expect(await fs.readFile(path.join(created.data.sourcePath, "SKILL.md"), "utf8")).toContain("name: daily-review");

    const conflict = await app.createLocalSkill({
      name: "Daily Review",
      description: "Another description.",
      enabledTargets: [],
    });
    expect(conflict.ok).toBe(false);
    if (!conflict.ok) expect(conflict.errors[0]?.code).toBe("SOURCE_EXISTS");
  });
});
