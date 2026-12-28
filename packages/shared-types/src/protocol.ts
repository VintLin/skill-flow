export const PROTOCOL_VERSION = "1.0" as const;

export const BRIDGE_COMMAND_NAMES = [
  "bootstrap",
  "scan-external-candidates",
  "list",
  "inspect-state-migration",
  "migrate-state",
  "inspect",
  "inspect-router",
  "inspect-skill-security",
  "inspect-enrichment",
  "search-import-groups",
  "scan-local-import-groups",
  "prepare-import-source",
  "preview-import-source",
  "commit-import-source",
  "import-source",
  "toggle-pin",
  "rename-source",
  "create-collection",
  "merge-groups",
  "restore-collection-sources",
  "virtual-group-catalog",
  "upsert-virtual-group",
  "assign-to-virtual-group",
  "dissolve-virtual-group",
  "preview-legacy-collection-upgrade",
  "upgrade-legacy-collection",
  "doctor",
  "adopt-external-source",
  "migrate-external-skill",
  "absorb-local-scan-skill",
  "configure-external-source",
  "external-status",
  "external-update",
  "refresh-usage",
  "usage-snapshot",
  "add",
  "apply",
  "check-updates",
  "update",
  "uninstall",
  "upsert-project",
  "forget-project",
  "select-project-scope",
  "project-scope-status",
  "sync-project-scope",
  "set-project-skill-override",
  "save-skill-document",
  "save-settings",
  "agent-effective-view",
  "copy-agent-configuration",
  "bulk-source-operation",
  "relocate-local-source",
  "portable-sync-status",
  "set-portable-sync-enabled",
  "export-portable-sync-bundle",
  "reconcile-portable-sync-bundle",
  "confirm-portable-sync-commit",
  "ai-get-snapshot",
  "ai-upsert-provider",
  "ai-delete-provider",
  "ai-set-provider-region",
  "ai-toggle-provider",
  "ai-set-api-key",
  "ai-clear-api-key",
  "ai-reveal-api-key",
  "ai-fetch-provider-models",
  "ai-toggle-provider-model",
  "ai-add-custom-models",
  "ai-select-all-models",
  "ai-clear-all-models",
  "ai-update-settings",
  "ai-test-provider-connection",
  "ai-test-provider-model",
  "ai-draft-skill-note",
  "ai-draft-group-note",
  "ai-fill-missing-group-notes",
  "ai-translate-document",
  "ai-suggest-group-tags",
  "detect-local-git-associations",
  "convert-local-sources-to-git",
] as const;

const BRIDGE_COMMAND_NAME_SET = new Set<string>(BRIDGE_COMMAND_NAMES);

export type BridgeCommandName = typeof BRIDGE_COMMAND_NAMES[number];

export type JsonPrimitive = string | number | boolean | null;
export type JsonValue = JsonPrimitive | JsonObject | JsonValue[];
export type JsonObject = { [key: string]: JsonValue };

export type BridgeRequest = {
  protocolVersion: string;
  requestId?: string;
  command: BridgeCommandName;
  payload?: JsonValue;
};

export type BridgeError = {
  code: string;
  message: string;
};

export type BridgeResponse = {
  protocolVersion: string;
  requestId?: string;
  command: BridgeCommandName;
  ok: boolean;
  data?: JsonValue;
  warnings: BridgeError[];
  errors: BridgeError[];
};

/** Opt-in stderr JSON-lines; stdout remains one final BridgeResponse. */
export const UPDATE_PROGRESS_PREFIX = "SKILL_FLOW_UPDATE_PROGRESS ";
export type BridgeUpdateProgress = {
  protocolVersion: typeof PROTOCOL_VERSION;
  requestId: string;
  command: "update";
  sourceId: string;
  phase: "checking" | "queued" | "updating" | "completed" | "unchanged" | "failed";
};

export type BridgeUpdateCheckProgress = {
  protocolVersion: typeof PROTOCOL_VERSION;
  requestId: string;
  command: "check-updates";
  sourceId: string;
  phase: "checking" | "preparing" | "completed" | "unchanged" | "failed";
};

export function parseLocalMode(value: unknown): "live" | "copy" | undefined {
  if (value === undefined || value === "live" || value === "copy") return value;
  throw new Error("localMode must be 'live' or 'copy'.");
}

export function parseRemoteFiles(value: unknown): Record<string, string> {
  if (!isJsonObject(value) || Object.values(value).some(file => typeof file !== "string")) {
    throw new Error("remoteFiles must be an object of UTF-8 JSON strings.");
  }
  return value as Record<string, string>;
}

export function parseAbsorbLocalScanSkill(payload: unknown) {
  if (!isJsonObject(payload)) throw new Error("Expected an absorb payload.");
  const { candidateId, expectedContentHash, targetIds, commitStrategy, matchKind, matchedSourceId, autoTag, sourcePath } = payload;
  if (typeof candidateId !== "string" || !candidateId.trim()) throw new Error("candidateId is required.");
  if (typeof expectedContentHash !== "string" || !expectedContentHash.trim()) throw new Error("expectedContentHash is required.");
  if (!Array.isArray(targetIds) || targetIds.some(id => typeof id !== "string" || !id.trim())) {
    throw new Error("targetIds must be an array of non-empty strings.");
  }
  if (commitStrategy !== undefined && commitStrategy !== "single-group" && commitStrategy !== "individual-sources-with-tag"
    && commitStrategy !== "attach-existing" && commitStrategy !== "cleanup-only") throw new Error("Invalid commitStrategy.");
  if (matchKind !== undefined && matchKind !== "exact" && matchKind !== "name-drift") throw new Error("Invalid matchKind.");
  for (const [field, value] of Object.entries({ matchedSourceId, autoTag, sourcePath })) {
    if (value !== undefined && (typeof value !== "string" || !value.trim())) throw new Error(field + " must be a non-empty string.");
  }
  if ((commitStrategy === "attach-existing" || commitStrategy === "cleanup-only") && !matchedSourceId) {
    throw new Error(`${commitStrategy} requires matchedSourceId.`);
  }
  return {
    candidateId, expectedContentHash, targetIds: targetIds as string[],
    ...(commitStrategy ? { commitStrategy } as const : {}),
    ...(matchKind ? { matchKind } as const : {}),
    ...(typeof matchedSourceId === "string" ? { matchedSourceId } : {}),
    ...(typeof autoTag === "string" ? { autoTag } : {}),
    ...(typeof sourcePath === "string" ? { sourcePath } : {}),
  } as const;
}

export function parseSyncConfirmation(payload: unknown) {
  if (!isJsonObject(payload) || typeof payload.expectedDigest !== "string" || !payload.expectedDigest.trim()) {
    throw new Error("expectedDigest is required.");
  }
  if (typeof payload.revision !== "number" || !Number.isSafeInteger(payload.revision) || payload.revision < 0) {
    throw new Error("revision must be a non-negative integer.");
  }
  return { expectedDigest: payload.expectedDigest, revision: payload.revision };
}

export function parseVirtualGroupInput(payload: unknown) {
  if (!isJsonObject(payload)) throw new Error("Expected a virtual group payload.");
  const required = (value: unknown, field: string) => {
    if (typeof value !== "string" || !value.trim()) throw new Error(field + " must be a non-empty string.");
    return value;
  };
  const refs = (value: unknown, field: string) => {
    if (!Array.isArray(value)) throw new Error(field + " must be an array.");
    return value.map(ref => {
      if (!isJsonObject(ref)) throw new Error(field + " must contain skill references.");
      const sourceId = required(ref.sourceId, "sourceId");
      if (ref.leafId !== undefined) return { sourceId, leafId: required(ref.leafId, "leafId"),
        ...(ref.relativePath !== undefined ? { relativePath: required(ref.relativePath, "relativePath") } : {}) };
      return { sourceId, relativePath: required(ref.relativePath, "relativePath") };
    });
  };
  const { groupId, displayName, wholeSourceIds, leafRefs, explicitOriginLeafRefs, includeExceptions } = payload;
  if (wholeSourceIds !== undefined && !Array.isArray(wholeSourceIds)) throw new Error("wholeSourceIds must be an array.");
  if (includeExceptions !== undefined && typeof includeExceptions !== "boolean") throw new Error("includeExceptions must be boolean.");
  return {
    ...(groupId !== undefined ? { groupId: required(groupId, "groupId") } : {}),
    ...(displayName !== undefined ? { displayName: required(displayName, "displayName") } : {}),
    ...(wholeSourceIds !== undefined ? { wholeSourceIds: wholeSourceIds.map(id => required(id, "wholeSourceIds")) } : {}),
    ...(leafRefs !== undefined ? { leafRefs: refs(leafRefs, "leafRefs") } : {}),
    ...(explicitOriginLeafRefs !== undefined ? { explicitOriginLeafRefs: refs(explicitOriginLeafRefs, "explicitOriginLeafRefs") } : {}),
    ...(includeExceptions !== undefined ? { includeExceptions } : {}),
  };
}

export function parseBridgeRequest(input: unknown): BridgeRequest {
  if (!isJsonObject(input)) {
    throw new Error("Bridge request must be a JSON object.");
  }
  const protocolVersion = input.protocolVersion;
  const command = input.command;
  const requestId = input.requestId;

  if (typeof protocolVersion !== "string" || protocolVersion.length === 0) {
    throw new Error("Bridge request requires a non-empty 'protocolVersion'.");
  }
  if (protocolVersion !== PROTOCOL_VERSION) {
    throw new Error(
      `Protocol version mismatch. Expected '${PROTOCOL_VERSION}', received '${protocolVersion}'.`,
    );
  }

  if (!isBridgeCommandName(command)) {
    throw new Error(
      `Bridge request 'command' must be one of: ${BRIDGE_COMMAND_NAMES.join(", ")}.`,
    );
  }

  if (requestId !== undefined && typeof requestId !== "string") {
    throw new Error("Bridge request 'requestId' must be a string when provided.");
  }

  if ("payload" in input && !isJsonValue(input.payload)) {
    throw new Error("Bridge request 'payload' must be valid JSON.");
  }

  const payload = isJsonObject(input.payload) ? input.payload : undefined;
  switch (command) {
    case "prepare-import-source":
    case "preview-import-source":
    case "commit-import-source":
    case "import-source":
      parseLocalMode(payload?.localMode);
      break;
    case "upsert-virtual-group":
    case "assign-to-virtual-group":
      parseVirtualGroupInput(payload);
      break;
    case "virtual-group-catalog":
    case "dissolve-virtual-group":
    case "preview-legacy-collection-upgrade":
    case "upgrade-legacy-collection":
      if (input.payload !== undefined && !payload) throw new Error("Expected a JSON object.");
      break;
    case "restore-collection-sources":
      if (payload?.force !== undefined && typeof payload.force !== "boolean") throw new Error("force must be boolean.");
      break;
    case "relocate-local-source":
      for (const field of ["sourceId", "newPath"]) {
        const value = payload?.[field];
        if (typeof value !== "string" || !value.trim()) throw new Error(field + " must be a non-empty string.");
      }
      break;
    case "absorb-local-scan-skill":
      parseAbsorbLocalScanSkill(payload);
      break;
    case "confirm-portable-sync-commit":
      parseSyncConfirmation(payload);
      break;
    case "set-portable-sync-enabled":
      if (typeof payload?.enabled !== "boolean") throw new Error("enabled must be boolean.");
      break;
    case "reconcile-portable-sync-bundle":
      parseRemoteFiles(payload?.remoteFiles);
      if (payload?.dryRun !== undefined && typeof payload.dryRun !== "boolean") throw new Error("dryRun must be boolean.");
      break;
    case "portable-sync-status":
    case "export-portable-sync-bundle":
    case "ai-get-snapshot":
    case "ai-upsert-provider":
    case "ai-delete-provider":
    case "ai-set-provider-region":
    case "ai-toggle-provider":
    case "ai-set-api-key":
    case "ai-clear-api-key":
    case "ai-reveal-api-key":
    case "ai-fetch-provider-models":
    case "ai-toggle-provider-model":
    case "ai-add-custom-models":
    case "ai-select-all-models":
    case "ai-clear-all-models":
    case "ai-update-settings":
    case "ai-test-provider-connection":
    case "ai-test-provider-model":
    case "ai-draft-skill-note":
    case "ai-draft-group-note":
    case "ai-fill-missing-group-notes":
    case "ai-translate-document":
    case "ai-suggest-group-tags":
    case "detect-local-git-associations":
    case "convert-local-sources-to-git":
      if (input.payload !== undefined && !payload) throw new Error("Expected a JSON object.");
      break;
  }

  return {
    protocolVersion,
    command,
    ...(requestId ? { requestId } : {}),
    ...("payload" in input ? { payload: input.payload } : {}),
  };
}

export function buildBridgeResponse(args: {
  command: BridgeCommandName;
  requestId?: string;
  ok: boolean;
  data?: JsonValue;
  warnings?: BridgeError[];
  errors?: BridgeError[];
}): BridgeResponse {
  return {
    protocolVersion: PROTOCOL_VERSION,
    command: args.command,
    ...(args.requestId ? { requestId: args.requestId } : {}),
    ok: args.ok,
    ...(args.data !== undefined ? { data: args.data } : {}),
    warnings: args.warnings ?? [],
    errors: args.errors ?? [],
  };
}

export function isJsonObject(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function isJsonValue(value: unknown): value is JsonValue {
  if (
    value === null ||
    typeof value === "string" ||
    typeof value === "number" ||
    typeof value === "boolean"
  ) {
    return true;
  }
  if (Array.isArray(value)) {
    return value.every((item) => isJsonValue(item));
  }
  if (isJsonObject(value)) {
    return Object.values(value).every((item) => isJsonValue(item));
  }
  return false;
}

export function isBridgeCommandName(value: unknown): value is BridgeCommandName {
  return typeof value === "string" && BRIDGE_COMMAND_NAME_SET.has(value);
}
