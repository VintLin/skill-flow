import crypto from "node:crypto";
import os from "node:os";
import path from "node:path";
import {
  DEFAULT_TOMBSTONE_RETENTION_DAYS,
  PORTABLE_STATE_SCHEMA_VERSION,
  buildPortableSourceIdentityKey,
  canonicalizePortableJson,
  computePortableContentDigest,
  createEmptyPortablePreferences,
  isSafeSyncId,
  normalizePortableRelativePath,
  sanitizePortableLocator,
  type DesktopTagPreference,
  type LocalSyncStateFile,
  upgradePortableState,
  type PortableStateEnvelope,
  type PortableStateEnvelopeV2,
  type PortableVirtualGroupsV2,
  type PortableSyncSourceOwnershipV2,
  type PortableSyncLeafOwnerV2,
  type VirtualGroupTombstone,
  type PortableSyncAiConfigV1,
  type PortableSyncAiProviderV1,
  type PortableSyncBindingFieldsUpdatedAt,
  type PortableSyncBindingV1,
  type PortableSyncPreferencesV1,
  type PortableSyncSourceKind,
  type PortableSyncSourceV1,
  type PortableSyncTombstoneV1,
} from "@skill-flow/domain";
import type { AiConfigFile } from "@skill-flow/domain/ai";
import type {
  DeploymentTargetId,
  LockFile,
  ManifestFile,
  PreferencesFile,
  SkillRouterPreferences,
  SkillUpdateAutomationPolicy,
  SourceBinding,
  SourceManifestRecord,
  TargetStrategyOverride,
} from "@skill-flow/domain/types";
import { expandHomePath, slugify } from "@skill-flow/integration/utils/fs";
import { deriveDisplayName, deriveSourceId } from "@skill-flow/integration/utils/source-id";
import type { DesktopWorkspaceFile } from "@skill-flow/storage";

const MS_PER_DAY = 86_400_000;

export type ExportSkippedSource = {
  sourceId: string;
  reason: "external" | "collection" | "untrusted-locator" | "invalid-locator";
  detail?: string;
};

export type ExportPortableStateInput = {
  manifest: ManifestFile;
  lockFile: LockFile;
  preferences: PreferencesFile;
  desktopWorkspace?: DesktopWorkspaceFile;
  aiConfig?: AiConfigFile;
  syncState: LocalSyncStateFile;
  exportedAt?: string;
  homeDir?: string;
};

export type ExportPortableStateResult = {
  envelope: PortableStateEnvelopeV2;
  nextSyncState: LocalSyncStateFile;
  skippedSources: ExportSkippedSource[];
  emittedTombstones: PortableSyncTombstoneV1[];
};

export type MergeConflictRecord =
  | {
      kind: "field-conflict";
      entity: "source" | "binding" | "preferences";
      syncId?: string;
      field: string;
      winnerDeviceId: string;
      winnerTimestamp?: string;
    }
  | {
      kind: "delete-vs-edit-revived";
      syncId: string;
      tombstoneVersion: number;
      revivedVersion: number;
      deletedAt: string;
      revivedAt: string;
      revivedByDeviceId: string;
    }
  | {
      kind: "delete-vs-edit-deleted";
      syncId: string;
      tombstoneVersion: number;
      deletedAt: string;
      deletedByDeviceId: string;
    }
  | {
      kind: "identity-deduplicated";
      winnerSyncId: string;
      loserSyncId: string;
      identityKey: string;
    };

export type MergeBackupNotice = {
  syncId: string;
  reason: "deleted-concurrent-edit";
  tombstoneVersion: number;
  deletedAt: string;
  deletedByDeviceId: string;
  preservedSource: PortableSyncSourceV1;
  preservedBinding?: PortableSyncBindingV1;
};

export type MergePortableStatesInput = {
  base?: PortableStateEnvelope;
  local: PortableStateEnvelope;
  remote: PortableStateEnvelope;
  now?: string;
  tombstoneRetentionDays?: number;
};

export type MergePortableStatesResult = {
  envelope: PortableStateEnvelopeV2;
  conflicts: MergeConflictRecord[];
  backupNotices: MergeBackupNotice[];
  remappedSyncIds: Record<string, string>;
  prunedTombstoneSyncIds: string[];
};

export type ReconcileSourceToAdd = {
  sourceId: string;
  syncId: string;
  source: PortableSyncSourceV1;
  action: "fetch" | "attach-live" | "missing-live" | "missing-copy";
  resolvedLocalPath?: string;
};

export type ReconcileSourceToUpdate = {
  sourceId: string;
  syncId: string;
  source: PortableSyncSourceV1;
  changedFields: string[];
};

export type ReconcileSourceToRemove = {
  sourceId: string;
  syncId: string;
  tombstone: PortableSyncTombstoneV1;
};

export type ReconcileBindingToApply = {
  sourceId: string;
  syncId: string;
  binding: SourceBinding;
  unresolvedRelativePaths: string[];
};

export type ReconcileMissingLiveSource = {
  sourceId: string;
  syncId: string;
  displayName: string;
  portableLocator: string;
  resolvedLocalPath: string;
  hasLocalOverride: boolean;
};

export type ReconcilePreferencesPatch = {
  pinnedSourceIds: string[];
  agentDisplayOrder: DeploymentTargetId[];
  skillRouter?: SkillRouterPreferences;
  skillUpdateAutomation?: SkillUpdateAutomationPolicy;
  targetStrategyOverrides?: Partial<Record<DeploymentTargetId, TargetStrategyOverride>>;
};

export type ReconcileDesktopWorkspacePatch = {
  agentDisplayVisibility: Record<string, boolean>;
  groupTagsByGroupKey: Record<string, DesktopTagPreference[]>;
  orderedTagKeys: string[];
  tagOrderingMode: "legacy" | "defaultCount" | "custom";
  homeLayout?: "cards" | "listMatrix";
  homeGroupingMode?: "source" | "author";
};

export type PlanLocalReconcileInput = {
  merged: PortableStateEnvelopeV2;
  currentManifest: ManifestFile;
  currentLock: LockFile;
  currentPreferences?: PreferencesFile;
  currentDesktopWorkspace?: DesktopWorkspaceFile;
  currentAiConfig?: AiConfigFile;
  syncState: LocalSyncStateFile;
  homeDir?: string;
  /** Optional predicate or set of existing local paths for live-source availability planning. */
  isLocalPathAvailable?: (localPath: string) => boolean;
  /**
   * When false (default), nextSyncState preserves the prior baseSnapshot so callers advance
   * baseSnapshot ONLY after local authority commit & remote confirmation via confirmSyncCommit().
   */
  commitConfirmed?: boolean;
  committedAt?: string;
};

export type LocalReconcilePlan = {
  sourcesToAdd: ReconcileSourceToAdd[];
  sourcesToUpdate: ReconcileSourceToUpdate[];
  sourcesToRemove: ReconcileSourceToRemove[];
  bindingsToApply: ReconcileBindingToApply[];
  virtualGroups: NonNullable<ManifestFile["virtualGroups"]>;
  groupOwnershipBySourceId: NonNullable<ManifestFile["groupOwnershipBySourceId"]>;
  preferencesPatch: ReconcilePreferencesPatch;
  desktopWorkspacePatch: ReconcileDesktopWorkspacePatch;
  aiConfigPatch?: PortableSyncAiConfigV1;
  missingLiveSources: ReconcileMissingLiveSource[];
  nextSyncState: LocalSyncStateFile;
  pendingBaseSnapshot: PortableStateEnvelopeV2;
  hasChanges: boolean;
};

/**
 * Advances `baseSnapshot` and sync watermark fields ONLY after the caller has committed
 * the local authority transaction and confirmed remote persistence.
 */
export function confirmSyncCommit(
  syncState: LocalSyncStateFile,
  merged: PortableStateEnvelope,
  committedAt = merged.exportedAt,
): LocalSyncStateFile {
  return {
    ...syncState,
    lastSyncedRevision: merged.revision,
    lastSyncedContentDigest: merged.contentDigest,
    lastSyncedAt: committedAt,
    baseSnapshot: merged,
  };
}

/**
 * Pure deterministic export of strictly allowlisted portable intent from local state.
 */
export function exportPortableState(
  input: ExportPortableStateInput,
): ExportPortableStateResult {
  const exportedAt = input.exportedAt ?? new Date().toISOString();
  const homeDir = input.homeDir ?? process.env.HOME ?? os.homedir();
  const baseSnapshot = input.syncState.baseSnapshot && upgradePortableState(input.syncState.baseSnapshot);
  // Reuse clocks across failed writes and retries. Only the confirmed base is used for three-way merge.
  const pending = input.syncState.pendingBaseSnapshot;
  const lastExport = pending?.schemaVersion === 2 ? pending : baseSnapshot;

  const syncIdBySourceId: Record<string, string> = { ...input.syncState.syncIdBySourceId };
  const sourceIdBySyncId: Record<string, string> = { ...input.syncState.sourceIdBySyncId };
  const claimedSyncIds = new Set<string>();

  const skippedSources: ExportSkippedSource[] = [];
  const sources: Record<string, PortableSyncSourceV1> = {};
  const bindings: Record<string, PortableSyncBindingV1> = {};

  const manifestSourcesById = new Map<string, SourceManifestRecord>();
  for (const source of input.manifest.sources) {
    manifestSourcesById.set(source.id, source);
  }

  // Index base sources by canonical identity so existing base syncIds are reused when mappings are absent.
  const baseSyncIdByIdentity = new Map<string, string>();
  if (baseSnapshot) {
    for (const syncId of Object.keys(baseSnapshot.sources).sort()) {
      const baseSource = baseSnapshot.sources[syncId];
      if (baseSource) {
        const key = buildPortableSourceIdentityKey(baseSource);
        if (!baseSyncIdByIdentity.has(key)) {
          baseSyncIdByIdentity.set(key, syncId);
        }
      }
    }
  }

  // Index leaf relative paths by (sourceId, leafId) for portable binding translation.
  const leafRelPathBySource = new Map<string, Map<string, string>>();
  for (const leaf of input.lockFile.leafInventory) {
    let map = leafRelPathBySource.get(leaf.sourceId);
    if (!map) {
      map = new Map<string, string>();
      leafRelPathBySource.set(leaf.sourceId, map);
    }
    map.set(leaf.id, normalizePortableRelativePath(leaf.relativePath));
  }

  const sortedManifestSources = [...input.manifest.sources].sort((left, right) =>
    left.id.localeCompare(right.id),
  );

  for (const manifestSource of sortedManifestSources) {
    if (manifestSource.ownership === "external" || input.lockFile.sources[manifestSource.id]?.ownership === "external") {
      skippedSources.push({ sourceId: manifestSource.id, reason: "external" });
      continue;
    }
    if (manifestSource.kind === "collection") {
      skippedSources.push({ sourceId: manifestSource.id, reason: "collection" });
      continue;
    }

    const kind: PortableSyncSourceKind = manifestSource.kind;
    const lockSource = input.lockFile.sources[manifestSource.id];

    // Check existing mapping first so localPathOverrides can preserve the global canonicalLocator.
    const preMappedSyncId = selectExistingSyncId(
      manifestSource,
      syncIdBySourceId,
      claimedSyncIds,
    );
    const hasLocalOverride = Boolean(
      kind === "local"
      && preMappedSyncId
      && input.syncState.localPathOverridesBySyncId[preMappedSyncId],
    );
    const baseSourceForPreMapped = preMappedSyncId
      ? baseSnapshot?.sources[preMappedSyncId]
      : undefined;

    const rawLocatorCandidate =
      hasLocalOverride && baseSourceForPreMapped?.canonicalLocator
        ? baseSourceForPreMapped.canonicalLocator
        : (manifestSource.canonicalLocator || manifestSource.locator);

    const sanitized = sanitizePortableLocator(kind, rawLocatorCandidate, { homeDir });
    if (!sanitized.ok) {
      skippedSources.push({
        sourceId: manifestSource.id,
        reason: sanitized.code === "UNTRUSTED_PROTOCOL" ? "untrusted-locator" : "invalid-locator",
        detail: sanitized.reason,
      });
      continue;
    }

    const requestedPath = normalizeOptionalRelativePath(manifestSource.requestedPath);
    const originBranch = normalizeOptionalNonEmptyString(lockSource?.originBranch);
    const pinnedVersion = extractPinnedVersion(kind, manifestSource, lockSource, sanitized.extractedVersion);
    const localMode = kind === "local"
      ? (manifestSource.localMode ?? lockSource?.localMode ?? "copy")
      : undefined;

    const identityKey = buildPortableSourceIdentityKey({
      kind,
      canonicalLocator: sanitized.canonicalLocator,
      ...(requestedPath !== undefined ? { requestedPath } : {}),
      ...(originBranch !== undefined ? { originBranch } : {}),
    });

    const syncId = resolveOrAssignSyncId({
      manifestSource,
      identityKey,
      deviceId: input.syncState.deviceId,
      preMappedSyncId,
      baseSyncIdByIdentity,
      claimedSyncIds,
    });
    claimedSyncIds.add(syncId);

    // Keep bidirectional mapping consistent.
    const previousSourceId = sourceIdBySyncId[syncId];
    if (previousSourceId && previousSourceId !== manifestSource.id) {
      delete syncIdBySourceId[previousSourceId];
    }
    syncIdBySourceId[manifestSource.id] = syncId;
    sourceIdBySyncId[syncId] = manifestSource.id;

    const baseSource = baseSnapshot?.sources[syncId];
    const candidateSourceContent = {
      syncId,
      kind,
      ...(localMode !== undefined ? { localMode } : {}),
      canonicalLocator: sanitized.canonicalLocator,
      // Older installations may have persisted the raw URL or just its query-bearing basename.
      displayName: /:\/\/|[?#]|[^\s/:]+:[^\s/]*@/.test(manifestSource.displayName)
        ? deriveDisplayName(sanitized.canonicalLocator)
        : manifestSource.displayName,
      enabled: manifestSource.enabled,
      ...(requestedPath !== undefined ? { requestedPath } : {}),
      ...(originBranch !== undefined ? { originBranch } : {}),
      ...(pinnedVersion !== undefined ? { pinnedVersion } : {}),
    };

    const sourceUnchangedFromBase = Boolean(
      baseSource && portableSourceContentEquals(baseSource, candidateSourceContent),
    );
    const portableSource: PortableSyncSourceV1 = {
      ...candidateSourceContent,
      updatedAt: sourceUnchangedFromBase
        ? baseSource!.updatedAt
        : (manifestSource.updatedAt || exportedAt),
      updatedByDeviceId: sourceUnchangedFromBase
        ? baseSource!.updatedByDeviceId
        : input.syncState.deviceId,
    };
    sources[syncId] = portableSource;

    const manifestBinding = input.manifest.bindings[manifestSource.id];
    const leafMap = leafRelPathBySource.get(manifestSource.id);
    const baseBinding = lastExport?.bindings[syncId] ?? baseSnapshot?.bindings[syncId];
    const defaultFieldTimestamp = baseBinding
      ? exportedAt
      : (manifestSource.updatedAt || exportedAt);

    bindings[syncId] = buildPortableBinding({
      syncId,
      sourceId: manifestSource.id,
      manifestBinding,
      leafMap,
      baseBinding,
      changeTimestamp: defaultFieldTimestamp,
      deviceId: input.syncState.deviceId,
    });
  }

  // Emit explicit tombstones ONLY for sources that existed in baseSnapshot.sources
  // and are completely absent from current manifest.sources (NOT merely missing on disk!).
  const tombstones: Record<string, PortableSyncTombstoneV1> = {};
  const emittedTombstones: PortableSyncTombstoneV1[] = [];

  if (baseSnapshot) {
    // Carry forward existing tombstones for sources that remain deleted.
    for (const syncId of Object.keys(baseSnapshot.tombstones).sort()) {
      const existingTombstone = baseSnapshot.tombstones[syncId];
      if (existingTombstone && !sources[syncId]) {
        tombstones[syncId] = existingTombstone;
      }
    }

    for (const syncId of Object.keys(baseSnapshot.sources).sort()) {
      if (sources[syncId]) {
        continue;
      }
      const mappedSourceId = sourceIdBySyncId[syncId];
      const stillInManifest = Boolean(
        (mappedSourceId && manifestSourcesById.has(mappedSourceId))
        || input.manifest.sources.some((source) => source.syncId === syncId),
      );
      // Critical invariant: missing availability or skipped/external source must NEVER emit a tombstone.
      if (stillInManifest) {
        continue;
      }

      const previousTombstone = baseSnapshot.tombstones[syncId];
      const tombstone: PortableSyncTombstoneV1 = {
        syncId,
        entityKind: "source",
        version: (previousTombstone?.version ?? 0) + 1,
        deletedAt: exportedAt,
        deletedByDeviceId: input.syncState.deviceId,
      };
      tombstones[syncId] = tombstone;
      emittedTombstones.push(tombstone);
    }
  }

  const groups = exportGroups(input.manifest, lastExport, sourceIdBySyncId, sources, exportedAt, input.syncState.deviceId);
  const preferences = buildPortablePreferences({
    preferences: input.preferences,
    desktopWorkspace: input.desktopWorkspace,
    aiConfig: input.aiConfig,
    syncIdBySourceId: { ...syncIdBySourceId, ...Object.fromEntries(Object.keys(groups.virtualGroups).map(id => [id, id])) },
    activeSyncIds: new Set([...Object.keys(sources), ...Object.keys(groups.virtualGroups)]),
    basePreferences: baseSnapshot?.preferences,
    exportedAt,
  });

  const sortedSources = sortRecord(sources);
  const sortedBindings = sortRecord(bindings);
  const sortedTombstones = sortRecord(tombstones);

  const contentDigest = computePortableContentDigest({
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    ...groups,
    sources: sortedSources,
    bindings: sortedBindings,
    tombstones: sortedTombstones,
    preferences,
  });

  const revision =
    input.syncState.lastSyncedContentDigest === contentDigest
      ? input.syncState.lastSyncedRevision
      : input.syncState.lastSyncedRevision + 1;

  const envelope: PortableStateEnvelopeV2 = {
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    ...groups,
    deviceId: input.syncState.deviceId,
    revision,
    exportedAt,
    contentDigest,
    sources: sortedSources,
    bindings: sortedBindings,
    tombstones: sortedTombstones,
    preferences,
  };

  const nextSyncState: LocalSyncStateFile = {
    ...input.syncState,
    syncIdBySourceId: sortRecord(syncIdBySourceId),
    sourceIdBySyncId: sortRecord(sourceIdBySyncId),
  };

  return {
    envelope,
    nextSyncState,
    skippedSources,
    emittedTombstones,
  };
}

/**
 * Pure, deterministic, commutative 3-way merge of PortableStateEnvelopeV2.
 *
 * Guarantees:
 * - First-time sync (`base === undefined`) performs a safe union merge and deduplicates
 *   identical canonical sources across fresh Macs into one deterministic winner syncId.
 * - Ongoing sync (`base !== undefined`) NEVER treats missing entities without tombstones
 *   as deletions, merges bindings & preferences at field granularity, and applies
 *   strict delete-vs-edit rules (updatedAt > deletedAt revives; otherwise delete wins
 *   with a backup notice for concurrent edits).
 * - Strictly commutative: merge(base, A, B).envelope deep-equals merge(base, B, A).envelope.
 */
export function mergePortableStates(
  input: MergePortableStatesInput,
): MergePortableStatesResult {
  const base = input.base && upgradePortableState(input.base);
  const local = upgradePortableState(input.local);
  const remote = upgradePortableState(input.remote);
  const tombstoneRetentionDays = input.tombstoneRetentionDays ?? DEFAULT_TOMBSTONE_RETENTION_DAYS;

  const conflicts: MergeConflictRecord[] = [];
  const backupNotices: MergeBackupNotice[] = [];
  const remappedSyncIds: Record<string, string> = {};
  const prunedTombstoneSyncIds: string[] = [];

  // Pre-pass: canonical identity deduplication for sources not present in base
  // (covers both first-time sync when base === undefined and concurrent fresh adds on two Macs).
  const deduped = deduplicateCanonicalSources(base, local, remote, remappedSyncIds, conflicts);
  const normLocal = deduped.local;
  const normRemote = deduped.remote;

  const mergedExportedAt = maxIsoTimestamp(normLocal.exportedAt, normRemote.exportedAt)
    ?? normLocal.exportedAt;
  const referenceNow = input.now ?? mergedExportedAt;
  const mergedDeviceId = pickCanonicalEnvelopeDeviceId(normLocal, normRemote);

  const mergedSources: Record<string, PortableSyncSourceV1> = {};
  const mergedBindings: Record<string, PortableSyncBindingV1> = {};
  const mergedTombstones: Record<string, PortableSyncTombstoneV1> = {};
  const deletedSyncIds = new Set<string>();

  const allSyncIds = new Set<string>([
    ...Object.keys(base?.sources ?? {}),
    ...Object.keys(normLocal.sources),
    ...Object.keys(normRemote.sources),
    ...Object.keys(base?.tombstones ?? {}),
    ...Object.keys(normLocal.tombstones),
    ...Object.keys(normRemote.tombstones),
  ]);

  for (const syncId of [...allSyncIds].sort()) {
    const baseSource = base?.sources[syncId];
    const localSource = normLocal.sources[syncId];
    const remoteSource = normRemote.sources[syncId];

    const baseBinding = base?.bindings[syncId];
    const localBinding = normLocal.bindings[syncId];
    const remoteBinding = normRemote.bindings[syncId];

    const activeTombstone = pickLatestTombstone(
      normLocal.tombstones[syncId],
      normRemote.tombstones[syncId],
    );

    if (activeTombstone) {
      // Evaluate delete-vs-edit / revival rule against surviving side(s).
      const localModAt = localSource ? getEntityLastModifiedAt(localSource, localBinding) : undefined;
      const remoteModAt = remoteSource ? getEntityLastModifiedAt(remoteSource, remoteBinding) : undefined;

      const localRevives = Boolean(
        localSource
        && localModAt !== undefined
        && compareIsoTimestamps(localModAt, activeTombstone.deletedAt) > 0,
      );
      const remoteRevives = Boolean(
        remoteSource
        && remoteModAt !== undefined
        && compareIsoTimestamps(remoteModAt, activeTombstone.deletedAt) > 0,
      );

      if (localRevives || remoteRevives) {
        const revivingLocalSource = localRevives ? localSource : undefined;
        const revivingRemoteSource = remoteRevives ? remoteSource : undefined;
        const revivingLocalBinding = localRevives ? localBinding : undefined;
        const revivingRemoteBinding = remoteRevives ? remoteBinding : undefined;

        const mergedSource = mergeSourceRecord(
          syncId,
          baseSource,
          revivingLocalSource,
          revivingRemoteSource,
          conflicts,
        );
        if (mergedSource) {
          mergedSources[syncId] = mergedSource;
          const mergedBinding = mergeBindingRecord(
            syncId,
            baseBinding,
            revivingLocalBinding,
            revivingRemoteBinding,
            conflicts,
          );
          if (mergedBinding) {
            mergedBindings[syncId] = mergedBinding;
          }
          const revivedAt = getEntityLastModifiedAt(mergedSource, mergedBinding);
          conflicts.push({
            kind: "delete-vs-edit-revived",
            syncId,
            tombstoneVersion: activeTombstone.version,
            revivedVersion: activeTombstone.version + 1,
            deletedAt: activeTombstone.deletedAt,
            revivedAt,
            revivedByDeviceId: mergedSource.updatedByDeviceId,
          });
        }
        // Revived entity supersedes the older tombstone so all peers converge to live state.
        continue;
      }

      // Delete wins: remove source & binding, retain tombstone (subject to GC), and
      // emit a backup notice if the non-deleting side had a concurrent edit.
      deletedSyncIds.add(syncId);
      const survivingEditedCandidate = pickConcurrentEditedCandidateForBackup(
        baseSource,
        baseBinding,
        localSource,
        localBinding,
        remoteSource,
        remoteBinding,
      );
      if (survivingEditedCandidate) {
        backupNotices.push({
          syncId,
          reason: "deleted-concurrent-edit",
          tombstoneVersion: activeTombstone.version,
          deletedAt: activeTombstone.deletedAt,
          deletedByDeviceId: activeTombstone.deletedByDeviceId,
          preservedSource: survivingEditedCandidate.source,
          ...(survivingEditedCandidate.binding
            ? { preservedBinding: survivingEditedCandidate.binding }
            : {}),
        });
        conflicts.push({
          kind: "delete-vs-edit-deleted",
          syncId,
          tombstoneVersion: activeTombstone.version,
          deletedAt: activeTombstone.deletedAt,
          deletedByDeviceId: activeTombstone.deletedByDeviceId,
        });
      }

      if (isTombstoneExpired(activeTombstone, referenceNow, tombstoneRetentionDays)) {
        prunedTombstoneSyncIds.push(syncId);
      } else {
        mergedTombstones[syncId] = activeTombstone;
      }
      continue;
    }

    // No active tombstone: missing on one side is NEVER treated as deletion!
    if (!localSource && !remoteSource) {
      // Absent on both sides without tombstone (e.g. pruned tombstone from base) — nothing to restore.
      continue;
    }

    const mergedSource = mergeSourceRecord(
      syncId,
      baseSource,
      localSource,
      remoteSource,
      conflicts,
    );
    if (mergedSource) {
      mergedSources[syncId] = mergedSource;
      const mergedBinding = mergeBindingRecord(
        syncId,
        baseBinding,
        localBinding,
        remoteBinding,
        conflicts,
      );
      if (mergedBinding) {
        mergedBindings[syncId] = mergedBinding;
      }
    }
  }

  const groups = mergeGroups(base, normLocal, normRemote, mergedSources, referenceNow,
    tombstoneRetentionDays, deletedSyncIds, prunedTombstoneSyncIds);
  const mergedPreferences = mergePreferences(
    base?.preferences,
    normLocal.preferences,
    normLocal.deviceId,
    normRemote.preferences,
    normRemote.deviceId,
    deletedSyncIds,
    conflicts,
  );

  const sortedSources = sortRecord(mergedSources);
  const sortedBindings = sortRecord(mergedBindings);
  const sortedTombstones = sortRecord(mergedTombstones);

  const contentDigest = computePortableContentDigest({
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    ...groups,
    sources: sortedSources,
    bindings: sortedBindings,
    tombstones: sortedTombstones,
    preferences: mergedPreferences,
  });

  const maxInputRevision = Math.max(base?.revision ?? 0, normLocal.revision, normRemote.revision);
  const matchesEitherInput =
    contentDigest === normLocal.contentDigest || contentDigest === normRemote.contentDigest;
  const revision = matchesEitherInput ? maxInputRevision : maxInputRevision + 1;

  const envelope: PortableStateEnvelopeV2 = {
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    ...groups,
    deviceId: mergedDeviceId,
    revision,
    exportedAt: mergedExportedAt,
    contentDigest,
    sources: sortedSources,
    bindings: sortedBindings,
    tombstones: sortedTombstones,
    preferences: mergedPreferences,
  };

  return {
    envelope,
    conflicts,
    backupNotices,
    remappedSyncIds: sortRecord(remappedSyncIds),
    prunedTombstoneSyncIds: prunedTombstoneSyncIds.sort(),
  };
}

/**
 * Produces a deterministic local reconciliation plan without mutating disk or advancing
 * `baseSnapshot` until the caller confirms commit.
 */
export function planLocalReconcile(
  input: PlanLocalReconcileInput,
): LocalReconcilePlan {
  const { merged, currentManifest, currentLock, syncState } = input;
  const homeDir = input.homeDir ?? process.env.HOME ?? os.homedir();

  const manifestById = new Map<string, SourceManifestRecord>(
    currentManifest.sources.map((source) => [source.id, source]),
  );
  const manifestBySyncId = new Map<string, SourceManifestRecord>();
  for (const source of currentManifest.sources) {
    if (source.syncId && isSafeSyncId(source.syncId)) {
      manifestBySyncId.set(source.syncId, source);
    }
  }

  // Build identity lookup for unmapped existing local managed sources.
  const unmappedManifestByIdentity = new Map<string, SourceManifestRecord>();
  for (const source of [...currentManifest.sources].sort((a, b) => a.id.localeCompare(b.id))) {
    if (source.ownership === "external" || source.kind === "collection") {
      continue;
    }
    const sanitized = sanitizePortableLocator(source.kind, source.canonicalLocator || source.locator, {
      homeDir,
    });
    if (!sanitized.ok) {
      continue;
    }
    const lockSource = currentLock.sources[source.id];
    const requestedPath = normalizeOptionalRelativePath(source.requestedPath);
    const originBranch = normalizeOptionalNonEmptyString(lockSource?.originBranch);
    const key = buildPortableSourceIdentityKey({
      kind: source.kind,
      canonicalLocator: sanitized.canonicalLocator,
      ...(requestedPath !== undefined ? { requestedPath } : {}),
      ...(originBranch !== undefined ? { originBranch } : {}),
    });
    if (!unmappedManifestByIdentity.has(key)) {
      unmappedManifestByIdentity.set(key, source);
    }
  }

  const nextSyncIdBySourceId: Record<string, string> = { ...syncState.syncIdBySourceId };
  const nextSourceIdBySyncId: Record<string, string> = { ...syncState.sourceIdBySyncId };
  const reservedSourceIds = new Set<string>(currentManifest.sources.map((source) => source.id));

  const sourcesToAdd: ReconcileSourceToAdd[] = [];
  const sourcesToUpdate: ReconcileSourceToUpdate[] = [];
  const sourcesToRemove: ReconcileSourceToRemove[] = [];
  const bindingsToApply: ReconcileBindingToApply[] = [];
  const missingLiveSources: ReconcileMissingLiveSource[] = [];

  // 1. Plan additions & updates for all active sources in merged.sources
  for (const syncId of Object.keys(merged.sources).sort()) {
    const portableSource = merged.sources[syncId]!;
    const mappedSourceId = nextSourceIdBySyncId[syncId];
    let existingSource: SourceManifestRecord | undefined =
      (mappedSourceId ? manifestById.get(mappedSourceId) : undefined)
      ?? manifestBySyncId.get(syncId);

    if (!existingSource) {
      const identityKey = buildPortableSourceIdentityKey(portableSource);
      const identityMatch = unmappedManifestByIdentity.get(identityKey);
      if (identityMatch && !nextSyncIdBySourceId[identityMatch.id]) {
        existingSource = identityMatch;
      }
    }

    const overridePath = syncState.localPathOverridesBySyncId[syncId];
    const resolvedLocalPath = portableSource.kind === "local"
      ? resolvePortableLocalPath(portableSource.canonicalLocator, overridePath, homeDir)
      : undefined;

    if (!existingSource) {
      const newSourceId = allocateLocalSourceId(portableSource, reservedSourceIds);
      reservedSourceIds.add(newSourceId);
      setBidirectionalMapping(nextSyncIdBySourceId, nextSourceIdBySyncId, newSourceId, syncId);

      let action: ReconcileSourceToAdd["action"];
      if (portableSource.kind === "local") {
        if ((portableSource.localMode ?? "copy") === "live") {
          const isAvailable = input.isLocalPathAvailable
            ? input.isLocalPathAvailable(resolvedLocalPath!)
            : true;
          action = isAvailable ? "attach-live" : "missing-live";
          if (!isAvailable) {
            missingLiveSources.push({
              sourceId: newSourceId,
              syncId,
              displayName: portableSource.displayName,
              portableLocator: portableSource.canonicalLocator,
              resolvedLocalPath: resolvedLocalPath!,
              hasLocalOverride: Boolean(overridePath),
            });
          }
        } else {
          action = "missing-copy";
        }
      } else {
        action = "fetch";
      }

      sourcesToAdd.push({
        sourceId: newSourceId,
        syncId,
        source: portableSource,
        action,
        ...(resolvedLocalPath !== undefined ? { resolvedLocalPath } : {}),
      });
      continue;
    }

    // Ensure bidirectional mapping reflects the resolved existing source.
    setBidirectionalMapping(nextSyncIdBySourceId, nextSourceIdBySyncId, existingSource.id, syncId);

    const existingLock = currentLock.sources[existingSource.id];
    if (portableSource.kind === "local" && (portableSource.localMode ?? "copy") === "live") {
      const isMissing =
        existingLock?.availability === "missing"
        || (input.isLocalPathAvailable !== undefined
          && resolvedLocalPath !== undefined
          && !input.isLocalPathAvailable(resolvedLocalPath));
      if (isMissing && resolvedLocalPath !== undefined) {
        missingLiveSources.push({
          sourceId: existingSource.id,
          syncId,
          displayName: portableSource.displayName,
          portableLocator: portableSource.canonicalLocator,
          resolvedLocalPath,
          hasLocalOverride: Boolean(overridePath),
        });
      }
    }

    const changedFields = diffManifestSource(existingSource, existingLock, portableSource, Boolean(overridePath));
    if (changedFields.length > 0) {
      sourcesToUpdate.push({
        sourceId: existingSource.id,
        syncId,
        source: portableSource,
        changedFields,
      });
    }
  }

  // 2. Plan removals ONLY from explicit tombstones (never from simple absence!).
  for (const syncId of Object.keys(merged.tombstones).sort()) {
    if (merged.sources[syncId]) {
      continue;
    }
    const tombstone = merged.tombstones[syncId]!;
    const mappedSourceId = nextSourceIdBySyncId[syncId] ?? manifestBySyncId.get(syncId)?.id;
    if (!mappedSourceId) {
      continue;
    }
    const existingSource = manifestById.get(mappedSourceId);
    if (!existingSource) {
      delete nextSourceIdBySyncId[syncId];
      delete nextSyncIdBySourceId[mappedSourceId];
      continue;
    }
    if (existingSource.ownership === "external" || existingSource.kind === "collection") {
      continue;
    }
    sourcesToRemove.push({
      sourceId: existingSource.id,
      syncId,
      tombstone,
    });
    delete nextSourceIdBySyncId[syncId];
    delete nextSyncIdBySourceId[existingSource.id];
  }

  // 3. Plan bindings to apply (converting portable relative paths back to local leafIds)
  const leafIdBySourceAndRelPath = new Map<string, Map<string, string>>();
  for (const leaf of currentLock.leafInventory) {
    let map = leafIdBySourceAndRelPath.get(leaf.sourceId);
    if (!map) {
      map = new Map<string, string>();
      leafIdBySourceAndRelPath.set(leaf.sourceId, map);
    }
    map.set(normalizePortableRelativePath(leaf.relativePath), leaf.id);
  }

  for (const syncId of Object.keys(merged.bindings).sort()) {
    if (!merged.sources[syncId]) {
      continue;
    }
    const portableBinding = merged.bindings[syncId]!;
    const targetSourceId = nextSourceIdBySyncId[syncId];
    if (!targetSourceId) {
      continue;
    }

    const relToLeafId = leafIdBySourceAndRelPath.get(targetSourceId);
    const unresolvedRelativePaths: string[] = [];
    const selectedLeafIds = sortedUnique(
      portableBinding.selectedRelativePaths.map((rawRelPath) => {
        const relPath = normalizePortableRelativePath(rawRelPath);
        const existingLeafId = relToLeafId?.get(relPath);
        if (!existingLeafId) {
          unresolvedRelativePaths.push(relPath);
          return `${targetSourceId}:${relPath}`;
        }
        return existingLeafId;
      }),
    );

    const directLeafIdsByTarget = convertDirectRelativePathsToLeafIds(
      targetSourceId,
      portableBinding.directRelativePathsByTarget,
      relToLeafId,
    );

    const enabledTargetsByLeafId: Record<string, DeploymentTargetId[]> = {};
    for (const [key, targets] of Object.entries(portableBinding.enabledTargetsByRelativePath ?? {})) {
      const leafId = relToLeafId?.get(key);
      if (!leafId) unresolvedRelativePaths.push(key);
      enabledTargetsByLeafId[leafId ?? targetSourceId + ":" + key] = sortedUnique(targets);
    }
    const desiredBinding: SourceBinding = {
      ...(Object.keys(enabledTargetsByLeafId).length ? { enabledTargetsByLeafId } : {}),
      sourceId: targetSourceId,
      selectionMode: portableBinding.selectionMode,
      selectedLeafIds,
      enabledTargets: sortedUnique(portableBinding.enabledTargets),
      ...(directLeafIdsByTarget ? { directLeafIdsByTarget } : {}),
    };

    const currentBinding = currentManifest.bindings[targetSourceId];
    if (!currentBinding || !bindingsEqual(currentBinding, desiredBinding)) {
      bindingsToApply.push({
        sourceId: targetSourceId,
        syncId,
        binding: desiredBinding,
        unresolvedRelativePaths: sortedUnique(unresolvedRelativePaths),
      });
    }
  }

  const virtualGroups: LocalReconcilePlan["virtualGroups"] = {};
  for (const { id, displayName, createdAt, updatedAt } of Object.values(merged.virtualGroups)) {
    virtualGroups[id] = { id, displayName, createdAt, updatedAt };
  }
  const groupOwnershipBySourceId = { ...currentManifest.groupOwnershipBySourceId };
  for (const { sourceId } of sourcesToRemove) delete groupOwnershipBySourceId[sourceId];
  for (const syncId of Object.keys(merged.sources)) {
    const id = nextSourceIdBySyncId[syncId]!;
    delete groupOwnershipBySourceId[id];
    const rule = merged.groupOwnershipBySyncId[syncId];
    if (!rule) continue;
    const leafOwners = Object.fromEntries(Object.entries(rule.leafOwners ?? {}).map(([key, owner]) => [key, owner.groupId]));
    if (rule.defaultGroupId || Object.keys(leafOwners).length) groupOwnershipBySourceId[id] = {
      ...(rule.defaultGroupId ? { defaultGroupId: rule.defaultGroupId } : {}),
      ...(Object.keys(leafOwners).length ? { leafOwners } : {}),
    };
  }

  // 4. Plan allowlisted Preferences & DesktopWorkspace patches
  const pinnedSourceIds = uniquePreserveOrder(
    merged.preferences.pinnedSyncIds
      .map((syncId) => virtualGroups[syncId] ? syncId : nextSourceIdBySyncId[syncId])
      .filter((sourceId): sourceId is string => Boolean(sourceId)),
  );

  const skillUpdateAutomation = merged.preferences.skillUpdateAutomation
    ? {
        ...merged.preferences.skillUpdateAutomation,
        ...(input.currentPreferences?.skillUpdateAutomation?.lastScheduledCheckAt !== undefined
          ? { lastScheduledCheckAt: input.currentPreferences.skillUpdateAutomation.lastScheduledCheckAt }
          : {}),
      }
    : undefined;

  const preferencesPatch: ReconcilePreferencesPatch = {
    pinnedSourceIds,
    agentDisplayOrder: uniquePreserveOrder(merged.preferences.agentDisplayOrder),
    ...(merged.preferences.skillRouter !== undefined
      ? { skillRouter: cloneSkillRouter(merged.preferences.skillRouter) }
      : {}),
    ...(skillUpdateAutomation !== undefined ? { skillUpdateAutomation } : {}),
    ...(merged.preferences.targetStrategyOverrides !== undefined
      ? { targetStrategyOverrides: cloneTargetStrategyOverrides(merged.preferences.targetStrategyOverrides) }
      : {}),
  };

  const groupTagsByGroupKey: Record<string, DesktopTagPreference[]> = {};
  for (const syncId of Object.keys(merged.preferences.groupTagsBySyncId).sort()) {
    const sourceId = virtualGroups[syncId] ? syncId : nextSourceIdBySyncId[syncId];
    const tags = merged.preferences.groupTagsBySyncId[syncId];
    if (sourceId && tags && tags.length > 0) {
      groupTagsByGroupKey[`source:${sourceId}`] = tags.map(cloneTagPreference);
    }
  }

  const desktopWorkspacePatch: ReconcileDesktopWorkspacePatch = {
    agentDisplayVisibility: sortRecord(merged.preferences.agentDisplayVisibility),
    groupTagsByGroupKey: sortRecord(groupTagsByGroupKey),
    orderedTagKeys: [...merged.preferences.orderedTagKeys],
    tagOrderingMode: merged.preferences.tagOrderingMode,
    ...(merged.preferences.homeLayout !== undefined
      ? { homeLayout: merged.preferences.homeLayout }
      : {}),
    ...(merged.preferences.homeGroupingMode !== undefined
      ? { homeGroupingMode: merged.preferences.homeGroupingMode }
      : {}),
  };

  const aiConfigPatch = merged.preferences.aiConfig
    ? clonePortableAiConfig(merged.preferences.aiConfig)
    : undefined;

  const baseNextSyncState: LocalSyncStateFile = {
    ...syncState,
    syncIdBySourceId: sortRecord(nextSyncIdBySourceId),
    sourceIdBySyncId: sortRecord(nextSourceIdBySyncId),
  };

  const nextSyncState = input.commitConfirmed
    ? confirmSyncCommit(baseNextSyncState, merged, input.committedAt ?? merged.exportedAt)
    : baseNextSyncState;

  const preferencesChanged = hasPreferencesPatchDiff(input.currentPreferences, preferencesPatch);
  const workspaceChanged = hasDesktopWorkspacePatchDiff(
    input.currentDesktopWorkspace,
    desktopWorkspacePatch,
  );
  const aiConfigChanged = hasAiConfigPatchDiff(input.currentAiConfig, aiConfigPatch);

  const hasChanges =
    sourcesToAdd.length > 0
    || sourcesToUpdate.length > 0
    || sourcesToRemove.length > 0
    || bindingsToApply.length > 0
    || !canonicalEquals(currentManifest.virtualGroups ?? {}, virtualGroups)
    || !canonicalEquals(currentManifest.groupOwnershipBySourceId ?? {}, groupOwnershipBySourceId)
    || preferencesChanged
    || workspaceChanged
    || aiConfigChanged;

  return {
    sourcesToAdd,
    sourcesToUpdate,
    sourcesToRemove,
    bindingsToApply,
    virtualGroups,
    groupOwnershipBySourceId,
    preferencesPatch,
    desktopWorkspacePatch,
    ...(aiConfigPatch !== undefined ? { aiConfigPatch } : {}),
    missingLiveSources,
    nextSyncState,
    pendingBaseSnapshot: merged,
    hasChanges,
  };
}

export class PortableSyncService {
  exportState(input: ExportPortableStateInput): ExportPortableStateResult {
    return exportPortableState(input);
  }

  mergeStates(input: MergePortableStatesInput): MergePortableStatesResult {
    return mergePortableStates(input);
  }

  planReconcile(input: PlanLocalReconcileInput): LocalReconcilePlan {
    return planLocalReconcile(input);
  }

  confirmCommit(
    syncState: LocalSyncStateFile,
    merged: PortableStateEnvelope,
    committedAt?: string,
  ): LocalSyncStateFile {
    return confirmSyncCommit(syncState, merged, committedAt);
  }
}

// ---------------------------------------------------------------------------
// Internal helpers: export
// ---------------------------------------------------------------------------

function selectExistingSyncId(
  manifestSource: SourceManifestRecord,
  syncIdBySourceId: Record<string, string>,
  claimedSyncIds: Set<string>,
): string | undefined {
  const mapped = syncIdBySourceId[manifestSource.id];
  if (mapped && isSafeSyncId(mapped) && !claimedSyncIds.has(mapped)) {
    return mapped;
  }
  if (
    manifestSource.syncId
    && isSafeSyncId(manifestSource.syncId)
    && !claimedSyncIds.has(manifestSource.syncId)
  ) {
    return manifestSource.syncId;
  }
  return undefined;
}

function resolveOrAssignSyncId(params: {
  manifestSource: SourceManifestRecord;
  identityKey: string;
  deviceId: string;
  preMappedSyncId?: string | undefined;
  baseSyncIdByIdentity: Map<string, string>;
  claimedSyncIds: Set<string>;
}): string {
  if (params.preMappedSyncId && !params.claimedSyncIds.has(params.preMappedSyncId)) {
    return params.preMappedSyncId;
  }

  const baseMatched = params.baseSyncIdByIdentity.get(params.identityKey);
  if (baseMatched && !params.claimedSyncIds.has(baseMatched)) {
    return baseMatched;
  }

  let attempt = 0;
  while (true) {
    const seed = attempt === 0
      ? `${params.deviceId}\u0000${params.manifestSource.id}\u0000${params.identityKey}`
      : `${params.deviceId}\u0000${params.manifestSource.id}\u0000${params.identityKey}\u0000${attempt}`;
    const candidate = `sync_${crypto.createHash("sha256").update(seed, "utf8").digest("hex").slice(0, 16)}`;
    if (!params.claimedSyncIds.has(candidate)) {
      return candidate;
    }
    attempt += 1;
  }
}

function extractPinnedVersion(
  kind: PortableSyncSourceKind,
  manifestSource: SourceManifestRecord,
  lockSource: LockFile["sources"][string] | undefined,
  extractedVersion: string | undefined,
): string | undefined {
  if (kind !== "clawhub") {
    return undefined;
  }
  if (lockSource?.versionMode === "pinned" && lockSource.resolvedVersion?.trim()) {
    return lockSource.resolvedVersion.trim();
  }
  if (extractedVersion?.trim()) {
    return extractedVersion.trim();
  }
  const atMatch = manifestSource.locator.trim().match(/^clawhub:[^@\s]+@([^\s@]+)$/);
  return atMatch?.[1]?.trim();
}

function portableSourceContentEquals(
  left: PortableSyncSourceV1,
  right: Omit<PortableSyncSourceV1, "updatedAt" | "updatedByDeviceId">,
): boolean {
  return (
    left.syncId === right.syncId
    && left.kind === right.kind
    && left.localMode === right.localMode
    && left.canonicalLocator === right.canonicalLocator
    && left.displayName === right.displayName
    && left.enabled === right.enabled
    && left.requestedPath === right.requestedPath
    && left.originBranch === right.originBranch
    && left.pinnedVersion === right.pinnedVersion
  );
}

function exportGroups(
  manifest: ManifestFile, previousExport: PortableStateEnvelopeV2 | undefined, sourceIds: Record<string, string>,
  sources: PortableStateEnvelopeV2["sources"], now: string, deviceId: string,
): PortableVirtualGroupsV2 {
  const virtualGroups: PortableVirtualGroupsV2["virtualGroups"] = {};
  const deletedVirtualGroups = { ...previousExport?.deletedVirtualGroups };
  const groupOwnershipBySyncId: PortableVirtualGroupsV2["groupOwnershipBySyncId"] = {};
  for (const [id, { displayName, createdAt, updatedAt }] of Object.entries(manifest.virtualGroups ?? {})) {
    if (deletedVirtualGroups[id]) continue;
    const old = previousExport?.virtualGroups[id];
    virtualGroups[id] = { id, displayName, createdAt, updatedAt,
      updatedByDeviceId: old?.displayName === displayName && old.updatedAt === updatedAt ? old.updatedByDeviceId : deviceId };
  }
  for (const id of Object.keys(previousExport?.virtualGroups ?? {})) {
    if (!virtualGroups[id]) deletedVirtualGroups[id] = {
      syncId: id, entityKind: "virtual-group", version: 1, deletedAt: now, deletedByDeviceId: deviceId,
    };
  }
  for (const syncId of Object.keys(sources)) {
    const rule = manifest.groupOwnershipBySourceId?.[sourceIds[syncId]!];
    const old = previousExport?.groupOwnershipBySyncId[syncId];
    const next: PortableSyncSourceOwnershipV2 = {};
    const target = rule?.defaultGroupId ?? null;
    if (target || old?.defaultGroupId !== undefined) {
      const unchanged = old?.defaultGroupId === target;
      next.defaultGroupId = target;
      next.defaultGroupUpdatedAt = unchanged ? old.defaultGroupUpdatedAt ?? now : now;
      next.defaultGroupUpdatedByDeviceId = unchanged ? old.defaultGroupUpdatedByDeviceId ?? deviceId : deviceId;
    }
    for (const [raw, groupId] of Object.entries(rule?.leafOwners ?? {})) {
      const key = normalizePortableRelativePath(raw);
      const previous = old?.leafOwners?.[key];
      (next.leafOwners ??= {})[key] = previous?.groupId === groupId ? previous
        : { groupId, updatedAt: now, updatedByDeviceId: deviceId };
    }
    if (Object.keys(next).length) groupOwnershipBySyncId[syncId] = next;
  }
  return { virtualGroups, deletedVirtualGroups, groupOwnershipBySyncId };
}

function mergeGroups(
  base: PortableStateEnvelopeV2 | undefined, local: PortableStateEnvelopeV2, remote: PortableStateEnvelopeV2,
  sources: PortableStateEnvelopeV2["sources"], now: string, retention: number, deleted: Set<string>, pruned: string[],
): PortableVirtualGroupsV2 {
  const virtualGroups: PortableVirtualGroupsV2["virtualGroups"] = {};
  const deletedVirtualGroups: PortableVirtualGroupsV2["deletedVirtualGroups"] = {};
  const groupOwnershipBySyncId: PortableVirtualGroupsV2["groupOwnershipBySyncId"] = {};
  const ids = sortedUnique([local, remote, base].flatMap(state => state
    ? [...Object.keys(state.virtualGroups), ...Object.keys(state.deletedVirtualGroups)] : []));
  for (const id of ids) {
    const tomb = pickLatestTombstone(base?.deletedVirtualGroups[id],
      pickLatestTombstone(local.deletedVirtualGroups[id], remote.deletedVirtualGroups[id]));
    // Group IDs are never reused. A stale rename cannot recreate a dissolved group.
    if (tomb) {
      deleted.add(id);
      if (isTombstoneExpired(tomb, now, retention)) pruned.push(id);
      else deletedVirtualGroups[id] = tomb;
      continue;
    }
    const left = local.virtualGroups[id];
    const right = remote.virtualGroups[id];
    if (!left || !right) {
      const surviving = left ?? right;
      if (surviving) virtualGroups[id] = surviving;
      continue;
    }
    const candidate = (group: typeof left) => ({
      value: { displayName: group.displayName, createdAt: group.createdAt },
      timestamp: group.updatedAt, deviceId: group.updatedByDeviceId,
    });
    const old = base?.virtualGroups[id];
    const result = resolveThreeWayValue(!!old, old && candidate(old).value, candidate(left), candidate(right));
    virtualGroups[id] = { id, ...result.value, updatedAt: result.winnerTimestamp!, updatedByDeviceId: result.winnerDeviceId };
  }
  for (const id of Object.keys(sources)) {
    const old = base?.groupOwnershipBySyncId[id];
    const left = local.groupOwnershipBySyncId[id];
    const right = remote.groupOwnershipBySyncId[id];
    const rule: PortableSyncSourceOwnershipV2 = {};
    const resolve = (key?: string): PortableSyncLeafOwnerV2 | undefined => {
      const candidate = (state: PortableStateEnvelopeV2, entry: PortableSyncSourceOwnershipV2 | undefined) => {
        const owner = key ? entry?.leafOwners?.[key] : undefined;
        return {
          value: key ? owner?.groupId : entry?.defaultGroupId,
          timestamp: (key ? owner?.updatedAt : entry?.defaultGroupUpdatedAt) ?? state.exportedAt,
          deviceId: (key ? owner?.updatedByDeviceId : entry?.defaultGroupUpdatedByDeviceId) ?? state.deviceId,
        };
      };
      const before = key ? old?.leafOwners?.[key]?.groupId : old?.defaultGroupId;
      const a = candidate(local, left);
      const b = candidate(remote, right);
      // Absence of the entire source on a peer is not an edit to its membership.
      const result = resolveThreeWayValue(before !== undefined, before,
        local.sources[id] ? a : b, remote.sources[id] ? b : a);
      if (result.value === undefined) return undefined;
      const groupId = result.value;
      const missing = groupId !== null && !virtualGroups[groupId];
      const tomb = missing ? deletedVirtualGroups[groupId] : undefined;
      return { groupId: missing ? null : result.value,
        updatedAt: maxIsoTimestamp(tomb?.deletedAt, result.winnerTimestamp)!,
        updatedByDeviceId: tomb && compareIsoTimestamps(tomb.deletedAt, result.winnerTimestamp) >= 0
          ? tomb.deletedByDeviceId : result.winnerDeviceId };
    };
    const fallback = resolve();
    if (fallback) {
      rule.defaultGroupId = fallback.groupId;
      rule.defaultGroupUpdatedAt = fallback.updatedAt;
      rule.defaultGroupUpdatedByDeviceId = fallback.updatedByDeviceId;
    }
    for (const key of sortedUnique([...Object.keys(left?.leafOwners ?? {}), ...Object.keys(right?.leafOwners ?? {})])) {
      const owner = resolve(key);
      if (owner) (rule.leafOwners ??= {})[key] = owner;
    }
    if (Object.keys(rule).length) groupOwnershipBySyncId[id] = rule;
  }
  return { virtualGroups, deletedVirtualGroups, groupOwnershipBySyncId };
}

function buildPortableBinding(params: {
  syncId: string;
  sourceId: string;
  manifestBinding: SourceBinding | undefined;
  leafMap: Map<string, string> | undefined;
  baseBinding: PortableSyncBindingV1 | undefined;
  changeTimestamp: string;
  deviceId: string;
}): PortableSyncBindingV1 {
  const { syncId, sourceId, manifestBinding, leafMap, baseBinding, changeTimestamp, deviceId } = params;

  const selectionMode: "all" | "selected" = manifestBinding?.selectionMode ?? "selected";
  const selectedRelativePaths = sortedUnique(
    (manifestBinding?.selectedLeafIds ?? []).map((leafId) =>
      leafIdToRelativePath(sourceId, leafId, leafMap),
    ),
  );
  const enabledTargets = sortedUnique(manifestBinding?.enabledTargets ?? []);
  const directRelativePathsByTarget = convertDirectLeafIdsToRelativePaths(
    sourceId,
    manifestBinding?.directLeafIdsByTarget,
    leafMap,
  );

  const fieldsUpdatedAt: PortableSyncBindingFieldsUpdatedAt = {};
  let anyChanged = !baseBinding;
  const enabledTargetsByRelativePath: Record<string, DeploymentTargetId[]> = {};
  const enabledTargetsByRelativePathUpdatedAt = { ...baseBinding?.enabledTargetsByRelativePathUpdatedAt };
  for (const [leafId, targets] of Object.entries(manifestBinding?.enabledTargetsByLeafId ?? {})) {
    // Missing checkouts retain the source:path form. Never export opaque machine-local IDs.
    if (!leafMap?.has(leafId) && !leafId.startsWith(sourceId + ":")) continue;
    const key = leafIdToRelativePath(sourceId, leafId, leafMap);
    enabledTargetsByRelativePath[key] = sortedUnique(targets);
  }
  for (const key of new Set([...Object.keys(enabledTargetsByRelativePath),
    ...Object.keys(baseBinding?.enabledTargetsByRelativePath ?? {})])) {
    if (!canonicalEquals(enabledTargetsByRelativePath[key], baseBinding?.enabledTargetsByRelativePath?.[key])) {
      // Retain a clock for removal, distinct from an explicit [] override.
      enabledTargetsByRelativePathUpdatedAt[key] = changeTimestamp;
      anyChanged = true;
    }
  }

  const selectionModeUnchanged = baseBinding !== undefined && baseBinding.selectionMode === selectionMode;
  fieldsUpdatedAt.selectionMode = selectionModeUnchanged
    ? (baseBinding.fieldsUpdatedAt.selectionMode ?? changeTimestamp)
    : changeTimestamp;
  if (!selectionModeUnchanged) anyChanged = true;

  const selectedPathsUnchanged =
    baseBinding !== undefined
    && canonicalEquals(baseBinding.selectedRelativePaths, selectedRelativePaths);
  fieldsUpdatedAt.selectedRelativePaths = selectedPathsUnchanged
    ? (baseBinding.fieldsUpdatedAt.selectedRelativePaths ?? changeTimestamp)
    : changeTimestamp;
  if (!selectedPathsUnchanged) anyChanged = true;

  const enabledTargetsUnchanged =
    baseBinding !== undefined
    && canonicalEquals(baseBinding.enabledTargets, enabledTargets);
  fieldsUpdatedAt.enabledTargets = enabledTargetsUnchanged
    ? (baseBinding.fieldsUpdatedAt.enabledTargets ?? changeTimestamp)
    : changeTimestamp;
  if (!enabledTargetsUnchanged) anyChanged = true;

  const directUnchanged =
    baseBinding !== undefined
    && canonicalEquals(baseBinding.directRelativePathsByTarget, directRelativePathsByTarget);
  if (directRelativePathsByTarget !== undefined || baseBinding?.directRelativePathsByTarget !== undefined) {
    fieldsUpdatedAt.directRelativePathsByTarget = directUnchanged
      ? (baseBinding?.fieldsUpdatedAt.directRelativePathsByTarget ?? changeTimestamp)
      : changeTimestamp;
    if (!directUnchanged) anyChanged = true;
  }

  return {
    syncId,
    selectionMode,
    selectedRelativePaths,
    enabledTargets,
    ...(directRelativePathsByTarget !== undefined ? { directRelativePathsByTarget } : {}),
    fieldsUpdatedAt,
    ...(Object.keys(enabledTargetsByRelativePath).length ? { enabledTargetsByRelativePath } : {}),
    ...(Object.keys(enabledTargetsByRelativePathUpdatedAt).length ? { enabledTargetsByRelativePathUpdatedAt } : {}),
    updatedByDeviceId: anyChanged ? deviceId : baseBinding!.updatedByDeviceId,
  };
}

function leafIdToRelativePath(
  sourceId: string,
  leafId: string,
  leafMap: Map<string, string> | undefined,
): string {
  const fromInventory = leafMap?.get(leafId);
  if (fromInventory !== undefined) {
    return normalizePortableRelativePath(fromInventory);
  }
  const prefix = `${sourceId}:`;
  if (leafId.startsWith(prefix)) {
    return normalizePortableRelativePath(leafId.slice(prefix.length));
  }
  return normalizePortableRelativePath(leafId);
}

function convertDirectLeafIdsToRelativePaths(
  sourceId: string,
  directLeafIdsByTarget: Partial<Record<DeploymentTargetId, string[]>> | undefined,
  leafMap: Map<string, string> | undefined,
): Partial<Record<DeploymentTargetId, string[]>> | undefined {
  if (!directLeafIdsByTarget) {
    return undefined;
  }
  const result: Partial<Record<DeploymentTargetId, string[]>> = {};
  let hasEntries = false;
  for (const target of Object.keys(directLeafIdsByTarget).sort() as DeploymentTargetId[]) {
    const leafIds = directLeafIdsByTarget[target];
    if (!leafIds || leafIds.length === 0) {
      continue;
    }
    result[target] = sortedUnique(
      leafIds.map((leafId) => leafIdToRelativePath(sourceId, leafId, leafMap)),
    );
    hasEntries = true;
  }
  return hasEntries ? result : undefined;
}

function buildPortablePreferences(params: {
  preferences: PreferencesFile;
  desktopWorkspace: DesktopWorkspaceFile | undefined;
  aiConfig?: AiConfigFile | undefined;
  syncIdBySourceId: Record<string, string>;
  activeSyncIds: Set<string>;
  basePreferences: PortableSyncPreferencesV1 | undefined;
  exportedAt: string;
}): PortableSyncPreferencesV1 {
  const {
    preferences,
    desktopWorkspace,
    aiConfig,
    syncIdBySourceId,
    activeSyncIds,
    basePreferences,
    exportedAt,
  } = params;

  const pinnedSyncIds = uniquePreserveOrder(
    preferences.pinnedSourceIds
      .map((sourceId) => syncIdBySourceId[sourceId])
      .filter((syncId): syncId is string => Boolean(syncId && activeSyncIds.has(syncId))),
  );

  const agentDisplayOrder = uniquePreserveOrder(preferences.agentDisplayOrder);

  const agentDisplayVisibility: Record<string, boolean> = {};
  if (desktopWorkspace) {
    for (const targetId of Object.keys(desktopWorkspace.agentDisplayVisibility).sort()) {
      const visible = desktopWorkspace.agentDisplayVisibility[targetId];
      if (typeof visible === "boolean") {
        agentDisplayVisibility[targetId] = visible;
      }
    }
  }

  const groupTagsBySyncId: Record<string, DesktopTagPreference[]> = {};
  if (desktopWorkspace) {
    for (const groupKey of Object.keys(desktopWorkspace.groupTags.tagsByGroupKey).sort()) {
      const tags = desktopWorkspace.groupTags.tagsByGroupKey[groupKey];
      if (!tags || tags.length === 0) {
        continue;
      }
      const sourceId = groupKey.startsWith("source:") ? groupKey.slice("source:".length) : groupKey;
      const syncId = syncIdBySourceId[sourceId];
      if (!syncId || !activeSyncIds.has(syncId)) {
        continue;
      }
      groupTagsBySyncId[syncId] = tags.map(cloneTagPreference);
    }
  }

  const orderedTagKeys = [...(desktopWorkspace?.groupTags.orderedTagKeys ?? [])];
  const tagOrderingMode = desktopWorkspace?.groupTags.orderingMode ?? "defaultCount";
  const homeLayout = desktopWorkspace?.viewPreferences?.homeLayout;
  const homeGroupingMode = desktopWorkspace?.viewPreferences?.homeGroupingMode;
  const portableAiConfig = projectPortableAiConfig(aiConfig, basePreferences?.aiConfig);
  const skillRouter = preferences.skillRouter ? cloneSkillRouter(preferences.skillRouter) : undefined;
  const skillUpdateAutomation = preferences.skillUpdateAutomation
    ? clonePortableUpdateAutomation(preferences.skillUpdateAutomation)
    : undefined;
  const targetStrategyOverrides = preferences.targetStrategyOverrides
    ? cloneTargetStrategyOverrides(preferences.targetStrategyOverrides)
    : undefined;

  const fieldsUpdatedAt: Record<string, string> = {};
  const setTimestamp = (key: string, currentVal: unknown, baseVal: unknown): void => {
    if (basePreferences && canonicalEquals(currentVal, baseVal)) {
      const prior = basePreferences.fieldsUpdatedAt[key];
      if (prior) {
        fieldsUpdatedAt[key] = prior;
        return;
      }
    }
    fieldsUpdatedAt[key] = exportedAt;
  };

  setTimestamp("pinnedSyncIds", pinnedSyncIds, basePreferences?.pinnedSyncIds);
  setTimestamp("agentDisplayOrder", agentDisplayOrder, basePreferences?.agentDisplayOrder);
  setTimestamp("agentDisplayVisibility", agentDisplayVisibility, basePreferences?.agentDisplayVisibility);
  for (const targetId of new Set([
    ...Object.keys(agentDisplayVisibility),
    ...Object.keys(basePreferences?.agentDisplayVisibility ?? {}),
  ])) {
    setTimestamp(
      `agentDisplayVisibility:${targetId}`,
      agentDisplayVisibility[targetId],
      basePreferences?.agentDisplayVisibility[targetId],
    );
  }
  setTimestamp("groupTagsBySyncId", groupTagsBySyncId, basePreferences?.groupTagsBySyncId);
  for (const syncId of new Set([
    ...Object.keys(groupTagsBySyncId),
    ...Object.keys(basePreferences?.groupTagsBySyncId ?? {}),
  ])) {
    setTimestamp(
      `groupTagsBySyncId:${syncId}`,
      groupTagsBySyncId[syncId],
      basePreferences?.groupTagsBySyncId[syncId],
    );
  }
  setTimestamp("orderedTagKeys", orderedTagKeys, basePreferences?.orderedTagKeys);
  setTimestamp("tagOrderingMode", tagOrderingMode, basePreferences?.tagOrderingMode);
  if (homeLayout !== undefined || basePreferences?.homeLayout !== undefined) {
    setTimestamp("homeLayout", homeLayout, basePreferences?.homeLayout);
  }
  if (homeGroupingMode !== undefined || basePreferences?.homeGroupingMode !== undefined) {
    setTimestamp("homeGroupingMode", homeGroupingMode, basePreferences?.homeGroupingMode);
  }
  if (portableAiConfig !== undefined || basePreferences?.aiConfig !== undefined) {
    setTimestamp("aiConfig", portableAiConfig, basePreferences?.aiConfig);
  }
  if (skillRouter !== undefined || basePreferences?.skillRouter !== undefined) {
    setTimestamp("skillRouter", skillRouter, basePreferences?.skillRouter);
  }
  if (skillUpdateAutomation !== undefined || basePreferences?.skillUpdateAutomation !== undefined) {
    setTimestamp("skillUpdateAutomation", skillUpdateAutomation, basePreferences?.skillUpdateAutomation);
  }
  if (targetStrategyOverrides !== undefined || basePreferences?.targetStrategyOverrides !== undefined) {
    setTimestamp(
      "targetStrategyOverrides",
      targetStrategyOverrides,
      basePreferences?.targetStrategyOverrides,
    );
    for (const targetId of new Set([
      ...Object.keys(targetStrategyOverrides ?? {}),
      ...Object.keys(basePreferences?.targetStrategyOverrides ?? {}),
    ])) {
      setTimestamp(
        `targetStrategyOverrides:${targetId}`,
        targetStrategyOverrides?.[targetId],
        basePreferences?.targetStrategyOverrides?.[targetId],
      );
    }
  }

  return {
    pinnedSyncIds,
    agentDisplayOrder,
    agentDisplayVisibility: sortRecord(agentDisplayVisibility),
    groupTagsBySyncId: sortRecord(groupTagsBySyncId),
    orderedTagKeys,
    tagOrderingMode,
    ...(homeLayout !== undefined ? { homeLayout } : {}),
    ...(homeGroupingMode !== undefined ? { homeGroupingMode } : {}),
    ...(portableAiConfig !== undefined ? { aiConfig: portableAiConfig } : {}),
    ...(skillRouter !== undefined ? { skillRouter } : {}),
    ...(skillUpdateAutomation !== undefined ? { skillUpdateAutomation } : {}),
    ...(targetStrategyOverrides !== undefined ? { targetStrategyOverrides } : {}),
    fieldsUpdatedAt: sortRecord(fieldsUpdatedAt),
  };
}

// ---------------------------------------------------------------------------
// Internal helpers: 3-way merge & first-time canonical identity dedupe
// ---------------------------------------------------------------------------

function deduplicateCanonicalSources(
  base: PortableStateEnvelopeV2 | undefined,
  local: PortableStateEnvelopeV2,
  remote: PortableStateEnvelopeV2,
  remappedSyncIds: Record<string, string>,
  conflicts: MergeConflictRecord[],
): { local: PortableStateEnvelopeV2; remote: PortableStateEnvelopeV2 } {
  const localByIdentity = new Map<string, PortableSyncSourceV1>();
  for (const syncId of Object.keys(local.sources).sort()) {
    const source = local.sources[syncId]!;
    if (base?.sources[syncId]) {
      continue;
    }
    const key = buildPortableSourceIdentityKey(source);
    if (!localByIdentity.has(key)) {
      localByIdentity.set(key, source);
    }
  }

  const remoteByIdentity = new Map<string, PortableSyncSourceV1>();
  for (const syncId of Object.keys(remote.sources).sort()) {
    const source = remote.sources[syncId]!;
    if (base?.sources[syncId]) {
      continue;
    }
    const key = buildPortableSourceIdentityKey(source);
    if (!remoteByIdentity.has(key)) {
      remoteByIdentity.set(key, source);
    }
  }

  const localRemap = new Map<string, string>();
  const remoteRemap = new Map<string, string>();

  const sharedKeys = [...localByIdentity.keys()]
    .filter((key) => remoteByIdentity.has(key))
    .sort();

  for (const key of sharedKeys) {
    const localSource = localByIdentity.get(key)!;
    const remoteSource = remoteByIdentity.get(key)!;
    if (localSource.syncId === remoteSource.syncId) {
      continue;
    }

    const winnerSide = pickCanonicalDedupeWinner(
      localSource,
      local.bindings[localSource.syncId],
      remoteSource,
      remote.bindings[remoteSource.syncId],
    );

    if (winnerSide === "local") {
      remoteRemap.set(remoteSource.syncId, localSource.syncId);
      remappedSyncIds[remoteSource.syncId] = localSource.syncId;
      conflicts.push({
        kind: "identity-deduplicated",
        winnerSyncId: localSource.syncId,
        loserSyncId: remoteSource.syncId,
        identityKey: key,
      });
    } else {
      localRemap.set(localSource.syncId, remoteSource.syncId);
      remappedSyncIds[localSource.syncId] = remoteSource.syncId;
      conflicts.push({
        kind: "identity-deduplicated",
        winnerSyncId: remoteSource.syncId,
        loserSyncId: localSource.syncId,
        identityKey: key,
      });
    }
  }

  return {
    local: localRemap.size > 0 ? remapEnvelopeSyncIds(local, localRemap) : local,
    remote: remoteRemap.size > 0 ? remapEnvelopeSyncIds(remote, remoteRemap) : remote,
  };
}

function bindingActivityRank(binding: PortableSyncBindingV1 | undefined): number {
  if (!binding) return 0;
  if (binding.enabledTargets.length > 0) return 2;
  if (binding.selectionMode === "all" || binding.selectedRelativePaths.length > 0) return 1;
  return 0;
}

/**
 * Strictly symmetric winner selector for deduplicating two sources with identical canonical
 * identity across fresh Macs:
 * 1. Active binding wins over empty binding.
 * 2. Newer source.updatedAt wins when both active or both empty.
 * 3. Lexicographically smaller syncId tie-breaks deterministically.
 */
function pickCanonicalDedupeWinner(
  leftSource: PortableSyncSourceV1,
  leftBinding: PortableSyncBindingV1 | undefined,
  rightSource: PortableSyncSourceV1,
  rightBinding: PortableSyncBindingV1 | undefined,
): "local" | "remote" {
  const leftRank = bindingActivityRank(leftBinding);
  const rightRank = bindingActivityRank(rightBinding);
  if (leftRank !== rightRank) {
    return leftRank > rightRank ? "local" : "remote";
  }

  const tsDiff = compareIsoTimestamps(leftSource.updatedAt, rightSource.updatedAt);
  if (tsDiff !== 0) {
    return tsDiff > 0 ? "local" : "remote";
  }

  return leftSource.syncId.localeCompare(rightSource.syncId) <= 0 ? "local" : "remote";
}

function remapEnvelopeSyncIds(
  envelope: PortableStateEnvelopeV2,
  remap: Map<string, string>,
): PortableStateEnvelopeV2 {
  const mapId = (id: string): string => remap.get(id) ?? id;

  const sources: Record<string, PortableSyncSourceV1> = {};
  for (const [syncId, source] of Object.entries(envelope.sources)) {
    const nextId = mapId(syncId);
    sources[nextId] = { ...source, syncId: nextId };
  }

  const bindings: Record<string, PortableSyncBindingV1> = {};
  for (const [syncId, binding] of Object.entries(envelope.bindings)) {
    const nextId = mapId(syncId);
    bindings[nextId] = { ...binding, syncId: nextId };
  }

  const tombstones: Record<string, PortableSyncTombstoneV1> = {};
  for (const [syncId, tombstone] of Object.entries(envelope.tombstones)) {
    const nextId = mapId(syncId);
    tombstones[nextId] = { ...tombstone, syncId: nextId };
  }

  const groupTagsBySyncId: Record<string, DesktopTagPreference[]> = {};
  for (const [syncId, tags] of Object.entries(envelope.preferences.groupTagsBySyncId)) {
    const nextId = mapId(syncId);
    groupTagsBySyncId[nextId] = tags.map(cloneTagPreference);
  }

  const fieldsUpdatedAt: Record<string, string> = {};
  for (const [key, value] of Object.entries(envelope.preferences.fieldsUpdatedAt)) {
    if (key.startsWith("groupTagsBySyncId:")) {
      const oldId = key.slice("groupTagsBySyncId:".length);
      fieldsUpdatedAt[`groupTagsBySyncId:${mapId(oldId)}`] = value;
    } else {
      fieldsUpdatedAt[key] = value;
    }
  }

  return {
    ...envelope,
    groupOwnershipBySyncId: Object.fromEntries(Object.entries(envelope.groupOwnershipBySyncId)
      .map(([id, rule]) => [mapId(id), rule])),
    sources,
    bindings,
    tombstones,
    preferences: {
      ...envelope.preferences,
      pinnedSyncIds: uniquePreserveOrder(envelope.preferences.pinnedSyncIds.map(mapId)),
      groupTagsBySyncId,
      fieldsUpdatedAt,
    },
  };
}

function mergeSourceRecord(
  syncId: string,
  base: PortableSyncSourceV1 | undefined,
  local: PortableSyncSourceV1 | undefined,
  remote: PortableSyncSourceV1 | undefined,
  conflicts: MergeConflictRecord[],
): PortableSyncSourceV1 | undefined {
  if (!local && !remote) return undefined;
  if (local && !remote) return { ...local };
  if (!local && remote) return { ...remote };

  const localSide = local!;
  const remoteSide = remote!;

  const pickField = <T>(
    field: string,
    baseVal: T | undefined,
    localVal: T,
    remoteVal: T,
  ): T => {
    const resolution = resolveThreeWayValue(
      base !== undefined,
      baseVal,
      { value: localVal, timestamp: localSide.updatedAt, deviceId: localSide.updatedByDeviceId },
      { value: remoteVal, timestamp: remoteSide.updatedAt, deviceId: remoteSide.updatedByDeviceId },
    );
    if (resolution.conflicted) {
      conflicts.push({
        kind: "field-conflict",
        entity: "source",
        syncId,
        field,
        winnerDeviceId: resolution.winnerDeviceId,
        ...(resolution.winnerTimestamp !== undefined
          ? { winnerTimestamp: resolution.winnerTimestamp }
          : {}),
      });
    }
    return resolution.value;
  };

  const kind = pickField("kind", base?.kind, localSide.kind, remoteSide.kind);
  const localMode = kind === "local"
    ? pickField("localMode", base?.localMode, localSide.localMode, remoteSide.localMode)
    : undefined;
  const canonicalLocator = pickField(
    "canonicalLocator",
    base?.canonicalLocator,
    localSide.canonicalLocator,
    remoteSide.canonicalLocator,
  );
  const displayName = pickField(
    "displayName",
    base?.displayName,
    localSide.displayName,
    remoteSide.displayName,
  );
  const enabled = pickField("enabled", base?.enabled, localSide.enabled, remoteSide.enabled);
  const requestedPath = pickField(
    "requestedPath",
    base?.requestedPath,
    localSide.requestedPath,
    remoteSide.requestedPath,
  );
  const originBranch = pickField(
    "originBranch",
    base?.originBranch,
    localSide.originBranch,
    remoteSide.originBranch,
  );
  const pinnedVersion = pickField(
    "pinnedVersion",
    base?.pinnedVersion,
    localSide.pinnedVersion,
    remoteSide.pinnedVersion,
  );

  const winnerMeta = pickNewerMeta(
    { timestamp: localSide.updatedAt, deviceId: localSide.updatedByDeviceId },
    { timestamp: remoteSide.updatedAt, deviceId: remoteSide.updatedByDeviceId },
  );

  return {
    syncId,
    kind,
    ...(localMode !== undefined ? { localMode } : {}),
    canonicalLocator,
    displayName,
    enabled,
    ...(requestedPath !== undefined ? { requestedPath } : {}),
    ...(originBranch !== undefined ? { originBranch } : {}),
    ...(pinnedVersion !== undefined ? { pinnedVersion } : {}),
    updatedAt: winnerMeta.timestamp ?? localSide.updatedAt,
    updatedByDeviceId: winnerMeta.deviceId,
  };
}

function mergeTargetOverrides(
  base: PortableSyncBindingV1 | undefined, left: PortableSyncBindingV1, right: PortableSyncBindingV1,
) {
  const values: Record<string, DeploymentTargetId[]> = {};
  const clocks: Record<string, string> = {};
  const paths = sortedUnique([left, right, base].flatMap(binding => [
    ...Object.keys(binding?.enabledTargetsByRelativePath ?? {}),
    ...Object.keys(binding?.enabledTargetsByRelativePathUpdatedAt ?? {}),
  ]));
  for (const key of paths) {
    const candidate = (binding: PortableSyncBindingV1) => ({
      value: binding.enabledTargetsByRelativePath?.[key],
      timestamp: binding.enabledTargetsByRelativePathUpdatedAt?.[key],
      deviceId: binding.updatedByDeviceId,
    });
    const previous = base?.enabledTargetsByRelativePath?.[key];
    const result = resolveThreeWayValue(!!base, previous, candidate(left), candidate(right));
    if (result.value !== undefined) values[key] = sortedUnique(result.value);
    if (result.winnerTimestamp) clocks[key] = result.winnerTimestamp;
  }
  return {
    ...(Object.keys(values).length ? { enabledTargetsByRelativePath: values } : {}),
    ...(Object.keys(clocks).length ? { enabledTargetsByRelativePathUpdatedAt: clocks } : {}),
  };
}

function mergeBindingRecord(
  syncId: string,
  base: PortableSyncBindingV1 | undefined,
  local: PortableSyncBindingV1 | undefined,
  remote: PortableSyncBindingV1 | undefined,
  conflicts: MergeConflictRecord[],
): PortableSyncBindingV1 | undefined {
  if (!local && !remote) return undefined;
  if (local && !remote) return normalizeBinding(local);
  if (!local && remote) return normalizeBinding(remote);

  const localBinding = normalizeBinding(local!);
  const remoteBinding = normalizeBinding(remote!);

  const overrides = mergeTargetOverrides(base, localBinding, remoteBinding);
  // On first-time sync (no base), preserve an active binding over an empty binding.
  if (!base) {
    const localRank = bindingActivityRank(localBinding);
    const remoteRank = bindingActivityRank(remoteBinding);
    if (localRank > 0 && remoteRank === 0) {
      return { ...localBinding, ...overrides };
    }
    if (remoteRank > 0 && localRank === 0) {
      return { ...remoteBinding, ...overrides };
    }
  }

  const fieldsUpdatedAt: PortableSyncBindingFieldsUpdatedAt = {};

  const mergeBindingField = <T>(
    field: keyof PortableSyncBindingFieldsUpdatedAt,
    baseVal: T | undefined,
    localVal: T,
    remoteVal: T,
  ): T => {
    const resolution = resolveThreeWayValue(
      base !== undefined,
      baseVal,
      {
        value: localVal,
        timestamp: localBinding.fieldsUpdatedAt[field],
        deviceId: localBinding.updatedByDeviceId,
      },
      {
        value: remoteVal,
        timestamp: remoteBinding.fieldsUpdatedAt[field],
        deviceId: remoteBinding.updatedByDeviceId,
      },
    );
    if (resolution.winnerTimestamp !== undefined) {
      fieldsUpdatedAt[field] = resolution.winnerTimestamp;
    }
    if (resolution.conflicted) {
      conflicts.push({
        kind: "field-conflict",
        entity: "binding",
        syncId,
        field,
        winnerDeviceId: resolution.winnerDeviceId,
        ...(resolution.winnerTimestamp !== undefined
          ? { winnerTimestamp: resolution.winnerTimestamp }
          : {}),
      });
    }
    return resolution.value;
  };

  const selectionMode = mergeBindingField(
    "selectionMode",
    base?.selectionMode,
    localBinding.selectionMode,
    remoteBinding.selectionMode,
  );
  const selectedRelativePaths = sortedUnique(
    mergeBindingField(
      "selectedRelativePaths",
      base?.selectedRelativePaths,
      localBinding.selectedRelativePaths,
      remoteBinding.selectedRelativePaths,
    ),
  );
  const enabledTargets = sortedUnique(
    mergeBindingField(
      "enabledTargets",
      base?.enabledTargets,
      localBinding.enabledTargets,
      remoteBinding.enabledTargets,
    ),
  );
  const directRelativePathsByTarget = mergeBindingField(
    "directRelativePathsByTarget",
    base?.directRelativePathsByTarget,
    localBinding.directRelativePathsByTarget,
    remoteBinding.directRelativePathsByTarget,
  );

  const latestLocalTs = getBindingMaxTimestamp(localBinding);
  const latestRemoteTs = getBindingMaxTimestamp(remoteBinding);
  const winnerMeta = pickNewerMeta(
    { timestamp: latestLocalTs, deviceId: localBinding.updatedByDeviceId },
    { timestamp: latestRemoteTs, deviceId: remoteBinding.updatedByDeviceId },
  );

  const normalizedDirect = normalizeDirectRelativePaths(directRelativePathsByTarget);

  return {
    syncId,
    selectionMode,
    selectedRelativePaths,
    enabledTargets,
    ...overrides,
    ...(normalizedDirect !== undefined
      ? { directRelativePathsByTarget: normalizedDirect }
      : {}),
    fieldsUpdatedAt,
    updatedByDeviceId: winnerMeta.deviceId,
  };
}

function mergePreferences(
  base: PortableSyncPreferencesV1 | undefined,
  local: PortableSyncPreferencesV1,
  localDeviceId: string,
  remote: PortableSyncPreferencesV1,
  remoteDeviceId: string,
  deletedSyncIds: Set<string>,
  conflicts: MergeConflictRecord[],
): PortableSyncPreferencesV1 {
  const hasBase = base !== undefined;
  const fieldsUpdatedAt: Record<string, string> = {};

  const mergePrefField = <T>(
    field: string,
    baseVal: T | undefined,
    localVal: T,
    remoteVal: T,
  ): T => {
    const resolution = resolveThreeWayValue(
      hasBase,
      baseVal,
      { value: localVal, timestamp: local.fieldsUpdatedAt[field], deviceId: localDeviceId },
      { value: remoteVal, timestamp: remote.fieldsUpdatedAt[field], deviceId: remoteDeviceId },
    );
    if (resolution.winnerTimestamp !== undefined) {
      fieldsUpdatedAt[field] = resolution.winnerTimestamp;
    }
    if (resolution.conflicted) {
      conflicts.push({
        kind: "field-conflict",
        entity: "preferences",
        field,
        winnerDeviceId: resolution.winnerDeviceId,
        ...(resolution.winnerTimestamp !== undefined
          ? { winnerTimestamp: resolution.winnerTimestamp }
          : {}),
      });
    }
    return resolution.value;
  };

  // First-time sync unions pinnedSyncIds, agentDisplayOrder, and orderedTagKeys safely.
  let pinnedSyncIds: string[];
  if (!hasBase) {
    const preferredOrder = pickWinningSide(
      { value: local.pinnedSyncIds, timestamp: local.fieldsUpdatedAt.pinnedSyncIds, deviceId: localDeviceId },
      { value: remote.pinnedSyncIds, timestamp: remote.fieldsUpdatedAt.pinnedSyncIds, deviceId: remoteDeviceId },
    );
    const other = preferredOrder.side === "local" ? remote.pinnedSyncIds : local.pinnedSyncIds;
    pinnedSyncIds = uniquePreserveOrder([...preferredOrder.value, ...other]);
    const ts = maxIsoTimestamp(local.fieldsUpdatedAt.pinnedSyncIds, remote.fieldsUpdatedAt.pinnedSyncIds);
    if (ts) fieldsUpdatedAt.pinnedSyncIds = ts;
  } else {
    pinnedSyncIds = uniquePreserveOrder(
      mergePrefField("pinnedSyncIds", base.pinnedSyncIds, local.pinnedSyncIds, remote.pinnedSyncIds),
    );
  }
  pinnedSyncIds = pinnedSyncIds.filter((syncId) => !deletedSyncIds.has(syncId));

  let agentDisplayOrder: DeploymentTargetId[];
  if (!hasBase) {
    const preferredOrder = pickWinningSide(
      { value: local.agentDisplayOrder, timestamp: local.fieldsUpdatedAt.agentDisplayOrder, deviceId: localDeviceId },
      { value: remote.agentDisplayOrder, timestamp: remote.fieldsUpdatedAt.agentDisplayOrder, deviceId: remoteDeviceId },
    );
    const other = preferredOrder.side === "local" ? remote.agentDisplayOrder : local.agentDisplayOrder;
    agentDisplayOrder = uniquePreserveOrder([...preferredOrder.value, ...other]);
    const ts = maxIsoTimestamp(
      local.fieldsUpdatedAt.agentDisplayOrder,
      remote.fieldsUpdatedAt.agentDisplayOrder,
    );
    if (ts) fieldsUpdatedAt.agentDisplayOrder = ts;
  } else {
    agentDisplayOrder = uniquePreserveOrder(
      mergePrefField(
        "agentDisplayOrder",
        base.agentDisplayOrder,
        local.agentDisplayOrder,
        remote.agentDisplayOrder,
      ),
    );
  }

  // Per-key merge for agentDisplayVisibility
  const agentDisplayVisibility: Record<string, boolean> = {};
  const allVisibilityKeys = new Set([
    ...Object.keys(base?.agentDisplayVisibility ?? {}),
    ...Object.keys(local.agentDisplayVisibility),
    ...Object.keys(remote.agentDisplayVisibility),
  ]);
  for (const targetId of [...allVisibilityKeys].sort()) {
    const keyField = `agentDisplayVisibility:${targetId}`;
    const localTs = local.fieldsUpdatedAt[keyField] ?? local.fieldsUpdatedAt.agentDisplayVisibility;
    const remoteTs = remote.fieldsUpdatedAt[keyField] ?? remote.fieldsUpdatedAt.agentDisplayVisibility;
    const localVal = local.agentDisplayVisibility[targetId];
    const remoteVal = remote.agentDisplayVisibility[targetId];
    const baseVal = base?.agentDisplayVisibility[targetId];

    const resolution = resolveThreeWayValue(
      hasBase,
      baseVal,
      { value: localVal, timestamp: localTs, deviceId: localDeviceId },
      { value: remoteVal, timestamp: remoteTs, deviceId: remoteDeviceId },
    );
    if (typeof resolution.value === "boolean") {
      agentDisplayVisibility[targetId] = resolution.value;
    }
    if (resolution.winnerTimestamp !== undefined) {
      fieldsUpdatedAt[keyField] = resolution.winnerTimestamp;
    }
    if (resolution.conflicted) {
      conflicts.push({
        kind: "field-conflict",
        entity: "preferences",
        field: keyField,
        winnerDeviceId: resolution.winnerDeviceId,
        ...(resolution.winnerTimestamp !== undefined
          ? { winnerTimestamp: resolution.winnerTimestamp }
          : {}),
      });
    }
  }
  const visMaxTs = maxIsoTimestamp(
    local.fieldsUpdatedAt.agentDisplayVisibility,
    remote.fieldsUpdatedAt.agentDisplayVisibility,
  );
  if (visMaxTs) {
    fieldsUpdatedAt.agentDisplayVisibility = visMaxTs;
  }

  // Per-syncId merge for groupTagsBySyncId
  const groupTagsBySyncId: Record<string, DesktopTagPreference[]> = {};
  const allTagSyncIds = new Set([
    ...Object.keys(base?.groupTagsBySyncId ?? {}),
    ...Object.keys(local.groupTagsBySyncId),
    ...Object.keys(remote.groupTagsBySyncId),
  ]);
  for (const syncId of [...allTagSyncIds].sort()) {
    if (deletedSyncIds.has(syncId)) {
      continue;
    }
    const keyField = `groupTagsBySyncId:${syncId}`;
    const localTs = local.fieldsUpdatedAt[keyField] ?? local.fieldsUpdatedAt.groupTagsBySyncId;
    const remoteTs = remote.fieldsUpdatedAt[keyField] ?? remote.fieldsUpdatedAt.groupTagsBySyncId;
    const localVal = local.groupTagsBySyncId[syncId];
    const remoteVal = remote.groupTagsBySyncId[syncId];
    const baseVal = base?.groupTagsBySyncId[syncId];

    if (!hasBase && localVal && !remoteVal) {
      groupTagsBySyncId[syncId] = localVal.map(cloneTagPreference);
      if (localTs) fieldsUpdatedAt[keyField] = localTs;
      continue;
    }
    if (!hasBase && remoteVal && !localVal) {
      groupTagsBySyncId[syncId] = remoteVal.map(cloneTagPreference);
      if (remoteTs) fieldsUpdatedAt[keyField] = remoteTs;
      continue;
    }

    const resolution = resolveThreeWayValue(
      hasBase,
      baseVal,
      { value: localVal, timestamp: localTs, deviceId: localDeviceId },
      { value: remoteVal, timestamp: remoteTs, deviceId: remoteDeviceId },
    );
    if (resolution.value && resolution.value.length > 0) {
      groupTagsBySyncId[syncId] = resolution.value.map(cloneTagPreference);
    }
    if (resolution.winnerTimestamp !== undefined) {
      fieldsUpdatedAt[keyField] = resolution.winnerTimestamp;
    }
    if (resolution.conflicted) {
      conflicts.push({
        kind: "field-conflict",
        entity: "preferences",
        syncId,
        field: keyField,
        winnerDeviceId: resolution.winnerDeviceId,
        ...(resolution.winnerTimestamp !== undefined
          ? { winnerTimestamp: resolution.winnerTimestamp }
          : {}),
      });
    }
  }
  const tagsMaxTs = maxIsoTimestamp(
    local.fieldsUpdatedAt.groupTagsBySyncId,
    remote.fieldsUpdatedAt.groupTagsBySyncId,
  );
  if (tagsMaxTs) {
    fieldsUpdatedAt.groupTagsBySyncId = tagsMaxTs;
  }

  let orderedTagKeys: string[];
  if (!hasBase) {
    const preferredOrder = pickWinningSide(
      { value: local.orderedTagKeys, timestamp: local.fieldsUpdatedAt.orderedTagKeys, deviceId: localDeviceId },
      { value: remote.orderedTagKeys, timestamp: remote.fieldsUpdatedAt.orderedTagKeys, deviceId: remoteDeviceId },
    );
    const other = preferredOrder.side === "local" ? remote.orderedTagKeys : local.orderedTagKeys;
    orderedTagKeys = uniquePreserveOrder([...preferredOrder.value, ...other]);
    const ts = maxIsoTimestamp(local.fieldsUpdatedAt.orderedTagKeys, remote.fieldsUpdatedAt.orderedTagKeys);
    if (ts) fieldsUpdatedAt.orderedTagKeys = ts;
  } else {
    orderedTagKeys = uniquePreserveOrder(
      mergePrefField("orderedTagKeys", base.orderedTagKeys, local.orderedTagKeys, remote.orderedTagKeys),
    );
  }

  const tagOrderingMode = mergePrefField(
    "tagOrderingMode",
    base?.tagOrderingMode,
    local.tagOrderingMode,
    remote.tagOrderingMode,
  );

  const homeLayout =
    local.homeLayout !== undefined || remote.homeLayout !== undefined || base?.homeLayout !== undefined
      ? mergePrefField("homeLayout", base?.homeLayout, local.homeLayout, remote.homeLayout)
      : undefined;

  const homeGroupingMode =
    local.homeGroupingMode !== undefined
    || remote.homeGroupingMode !== undefined
    || base?.homeGroupingMode !== undefined
      ? mergePrefField(
          "homeGroupingMode",
          base?.homeGroupingMode,
          local.homeGroupingMode,
          remote.homeGroupingMode,
        )
      : undefined;

  const aiConfig =
    local.aiConfig !== undefined || remote.aiConfig !== undefined || base?.aiConfig !== undefined
      ? mergePrefField("aiConfig", base?.aiConfig, local.aiConfig, remote.aiConfig)
      : undefined;

  const skillRouter =
    local.skillRouter !== undefined || remote.skillRouter !== undefined || base?.skillRouter !== undefined
      ? mergePrefField("skillRouter", base?.skillRouter, local.skillRouter, remote.skillRouter)
      : undefined;

  const skillUpdateAutomation =
    local.skillUpdateAutomation !== undefined
    || remote.skillUpdateAutomation !== undefined
    || base?.skillUpdateAutomation !== undefined
      ? mergePrefField(
          "skillUpdateAutomation",
          base?.skillUpdateAutomation,
          local.skillUpdateAutomation,
          remote.skillUpdateAutomation,
        )
      : undefined;

  // Per-target merge for targetStrategyOverrides
  let targetStrategyOverrides: Partial<Record<DeploymentTargetId, TargetStrategyOverride>> | undefined;
  const allOverrideTargets = new Set([
    ...Object.keys(base?.targetStrategyOverrides ?? {}),
    ...Object.keys(local.targetStrategyOverrides ?? {}),
    ...Object.keys(remote.targetStrategyOverrides ?? {}),
  ]);
  if (allOverrideTargets.size > 0) {
    const mergedOverrides: Partial<Record<DeploymentTargetId, TargetStrategyOverride>> = {};
    for (const targetId of [...allOverrideTargets].sort() as DeploymentTargetId[]) {
      const keyField = `targetStrategyOverrides:${targetId}`;
      const localVal = local.targetStrategyOverrides?.[targetId];
      const remoteVal = remote.targetStrategyOverrides?.[targetId];
      const baseVal = base?.targetStrategyOverrides?.[targetId];
      const localTs =
        localVal?.updatedAt
        ?? local.fieldsUpdatedAt[keyField]
        ?? local.fieldsUpdatedAt.targetStrategyOverrides;
      const remoteTs =
        remoteVal?.updatedAt
        ?? remote.fieldsUpdatedAt[keyField]
        ?? remote.fieldsUpdatedAt.targetStrategyOverrides;

      if (!hasBase && localVal && !remoteVal) {
        mergedOverrides[targetId] = { ...localVal };
        if (localTs) fieldsUpdatedAt[keyField] = localTs;
        continue;
      }
      if (!hasBase && remoteVal && !localVal) {
        mergedOverrides[targetId] = { ...remoteVal };
        if (remoteTs) fieldsUpdatedAt[keyField] = remoteTs;
        continue;
      }

      const resolution = resolveThreeWayValue(
        hasBase,
        baseVal,
        { value: localVal, timestamp: localTs, deviceId: localDeviceId },
        { value: remoteVal, timestamp: remoteTs, deviceId: remoteDeviceId },
      );
      if (resolution.value !== undefined) {
        mergedOverrides[targetId] = { ...resolution.value };
      }
      if (resolution.winnerTimestamp !== undefined) {
        fieldsUpdatedAt[keyField] = resolution.winnerTimestamp;
      }
      if (resolution.conflicted) {
        conflicts.push({
          kind: "field-conflict",
          entity: "preferences",
          field: keyField,
          winnerDeviceId: resolution.winnerDeviceId,
          ...(resolution.winnerTimestamp !== undefined
            ? { winnerTimestamp: resolution.winnerTimestamp }
            : {}),
        });
      }
    }
    if (Object.keys(mergedOverrides).length > 0) {
      targetStrategyOverrides = mergedOverrides;
    }
    const overridesMaxTs = maxIsoTimestamp(
      local.fieldsUpdatedAt.targetStrategyOverrides,
      remote.fieldsUpdatedAt.targetStrategyOverrides,
    );
    if (overridesMaxTs) {
      fieldsUpdatedAt.targetStrategyOverrides = overridesMaxTs;
    }
  }

  return {
    ...createEmptyPortablePreferences(sortRecord(fieldsUpdatedAt)),
    pinnedSyncIds,
    agentDisplayOrder,
    agentDisplayVisibility: sortRecord(agentDisplayVisibility),
    groupTagsBySyncId: sortRecord(groupTagsBySyncId),
    orderedTagKeys,
    tagOrderingMode,
    ...(homeLayout !== undefined ? { homeLayout } : {}),
    ...(homeGroupingMode !== undefined ? { homeGroupingMode } : {}),
    ...(aiConfig !== undefined ? { aiConfig: clonePortableAiConfig(aiConfig) } : {}),
    ...(skillRouter !== undefined ? { skillRouter: cloneSkillRouter(skillRouter) } : {}),
    ...(skillUpdateAutomation !== undefined
      ? { skillUpdateAutomation: clonePortableUpdateAutomation(skillUpdateAutomation) }
      : {}),
    ...(targetStrategyOverrides !== undefined ? { targetStrategyOverrides } : {}),
  };
}

// ---------------------------------------------------------------------------
// Internal helpers: 3-way conflict resolution primitives (strictly commutative)
// ---------------------------------------------------------------------------

type SideCandidate<T> = {
  value: T;
  timestamp: string | undefined;
  deviceId: string;
};

type ThreeWayResolution<T> = {
  value: T;
  winnerTimestamp: string | undefined;
  winnerDeviceId: string;
  conflicted: boolean;
};

function resolveThreeWayValue<T>(
  hasBase: boolean,
  baseVal: T | undefined,
  local: SideCandidate<T>,
  remote: SideCandidate<T>,
): ThreeWayResolution<T> {
  if (canonicalEquals(local.value, remote.value)) {
    const newer = pickNewerMeta(local, remote);
    return {
      value: local.value,
      winnerTimestamp: newer.timestamp,
      winnerDeviceId: newer.deviceId,
      conflicted: false,
    };
  }

  if (hasBase) {
    const localUnchanged = canonicalEquals(local.value, baseVal);
    const remoteUnchanged = canonicalEquals(remote.value, baseVal);
    if (localUnchanged && !remoteUnchanged) {
      return {
        value: remote.value,
        winnerTimestamp: remote.timestamp,
        winnerDeviceId: remote.deviceId,
        conflicted: false,
      };
    }
    if (remoteUnchanged && !localUnchanged) {
      return {
        value: local.value,
        winnerTimestamp: local.timestamp,
        winnerDeviceId: local.deviceId,
        conflicted: false,
      };
    }
  } else {
    // First-time sync: defined value beats undefined.
    if (local.value !== undefined && remote.value === undefined) {
      return {
        value: local.value,
        winnerTimestamp: local.timestamp,
        winnerDeviceId: local.deviceId,
        conflicted: false,
      };
    }
    if (remote.value !== undefined && local.value === undefined) {
      return {
        value: remote.value,
        winnerTimestamp: remote.timestamp,
        winnerDeviceId: remote.deviceId,
        conflicted: false,
      };
    }
  }

  const winner = pickWinningSide(local, remote);
  return {
    value: winner.value,
    winnerTimestamp: winner.timestamp,
    winnerDeviceId: winner.deviceId,
    conflicted: true,
  };
}

function pickWinningSide<T>(
  local: SideCandidate<T>,
  remote: SideCandidate<T>,
): SideCandidate<T> & { side: "local" | "remote" } {
  const tsDiff = compareIsoTimestamps(local.timestamp, remote.timestamp);
  if (tsDiff !== 0) {
    return tsDiff > 0 ? { ...local, side: "local" } : { ...remote, side: "remote" };
  }
  if (local.deviceId !== remote.deviceId) {
    return local.deviceId > remote.deviceId ? { ...local, side: "local" } : { ...remote, side: "remote" };
  }
  const valueDiff = (canonicalizePortableJson(local.value) ?? "").localeCompare(canonicalizePortableJson(remote.value) ?? "");
  return valueDiff >= 0 ? { ...local, side: "local" } : { ...remote, side: "remote" };
}

function pickNewerMeta(
  left: { timestamp: string | undefined; deviceId: string },
  right: { timestamp: string | undefined; deviceId: string },
): { timestamp: string | undefined; deviceId: string } {
  const tsDiff = compareIsoTimestamps(left.timestamp, right.timestamp);
  if (tsDiff !== 0) {
    return tsDiff > 0 ? left : right;
  }
  return left.deviceId >= right.deviceId ? left : right;
}

function pickCanonicalEnvelopeDeviceId(
  local: PortableStateEnvelopeV2,
  remote: PortableStateEnvelopeV2,
): string {
  const tsDiff = compareIsoTimestamps(local.exportedAt, remote.exportedAt);
  if (tsDiff !== 0) {
    return tsDiff > 0 ? local.deviceId : remote.deviceId;
  }
  return local.deviceId.localeCompare(remote.deviceId) >= 0 ? local.deviceId : remote.deviceId;
}

function pickLatestTombstone<T extends PortableSyncTombstoneV1 | VirtualGroupTombstone>(
  left: T | undefined,
  right: T | undefined,
): T | undefined {
  if (!left) return right ? { ...right } : undefined;
  if (!right) return { ...left };
  if (left.version !== right.version) {
    return left.version > right.version ? { ...left } : { ...right };
  }
  const tsDiff = compareIsoTimestamps(left.deletedAt, right.deletedAt);
  if (tsDiff !== 0) {
    return tsDiff > 0 ? { ...left } : { ...right };
  }
  return left.deletedByDeviceId.localeCompare(right.deletedByDeviceId) >= 0
    ? { ...left }
    : { ...right };
}

function pickConcurrentEditedCandidateForBackup(
  baseSource: PortableSyncSourceV1 | undefined,
  baseBinding: PortableSyncBindingV1 | undefined,
  localSource: PortableSyncSourceV1 | undefined,
  localBinding: PortableSyncBindingV1 | undefined,
  remoteSource: PortableSyncSourceV1 | undefined,
  remoteBinding: PortableSyncBindingV1 | undefined,
): { source: PortableSyncSourceV1; binding?: PortableSyncBindingV1 } | undefined {
  const candidates: Array<{ source: PortableSyncSourceV1; binding?: PortableSyncBindingV1 }> = [];
  if (localSource && isEntityModifiedComparedToBase(baseSource, baseBinding, localSource, localBinding)) {
    candidates.push({ source: localSource, ...(localBinding ? { binding: localBinding } : {}) });
  }
  if (remoteSource && isEntityModifiedComparedToBase(baseSource, baseBinding, remoteSource, remoteBinding)) {
    candidates.push({ source: remoteSource, ...(remoteBinding ? { binding: remoteBinding } : {}) });
  }
  if (candidates.length === 0) return undefined;
  if (candidates.length === 1) return candidates[0];
  const [first, second] = candidates as [
    { source: PortableSyncSourceV1; binding?: PortableSyncBindingV1 },
    { source: PortableSyncSourceV1; binding?: PortableSyncBindingV1 },
  ];
  const firstMod = getEntityLastModifiedAt(first.source, first.binding);
  const secondMod = getEntityLastModifiedAt(second.source, second.binding);
  const diff = compareIsoTimestamps(firstMod, secondMod);
  if (diff !== 0) return diff > 0 ? first : second;
  return first.source.updatedByDeviceId.localeCompare(second.source.updatedByDeviceId) >= 0
    ? first
    : second;
}

function isEntityModifiedComparedToBase(
  baseSource: PortableSyncSourceV1 | undefined,
  baseBinding: PortableSyncBindingV1 | undefined,
  currentSource: PortableSyncSourceV1,
  currentBinding: PortableSyncBindingV1 | undefined,
): boolean {
  if (!baseSource) {
    return true;
  }
  if (!portableSourceContentEquals(baseSource, currentSource)) {
    return true;
  }
  if (!baseBinding && !currentBinding) {
    return false;
  }
  if (!baseBinding || !currentBinding) {
    return true;
  }
  return !(
    baseBinding.selectionMode === currentBinding.selectionMode
    && canonicalEquals(baseBinding.selectedRelativePaths, currentBinding.selectedRelativePaths)
    && canonicalEquals(baseBinding.enabledTargets, currentBinding.enabledTargets)
    && canonicalEquals(baseBinding.enabledTargetsByRelativePath, currentBinding.enabledTargetsByRelativePath)
    && canonicalEquals(baseBinding.directRelativePathsByTarget, currentBinding.directRelativePathsByTarget)
  );
}

function getEntityLastModifiedAt(
  source: PortableSyncSourceV1,
  binding: PortableSyncBindingV1 | undefined,
): string {
  const bindingTs = binding ? getBindingMaxTimestamp(binding) : undefined;
  return maxIsoTimestamp(source.updatedAt, bindingTs) ?? source.updatedAt;
}

function getBindingMaxTimestamp(binding: PortableSyncBindingV1): string | undefined {
  let latest: string | undefined;
  for (const ts of [
    binding.fieldsUpdatedAt.selectionMode,
    binding.fieldsUpdatedAt.selectedRelativePaths,
    binding.fieldsUpdatedAt.enabledTargets,
    binding.fieldsUpdatedAt.directRelativePathsByTarget,
    ...Object.values(binding.enabledTargetsByRelativePathUpdatedAt ?? {}),
  ]) {
    latest = maxIsoTimestamp(latest, ts);
  }
  return latest;
}

function isTombstoneExpired(
  tombstone: PortableSyncTombstoneV1 | VirtualGroupTombstone,
  referenceNow: string,
  retentionDays: number,
): boolean {
  const nowMs = Date.parse(referenceNow);
  const deletedMs = Date.parse(tombstone.deletedAt);
  if (!Number.isFinite(nowMs) || !Number.isFinite(deletedMs)) {
    return false;
  }
  return nowMs - deletedMs > retentionDays * MS_PER_DAY;
}

// ---------------------------------------------------------------------------
// Internal helpers: reconcile planning
// ---------------------------------------------------------------------------

function resolvePortableLocalPath(
  canonicalLocator: string,
  overridePath: string | undefined,
  homeDir: string,
): string {
  const raw = overridePath?.trim() || canonicalLocator;
  return path.resolve(expandHomePath(raw, homeDir));
}

function allocateLocalSourceId(
  portableSource: PortableSyncSourceV1,
  reservedSourceIds: Set<string>,
): string {
  const baseCandidate =
    deriveSourceId(portableSource.canonicalLocator)
    || slugify(portableSource.displayName)
    || slugify(portableSource.syncId)
    || "synced-source";

  if (!reservedSourceIds.has(baseCandidate)) {
    return baseCandidate;
  }
  let suffix = 2;
  while (reservedSourceIds.has(`${baseCandidate}-${suffix}`)) {
    suffix += 1;
  }
  return `${baseCandidate}-${suffix}`;
}

function setBidirectionalMapping(
  syncIdBySourceId: Record<string, string>,
  sourceIdBySyncId: Record<string, string>,
  sourceId: string,
  syncId: string,
): void {
  const prevSync = syncIdBySourceId[sourceId];
  if (prevSync && prevSync !== syncId) {
    delete sourceIdBySyncId[prevSync];
  }
  const prevSource = sourceIdBySyncId[syncId];
  if (prevSource && prevSource !== sourceId) {
    delete syncIdBySourceId[prevSource];
  }
  syncIdBySourceId[sourceId] = syncId;
  sourceIdBySyncId[syncId] = sourceId;
}

function diffManifestSource(
  existing: SourceManifestRecord,
  existingLock: LockFile["sources"][string] | undefined,
  portable: PortableSyncSourceV1,
  hasLocalOverride: boolean,
): string[] {
  const changed: string[] = [];
  if (existing.syncId !== portable.syncId) {
    changed.push("syncId");
  }
  if (existing.displayName !== portable.displayName) {
    changed.push("displayName");
  }
  if (existing.enabled !== portable.enabled) {
    changed.push("enabled");
  }
  if (normalizeOptionalRelativePath(existing.requestedPath) !== normalizeOptionalRelativePath(portable.requestedPath)) {
    changed.push("requestedPath");
  }
  if (portable.kind === "local") {
    const existingLocalMode = existing.localMode ?? existingLock?.localMode ?? "copy";
    const portableLocalMode = portable.localMode ?? "copy";
    if (existingLocalMode !== portableLocalMode) {
      changed.push("localMode");
    }
  } else {
    const existingSanitized = sanitizePortableLocator(
      portable.kind,
      existing.canonicalLocator || existing.locator,
    );
    if (!hasLocalOverride && (!existingSanitized.ok || existingSanitized.canonicalLocator !== portable.canonicalLocator)) {
      changed.push("canonicalLocator");
    }
  }
  if (
    portable.originBranch !== undefined
    && normalizeOptionalNonEmptyString(existingLock?.originBranch) !== portable.originBranch
  ) {
    changed.push("originBranch");
  }
  return changed;
}

function convertDirectRelativePathsToLeafIds(
  sourceId: string,
  directRelativePathsByTarget: Partial<Record<DeploymentTargetId, string[]>> | undefined,
  relToLeafId: Map<string, string> | undefined,
): Partial<Record<DeploymentTargetId, string[]>> | undefined {
  if (!directRelativePathsByTarget) {
    return undefined;
  }
  const result: Partial<Record<DeploymentTargetId, string[]>> = {};
  let hasEntries = false;
  for (const target of Object.keys(directRelativePathsByTarget).sort() as DeploymentTargetId[]) {
    const relPaths = directRelativePathsByTarget[target];
    if (!relPaths || relPaths.length === 0) {
      continue;
    }
    result[target] = sortedUnique(
      relPaths.map((rawRelPath) => {
        const relPath = normalizePortableRelativePath(rawRelPath);
        return relToLeafId?.get(relPath) ?? `${sourceId}:${relPath}`;
      }),
    );
    hasEntries = true;
  }
  return hasEntries ? result : undefined;
}

function bindingsEqual(left: SourceBinding, right: SourceBinding): boolean {
  return (
    left.sourceId === right.sourceId
    && left.selectionMode === right.selectionMode
    && canonicalEquals(sortedUnique(left.selectedLeafIds), sortedUnique(right.selectedLeafIds))
    && canonicalEquals(sortedUnique(left.enabledTargets), sortedUnique(right.enabledTargets))
    && canonicalEquals(left.enabledTargetsByLeafId ?? {}, right.enabledTargetsByLeafId ?? {})
    && canonicalEquals(
      normalizeDirectRelativePaths(left.directLeafIdsByTarget),
      normalizeDirectRelativePaths(right.directLeafIdsByTarget),
    )
  );
}

function hasPreferencesPatchDiff(
  current: PreferencesFile | undefined,
  patch: ReconcilePreferencesPatch,
): boolean {
  if (!current) {
    return (
      patch.pinnedSourceIds.length > 0
      || patch.agentDisplayOrder.length > 0
      || patch.skillRouter !== undefined
      || patch.skillUpdateAutomation !== undefined
      || patch.targetStrategyOverrides !== undefined
    );
  }
  return !(
    canonicalEquals(current.pinnedSourceIds, patch.pinnedSourceIds)
    && canonicalEquals(current.agentDisplayOrder, patch.agentDisplayOrder)
    && canonicalEquals(current.skillRouter, patch.skillRouter)
    && canonicalEquals(current.skillUpdateAutomation, patch.skillUpdateAutomation)
    && canonicalEquals(current.targetStrategyOverrides, patch.targetStrategyOverrides)
  );
}

function hasDesktopWorkspacePatchDiff(
  current: DesktopWorkspaceFile | undefined,
  patch: ReconcileDesktopWorkspacePatch,
): boolean {
  if (!current) {
    return (
      Object.keys(patch.agentDisplayVisibility).length > 0
      || Object.keys(patch.groupTagsByGroupKey).length > 0
      || patch.orderedTagKeys.length > 0
      || patch.tagOrderingMode !== "defaultCount"
      || patch.homeLayout !== undefined
      || patch.homeGroupingMode !== undefined
    );
  }
  return !(
    canonicalEquals(sortRecord(current.agentDisplayVisibility), patch.agentDisplayVisibility)
    && canonicalEquals(sortRecord(current.groupTags.tagsByGroupKey), patch.groupTagsByGroupKey)
    && canonicalEquals(current.groupTags.orderedTagKeys, patch.orderedTagKeys)
    && current.groupTags.orderingMode === patch.tagOrderingMode
    && (patch.homeLayout === undefined || current.viewPreferences?.homeLayout === patch.homeLayout)
    && (patch.homeGroupingMode === undefined || current.viewPreferences?.homeGroupingMode === patch.homeGroupingMode)
  );
}

function projectPortableAiConfig(
  aiConfig: AiConfigFile | undefined,
  baseAiConfig: PortableSyncAiConfigV1 | undefined,
): PortableSyncAiConfigV1 | undefined {
  if (!aiConfig) return undefined;
  const hasMeaningfulState =
    aiConfig.providers.length > 0
    || Boolean(aiConfig.settings.targetLanguage)
    || aiConfig.settings.autoDraftNotesOnImport
    || aiConfig.settings.enableTagSuggestions
    || Object.values(aiConfig.settings.featureBindings).some((value) => Boolean(value));
  if (!hasMeaningfulState && !baseAiConfig) {
    return undefined;
  }

  const providers: PortableSyncAiProviderV1[] = [...aiConfig.providers]
    .sort((left, right) => left.id.localeCompare(right.id))
    .map((provider) => {
      const catalog = aiConfig.catalogs[provider.id];
      const enabledModels = uniquePreserveOrder(catalog?.enabledModels ?? []);
      const customModels = uniquePreserveOrder(catalog?.customModels ?? []);
      return {
        id: provider.id,
        name: provider.name,
        kind: provider.kind,
        ...(provider.presetId ? { presetId: provider.presetId } : {}),
        ...(provider.regionId ? { regionId: provider.regionId } : {}),
        ...(provider.icon ? { icon: provider.icon } : {}),
        endpoint: provider.endpoint,
        enabled: provider.enabled,
        ...(provider.noKey ? { noKey: true } : {}),
        ...(provider.noList ? { noList: true } : {}),
        enabledModels,
        ...(customModels.length > 0 ? { customModels } : {}),
        updatedAt: provider.updatedAt,
      };
    });

  const featureBindings = {
    ...(aiConfig.settings.featureBindings.defaultModelId
      ? { defaultModelId: aiConfig.settings.featureBindings.defaultModelId }
      : {}),
    ...(aiConfig.settings.featureBindings.summaryModelId
      ? { summaryModelId: aiConfig.settings.featureBindings.summaryModelId }
      : {}),
    ...(aiConfig.settings.featureBindings.translationModelId
      ? { translationModelId: aiConfig.settings.featureBindings.translationModelId }
      : {}),
    ...(aiConfig.settings.featureBindings.tagsModelId
      ? { tagsModelId: aiConfig.settings.featureBindings.tagsModelId }
      : {}),
  };

  return {
    providers,
    featureBindings,
    ...(aiConfig.settings.targetLanguage ? { targetLanguage: aiConfig.settings.targetLanguage } : {}),
    autoDraftNotesOnImport: aiConfig.settings.autoDraftNotesOnImport,
    enableTagSuggestions: aiConfig.settings.enableTagSuggestions,
    updatedAt: aiConfig.updatedAt,
  };
}

function clonePortableAiConfig(config: PortableSyncAiConfigV1): PortableSyncAiConfigV1 {
  return {
    providers: [...config.providers]
      .sort((left, right) => left.id.localeCompare(right.id))
      .map((provider) => ({
        id: provider.id,
        name: provider.name,
        kind: provider.kind,
        ...(provider.presetId !== undefined ? { presetId: provider.presetId } : {}),
        ...(provider.regionId !== undefined ? { regionId: provider.regionId } : {}),
        ...(provider.icon !== undefined ? { icon: provider.icon } : {}),
        endpoint: provider.endpoint,
        enabled: provider.enabled,
        ...(provider.noKey !== undefined ? { noKey: provider.noKey } : {}),
        ...(provider.noList !== undefined ? { noList: provider.noList } : {}),
        enabledModels: uniquePreserveOrder(provider.enabledModels),
        ...(provider.customModels && provider.customModels.length > 0
          ? { customModels: uniquePreserveOrder(provider.customModels) }
          : {}),
        updatedAt: provider.updatedAt,
      })),
    featureBindings: {
      ...(config.featureBindings.defaultModelId !== undefined
        ? { defaultModelId: config.featureBindings.defaultModelId }
        : {}),
      ...(config.featureBindings.summaryModelId !== undefined
        ? { summaryModelId: config.featureBindings.summaryModelId }
        : {}),
      ...(config.featureBindings.translationModelId !== undefined
        ? { translationModelId: config.featureBindings.translationModelId }
        : {}),
      ...(config.featureBindings.tagsModelId !== undefined
        ? { tagsModelId: config.featureBindings.tagsModelId }
        : {}),
    },
    ...(config.targetLanguage !== undefined ? { targetLanguage: config.targetLanguage } : {}),
    autoDraftNotesOnImport: config.autoDraftNotesOnImport,
    enableTagSuggestions: config.enableTagSuggestions,
    updatedAt: config.updatedAt,
  };
}

function hasAiConfigPatchDiff(
  current: AiConfigFile | undefined,
  patch: PortableSyncAiConfigV1 | undefined,
): boolean {
  if (!patch) return false;
  const projectedCurrent = projectPortableAiConfig(current, patch);
  if (!projectedCurrent) return true;
  const stripTimestamps = (value: PortableSyncAiConfigV1) => ({
    providers: value.providers.map(({ updatedAt: _u, ...rest }) => rest),
    featureBindings: value.featureBindings,
    ...(value.targetLanguage !== undefined ? { targetLanguage: value.targetLanguage } : {}),
    autoDraftNotesOnImport: value.autoDraftNotesOnImport,
    enableTagSuggestions: value.enableTagSuggestions,
  });
  return !canonicalEquals(stripTimestamps(projectedCurrent), stripTimestamps(patch));
}

// ---------------------------------------------------------------------------
// Utility helpers
// ---------------------------------------------------------------------------

function normalizeBinding(binding: PortableSyncBindingV1): PortableSyncBindingV1 {
  const direct = normalizeDirectRelativePaths(binding.directRelativePathsByTarget);
  return {
    syncId: binding.syncId,
    selectionMode: binding.selectionMode,
    selectedRelativePaths: sortedUnique(binding.selectedRelativePaths.map(normalizePortableRelativePath)),
    enabledTargets: sortedUnique(binding.enabledTargets),
    ...(direct !== undefined ? { directRelativePathsByTarget: direct } : {}),
    ...(binding.enabledTargetsByRelativePath ? { enabledTargetsByRelativePath: binding.enabledTargetsByRelativePath } : {}),
    ...(binding.enabledTargetsByRelativePathUpdatedAt ? { enabledTargetsByRelativePathUpdatedAt: binding.enabledTargetsByRelativePathUpdatedAt } : {}),
    fieldsUpdatedAt: { ...binding.fieldsUpdatedAt },
    updatedByDeviceId: binding.updatedByDeviceId,
  };
}

function normalizeDirectRelativePaths(
  map: Partial<Record<DeploymentTargetId, string[]>> | undefined,
): Partial<Record<DeploymentTargetId, string[]>> | undefined {
  if (!map) return undefined;
  const result: Partial<Record<DeploymentTargetId, string[]>> = {};
  let hasEntries = false;
  for (const target of Object.keys(map).sort() as DeploymentTargetId[]) {
    const entries = map[target];
    if (!entries || entries.length === 0) continue;
    result[target] = sortedUnique(entries);
    hasEntries = true;
  }
  return hasEntries ? result : undefined;
}

function cloneTagPreference(tag: DesktopTagPreference): DesktopTagPreference {
  return {
    title: tag.title,
    accentRawValue: tag.accentRawValue,
    ...(tag.tagId !== undefined ? { tagId: tag.tagId } : {}),
  };
}

function cloneSkillRouter(router: SkillRouterPreferences): SkillRouterPreferences {
  const targets: Partial<Record<DeploymentTargetId, { enabled?: boolean; tokenBudget?: number }>> = {};
  for (const targetId of Object.keys(router.targets).sort() as DeploymentTargetId[]) {
    const policy = router.targets[targetId];
    if (policy) {
      targets[targetId] = {
        ...(policy.enabled !== undefined ? { enabled: policy.enabled } : {}),
        ...(policy.tokenBudget !== undefined ? { tokenBudget: policy.tokenBudget } : {}),
      };
    }
  }
  return {
    enabled: router.enabled,
    name: router.name,
    defaultTokenBudget: router.defaultTokenBudget,
    targets,
  };
}

function clonePortableUpdateAutomation(
  policy: SkillUpdateAutomationPolicy,
): SkillUpdateAutomationPolicy {
  // Exclude machine-local lastScheduledCheckAt from portable sync payload.
  return {
    enabled: policy.enabled,
    mode: policy.mode,
    intervalMinutes: policy.intervalMinutes,
    updateRemovedSkills: policy.updateRemovedSkills,
    updateChangedHere: policy.updateChangedHere,
  };
}

function cloneTargetStrategyOverrides(
  overrides: Partial<Record<DeploymentTargetId, TargetStrategyOverride>>,
): Partial<Record<DeploymentTargetId, TargetStrategyOverride>> {
  const result: Partial<Record<DeploymentTargetId, TargetStrategyOverride>> = {};
  for (const targetId of Object.keys(overrides).sort() as DeploymentTargetId[]) {
    const entry = overrides[targetId];
    if (entry) {
      result[targetId] = {
        strategy: entry.strategy,
        updatedAt: entry.updatedAt,
        reason: entry.reason,
      };
    }
  }
  return result;
}

function compareIsoTimestamps(left: string | undefined, right: string | undefined): number {
  if (left === right) return 0;
  if (left === undefined) return -1;
  if (right === undefined) return 1;
  const leftMs = Date.parse(left);
  const rightMs = Date.parse(right);
  if (Number.isFinite(leftMs) && Number.isFinite(rightMs) && leftMs !== rightMs) {
    return leftMs < rightMs ? -1 : 1;
  }
  return left.localeCompare(right);
}

function maxIsoTimestamp(left: string | undefined, right: string | undefined): string | undefined {
  if (left === undefined) return right;
  if (right === undefined) return left;
  return compareIsoTimestamps(left, right) >= 0 ? left : right;
}

function canonicalEquals(left: unknown, right: unknown): boolean {
  return canonicalizePortableJson(left) === canonicalizePortableJson(right);
}

function sortedUnique<T extends string>(items: readonly T[]): T[] {
  return [...new Set(items)].sort();
}

function uniquePreserveOrder<T extends string>(items: readonly T[]): T[] {
  const seen = new Set<T>();
  const result: T[] = [];
  for (const item of items) {
    if (!seen.has(item)) {
      seen.add(item);
      result.push(item);
    }
  }
  return result;
}

function sortRecord<T>(record: Record<string, T>): Record<string, T> {
  const sorted: Record<string, T> = {};
  for (const key of Object.keys(record).sort()) {
    const value = record[key];
    if (value !== undefined) {
      sorted[key] = value;
    }
  }
  return sorted;
}

function normalizeOptionalRelativePath(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  if (!trimmed) return undefined;
  return normalizePortableRelativePath(trimmed);
}

function normalizeOptionalNonEmptyString(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  return trimmed ? trimmed : undefined;
}
