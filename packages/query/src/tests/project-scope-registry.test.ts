import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test, vi } from "vitest";
import type { DraftBinding, PreferencesFile } from "@skill-flow/domain/types";
import {
  ProjectScopeRegistry,
  type ProjectDiscoveryResult,
} from "../project-scope-registry.js";

function makePreferences(overrides: Partial<PreferencesFile> = {}): PreferencesFile {
  return {
    schemaVersion: 2,
    migrationGeneration: "mg_test",
    pinnedSourceIds: [],
    selectedProjectScope: { kind: "global" },
    recentProjects: [],
    projectSourceDrafts: {},
    customTargets: [],
    agentDisplayOrder: [],
    ...overrides,
  };
}

function discovery(
  projects: PreferencesFile["recentProjects"],
  status: ProjectDiscoveryResult["status"] = "complete",
): ProjectDiscoveryResult {
  return {
    projects,
    status,
    sources: [],
  };
}

describe("ProjectScopeRegistry", () => {
  test("resolves a missing project draft as empty without falling back to global", () => {
    const registry = new ProjectScopeRegistry();
    const globalDraft: DraftBinding = {
      selectedLeafIds: ["alpha:review"],
      enabledTargets: ["codex"],
    };

    expect(registry.resolveDraft(
      makePreferences(),
      { kind: "project", projectId: "repo-a" },
      "alpha",
      globalDraft,
    )).toEqual({ selectedLeafIds: [], enabledTargets: [] });
  });

  test("preserves projects and drafts when discovery is incomplete", async () => {
    const registry = new ProjectScopeRegistry();
    const preferences = makePreferences({
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
      }],
      projectSourceDrafts: {
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: ["alpha:review"],
            enabledTargets: ["codex"],
            updatedAt: "2026-01-01T00:00:00.000Z",
          },
        },
      },
    });

    const result = await registry.reconcile(
      preferences,
      discovery([], "failed"),
      new Set(["alpha"]),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.preferences.recentProjects).toEqual(preferences.recentProjects);
    expect(result.preferences.projectSourceDrafts).toEqual(preferences.projectSourceDrafts);
    expect(result.preferences.selectedProjectScope).toEqual(preferences.selectedProjectScope);
  });

  test("does not mark a remembered unavailable project usable after failed discovery", async () => {
    const registry = new ProjectScopeRegistry();
    const preferences = makePreferences({
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
        pathStatus: "missing",
      }],
    });

    const result = await registry.reconcile(
      preferences,
      discovery(preferences.recentProjects, "failed"),
      new Set(),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects).toEqual(preferences.recentProjects);
  });

  test("keeps the remembered path when a complete observation omits it", async () => {
    const registry = new ProjectScopeRegistry();
    const preferences = makePreferences({
      recentProjects: [{
        projectId: "acme/repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
        pathStatus: "missing",
      }],
    });

    const result = await registry.reconcile(
      preferences,
      discovery([{
        projectId: "acme/repo-a",
        title: "Repo A",
        lastActivityAt: "2026-02-01T00:00:00.000Z",
      }]),
      new Set(),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects[0]).toMatchObject({
      projectPath: "/workspace/repo-a",
      pathStatus: "missing",
    });
  });

  test("preserves an unavailable project and its saved configuration", async () => {
    const probe = vi.fn().mockResolvedValue("missing" as const);
    const registry = new ProjectScopeRegistry({ probeProjectPath: probe });
    const preferences = makePreferences({
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
      }],
      projectSourceDrafts: {
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: ["alpha:review"],
            enabledTargets: ["codex"],
            updatedAt: "2026-01-01T00:00:00.000Z",
          },
        },
      },
    });

    const result = await registry.reconcile(
      preferences,
      discovery([]),
      new Set(["alpha"]),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.preferences.selectedProjectScope).toEqual({ kind: "project", projectId: "repo-a" });
    expect(result.preferences.projectSourceDrafts["repo-a"]?.alpha).toEqual(
      preferences.projectSourceDrafts["repo-a"]?.alpha,
    );
    expect(result.projects.find((project) => project.projectId === "repo-a")?.pathStatus).toBe("missing");
    expect(probe).toHaveBeenCalledWith("/workspace/repo-a");
  });

  test("forgets project metadata, selected scope, and drafts together", () => {
    const registry = new ProjectScopeRegistry();
    const preferences = makePreferences({
      selectedProjectScope: { kind: "project", projectId: "repo-a" },
      recentProjects: [
        {
          projectId: "repo-a",
          title: "Repo A",
          lastActivityAt: "2026-01-01T00:00:00.000Z",
        },
        {
          projectId: "repo-b",
          title: "Repo B",
          lastActivityAt: "2026-01-02T00:00:00.000Z",
        },
      ],
      projectSourceDrafts: {
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: [],
            enabledTargets: [],
            updatedAt: "2026-01-01T00:00:00.000Z",
          },
        },
      },
    });

    const result = registry.forgetProject(preferences, "repo-a");

    expect(result.selectedProjectScope).toEqual({ kind: "global" });
    expect(result.recentProjects.map((project) => project.projectId)).toEqual(["repo-b"]);
    expect(result.projectSourceDrafts).toEqual({});
  });

  test("rejects a stale project draft revision without changing the saved draft", () => {
    const registry = new ProjectScopeRegistry();
    const preferences = makePreferences({
      projectSourceDrafts: {
        "repo-a": {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: ["alpha:old"],
            enabledTargets: ["codex"],
            updatedAt: "2026-12-03T00:00:00.000Z",
          },
        },
      },
    });

    const committed = registry.commitProjectDraft(
      preferences,
      "repo-a",
      "alpha",
      { selectedLeafIds: ["alpha:new"], enabledTargets: ["opencode"] },
      "2026-12-03T00:01:00.000Z",
      "2026-12-03T00:00:00.000Z",
    );
    expect(committed?.projectSourceDrafts["repo-a"]?.alpha.selectedLeafIds).toEqual(["alpha:new"]);

    const stale = registry.commitProjectDraft(
      committed!,
      "repo-a",
      "alpha",
      { selectedLeafIds: ["alpha:stale"], enabledTargets: ["codex"] },
      "2026-12-03T00:02:00.000Z",
      "2026-12-03T00:00:00.000Z",
    );

    expect(stale).toBeUndefined();
    expect(committed?.projectSourceDrafts["repo-a"]?.alpha.selectedLeafIds).toEqual(["alpha:new"]);
  });

  test("retains configured stale projects and prunes unconfigured stale projects after retention", async () => {
    const registry = new ProjectScopeRegistry({
      retentionMs: 1_000,
      probeProjectPath: async () => "missing",
    });
    const preferences = makePreferences({
      recentProjects: [
        {
          projectId: "configured",
          title: "Configured",
          lastActivityAt: "2026-01-01T00:00:00.000Z",
          projectPath: "/workspace/configured",
        },
        {
          projectId: "orphan",
          title: "Orphan",
          lastActivityAt: "2026-01-01T00:00:00.000Z",
          projectPath: "/workspace/orphan",
        },
      ],
      projectSourceDrafts: {
        configured: {
          alpha: {
            sourceId: "alpha",
            selectedLeafIds: [],
            enabledTargets: [],
            updatedAt: "2026-01-01T00:00:00.000Z",
          },
        },
      },
    });

    const result = await registry.reconcile(
      preferences,
      discovery([]),
      new Set(["alpha"]),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects.map((project) => project.projectId)).toEqual(["configured"]);
    expect(result.preferences.projectSourceDrafts.configured?.alpha).toBeDefined();
  });

  test("marks an unobserved usable project stale after a complete scan", async () => {
    const registry = new ProjectScopeRegistry({
      probeProjectPath: async () => "usable",
    });
    const preferences = makePreferences({
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
        pathStatus: "usable",
      }],
    });

    const result = await registry.reconcile(
      preferences,
      discovery([]),
      new Set(),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects[0]?.pathStatus).toBe("stale");
  });

  test("expires an observed unavailable project by activity time instead of scan time", async () => {
    const registry = new ProjectScopeRegistry({
      retentionMs: 1_000,
      probeProjectPath: async () => "missing",
    });
    const preferences = makePreferences({
      recentProjects: [{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        lastSeenAt: "2026-02-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
        pathStatus: "missing",
      }],
    });

    const result = await registry.reconcile(
      preferences,
      discovery([{
        projectId: "repo-a",
        title: "Repo A",
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-a",
      }]),
      new Set(),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects).toEqual([]);
  });

  test("omits customTitle for blank or cleared titles while keeping manual registration", async () => {
    const tmpRoot = await fs.mkdtemp(path.join(os.tmpdir(), "sf-registry-"));
    try {
      const projectPath = await fs.realpath(tmpRoot);
      const registry = new ProjectScopeRegistry({
        probeProjectPath: async () => "usable",
      });

      const created = await registry.upsertProject(makePreferences(), {
        projectPath,
        title: "   ",
        now: "2026-02-01T00:00:00.000Z",
      });
      expect(created.project).toMatchObject({
        projectPath,
        title: path.basename(projectPath),
        isManual: true,
      });
      expect(created.project).not.toHaveProperty("customTitle");

      const renamed = await registry.upsertProject(created.preferences, {
        projectId: created.project.projectId,
        projectPath,
        title: "  Moonlit Woods  ",
        now: "2026-02-01T00:01:00.000Z",
      });
      expect(renamed.project).toMatchObject({
        title: "Moonlit Woods",
        customTitle: "Moonlit Woods",
        isManual: true,
      });

      const cleared = await registry.upsertProject(renamed.preferences, {
        projectId: renamed.project.projectId,
        projectPath,
        now: "2026-02-01T00:02:00.000Z",
      });
      expect(cleared.project).toMatchObject({
        title: path.basename(projectPath),
        isManual: true,
      });
      expect(cleared.project).not.toHaveProperty("customTitle");
    } finally {
      await fs.rm(tmpRoot, { recursive: true, force: true });
    }
  });

  test("keeps an unobserved manual project usable and preserves its custom title", async () => {
    const registry = new ProjectScopeRegistry({
      probeProjectPath: async () => "usable",
    });
    const preferences = makePreferences({
      recentProjects: [{
        projectId: "repo-manual",
        title: "Custom Name",
        customTitle: "Custom Name",
        isManual: true,
        lastActivityAt: "2026-01-01T00:00:00.000Z",
        projectPath: "/workspace/repo-manual",
        pathStatus: "usable",
      }],
    });

    const result = await registry.reconcile(
      preferences,
      discovery([]),
      new Set(),
      new Date("2026-02-01T00:00:00.000Z"),
    );

    expect(result.projects).toEqual([
      expect.objectContaining({
        projectId: "repo-manual",
        title: "Custom Name",
        customTitle: "Custom Name",
        isManual: true,
        pathStatus: "usable",
      }),
    ]);
  });
});
