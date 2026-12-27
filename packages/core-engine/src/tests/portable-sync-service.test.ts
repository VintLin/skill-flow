import { describe, expect, test } from "vitest";
import {
  PORTABLE_STATE_SCHEMA_VERSION,
  assertPortableStateEnvelopeV1,
  computePortableContentDigest,
  createEmptyPortablePreferences,
  sanitizePortableLocator,
  type LocalSyncStateFile,
  type PortableStateEnvelopeV2,
} from "@skill-flow/domain";
import type {
  LockFile,
  ManifestFile,
  PreferencesFile,
} from "@skill-flow/domain/types";
import type { DesktopWorkspaceFile } from "@skill-flow/storage";
import {
  confirmSyncCommit,
  exportPortableState,
  mergePortableStates,
  planLocalReconcile,
} from "../services/portable-sync-service.js";

function makeSyncState(overrides: Partial<LocalSyncStateFile> = {}): LocalSyncStateFile {
  return {
    schemaVersion: 1,
    deviceId: overrides.deviceId ?? "dev_mac_a",
    enabled: overrides.enabled ?? true,
    lastSyncedRevision: overrides.lastSyncedRevision ?? 0,
    ...(overrides.lastSyncedContentDigest !== undefined
      ? { lastSyncedContentDigest: overrides.lastSyncedContentDigest }
      : {}),
    ...(overrides.lastSyncedAt !== undefined ? { lastSyncedAt: overrides.lastSyncedAt } : {}),
    syncIdBySourceId: overrides.syncIdBySourceId ?? {},
    sourceIdBySyncId: overrides.sourceIdBySyncId ?? {},
    localPathOverridesBySyncId: overrides.localPathOverridesBySyncId ?? {},
    ...(overrides.baseSnapshot !== undefined ? { baseSnapshot: overrides.baseSnapshot } : {}),
  };
}

function makeManifest(overrides: Partial<ManifestFile> = {}): ManifestFile {
  return {
    schemaVersion: 2,
    migrationGeneration: "mg_local_machine_secret_123",
    sources: overrides.sources ?? [],
    bindings: overrides.bindings ?? {},
  };
}

function makeLock(overrides: Partial<LockFile> = {}): LockFile {
  return {
    schemaVersion: 2,
    migrationGeneration: "mg_local_machine_secret_123",
    sources: overrides.sources ?? {},
    leafInventory: overrides.leafInventory ?? [],
    projections: overrides.projections ?? [],
  };
}

function makePreferences(overrides: Partial<PreferencesFile> = {}): PreferencesFile {
  return {
    schemaVersion: 2,
    migrationGeneration: "mg_local_machine_secret_123",
    pinnedSourceIds: overrides.pinnedSourceIds ?? [],
    selectedProjectScope: overrides.selectedProjectScope ?? { kind: "global" },
    recentProjects: overrides.recentProjects ?? [],
    projectSourceDrafts: overrides.projectSourceDrafts ?? {},
    customTargets: overrides.customTargets ?? [],
    agentDisplayOrder: overrides.agentDisplayOrder ?? [],
    ...(overrides.projectScopePolicies !== undefined
      ? { projectScopePolicies: overrides.projectScopePolicies }
      : {}),
    ...(overrides.skillRouter !== undefined ? { skillRouter: overrides.skillRouter } : {}),
    ...(overrides.skillUpdateAutomation !== undefined
      ? { skillUpdateAutomation: overrides.skillUpdateAutomation }
      : {}),
    ...(overrides.targetStrategyOverrides !== undefined
      ? { targetStrategyOverrides: overrides.targetStrategyOverrides }
      : {}),
  };
}

function makeDesktopWorkspace(overrides: Partial<DesktopWorkspaceFile> = {}): DesktopWorkspaceFile {
  return {
    schemaVersion: 2,
    migrationGeneration: "mg_local_machine_secret_123",
    agentDisplayVisibility: overrides.agentDisplayVisibility ?? {},
    groupTags: overrides.groupTags ?? {
      schemaVersion: 3,
      tagsByGroupKey: {},
      orderedTagKeys: [],
      orderingMode: "defaultCount",
    },
    privateNotesByKey: overrides.privateNotesByKey ?? {},
    ...(overrides.externalCandidateDispositions !== undefined
      ? { externalCandidateDispositions: overrides.externalCandidateDispositions }
      : {}),
    ...(overrides.sharedRootPresentations !== undefined
      ? { sharedRootPresentations: overrides.sharedRootPresentations }
      : {}),
    ...(overrides.viewPreferences !== undefined ? { viewPreferences: overrides.viewPreferences } : {}),
  };
}

function buildEnvelope(
  partial: Partial<PortableStateEnvelopeV2> & Pick<PortableStateEnvelopeV2, "deviceId" | "exportedAt">,
): PortableStateEnvelopeV2 {
  const sources = partial.sources ?? {};
  const bindings = partial.bindings ?? {};
  const tombstones = partial.tombstones ?? {};
  const preferences = partial.preferences ?? createEmptyPortablePreferences();
  const contentDigest = computePortableContentDigest({
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    virtualGroups: partial.virtualGroups ?? {},
    groupOwnershipBySyncId: partial.groupOwnershipBySyncId ?? {},
    deletedVirtualGroups: partial.deletedVirtualGroups ?? {},
    sources,
    bindings,
    tombstones,
    preferences,
  });
  return {
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    virtualGroups: partial.virtualGroups ?? {},
    groupOwnershipBySyncId: partial.groupOwnershipBySyncId ?? {},
    deletedVirtualGroups: partial.deletedVirtualGroups ?? {},
    deviceId: partial.deviceId,
    revision: partial.revision ?? 1,
    exportedAt: partial.exportedAt,
    contentDigest,
    sources,
    bindings,
    tombstones,
    preferences,
  };
}

describe("portable-sync-service", () => {
  describe("allowlist enforcement & locator sanitization", () => {
    test("exports strictly allowlisted fields and NEVER leaks machine-local state, secrets, external sources, or credentials", () => {
      const manifest = makeManifest({
        sources: [
          {
            id: "src-git",
            kind: "git",
            locator: "https://alice:ghp_super_secret_token@github.com/Acme/Skills.git?token=leak#top",
            canonicalLocator: "https://alice:ghp_super_secret_token@github.com/Acme/Skills.git?token=leak#top",
            displayName: "https://alice:ghp_super_secret_token@github.com/Acme/Skills.git?token=leak#top",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
            requestedPath: "skills/core",
          },
          {
            id: "src-local-live",
            kind: "local",
            localMode: "live",
            locator: "/Users/alice/Projects/my-skills",
            canonicalLocator: "/Users/alice/Projects/my-skills",
            displayName: "My Local Live Skills",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
          {
            id: "src-clawhub",
            kind: "clawhub",
            locator: "clawhub:awesome-pack@1.4.0",
            canonicalLocator: "clawhub:awesome-pack@1.4.0",
            displayName: "Awesome Pack",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
          {
            id: "src-external",
            kind: "local",
            ownership: "external",
            locator: "/Users/alice/.cursor/extensions/ext-skill",
            canonicalLocator: "/Users/alice/.cursor/extensions/ext-skill",
            displayName: "External Observed",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
            observedPaths: [
              {
                path: "/Users/alice/.cursor/extensions/ext-skill",
                realPath: "/Users/alice/.cursor/extensions/ext-skill",
                observedAt: "2026-12-26T08:00:00.000Z",
              },
            ],
            updateSteps: [{ executable: "npm", args: ["update"] }],
            versionProbe: { executable: "tool", args: ["--version"] },
          },
          {
            id: "src-collection",
            kind: "collection",
            locator: "collection:legacy-bundle",
            canonicalLocator: "collection:legacy-bundle",
            displayName: "Legacy Collection",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
          {
            id: "src-untrusted-file",
            kind: "git",
            locator: "file:///etc/passwd",
            canonicalLocator: "file:///etc/passwd",
            displayName: "Untrusted File Git",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
          {
            id: "src-untrusted-ext",
            kind: "git",
            locator: "ext::sh -c touch /tmp/pwned",
            canonicalLocator: "ext::sh -c touch /tmp/pwned",
            displayName: "Untrusted Ext Git",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
        ],
        bindings: {
          "src-git": {
            sourceId: "src-git",
            selectionMode: "selected",
            selectedLeafIds: ["src-git:skills/core/alpha", "src-git:skills/core/beta"],
            enabledTargets: ["codex", "claude-code"],
            directLeafIdsByTarget: {
              "claude-code": ["src-git:skills/core/alpha"],
            },
          },
          "src-local-live": {
            sourceId: "src-local-live",
            selectionMode: "all",
            selectedLeafIds: [],
            enabledTargets: ["cursor"],
          },
        },
      });

      const lockFile = makeLock({
        sources: {
          "src-git": {
            sourceId: "src-git",
            canonicalLocator: "https://github.com/acme/skills",
            revision: { provider: "git", commit: "deadbeef", capturedAt: "2026-12-26T08:00:00.000Z" },
            localPath: "/Users/alice/.skillflow/source/git/src-git",
            leafIds: ["src-git:skills/core/alpha", "src-git:skills/core/beta"],
            originBranch: "main",
          },
          "src-clawhub": {
            sourceId: "src-clawhub",
            canonicalLocator: "clawhub:awesome-pack",
            revision: { provider: "clawhub", capturedAt: "2026-12-26T08:00:00.000Z" },
            localPath: "/Users/alice/.skillflow/source/clawhub/src-clawhub",
            leafIds: [],
            versionMode: "pinned",
            resolvedVersion: "1.4.0",
          },
        },
        leafInventory: [
          {
            id: "src-git:skills/core/alpha",
            sourceId: "src-git",
            relativePath: "skills/core/alpha",
            linkName: "alpha",
            title: "Alpha",
            description: "Alpha skill",
            absolutePath: "/Users/alice/.skillflow/source/git/src-git/skills/core/alpha",
            skillFilePath: "/Users/alice/.skillflow/source/git/src-git/skills/core/alpha/SKILL.md",
            contentHash: "hash-a",
            valid: true,
          },
        ],
      });

      const preferences = makePreferences({
        pinnedSourceIds: ["src-git", "src-external"],
        recentProjects: [
          {
            projectId: "proj-1",
            title: "Secret Client Repo",
            projectPath: "/Users/alice/SecretClient",
            lastActivityAt: "2026-12-26T08:00:00.000Z",
          },
        ],
        projectSourceDrafts: {
          "proj-1": {
            "src-git": {
              sourceId: "src-git",
              selectedLeafIds: ["src-git:skills/core/alpha"],
              enabledTargets: ["codex"],
              updatedAt: "2026-12-26T08:00:00.000Z",
            },
          },
        },
        projectScopePolicies: {
          "proj-1": {
            projectId: "proj-1",
            exclude: {
              enabled: true,
              includeManagedProjectTargets: true,
              includeManagedAgentFiles: false,
              propagateToWorktrees: false,
            },
            worktreeMode: "current-only",
            skillOverrides: [],
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
        },
        customTargets: [
          {
            id: "my-custom-agent",
            globalPath: "/Users/alice/.my-custom-agent/skills",
            projectPathTemplate: ".my-custom/skills",
            strategy: "symlink",
            createdAt: "2026-12-26T08:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
        ],
        agentDisplayOrder: ["claude-code", "codex", "cursor"],
        skillRouter: {
          enabled: true,
          name: "skillflow-router",
          defaultTokenBudget: 2048,
          targets: { "claude-code": { enabled: true, tokenBudget: 4096 } },
        },
        skillUpdateAutomation: {
          enabled: true,
          mode: "check-only",
          intervalMinutes: 60,
          updateRemovedSkills: false,
          updateChangedHere: false,
          lastScheduledCheckAt: "2026-12-26T07:55:00.000Z",
        },
        targetStrategyOverrides: {
          codex: { strategy: "copy", updatedAt: "2026-12-26T08:00:00.000Z", reason: "user" },
        },
      });

      const desktopWorkspace = makeDesktopWorkspace({
        agentDisplayVisibility: { codex: true, cursor: false },
        groupTags: {
          schemaVersion: 3,
          tagsByGroupKey: {
            "source:src-git": [{ title: "Work", accentRawValue: "blue", tagId: "work" }],
            "source:src-external": [{ title: "ShouldSkip", accentRawValue: "red", tagId: "skip" }],
          },
          orderedTagKeys: ["work"],
          orderingMode: "custom",
        },
        privateNotesByKey: {
          "source:src-git": {
            text: "TOP SECRET PRIVATE API KEY NOTE",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
        },
        viewPreferences: {
          homeLayout: "listMatrix",
          lastAgentViewId: "codex",
          collapsedMatrixGroupIds: ["src-git"],
          isHomeBulkSelectionMode: true,
        },
      });

      const result = exportPortableState({
        manifest,
        lockFile,
        preferences,
        desktopWorkspace,
        syncState: makeSyncState({ deviceId: "dev_mac_a" }),
        exportedAt: "2026-12-26T09:00:00.000Z",
        homeDir: "/Users/alice",
      });

      // Strict schema validation passes
      expect(() => assertPortableStateEnvelopeV1(result.envelope)).not.toThrow();

      // Skipped sources reported accurately
      expect(result.skippedSources).toEqual([
        { sourceId: "src-collection", reason: "collection" },
        { sourceId: "src-external", reason: "external" },
        expect.objectContaining({ sourceId: "src-untrusted-ext", reason: "untrusted-locator" }),
        expect.objectContaining({ sourceId: "src-untrusted-file", reason: "untrusted-locator" }),
      ]);

      // Only the 3 allowlisted sources were exported
      expect(Object.keys(result.envelope.sources)).toHaveLength(3);

      const gitSyncId = result.nextSyncState.syncIdBySourceId["src-git"]!;
      const localSyncId = result.nextSyncState.syncIdBySourceId["src-local-live"]!;
      const clawhubSyncId = result.nextSyncState.syncIdBySourceId["src-clawhub"]!;

      // Git credentials stripped, query/fragment stripped, normalized
      expect(result.envelope.sources[gitSyncId]).toMatchObject({
        displayName: "skills",
        kind: "git",
        canonicalLocator: "https://github.com/acme/skills",
        requestedPath: "skills/core",
        originBranch: "main",
      });
      // Local path inside $HOME normalized to ~/
      expect(result.envelope.sources[localSyncId]).toMatchObject({
        kind: "local",
        localMode: "live",
        canonicalLocator: "~/Projects/my-skills",
      });
      // ClawHub normalized with pinnedVersion extracted
      expect(result.envelope.sources[clawhubSyncId]).toMatchObject({
        kind: "clawhub",
        canonicalLocator: "clawhub:awesome-pack",
        pinnedVersion: "1.4.0",
      });

      // Bindings use portable relative paths, NEVER machine-specific `sourceId:path`
      expect(result.envelope.bindings[gitSyncId]).toMatchObject({
        selectionMode: "selected",
        selectedRelativePaths: ["skills/core/alpha", "skills/core/beta"],
        enabledTargets: ["claude-code", "codex"],
        directRelativePathsByTarget: {
          "claude-code": ["skills/core/alpha"],
        },
      });

      // Allowlist negative assertions over entire serialized JSON payload
      const serialized = JSON.stringify(result.envelope);
      expect(serialized).not.toContain("migrationGeneration");
      expect(serialized).not.toContain("mg_local_machine_secret_123");
      expect(serialized).not.toContain("privateNotesByKey");
      expect(serialized).not.toContain("TOP SECRET PRIVATE API KEY NOTE");
      expect(serialized).not.toContain("recentProjects");
      expect(serialized).not.toContain("SecretClient");
      expect(serialized).not.toContain("projectSourceDrafts");
      expect(serialized).not.toContain("projectScopePolicies");
      expect(serialized).not.toContain("customTargets");
      expect(serialized).not.toContain("my-custom-agent");
      expect(serialized).not.toContain("observedPaths");
      expect(serialized).not.toContain("updateSteps");
      expect(serialized).not.toContain("versionProbe");
      expect(serialized).not.toContain("ghp_super_secret_token");
      expect(serialized).not.toContain("alice:");
      expect(serialized).not.toContain("?token=leak");
      expect(serialized).not.toContain("file:///etc/passwd");
      expect(serialized).not.toContain("ext::");
      expect(serialized).not.toContain("src-external");
      expect(serialized).not.toContain("src-collection");
      expect(serialized).not.toContain("deadbeef");
      expect(serialized).not.toContain("lastScheduledCheckAt");
      expect(serialized).not.toContain("collapsedMatrixGroupIds");

      // Exported preferences keep allowlisted items mapped to syncId
      expect(result.envelope.preferences.pinnedSyncIds).toEqual([gitSyncId]);
      expect(result.envelope.preferences.groupTagsBySyncId).toEqual({
        [gitSyncId]: [{ title: "Work", accentRawValue: "blue", tagId: "work" }],
      });
      expect(result.envelope.preferences.homeLayout).toBe("listMatrix");
      expect(result.envelope.preferences.agentDisplayOrder).toEqual(["claude-code", "codex", "cursor"]);
      expect(result.envelope.preferences.agentDisplayVisibility).toEqual({ codex: true, cursor: false });

      // Content digest is deterministic and independent of exportedAt / deviceId
      const secondExport = exportPortableState({
        manifest,
        lockFile,
        preferences,
        desktopWorkspace,
        syncState: {
          ...result.nextSyncState,
          deviceId: "dev_mac_a",
        },
        exportedAt: "2026-12-26T12:34:56.000Z",
        homeDir: "/Users/alice",
      });
      expect(secondExport.envelope.contentDigest).toBe(result.envelope.contentDigest);
    });

    test("sanitizes Git SSH, HTTPS, shorthand, ClawHub, and rejects untrusted protocols", () => {
      expect(sanitizePortableLocator("git", "https://user:pass@github.com/Owner/Repo.git")).toEqual({
        ok: true,
        canonicalLocator: "https://github.com/owner/repo",
      });
      expect(sanitizePortableLocator("git", "ssh://user:pass@gitlab.com/Group/Repo.git")).toEqual({
        ok: true,
        canonicalLocator: "ssh://gitlab.com/Group/Repo",
      });
      expect(sanitizePortableLocator("git", "git@github.com:Owner/Repo.git")).toEqual({
        ok: true,
        canonicalLocator: "git@github.com:owner/repo",
      });
      expect(sanitizePortableLocator("git", "Owner/Repo")).toEqual({
        ok: true,
        canonicalLocator: "https://github.com/owner/repo",
      });
      expect(sanitizePortableLocator("git", "file:///tmp/repo").ok).toBe(false);
      expect(sanitizePortableLocator("git", "ext::sh -c id").ok).toBe(false);
      expect(sanitizePortableLocator("git", "git://github.com/owner/repo").ok).toBe(false);
      expect(sanitizePortableLocator("local", "file:///Users/alice/skills").ok).toBe(false);
      expect(sanitizePortableLocator("local", "/Users/alice/Dev/skills", { homeDir: "/Users/alice" })).toEqual({
        ok: true,
        canonicalLocator: "~/Dev/skills",
      });
      expect(sanitizePortableLocator("local", "/Volumes/SSD/skills", { homeDir: "/Users/alice" })).toEqual({
        ok: true,
        canonicalLocator: "/Volumes/SSD/skills",
      });
    });
  });

  describe("first-time sync safe union & canonical identity deduplication", () => {
    test("unions unique sources from both Macs and reconciles identical canonical sources with different syncIds", () => {
      // Mac A has repo-shared (with active binding) + repo-mac-a
      const macA = buildEnvelope({
        deviceId: "dev_mac_a",
        exportedAt: "2026-12-26T10:00:00.000Z",
        sources: {
          sync_shared_from_a: {
            syncId: "sync_shared_from_a",
            kind: "git",
            canonicalLocator: "https://github.com/acme/shared",
            displayName: "Shared Pack",
            enabled: true,
            originBranch: "main",
            updatedAt: "2026-12-26T09:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
          sync_only_a: {
            syncId: "sync_only_a",
            kind: "git",
            canonicalLocator: "https://github.com/acme/only-a",
            displayName: "Only A",
            enabled: true,
            updatedAt: "2026-12-26T09:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: {
          sync_shared_from_a: {
            syncId: "sync_shared_from_a",
            selectionMode: "selected",
            selectedRelativePaths: ["skills/a"],
            enabledTargets: ["claude-code", "codex"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T09:00:00.000Z",
              selectedRelativePaths: "2026-12-26T09:00:00.000Z",
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
          sync_only_a: {
            syncId: "sync_only_a",
            selectionMode: "all",
            selectedRelativePaths: [],
            enabledTargets: ["codex"],
            fieldsUpdatedAt: { selectionMode: "2026-12-26T09:00:00.000Z" },
            updatedByDeviceId: "dev_mac_a",
          },
        },
        preferences: {
          ...createEmptyPortablePreferences({ pinnedSyncIds: "2026-12-26T09:00:00.000Z" }),
          pinnedSyncIds: ["sync_shared_from_a"],
          groupTagsBySyncId: {
            sync_shared_from_a: [{ title: "Core", accentRawValue: "blue", tagId: "core" }],
          },
        },
      });

      // Mac B has the same shared repo via SSH with a DIFFERENT syncId and an EMPTY binding + repo-mac-b
      const macB = buildEnvelope({
        deviceId: "dev_mac_b",
        exportedAt: "2026-12-26T10:05:00.000Z",
        sources: {
          sync_shared_from_b: {
            syncId: "sync_shared_from_b",
            kind: "git",
            canonicalLocator: "git@github.com:acme/shared",
            displayName: "Shared Pack",
            enabled: true,
            originBranch: "main",
            // Even with a newer timestamp on Mac B, Mac A's active binding beats Mac B's empty binding!
            updatedAt: "2026-12-26T10:05:00.000Z",
            updatedByDeviceId: "dev_mac_b",
          },
          sync_only_b: {
            syncId: "sync_only_b",
            kind: "clawhub",
            canonicalLocator: "clawhub:only-b",
            displayName: "Only B",
            enabled: true,
            updatedAt: "2026-12-26T10:05:00.000Z",
            updatedByDeviceId: "dev_mac_b",
          },
        },
        bindings: {
          sync_shared_from_b: {
            syncId: "sync_shared_from_b",
            selectionMode: "selected",
            selectedRelativePaths: [],
            enabledTargets: [],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T10:05:00.000Z",
              selectedRelativePaths: "2026-12-26T10:05:00.000Z",
              enabledTargets: "2026-12-26T10:05:00.000Z",
            },
            updatedByDeviceId: "dev_mac_b",
          },
          sync_only_b: {
            syncId: "sync_only_b",
            selectionMode: "all",
            selectedRelativePaths: [],
            enabledTargets: ["cursor"],
            fieldsUpdatedAt: { selectionMode: "2026-12-26T10:05:00.000Z" },
            updatedByDeviceId: "dev_mac_b",
          },
        },
        preferences: {
          ...createEmptyPortablePreferences({ pinnedSyncIds: "2026-12-26T10:05:00.000Z" }),
          pinnedSyncIds: ["sync_shared_from_b", "sync_only_b"],
        },
      });

      const mergedAB = mergePortableStates({ local: macA, remote: macB });
      const mergedBA = mergePortableStates({ local: macB, remote: macA });

      // Safe union: all 3 unique logical sources survive (shared deduplicated to 1)
      expect(Object.keys(mergedAB.envelope.sources).sort()).toEqual([
        "sync_only_a",
        "sync_only_b",
        "sync_shared_from_a",
      ]);
      // Active binding from Mac A preserved over empty binding from Mac B
      expect(mergedAB.envelope.bindings.sync_shared_from_a).toMatchObject({
        selectionMode: "selected",
        selectedRelativePaths: ["skills/a"],
        enabledTargets: ["claude-code", "codex"],
      });
      // Remap recorded and pinnedSyncIds remapped cleanly without duplicates
      expect(mergedAB.remappedSyncIds).toEqual({
        sync_shared_from_b: "sync_shared_from_a",
      });
      expect(mergedAB.envelope.preferences.pinnedSyncIds).toEqual([
        "sync_shared_from_a",
        "sync_only_b",
      ]);

      // Commutativity: merge(undefined, A, B) === merge(undefined, B, A)
      expect(mergedAB.envelope).toEqual(mergedBA.envelope);
      expect(mergedAB.envelope.contentDigest).toBe(mergedBA.envelope.contentDigest);
    });

    test("picks newer updatedAt when both fresh Macs have active bindings for the same canonical source", () => {
      const macA = buildEnvelope({
        deviceId: "dev_mac_a",
        exportedAt: "2026-12-26T10:00:00.000Z",
        sources: {
          sync_a: {
            syncId: "sync_a",
            kind: "git",
            canonicalLocator: "https://github.com/acme/repo",
            displayName: "Repo A",
            enabled: true,
            updatedAt: "2026-12-26T09:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: {
          sync_a: {
            syncId: "sync_a",
            selectionMode: "selected",
            selectedRelativePaths: ["s1"],
            enabledTargets: ["codex"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T09:00:00.000Z",
              selectedRelativePaths: "2026-12-26T09:00:00.000Z",
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
      });
      const macB = buildEnvelope({
        deviceId: "dev_mac_b",
        exportedAt: "2026-12-26T11:00:00.000Z",
        sources: {
          sync_b: {
            syncId: "sync_b",
            kind: "git",
            canonicalLocator: "https://github.com/acme/repo",
            displayName: "Repo B",
            enabled: true,
            updatedAt: "2026-12-26T11:00:00.000Z",
            updatedByDeviceId: "dev_mac_b",
          },
        },
        bindings: {
          sync_b: {
            syncId: "sync_b",
            selectionMode: "selected",
            selectedRelativePaths: ["s2"],
            enabledTargets: ["claude-code"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T11:00:00.000Z",
              selectedRelativePaths: "2026-12-26T11:00:00.000Z",
              enabledTargets: "2026-12-26T11:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_b",
          },
        },
      });

      const mergedAB = mergePortableStates({ local: macA, remote: macB });
      const mergedBA = mergePortableStates({ local: macB, remote: macA });

      expect(Object.keys(mergedAB.envelope.sources)).toEqual(["sync_b"]);
      expect(mergedAB.envelope.bindings.sync_b?.enabledTargets).toEqual(["claude-code"]);
      expect(mergedAB.envelope).toEqual(mergedBA.envelope);
    });
  });

  describe("field-level 3-way concurrent merge", () => {
    test("preserves BOTH Mac A editing Agents and Mac B editing Skills concurrently, plus per-field preferences", () => {
      const base = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 1,
        exportedAt: "2026-12-26T08:00:00.000Z",
        sources: {
          sync_1: {
            syncId: "sync_1",
            kind: "git",
            canonicalLocator: "https://github.com/acme/skills",
            displayName: "Acme",
            enabled: true,
            updatedAt: "2026-12-26T08:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: {
          sync_1: {
            syncId: "sync_1",
            selectionMode: "selected",
            selectedRelativePaths: ["skill-a"],
            enabledTargets: ["codex"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T08:00:00.000Z",
              selectedRelativePaths: "2026-12-26T08:00:00.000Z",
              enabledTargets: "2026-12-26T08:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
        preferences: {
          ...createEmptyPortablePreferences({
            agentDisplayVisibility: "2026-12-26T08:00:00.000Z",
            "agentDisplayVisibility:codex": "2026-12-26T08:00:00.000Z",
            "agentDisplayVisibility:cursor": "2026-12-26T08:00:00.000Z",
            homeLayout: "2026-12-26T08:00:00.000Z",
          }),
          agentDisplayVisibility: { codex: true, cursor: true },
          homeLayout: "cards",
        },
      });

      // Mac A edits enabledTargets + hides cursor
      const macA = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 2,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: base.sources,
        bindings: {
          sync_1: {
            ...base.bindings.sync_1!,
            enabledTargets: ["claude-code", "codex"],
            fieldsUpdatedAt: {
              ...base.bindings.sync_1!.fieldsUpdatedAt,
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
        preferences: {
          ...base.preferences,
          agentDisplayVisibility: { codex: true, cursor: false },
          fieldsUpdatedAt: {
            ...base.preferences.fieldsUpdatedAt,
            agentDisplayVisibility: "2026-12-26T09:00:00.000Z",
            "agentDisplayVisibility:cursor": "2026-12-26T09:00:00.000Z",
          },
        },
      });

      // Mac B edits selectedRelativePaths + switches homeLayout to listMatrix + hides codex
      const macB = buildEnvelope({
        deviceId: "dev_mac_b",
        revision: 2,
        exportedAt: "2026-12-26T09:05:00.000Z",
        sources: base.sources,
        bindings: {
          sync_1: {
            ...base.bindings.sync_1!,
            selectedRelativePaths: ["skill-a", "skill-b"],
            fieldsUpdatedAt: {
              ...base.bindings.sync_1!.fieldsUpdatedAt,
              selectedRelativePaths: "2026-12-26T09:05:00.000Z",
            },
            updatedByDeviceId: "dev_mac_b",
          },
        },
        preferences: {
          ...base.preferences,
          agentDisplayVisibility: { codex: false, cursor: true },
          homeLayout: "listMatrix",
          fieldsUpdatedAt: {
            ...base.preferences.fieldsUpdatedAt,
            agentDisplayVisibility: "2026-12-26T09:05:00.000Z",
            "agentDisplayVisibility:codex": "2026-12-26T09:05:00.000Z",
            homeLayout: "2026-12-26T09:05:00.000Z",
          },
        },
      });

      const mergedAB = mergePortableStates({ base, local: macA, remote: macB });
      const mergedBA = mergePortableStates({ base, local: macB, remote: macA });

      // Both Agents and Skills edits survive!
      expect(mergedAB.envelope.bindings.sync_1?.enabledTargets).toEqual(["claude-code", "codex"]);
      expect(mergedAB.envelope.bindings.sync_1?.selectedRelativePaths).toEqual(["skill-a", "skill-b"]);

      // Both preference edits survive!
      expect(mergedAB.envelope.preferences.agentDisplayVisibility).toEqual({
        codex: false,
        cursor: false,
      });
      expect(mergedAB.envelope.preferences.homeLayout).toBe("listMatrix");
      expect(mergedAB.conflicts).toEqual([]);

      // Strictly commutative & idempotent convergence
      expect(mergedAB.envelope).toEqual(mergedBA.envelope);
      const rerun = mergePortableStates({
        base: mergedAB.envelope,
        local: mergedAB.envelope,
        remote: mergedAB.envelope,
      });
      expect(rerun.envelope).toEqual(mergedAB.envelope);
      expect(rerun.envelope.contentDigest).toBe(mergedAB.envelope.contentDigest);

      // Absorption: Mac A merging (base, macA, mergedAB) converges to exact same digest & revision
      const macAConverged = mergePortableStates({
        base,
        local: macA,
        remote: mergedAB.envelope,
      });
      expect(macAConverged.envelope.contentDigest).toBe(mergedAB.envelope.contentDigest);
      expect(macAConverged.envelope.revision).toBe(mergedAB.envelope.revision);
    });

    test("tie-breaks same-field concurrent edit by fieldsUpdatedAt then deviceId deterministically", () => {
      const base = buildEnvelope({
        deviceId: "dev_mac_a",
        exportedAt: "2026-12-26T08:00:00.000Z",
        sources: {
          sync_1: {
            syncId: "sync_1",
            kind: "git",
            canonicalLocator: "https://github.com/acme/skills",
            displayName: "Acme",
            enabled: true,
            updatedAt: "2026-12-26T08:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: {
          sync_1: {
            syncId: "sync_1",
            selectionMode: "selected",
            selectedRelativePaths: ["s1"],
            enabledTargets: ["codex"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T08:00:00.000Z",
              selectedRelativePaths: "2026-12-26T08:00:00.000Z",
              enabledTargets: "2026-12-26T08:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
      });

      // Exact same timestamp on enabledTargets -> deterministic deviceId tie-breaker
      const macA = buildEnvelope({
        deviceId: "dev_mac_a",
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: base.sources,
        bindings: {
          sync_1: {
            ...base.bindings.sync_1!,
            enabledTargets: ["claude-code"],
            fieldsUpdatedAt: {
              ...base.bindings.sync_1!.fieldsUpdatedAt,
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
      });
      const macB = buildEnvelope({
        deviceId: "dev_mac_b",
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: base.sources,
        bindings: {
          sync_1: {
            ...base.bindings.sync_1!,
            enabledTargets: ["cursor"],
            fieldsUpdatedAt: {
              ...base.bindings.sync_1!.fieldsUpdatedAt,
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_b",
          },
        },
      });

      const ab = mergePortableStates({ base, local: macA, remote: macB });
      const ba = mergePortableStates({ base, local: macB, remote: macA });

      expect(ab.envelope).toEqual(ba.envelope);
      expect(ab.envelope.bindings.sync_1?.enabledTargets).toEqual(["cursor"]);
      expect(ab.conflicts).toContainEqual(
        expect.objectContaining({
          kind: "field-conflict",
          entity: "binding",
          syncId: "sync_1",
          field: "enabledTargets",
          winnerDeviceId: "dev_mac_b",
        }),
      );
    });
  });

  describe("explicit tombstones, delete-vs-edit, and missing-without-tombstone protection", () => {
    const baseSource = {
      syncId: "sync_1",
      kind: "git" as const,
      canonicalLocator: "https://github.com/acme/skills",
      displayName: "Acme",
      enabled: true,
      updatedAt: "2026-12-26T08:00:00.000Z",
      updatedByDeviceId: "dev_mac_a",
    };
    const baseBinding = {
      syncId: "sync_1",
      selectionMode: "selected" as const,
      selectedRelativePaths: ["skill-a"],
      enabledTargets: ["codex"],
      fieldsUpdatedAt: {
        selectionMode: "2026-12-26T08:00:00.000Z",
        selectedRelativePaths: "2026-12-26T08:00:00.000Z",
        enabledTargets: "2026-12-26T08:00:00.000Z",
      },
      updatedByDeviceId: "dev_mac_a",
    };
    const base = buildEnvelope({
      deviceId: "dev_mac_a",
      revision: 1,
      exportedAt: "2026-12-26T08:00:00.000Z",
      sources: { sync_1: baseSource },
      bindings: { sync_1: baseBinding },
    });

    test("missing entity WITHOUT tombstone is NEVER treated as deletion", () => {
      // Remote is missing sync_1 (e.g. .icloud placeholder not yet materialized) and has NO tombstone
      const partialRemote = buildEnvelope({
        deviceId: "dev_mac_b",
        revision: 1,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: {},
        bindings: {},
        tombstones: {},
      });

      const merged = mergePortableStates({ base, local: base, remote: partialRemote });
      expect(merged.envelope.sources.sync_1).toEqual(baseSource);
      expect(merged.envelope.bindings.sync_1).toEqual(baseBinding);
      expect(merged.envelope.tombstones).toEqual({});

      // And planLocalReconcile NEVER removes a source without an explicit tombstone
      const plan = planLocalReconcile({
        merged: partialRemote,
        currentManifest: makeManifest({
          sources: [
            {
              id: "acme-skills",
              kind: "git",
              syncId: "sync_1",
              locator: "https://github.com/acme/skills",
              canonicalLocator: "https://github.com/acme/skills",
              displayName: "Acme",
              enabled: true,
              createdAt: "2026-12-26T08:00:00.000Z",
              updatedAt: "2026-12-26T08:00:00.000Z",
            },
          ],
          bindings: {},
        }),
        currentLock: makeLock(),
        syncState: makeSyncState({
          syncIdBySourceId: { "acme-skills": "sync_1" },
          sourceIdBySyncId: { sync_1: "acme-skills" },
          baseSnapshot: base,
        }),
      });
      expect(plan.sourcesToRemove).toEqual([]);
    });

    test("explicit tombstone deletes entity when concurrent offline edit is older, and records backup notice", () => {
      // Mac A edits offline at 08:30
      const macAEdited = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 2,
        exportedAt: "2026-12-26T08:30:00.000Z",
        sources: {
          sync_1: {
            ...baseSource,
            displayName: "Acme Offline Edit",
            updatedAt: "2026-12-26T08:30:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: { sync_1: baseBinding },
      });

      // Mac B explicitly deletes at 09:00 (newer than 08:30)
      const macBDeleted = buildEnvelope({
        deviceId: "dev_mac_b",
        revision: 2,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: {},
        bindings: {},
        tombstones: {
          sync_1: {
            syncId: "sync_1",
            entityKind: "source",
            version: 1,
            deletedAt: "2026-12-26T09:00:00.000Z",
            deletedByDeviceId: "dev_mac_b",
          },
        },
      });

      const ab = mergePortableStates({ base, local: macAEdited, remote: macBDeleted });
      const ba = mergePortableStates({ base, local: macBDeleted, remote: macAEdited });

      expect(ab.envelope.sources.sync_1).toBeUndefined();
      expect(ab.envelope.bindings.sync_1).toBeUndefined();
      expect(ab.envelope.tombstones.sync_1).toEqual(macBDeleted.tombstones.sync_1);
      expect(ab.backupNotices).toEqual([
        expect.objectContaining({
          syncId: "sync_1",
          reason: "deleted-concurrent-edit",
          tombstoneVersion: 1,
          preservedSource: expect.objectContaining({ displayName: "Acme Offline Edit" }),
        }),
      ]);
      expect(ab.envelope).toEqual(ba.envelope);
    });

    test("strictly newer edit (updatedAt > deletedAt) revives entity with incremented version", () => {
      // Mac B deletes at 09:00
      const macBDeleted = buildEnvelope({
        deviceId: "dev_mac_b",
        revision: 2,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: {},
        bindings: {},
        tombstones: {
          sync_1: {
            syncId: "sync_1",
            entityKind: "source",
            version: 1,
            deletedAt: "2026-12-26T09:00:00.000Z",
            deletedByDeviceId: "dev_mac_b",
          },
        },
      });

      // Mac A edits / re-adds at 09:30 (strictly newer than deletedAt)
      const macARevived = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 2,
        exportedAt: "2026-12-26T09:30:00.000Z",
        sources: {
          sync_1: {
            ...baseSource,
            displayName: "Acme Revived",
            updatedAt: "2026-12-26T09:30:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: { sync_1: baseBinding },
      });

      const ab = mergePortableStates({ base, local: macARevived, remote: macBDeleted });
      const ba = mergePortableStates({ base, local: macBDeleted, remote: macARevived });

      expect(ab.envelope.sources.sync_1?.displayName).toBe("Acme Revived");
      expect(ab.envelope.tombstones.sync_1).toBeUndefined();
      expect(ab.conflicts).toContainEqual(
        expect.objectContaining({
          kind: "delete-vs-edit-revived",
          syncId: "sync_1",
          tombstoneVersion: 1,
          revivedVersion: 2,
        }),
      );
      expect(ab.envelope).toEqual(ba.envelope);
    });

    test("prunes tombstones older than the 90-day retention window", () => {
      const oldDelete = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 2,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: {},
        bindings: {},
        tombstones: {
          sync_expired: {
            syncId: "sync_expired",
            entityKind: "source",
            version: 1,
            deletedAt: "2026-08-01T00:00:00.000Z", // > 90 days before 2026-12-26
            deletedByDeviceId: "dev_mac_a",
          },
          sync_recent: {
            syncId: "sync_recent",
            entityKind: "source",
            version: 1,
            deletedAt: "2026-12-01T00:00:00.000Z", // < 90 days
            deletedByDeviceId: "dev_mac_a",
          },
        },
      });

      const merged = mergePortableStates({
        base: oldDelete,
        local: oldDelete,
        remote: oldDelete,
        now: "2026-12-26T09:00:00.000Z",
      });

      expect(merged.prunedTombstoneSyncIds).toEqual(["sync_expired"]);
      expect(merged.envelope.tombstones.sync_expired).toBeUndefined();
      expect(merged.envelope.tombstones.sync_recent).toBeDefined();
    });
  });

  describe("missing live local source preservation & local reconcile plan", () => {
    test("missing live local source NEVER emits a tombstone and preserves localPathOverridesBySyncId", () => {
      const manifest = makeManifest({
        sources: [
          {
            id: "local-live-1",
            kind: "local",
            localMode: "live",
            syncId: "sync_live_1",
            locator: "/Users/alice/Projects/skills",
            canonicalLocator: "/Users/alice/Projects/skills",
            displayName: "Workspace Skills",
            enabled: true,
            createdAt: "2026-12-20T00:00:00.000Z",
            updatedAt: "2026-12-26T08:00:00.000Z",
          },
        ],
        bindings: {
          "local-live-1": {
            sourceId: "local-live-1",
            selectionMode: "selected",
            selectedLeafIds: ["local-live-1:skill-one"],
            enabledTargets: ["claude-code"],
          },
        },
      });
      const lockMissing = makeLock({
        sources: {
          "local-live-1": {
            sourceId: "local-live-1",
            canonicalLocator: "/Users/alice/Projects/skills",
            revision: { provider: "local", capturedAt: "2026-12-26T08:00:00.000Z" },
            localPath: "/Users/alice/Projects/skills",
            localMode: "live",
            availability: "missing",
            leafIds: ["local-live-1:skill-one"],
          },
        },
      });

      const initialExport = exportPortableState({
        manifest,
        lockFile: lockMissing,
        preferences: makePreferences(),
        syncState: makeSyncState({
          deviceId: "dev_mac_a",
          syncIdBySourceId: { "local-live-1": "sync_live_1" },
          sourceIdBySyncId: { sync_live_1: "local-live-1" },
        }),
        exportedAt: "2026-12-26T08:00:00.000Z",
        homeDir: "/Users/alice",
      });

      // Confirm baseline, then export again while source is still missing on disk
      const committedState = confirmSyncCommit(
        initialExport.nextSyncState,
        initialExport.envelope,
        "2026-12-26T08:00:00.000Z",
      );
      const secondExport = exportPortableState({
        manifest,
        lockFile: lockMissing,
        preferences: makePreferences(),
        syncState: committedState,
        exportedAt: "2026-12-26T09:00:00.000Z",
        homeDir: "/Users/alice",
      });

      expect(secondExport.emittedTombstones).toEqual([]);
      expect(secondExport.envelope.tombstones).toEqual({});
      expect(secondExport.envelope.sources.sync_live_1).toBeDefined();

      // Now explicitly uninstall from manifest.sources -> MUST emit tombstone!
      const uninstalledExport = exportPortableState({
        manifest: makeManifest({ sources: [], bindings: {} }),
        lockFile: makeLock(),
        preferences: makePreferences(),
        syncState: committedState,
        exportedAt: "2026-12-26T10:00:00.000Z",
        homeDir: "/Users/alice",
      });
      expect(uninstalledExport.emittedTombstones).toEqual([
        {
          syncId: "sync_live_1",
          entityKind: "source",
          version: 1,
          deletedAt: "2026-12-26T10:00:00.000Z",
          deletedByDeviceId: "dev_mac_a",
        },
      ]);

      // On Mac B with a localPathOverride, exporting preserves global syncId and canonicalLocator
      const macBSyncState = makeSyncState({
        deviceId: "dev_mac_b",
        syncIdBySourceId: { "local-live-b": "sync_live_1" },
        sourceIdBySyncId: { sync_live_1: "local-live-b" },
        localPathOverridesBySyncId: { sync_live_1: "/Volumes/WorkSSD/relocated-skills" },
        baseSnapshot: initialExport.envelope,
      });
      const macBExport = exportPortableState({
        manifest: makeManifest({
          sources: [
            {
              id: "local-live-b",
              kind: "local",
              localMode: "live",
              syncId: "sync_live_1",
              locator: "/Volumes/WorkSSD/relocated-skills",
              canonicalLocator: "/Volumes/WorkSSD/relocated-skills",
              displayName: "Workspace Skills",
              enabled: true,
              createdAt: "2026-12-20T00:00:00.000Z",
              updatedAt: "2026-12-26T08:00:00.000Z",
            },
          ],
          bindings: {},
        }),
        lockFile: makeLock(),
        preferences: makePreferences(),
        syncState: macBSyncState,
        exportedAt: "2026-12-26T09:00:00.000Z",
        homeDir: "/Users/bob",
      });
      expect(macBExport.envelope.sources.sync_live_1?.syncId).toBe("sync_live_1");
      expect(macBExport.envelope.sources.sync_live_1?.canonicalLocator).toBe("~/Projects/skills");
    });

    test("planLocalReconcile plans additions, tombstone removals, missing live sources, and withholds baseSnapshot until confirmSyncCommit", () => {
      const priorBase = buildEnvelope({
        deviceId: "dev_mac_b",
        revision: 1,
        exportedAt: "2026-12-26T08:00:00.000Z",
        sources: {
          sync_to_delete: {
            syncId: "sync_to_delete",
            kind: "git",
            canonicalLocator: "https://github.com/acme/old",
            displayName: "Old Repo",
            enabled: true,
            updatedAt: "2026-12-26T08:00:00.000Z",
            updatedByDeviceId: "dev_mac_b",
          },
        },
      });

      const merged = buildEnvelope({
        deviceId: "dev_mac_a",
        revision: 2,
        exportedAt: "2026-12-26T09:00:00.000Z",
        sources: {
          sync_new_git: {
            syncId: "sync_new_git",
            kind: "git",
            canonicalLocator: "https://github.com/acme/new-pack",
            displayName: "New Pack",
            enabled: true,
            updatedAt: "2026-12-26T09:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
          sync_missing_live: {
            syncId: "sync_missing_live",
            kind: "local",
            localMode: "live",
            canonicalLocator: "~/Projects/absent-on-mac-b",
            displayName: "Absent Live",
            enabled: true,
            updatedAt: "2026-12-26T09:00:00.000Z",
            updatedByDeviceId: "dev_mac_a",
          },
        },
        bindings: {
          sync_new_git: {
            syncId: "sync_new_git",
            selectionMode: "selected",
            selectedRelativePaths: ["skills/hello"],
            enabledTargets: ["claude-code"],
            fieldsUpdatedAt: {
              selectionMode: "2026-12-26T09:00:00.000Z",
              selectedRelativePaths: "2026-12-26T09:00:00.000Z",
              enabledTargets: "2026-12-26T09:00:00.000Z",
            },
            updatedByDeviceId: "dev_mac_a",
          },
        },
        tombstones: {
          sync_to_delete: {
            syncId: "sync_to_delete",
            entityKind: "source",
            version: 1,
            deletedAt: "2026-12-26T09:00:00.000Z",
            deletedByDeviceId: "dev_mac_a",
          },
        },
        preferences: {
          ...createEmptyPortablePreferences({ pinnedSyncIds: "2026-12-26T09:00:00.000Z" }),
          pinnedSyncIds: ["sync_new_git"],
          agentDisplayOrder: ["claude-code", "codex"],
          agentDisplayVisibility: { "claude-code": true, codex: false },
          groupTagsBySyncId: {
            sync_new_git: [{ title: "Team", accentRawValue: "green", tagId: "team" }],
          },
          orderedTagKeys: ["team"],
          tagOrderingMode: "custom",
          homeLayout: "listMatrix",
        },
      });

      const currentSyncState = makeSyncState({
        deviceId: "dev_mac_b",
        lastSyncedRevision: 1,
        lastSyncedContentDigest: priorBase.contentDigest,
        syncIdBySourceId: { "old-repo": "sync_to_delete" },
        sourceIdBySyncId: { sync_to_delete: "old-repo" },
        baseSnapshot: priorBase,
      });

      const plan = planLocalReconcile({
        merged,
        currentManifest: makeManifest({
          sources: [
            {
              id: "old-repo",
              kind: "git",
              syncId: "sync_to_delete",
              locator: "https://github.com/acme/old",
              canonicalLocator: "https://github.com/acme/old",
              displayName: "Old Repo",
              enabled: true,
              createdAt: "2026-12-20T00:00:00.000Z",
              updatedAt: "2026-12-26T08:00:00.000Z",
            },
          ],
          bindings: {},
        }),
        currentLock: makeLock(),
        syncState: currentSyncState,
        homeDir: "/Users/bob",
        isLocalPathAvailable: () => false,
      });

      expect(plan.hasChanges).toBe(true);
      expect(plan.sourcesToAdd).toEqual([
        expect.objectContaining({
          syncId: "sync_missing_live",
          action: "missing-live",
          resolvedLocalPath: "/Users/bob/Projects/absent-on-mac-b",
        }),
        expect.objectContaining({
          syncId: "sync_new_git",
          action: "fetch",
        }),
      ]);
      expect(plan.missingLiveSources).toEqual([
        expect.objectContaining({
          syncId: "sync_missing_live",
          resolvedLocalPath: "/Users/bob/Projects/absent-on-mac-b",
          hasLocalOverride: false,
        }),
      ]);
      expect(plan.sourcesToRemove).toEqual([
        expect.objectContaining({
          sourceId: "old-repo",
          syncId: "sync_to_delete",
        }),
      ]);

      const addedGitId = plan.nextSyncState.sourceIdBySyncId.sync_new_git!;
      expect(plan.bindingsToApply).toEqual([
        expect.objectContaining({
          sourceId: addedGitId,
          syncId: "sync_new_git",
          binding: {
            sourceId: addedGitId,
            selectionMode: "selected",
            selectedLeafIds: [`${addedGitId}:skills/hello`],
            enabledTargets: ["claude-code"],
          },
        }),
      ]);
      expect(plan.preferencesPatch.pinnedSourceIds).toEqual([addedGitId]);
      expect(plan.desktopWorkspacePatch.groupTagsByGroupKey).toEqual({
        [`source:${addedGitId}`]: [{ title: "Team", accentRawValue: "green", tagId: "team" }],
      });
      expect(plan.desktopWorkspacePatch.homeLayout).toBe("listMatrix");

      // Critical safety invariant: baseSnapshot is NOT advanced before commit confirmation!
      expect(plan.nextSyncState.baseSnapshot).toEqual(priorBase);
      expect(plan.nextSyncState.lastSyncedRevision).toBe(1);

      // Caller confirms commit -> baseSnapshot advances cleanly
      const committed = confirmSyncCommit(plan.nextSyncState, plan.pendingBaseSnapshot, "2026-12-26T09:01:00.000Z");
      expect(committed.baseSnapshot).toEqual(merged);
      expect(committed.lastSyncedRevision).toBe(2);
      expect(committed.lastSyncedContentDigest).toBe(merged.contentDigest);
      expect(committed.lastSyncedAt).toBe("2026-12-26T09:01:00.000Z");
    });
  });
});

describe("virtual group and sparse binding merge", () => {
  const start = "2026-10-01T00:00:00.000Z";
  const edit = "2026-10-02T00:00:00.000Z";
  const later = "2026-10-03T00:00:00.000Z";
  const source = { id: "source", syncId: "sync", kind: "git" as const, displayName: "Skills", enabled: true,
    locator: "acme/skills", canonicalLocator: "https://github.com/acme/skills", createdAt: start, updatedAt: start };
  const manifest: ManifestFile = {
    ...makeManifest({ sources: [source] }),
    virtualGroups: Object.fromEntries(["vg_a", "vg_b", "vg_c"].map(id => [id, { id, createdAt: start, updatedAt: start, displayName: id }])),
    groupOwnershipBySourceId: { source: { defaultGroupId: "vg_a" } },
    bindings: { source: { sourceId: "source", selectionMode: "all", selectedLeafIds: [], enabledTargets: ["codex"] } },
  };
  const base = exportPortableState({ manifest, preferences: makePreferences(), lockFile: makeLock(),
    syncState: makeSyncState(), exportedAt: start }).envelope;
  function exportEdit(deviceId: string, change: (current: ManifestFile) => void, exportedAt = edit) {
    const current = structuredClone(manifest);
    change(current);
    return exportPortableState({ manifest: current, preferences: makePreferences(), lockFile: makeLock(),
      syncState: makeSyncState({ deviceId, baseSnapshot: base }), exportedAt }).envelope;
  }
  function both(local: PortableStateEnvelopeV2, remote: PortableStateEnvelopeV2) {
    const result = mergePortableStates({ base, local, remote }).envelope;
    expect(mergePortableStates({ base, remote: local, local: remote }).envelope).toEqual(result);
    return result;
  }

  test("combines independent moves, new groups, renames, defaults, sparse overrides and explicit origin", () => {
    const a = exportEdit("A", current => {
      current.groupOwnershipBySourceId!.source!.leafOwners = { "./skills/one": "vg_b", origin: null };
      current.virtualGroups!.vg_b!.displayName = "Renamed";
      current.virtualGroups!.vg_b!.updatedAt = edit;
      current.bindings.source!.enabledTargetsByLeafId = { "source:skills/one": [] };
    });
    const b = exportEdit("B", current => {
      current.virtualGroups!.vg_new = { id: "vg_new", createdAt: edit, updatedAt: edit, displayName: "New" };
      current.groupOwnershipBySourceId!.source = { defaultGroupId: "vg_c", leafOwners: { "skills/two": "vg_new" } };
      current.bindings.source!.enabledTargetsByLeafId = { "source:skills/two": ["cursor"] };
    });
    const merged = both(a, b);
    expect(merged.virtualGroups.vg_b?.displayName).toBe("Renamed");
    expect(merged.virtualGroups.vg_new?.displayName).toBe("New");
    expect(merged.groupOwnershipBySyncId.sync).toMatchObject({ defaultGroupId: "vg_c", leafOwners: {
      "skills/one": { groupId: "vg_b" }, "skills/two": { groupId: "vg_new" }, origin: { groupId: null },
    } });
    expect(merged.bindings.sync?.enabledTargetsByRelativePath).toEqual({ "skills/one": [], "skills/two": ["cursor"] });
    const cleared = structuredClone(merged);
    delete cleared.bindings.sync!.enabledTargetsByRelativePath!["skills/one"];
    cleared.bindings.sync!.enabledTargetsByRelativePathUpdatedAt!["skills/one"] = later;
    const reset = mergePortableStates({ base: merged, local: merged, remote: cleared }).envelope;
    expect(reset.bindings.sync?.enabledTargetsByRelativePath).toEqual({ "skills/two": ["cursor"] });
  });

  test("concurrent edits to one path and default use time then device ID, independent of merge order", () => {
    const move = (device: string, id: string, when: string) => exportEdit(device, current => {
      current.groupOwnershipBySourceId!.source = { defaultGroupId: id, leafOwners: { skill: id } };
      current.bindings.source!.enabledTargetsByLeafId = { "source:skill": [device] };
    }, when);
    const b = move("B", "vg_b", edit);
    for (const [when, winner, device] of [[edit, "vg_b", "B"], [later, "vg_c", "A"]] as const) {
      const merged = both(move("A", "vg_c", when), b);
      expect(merged.groupOwnershipBySyncId.sync?.defaultGroupId).toBe(winner);
      expect(merged.groupOwnershipBySyncId.sync?.leafOwners).toEqual({
        skill: { groupId: winner, updatedAt: when, updatedByDeviceId: device },
      });
      expect(merged.bindings.sync?.enabledTargetsByRelativePath).toEqual({ skill: [device] });
    }
  });

  test("dissolution wins over a stale rename, clears dangling owners and survives 90 days", () => {
    const stale = exportEdit("A", current => {
      current.virtualGroups!.vg_b!.displayName = "Old rename";
      current.groupOwnershipBySourceId!.source!.leafOwners = { skill: "vg_b" };
    });
    const dissolved = exportEdit("B", current => { delete current.virtualGroups!.vg_b; }, later);
    const merged = both(stale, dissolved);
    expect(merged.virtualGroups.vg_b).toBeUndefined();
    expect(merged.deletedVirtualGroups.vg_b?.deletedAt).toBe(later);
    expect(merged.groupOwnershipBySyncId.sync?.leafOwners?.skill?.groupId).toBeNull();
    for (const days of [90, 91]) {
      const now = new Date(Date.parse(later) + days * 86400000).toISOString();
      const next = mergePortableStates({ base: merged, local: stale, remote: merged, now }).envelope;
      expect(next.virtualGroups.vg_b).toBeUndefined();
      expect(Boolean(next.deletedVirtualGroups.vg_b)).toBe(days === 90);
    }
  });

  test("upgrades v1 on all sides and remaps ownership when fresh devices deduplicate sources", () => {
    const { virtualGroups, deletedVirtualGroups, groupOwnershipBySyncId, ...previous } = base;
    const legacy = { ...previous, schemaVersion: 1 as const };
    legacy.contentDigest = computePortableContentDigest(legacy);
    expect(mergePortableStates({ base: legacy, local: legacy, remote: legacy }).envelope.schemaVersion).toBe(2);
    const remote = structuredClone(base);
    remote.sources = { other: { ...base.sources.sync!, syncId: "other" } };
    remote.bindings = { other: { ...base.bindings.sync!, syncId: "other" } };
    remote.groupOwnershipBySyncId = { other: { leafOwners: { skill: { groupId: "vg_b", updatedAt: edit, updatedByDeviceId: "B" } } } };
    const result = mergePortableStates({ local: base, remote }).envelope;
    const [winner] = Object.keys(result.sources);
    expect(Object.keys(result.groupOwnershipBySyncId)).toEqual([winner]);
    expect(result.groupOwnershipBySyncId[winner!]!.leafOwners!.skill!.groupId).toBe("vg_b");
    expect(result.groupOwnershipBySyncId[winner!]!.defaultGroupId).toBe("vg_a");
  });
});
