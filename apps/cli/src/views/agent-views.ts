import type { WorkflowSummary } from "@skill-flow/domain/types";

export const LIST_ITEM_FIELDS = [
  "id",
  "name",
  "kind",
  "ownership",
  "health",
  "selectedSkillCount",
  "skillCount",
  "targets",
  "pinned",
  "updatedAt",
  "locator",
  "warningCount",
] as const;

export type ListItemField = (typeof LIST_ITEM_FIELDS)[number];

export type CompactListItemView = {
  id: string;
  name: string;
  kind: string;
  ownership: string;
  health: string;
  selectedSkillCount: number;
  skillCount: number;
  targets: string[];
  pinned: boolean;
  updatedAt?: string;
  locator?: string;
  warningCount: number;
};

export const INSPECT_SKILL_FIELDS = [
  "sourceId",
  "sourceTitle",
  "id",
  "name",
  "title",
  "relativePath",
  "valid",
  "selected",
  "description",
  "absolutePath",
  "skillFilePath",
  "contentHash",
] as const;

export type InspectSkillField = (typeof INSPECT_SKILL_FIELDS)[number];

export function toCompactListItem(
  summary: WorkflowSummary,
  pinnedSourceIds: ReadonlySet<string>,
  options?: { includeLocator?: boolean },
): CompactListItemView {
  const enabledTargets = Object.entries(summary.bindings.targets)
    .filter(([, binding]) => binding?.enabled)
    .map(([target]) => target);
  return {
    id: summary.source.id,
    name: summary.source.displayName,
    kind: summary.source.kind,
    ownership: summary.source.ownership ?? "managed",
    health: summary.health,
    selectedSkillCount: summary.bindings.resolvedSelectedLeafCount,
    skillCount: summary.leafs.length,
    targets: enabledTargets,
    pinned: pinnedSourceIds.has(summary.source.id),
    ...(summary.lock?.updatedAt ? { updatedAt: summary.lock.updatedAt } : {}),
    ...(options?.includeLocator ? { locator: summary.source.locator } : {}),
    warningCount: summary.issueCounts?.warning ?? 0,
  };
}

export function filterWorkflowSummaries(
  summaries: WorkflowSummary[],
  filters: {
    status?: string | undefined;
    target?: string | undefined;
    kind?: string | undefined;
  },
): WorkflowSummary[] {
  let filtered = summaries;
  if (filters.status) {
    const expected = filters.status.toUpperCase();
    filtered = filtered.filter((summary) => summary.health.toUpperCase() === expected);
  }
  if (filters.target) {
    const target = filters.target.trim();
    filtered = filtered.filter((summary) => Boolean(summary.bindings.targets[target]?.enabled));
  }
  if (filters.kind) {
    const kind = filters.kind.trim().toLowerCase();
    filtered = filtered.filter((summary) => summary.source.kind.toLowerCase() === kind);
  }
  return filtered;
}

export function parseFieldsOption<T extends string>(
  raw: string | undefined,
  allowedFields: readonly T[],
): { ok: true; fields?: T[] } | { ok: false; message: string } {
  if (!raw) return { ok: true };
  const requested = raw
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);
  if (requested.length === 0) {
    return { ok: true };
  }
  const allowed = new Set<string>(allowedFields);
  const invalid = requested.filter((field) => !allowed.has(field));
  if (invalid.length > 0) {
    return {
      ok: false,
      message: `Unknown --fields value(s): ${invalid.join(", ")}. Allowed fields: ${allowedFields.join(", ")}`,
    };
  }
  return { ok: true, fields: requested as T[] };
}

export function projectRecordFields<T extends Record<string, unknown>>(
  record: T,
  fields: readonly string[] | undefined,
): Partial<T> {
  if (!fields || fields.length === 0) {
    return record;
  }
  const projected: Record<string, unknown> = {};
  for (const field of fields) {
    if (field in record) {
      projected[field] = record[field];
    }
  }
  return projected as Partial<T>;
}

export function parsePositiveIntOption(
  raw: string | undefined,
  flagName: string,
): { ok: true; value?: number } | { ok: false; message: string } {
  if (raw === undefined) return { ok: true };
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed <= 0) {
    return {
      ok: false,
      message: `${flagName} must be a positive integer.`,
    };
  }
  return { ok: true, value: parsed };
}

export function applyLimit<T>(
  items: T[],
  limit: number | undefined,
): { items: T[]; total: number; truncated: boolean } {
  const total = items.length;
  if (limit === undefined || total <= limit) {
    return { items, total, truncated: false };
  }
  return {
    items: items.slice(0, limit),
    total,
    truncated: true,
  };
}
