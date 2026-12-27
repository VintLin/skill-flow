import type { DeploymentTargetId, SourceBinding } from "@skill-flow/domain/types";

type TargetBinding = Pick<SourceBinding, "enabledTargets" | "enabledTargetsByLeafId">;

export function resolveLeafEnabledTargets(binding: TargetBinding, leafId: string): DeploymentTargetId[] {
  return binding.enabledTargetsByLeafId?.[leafId] ?? binding.enabledTargets;
}

export function bindingTargets(binding?: TargetBinding): DeploymentTargetId[] {
  return binding ? [...new Set([...binding.enabledTargets, ...Object.values(binding.enabledTargetsByLeafId ?? {}).flat()])] : [];
}

export function resolveDesiredLeafIdsForTarget(
  target: DeploymentTargetId, binding: SourceBinding | undefined, sourceLeafIds: readonly string[],
): Set<string> {
  if (!binding) return new Set();
  const selected = binding.selectionMode === "all" ? sourceLeafIds : binding.selectedLeafIds;
  return new Set(selected.filter(id => resolveLeafEnabledTargets(binding, id).includes(target)));
}

function sameTargets(a: string[], b: string[]) {
  return a.length === b.length && a.every(target => b.includes(target));
}

export function applyScopedTargetChange(
  binding: SourceBinding, allSourceLeafIds: readonly string[], scopedLeafIds: readonly string[],
  target: DeploymentTargetId, enabled: boolean,
): SourceBinding {
  const scoped = new Set(scopedLeafIds);
  const change = (targets: string[]) => enabled ? [...new Set([...targets, target])] : targets.filter(t => t !== target);
  const overrides = { ...binding.enabledTargetsByLeafId };
  const all = allSourceLeafIds.every(id => scoped.has(id));
  let defaults = all ? change(binding.enabledTargets) : binding.enabledTargets;
  for (const id of allSourceLeafIds) {
    if (scoped.has(id)) overrides[id] = change(resolveLeafEnabledTargets(binding, id));
  }
  const first = allSourceLeafIds[0];
  const common = first && (overrides[first] ?? defaults);
  if (common && allSourceLeafIds.every(id => sameTargets(overrides[id] ?? defaults, common))) defaults = common;
  for (const [id, targets] of Object.entries(overrides)) {
    if (sameTargets(targets, defaults)) delete overrides[id];
  }
  const result = { ...binding, enabledTargets: defaults };
  if (Object.keys(overrides).length) result.enabledTargetsByLeafId = overrides;
  else delete result.enabledTargetsByLeafId;
  return result;
}

export function applyScopedSelectionChange(
  binding: SourceBinding, allSourceLeafIds: readonly string[], scopedLeafIds: readonly string[],
  selectedScopedLeafIds: readonly string[],
): SourceBinding {
  const selected = new Set(binding.selectionMode === "all" ? allSourceLeafIds : binding.selectedLeafIds);
  const scoped = new Set(scopedLeafIds);
  const requested = new Set(selectedScopedLeafIds);
  for (const id of allSourceLeafIds) {
    if (scoped.has(id)) {
      if (requested.has(id)) selected.add(id);
      else selected.delete(id);
    }
  }
  const all = allSourceLeafIds.length > 0 && allSourceLeafIds.every(id => selected.has(id));
  return { ...binding, selectionMode: all ? "all" : "selected", selectedLeafIds: all ? [] : [...selected] };
}
