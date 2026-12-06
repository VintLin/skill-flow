import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { SkillFlowApp } from "../runtime.js";
import {
  createRepo,
  skillDoc,
  useSkillFlowSandbox,
} from "./test-helpers.js";

describe.sequential("applyDraft and listWorkflows performance invariants", () => {
  const sandbox = useSkillFlowSandbox();

  test("applyDraft scopes reconciliation to the primary source when no cross-group link names collide", async () => {
    const repoAlpha = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha-one/SKILL.md": skillDoc("alpha-one", "Alpha one."),
      "skills/alpha-two/SKILL.md": skillDoc("alpha-two", "Alpha two."),
    }, "repo-alpha");
    const repoBeta = await createRepo(sandbox.sandboxRoot, {
      "skills/beta-one/SKILL.md": skillDoc("beta-one", "Beta one."),
      "skills/beta-two/SKILL.md": skillDoc("beta-two", "Beta two."),
    }, "repo-beta");

    const app = new SkillFlowApp();
    const importedAlpha = await app.importSource(repoAlpha, {
      skillSelectionMode: "all",
      selectedSkills: [],
      enabledTargets: ["codex"],
    });
    expect(importedAlpha.ok).toBe(true);
    const importedBeta = await app.importSource(repoBeta, {
      skillSelectionMode: "all",
      selectedSkills: [],
      enabledTargets: ["codex"],
    });
    expect(importedBeta.ok).toBe(true);

    const listed = await app.listWorkflows();
    expect(listed.ok).toBe(true);
    if (!listed.ok) {
      return;
    }

    const alphaSummary = listed.data.summaries.find((summary) =>
      summary.leafs.some((leaf) => leaf.linkName === "alpha-one"),
    );
    const betaSummary = listed.data.summaries.find((summary) =>
      summary.leafs.some((leaf) => leaf.linkName === "beta-one"),
    );
    expect(alphaSummary).toBeDefined();
    expect(betaSummary).toBeDefined();
    if (!alphaSummary || !betaSummary) {
      return;
    }

    const applied = await app.applyDraft(alphaSummary.source.id, {
      selectedLeafIds: [alphaSummary.leafs[0]!.id],
      enabledTargets: ["codex"],
    });
    expect(applied.ok).toBe(true);
    if (!applied.ok) {
      return;
    }

    const reconciledSourceIds = new Set(applied.data.actions.map((action) => action.sourceId));
    expect(reconciledSourceIds.has(alphaSummary.source.id)).toBe(true);
    expect(reconciledSourceIds.has(betaSummary.source.id)).toBe(false);
  });

  test("applyDraft still reconciles another active source when a cross-group link name collision resolves", async () => {
    const repoFirst = await createRepo(sandbox.sandboxRoot, {
      "skills/shared-skill/SKILL.md": skillDoc("shared-skill", "First shared."),
    }, "repo-first");
    const repoSecond = await createRepo(sandbox.sandboxRoot, {
      "skills/shared-skill/SKILL.md": skillDoc("shared-skill", "Second shared."),
    }, "repo-second");

    const app = new SkillFlowApp();
    expect((await app.importSource(repoFirst, {
      skillSelectionMode: "all",
      selectedSkills: [],
      enabledTargets: ["codex"],
    })).ok).toBe(true);
    expect((await app.importSource(repoSecond, {
      skillSelectionMode: "all",
      selectedSkills: [],
      enabledTargets: ["codex"],
    })).ok).toBe(true);

    const listed = await app.listWorkflows();
    expect(listed.ok).toBe(true);
    if (!listed.ok) {
      return;
    }
    const [firstSummary, secondSummary] = listed.data.summaries;
    expect(firstSummary).toBeDefined();
    expect(secondSummary).toBeDefined();
    if (!firstSummary || !secondSummary) {
      return;
    }

    const applied = await app.applyDraft(firstSummary.source.id, {
      selectedLeafIds: firstSummary.leafs.map((leaf) => leaf.id),
      enabledTargets: [],
    });
    expect(applied.ok).toBe(true);
    if (!applied.ok) {
      return;
    }

    const reconciledSourceIds = new Set(applied.data.actions.map((action) => action.sourceId));
    expect(reconciledSourceIds.has(firstSummary.source.id)).toBe(true);
    expect(reconciledSourceIds.has(secondSummary.source.id)).toBe(true);
  });

  test("listWorkflows avoids rewriting preferences.json when project scope preferences are unchanged", async () => {
    const app = new SkillFlowApp();
    expect((await app.listWorkflows()).ok).toBe(true);

    const preferencesPath = path.join(sandbox.stateRoot, "preferences.json");
    const statBefore = await fs.stat(preferencesPath);

    await new Promise((resolve) => setTimeout(resolve, 25));
    expect((await app.listWorkflows()).ok).toBe(true);

    const statAfter = await fs.stat(preferencesPath);
    expect(statAfter.mtimeMs).toBe(statBefore.mtimeMs);
  });
});
