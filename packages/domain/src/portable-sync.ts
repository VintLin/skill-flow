import crypto from "node:crypto";
import path from "node:path";
import {
  assertSafeAiProviderEndpoint,
  type AiFeatureBindings,
  type AiProviderKind,
} from "./ai.js";
import type {
  DeploymentTargetId,
  LocalSourceMode,
  SkillRouterPreferences,
  SkillUpdateAutomationPolicy,
  TargetStrategyOverride,
} from "./types.js";

export const PORTABLE_STATE_SCHEMA_VERSION = 2 as const;
export const LOCAL_SYNC_STATE_SCHEMA_VERSION = 1 as const;
export const DEFAULT_TOMBSTONE_RETENTION_DAYS = 90;

export const PORTABLE_SYNC_SOURCE_KINDS = ["git", "clawhub", "local"] as const;
export type PortableSyncSourceKind = typeof PORTABLE_SYNC_SOURCE_KINDS[number];

/** Safe identifier pattern for syncId values used in split-file bundle paths. */
export const SAFE_SYNC_ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/;

const FORBIDDEN_PORTABLE_KEYS = new Set([
  "migrationGeneration",
  "recentProjects",
  "projectSourceDrafts",
  "projectScopePolicies",
  "customTargets",
  "observedPaths",
  "updateSteps",
  "versionProbe",
  "privateNotesByKey",
  "externalCandidateDispositions",
  "sharedRootPresentations",
  "leafInventory",
  "projections",
  "routerProjections",
  "projectFileEvidence",
  "checkoutPath",
  "localPath",
  "apiKey",
  "apiKeys",
  "secret",
  "secrets",
  "token",
  "tokens",
  "accessToken",
  "refreshToken",
  "password",
  "credentials",
]);

const UNTRUSTED_SCHEME_PATTERN = /^[A-Za-z][A-Za-z0-9+.-]*::|^(?:file|ftp|ftps|git|javascript|data|mailto|tel|blob):/i;
const GENERIC_SCHEME_PATTERN = /^[A-Za-z][A-Za-z0-9+.-]*:\/\//;
const CONTROL_CHAR_PATTERN = /[\u0000-\u001f\u007f]/;
const SCP_GIT_PATTERN = /^git@([A-Za-z0-9.-]+):([^\s]+)$/;
const GITHUB_SHORTHAND_PATTERN = /^([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)$/;
const CLAWHUB_LOCATOR_PATTERN = /^(?:clawhub:)?([A-Za-z0-9][A-Za-z0-9._/-]{0,127})(?:@([^\s@]+))?$/;

export type DesktopTagPreference = {
  title: string;
  accentRawValue: string;
  tagId?: string | null;
};

export type PortableSyncSourceV1 = {
  syncId: string;
  kind: PortableSyncSourceKind;
  localMode?: LocalSourceMode;
  canonicalLocator: string;
  displayName: string;
  enabled: boolean;
  requestedPath?: string;
  originBranch?: string;
  pinnedVersion?: string;
  updatedAt: string;
  updatedByDeviceId: string;
};

export type PortableSyncBindingFieldsUpdatedAt = {
  selectionMode?: string;
  selectedRelativePaths?: string;
  enabledTargets?: string;
  directRelativePathsByTarget?: string;
};

export type PortableSyncBindingV1 = {
  syncId: string;
  selectionMode: "all" | "selected";
  selectedRelativePaths: string[];
  enabledTargets: DeploymentTargetId[];
  enabledTargetsByRelativePath?: Record<string, DeploymentTargetId[]>;
  enabledTargetsByRelativePathUpdatedAt?: Record<string, string>;
  directRelativePathsByTarget?: Partial<Record<DeploymentTargetId, string[]>>;
  fieldsUpdatedAt: PortableSyncBindingFieldsUpdatedAt;
  updatedByDeviceId: string;
};

export type PortableSyncTombstoneV1 = {
  syncId: string;
  entityKind: "source";
  version: number;
  deletedAt: string;
  deletedByDeviceId: string;
};

export type PortableSyncAiProviderV1 = {
  id: string;
  name: string;
  kind: AiProviderKind;
  presetId?: string;
  regionId?: string;
  icon?: string;
  endpoint: string;
  enabled: boolean;
  noKey?: boolean;
  noList?: boolean;
  enabledModels: string[];
  customModels?: string[];
  updatedAt: string;
};

export type PortableSyncAiConfigV1 = {
  providers: PortableSyncAiProviderV1[];
  featureBindings: AiFeatureBindings;
  targetLanguage?: string;
  autoDraftNotesOnImport: boolean;
  enableTagSuggestions: boolean;
  updatedAt: string;
};

export type PortableSyncPreferencesV1 = {
  pinnedSyncIds: string[];
  agentDisplayOrder: DeploymentTargetId[];
  agentDisplayVisibility: Record<string, boolean>;
  groupTagsBySyncId: Record<string, DesktopTagPreference[]>;
  orderedTagKeys: string[];
  tagOrderingMode: "legacy" | "defaultCount" | "custom";
  homeLayout?: "cards" | "listMatrix";
  homeGroupingMode?: "source" | "author";
  aiConfig?: PortableSyncAiConfigV1;
  skillRouter?: SkillRouterPreferences;
  skillUpdateAutomation?: SkillUpdateAutomationPolicy;
  targetStrategyOverrides?: Partial<Record<DeploymentTargetId, TargetStrategyOverride>>;
  fieldsUpdatedAt: Record<string, string>;
};

export type PortableSyncVirtualGroupV2 = {
  id: string;
  displayName: string;
  createdAt: string;
  updatedAt: string;
  updatedByDeviceId: string;
};

export type PortableSyncLeafOwnerV2 = {
  groupId: string | null;
  updatedAt: string;
  updatedByDeviceId: string;
};

export type PortableSyncSourceOwnershipV2 = {
  defaultGroupId?: string | null;
  defaultGroupUpdatedAt?: string;
  defaultGroupUpdatedByDeviceId?: string;
  leafOwners?: Record<string, PortableSyncLeafOwnerV2>;
};

export type VirtualGroupTombstone = Omit<PortableSyncTombstoneV1, "entityKind"> & { entityKind: "virtual-group" };

export type PortableVirtualGroupsV2 = {
  virtualGroups: Record<string, PortableSyncVirtualGroupV2>;
  groupOwnershipBySyncId: Record<string, PortableSyncSourceOwnershipV2>;
  deletedVirtualGroups: Record<string, VirtualGroupTombstone>;
};

export type PortableStateManifestMetaV1 = {
  schemaVersion: 1 | typeof PORTABLE_STATE_SCHEMA_VERSION;
  deviceId: string;
  revision: number;
  exportedAt: string;
  contentDigest: string;
};

type PortableStatePayload = PortableStateManifestMetaV1 & {
  sources: Record<string, PortableSyncSourceV1>;
  bindings: Record<string, PortableSyncBindingV1>;
  tombstones: Record<string, PortableSyncTombstoneV1>;
  preferences: PortableSyncPreferencesV1;
};

export type PortableStateEnvelopeV1 = PortableStatePayload & { schemaVersion: 1 };
export type PortableStateEnvelopeV2 = PortableStatePayload & PortableVirtualGroupsV2 & { schemaVersion: 2 };
export type PortableStateEnvelope = PortableStateEnvelopeV1 | PortableStateEnvelopeV2;

export type LocalSyncStateFile = {
  schemaVersion: typeof LOCAL_SYNC_STATE_SCHEMA_VERSION;
  deviceId: string;
  enabled: boolean;
  lastSyncedRevision: number;
  lastSyncedContentDigest?: string;
  lastSyncedAt?: string;
  syncIdBySourceId: Record<string, string>;
  sourceIdBySyncId: Record<string, string>;
  localPathOverridesBySyncId: Record<string, string>;
  baseSnapshot?: PortableStateEnvelope;
  pendingBaseSnapshot?: PortableStateEnvelope;
};

export type PortableLocatorSanitizeResult =
  | { ok: true; canonicalLocator: string; extractedVersion?: string }
  | { ok: false; code: "UNTRUSTED_PROTOCOL" | "INVALID_LOCATOR"; reason: string };

export class PortableSyncValidationError extends Error {
  constructor(
    readonly code:
      | "PORTABLE_SYNC_SCHEMA_UNSUPPORTED"
      | "PORTABLE_SYNC_INVALID"
      | "PORTABLE_SYNC_FORBIDDEN_FIELD"
      | "PORTABLE_SYNC_UNSAFE_ID",
    message: string,
    readonly fieldPath?: string,
  ) {
    super(message);
    this.name = "PortableSyncValidationError";
  }
}

export function isSafeSyncId(value: unknown): value is string {
  return typeof value === "string" && SAFE_SYNC_ID_PATTERN.test(value);
}

export function assertSafeSyncId(
  value: unknown,
  fieldPath = "syncId",
): asserts value is string {
  if (!isSafeSyncId(value)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_UNSAFE_ID",
      `Invalid or unsafe syncId at ${fieldPath}: expected match for ${SAFE_SYNC_ID_PATTERN.source}.`,
      fieldPath,
    );
  }
}

export function normalizePortableRelativePath(rawPath: string): string {
  const normalized = rawPath.trim().replace(/\\/g, "/").replace(/^\/+/, "").replace(/\/+$/, "");
  if (normalized === "" || normalized === ".") {
    return ".";
  }
  const posixNormalized = path.posix.normalize(normalized);
  if (posixNormalized === ".") {
    return ".";
  }
  return posixNormalized.replace(/^\.\//, "");
}

export function sanitizePortableLocator(
  kind: PortableSyncSourceKind,
  rawLocator: string,
  options: { homeDir?: string } = {},
): PortableLocatorSanitizeResult {
  const trimmed = rawLocator.trim();
  if (!trimmed || CONTROL_CHAR_PATTERN.test(trimmed)) {
    return {
      ok: false,
      code: "INVALID_LOCATOR",
      reason: "Locator must be a non-empty string without control characters.",
    };
  }

  if (UNTRUSTED_SCHEME_PATTERN.test(trimmed)) {
    return {
      ok: false,
      code: "UNTRUSTED_PROTOCOL",
      reason: `Untrusted protocol in locator '${trimmed}'.`,
    };
  }

  if (kind === "git") {
    return sanitizeGitLocator(trimmed);
  }
  if (kind === "clawhub") {
    return sanitizeClawHubLocator(trimmed);
  }
  return sanitizeLocalLocator(trimmed, options.homeDir);
}

function sanitizeGitLocator(trimmed: string): PortableLocatorSanitizeResult {
  if (/^https?:\/\//i.test(trimmed) || /^ssh:\/\//i.test(trimmed)) {
    let parsed: URL;
    try {
      parsed = new URL(trimmed);
    } catch {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Malformed Git URL '${trimmed}'.`,
      };
    }

    if (
      parsed.protocol !== "https:"
      && parsed.protocol !== "http:"
      && parsed.protocol !== "ssh:"
    ) {
      return {
        ok: false,
        code: "UNTRUSTED_PROTOCOL",
        reason: `Unsupported Git protocol '${parsed.protocol}'.`,
      };
    }

    const host = parsed.hostname.toLowerCase();
    if (!host) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: "Git URL is missing a hostname.",
      };
    }

    // Always strip credentials, query strings, and fragments so tokens/passwords never leak.
    parsed.username = "";
    parsed.password = "";
    parsed.search = "";
    parsed.hash = "";

    let pathname = parsed.pathname.replace(/\/+$/, "").replace(/\.git$/i, "");
    if (!pathname || pathname === "/") {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: "Git URL is missing a repository path.",
      };
    }
    if (pathname.split("/").includes("..")) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: "Git URL path must not contain '..' segments.",
      };
    }
    if (host === "github.com") {
      pathname = pathname.toLowerCase();
    }

    const portSegment = parsed.port ? `:${parsed.port}` : "";
    return {
      ok: true,
      canonicalLocator: `${parsed.protocol}//${host}${portSegment}${pathname}`,
    };
  }

  if (GENERIC_SCHEME_PATTERN.test(trimmed)) {
    return {
      ok: false,
      code: "UNTRUSTED_PROTOCOL",
      reason: `Unsupported Git URL scheme in '${trimmed}'.`,
    };
  }

  const scpMatch = trimmed.match(SCP_GIT_PATTERN);
  if (scpMatch) {
    const host = scpMatch[1]?.toLowerCase();
    const rawRepoPath = scpMatch[2];
    if (
      !host
      || !rawRepoPath
      || rawRepoPath.includes("@")
      || rawRepoPath.includes("?")
      || rawRepoPath.includes("#")
    ) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Malformed SSH Git locator '${trimmed}'.`,
      };
    }
    const cleanPath = rawRepoPath
      .replace(/^\/+/, "")
      .replace(/\/+$/, "")
      .replace(/\.git$/i, "");
    if (!cleanPath || cleanPath.split("/").includes("..")) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Invalid SSH Git repository path in '${trimmed}'.`,
      };
    }
    const normalizedPath = host === "github.com" ? cleanPath.toLowerCase() : cleanPath;
    return {
      ok: true,
      canonicalLocator: `git@${host}:${normalizedPath}`,
    };
  }

  // Reject any credentials-like user:pass@host:path form that is not standard git@host:path
  if (trimmed.includes("@") || trimmed.includes(":")) {
    return {
      ok: false,
      code: "UNTRUSTED_PROTOCOL",
      reason: `Unsupported or unsafe Git locator '${trimmed}'.`,
    };
  }

  const shorthandMatch = trimmed.replace(/\/+$/, "").match(GITHUB_SHORTHAND_PATTERN);
  if (shorthandMatch) {
    const owner = shorthandMatch[1];
    const rawRepo = shorthandMatch[2];
    if (
      !owner
      || !rawRepo
      || owner === "."
      || owner === ".."
      || owner === "~"
      || rawRepo === "."
      || rawRepo === ".."
    ) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Invalid GitHub shorthand '${trimmed}'.`,
      };
    }
    const repo = rawRepo.replace(/\.git$/i, "");
    if (!repo) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Invalid GitHub shorthand '${trimmed}'.`,
      };
    }
    return {
      ok: true,
      canonicalLocator: `https://github.com/${owner.toLowerCase()}/${repo.toLowerCase()}`,
    };
  }

  return {
    ok: false,
    code: "INVALID_LOCATOR",
    reason: `Unsupported Git locator '${trimmed}'.`,
  };
}

function sanitizeClawHubLocator(trimmed: string): PortableLocatorSanitizeResult {
  if (GENERIC_SCHEME_PATTERN.test(trimmed)) {
    return {
      ok: false,
      code: "UNTRUSTED_PROTOCOL",
      reason: `Unsupported protocol in ClawHub locator '${trimmed}'.`,
    };
  }
  const match = trimmed.match(CLAWHUB_LOCATOR_PATTERN);
  if (!match) {
    return {
      ok: false,
      code: "INVALID_LOCATOR",
      reason: `Invalid ClawHub locator '${trimmed}'.`,
    };
  }
  const slug = match[1]?.replace(/\/+$/, "");
  const version = match[2]?.trim();
  if (!slug || slug.split("/").includes("..") || slug.startsWith("/")) {
    return {
      ok: false,
      code: "INVALID_LOCATOR",
      reason: `Invalid ClawHub slug in '${trimmed}'.`,
    };
  }
  return {
    ok: true,
    canonicalLocator: `clawhub:${slug.toLowerCase()}`,
    ...(version ? { extractedVersion: version } : {}),
  };
}

function sanitizeLocalLocator(
  trimmed: string,
  homeDir?: string,
): PortableLocatorSanitizeResult {
  if (GENERIC_SCHEME_PATTERN.test(trimmed)) {
    return {
      ok: false,
      code: "UNTRUSTED_PROTOCOL",
      reason: `Local locator must be a filesystem path, not a URL ('${trimmed}').`,
    };
  }

  const posixInput = trimmed.replace(/\\/g, "/");
  if (posixInput === "~") {
    return { ok: true, canonicalLocator: "~" };
  }
  if (posixInput.startsWith("~/")) {
    const rest = path.posix.normalize(posixInput.slice(2)).replace(/\/+$/, "");
    if (rest === "" || rest === ".") {
      return { ok: true, canonicalLocator: "~" };
    }
    if (rest === ".." || rest.startsWith("../")) {
      return {
        ok: false,
        code: "INVALID_LOCATOR",
        reason: `Local path '${trimmed}' escapes home directory via '..'.`,
      };
    }
    return { ok: true, canonicalLocator: `~/${rest}` };
  }

  if (!posixInput.startsWith("/")) {
    return {
      ok: false,
      code: "INVALID_LOCATOR",
      reason: `Local locator must be an absolute path or start with '~/': '${trimmed}'.`,
    };
  }

  const normalizedAbs = path.posix.normalize(posixInput).replace(/\/+$/, "") || "/";
  if (homeDir) {
    const normalizedHome = path.posix.normalize(homeDir.replace(/\\/g, "/")).replace(/\/+$/, "");
    if (normalizedHome && normalizedHome !== "/") {
      if (normalizedAbs === normalizedHome) {
        return { ok: true, canonicalLocator: "~" };
      }
      if (normalizedAbs.startsWith(`${normalizedHome}/`)) {
        const rel = normalizedAbs.slice(normalizedHome.length + 1);
        return { ok: true, canonicalLocator: `~/${rel}` };
      }
    }
  }

  return { ok: true, canonicalLocator: normalizedAbs };
}

/**
 * Computes a stable canonical identity key for deduplicating sources that represent
 * the same upstream or portable local workspace across freshly initialized devices.
 */
export function buildPortableSourceIdentityKey(
  source: Pick<PortableSyncSourceV1, "kind" | "canonicalLocator" | "requestedPath" | "originBranch">,
): string {
  const normalizedLocator = normalizeIdentityLocator(source.kind, source.canonicalLocator);
  const normalizedRequestedPath = source.requestedPath
    ? normalizePortableRelativePath(source.requestedPath)
    : "";
  const normalizedBranch = source.originBranch?.trim() ?? "";
  return `${source.kind}\u0000${normalizedLocator}\u0000${normalizedRequestedPath}\u0000${normalizedBranch}`;
}

function normalizeIdentityLocator(kind: PortableSyncSourceKind, canonicalLocator: string): string {
  if (kind !== "git") {
    return canonicalLocator;
  }
  // Fold HTTPS, SSH URL, and SCP forms of the same Git repository into one canonical key.
  const scpMatch = canonicalLocator.match(SCP_GIT_PATTERN);
  if (scpMatch) {
    const host = scpMatch[1]!.toLowerCase();
    const repoPath = scpMatch[2]!.replace(/^\/+/, "").replace(/\/+$/, "").replace(/\.git$/i, "");
    return `git-host:${host}/${host === "github.com" ? repoPath.toLowerCase() : repoPath}`;
  }
  try {
    const parsed = new URL(canonicalLocator);
    const host = parsed.hostname.toLowerCase();
    const port = parsed.port ? `:${parsed.port}` : "";
    const repoPath = parsed.pathname.replace(/^\/+/, "").replace(/\/+$/, "").replace(/\.git$/i, "");
    return `git-host:${host}${port}/${host === "github.com" ? repoPath.toLowerCase() : repoPath}`;
  } catch {
    return canonicalLocator;
  }
}

export function createEmptyPortablePreferences(
  fieldsUpdatedAt: Record<string, string> = {},
): PortableSyncPreferencesV1 {
  return {
    pinnedSyncIds: [],
    agentDisplayOrder: [],
    agentDisplayVisibility: {},
    groupTagsBySyncId: {},
    orderedTagKeys: [],
    tagOrderingMode: "defaultCount",
    fieldsUpdatedAt: { ...fieldsUpdatedAt },
  };
}

/**
 * Deterministic canonical JSON serializer with recursively sorted keys.
 * Undefined object properties are omitted so semantically equal payloads serialize identically.
 */
export function canonicalizePortableJson(value: unknown): string {
  return JSON.stringify(sortValueForCanonicalJson(value));
}

function sortValueForCanonicalJson(value: unknown): unknown {
  if (value === null || typeof value !== "object") {
    return value;
  }
  if (Array.isArray(value)) {
    return value.map((item) => sortValueForCanonicalJson(item));
  }
  const sorted: Record<string, unknown> = {};
  for (const key of Object.keys(value as Record<string, unknown>).sort()) {
    const entry = (value as Record<string, unknown>)[key];
    if (entry !== undefined) {
      sorted[key] = sortValueForCanonicalJson(entry);
    }
  }
  return sorted;
}

export type PortableDigestInput = Pick<
  PortableStatePayload,
  "schemaVersion" | "sources" | "bindings" | "tombstones" | "preferences"
> & Partial<PortableVirtualGroupsV2>;

/**
 * Computes a deterministic SHA-256 content digest over the semantic portable state payload,
 * excluding transport metadata and legacy source, binding and preference clocks.
 * v2 includes the full virtual-groups.json payload, including stable per-owner clocks.
 */
export function computePortableContentDigest(input: PortableDigestInput): string {
  const semanticSources: Record<string, Record<string, unknown>> = {};
  for (const syncId of Object.keys(input.sources).sort()) {
    const source = input.sources[syncId];
    if (!source) continue;
    const { updatedAt: _u, updatedByDeviceId: _d, ...semantic } = source;
    semanticSources[syncId] = semantic;
  }

  const semanticBindings: Record<string, Record<string, unknown>> = {};
  for (const syncId of Object.keys(input.bindings).sort()) {
    const binding = input.bindings[syncId];
    if (!binding) continue;
    const { fieldsUpdatedAt: _f, updatedByDeviceId: _d, enabledTargetsByRelativePathUpdatedAt: _paths, ...semantic } = binding;
    semanticBindings[syncId] = semantic;
  }

  const semanticTombstones: Record<string, Record<string, unknown>> = {};
  for (const syncId of Object.keys(input.tombstones).sort()) {
    const tombstone = input.tombstones[syncId];
    if (!tombstone) continue;
    semanticTombstones[syncId] = {
      syncId: tombstone.syncId,
      entityKind: tombstone.entityKind,
      version: tombstone.version,
    };
  }

  const {
    fieldsUpdatedAt: _prefFieldsUpdatedAt,
    targetStrategyOverrides,
    aiConfig,
    ...restPreferences
  } = input.preferences;
  const semanticOverrides = targetStrategyOverrides
    ? Object.fromEntries(
        Object.entries(targetStrategyOverrides)
          .filter(([, override]) => override !== undefined)
          .map(([target, override]) => [
            target,
            { strategy: override!.strategy, reason: override!.reason },
          ]),
      )
    : undefined;
  const semanticAiConfig = aiConfig
    ? {
        providers: [...aiConfig.providers]
          .sort((left, right) => left.id.localeCompare(right.id))
          .map(({ updatedAt: _u, ...provider }) => provider),
        featureBindings: aiConfig.featureBindings,
        ...(aiConfig.targetLanguage !== undefined ? { targetLanguage: aiConfig.targetLanguage } : {}),
        autoDraftNotesOnImport: aiConfig.autoDraftNotesOnImport,
        enableTagSuggestions: aiConfig.enableTagSuggestions,
      }
    : undefined;

  const canonicalPayload = canonicalizePortableJson({
    schemaVersion: input.schemaVersion,
    // Group clocks and deletion records are part of the split file's integrity contract.
    ...(input.schemaVersion === 2 ? {
      virtualGroups: input.virtualGroups ?? {},
      groupOwnershipBySyncId: input.groupOwnershipBySyncId ?? {},
      deletedVirtualGroups: input.deletedVirtualGroups ?? {},
    } : {}),
    sources: semanticSources,
    bindings: semanticBindings,
    tombstones: semanticTombstones,
    preferences: {
      ...restPreferences,
      ...(semanticAiConfig !== undefined ? { aiConfig: semanticAiConfig } : {}),
      ...(semanticOverrides !== undefined ? { targetStrategyOverrides: semanticOverrides } : {}),
    },
  });
  const digest = crypto.createHash("sha256").update(canonicalPayload, "utf8").digest("hex");
  return `sha256:${digest}`;
}

export function assertPortableStateManifestMetaV1(
  value: unknown,
  fieldPath = "manifestMeta",
): asserts value is PortableStateManifestMetaV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  if (value.schemaVersion !== 1 && value.schemaVersion !== PORTABLE_STATE_SCHEMA_VERSION) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_SCHEMA_UNSUPPORTED",
      `Unsupported portable state schemaVersion '${String(value.schemaVersion)}'.`,
      `${fieldPath}.schemaVersion`,
    );
  }
  assertNonEmptyString(value.deviceId, `${fieldPath}.deviceId`);
  if (typeof value.revision !== "number" || !Number.isSafeInteger(value.revision) || value.revision < 0) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.revision must be a non-negative integer.`,
      `${fieldPath}.revision`,
    );
  }
  assertNonEmptyString(value.exportedAt, `${fieldPath}.exportedAt`);
  assertNonEmptyString(value.contentDigest, `${fieldPath}.contentDigest`);
}

export function assertPortableSyncSourceV1(
  value: unknown,
  fieldPath = "source",
): asserts value is PortableSyncSourceV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  assertSafeSyncId(value.syncId, `${fieldPath}.syncId`);
  if (value.kind !== "git" && value.kind !== "clawhub" && value.kind !== "local") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.kind must be 'git', 'clawhub', or 'local'.`,
      `${fieldPath}.kind`,
    );
  }
  if (value.localMode !== undefined) {
    if (value.kind !== "local") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.localMode is only allowed when kind is 'local'.`,
        `${fieldPath}.localMode`,
      );
    }
    if (value.localMode !== "live" && value.localMode !== "copy") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.localMode must be 'live' or 'copy'.`,
        `${fieldPath}.localMode`,
      );
    }
  }
  assertNonEmptyString(value.canonicalLocator, `${fieldPath}.canonicalLocator`);
  const sanitized = sanitizePortableLocator(value.kind, value.canonicalLocator);
  if (!sanitized.ok) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.canonicalLocator failed validation: ${sanitized.reason}`,
      `${fieldPath}.canonicalLocator`,
    );
  }
  if (value.kind === "git" && hasUrlCredentials(value.canonicalLocator)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.canonicalLocator must not contain embedded credentials.`,
      `${fieldPath}.canonicalLocator`,
    );
  }
  assertNonEmptyString(value.displayName, `${fieldPath}.displayName`);
  if (typeof value.enabled !== "boolean") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.enabled must be a boolean.`,
      `${fieldPath}.enabled`,
    );
  }
  assertOptionalString(value.requestedPath, `${fieldPath}.requestedPath`);
  assertOptionalString(value.originBranch, `${fieldPath}.originBranch`);
  assertOptionalString(value.pinnedVersion, `${fieldPath}.pinnedVersion`);
  assertNonEmptyString(value.updatedAt, `${fieldPath}.updatedAt`);
  assertNonEmptyString(value.updatedByDeviceId, `${fieldPath}.updatedByDeviceId`);
}

export function assertPortableSyncBindingV1(
  value: unknown,
  fieldPath = "binding",
): asserts value is PortableSyncBindingV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  assertSafeSyncId(value.syncId, `${fieldPath}.syncId`);
  if (value.selectionMode !== "all" && value.selectionMode !== "selected") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.selectionMode must be 'all' or 'selected'.`,
      `${fieldPath}.selectionMode`,
    );
  }
  assertStringArray(value.selectedRelativePaths, `${fieldPath}.selectedRelativePaths`);
  assertStringArray(value.enabledTargets, `${fieldPath}.enabledTargets`);
  if (value.directRelativePathsByTarget !== undefined) {
    if (!isRecord(value.directRelativePathsByTarget)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.directRelativePathsByTarget must be an object.`,
        `${fieldPath}.directRelativePathsByTarget`,
      );
    }
    for (const [target, paths] of Object.entries(value.directRelativePathsByTarget)) {
      if (paths !== undefined) {
        assertStringArray(paths, `${fieldPath}.directRelativePathsByTarget.${target}`);
      }
    }
  }
  for (const [key, map] of [
    ["enabledTargetsByRelativePath", value.enabledTargetsByRelativePath],
    ["enabledTargetsByRelativePathUpdatedAt", value.enabledTargetsByRelativePathUpdatedAt],
  ] as const) {
    if (map === undefined) continue;
    assertMap(map, key);
    for (const [relativePath, entry] of Object.entries(map)) {
      assertNormalizedPath(relativePath);
      if (key === "enabledTargetsByRelativePath") assertStringArray(entry, key);
      else assertTimestamp(entry, key);
    }
  }
  if (!isRecord(value.fieldsUpdatedAt)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.fieldsUpdatedAt must be an object.`,
      `${fieldPath}.fieldsUpdatedAt`,
    );
  }
  for (const key of ["selectionMode", "selectedRelativePaths", "enabledTargets", "directRelativePathsByTarget"] as const) {
    assertOptionalString(value.fieldsUpdatedAt[key], `${fieldPath}.fieldsUpdatedAt.${key}`);
  }
  assertNonEmptyString(value.updatedByDeviceId, `${fieldPath}.updatedByDeviceId`);
}

export function assertPortableSyncTombstoneV1(
  value: unknown,
  fieldPath = "tombstone",
): asserts value is PortableSyncTombstoneV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  assertSafeSyncId(value.syncId, `${fieldPath}.syncId`);
  if (value.entityKind !== "source") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.entityKind must be 'source'.`,
      `${fieldPath}.entityKind`,
    );
  }
  if (typeof value.version !== "number" || !Number.isSafeInteger(value.version) || value.version < 1) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.version must be a positive integer.`,
      `${fieldPath}.version`,
    );
  }
  assertNonEmptyString(value.deletedAt, `${fieldPath}.deletedAt`);
  assertNonEmptyString(value.deletedByDeviceId, `${fieldPath}.deletedByDeviceId`);
}

export function assertPortableSyncPreferencesV1(
  value: unknown,
  fieldPath = "preferences",
): asserts value is PortableSyncPreferencesV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  assertStringArray(value.pinnedSyncIds, `${fieldPath}.pinnedSyncIds`);
  for (const [index, id] of value.pinnedSyncIds.entries()) {
    assertSafeSyncId(id, `${fieldPath}.pinnedSyncIds[${index}]`);
  }
  assertStringArray(value.agentDisplayOrder, `${fieldPath}.agentDisplayOrder`);
  if (!isRecord(value.agentDisplayVisibility)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.agentDisplayVisibility must be an object.`,
      `${fieldPath}.agentDisplayVisibility`,
    );
  }
  for (const [targetId, visible] of Object.entries(value.agentDisplayVisibility)) {
    if (!targetId || typeof visible !== "boolean") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.agentDisplayVisibility.${targetId} must be a boolean.`,
        `${fieldPath}.agentDisplayVisibility.${targetId}`,
      );
    }
  }
  if (!isRecord(value.groupTagsBySyncId)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.groupTagsBySyncId must be an object.`,
      `${fieldPath}.groupTagsBySyncId`,
    );
  }
  for (const [syncId, tags] of Object.entries(value.groupTagsBySyncId)) {
    assertSafeSyncId(syncId, `${fieldPath}.groupTagsBySyncId.${syncId}`);
    if (!Array.isArray(tags)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.groupTagsBySyncId.${syncId} must be an array.`,
        `${fieldPath}.groupTagsBySyncId.${syncId}`,
      );
    }
    for (const [index, tag] of tags.entries()) {
      if (
        !isRecord(tag)
        || typeof tag.title !== "string"
        || typeof tag.accentRawValue !== "string"
        || (tag.tagId !== undefined && tag.tagId !== null && typeof tag.tagId !== "string")
      ) {
        throw new PortableSyncValidationError(
          "PORTABLE_SYNC_INVALID",
          `${fieldPath}.groupTagsBySyncId.${syncId}[${index}] is invalid.`,
          `${fieldPath}.groupTagsBySyncId.${syncId}[${index}]`,
        );
      }
    }
  }
  assertStringArray(value.orderedTagKeys, `${fieldPath}.orderedTagKeys`);
  if (
    value.tagOrderingMode !== "legacy"
    && value.tagOrderingMode !== "defaultCount"
    && value.tagOrderingMode !== "custom"
  ) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.tagOrderingMode must be 'legacy', 'defaultCount', or 'custom'.`,
      `${fieldPath}.tagOrderingMode`,
    );
  }
  if (value.homeLayout !== undefined && value.homeLayout !== "cards" && value.homeLayout !== "listMatrix") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.homeLayout must be 'cards' or 'listMatrix'.`,
      `${fieldPath}.homeLayout`,
    );
  }
  if (value.homeGroupingMode !== undefined && value.homeGroupingMode !== "source" && value.homeGroupingMode !== "author") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.homeGroupingMode must be 'source' or 'author'.`,
      `${fieldPath}.homeGroupingMode`,
    );
  }
  if (value.aiConfig !== undefined) {
    assertPortableSyncAiConfigV1(value.aiConfig, `${fieldPath}.aiConfig`);
  }
  if (value.skillRouter !== undefined && !isRecord(value.skillRouter)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.skillRouter must be an object.`,
      `${fieldPath}.skillRouter`,
    );
  }
  if (value.skillUpdateAutomation !== undefined && !isRecord(value.skillUpdateAutomation)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.skillUpdateAutomation must be an object.`,
      `${fieldPath}.skillUpdateAutomation`,
    );
  }
  if (value.targetStrategyOverrides !== undefined && !isRecord(value.targetStrategyOverrides)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.targetStrategyOverrides must be an object.`,
      `${fieldPath}.targetStrategyOverrides`,
    );
  }
  if (!isRecord(value.fieldsUpdatedAt)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.fieldsUpdatedAt must be an object.`,
      `${fieldPath}.fieldsUpdatedAt`,
    );
  }
  for (const [key, timestamp] of Object.entries(value.fieldsUpdatedAt)) {
    if (!key || typeof timestamp !== "string") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.fieldsUpdatedAt.${key} must be a string.`,
        `${fieldPath}.fieldsUpdatedAt.${key}`,
      );
    }
  }
}

function invalid(field: string): never {
  throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", "Invalid portable field " + field, field);
}

function assertMap(value: unknown, field: string, keys?: string): asserts value is Record<string, unknown> {
  if (!isRecord(value)) invalid(field);
  if (keys) {
    assertNoForbiddenKeys(value, field);
    for (const key of Object.keys(value)) if (!keys.split(" ").includes(key)) invalid(field + "." + key);
  }
}

function assertTimestamp(value: unknown, field: string) {
  assertNonEmptyString(value, field);
  if (!Number.isFinite(Date.parse(value))) invalid(field);
}

function assertNormalizedPath(key: string) {
  if (normalizePortableRelativePath(key) !== key || CONTROL_CHAR_PATTERN.test(key)
    || key.split("/").includes("..") || /^[A-Za-z]:/.test(key)
    || Object.hasOwn(Object.prototype, key) || key === "prototype") invalid(key);
}

function assertGroupId(id: unknown) {
  assertSafeSyncId(id);
  if (!id.startsWith("vg_") || id.length <= 3) invalid(id);
}

export function assertPortableVirtualGroups(value: unknown): asserts value is PortableVirtualGroupsV2 {
  assertMap(value, "virtual-groups", "virtualGroups groupOwnershipBySyncId deletedVirtualGroups");
  assertMap(value.virtualGroups, "virtualGroups");
  assertMap(value.deletedVirtualGroups, "deletedVirtualGroups");
  assertMap(value.groupOwnershipBySyncId, "groupOwnershipBySyncId");
  for (const [id, group] of Object.entries(value.virtualGroups)) {
    assertGroupId(id);
    assertMap(group, id, "id displayName createdAt updatedAt updatedByDeviceId");
    if (group.id !== id || Object.hasOwn(value.deletedVirtualGroups, id)) invalid(id);
    assertNonEmptyString(group.displayName, "displayName");
    assertTimestamp(group.createdAt, "createdAt");
    assertTimestamp(group.updatedAt, "updatedAt");
    assertNonEmptyString(group.updatedByDeviceId, "updatedByDeviceId");
  }
  for (const [id, tombstone] of Object.entries(value.deletedVirtualGroups)) {
    assertGroupId(id);
    assertMap(tombstone, id, "syncId entityKind version deletedAt deletedByDeviceId");
    if (tombstone.syncId !== id || tombstone.entityKind !== "virtual-group"
      || typeof tombstone.version !== "number" || !Number.isSafeInteger(tombstone.version) || tombstone.version < 1) invalid(id);
    assertTimestamp(tombstone.deletedAt, "deletedAt");
    assertNonEmptyString(tombstone.deletedByDeviceId, "deletedByDeviceId");
  }
  for (const [id, rule] of Object.entries(value.groupOwnershipBySyncId)) {
    assertSafeSyncId(id);
    assertMap(rule, id, "defaultGroupId defaultGroupUpdatedAt defaultGroupUpdatedByDeviceId leafOwners");
    if (rule.defaultGroupId != null) assertGroupId(rule.defaultGroupId);
    if (rule.defaultGroupUpdatedAt !== undefined) assertTimestamp(rule.defaultGroupUpdatedAt, "defaultGroupUpdatedAt");
    if (rule.defaultGroupUpdatedByDeviceId !== undefined) assertNonEmptyString(rule.defaultGroupUpdatedByDeviceId, "defaultGroupUpdatedByDeviceId");
    if (rule.leafOwners === undefined) continue;
    assertMap(rule.leafOwners, "leafOwners");
    for (const [key, owner] of Object.entries(rule.leafOwners)) {
      assertNormalizedPath(key);
      assertMap(owner, key, "groupId updatedAt updatedByDeviceId");
      if (owner.groupId !== null) assertGroupId(owner.groupId);
      assertTimestamp(owner.updatedAt, "updatedAt");
      assertNonEmptyString(owner.updatedByDeviceId, "updatedByDeviceId");
    }
  }
}

/** Only call after checking a transported v1 digest against its original payload. */
export function upgradePortableState(input: PortableStateEnvelope): PortableStateEnvelopeV2 {
  if (input.schemaVersion === 2) return input;
  assertPortableStateManifestMetaV1(input);
  const upgraded: PortableStateEnvelopeV2 = {
    ...input, schemaVersion: 2, virtualGroups: {}, groupOwnershipBySyncId: {}, deletedVirtualGroups: {},
  };
  upgraded.contentDigest = computePortableContentDigest(upgraded);
  return upgraded;
}

export function assertPortableStateEnvelopeV1(
  value: unknown,
  fieldPath = "envelope",
): asserts value is PortableStateEnvelope {
  assertPortableStateManifestMetaV1(value, fieldPath);
  const record = value as Record<string, unknown>;
  if (!isRecord(record.sources)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.sources must be an object.`,
      `${fieldPath}.sources`,
    );
  }
  for (const [syncId, source] of Object.entries(record.sources)) {
    assertSafeSyncId(syncId, `${fieldPath}.sources.${syncId}`);
    assertPortableSyncSourceV1(source, `${fieldPath}.sources.${syncId}`);
    if (source.syncId !== syncId) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.sources.${syncId}.syncId must match map key '${syncId}'.`,
        `${fieldPath}.sources.${syncId}.syncId`,
      );
    }
  }

  if (!isRecord(record.bindings)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.bindings must be an object.`,
      `${fieldPath}.bindings`,
    );
  }
  for (const [syncId, binding] of Object.entries(record.bindings)) {
    assertSafeSyncId(syncId, `${fieldPath}.bindings.${syncId}`);
    assertPortableSyncBindingV1(binding, `${fieldPath}.bindings.${syncId}`);
    if (binding.syncId !== syncId) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.bindings.${syncId}.syncId must match map key '${syncId}'.`,
        `${fieldPath}.bindings.${syncId}.syncId`,
      );
    }
  }

  if (!isRecord(record.tombstones)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.tombstones must be an object.`,
      `${fieldPath}.tombstones`,
    );
  }
  for (const [syncId, tombstone] of Object.entries(record.tombstones)) {
    assertSafeSyncId(syncId, `${fieldPath}.tombstones.${syncId}`);
    assertPortableSyncTombstoneV1(tombstone, `${fieldPath}.tombstones.${syncId}`);
    if (tombstone.syncId !== syncId) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${fieldPath}.tombstones.${syncId}.syncId must match map key '${syncId}'.`,
        `${fieldPath}.tombstones.${syncId}.syncId`,
      );
    }
  }

  if (value.schemaVersion === 2) {
    const { virtualGroups, groupOwnershipBySyncId, deletedVirtualGroups } = record;
    const groups = { virtualGroups, groupOwnershipBySyncId, deletedVirtualGroups };
    assertPortableVirtualGroups(groups);
    for (const id of Object.keys(groups.groupOwnershipBySyncId)) {
      if (!Object.hasOwn(record.sources, id)) invalid("groupOwnershipBySyncId." + id);
    }
  } else if (["virtualGroups", "groupOwnershipBySyncId", "deletedVirtualGroups"].some(key => key in record)
    || Object.values(record.bindings).some(binding => isRecord(binding)
      && ("enabledTargetsByRelativePath" in binding || "enabledTargetsByRelativePathUpdatedAt" in binding))) {
    invalid("v2 fields in v1 state");
  }
  assertPortableSyncPreferencesV1(record.preferences, `${fieldPath}.preferences`);
}

export function assertLocalSyncStateFile(
  value: unknown,
  fieldPath = "syncState",
): asserts value is LocalSyncStateFile {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  if (value.schemaVersion !== LOCAL_SYNC_STATE_SCHEMA_VERSION) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_SCHEMA_UNSUPPORTED",
      `Unsupported local sync state schemaVersion '${String(value.schemaVersion)}'.`,
      `${fieldPath}.schemaVersion`,
    );
  }
  assertNonEmptyString(value.deviceId, `${fieldPath}.deviceId`);
  if (typeof value.enabled !== "boolean") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.enabled must be a boolean.`,
      `${fieldPath}.enabled`,
    );
  }
  if (
    typeof value.lastSyncedRevision !== "number"
    || !Number.isSafeInteger(value.lastSyncedRevision)
    || value.lastSyncedRevision < 0
  ) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.lastSyncedRevision must be a non-negative integer.`,
      `${fieldPath}.lastSyncedRevision`,
    );
  }
  assertOptionalString(value.lastSyncedContentDigest, `${fieldPath}.lastSyncedContentDigest`);
  assertOptionalString(value.lastSyncedAt, `${fieldPath}.lastSyncedAt`);
  assertStringRecord(value.syncIdBySourceId, `${fieldPath}.syncIdBySourceId`, (syncId, keyPath) => {
    assertSafeSyncId(syncId, keyPath);
  });
  assertStringRecord(value.sourceIdBySyncId, `${fieldPath}.sourceIdBySyncId`, (_sourceId, keyPath, key) => {
    assertSafeSyncId(key, keyPath);
  });
  assertStringRecord(value.localPathOverridesBySyncId, `${fieldPath}.localPathOverridesBySyncId`, (_path, keyPath, key) => {
    assertSafeSyncId(key, keyPath);
  });
  if (value.pendingBaseSnapshot !== undefined) {
    assertPortableStateEnvelopeV1(value.pendingBaseSnapshot, `${fieldPath}.pendingBaseSnapshot`);
  }
  if (value.baseSnapshot !== undefined) {
    assertPortableStateEnvelopeV1(value.baseSnapshot, `${fieldPath}.baseSnapshot`);
  }
}

function assertNoForbiddenKeys(record: Record<string, unknown>, fieldPath: string): void {
  for (const key of Object.keys(record)) {
    if (FORBIDDEN_PORTABLE_KEYS.has(key)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_FORBIDDEN_FIELD",
        `Forbidden non-portable field '${key}' is not allowed in ${fieldPath}.`,
        `${fieldPath}.${key}`,
      );
    }
  }
}

export function assertPortableSyncAiConfigV1(
  value: unknown,
  fieldPath = "preferences.aiConfig",
): asserts value is PortableSyncAiConfigV1 {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${fieldPath} must be an object.`, fieldPath);
  }
  assertNoForbiddenKeys(value, fieldPath);
  const allowedTopKeys = new Set([
    "providers",
    "featureBindings",
    "targetLanguage",
    "autoDraftNotesOnImport",
    "enableTagSuggestions",
    "updatedAt",
  ]);
  for (const key of Object.keys(value)) {
    if (!allowedTopKeys.has(key)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `Unexpected field '${key}' in ${fieldPath}.`,
        `${fieldPath}.${key}`,
      );
    }
  }
  if (!Array.isArray(value.providers)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.providers must be an array.`,
      `${fieldPath}.providers`,
    );
  }
  const allowedProviderKeys = new Set([
    "id",
    "name",
    "kind",
    "presetId",
    "regionId",
    "icon",
    "endpoint",
    "enabled",
    "noKey",
    "noList",
    "enabledModels",
    "customModels",
    "updatedAt",
  ]);
  const seenProviderIds = new Set<string>();
  for (const [index, provider] of value.providers.entries()) {
    const providerPath = `${fieldPath}.providers[${index}]`;
    if (!isRecord(provider)) {
      throw new PortableSyncValidationError("PORTABLE_SYNC_INVALID", `${providerPath} must be an object.`, providerPath);
    }
    assertNoForbiddenKeys(provider, providerPath);
    for (const key of Object.keys(provider)) {
      if (!allowedProviderKeys.has(key)) {
        throw new PortableSyncValidationError(
          "PORTABLE_SYNC_INVALID",
          `Unexpected field '${key}' in ${providerPath}.`,
          `${providerPath}.${key}`,
        );
      }
    }
    assertNonEmptyString(provider.id, `${providerPath}.id`);
    if (
      provider.id === "__proto__"
      || provider.id === "prototype"
      || Object.hasOwn(Object.prototype, provider.id)
    ) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${providerPath}.id uses a reserved identifier '${provider.id}'.`,
        `${providerPath}.id`,
      );
    }
    if (seenProviderIds.has(provider.id)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `Duplicate provider id '${provider.id}' in ${fieldPath}.providers.`,
        `${providerPath}.id`,
      );
    }
    seenProviderIds.add(provider.id);
    assertNonEmptyString(provider.name, `${providerPath}.name`);
    if (provider.kind !== "remote-api" && provider.kind !== "local-service") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${providerPath}.kind must be 'remote-api' or 'local-service'.`,
        `${providerPath}.kind`,
      );
    }
    assertOptionalString(provider.presetId, `${providerPath}.presetId`);
    assertOptionalString(provider.regionId, `${providerPath}.regionId`);
    assertOptionalString(provider.icon, `${providerPath}.icon`);
    assertNonEmptyString(provider.endpoint, `${providerPath}.endpoint`);
    try {
      assertSafeAiProviderEndpoint(provider.endpoint, `${providerPath}.endpoint`);
    } catch (error) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        error instanceof Error ? error.message : String(error),
        `${providerPath}.endpoint`,
      );
    }
    if (typeof provider.enabled !== "boolean") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${providerPath}.enabled must be a boolean.`,
        `${providerPath}.enabled`,
      );
    }
    if (provider.noKey !== undefined && typeof provider.noKey !== "boolean") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${providerPath}.noKey must be a boolean when present.`,
        `${providerPath}.noKey`,
      );
    }
    if (provider.noList !== undefined && typeof provider.noList !== "boolean") {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${providerPath}.noList must be a boolean when present.`,
        `${providerPath}.noList`,
      );
    }
    assertStringArray(provider.enabledModels, `${providerPath}.enabledModels`);
    if (provider.customModels !== undefined) {
      assertStringArray(provider.customModels, `${providerPath}.customModels`);
    }
    assertNonEmptyString(provider.updatedAt, `${providerPath}.updatedAt`);
  }

  if (!isRecord(value.featureBindings)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.featureBindings must be an object.`,
      `${fieldPath}.featureBindings`,
    );
  }
  assertNoForbiddenKeys(value.featureBindings, `${fieldPath}.featureBindings`);
  const allowedBindingKeys = new Set([
    "defaultModelId",
    "summaryModelId",
    "translationModelId",
    "tagsModelId",
  ]);
  for (const key of Object.keys(value.featureBindings)) {
    if (!allowedBindingKeys.has(key)) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `Unexpected field '${key}' in ${fieldPath}.featureBindings.`,
        `${fieldPath}.featureBindings.${key}`,
      );
    }
    assertOptionalString(value.featureBindings[key], `${fieldPath}.featureBindings.${key}`);
  }
  assertOptionalString(value.targetLanguage, `${fieldPath}.targetLanguage`);
  if (typeof value.autoDraftNotesOnImport !== "boolean") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.autoDraftNotesOnImport must be a boolean.`,
      `${fieldPath}.autoDraftNotesOnImport`,
    );
  }
  if (typeof value.enableTagSuggestions !== "boolean") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath}.enableTagSuggestions must be a boolean.`,
      `${fieldPath}.enableTagSuggestions`,
    );
  }
  assertNonEmptyString(value.updatedAt, `${fieldPath}.updatedAt`);
}

function hasUrlCredentials(locator: string): boolean {
  if (!/^https?:\/\//i.test(locator) && !/^ssh:\/\//i.test(locator)) {
    return false;
  }
  try {
    const parsed = new URL(locator);
    return parsed.username.length > 0 || parsed.password.length > 0;
  } catch {
    return false;
  }
}

function assertNonEmptyString(value: unknown, fieldPath: string): asserts value is string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath} must be a non-empty string.`,
      fieldPath,
    );
  }
}

function assertOptionalString(value: unknown, fieldPath: string): asserts value is string | undefined {
  if (value !== undefined && typeof value !== "string") {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath} must be a string when present.`,
      fieldPath,
    );
  }
}

function assertStringArray(value: unknown, fieldPath: string): asserts value is string[] {
  if (!Array.isArray(value) || !value.every((item) => typeof item === "string")) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath} must be an array of strings.`,
      fieldPath,
    );
  }
}

function assertStringRecord(
  value: unknown,
  fieldPath: string,
  checkEntry?: (entryValue: string, entryPath: string, key: string) => void,
): asserts value is Record<string, string> {
  if (!isRecord(value)) {
    throw new PortableSyncValidationError(
      "PORTABLE_SYNC_INVALID",
      `${fieldPath} must be an object.`,
      fieldPath,
    );
  }
  for (const [key, entryValue] of Object.entries(value)) {
    const entryPath = `${fieldPath}.${key}`;
    if (!key || typeof entryValue !== "string" || entryValue.length === 0) {
      throw new PortableSyncValidationError(
        "PORTABLE_SYNC_INVALID",
        `${entryPath} must be a non-empty string.`,
        entryPath,
      );
    }
    checkEntry?.(entryValue, entryPath, key);
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
