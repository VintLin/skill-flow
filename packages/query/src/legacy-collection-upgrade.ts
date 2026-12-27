import fs from "node:fs/promises";
import path from "node:path";
import { randomUUID } from "node:crypto";
import type { LeafRecord, ManifestFile, ProjectScope, Result, VirtualGroupRecord } from "@skill-flow/domain/types";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import { hashDirectory, isPathInside, pathExists } from "@skill-flow/integration/utils/fs";
import { fail, ok } from "@skill-flow/integration/utils/result";
import { InventoryService } from "@skill-flow/core-engine/services/inventory-service";
import { normalizedRelativePath } from "@skill-flow/core-engine/services/group-projection-service";
import { applyScopedSelectionChange, applyScopedTargetChange, bindingTargets, resolveLeafEnabledTargets } from "@skill-flow/core-engine/services/effective-binding-resolver";
import type { DeploymentReconciler } from "./deployment-reconciler.js";
import { commitGroupDeployment, type GroupBatch } from "./group-deployment.js";
import { editGroup, manifestForScope } from "./virtual-groups.js";

type MemberPreview = {
  snapshotLeafId: string;
  sourceId: string;
  relativePath: string;
  action: "live-reference" | "local-copy";
  leafId?: string;
};
type Preview = {
  collectionId: string;
  displayName: string;
  collectionKind: "merge" | "create";
  members: MemberPreview[];
  liveReferenceCount: number;
  localCopyCount: number;
};

export async function previewUpgrade(state: StateStoreState | undefined, id: string): Promise<Result<Preview>> {
  const collection = state?.collections.collections[id];
  if (!state || !collection?.members?.length || !state.manifest.sources.some(source => source.id === id && source.kind === "collection")) {
    return fail({ code: "COLLECTION_NOT_FOUND", message: `No frozen collection '${id}'.` });
  }
  const members: MemberPreview[] = [];
  for (const { origin, snapshot } of collection.members) {
    const source = state.manifest.sources.find(source => source.id === origin.sourceId &&
      source.kind !== "collection" && source.ownership !== "external");
    const lock = state.lockFile.sources[origin.sourceId];
    const relativePath = normalizedRelativePath(origin.repoPath);
    const leaf = source && lock && lock.ownership !== "external" &&
      (lock.canonicalLocator === origin.canonicalLocator || source.canonicalLocator === origin.canonicalLocator) &&
      state.lockFile.leafInventory.find(leaf =>
      leaf.sourceId === source.id && leaf.valid && normalizedRelativePath(leaf.relativePath) === relativePath);
    const frozen = state.lockFile.leafInventory.find(item => item.sourceId === id && item.id === snapshot.leafId);
    const edited = frozen && await hashDirectory(frozen.absolutePath, { symlinkPolicy: "preserve-safe" })
      .then(hash => hash !== snapshot.contentHash, () => true);
    const live = !edited && leaf && await pathExists(leaf.skillFilePath) ? leaf : undefined;
    members.push({ snapshotLeafId: snapshot.leafId, sourceId: origin.sourceId, relativePath,
      ...(live ? { action: "live-reference", leafId: live.id } : { action: "local-copy" }) });
  }
  const localCopyCount = members.filter(member => member.action === "local-copy").length;
  return ok({ collectionId: id, displayName: collection.displayName, members, localCopyCount,
    liveReferenceCount: members.length - localCopyCount, collectionKind: collection.hiddenSourceIds.length ? "merge" : "create" });
}

async function validateRoot(root: string, id: string, checkout: string) {
  if (!id || path.basename(id) !== id || id === "." || id === "..") throw new Error("Invalid collection id.");
  const expected = [path.resolve(root, "source/collection", id), path.resolve(root, "collections", id)];
  const realRoot = await fs.realpath(root);
  const resolved = path.resolve(checkout);
  if (!expected.includes(resolved) || await fs.realpath(resolved) !== path.join(realRoot, path.relative(root, resolved))) {
    throw new Error("Refusing to retire a collection outside its managed directory.");
  }
}

async function recoverLocalCopy(
  state: StateStoreState, root: string, snapshot: LeafRecord, created: string[],
): Promise<LeafRecord> {
  const id = `recovered-${randomUUID()}`;
  const parent = path.join(root, "source/local");
  await fs.mkdir(parent, { recursive: true });
  if (await fs.realpath(parent) !== path.join(await fs.realpath(root), "source/local")) {
    throw new Error("Unsafe Local Copy root.");
  }
  const localPath = path.join(parent, id);
  await fs.mkdir(localPath);
  created.push(localPath);
  const hash = await hashDirectory(snapshot.absolutePath, { symlinkPolicy: "preserve-safe" });
  await fs.cp(snapshot.absolutePath, localPath, { recursive: true, verbatimSymlinks: true });
  const scan = await new InventoryService().scanSource(id, localPath, snapshot.linkName, { scanMode: "local-workspace" });
  const leaf = scan.leafs.find(item => item.relativePath === ".");
  if (!leaf || leaf.contentHash !== hash) throw new Error(`Cannot verify Local Copy for ${snapshot.id}.`);
  const now = new Date().toISOString();
  state.manifest.sources.push({ id, kind: "local", localMode: "copy", ownership: "managed", enabled: true,
    locator: localPath, canonicalLocator: localPath, displayName: leaf.title, createdAt: now, updatedAt: now });
  state.lockFile.sources[id] = { sourceId: id, localPath, canonicalLocator: localPath, localMode: "copy",
    ownership: "managed", leafIds: [leaf.id], revision: { provider: "local", capturedAt: now, contentHash: hash } };
  state.lockFile.leafInventory.push(leaf);
  state.manifest.bindings[id] = { sourceId: id, enabledTargets: [], selectedLeafIds: [], selectionMode: "selected" };
  return leaf;
}

function mergeBindings(state: StateStoreState, manifest: ManifestFile, id: string, mapped: Map<string, LeafRecord>) {
  const frozen = manifest.bindings[id];
  if (!frozen) throw new Error("Missing frozen binding.");
  for (const [snapshotId, leaf] of mapped) {
    if (frozen.selectionMode !== "all" && !frozen.selectedLeafIds.includes(snapshotId)) continue;
    const current = manifest.bindings[leaf.sourceId]!;
    const all = state.lockFile.sources[leaf.sourceId]!.leafIds;
    const wasSelected = current.selectionMode === "all" || current.selectedLeafIds.includes(leaf.id);
    const targets = new Set([...resolveLeafEnabledTargets(frozen, snapshotId),
      ...(wasSelected ? resolveLeafEnabledTargets(current, leaf.id) : [])]);
    let next = applyScopedSelectionChange(current, all, [leaf.id], [leaf.id]);
    for (const target of new Set([...bindingTargets(current), ...targets])) {
      next = applyScopedTargetChange(next, all, [leaf.id], target, targets.has(target));
      if (frozen.directLeafIdsByTarget?.[target]?.includes(snapshotId)) {
        const direct = next.directLeafIdsByTarget ??= {};
        direct[target] = [...new Set([...direct[target] ?? [], leaf.id])];
      }
    }
    manifest.bindings[leaf.sourceId] = next;
  }
  manifest.bindings[id] = { sourceId: id, selectionMode: "selected", selectedLeafIds: [], enabledTargets: [] };
}

export async function upgradeCollection(
  store: StateStore, reconciler: DeploymentReconciler, id: string,
  plan: (state: StateStoreState, manifest: ManifestFile, sourceIds: string[], scope: ProjectScope) => Promise<Result<GroupBatch>>,
): Promise<Result<{ group: VirtualGroupRecord; recoveredSourceIds: string[] }>> {
  const state = await store.readState();
  const preview = await previewUpgrade(state, id);
  if (!preview.ok) return fail(preview.errors, preview.warnings);
  const { manifest, lockFile, preferences } = state;
  const created: string[] = [];
  const recoveredSourceIds: string[] = [];
  let committed = false;
  try {
    const root = lockFile.sources[id]!.localPath;
    await validateRoot(store.rootPath, id, root);
    const mapped = new Map<string, LeafRecord>();
    for (const member of preview.data.members) {
      const snapshot = lockFile.leafInventory.find(leaf => leaf.sourceId === id && leaf.id === member.snapshotLeafId);
      if (!snapshot || !isPathInside(await fs.realpath(root), await fs.realpath(snapshot.absolutePath)) ||
          (await fs.lstat(snapshot.absolutePath)).isSymbolicLink()) throw new Error("Missing or unsafe frozen member.");
      const live = member.leafId ? lockFile.leafInventory.find(item => item.id === member.leafId) : undefined;
      const leaf = live ?? await recoverLocalCopy(state, store.rootPath, snapshot, created);
      if (!live) recoveredSourceIds.push(leaf.sourceId);
      mapped.set(snapshot.id, leaf);
    }
    const edited = editGroup(state, { displayName: preview.data.displayName,
      leafRefs: [...mapped.values()].map(leaf => ({ sourceId: leaf.sourceId, leafId: leaf.id })) });
    if (!edited.ok) return fail(edited.errors, edited.warnings);
    const ids = [...new Set([id, ...[...mapped.values()].map(leaf => leaf.sourceId)])];
    const projects = new Set(Object.keys(preferences.projectSourceDrafts).filter(key => preferences.projectSourceDrafts[key]?.[id]));
    for (const item of lockFile.projections) if (item.sourceId === id && item.projectId) projects.add(item.projectId);
    const scopes: ProjectScope[] = [{ kind: "global" }, ...[...projects].map(projectId => ({ kind: "project" as const, projectId }))];
    const batches: GroupBatch[] = [];
    for (const scope of scopes) {
      const scoped = manifestForScope(state, scope);
      mergeBindings(state, scoped, id, mapped);
      if (scope.kind === "project") {
        const drafts = preferences.projectSourceDrafts[scope.projectId] ??= {};
        for (const sourceId of ids.slice(1)) {
          const { selectionMode, ...binding } = scoped.bindings[sourceId]!;
          drafts[sourceId] = { ...binding, updatedAt: new Date().toISOString(),
            selectedLeafIds: selectionMode === "all" ? lockFile.sources[sourceId]!.leafIds : binding.selectedLeafIds };
        }
        delete drafts[id];
      }
      const planned = await plan(state, scoped, ids, scope);
      if (!planned.ok) return fail(planned.errors, planned.warnings);
      const members = new Set([...mapped.keys(), ...[...mapped.values()].map(leaf => leaf.id)]);
      planned.data.plan.actions = planned.data.plan.actions.filter(action => members.has(action.leafId));
      for (const leaf of mapped.values()) {
        const binding = scoped.bindings[leaf.sourceId]!;
        if (binding.selectionMode !== "all" && !binding.selectedLeafIds.includes(leaf.id)) continue;
        for (const target of resolveLeafEnabledTargets(binding, leaf.id)) {
          const direct = planned.data.plan.actions.some(action => action.target === target &&
            action.leafId === leaf.id && action.kind !== "remove" && action.kind !== "blocked");
          const routed = planned.data.routerPlan?.projections.some(entry => entry.target === target &&
            entry.routedSkills.some(skill => skill.leafId === leaf.id));
          if (!direct && !routed) throw new Error(`No valid deployment for ${leaf.id} on ${target}.`);
        }
      }
      batches.push(planned.data);
    }
    const result = await commitGroupDeployment(store, reconciler, state, batches, () => {
      manifest.sources = manifest.sources.filter(source => source.id !== id);
      delete manifest.bindings[id];
      delete lockFile.sources[id];
      lockFile.leafInventory = lockFile.leafInventory.filter(leaf => leaf.sourceId !== id);
      lockFile.projections = lockFile.projections.filter(item => item.sourceId !== id);
      delete state.collections.collections[id];
      preferences.pinnedSourceIds = preferences.pinnedSourceIds.map(key => key === id ? edited.data.id : key);
    });
    if (!result.ok) return fail(result.errors, result.warnings);
    committed = true;
    const warnings = [...edited.warnings, ...result.warnings];
    try {
      await fs.rm(root, { recursive: true });
    } catch (error) {
      warnings.push({ code: "COLLECTION_CLEANUP_FAILED", message: String(error) });
    }
    return ok({ group: edited.data, recoveredSourceIds }, warnings);
  } catch (error) {
    return fail({ code: "COLLECTION_UPGRADE_FAILED", message: String(error) });
  } finally {
    if (!committed) {
      for (const dir of created) await fs.rm(dir, { recursive: true, force: true });
    }
  }
}
