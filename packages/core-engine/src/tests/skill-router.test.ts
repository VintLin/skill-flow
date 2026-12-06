import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, test } from "vitest";
import type { ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import type { LockFile, ManifestFile, PreferencesFile } from "@skill-flow/domain/types";
import { SkillRouterPlanner } from "../services/skill-router.js";

const temporaryRoots: string[] = [];

afterEach(async () => {
  await Promise.all(temporaryRoots.splice(0).map((root) => fs.rm(root, { recursive: true, force: true })));
});

describe("SkillRouterPlanner", () => {
  test("creates and removes a Codex aggregate and manual stubs", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-router-"));
    temporaryRoots.push(root);
    const sourcePath = path.join(root, "source", "alpha");
    const targetPath = path.join(root, "codex", "skills");
    await fs.mkdir(sourcePath, { recursive: true });
    await fs.mkdir(targetPath, { recursive: true });
    await fs.writeFile(path.join(sourcePath, "SKILL.md"), "---\nname: alpha\n---\n\nAlpha skill.\n", "utf8");

    const manifest: ManifestFile = {
      schemaVersion: 2,
      migrationGeneration: "mg_test",
      sources: [{
        id: "source",
        kind: "local",
        locator: sourcePath,
        canonicalLocator: sourcePath,
        displayName: "Source",
        enabled: true,
        createdAt: "2026-01-01T00:00:00.000Z",
        updatedAt: "2026-01-01T00:00:00.000Z",
      }],
      bindings: {
        source: {
          sourceId: "source",
          selectionMode: "all",
          selectedLeafIds: [],
          enabledTargets: ["codex"],
        },
      },
    };
    const lockFile: LockFile = {
      schemaVersion: 2,
      migrationGeneration: "mg_test",
      sources: {
        source: {
          sourceId: "source",
          canonicalLocator: sourcePath,
          revision: { provider: "local", capturedAt: "2026-01-01T00:00:00.000Z" },
          localPath: path.join(root, "source"),
          leafIds: ["source:alpha"],
        },
      },
      leafInventory: [{
        id: "source:alpha",
        sourceId: "source",
        name: "alpha",
        relativePath: "alpha",
        linkName: "alpha",
        title: "alpha",
        description: "Alpha skill.",
        absolutePath: sourcePath,
        skillFilePath: path.join(sourcePath, "SKILL.md"),
        contentHash: "hash-alpha",
        valid: true,
      }],
      projections: [],
    };
    const preferences: PreferencesFile = {
      schemaVersion: 2,
      migrationGeneration: "mg_test",
      pinnedSourceIds: [],
      selectedProjectScope: { kind: "global" },
      recentProjects: [],
      projectSourceDrafts: {},
      customTargets: [],
      agentDisplayOrder: [],
      skillRouter: {
        enabled: true,
        name: "skillflow-router",
        defaultTokenBudget: 2048,
        targets: { codex: { enabled: true } },
      },
    };
    const adapter = makeAdapter(targetPath);
    const planner = new SkillRouterPlanner();

    const planned = await planner.plan({ manifest, lockFile, preferences, adapters: [adapter] });
    expect(planned.projections).toHaveLength(1);
    await planner.apply(lockFile, planned);
    expect(await fs.readFile(path.join(targetPath, "skillflow-router", "SKILL.md"), "utf8")).toContain("Alpha skill.");
    expect(await fs.readFile(path.join(targetPath, "alpha", "SKILL.md"), "utf8")).toContain("skillflow-router");
    expect(await fs.readFile(path.join(targetPath, "alpha", "openai.yaml"), "utf8")).toContain("display_name: alpha");
    expect(lockFile.routerProjections).toHaveLength(1);

    const disabled = await planner.plan({
      manifest,
      lockFile,
      preferences: { ...preferences, skillRouter: { ...preferences.skillRouter!, enabled: false } },
      adapters: [adapter],
    });
    await planner.apply(lockFile, disabled);
    expect(await fs.stat(path.join(targetPath, "skillflow-router")).then(() => true, () => false)).toBe(false);
    expect(lockFile.routerProjections).toEqual([]);
  });
});

function makeAdapter(rootPath: string): ChannelAdapter {
  return {
    target: "codex",
    strategy: "copy",
    skillRouter: {
      mode: "manual-stub",
      invocationPrefix: "$",
      supportsHiddenDirectoryLinks: true,
      supportsCopyBundle: true,
      supportsReadAllowRules: false,
      sharedReadRoots: [],
    },
    detect: async () => ({ target: "codex", strategy: "copy", available: true, rootPath }),
    resolveTargetPath: (root, name) => path.join(root, name),
  };
}
