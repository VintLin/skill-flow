import path from "node:path";
import type {
  CollectionsFile, LeafRecord, LockFile, ManifestFile, SourceKind, VirtualGroupSource, WorkflowSummary,
} from "@skill-flow/domain/types";

export function normalizedRelativePath(value: string) {
  return path.posix.normalize(value.replaceAll("\\", "/")).replace(/\/$/, "") || ".";
}

export function resolveLeafGroupOwner(sourceId: string, relativePath: string, manifest: ManifestFile): string | null {
  const rule = manifest.groupOwnershipBySourceId?.[sourceId];
  const owner = rule?.leafOwners?.[normalizedRelativePath(relativePath)];
  if (owner === null) return null;
  if (owner && Object.hasOwn(manifest.virtualGroups ?? {}, owner)) return owner;
  const fallback = rule?.defaultGroupId;
  return fallback && Object.hasOwn(manifest.virtualGroups ?? {}, fallback) ? fallback : null;
}

export type ProjectedGroup = {
  id: string;
  kind: SourceKind;
  displayName: string;
  leafs: LeafRecord[];
  sources: VirtualGroupSource[];
  movedOutGroups: NonNullable<WorkflowSummary["movedOutGroups"]>;
  missingLeafRefs: Array<{ sourceId: string; relativePath: string }>;
};

export function buildVirtualGroupCatalog(manifest: ManifestFile, lock: LockFile, collections: CollectionsFile) {
  const legacyCollections = Object.values(collections.collections);
  const hidden = new Set(legacyCollections.flatMap(c => c.hiddenSourceIds));
  const bySource = new Map<string, LeafRecord[]>();
  for (const leaf of lock.leafInventory) {
    if (!leaf.valid) continue;
    const list = bySource.get(leaf.sourceId) ?? [];
    list.push(leaf);
    bySource.set(leaf.sourceId, list);
  }
  const sources = manifest.sources.filter(source => source.kind !== "collection").map(source => {
    const sourceLock = lock.sources[source.id];
    const eligible = source.ownership !== "external" && sourceLock?.ownership !== "external";
    const rule = eligible ? manifest.groupOwnershipBySourceId?.[source.id] : undefined;
    const leafs = (bySource.get(source.id) ?? []).map(leaf => ({
      ...leaf,
      ownerGroupId: eligible ? resolveLeafGroupOwner(source.id, leaf.relativePath, manifest) : null,
    }));
    const assignedLeafCount = leafs.filter(leaf => leaf.ownerGroupId).length;
    return {
      sourceId: source.id, displayName: source.displayName, kind: source.kind, locator: source.locator,
      ...(source.localMode ? { localMode: source.localMode } : {}),
      ...(sourceLock?.availability ? { availability: sourceLock.availability } : {}),
      ...(sourceLock?.localPath ? { checkoutPath: sourceLock.localPath } : {}),
      isHiddenInHome: hidden.has(source.id) || (assignedLeafCount > 0 && assignedLeafCount === leafs.length)
        || (leafs.length === 0 && Boolean(rule)),
      totalLeafCount: leafs.length, assignedLeafCount, eligible, leafs, rule,
    };
  });
  return { virtualGroups: Object.values(manifest.virtualGroups ?? {}), sources, legacyCollections };
}

export function projectWorkspaceGroups(manifest: ManifestFile, lock: LockFile, collections: CollectionsFile, includeHiddenId?: string): ProjectedGroup[] {
  const catalog = buildVirtualGroupCatalog(manifest, lock, collections);
  const groups = new Map<string, ProjectedGroup>();
  for (const group of catalog.virtualGroups) {
    groups.set(group.id, { id: group.id, displayName: group.displayName, kind: "virtual-group",
      leafs: [], sources: [], movedOutGroups: [], missingLeafRefs: [] });
  }
  const originals = new Map<string, ProjectedGroup>();
  for (const { leafs, rule, eligible, ...meta } of catalog.sources) {
    const original: ProjectedGroup = {
      id: meta.sourceId, kind: meta.kind, displayName: meta.displayName,
      leafs: [], sources: [], movedOutGroups: [], missingLeafRefs: [],
    };
    const counts = new Map<string, number>();
    const paths = new Set<string>();
    for (const { ownerGroupId, ...leaf } of leafs) {
      paths.add(normalizedRelativePath(leaf.relativePath));
      if (!ownerGroupId) original.leafs.push(leaf);
      else {
        groups.get(ownerGroupId)!.leafs.push(leaf);
        counts.set(ownerGroupId, (counts.get(ownerGroupId) ?? 0) + 1);
      }
    }
    for (const [groupId, count] of counts) {
      original.movedOutGroups.push({ groupId, displayName: groups.get(groupId)!.displayName, count });
    }
    if (rule?.defaultGroupId && !counts.has(rule.defaultGroupId)) counts.set(rule.defaultGroupId, 0);
    for (const [relativePath, owner] of Object.entries(rule?.leafOwners ?? {})) {
      if (!owner || paths.has(relativePath)) continue;
      groups.get(owner)?.missingLeafRefs.push({ sourceId: meta.sourceId, relativePath });
      if (!counts.has(owner)) counts.set(owner, 0);
    }
    for (const [id, assignedLeafCount] of counts) {
      groups.get(id)?.sources.push({ ...meta, assignedLeafCount, isWholeSource: rule?.defaultGroupId === id });
    }
    if (!meta.isHiddenInHome || original.id === includeHiddenId) originals.set(original.id, original);
  }
  for (const collection of catalog.legacyCollections) {
    originals.set(collection.id, {
      id: collection.id, displayName: collection.displayName, kind: "collection",
      leafs: lock.leafInventory.filter(leaf => leaf.valid && leaf.sourceId === collection.id),
      sources: [], movedOutGroups: [], missingLeafRefs: [],
    });
  }
  const visibleGroups = [...groups.values()].filter(group =>
    group.id === includeHiddenId
    || group.leafs.length > 0
    || group.missingLeafRefs.length > 0
    || group.sources.some(source => source.availability === "missing" || source.availability === "blocked"),
  );
  return [...manifest.sources.flatMap(source => originals.get(source.id) ?? []), ...visibleGroups];
}
