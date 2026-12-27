import { randomUUID } from "node:crypto";
import type {
  DraftBinding, ManifestFile, ProjectScope, Result, SourceBinding, VirtualGroupInput, VirtualGroupLeafRef,
  VirtualGroupRecord, WorkflowSummary,
} from "@skill-flow/domain/types";
import type { StateStoreState } from "@skill-flow/storage/state-store";
import { fail, ok } from "@skill-flow/integration/utils/result";
import {
  applyScopedSelectionChange, applyScopedTargetChange, bindingTargets, resolveLeafEnabledTargets,
} from "@skill-flow/core-engine/services/effective-binding-resolver";
import {
  normalizedRelativePath, projectWorkspaceGroups, type ProjectedGroup,
} from "@skill-flow/core-engine/services/group-projection-service";

export function clearGroupRules(manifest: ManifestFile, id: string) {
  for (const rule of Object.values(manifest.groupOwnershipBySourceId ?? {})) {
    if (rule.defaultGroupId === id) delete rule.defaultGroupId;
    for (const [key, owner] of Object.entries(rule.leafOwners ?? {})) {
      if (owner !== id || !rule.leafOwners) continue;
      if (rule.defaultGroupId) rule.leafOwners[key] = null;
      else delete rule.leafOwners[key];
    }
  }
}

export function dissolveGroup(state: StateStoreState, id: string) {
  clearGroupRules(state.manifest, id);
  delete state.manifest.virtualGroups?.[id];
  state.preferences.pinnedSourceIds = state.preferences.pinnedSourceIds.filter(value => value !== id);
  if (!Object.keys(state.manifest.virtualGroups ?? {}).length) {
    delete state.manifest.virtualGroups;
    delete state.manifest.groupOwnershipBySourceId;
  }
}

// Only mutate the caller's private authority snapshot. Persist once after validation.
export function editGroup(state: StateStoreState, input: VirtualGroupInput, append = false): Result<VirtualGroupRecord> {
  const { manifest, lockFile, collections } = state;
  const id = input.groupId ?? `vg_${randomUUID()}`;
  const existing = manifest.virtualGroups?.[id];
  if ((append || input.groupId !== undefined) && !existing?.id) {
    return fail({ code: "VIRTUAL_GROUP_NOT_FOUND", message: `Unknown virtual group '${id}'.` });
  }
  const displayName = (input.displayName ?? existing?.displayName)?.trim();
  if (!displayName) return fail({ code: "INVALID_GROUP_NAME", message: "A group name is required." });
  const now = new Date().toISOString();
  const group = { id, displayName, createdAt: existing?.createdAt ?? now, updatedAt: now };
  const before = projectWorkspaceGroups(manifest, lockFile, collections);
  const previousMissingLeafKeys = new Set<string>();
  for (const [sourceId, rule] of Object.entries(manifest.groupOwnershipBySourceId ?? {})) {
    for (const [key, owner] of Object.entries(rule.leafOwners ?? {})) {
      if (owner !== id) continue;
      const exists = lockFile.leafInventory.some(item => item.valid && item.sourceId === sourceId &&
        normalizedRelativePath(item.relativePath) === normalizedRelativePath(key));
      if (!exists) previousMissingLeafKeys.add(`${sourceId}\0${normalizedRelativePath(key)}`);
    }
  }
  (manifest.virtualGroups ??= {})[id] = group;
  if (!append && (input.wholeSourceIds || input.leafRefs)) clearGroupRules(manifest, id);
  const rules = manifest.groupOwnershipBySourceId ??= {};
  const valid = new Set(manifest.sources.filter(source =>
    source.kind !== "collection" && source.ownership !== "external" &&
    lockFile.sources[source.id]?.ownership !== "external").map(source => source.id));
  const invalid = (sourceId: string) => fail<VirtualGroupRecord>({
    code: "INVALID_GROUP_MEMBER", message: `Expected a managed source or skill in '${sourceId}'.`,
  });
  for (const sourceId of input.wholeSourceIds ?? []) {
    if (!valid.has(sourceId)) return invalid(sourceId);
    const existingRule = rules[sourceId];
    if (input.includeExceptions) {
      rules[sourceId] = { defaultGroupId: id };
    } else if (!append && existingRule?.leafOwners) {
      // Clear stale origin exclusions (null) on full upsert; explicitOriginLeafRefs below re-asserts active ones.
      const keptLeafOwners = Object.fromEntries(
        Object.entries(existingRule.leafOwners).filter(([, owner]) => owner !== null),
      );
      rules[sourceId] = {
        ...existingRule,
        ...(Object.keys(keptLeafOwners).length ? { leafOwners: keptLeafOwners } : {}),
        defaultGroupId: id,
      };
      if (!Object.keys(keptLeafOwners).length) delete rules[sourceId].leafOwners;
    } else {
      rules[sourceId] = { ...existingRule, defaultGroupId: id };
    }
  }
  function assign(ref: VirtualGroupLeafRef, owner: string | null) {
    const { sourceId, leafId, relativePath } = ref;
    if (!valid.has(sourceId) || (!leafId && !relativePath)) return false;
    const leaf = lockFile.leafInventory.find(item => item.valid && item.sourceId === sourceId &&
      (leafId === undefined || item.id === leafId) &&
      (relativePath === undefined || normalizedRelativePath(item.relativePath) === normalizedRelativePath(relativePath)));
    if (!leaf) {
      if (owner === id && relativePath !== undefined) {
        const normalized = normalizedRelativePath(relativePath);
        if (previousMissingLeafKeys.has(`${sourceId}\0${normalized}`)) {
          const rule = rules[sourceId] ??= {};
          rule.leafOwners = { ...rule.leafOwners, [normalized]: id };
          return true;
        }
      }
      return false;
    }
    const key = normalizedRelativePath(leaf.relativePath);
    const rule = rules[sourceId] ??= {};
    if (owner === id && rule.defaultGroupId === id) {
      if (rule.leafOwners) {
        delete rule.leafOwners[key];
        if (!Object.keys(rule.leafOwners).length) delete rule.leafOwners;
      }
    } else {
      rule.leafOwners = { ...rule.leafOwners, [key]: owner };
    }
    return true;
  }
  for (const ref of input.leafRefs ?? []) if (!assign(ref, id)) return invalid(ref.sourceId);
  for (const ref of input.explicitOriginLeafRefs ?? []) if (!assign(ref, null)) return invalid(ref.sourceId);
  const after = projectWorkspaceGroups(manifest, lockFile, collections);
  const current = after.find(item => item.id === id);
  if (!current?.leafs.length && !current?.missingLeafRefs.length &&
      !current?.sources.some(source => source.availability === "missing")) {
    return fail({ code: "EMPTY_VIRTUAL_GROUP", message: "Select at least one skill or dissolve the group." });
  }
  const warnings = [];
  for (const other of after) {
    if (other.kind !== "virtual-group" || other.id === id || other.leafs.length || other.missingLeafRefs.length) continue;
    if (before.some(item => item.id === other.id && item.leafs.length)) {
      dissolveGroup(state, other.id);
      warnings.push({ code: "VIRTUAL_GROUP_DISSOLVED", message: `Dissolved empty group '${other.displayName}'.` });
    }
  }
  return ok(group, warnings);
}

export function manifestForScope(state: StateStoreState, scope: ProjectScope): ManifestFile {
  if (scope.kind === "global") return state.manifest;
  const drafts = state.preferences.projectSourceDrafts[scope.projectId] ?? {};
  const bindings: ManifestFile["bindings"] = {};
  for (const { id } of state.manifest.sources) {
    const draft = drafts[id];
    bindings[id] = { sourceId: id, selectionMode: "selected",
      selectedLeafIds: draft?.selectedLeafIds ?? [], enabledTargets: draft?.enabledTargets ?? [],
      ...(draft?.enabledTargetsByLeafId ? { enabledTargetsByLeafId: draft.enabledTargetsByLeafId } : {}),
      ...(draft?.directLeafIdsByTarget ? { directLeafIdsByTarget: draft.directLeafIdsByTarget } : {}) };
  }
  return { ...state.manifest, bindings };
}

export function projectedBindings(manifest: ManifestFile, group: ProjectedGroup): WorkflowSummary["bindings"] {
  const selectedLeafIds: string[] = [];
  const targets: WorkflowSummary["bindings"]["targets"] = {};
  const direct: Record<string, string[]> = {};
  const enabledCount = new Map<string, number>();
  const targetsBySource = new Map<string, string[]>();
  const selectedBySource = new Map<string, Set<string>>();
  for (const leaf of group.leafs) {
    const binding = manifest.bindings[leaf.sourceId];
    if (!binding) continue;
    if (!targetsBySource.has(leaf.sourceId)) {
      targetsBySource.set(leaf.sourceId, bindingTargets(binding));
      selectedBySource.set(leaf.sourceId, new Set(binding.selectedLeafIds));
    }
    const selected = binding.selectionMode === "all" || selectedBySource.get(leaf.sourceId)!.has(leaf.id);
    if (selected) selectedLeafIds.push(leaf.id);
    for (const target of targetsBySource.get(leaf.sourceId)!) {
      const summary = targets[target] ??= { enabled: false, leafIds: [] };
      if (binding.directLeafIdsByTarget?.[target]?.includes(leaf.id)) (direct[target] ??= []).push(leaf.id);
      if (!resolveLeafEnabledTargets(binding, leaf.id).includes(target)) continue;
      enabledCount.set(target, (enabledCount.get(target) ?? 0) + 1);
      summary.enabled = true;
      if (selected) summary.leafIds.push(leaf.id);
    }
  }
  for (const [target, value] of Object.entries(targets)) {
    if (value) value.selectionState = !value.enabled ? "none" : enabledCount.get(target) === group.leafs.length ? "all" : "partial";
  }
  const enabledTargetsByLeafId: Record<string, string[]> = {};
  if (Object.values(targets).some(target => target?.selectionState === "partial")) {
    const enabled = Object.values(targets).filter(target => target?.enabled).length;
    for (const leaf of group.leafs) {
      const binding = manifest.bindings[leaf.sourceId];
      const actual = binding ? resolveLeafEnabledTargets(binding, leaf.id) : [];
      if (actual.length !== enabled) enabledTargetsByLeafId[leaf.id] = [...actual];
    }
  }
  return { selectedLeafIds, resolvedSelectedLeafCount: selectedLeafIds.length, targets,
    ...(Object.keys(enabledTargetsByLeafId).length ? { enabledTargetsByLeafId } : {}),
    ...(Object.keys(direct).length ? { directLeafIdsByTarget: direct } : {}) };
}

export function editProjectedDraft(
  manifest: ManifestFile, state: StateStoreState, group: ProjectedGroup, draft: DraftBinding,
): string[] {
  const bySource = new Map<string, string[]>();
  for (const leaf of group.leafs) {
    const ids = bySource.get(leaf.sourceId) ?? [];
    ids.push(leaf.id);
    bySource.set(leaf.sourceId, ids);
  }
  const previous = projectedBindings(manifest, group);
  const previousSelection = new Set(previous.selectedLeafIds);
  const selectionChanged = draft.selectedLeafIds.length !== previousSelection.size ||
    draft.selectedLeafIds.some(leafId => !previousSelection.has(leafId));
  const targets = new Set([...Object.keys(previous.targets), ...bindingTargets(draft)]);
  for (const [id, ids] of bySource) {
    const all = state.lockFile.sources[id]!.leafIds;
    const current: SourceBinding = manifest.bindings[id] ?? {
      sourceId: id, enabledTargets: [], selectedLeafIds: [], selectionMode: "selected",
    };
    let next = applyScopedSelectionChange(current, all, ids, draft.selectedLeafIds);
    for (const target of targets) {
      const enabled = draft.enabledTargets.includes(target);
      // A full draft from a selection-only edit must not flatten mixed targets.
      if (!draft.enabledTargetsByLeafId && previous.targets[target]?.selectionState === "partial" && enabled &&
          (draft.directLeafIdsByTarget || selectionChanged)) continue;
      if (draft.enabledTargetsByLeafId) {
        for (const on of [true, false]) {
          const subset = ids.filter(leafId => resolveLeafEnabledTargets(draft, leafId).includes(target) === on);
          if (subset.length) next = applyScopedTargetChange(next, all, subset, target, on);
        }
      } else next = applyScopedTargetChange(next, all, ids, target, enabled);
    }
    if (draft.directLeafIdsByTarget) {
      const direct = { ...current.directLeafIdsByTarget };
      for (const target of new Set([...Object.keys(direct), ...Object.keys(draft.directLeafIdsByTarget)])) {
        direct[target] = [...(direct[target] ?? []).filter(leafId => !ids.includes(leafId)),
          ...(draft.directLeafIdsByTarget[target] ?? []).filter(leafId => ids.includes(leafId))];
      }
      next.directLeafIdsByTarget = direct;
    }
    manifest.bindings[id] = next;
  }
  return [...bySource.keys()];
}

export function draftForGroup(manifest: ManifestFile, group: ProjectedGroup): DraftBinding {
  const binding = projectedBindings(manifest, group);
  const enabledTargets = Object.keys(binding.targets).filter(target => binding.targets[target]?.enabled);
  return { enabledTargets, selectedLeafIds: binding.selectedLeafIds,
    ...(binding.enabledTargetsByLeafId ? { enabledTargetsByLeafId: binding.enabledTargetsByLeafId } : {}),
    ...(binding.directLeafIdsByTarget ? { directLeafIdsByTarget: binding.directLeafIdsByTarget } : {}) };
}

export function copyGroupTarget(manifest: ManifestFile, group: ProjectedGroup, from: string, to: string, fillOnly: boolean) {
  const draft = draftForGroup(manifest, group);
  const targets: Record<string, string[]> = {};
  let changed = false;
  for (const leaf of group.leafs) {
    const current = resolveLeafEnabledTargets(draft, leaf.id);
    const enabled = current.includes(from) || (fillOnly && current.includes(to));
    changed ||= enabled !== current.includes(to);
    targets[leaf.id] = enabled ? [...new Set([...current, to])] : current.filter(target => target !== to);
  }
  return changed ? { ...draft, enabledTargetsByLeafId: targets } : undefined;
}

export function projectDraftsForCards(state: StateStoreState, drafts: Record<string, Record<string, DraftBinding>>) {
  if (!state.manifest.virtualGroups && !Object.values(state.preferences.projectSourceDrafts)
    .some(project => Object.values(project).some(draft => draft.enabledTargetsByLeafId))) return drafts;
  const groups = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections);
  for (const [projectId, project] of Object.entries(drafts)) {
    const manifest = manifestForScope(state, { kind: "project", projectId });
    const real = state.preferences.projectSourceDrafts[projectId] ?? {};
    for (const group of groups) {
      if (group.kind !== "virtual-group" && !group.movedOutGroups.length && !real[group.id]?.enabledTargetsByLeafId) continue;
      const latest = group.leafs.map(leaf => real[leaf.sourceId]?.updatedAt ?? "").sort().at(-1);
      if (latest) project[group.id] = { ...draftForGroup(manifest, group), expectedUpdatedAt: latest };
    }
  }
  return drafts;
}
