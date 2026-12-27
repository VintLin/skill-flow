import { describe, expect, test } from "vitest";
import type { CollectionsFile, LockFile, ManifestFile } from "@skill-flow/domain/types";
import { WorkflowService } from "../workflow-service.js";

const addedAt = "2026-06-04T00:00:00.000Z";

const collectionManifest: ManifestFile = {
  schemaVersion: 2,
  migrationGeneration: "mg_test",
  sources: [
    {
      id: "alpha",
      locator: "/repos/alpha",
      canonicalLocator: "/repos/alpha",
      kind: "local",
      displayName: "Alpha Source",
      enabled: true,
      createdAt: addedAt,
      updatedAt: addedAt,
    },
    {
      id: "beta",
      locator: "/repos/beta",
      canonicalLocator: "/repos/beta",
      kind: "local",
      displayName: "Beta Source",
      enabled: true,
      createdAt: addedAt,
      updatedAt: addedAt,
    },
    {
      id: "collection-mixed",
      locator: "collection://mixed",
      canonicalLocator: "collection://mixed",
      kind: "collection",
      displayName: "Stale Manifest Collection",
      enabled: true,
      createdAt: addedAt,
      updatedAt: addedAt,
    },
  ],
  bindings: {
    "collection-mixed": {
      sourceId: "collection-mixed",
      selectionMode: "selected",
      selectedLeafIds: ["collection-mixed:beta", "collection-mixed:alpha"],
      enabledTargets: ["codex"],
    },
  },
};

const collectionLockFile: LockFile = {
  schemaVersion: 2,
  migrationGeneration: "mg_test",
  sources: {
    alpha: {
      sourceId: "alpha",
      canonicalLocator: "/repos/alpha",
      revision: {
        provider: "local",
        capturedAt: addedAt,
      },
      localPath: "/repos/alpha",
      leafIds: ["alpha:one"],
    },
    beta: {
      sourceId: "beta",
      canonicalLocator: "/repos/beta",
      revision: {
        provider: "local",
        capturedAt: addedAt,
      },
      localPath: "/repos/beta",
      leafIds: ["beta:two"],
    },
  },
  leafInventory: [
    {
      id: "collection-mixed:alpha",
      sourceId: "collection-mixed",
      displayName: "alpha-one",
      linkName: "alpha-one",
      title: "Alpha One",
      description: "Alpha skill.",
      relativePath: "alpha-one",
      absolutePath: "/state/source/collection/collection-mixed/alpha-one",
      skillFilePath: "/state/source/collection/collection-mixed/alpha-one/SKILL.md",
      contentHash: "hash-alpha",
      selectors: { aliases: [] },
      diagnostics: [],
      valid: true,
    },
    {
      id: "collection-mixed:beta",
      sourceId: "collection-mixed",
      displayName: "beta-two",
      linkName: "beta-two",
      title: "Beta Two",
      description: "Beta skill.",
      relativePath: "beta-two",
      absolutePath: "/state/source/collection/collection-mixed/beta-two",
      skillFilePath: "/state/source/collection/collection-mixed/beta-two/SKILL.md",
      contentHash: "hash-beta",
      selectors: { aliases: [] },
      diagnostics: [],
      valid: true,
    },
  ],
  projections: [],
};

const collections: CollectionsFile = {
  schemaVersion: 2,
  migrationGeneration: "mg_test",
  collections: {
    "collection-mixed": {
      id: "collection-mixed",
      displayName: "Fresh Collection Name",
      materializedSourceId: "collection-mixed",
      hiddenSourceIds: ["alpha", "beta"],
      restoreSelections: {},
      createdAt: addedAt,
      updatedAt: addedAt,
      members: [
        {
          id: "member-beta",
          origin: {
            sourceId: "beta",
            leafId: "beta:two",
            sourceLocator: "/repos/beta",
            canonicalLocator: "/repos/beta",
            repoPath: "beta-two",
            contentHashAtCapture: "hash-beta",
            capturedAt: addedAt,
          },
          snapshot: {
            leafId: "collection-mixed:beta",
            materializedPath: "/state/source/collection/collection-mixed/beta-two",
            skillFilePath: "/state/source/collection/collection-mixed/beta-two/SKILL.md",
            relativePath: "beta-two",
            contentHash: "hash-beta",
          },
          updatePolicy: "frozen",
        },
        {
          id: "member-alpha",
          origin: {
            sourceId: "alpha",
            leafId: "alpha:one",
            sourceLocator: "/repos/alpha",
            canonicalLocator: "/repos/alpha",
            repoPath: "alpha-one",
            contentHashAtCapture: "hash-alpha",
            capturedAt: addedAt,
          },
          snapshot: {
            leafId: "collection-mixed:alpha",
            materializedPath: "/state/source/collection/collection-mixed/alpha-one",
            skillFilePath: "/state/source/collection/collection-mixed/alpha-one/SKILL.md",
            relativePath: "alpha-one",
            contentHash: "hash-alpha",
          },
          updatePolicy: "frozen",
        },
      ],
    },
  },
};

describe("WorkflowService", () => {
  test("derives original display name from locator when manifest display name is renamed", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [
        {
          id: "alpha",
          locator: "https://github.com/acme/alpha-hub",
          canonicalLocator: "https://github.com/acme/alpha-hub",
          kind: "git",
          displayName: "Writing Tools",
          enabled: true,
          createdAt: addedAt,
          updatedAt: addedAt,
        },
      ],
      bindings: {},
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      { ...collectionLockFile, sources: {}, leafInventory: [] },
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.source.displayName).toBe("Writing Tools");
    expect(summaries[0]?.source.originalDisplayName).toBe("alpha-hub");
  });

  test("uses collections v2 state for collection summary display names and ordered leafs", () => {
    const summaries = new WorkflowService().getSummaries(
      collectionManifest,
      collectionLockFile,
      undefined,
      collections,
    );

    const collectionSummary = summaries.find((summary) => summary.source.id === "collection-mixed");

    expect(collectionSummary?.source.displayName).toBe("Fresh Collection Name");
    expect(collectionSummary?.leafs.map((leaf) => leaf.id)).toEqual([
      "collection-mixed:beta",
      "collection-mixed:alpha",
    ]);
    expect(collectionSummary?.leafs.map((leaf) => leaf.sourceTitle)).toEqual([
      "Beta Source",
      "Alpha Source",
    ]);
  });

  test("does not block collection sources just because the lock source record is missing", () => {
    const summaries = new WorkflowService().getSummaries(
      collectionManifest,
      collectionLockFile,
      undefined,
      collections,
    );

    const collectionSummary = summaries.find((summary) => summary.source.id === "collection-mixed");

    expect(collectionSummary?.lock).toBeUndefined();
    expect(collectionSummary?.health).toBe("ACTIVE");
  });

  test("ignores legacy targets on v2 bindings without enabledTargets", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [collectionManifest.sources[0]!],
      bindings: {
        alpha: {
          sourceId: "alpha",
          selectionMode: "selected",
          selectedLeafIds: [],
          targets: {
            codex: {
              enabled: true,
              leafIds: ["alpha:one"],
            },
          },
        } as unknown as ManifestFile["bindings"][string],
      },
    };
    const lockFile: LockFile = {
      ...collectionLockFile,
      leafInventory: [
        {
          id: "alpha:one",
          sourceId: "alpha",
          displayName: "one",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "one",
          absolutePath: "/repos/alpha/one",
          skillFilePath: "/repos/alpha/one/SKILL.md",
          contentHash: "hash-one",
          selectors: { aliases: [] },
          diagnostics: [],
          valid: true,
        },
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.bindings).toEqual({
      selectedLeafIds: [],
      resolvedSelectedLeafCount: 0,
      targets: {},
    });
    expect(summaries[0]?.activeTargetCount).toBe(0);
    expect(summaries[0]?.health).toBe("INACTIVE");
  });

  test("preserves selected leaf ids when v2 binding has no enabled targets", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [collectionManifest.sources[0]!],
      bindings: {
        alpha: {
          sourceId: "alpha",
          selectionMode: "selected",
          selectedLeafIds: ["alpha:one"],
          enabledTargets: [],
        },
      },
    };
    const lockFile: LockFile = {
      ...collectionLockFile,
      sources: {
        alpha: {
          sourceId: "alpha",
          canonicalLocator: "/repos/alpha",
          revision: {
            provider: "local",
            capturedAt: addedAt,
          },
          localPath: "/repos/alpha",
          leafIds: ["alpha:one"],
        },
      },
      leafInventory: [
        {
          id: "alpha:one",
          sourceId: "alpha",
          displayName: "one",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "one",
          absolutePath: "/repos/alpha/one",
          skillFilePath: "/repos/alpha/one/SKILL.md",
          contentHash: "hash-one",
          selectors: { aliases: [] },
          diagnostics: [],
          valid: true,
        },
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.bindings).toEqual({
      selectedLeafIds: ["alpha:one"],
      resolvedSelectedLeafCount: 1,
      targets: {},
    });
    expect(summaries[0]?.activeTargetCount).toBe(0);
  });

  test("counts and targets only selected leaf ids that still resolve", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [collectionManifest.sources[0]!],
      bindings: {
        alpha: {
          sourceId: "alpha",
          selectionMode: "selected",
          selectedLeafIds: ["alpha:one", "alpha:missing"],
          enabledTargets: ["codex"],
        },
      },
    };
    const lockFile: LockFile = {
      ...collectionLockFile,
      sources: {
        alpha: {
          sourceId: "alpha",
          canonicalLocator: "/repos/alpha",
          revision: {
            provider: "local",
            capturedAt: addedAt,
          },
          localPath: "/repos/alpha",
          leafIds: ["alpha:one"],
        },
      },
      leafInventory: [
        {
          id: "alpha:one",
          sourceId: "alpha",
          displayName: "one",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "one",
          absolutePath: "/repos/alpha/one",
          skillFilePath: "/repos/alpha/one/SKILL.md",
          contentHash: "hash-one",
          selectors: { aliases: [] },
          diagnostics: [],
          valid: true,
        },
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.bindings).toEqual({
      selectedLeafIds: ["alpha:one", "alpha:missing"],
      resolvedSelectedLeafCount: 1,
      targets: {
        codex: {
          enabled: true,
          leafIds: ["alpha:one"],
        },
      },
    });
  });

  test("does not emit summary selectionMode when authoritative binding mode is missing", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [collectionManifest.sources[0]!],
      bindings: {
        alpha: {
          sourceId: "alpha",
          selectedLeafIds: ["alpha:one"],
          enabledTargets: ["codex"],
        } as unknown as ManifestFile["bindings"][string],
      },
    };
    const lockFile: LockFile = {
      ...collectionLockFile,
      sources: {
        alpha: {
          sourceId: "alpha",
          canonicalLocator: "/repos/alpha",
          revision: {
            provider: "local",
            capturedAt: addedAt,
          },
          localPath: "/repos/alpha",
          leafIds: ["alpha:one"],
        },
      },
      leafInventory: [
        {
          id: "alpha:one",
          sourceId: "alpha",
          displayName: "one",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "one",
          absolutePath: "/repos/alpha/one",
          skillFilePath: "/repos/alpha/one/SKILL.md",
          contentHash: "hash-one",
          selectors: { aliases: [] },
          diagnostics: [],
          valid: true,
        },
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.bindings).toEqual({
      selectedLeafIds: ["alpha:one"],
      resolvedSelectedLeafCount: 1,
      targets: {
        codex: {
          enabled: true,
          leafIds: ["alpha:one"],
        },
      },
    });
    expect(summaries[0]?.source.selectionMode).toBeUndefined();
  });

  test("derives summary warnings from current diagnostics only", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [collectionManifest.sources[0]!],
      bindings: {},
    };
    const lockFile: LockFile = {
      ...collectionLockFile,
      sources: {
        alpha: {
          sourceId: "alpha",
          canonicalLocator: "/repos/alpha",
          revision: {
            provider: "local",
            capturedAt: addedAt,
          },
          localPath: "/repos/alpha",
          leafIds: ["alpha:one", "alpha:two"],
        },
      },
      leafInventory: [
        {
          id: "alpha:one",
          sourceId: "alpha",
          displayName: "one",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "one",
          absolutePath: "/repos/alpha/one",
          skillFilePath: "/repos/alpha/one/SKILL.md",
          contentHash: "hash-one",
          selectors: { aliases: [] },
          diagnostics: [{ code: "LEAF_METADATA_WARNING", message: "current warning", retryable: false }],
          valid: true,
        },
        {
          id: "alpha:two",
          sourceId: "alpha",
          displayName: "two",
          linkName: "two",
          title: "Two",
          description: "Two skill.",
          relativePath: "two",
          absolutePath: "/repos/alpha/two",
          skillFilePath: "/repos/alpha/two/SKILL.md",
          contentHash: "hash-two",
          selectors: { aliases: [] },
          metadataWarnings: ["legacy warning"],
          valid: true,
        } as unknown as LockFile["leafInventory"][number],
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.leafs.map((leaf) => leaf.metadataWarnings)).toEqual([
      ["current warning"],
      [],
    ]);
  });

  test("keeps group ACTIVE when leaf diagnostics have only info severity and downgrades for warning/error/absent", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [
        {
          id: "info-only",
          locator: "~/Projects/info-only",
          canonicalLocator: "~/Projects/info-only",
          kind: "local",
          localMode: "live",
          displayName: "Info Only",
          enabled: true,
          createdAt: addedAt,
          updatedAt: addedAt,
        },
        {
          id: "warn-group",
          locator: "~/Projects/warn-group",
          canonicalLocator: "~/Projects/warn-group",
          kind: "local",
          localMode: "copy",
          displayName: "Warn Group",
          enabled: true,
          createdAt: addedAt,
          updatedAt: addedAt,
        },
      ],
      bindings: {
        "info-only": {
          sourceId: "info-only",
          selectionMode: "all",
          selectedLeafIds: [],
          enabledTargets: ["codex"],
        },
        "warn-group": {
          sourceId: "warn-group",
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
        "info-only": {
          sourceId: "info-only",
          canonicalLocator: "~/Projects/info-only",
          revision: { provider: "local", capturedAt: addedAt },
          localPath: "/Users/test/Projects/info-only",
          localMode: "live",
          availability: "available",
          duplicateLeafs: [{ path: "dup/one", keptPath: "skills/one" }],
          leafIds: ["info-only:skills/one"],
        },
        "warn-group": {
          sourceId: "warn-group",
          canonicalLocator: "~/Projects/warn-group",
          revision: { provider: "local", capturedAt: addedAt },
          localPath: "/Users/test/.skillflow/source/local/warn-group",
          localMode: "copy",
          leafIds: ["warn-group:skills/two"],
        },
      },
      leafInventory: [
        {
          id: "info-only:skills/one",
          sourceId: "info-only",
          linkName: "one",
          title: "One",
          description: "One skill.",
          relativePath: "skills/one",
          absolutePath: "/Users/test/Projects/info-only/skills/one",
          skillFilePath: "/Users/test/Projects/info-only/skills/one/SKILL.md",
          contentHash: "hash-one",
          diagnostics: [
            { code: "SKILL_NAME_MISMATCH", message: "Folder name differs from frontmatter.", severity: "info" },
          ],
          valid: true,
        },
        {
          id: "warn-group:skills/two",
          sourceId: "warn-group",
          linkName: "two",
          title: "Two",
          description: "Two skill.",
          relativePath: "skills/two",
          absolutePath: "/Users/test/.skillflow/source/local/warn-group/skills/two",
          skillFilePath: "/Users/test/.skillflow/source/local/warn-group/skills/two/SKILL.md",
          contentHash: "hash-two",
          diagnostics: [
            { code: "SKILL_METADATA_WARNING", message: "Real warning.", severity: "warning" },
          ],
          valid: true,
        },
      ],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    const infoSummary = summaries.find((s) => s.source.id === "info-only");
    expect(infoSummary?.health).toBe("ACTIVE");
    expect(infoSummary?.leafs[0]?.metadataWarnings).toEqual([]);
    expect(infoSummary?.source.localMode).toBe("live");
    expect(infoSummary?.lock?.localMode).toBe("live");
    expect(infoSummary?.lock?.availability).toBe("available");
    expect(infoSummary?.lock?.duplicateLeafs).toEqual([{ path: "dup/one", keptPath: "skills/one" }]);

    const warnSummary = summaries.find((s) => s.source.id === "warn-group");
    expect(warnSummary?.health).toBe("PARTIAL");
    expect(warnSummary?.leafs[0]?.metadataWarnings).toEqual(["Real warning."]);
  });

  test("marks sources with missing availability as BLOCKED with local source directory missing reason", () => {
    const manifest: ManifestFile = {
      ...collectionManifest,
      sources: [
        {
          id: "missing-live",
          locator: "~/Projects/missing-live",
          canonicalLocator: "~/Projects/missing-live",
          kind: "local",
          localMode: "live",
          displayName: "Missing Live",
          enabled: true,
          createdAt: addedAt,
          updatedAt: addedAt,
        },
      ],
      bindings: {
        "missing-live": {
          sourceId: "missing-live",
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
        "missing-live": {
          sourceId: "missing-live",
          canonicalLocator: "~/Projects/missing-live",
          revision: { provider: "local", capturedAt: addedAt },
          localPath: "/Users/test/Projects/missing-live",
          localMode: "live",
          availability: "missing",
          leafIds: [],
        },
      },
      leafInventory: [],
      projections: [],
    };

    const summaries = new WorkflowService().getSummaries(
      manifest,
      lockFile,
      undefined,
      { ...collections, collections: {} },
    );

    expect(summaries[0]?.health).toBe("BLOCKED");
    expect(summaries[0]?.healthReason).toBe("local source directory missing");
    expect(summaries[0]?.lock?.availability).toBe("missing");
  });
});
