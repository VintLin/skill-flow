import path from "node:path";
import fs from "node:fs/promises";
import { describe, expect, test, vi } from "vitest";
import { RecentProjectService } from "@skill-flow/core-engine/services/recent-project-service";
import type { PreferencesFile } from "@skill-flow/domain/types";
import { resolveDocumentedProjectSkillPath } from "@skill-flow/integration/utils/constants";
import { StateStore } from "@skill-flow/storage/state-store";
import { SkillFlowApp } from "../runtime.js";
import { createRepo, pathExists, skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

describe.sequential("project scoped drafts", () => {
  const sandbox = useSkillFlowSandbox();

  async function updatePreferences(
    app: SkillFlowApp,
    update: (preferences: PreferencesFile) => PreferencesFile,
  ) {
    const store = new StateStore(app.store.rootPath);
    const state = await store.readState();
    await store.writeState({
      ...state,
      preferences: update(state.preferences),
    });
  }

  test("applyDraft(project) writes v2 projectSourceDrafts without legacy preferences", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repoPath, {
      sourceIdOverride: "alpha",
      project: false,
    });
    expect(added.ok).toBe(true);
    const store = new StateStore(sandbox.stateRoot);
    const state = await store.readState();
    await store.writeState({
      ...state,
      preferences: {
        ...state.preferences,
        selectedProjectScope: { kind: "project", projectId: "repo-a" },
        recentProjects: [{
          projectId: "repo-a",
          title: "Repo A",
          lastActivityAt: "2026-06-05T00:00:00.000Z",
          projectPath: repoPath,
          tools: ["codex"],
        }],
      },
    });
    const applied = await app.applyDraft(
      "alpha",
      {
        selectedLeafIds: ["alpha:skills/review"],
        enabledTargets: ["codex"],
      },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(true);
    if (!applied.ok) {
      return;
    }
    const nextState = await store.readState();
    expect(nextState.preferences.projectSourceDrafts["repo-a"]?.alpha).toEqual(
      expect.objectContaining({
        sourceId: "alpha",
        selectedLeafIds: ["alpha:skills/review"],
        enabledTargets: ["codex"],
      }),
    );
  });

  test("bootstrapWorkspaceState returns recent projects and selected scope", async () => {
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "acme/skill-flow",
        title: "Skill Flow",
        lastActivityAt: "2026-12-01T00:00:00.000Z",
        tools: ["codex"],
      }],
    }));

    const result = await app.bootstrapWorkspaceState();

    expect(result.ok).toBe(true);
    if (!result.ok) {
      return;
    }

    expect(result.data.recentProjects[0]?.projectId).toBe("acme/skill-flow");
    expect(result.data.selectedProjectScope).toEqual({ kind: "global" });
    expect(result.data.projectDrafts).toEqual({});
  });

  test("selectProjectScope persists the selected project in V2 preferences", async () => {
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        tools: ["codex"],
      }],
    }));

    const result = await app.selectProjectScope({ kind: "project", projectId: "repo-a" });

    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.data.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
    const preferences = (await new StateStore(app.store.rootPath).readState()).preferences;
    expect(preferences.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
  });

  test("listWorkflows returns recent projects and reconciled selected scope", async () => {
    vi.spyOn(RecentProjectService.prototype, "discoverRecentProjects").mockResolvedValue({
      projects: [{
        projectId: "acme/skill-flow",
        title: "Skill Flow",
        lastActivityAt: "2026-12-01T00:00:00.000Z",
        tools: ["codex"],
      }],
      status: "complete",
      sources: [],
    });

    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();

    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "missing-repo" },
    }));

    const added = await app.addSource(`file://${repoPath}`, { sourceIdOverride: "alpha" });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    const result = await app.listWorkflows();

    expect(result.ok).toBe(true);
    if (!result.ok) {
      return;
    }

    expect(result.data.recentProjects.map((project) => project.projectId)).toEqual([
      "acme/skill-flow",
    ]);
    expect(result.data.selectedProjectScope).toEqual({ kind: "global" });

    const preferences = (await new StateStore(app.store.rootPath).readState()).preferences;
    expect(preferences.selectedProjectScope).toEqual({ kind: "global" });
    expect(preferences.recentProjects.map((project) => project.projectId)).toEqual([
      "acme/skill-flow",
    ]);
  });

  test("listWorkflows returns global and project drafts for desktop scope refresh", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
      projectSourceDrafts: {
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: ["alpha:skills/review"],
            enabledTargets: ["codex"],
            updatedAt: "2026-03-30T00:00:00.000Z",
          },
        },
      },
    }));

    const added = await app.addSource(`file://${repoPath}`, { sourceIdOverride: "alpha" });
    expect(added.ok).toBe(true);

    const result = await app.listWorkflows();

    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.data.initialDrafts.alpha?.selectedLeafIds).toEqual(["alpha:skills/review"]);
    expect(result.data.projectDrafts["repo-a"]?.alpha).toEqual({
      selectedLeafIds: ["alpha:skills/review"],
      enabledTargets: ["codex"],
      expectedUpdatedAt: "2026-03-30T00:00:00.000Z",
    });
  });

  test("inspectSource(project) starts empty when the project draft is missing", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
      projectSourceDrafts: {},
    }));

    const added = await app.addSource(repoPath, {
      sourceIdOverride: "alpha",
      project: false,
    });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    const globalApplied = await app.applyDraft(added.data.manifest.id, {
      selectedLeafIds: added.data.draft.selectedLeafIds,
      enabledTargets: ["codex"],
    });
    expect(globalApplied.ok).toBe(true);
    if (!globalApplied.ok) {
      return;
    }

    const globalInspect = await app.inspectSource(added.data.manifest.id);
    expect(globalInspect.ok).toBe(true);
    if (!globalInspect.ok) {
      return;
    }
    expect(globalInspect.data.binding.resolvedSelectedLeafCount).toBe(added.data.draft.selectedLeafIds.length);
    expect(globalInspect.data.binding.targets).toEqual({
      codex: {
        enabled: true,
        leafIds: added.data.draft.selectedLeafIds,
      },
    });

    const projectInspect = await app.inspectSource(added.data.manifest.id, {
      kind: "project",
      projectId: "repo-a",
    });
    expect(projectInspect.ok).toBe(true);
    if (!projectInspect.ok) {
      return;
    }

    expect(projectInspect.data.binding.selectedLeafIds).toEqual([]);
    expect(projectInspect.data.binding.targets).toEqual({});
  });

  test("bootstrapWorkspaceState preserves the cached project scope without rescanning observations", async () => {
    const discoverRecentProjects = vi
      .spyOn(RecentProjectService.prototype, "discoverRecentProjects")
      .mockResolvedValue({
        projects: [],
        status: "failed",
        sources: [{ sourceId: "project-observations", status: "failed" }],
      });

    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();

    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
      projectSourceDrafts: {
        ...preferences.projectSourceDrafts,
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            enabledTargets: ["codex"],
            selectedLeafIds: ["alpha:skills/review"],
            updatedAt: "2026-06-05T00:00:00.000Z",
          },
        },
      },
    }));

    const result = await app.bootstrapWorkspaceState();

    expect(result.ok).toBe(true);
    if (!result.ok) {
      return;
    }

    expect(result.data.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
    expect(result.data.recentProjects.map((project) => project.projectId)).toEqual(["repo-a"]);
    expect(discoverRecentProjects).toHaveBeenCalled();
  });

  test("applyDraft(project) only updates the project layer", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    vi.spyOn(RecentProjectService.prototype, "listRecentProjects").mockResolvedValue([
      {
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      },
    ]);
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha" });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }
    const sourceId = added.data.manifest.id;

    const globalBefore = await app.inspectSource(sourceId);
    expect(globalBefore.ok).toBe(true);
    if (!globalBefore.ok) {
      return;
    }

    const projectApplied = await app.applyDraft(
      sourceId,
      { enabledTargets: [], selectedLeafIds: [] },
      { kind: "project", projectId: "repo-a" },
    );
    expect(projectApplied.ok).toBe(true);
    if (!projectApplied.ok) {
      return;
    }

    const globalAfter = await app.inspectSource(sourceId);
    expect(globalAfter.ok).toBe(true);
    if (!globalAfter.ok) {
      return;
    }
    expect(globalAfter.data.binding).toEqual(globalBefore.data.binding);

    const projectInspect = await app.inspectSource(sourceId, {
      kind: "project",
      projectId: "repo-a",
    });
    expect(projectInspect.ok).toBe(true);
    if (!projectInspect.ok) {
      return;
    }

    expect(projectInspect.data.binding.selectedLeafIds).toEqual([]);
    expect(projectInspect.data.binding.targets).toEqual({});

    const preferences = (await new StateStore(app.store.rootPath).readState()).preferences;
    expect(preferences.projectSourceDrafts["repo-a"]?.[sourceId]).toEqual(
      expect.objectContaining({
        sourceId,
        enabledTargets: [],
        selectedLeafIds: [],
      }),
    );
  });

  test("applyDraft returns fresh source state without project scope metadata", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    vi.spyOn(RecentProjectService.prototype, "listRecentProjects").mockResolvedValue([
      {
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      },
    ]);
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha" });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    const applied = await app.applyDraft(
      added.data.manifest.id,
      { enabledTargets: [], selectedLeafIds: [] },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(true);
    if (!applied.ok) {
      return;
    }

    expect(applied.data.summary).toBeDefined();
    expect(applied.data.inspect).toBeDefined();
    expect(applied.data).not.toHaveProperty("recentProjects");
    expect(applied.data).not.toHaveProperty("selectedProjectScope");
    expect(applied.data).not.toHaveProperty("projectDrafts");
  });

  test("applyDraft(project) mounts enabled targets into the documented project path", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const resolvedRepoPath = await fs.realpath(repoPath);
    vi.spyOn(RecentProjectService.prototype, "listRecentProjects").mockResolvedValue([
      {
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      },
    ]);
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    const sourceId = added.data.manifest.id;
    const leafId = `${sourceId}:skills/review`;
    const projectTargetRoot = resolveDocumentedProjectSkillPath("codex", resolvedRepoPath);
    expect(projectTargetRoot).toBeTruthy();
    if (!projectTargetRoot) {
      return;
    }

    const applied = await app.applyDraft(
      sourceId,
      { enabledTargets: ["codex"], selectedLeafIds: [leafId] },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(true);
    if (!applied.ok) {
      return;
    }

    const expectedTargetPath = path.join(projectTargetRoot, "review");
    expect(await pathExists(expectedTargetPath)).toBe(true);
    expect(await pathExists(path.join(sandbox.targetsRoot, "codex", "review"))).toBe(false);
    const appliedState = await new StateStore(app.store.rootPath).readState();
    expect(appliedState.lockFile.projections).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectId: "repo-a", targetPath: expectedTargetPath }),
    ]));

    const inspected = await app.inspectSource(sourceId, { kind: "project", projectId: "repo-a" });
    expect(inspected.ok).toBe(true);
    if (!inspected.ok) {
      return;
    }

    expect(inspected.data.deployments).toEqual([
      expect.objectContaining({
        target: "codex",
        targetRootPath: projectTargetRoot,
        targetPath: expectedTargetPath,
      }),
    ]);
  });

  test("applyDraft(project) fails when the selected project has no projectPath", async () => {
    vi.spyOn(RecentProjectService.prototype, "listRecentProjects").mockResolvedValue([
      {
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        tools: ["codex"],
      },
    ]);

    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    const applied = await app.applyDraft(
      added.data.manifest.id,
      {
        enabledTargets: ["codex"],
        selectedLeafIds: [`${added.data.manifest.id}:skills/review`],
      },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(false);
    if (applied.ok) {
      return;
    }

    expect(applied.errors[0]?.code).toBe("PROJECT_SCOPE_PATH_UNAVAILABLE");
    expect(await pathExists(path.join(sandbox.targetsRoot, "codex", "review"))).toBe(false);
  });

  test("applyDraft(project) does not persist a new project draft when scoped apply fails", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    await updatePreferences(app, (preferences) => ({
      ...preferences,
      projectSourceDrafts: {
        ...preferences.projectSourceDrafts,
        "repo-a": {
          [added.data.manifest.id]: {
            sourceId: added.data.manifest.id,
            enabledTargets: [],
            selectedLeafIds: [],
            updatedAt: "2026-06-05T00:00:00.000Z",
          },
        },
      },
    }));

    vi.spyOn(app as never, "withScopedTargetRoots").mockResolvedValue({
      ok: false,
      warnings: [],
      errors: [{
        code: "TARGET_WRITE_FAILED",
        message: "disk is blocked",
      }],
    });

    const applied = await app.applyDraft(
      added.data.manifest.id,
      {
        enabledTargets: ["codex"],
        selectedLeafIds: [`${added.data.manifest.id}:skills/review`],
      },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(false);
    if (applied.ok) {
      return;
    }

    const preferences = (await new StateStore(app.store.rootPath).readState()).preferences;
    expect(preferences.projectSourceDrafts["repo-a"]?.[added.data.manifest.id]).toEqual(
      expect.objectContaining({
        sourceId: added.data.manifest.id,
        enabledTargets: [],
        selectedLeafIds: [],
      }),
    );
  });

  test("forgetProject removes project metadata and owned project deployments", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) return;
    const leafId = `${added.data.manifest.id}:skills/review`;
    const applied = await app.applyDraft(
      added.data.manifest.id,
      { enabledTargets: ["codex"], selectedLeafIds: [leafId] },
      { kind: "project", projectId: "repo-a" },
    );
    expect(applied.ok).toBe(true);
    if (!applied.ok) return;

    const forgotten = await app.forgetProject("repo-a");

    expect(forgotten.ok).toBe(true);
    if (!forgotten.ok) return;
    expect(forgotten.data.selectedProjectScope).toEqual({ kind: "global" });
    expect(forgotten.data.recentProjects).toEqual([]);
    expect(forgotten.data.projectDrafts).toEqual({});
    expect(forgotten.data.projectCleanup.status).toBe("complete");
    expect(forgotten.data.projectCleanup.removedProjectionCount).toBe(1);

    const state = await new StateStore(app.store.rootPath).readState();
    expect(state.lockFile.projections).toEqual([]);
    expect(await pathExists(path.join(repoPath, ".agents", "skills", "review"))).toBe(false);
  });

  test("forgetProject reports unavailable cleanup when the project path is missing", async () => {
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        tools: ["codex"],
      }],
    }));

    const forgotten = await app.forgetProject("repo-a");

    expect(forgotten.ok).toBe(true);
    if (!forgotten.ok) return;
    expect(forgotten.data.projectCleanup.status).toBe("unavailable");
    expect(forgotten.data.projectCleanup.message).toContain("project path");
  });

  test("forgetProject cleans known project projections after the project directory disappears", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) return;
    const leafId = `${added.data.manifest.id}:skills/review`;
    const applied = await app.applyDraft(
      added.data.manifest.id,
      { enabledTargets: ["codex"], selectedLeafIds: [leafId] },
      { kind: "project", projectId: "repo-a" },
    );
    expect(applied.ok).toBe(true);
    if (!applied.ok) return;

    const store = new StateStore(app.store.rootPath);
    const appliedState = await store.readState();
    await store.writeState({
      ...appliedState,
      lockFile: {
        ...appliedState.lockFile,
        projections: [{
          projectId: "repo-a",
          sourceId: "alpha",
          leafId,
          target: "codex",
          targetRootPath: path.join(repoPath, ".agents", "skills"),
          targetPath: path.join(repoPath, ".agents", "skills", "review"),
          strategy: "symlink",
          contentHash: "hash",
          status: "active",
          updatedAt: "2026-03-30T00:00:00.000Z",
        }],
      },
    });

    await fs.rm(repoPath, { recursive: true, force: true });
    const disappearedState = await store.readState();
    await store.writeState({
      ...disappearedState,
      preferences: {
        ...disappearedState.preferences,
        recentProjects: disappearedState.preferences.recentProjects.map((project) => {
          if (project.projectId !== "repo-a") return project;
          const { projectPath: _projectPath, ...projectWithoutPath } = project;
          return projectWithoutPath;
        }),
      },
    });
    const forgotten = await app.forgetProject("repo-a");

    expect(forgotten.ok).toBe(true);
    if (!forgotten.ok) return;
    expect(forgotten.data.projectCleanup.status).toBe("complete");
    expect(forgotten.data.projectCleanup.removedProjectionCount).toBe(1);
    const state = await new StateStore(app.store.rootPath).readState();
    expect(state.lockFile.projections).toEqual([]);
  });

  test("applyDraft(project) preserves project scope data when the project path disappears", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: repoPath,
        tools: ["codex"],
      }],
      projectSourceDrafts: {
        ...preferences.projectSourceDrafts,
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            enabledTargets: ["codex"],
            selectedLeafIds: ["alpha:skills/review"],
            updatedAt: "2026-06-05T00:00:00.000Z",
          },
        },
      },
    }));

    const added = await app.addSource(repoPath, { sourceIdOverride: "alpha", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) {
      return;
    }

    await fs.rm(repoPath, { recursive: true, force: true });

    const applied = await app.applyDraft(
      added.data.manifest.id,
      {
        enabledTargets: ["codex"],
        selectedLeafIds: [`${added.data.manifest.id}:skills/review`],
      },
      { kind: "project", projectId: "repo-a" },
    );

    expect(applied.ok).toBe(false);
    if (applied.ok) {
      return;
    }

    const preferences = (await new StateStore(app.store.rootPath).readState()).preferences;
    expect(preferences.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
    expect(preferences.recentProjects.map((project) => project.projectId)).toEqual(["repo-a"]);
    expect(preferences.projectSourceDrafts["repo-a"]?.alpha).toBeDefined();
    expect(applied.data?.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
    expect(applied.data?.recentProjects?.map((project) => project.projectId)).toEqual(["repo-a"]);
    expect(applied.data?.projectDrafts["repo-a"]?.alpha).toBeDefined();
  });

  test("applying a second source in the same project preserves the first source's projections and global inspect/doctor stay isolated", async () => {
    const projectDir = path.join(sandbox.sandboxRoot, "workspace-multi");
    await fs.mkdir(projectDir, { recursive: true });
    const repoAlpha = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });
    const repoBeta = await createRepo(sandbox.sandboxRoot, {
      "skills/deploy/SKILL.md": skillDoc("deploy", "Deploy app."),
    });
    const app = new SkillFlowApp();
    await updatePreferences(app, (preferences) => ({
      ...preferences,
      selectedProjectScope: { kind: "project", projectId: "repo-multi" },
      recentProjects: [{
        projectId: "repo-multi",
        title: "Repo Multi",
        lastActivityAt: "2026-03-30T00:00:00.000Z",
        projectPath: projectDir,
        tools: ["codex"],
      }],
    }));

    const alpha = await app.addSource(repoAlpha, { sourceIdOverride: "alpha", project: false });
    const beta = await app.addSource(repoBeta, { sourceIdOverride: "beta", project: false });
    expect(alpha.ok).toBe(true);
    expect(beta.ok).toBe(true);
    if (!alpha.ok || !beta.ok) return;

    const alphaApplied = await app.applyDraft(
      alpha.data.manifest.id,
      { enabledTargets: ["codex"], selectedLeafIds: [`${alpha.data.manifest.id}:skills/review`] },
      { kind: "project", projectId: "repo-multi" },
    );
    expect(alphaApplied.ok).toBe(true);

    // Edit beta in the same project with empty targets — must NOT drop alpha's project projection.
    const betaEmptyApplied = await app.applyDraft(
      beta.data.manifest.id,
      { enabledTargets: [], selectedLeafIds: [`${beta.data.manifest.id}:skills/deploy`] },
      { kind: "project", projectId: "repo-multi" },
    );
    expect(betaEmptyApplied.ok).toBe(true);

    // Deploy beta in the same project — both alpha and beta project projections must coexist.
    const betaApplied = await app.applyDraft(
      beta.data.manifest.id,
      { enabledTargets: ["codex"], selectedLeafIds: [`${beta.data.manifest.id}:skills/deploy`] },
      { kind: "project", projectId: "repo-multi" },
    );
    expect(betaApplied.ok).toBe(true);

    const stateAfterBoth = await new StateStore(app.store.rootPath).readState();
    const projectProjections = stateAfterBoth.lockFile.projections.filter((p) => p.projectId === "repo-multi");
    expect(projectProjections.map((p) => p.sourceId).sort()).toEqual(["alpha", "beta"]);

    // Global inspect must not leak project-scoped deployments.
    const globalInspect = await app.inspectSource("alpha", { kind: "global" });
    expect(globalInspect.ok).toBe(true);
    if (globalInspect.ok) {
      expect(globalInspect.data.deployments).toEqual([]);
    }

    // Global doctor must not confuse project projections with global projections.
    const doctor = await app.doctor();
    expect(doctor.ok).toBe(true);
    if (doctor.ok) {
      expect(doctor.data.issues.filter((issue) => issue.sourceId === "alpha" || issue.sourceId === "beta")).toEqual([]);
    }

    // Global update/repair must preserve project-scoped projections on disk and in lockFile.
    const repaired = await app.repairTargets();
    expect(repaired.ok).toBe(true);
    const stateAfterRepair = await new StateStore(app.store.rootPath).readState();
    expect(stateAfterRepair.lockFile.projections.filter((p) => p.projectId === "repo-multi").map((p) => p.sourceId).sort()).toEqual(["alpha", "beta"]);
    expect(await pathExists(path.join(projectDir, ".agents", "skills", "review"))).toBe(true);
    expect(await pathExists(path.join(projectDir, ".agents", "skills", "deploy"))).toBe(true);
  });
});
