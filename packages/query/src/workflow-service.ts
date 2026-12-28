import type {
  CollectionsFile,
  DeploymentTargetId,
  DoctorReport,
  HealthStatus,
  LeafSummaryRecord,
  LockFile,
  ManifestFile,
  SourceBindingSummary,
  SourceLockSummaryRecord,
  SourceSummaryRecord,
  WorkflowSummary,
} from "@skill-flow/domain/types";
import { projectWorkspaceGroups } from "@skill-flow/core-engine/services/group-projection-service";
import { projectedBindings } from "./virtual-groups.js";
import { deriveDisplayName } from "@skill-flow/integration/utils/source-id";

type NormalizedSourceBinding = {
  selectionMode: "all" | "selected";
  selectedLeafIds: string[];
  enabledTargets: DeploymentTargetId[];
};

export class WorkflowService {
  getSummaries(
    manifest: ManifestFile,
    lockFile: LockFile,
    audit: DoctorReport | undefined,
    collections: CollectionsFile,
    includeHiddenId?: string,
  ): WorkflowSummary[] {
    const sourceTitlesById = new Map<string, string>();
    for (const item of manifest.sources) {
      sourceTitlesById.set(item.id, item.displayName);
    }

    const validLeafsBySource = new Map<string, LockFile["leafInventory"]>();
    const invalidCountBySource = new Map<string, number>();
    const validSummaryLeafById = new Map<string, LeafSummaryRecord>();
    for (const leaf of lockFile.leafInventory) {
      if (leaf.valid) {
        let list = validLeafsBySource.get(leaf.sourceId);
        if (!list) {
          list = [];
          validLeafsBySource.set(leaf.sourceId, list);
        }
        list.push(leaf);
        validSummaryLeafById.set(
          leaf.id,
          this.leafToSummaryLeaf(leaf, sourceTitlesById.get(leaf.sourceId)),
        );
      } else {
        invalidCountBySource.set(leaf.sourceId, (invalidCountBySource.get(leaf.sourceId) ?? 0) + 1);
      }
    }

    const issueCountsBySource = new Map<string, { warning: number; error: number }>();
    if (audit) {
      for (const issue of audit.issues) {
        let counts = issueCountsBySource.get(issue.sourceId);
        if (!counts) {
          counts = { warning: 0, error: 0 };
          issueCountsBySource.set(issue.sourceId, counts);
        }
        if (issue.severity === "warning") counts.warning += 1;
        else if (issue.severity === "error") counts.error += 1;
      }
    }

    const base = manifest.sources.map((source): WorkflowSummary => {
      const lock = lockFile.sources[source.id];
      const sourceBinding = manifest.bindings[source.id];
      const bindings = this.sourceBindingToSummaryBinding(sourceBinding, lock?.leafIds ?? []);
      const leafs = this.resolveSourceLeafsIndexed(
        source,
        validLeafsBySource,
        validSummaryLeafById,
        sourceTitlesById,
        collections,
      );
      const summarySource = this.resolveSummarySource(source, sourceBinding, collections);
      const activeTargetCount = Object.values(bindings.targets).filter(
        (binding) => binding?.enabled,
      ).length;
      const warningCount = leafs.reduce(
        (count, leaf) => count + leaf.metadataWarnings.length,
        0,
      );
      const issueCounts = issueCountsBySource.get(source.id) ?? { warning: 0, error: 0 };
      const invalidLeafCount = invalidCountBySource.get(source.id) ?? 0;
      const availability = lock?.availability;
      const isMissingLocalSource = availability === "missing";

      return {
        source: summarySource,
        ...(source.kind === "collection" ? { legacyFrozenCollection: true } : {}),
        lock: lock ? this.sourceLockToSummaryLock(lock, source, lockFile) : undefined,
        leafs,
        bindings,
        activeTargetCount,
        health: this.resolveHealth(
          invalidLeafCount,
          warningCount,
          activeTargetCount,
          Boolean(lock),
          issueCounts,
          source.kind === "collection",
          availability,
        ),
        issueCounts,
        ...(isMissingLocalSource
          ? { healthReason: "local source directory missing" }
          : issueCounts.error > 0
            ? { healthReason: "audit errors detected" }
            : issueCounts.warning > 0
              ? { healthReason: "audit warnings detected" }
              : {}),
      };
    });
    if (!manifest.virtualGroups && !Object.values(manifest.bindings).some(binding => binding.enabledTargetsByLeafId)) return base;
    const byId = new Map(base.map(summary => [summary.source.id, summary]));
    return projectWorkspaceGroups(manifest, lockFile, collections, includeHiddenId).map(group => {
      const original = byId.get(group.id);
      if (original && (group.kind === "collection" ||
          (!group.movedOutGroups.length && !manifest.bindings[group.id]?.enabledTargetsByLeafId))) return original;
      const leafs = group.leafs.map(leaf => this.leafToSummaryLeaf(leaf, sourceTitlesById.get(leaf.sourceId)));
      const bindings = projectedBindings(manifest, group);
      const activeTargetCount = Object.values(bindings.targets).filter(target => target?.enabled).length;
      const selectionMode = bindings.resolvedSelectedLeafCount === leafs.length ? "all" as const : "selected" as const;
      if (original) {
        return {
          ...original, source: { ...original.source, selectionMode },
          lock: original.lock && { ...original.lock, leafIds: leafs.map(leaf => leaf.id) },
          leafs, bindings, activeTargetCount,
          health: this.resolveHealth(original.lock?.invalidLeafs.length ?? 0,
            leafs.reduce((sum, leaf) => sum + leaf.metadataWarnings.length, 0), activeTargetCount,
            Boolean(original.lock), original.issueCounts, false, original.lock?.availability),
          ...(group.movedOutGroups.length ? {
            movedOutGroups: group.movedOutGroups,
            movedOutLeafCount: group.movedOutGroups.reduce((sum, entry) => sum + entry.count, 0),
          } : {}),
        };
      }
      const record = manifest.virtualGroups![group.id]!;
      const unavailable = group.sources.filter(source => source.availability === "missing" || source.availability === "blocked");
      const blocked = !leafs.length || unavailable.length === group.sources.length;
      const partial = group.missingLeafRefs.length > 0 || unavailable.length > 0;
      return {
        source: { id: group.id, locator: `virtual-group:${group.id}`, kind: "virtual-group",
          displayName: group.displayName, originalDisplayName: group.displayName, addedAt: record.createdAt, selectionMode },
        lock: undefined, leafs, bindings, activeTargetCount,
        health: blocked ? "BLOCKED" : partial ? "PARTIAL" : activeTargetCount ? "ACTIVE" : "INACTIVE",
        ...(blocked || partial ? { healthReason: "Group members unavailable" } : {}),
        virtualGroupMeta: { memberSourceCount: group.sources.length, sources: group.sources,
          ...(group.missingLeafRefs.length ? { missingLeafRefs: group.missingLeafRefs } : {}) },
      };
    });
  }

  private resolveSummarySource(
    source: ManifestFile["sources"][number],
    binding: ManifestFile["bindings"][string] | undefined,
    collections: CollectionsFile,
  ): SourceSummaryRecord {
    const collectionDisplayName = this.resolveCollectionRecord(collections, source.id)?.displayName.trim();
    const displayName = collectionDisplayName || source.displayName;
    const selectionMode = this.authoritativeSelectionMode(binding);
    return {
      id: source.id,
      locator: source.locator,
      kind: source.kind,
      ...(source.ownership ? { ownership: source.ownership } : {}),
      ...(source.localMode ? { localMode: source.localMode } : {}),
      ...(source.syncId ? { syncId: source.syncId } : {}),
      displayName,
      originalDisplayName: collectionDisplayName || this.originalDisplayNameForSource(source),
      addedAt: source.createdAt,
      ...(selectionMode ? { selectionMode } : {}),
      ...(source.requestedPath ? { requestedPath: source.requestedPath } : {}),
      ...(source.originRequestedPath ? { originRequestedPath: source.originRequestedPath } : {}),
      ...(source.canonicalLocator !== source.locator ? { originLocator: source.canonicalLocator } : {}),
    };
  }

  private resolveSourceLeafsIndexed(
    source: ManifestFile["sources"][number],
    validLeafsBySource: ReadonlyMap<string, LockFile["leafInventory"]>,
    validSummaryLeafById: ReadonlyMap<string, LeafSummaryRecord>,
    sourceTitlesById: ReadonlyMap<string, string>,
    collections: CollectionsFile,
  ): LeafSummaryRecord[] {
    if (source.kind !== "collection") {
      return (validLeafsBySource.get(source.id) ?? []).map((leaf) =>
        this.leafToSummaryLeaf(leaf, source.displayName),
      );
    }

    const collection = this.resolveCollectionRecord(collections, source.id);
    if (!collection) {
      return [];
    }

    return collection.members.flatMap((member): LeafSummaryRecord[] => {
      const leaf = validSummaryLeafById.get(member.snapshot.leafId);
      if (!leaf) {
        return [];
      }
      const sourceTitle = sourceTitlesById.get(member.origin.sourceId)
        ?? member.origin.sourceLocator
        ?? member.origin.canonicalLocator;
      return [{
        ...leaf,
        sourceTitle,
      }];
    });
  }

  private resolveCollectionRecord(collections: CollectionsFile, sourceId: string) {
    return collections.collections[sourceId];
  }

  private sourceBindingToSummaryBinding(
    binding: ManifestFile["bindings"][string] | undefined,
    leafIds: string[],
  ): SourceBindingSummary {
    const normalized = this.normalizeSourceBinding(binding, leafIds);
    if (!normalized) {
      return { selectedLeafIds: [], resolvedSelectedLeafCount: 0, targets: {} };
    }
    const resolvedLeafIds = new Set(leafIds);
    const selectedLeafIds = normalized.selectionMode === "all" ? [...leafIds] : [...normalized.selectedLeafIds];
    const resolvedSelectedLeafIds = selectedLeafIds.filter((leafId) => resolvedLeafIds.has(leafId));
    return {
      selectedLeafIds: normalized.selectionMode === "all" ? [] : selectedLeafIds,
      resolvedSelectedLeafCount: resolvedSelectedLeafIds.length,
      targets: Object.fromEntries(
        normalized.enabledTargets.map((target) => [
          target,
          { enabled: true, leafIds: [...resolvedSelectedLeafIds] },
        ]),
      ),
    };
  }

  private normalizeSourceBinding(
    binding: ManifestFile["bindings"][string] | undefined,
    leafIds: string[],
  ): NormalizedSourceBinding | undefined {
    if (!binding || typeof binding !== "object") {
      return undefined;
    }
    const record = binding as Record<string, unknown>;
    const selectedLeafIds = this.stringArray(record.selectedLeafIds);
    const enabledTargets = this.stringArray(record.enabledTargets) as DeploymentTargetId[];
    const hasCurrentBindingShape =
      Array.isArray(record.enabledTargets) ||
      Array.isArray(record.selectedLeafIds) ||
      record.selectionMode === "all" ||
      record.selectionMode === "selected";
    if (hasCurrentBindingShape) {
      return {
        selectionMode: record.selectionMode === "all" ? "all" : "selected",
        selectedLeafIds,
        enabledTargets,
      };
    }
    return undefined;
  }

  private stringArray(value: unknown): string[] {
    return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
  }

  private authoritativeSelectionMode(
    binding: ManifestFile["bindings"][string] | undefined,
  ): "all" | "selected" | undefined {
    if (!binding || typeof binding !== "object") {
      return undefined;
    }

    return binding.selectionMode === "all" || binding.selectionMode === "selected"
      ? binding.selectionMode
      : undefined;
  }

  private sourceLockToSummaryLock(
    source: LockFile["sources"][string],
    manifestSource: ManifestFile["sources"][number],
    lockFile: LockFile,
  ): SourceLockSummaryRecord {
    const ownership = manifestSource.ownership ?? source.ownership;
    const localMode = manifestSource.localMode ?? source.localMode;
    return {
      id: source.sourceId,
      locator: source.canonicalLocator,
      kind: source.revision.provider,
      ...(ownership ? { ownership } : {}),
      ...(localMode ? { localMode } : {}),
      ...(source.availability ? { availability: source.availability } : {}),
      ...(source.duplicateLeafs && source.duplicateLeafs.length > 0
        ? { duplicateLeafs: source.duplicateLeafs.map((item) => ({ ...item })) }
        : {}),
      displayName: manifestSource.displayName,
      originalDisplayName: this.originalDisplayNameForSource(manifestSource),
      checkoutPath: source.localPath,
      updatedAt: source.revision.capturedAt,
      leafIds: [...source.leafIds],
      invalidLeafs: lockFile.leafInventory
        .filter((leaf) => leaf.sourceId === source.sourceId && !leaf.valid)
        .map((leaf) => ({
          path: leaf.relativePath,
          reason: (leaf.diagnostics ?? []).map((diagnostic) => diagnostic.message).join("; ") || "Leaf is invalid.",
        })),
      ...("commit" in source.revision && source.revision.commit ? { commitSha: source.revision.commit } : {}),
      ...(source.packageSlug ? { packageSlug: source.packageSlug } : {}),
      ...(source.resolvedVersion ? { resolvedVersion: source.resolvedVersion } : {}),
      ...(source.contentHash ? { contentHash: source.contentHash } : {}),
      ...(source.versionMode ? { versionMode: source.versionMode } : {}),
      ...(source.originBranch ? { originBranch: source.originBranch } : {}),
      ...(source.importedFromTargets ? { importedFromTargets: [...source.importedFromTargets] } : {}),
      ...(source.observedTargets ? { observedTargets: source.observedTargets.map((target) => ({ ...target })) } : {}),
      ...(source.importMode ? { importMode: source.importMode } : {}),
    };
  }

  private originalDisplayNameForSource(source: ManifestFile["sources"][number]): string {
    return deriveDisplayName(source.locator);
  }

  private leafToSummaryLeaf(
    leaf: LockFile["leafInventory"][number],
    sourceTitle: string | undefined,
  ): LeafSummaryRecord {
    const diagnostics = (leaf.diagnostics ?? [])
      .filter((diagnostic) =>
        diagnostic.severity === undefined
        || diagnostic.severity === "warning"
        || diagnostic.severity === "error",
      )
      .map((diagnostic) => diagnostic.message);
    return {
      id: leaf.id,
      sourceId: leaf.sourceId,
      name: leaf.title ?? leaf.name ?? leaf.linkName,
      linkName: leaf.linkName,
      title: leaf.title,
      description: leaf.description,
      ...(leaf.author ? { author: leaf.author } : {}),
      relativePath: leaf.relativePath,
      absolutePath: leaf.absolutePath,
      skillFilePath: leaf.skillFilePath,
      contentHash: leaf.contentHash,
      metadataWarnings: diagnostics,
      ...(sourceTitle ? { sourceTitle } : {}),
      valid: true,
    };
  }

  private resolveHealth(
    invalidLeafCount: number,
    warningCount: number,
    activeTargetCount: number,
    hasLock = false,
    issueCounts: { warning: number; error: number } = { warning: 0, error: 0 },
    isCollectionSource = false,
    availability?: LockFile["sources"][string]["availability"],
  ): HealthStatus {
    if (!hasLock && !isCollectionSource) {
      return "BLOCKED";
    }
    if (availability === "missing" || availability === "blocked") {
      return "BLOCKED";
    }
    if (issueCounts.error > 0) {
      return "BLOCKED";
    }
    if (invalidLeafCount > 0 || warningCount > 0 || issueCounts.warning > 0) {
      return "PARTIAL";
    }
    if (activeTargetCount === 0) {
      return "INACTIVE";
    }
    return "ACTIVE";
  }
}
