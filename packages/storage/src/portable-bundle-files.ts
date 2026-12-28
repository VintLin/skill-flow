import {
  assertPortableStateEnvelopeV1, assertPortableStateManifestMetaV1, assertSafeSyncId,
  computePortableContentDigest, normalizeSkillRouterName, assertPortableVirtualGroups, upgradePortableState,
  type PortableStateEnvelope, type PortableStateEnvelopeV2,
} from "@skill-flow/domain";

export type PortableBundleFiles = Record<string, string>;

export function serializePortableBundle(envelope: PortableStateEnvelope): PortableBundleFiles {
  assertPortableStateEnvelopeV1(envelope);
  const { sources, bindings, tombstones, preferences, virtualGroups, groupOwnershipBySyncId,
    deletedVirtualGroups, ...meta } = upgradePortableState(envelope);
  const json = (value: unknown) => JSON.stringify(value, null, 2) + "\n";
  const files: PortableBundleFiles = {
    "virtual-groups.json": json({ virtualGroups, groupOwnershipBySyncId, deletedVirtualGroups }),
    "tombstones.json": json(tombstones),
    "preferences.json": json(preferences),
  };
  for (const [directory, entries] of Object.entries({ sources, bindings })) {
    for (const [id, value] of Object.entries(entries)) {
      assertSafeSyncId(id);
      files[`${directory}/${id}.json`] = json(value);
    }
  }
  files["manifest-meta.json"] = json(meta);
  // Apply the same allowlist and integrity checks in both directions.
  parsePortableBundle(files);
  return files;
}

function fields(value: object, allowed: string) {
  const keys = new Set(allowed.split(" "));
  for (const key of Object.keys(value)) {
    if (!keys.has(key)) throw new Error(`Unexpected portable field '${key}'.`);
  }
}

function checkPath(value: string) {
  if (!value || value.startsWith("/") || /[\\\x00-\x1f]/.test(value) || value.split("/").includes("..")) {
    throw new Error(`Unsafe portable path '${value}'.`);
  }
}

/** Validate the transport boundary before merge, network access or authority initialization. */
export function parsePortableBundle(files: PortableBundleFiles): PortableStateEnvelopeV2 {
  if (!files || typeof files !== "object" || Array.isArray(files)) throw new Error("Expected portable bundle files.");
  const read = (name: string): unknown => {
    const raw = files[name];
    if (typeof raw !== "string") throw new Error(`Missing or invalid portable file '${name}'.`);
    return JSON.parse(raw.replace(/^\uFEFF/, ""), (key, value) => {
      if (Object.hasOwn(Object.prototype, key) || key === "prototype") throw new Error(`Unsafe key '${key}'.`);
      return value;
    });
  };
  const meta = read("manifest-meta.json");
  assertPortableStateManifestMetaV1(meta);
  fields(meta, "schemaVersion deviceId revision exportedAt contentDigest");
  const groups = meta.schemaVersion === 2 ? read("virtual-groups.json") : undefined;
  if (groups !== undefined) assertPortableVirtualGroups(groups);
  const entities: Record<string, Record<string, unknown>> = { sources: {}, bindings: {} };
  for (const name of Object.keys(files)) {
    if (["manifest-meta.json", "tombstones.json", "preferences.json"].includes(name)) continue;
    if (groups && name === "virtual-groups.json") continue;
    const match = /^(sources|bindings)\/([^/]+)\.json$/.exec(name);
    if (!match || match[0] !== name) throw new Error(`Unsafe portable bundle path '${name}'.`);
    const id = match[2];
    assertSafeSyncId(id);
    if (Object.hasOwn(Object.prototype, id)) throw new Error("Unsafe syncId.");
    entities[match[1]!]![id] = read(name);
  }
  const envelope: unknown = { ...meta, ...entities, ...groups, tombstones: read("tombstones.json"), preferences: read("preferences.json") };
  assertPortableStateEnvelopeV1(envelope);
  for (const source of Object.values(envelope.sources)) {
    fields(source, "syncId kind localMode canonicalLocator displayName enabled requestedPath originBranch pinnedVersion updatedAt updatedByDeviceId");
    if (source.requestedPath !== undefined) checkPath(source.requestedPath);
    if (source.kind === "git" && /[?#]/.test(source.canonicalLocator)) throw new Error("Unexpected Git URL parameters.");
    if (source.kind === "local" && ["~", "/"].includes(source.canonicalLocator)) throw new Error("Unsafe portable local root.");
    if (source.canonicalLocator.split("/").includes("..") || source.canonicalLocator.includes("\\")
      || source.originBranch?.startsWith("-")) throw new Error("Unsafe portable source locator.");
  }
  for (const binding of Object.values(envelope.bindings)) {
    fields(binding, "syncId selectionMode selectedRelativePaths enabledTargets enabledTargetsByRelativePath enabledTargetsByRelativePathUpdatedAt directRelativePathsByTarget fieldsUpdatedAt updatedByDeviceId");
    fields(binding.fieldsUpdatedAt, "selectionMode selectedRelativePaths enabledTargets directRelativePathsByTarget");
    binding.selectedRelativePaths.forEach(checkPath);
    for (const paths of Object.values(binding.directRelativePathsByTarget ?? {})) paths?.forEach(checkPath);
  }
  for (const entry of Object.values(envelope.tombstones)) {
    fields(entry, "syncId entityKind version deletedAt deletedByDeviceId");
  }
  const prefs = envelope.preferences;
  fields(prefs, "pinnedSyncIds agentDisplayOrder agentDisplayVisibility groupTagsBySyncId orderedTagKeys tagOrderingMode homeLayout homeGroupingMode aiConfig skillRouter skillUpdateAutomation targetStrategyOverrides fieldsUpdatedAt");
  if (prefs.aiConfig) {
    fields(prefs.aiConfig, "providers featureBindings targetLanguage autoDraftNotesOnImport enableTagSuggestions updatedAt");
    for (const provider of prefs.aiConfig.providers) {
      fields(provider, "id name kind presetId regionId icon endpoint enabled noKey noList enabledModels customModels updatedAt");
    }
    fields(prefs.aiConfig.featureBindings, "defaultModelId summaryModelId translationModelId tagsModelId");
  }
  for (const tags of Object.values(prefs.groupTagsBySyncId)) {
    for (const tag of tags) fields(tag, "title accentRawValue tagId");
  }
  const router = prefs.skillRouter;
  if (router) {
    fields(router, "enabled name defaultTokenBudget targets");
    if (typeof router.enabled !== "boolean" || typeof router.name !== "string" || normalizeSkillRouterName(router.name) !== router.name
      || !Number.isSafeInteger(router.defaultTokenBudget) || !router.targets || typeof router.targets !== "object"
      || Array.isArray(router.targets)) throw new Error("Invalid portable router settings.");
    for (const policy of Object.values(router.targets)) {
      if (!policy || typeof policy !== "object" || Array.isArray(policy)
        || (policy.enabled !== undefined && typeof policy.enabled !== "boolean")
        || (policy.tokenBudget !== undefined && !Number.isSafeInteger(policy.tokenBudget))) throw new Error("Invalid router target.");
      fields(policy, "enabled tokenBudget");
    }
  }
  const automation = prefs.skillUpdateAutomation;
  if (automation) {
    fields(automation, "enabled mode intervalMinutes updateRemovedSkills updateChangedHere");
    if (typeof automation.enabled !== "boolean" || !["check-only", "safe-auto-update"].includes(automation.mode)
      || !Number.isSafeInteger(automation.intervalMinutes) || automation.intervalMinutes <= 0
      || typeof automation.updateRemovedSkills !== "boolean" || typeof automation.updateChangedHere !== "boolean") {
      throw new Error("Invalid portable update policy.");
    }
  }
  for (const override of Object.values(prefs.targetStrategyOverrides ?? {})) {
    if (!override || !["copy", "symlink"].includes(override.strategy) || override.reason !== "user"
      || typeof override.updatedAt !== "string") throw new Error("Invalid target strategy.");
    fields(override, "strategy reason updatedAt");
  }
  if (computePortableContentDigest(envelope) !== meta.contentDigest) throw new Error("Portable bundle digest mismatch.");
  return upgradePortableState(envelope);
}
