import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test, vi } from "vitest";
import { StateStore } from "@skill-flow/storage/state-store";
import { SkillFlowApp } from "../runtime.js";
import { DeploymentReconciler } from "../deployment-reconciler.js";
import {
  createRepo,
  pathExists,
  skillDoc,
  useSkillFlowSandbox,
  writeRepoFiles,
} from "./test-helpers.js";

describe.sequential("runtime source v2 write chain", () => {
  const sandbox = useSkillFlowSandbox();

  function expectNoLegacyAuthorityApi(app: SkillFlowApp) {
    const store = app.store as unknown as Record<string, unknown>;
    expect(store.readManifest).toBeUndefined();
    expect(store.writeManifest).toBeUndefined();
    expect(store.readLock).toBeUndefined();
    expect(store.writeLock).toBeUndefined();
    expect(store.readState).toBeUndefined();
    expect(store.writeState).toBeUndefined();
    expect(store.readPreferences).toBeUndefined();
    expect(store.writePreferences).toBeUndefined();
  }

  test("addSource writes v2 authority and applies draft without legacy state reads or writes", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/frontend-design/SKILL.md": skillDoc("frontend-design", "Design frontends."),
    });
    const app = new SkillFlowApp();
    expectNoLegacyAuthorityApi(app);

    const added = await app.addSource(repoPath, {
      sourceIdOverride: "design-source",
      draft: {
        selectedLeafIds: ["design-source:skills/frontend-design"],
        enabledTargets: ["codex"],
      },
    });

    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);

    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([
      expect.objectContaining({
        id: "design-source",
        kind: "local",
        locator: repoPath,
      }),
    ]);
    expect(state.manifest.bindings["design-source"]).toEqual({
      sourceId: "design-source",
      selectionMode: "all",
      selectedLeafIds: [],
      enabledTargets: ["codex"],
    });
    expect(state.lockFile.leafInventory).toEqual([
      expect.objectContaining({
        id: "design-source:skills/frontend-design",
        sourceId: "design-source",
        relativePath: "skills/frontend-design",
      }),
    ]);
    expect(state.lockFile.projections).toEqual([
      expect.objectContaining({
        sourceId: "design-source",
        leafId: "design-source:skills/frontend-design",
        target: "codex",
        status: "active",
      }),
    ]);
    await expect(
      pathExists(path.join(sandbox.targetsRoot, "codex", "frontend-design")),
    ).resolves.toBe(true);

    const rawLock = JSON.parse(
      await fs.readFile(path.join(sandbox.stateRoot, "lock.json"), "utf8"),
    ) as Record<string, unknown>;
    expect(rawLock.deployments).toBeUndefined();
  });

  test("rollbackPreparedSource removes a v2 source without active projections", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/frontend-design/SKILL.md": skillDoc("frontend-design", "Design frontends."),
    });
    const app = new SkillFlowApp();

    const added = await app.addSource(repoPath, {
      sourceIdOverride: "design-source",
      project: false,
    });
    expect(added.ok).toBe(true);

    const rolledBack = await app.rollbackPreparedSource("design-source");

    expect(rolledBack.ok).toBe(true);
    if (!rolledBack.ok) {
      return;
    }
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([]);
    expect(state.manifest.bindings["design-source"]).toBeUndefined();
    expect(state.lockFile.sources["design-source"]).toBeUndefined();
    expect(state.lockFile.leafInventory).toEqual([]);
    expect(state.lockFile.projections).toEqual([]);
    await expect(
      pathExists(path.join(sandbox.stateRoot, "source", "local", "design-source")),
    ).resolves.toBe(false);
  });

  test("addSource preserves invalid leaf warnings on the v2 authority path", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "good/SKILL.md": skillDoc("good", "Good description."),
      "bad/SKILL.md": "Broken file",
    });
    const app = new SkillFlowApp();

    const added = await app.addSource(repoPath, {
      sourceIdOverride: "mixed-source",
      project: false,
    });

    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }
    expect(added.data.leafCount).toBe(1);
    expect(added.warnings).toEqual([
      expect.objectContaining({
        code: "INVALID_LEAF",
      }),
    ]);
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.lockFile.leafInventory).toEqual([
      expect.objectContaining({
        id: "mixed-source:good",
        valid: true,
      }),
    ]);
  });

  test("commitPreparedImportSource writes and projects through v2 authority", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
      "skills/write/SKILL.md": skillDoc("write", "Write docs."),
    });
    const app = new SkillFlowApp();
    expectNoLegacyAuthorityApi(app);

    const prepared = await app.prepareImportSource(repoPath);
    expect(prepared.ok).toBe(true);
    if (!prepared.ok || prepared.data.status !== "ready") {
      return;
    }

    const committed = await app.commitPreparedImportSource(prepared.data.preparationId, {
      selectedSkills: [
        { uiId: "skill_review", selector: { kind: "repoPath", path: "skills/review" } },
      ],
      enabledTargets: ["codex"],
    });

    expect(committed.ok).toBe(true);
    if (!committed.ok || committed.data.status !== "ready") {
      return;
    }
    expectNoLegacyAuthorityApi(app);

    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.bindings[committed.data.sourceId]).toEqual({
      sourceId: committed.data.sourceId,
      selectionMode: "selected",
      selectedLeafIds: [`${committed.data.sourceId}:skills/review`],
      enabledTargets: ["codex"],
    });
    expect(state.lockFile.projections).toEqual([
      expect.objectContaining({
        sourceId: committed.data.sourceId,
        leafId: `${committed.data.sourceId}:skills/review`,
        target: "codex",
        status: "active",
      }),
    ]);
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("commitPreparedImportSource keeps its protected transaction scoped to the imported group", async () => {
    const existingRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/existing/SKILL.md": skillDoc("existing", "Existing."),
    });
    const newRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/new/SKILL.md": skillDoc("new", "New."),
    });
    const app = new SkillFlowApp();
    const existing = await app.addSource(existingRepo, {
      sourceIdOverride: "existing-source",
      draft: { selectedLeafIds: ["existing-source:skills/existing"], enabledTargets: ["gemini-cli"] },
    });
    expect(existing.ok).toBe(true);
    await fs.rm(path.join(sandbox.targetsRoot, "gemini-cli", "existing"));

    const prepared = await app.prepareImportSource(newRepo);
    expect(prepared.ok).toBe(true);
    if (!prepared.ok || prepared.data.status !== "ready") return;
    const imported = await app.commitPreparedImportSource(prepared.data.preparationId, {
      selectedSkills: [{ uiId: "skill_new", selector: { kind: "repoPath", path: "skills/new" } }],
      enabledTargets: ["gemini-cli"],
    });

    expect(imported.ok).toBe(true);
    if (!imported.ok) return;
    expect(imported.data.status).toBe("ready");
    await expect(pathExists(path.join(sandbox.targetsRoot, "gemini-cli", "existing"))).resolves.toBe(false);
    await expect(pathExists(path.join(sandbox.targetsRoot, "gemini-cli", "new"))).resolves.toBe(true);
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("commitPreparedImportSource keeps global collision-safe naming without renaming a neighboring group", async () => {
    const existingRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/shared/SKILL.md": skillDoc("shared", "Existing shared skill."),
    });
    const newRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/shared/SKILL.md": skillDoc("shared", "New shared skill."),
    });
    const app = new SkillFlowApp();
    expect((await app.addSource(existingRepo, {
      sourceIdOverride: "existing-source",
      draft: { selectedLeafIds: ["existing-source:skills/shared"], enabledTargets: ["gemini-cli"] },
    })).ok).toBe(true);

    const prepared = await app.prepareImportSource(newRepo);
    expect(prepared.ok).toBe(true);
    if (!prepared.ok || prepared.data.status !== "ready") return;
    const imported = await app.commitPreparedImportSource(prepared.data.preparationId, {
      selectedSkills: [{ uiId: "skill_shared", selector: { kind: "repoPath", path: "skills/shared" } }],
      enabledTargets: ["gemini-cli"],
    });

    expect(imported.ok).toBe(true);
    if (!imported.ok || imported.data.status !== "ready") return;
    const state = await new StateStore(sandbox.stateRoot).readState();
    const existingProjection = state.lockFile.projections.find((projection) =>
      projection.sourceId === "existing-source"
    );
    const importedProjection = state.lockFile.projections.find((projection) =>
      projection.sourceId === imported.data.sourceId
    );
    expect(path.basename(existingProjection?.targetPath ?? "")).toBe("shared");
    expect(path.basename(importedProjection?.targetPath ?? "")).not.toBe("shared");
    expect(importedProjection?.targetPath).not.toBe(existingProjection?.targetPath);
  });

  test("importSource rolls back the v2 source when requested targets are invalid", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();

    const imported = await app.importSource(repoPath, {
      selectedSkills: [
        { uiId: "skill_review", selector: { kind: "repoPath", path: "skills/review" } },
      ],
      enabledTargets: ["not-a-target" as never],
    });

    expect(imported.ok).toBe(true);
    if (!imported.ok) {
      return;
    }
    expect(imported.data).toEqual({
      status: "failed",
      reasonCode: "ADD_AGENT_NOT_AVAILABLE",
      retryable: true,
    });
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([]);
    expect(state.manifest.bindings).toEqual({});
    expect(state.lockFile.sources).toEqual({});
    expect(state.lockFile.leafInventory).toEqual([]);
    expect(state.lockFile.projections).toEqual([]);
  });

  test("renameSource updates v2 manifest without legacy state reads or writes", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "rename-source",
      project: false,
    });
    expect(added.ok).toBe(true);
    expectNoLegacyAuthorityApi(app);

    const renamed = await app.renameSource("rename-source", "Renamed Source");

    expect(renamed.ok).toBe(true);
    if (!renamed.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    expect(renamed.data.displayName).toBe("Renamed Source");
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources.find((source) => source.id === "rename-source")?.displayName)
      .toBe("Renamed Source");
  });

  test("uninstall removes v2 source and managed projections without legacy source service", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "remove-source",
      draft: {
        selectedLeafIds: ["remove-source:skills/review"],
        enabledTargets: ["codex"],
      },
    });
    expect(added.ok).toBe(true);
    await expect(
      pathExists(path.join(sandbox.targetsRoot, "codex", "review")),
    ).resolves.toBe(true);
    expectNoLegacyAuthorityApi(app);

    const removed = await app.uninstall(["remove-source"]);

    expect(removed.ok).toBe(true);
    if (!removed.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    expect(removed.data.removed).toEqual(["remove-source"]);
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([]);
    expect(state.lockFile.sources).toEqual({});
    expect(state.lockFile.projections).toEqual([]);
    await expect(
      pathExists(path.join(sandbox.targetsRoot, "codex", "review")),
    ).resolves.toBe(false);
  });

  test("updateSources refreshes v2 leaf inventory without legacy source service", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "update-source",
      draft: {
        selectedLeafIds: ["update-source:skills/one"],
        enabledTargets: ["codex"],
      },
    });
    expect(added.ok).toBe(true);
    await writeRepoFiles(repoPath, {
      "skills/two/SKILL.md": skillDoc("two", "Two."),
    });
    expectNoLegacyAuthorityApi(app);

    const updated = await app.updateSources(["update-source"]);

    expect(updated.ok).toBe(true);
    if (!updated.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    expect(updated.data.updated[0]).toEqual(expect.objectContaining({
      sourceId: "update-source",
      changed: true,
      addedLeafIds: ["update-source:skills/two"],
    }));
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.lockFile.sources["update-source"]?.leafIds).toEqual([
      "update-source:skills/one",
      "update-source:skills/two",
    ]);
    expect(state.lockFile.leafInventory.map((leaf) => leaf.id).sort()).toEqual([
      "update-source:skills/one",
      "update-source:skills/two",
    ]);
    expect(state.lockFile.projections).toEqual(expect.arrayContaining([
      expect.objectContaining({
        sourceId: "update-source",
        leafId: "update-source:skills/one",
        target: "codex",
        status: "active",
      }),
      expect.objectContaining({
        sourceId: "update-source",
        leafId: "update-source:skills/two",
        target: "codex",
        status: "active",
      }),
    ]));
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("updateSources keeps each protected transaction scoped to its requested group", async () => {
    const updateRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const neighborRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/neighbor/SKILL.md": skillDoc("neighbor", "Neighbor."),
    });
    const app = new SkillFlowApp();
    expect((await app.addSource(updateRepo, {
      sourceIdOverride: "update-source",
      draft: { selectedLeafIds: ["update-source:skills/one"], enabledTargets: ["gemini-cli"] },
    })).ok).toBe(true);
    expect((await app.addSource(neighborRepo, {
      sourceIdOverride: "neighbor-source",
      draft: { selectedLeafIds: ["neighbor-source:skills/neighbor"], enabledTargets: ["gemini-cli"] },
    })).ok).toBe(true);
    await fs.rm(path.join(sandbox.targetsRoot, "gemini-cli", "neighbor"));
    await writeRepoFiles(updateRepo, {
      "skills/two/SKILL.md": skillDoc("two", "Two."),
    });

    const updated = await app.updateSources(["update-source"]);

    expect(updated.ok).toBe(true);
    if (!updated.ok) return;
    expect(updated.data.updated[0]).toEqual(expect.objectContaining({
      sourceId: "update-source",
      changed: true,
      addedLeafIds: ["update-source:skills/two"],
    }));
    await expect(pathExists(path.join(sandbox.targetsRoot, "gemini-cli", "one"))).resolves.toBe(true);
    await expect(pathExists(path.join(sandbox.targetsRoot, "gemini-cli", "two"))).resolves.toBe(true);
    await expect(pathExists(path.join(sandbox.targetsRoot, "gemini-cli", "neighbor"))).resolves.toBe(false);
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("updateSources skips deployment reconciliation when a managed group is unchanged", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, { sourceIdOverride: "unchanged-source" });
    expect(added.ok).toBe(true);
    const plan = vi.spyOn(DeploymentReconciler.prototype, "plan");
    plan.mockClear();

    const updated = await app.updateSources(["unchanged-source"]);

    expect(updated.ok).toBe(true);
    if (!updated.ok) return;
    expect(updated.data.updated).toEqual([
      expect.objectContaining({ sourceId: "unchanged-source", changed: false }),
    ]);
    expect(plan).not.toHaveBeenCalled();
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("updateSources preflights the complete selection before committing any group", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "preflight-source",
      project: false,
    });
    expect(added.ok).toBe(true);
    await writeRepoFiles(repoPath, {
      "skills/two/SKILL.md": skillDoc("two", "Two."),
    });

    const updated = await app.updateSources(["preflight-source", "missing-source"]);

    expect(updated.ok).toBe(false);
    if (updated.ok) return;
    expect(updated.errors[0]?.code).toBe("SOURCE_NOT_FOUND");
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.lockFile.sources["preflight-source"]?.leafIds).toEqual([
      "preflight-source:skills/one",
    ]);
    await expect(fs.access(path.join(
      state.lockFile.sources["preflight-source"]!.localPath,
      "skills",
      "two",
      "SKILL.md",
    ))).rejects.toThrow();
    await expect(fs.access(path.join(sandbox.stateRoot, "recovery", "active.json"))).rejects.toThrow();
  });

  test("repairTargets recreates managed target paths from v2 projections", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "repair-targets-source",
      draft: {
        selectedLeafIds: ["repair-targets-source:skills/review"],
        enabledTargets: ["codex"],
      },
    });
    expect(added.ok).toBe(true);
    await fs.rm(path.join(sandbox.targetsRoot, "codex", "review"), {
      recursive: true,
      force: true,
    });
    expectNoLegacyAuthorityApi(app);

    const repaired = await app.repairTargets(["repair-targets-source"]);

    expect(repaired.ok).toBe(true);
    if (!repaired.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    await expect(
      pathExists(path.join(sandbox.targetsRoot, "codex", "review")),
    ).resolves.toBe(true);
    const rawLock = JSON.parse(
      await fs.readFile(path.join(sandbox.stateRoot, "lock.json"), "utf8"),
    ) as Record<string, unknown>;
    expect(rawLock.deployments).toBeUndefined();
  });

  test("repairSource refreshes v2 inventory without replanning targets", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "repair-source",
      project: false,
    });
    expect(added.ok).toBe(true);
    await writeRepoFiles(repoPath, {
      "skills/two/SKILL.md": skillDoc("two", "Two."),
    });

    const repaired = await app.repairSource(["repair-source"]);

    expect(repaired.ok).toBe(true);
    if (!repaired.ok) {
      return;
    }
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.lockFile.sources["repair-source"]?.leafIds).toEqual([
      "repair-source:skills/one",
      "repair-source:skills/two",
    ]);
    expect(state.lockFile.projections).toEqual([]);
  });

  test("doctor reconciles inventory through v2 authority", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "doctor-source",
      project: false,
    });
    expect(added.ok).toBe(true);
    expectNoLegacyAuthorityApi(app);

    const report = await app.doctor();

    expect(report.ok).toBe(true);
    expectNoLegacyAuthorityApi(app);
  });

  test("repairState reconciles local checkout and replans through v2 authority", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/one/SKILL.md": skillDoc("one", "One."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "repair-state-source",
      draft: {
        selectedLeafIds: ["repair-state-source:skills/one"],
        enabledTargets: ["codex"],
      },
    });
    expect(added.ok).toBe(true);
    const state = await new StateStore(sandbox.stateRoot).readState();
    await writeRepoFiles(state.lockFile.sources["repair-state-source"]!.localPath, {
      "skills/two/SKILL.md": skillDoc("two", "Two."),
    });
    expectNoLegacyAuthorityApi(app);

    const repaired = await app.repairState(["repair-state-source"]);

    expect(repaired.ok).toBe(true);
    if (!repaired.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    expect(repaired.data.repairedSourceIds).toEqual(["repair-state-source"]);
    const repairedState = await new StateStore(sandbox.stateRoot).readState();
    expect(repairedState.lockFile.sources["repair-state-source"]?.leafIds).toEqual([
      "repair-state-source:skills/one",
      "repair-state-source:skills/two",
    ]);
    expect(repairedState.lockFile.projections).toEqual(expect.arrayContaining([
      expect.objectContaining({
        sourceId: "repair-state-source",
        leafId: "repair-state-source:skills/one",
        target: "codex",
        status: "active",
      }),
      expect.objectContaining({
        sourceId: "repair-state-source",
        leafId: "repair-state-source:skills/two",
        target: "codex",
        status: "active",
      }),
    ]));
  });

  test("bootstrapWorkspaceState prunes missing v2 checkouts without legacy state", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "missing-checkout",
      project: false,
    });
    expect(added.ok).toBe(true);
    await fs.rm(path.join(sandbox.stateRoot, "source", "local", "missing-checkout"), {
      recursive: true,
      force: true,
    });
    expectNoLegacyAuthorityApi(app);

    const bootstrapped = await app.bootstrapWorkspaceState();

    expect(bootstrapped.ok).toBe(true);
    if (!bootstrapped.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([]);
    expect(state.manifest.bindings).toEqual({});
    expect(state.lockFile.sources).toEqual({});
    expect(state.lockFile.leafInventory).toEqual([]);
    expect(state.lockFile.projections).toEqual([]);
  });

  test("bootstrapWorkspaceState registers built-in skill-flow source with skills off", async () => {
    const builtInSkillsRoot = path.join(sandbox.sandboxRoot, "built-in-skills");
    await writeRepoFiles(builtInSkillsRoot, {
      "skill-flow/SKILL.md": skillDoc(
        "skill-flow",
        "Operate Skill Flow through the skill-flow CLI or bridge protocol.",
      ),
      "skill-flow/ask-skillflow/SKILL.md": skillDoc(
        "ask-skillflow",
        "Find the local skill that best fits the user's task.",
      ),
      "skill-flow/ask-skillflow/agents/openai.yaml": "interface:\n  display_name: Ask Skill Flow\n",
    });
    const app = new SkillFlowApp({ builtInSkillsRoot });
    expectNoLegacyAuthorityApi(app);

    const bootstrapped = await app.bootstrapWorkspaceState();

    expect(bootstrapped.ok).toBe(true);
    if (!bootstrapped.ok) {
      return;
    }
    expectNoLegacyAuthorityApi(app);
    expect(bootstrapped.data.summaries.map((summary) => summary.source.id)).toContain("skill-flow");
    expect(bootstrapped.data.initialDrafts["skill-flow"]).toEqual({
      enabledTargets: [],
      selectedLeafIds: [],
    });

    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources).toEqual([
      expect.objectContaining({
        id: "skill-flow",
        kind: "local",
        locator: path.join(builtInSkillsRoot, "skill-flow"),
        displayName: "skill-flow",
      }),
    ]);
    expect(state.manifest.bindings["skill-flow"]).toEqual({
      sourceId: "skill-flow",
      selectionMode: "selected",
      selectedLeafIds: [],
      enabledTargets: [],
    });
    expect(state.lockFile.leafInventory).toHaveLength(2);
    expect(state.lockFile.leafInventory).toEqual(expect.arrayContaining([
      expect.objectContaining({
        sourceId: "skill-flow",
        linkName: "skill-flow",
      }),
      expect.objectContaining({
        sourceId: "skill-flow",
        linkName: "ask-skillflow",
        relativePath: "ask-skillflow",
      }),
    ]));
    expect(state.lockFile.projections).toEqual([]);

    const bootstrappedAgain = await app.bootstrapWorkspaceState();

    expect(bootstrappedAgain.ok).toBe(true);
    const stateAfterSecondBootstrap = await new StateStore(sandbox.stateRoot).readState();
    expect(stateAfterSecondBootstrap.manifest.sources.map((source) => source.id)).toEqual(["skill-flow"]);
  });

  test("bootstrapWorkspaceState re-registers built-in skill-flow source after missing checkout pruning", async () => {
    const builtInSkillsRoot = path.join(sandbox.sandboxRoot, "built-in-skills");
    await writeRepoFiles(builtInSkillsRoot, {
      "skill-flow/SKILL.md": skillDoc(
        "skill-flow",
        "Operate Skill Flow through the skill-flow CLI or bridge protocol.",
      ),
    });
    const app = new SkillFlowApp({ builtInSkillsRoot });
    const firstBoot = await app.bootstrapWorkspaceState();
    expect(firstBoot.ok).toBe(true);
    await fs.rm(path.join(sandbox.stateRoot, "source", "local", "skill-flow"), {
      recursive: true,
      force: true,
    });

    const bootstrapped = await app.bootstrapWorkspaceState();

    expect(bootstrapped.ok).toBe(true);
    if (!bootstrapped.ok) {
      return;
    }
    expect(bootstrapped.data.summaries.map((summary) => summary.source.id)).toContain("skill-flow");
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.manifest.sources.map((source) => source.id)).toEqual(["skill-flow"]);
    await expect(
      pathExists(path.join(sandbox.stateRoot, "source", "local", "skill-flow")),
    ).resolves.toBe(true);
  });

  test("bootstrapWorkspaceState refreshes an existing built-in source when a new skill is packaged", async () => {
    const builtInSkillsRoot = path.join(sandbox.sandboxRoot, "built-in-skills");
    await writeRepoFiles(builtInSkillsRoot, {
      "skill-flow/SKILL.md": skillDoc(
        "skill-flow",
        "Operate Skill Flow through the skill-flow CLI or bridge protocol.",
      ),
    });
    const app = new SkillFlowApp({ builtInSkillsRoot });
    const firstBoot = await app.bootstrapWorkspaceState();
    expect(firstBoot.ok).toBe(true);
    const applied = await app.applyDraft("skill-flow", {
      selectedLeafIds: ["skill-flow:."],
      enabledTargets: ["codex"],
    });
    expect(applied.ok).toBe(true);

    await writeRepoFiles(builtInSkillsRoot, {
      "skill-flow/ask-skillflow/SKILL.md": skillDoc(
        "ask-skillflow",
        "Find the local skill that best fits the user's task.",
      ),
      "skill-flow/ask-skillflow/agents/openai.yaml": "interface:\n  display_name: Ask Skill Flow\n",
    });

    const upgraded = await app.bootstrapWorkspaceState();

    expect(upgraded.ok).toBe(true);
    if (!upgraded.ok) {
      return;
    }
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.lockFile.sources["skill-flow"]?.leafIds).toEqual([
      "skill-flow:.",
      "skill-flow:ask-skillflow",
    ]);
    expect(state.manifest.bindings["skill-flow"]).toEqual({
      sourceId: "skill-flow",
      selectionMode: "all",
      selectedLeafIds: [],
      enabledTargets: ["codex"],
    });
    expect(state.lockFile.projections).toEqual(expect.arrayContaining([
      expect.objectContaining({
        sourceId: "skill-flow",
        target: "codex",
        leafId: "skill-flow:.",
        status: "active",
      }),
      expect.objectContaining({
        sourceId: "skill-flow",
        target: "codex",
        leafId: "skill-flow:ask-skillflow",
        status: "active",
      }),
    ]));
  });

  test("togglePinnedSource writes v2 preferences without legacy manifest or preferences", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "pin-source",
      project: false,
    });
    expect(added.ok).toBe(true);
    expectNoLegacyAuthorityApi(app);

    const pinned = await app.togglePinnedSource("pin-source");

    expect(pinned.ok).toBe(true);
    if (!pinned.ok) {
      return;
    }
    expect(pinned.data.pinnedSourceIds).toEqual(["pin-source"]);
    expectNoLegacyAuthorityApi(app);
    const state = await new StateStore(sandbox.stateRoot).readState();
    expect(state.preferences.pinnedSourceIds).toEqual(["pin-source"]);
  });
});
