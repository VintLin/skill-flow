import {
  BRIDGE_COMMAND_NAMES,
  buildBridgeResponse,
  type BridgeCommandName,
  type BridgeRequest,
  type BridgeResponse,
  isJsonObject,
  parseClearCache,
  parseLocalMode,
  parseVirtualGroupInput,
  parseRemoteFiles,
  parseAbsorbLocalScanSkill,
  parseResolveLocalScanGroup,
  parseSyncConfirmation,
  validateCachePreview,
  type JsonObject,
  type JsonValue,
} from "@skill-flow/shared-types/protocol";
import {
  USAGE_AGENTS,
  type DraftBinding,
  type ImportDraft,
  type ProjectScope,
  type UsageAgent,
  type UsageConfidence,
  type UsageRefreshTrigger,
  type UsageSnapshotFilters,
  type SourceUpdateProgress,
  type UpdateResolution,
  type SkillUpdateAutomationPolicy,
  type SkillRouterPreferences,
} from "@skill-flow/domain/types";
import type {
  SkillFlowApp,
  MigrateExternalSkillInput,
} from "@skill-flow/query/runtime";

type BridgeFailure = {
  code: string;
  message: string;
};

type BridgeResult<T> = {
  ok: true;
  data: T;
  warnings: Array<{ code: string; message: string }>;
  errors: Array<{ code: string; message: string }>;
} | {
  ok: false;
  data?: T;
  warnings: Array<{ code: string; message: string }>;
  errors: Array<{ code: string; message: string }>;
};

type BridgeCommandHandler = (
  app: SkillFlowApp, request: BridgeRequest,
  onUpdateProgress?: (progress: SourceUpdateProgress) => void,
) => Promise<BridgeResponse>;
type BridgeCommandHandlerMap = Record<BridgeCommandName, BridgeCommandHandler>;
type BridgeResultCommand<T> = () => Promise<BridgeResult<T>>;
type BridgeValueCommand<T> = () => Promise<T>;

type CollectionSkillRef = {
  sourceId: string;
  leafId: string;
  skillPath?: string;
};

type CollectionBridgeApp = {
  createCollection(args: {
    displayName: string;
    skills: CollectionSkillRef[];
    enabledTargets: string[];
  }): Promise<BridgeResult<unknown>>;
  mergeGroups(args: {
    displayName: string;
    sourceIds: string[];
    enabledTargets: string[];
  }): Promise<BridgeResult<unknown>>;
  restoreCollectionSources(collectionId: string): Promise<BridgeResult<unknown>>;
};

export async function executeBridgeRequest(
  app: SkillFlowApp,
  request: BridgeRequest,
  onUpdateProgress?: (progress: SourceUpdateProgress) => void,
): Promise<BridgeResponse> {
  try {
    const previousCaller = process.env.SKILL_FLOW_CALLER;
    process.env.SKILL_FLOW_CALLER = previousCaller?.trim() || "bridge";
    try {
      if (!BRIDGE_COMMAND_NAMES.includes(request.command as BridgeCommandName)) {
        return buildResponseWithRequest({
          request,
          ok: false,
          errors: [
            {
              code: "UNSUPPORTED_COMMAND",
              message: `Bridge command '${request.command}' is not supported.`,
            },
          ],
        });
      }
      return await bridgeCommandHandlers[request.command](app, request, onUpdateProgress);
    } finally {
      if (previousCaller === undefined) {
        delete process.env.SKILL_FLOW_CALLER;
      } else {
        process.env.SKILL_FLOW_CALLER = previousCaller;
      }
    }
  } catch (error) {
    return buildResponseWithRequest({
      request,
      ok: false,
      errors: [
        {
          code: "BRIDGE_REQUEST_INVALID",
          message: error instanceof Error ? error.message : String(error),
        },
      ],
    });
  }
}

export function getBridgeCommandHandlerNames(): BridgeCommandName[] {
  return BRIDGE_COMMAND_NAMES.filter((command) => bridgeCommandHandlers[command]);
}

const bridgeCommandHandlers = {
  "relocate-local-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const id = expectString(payload.sourceId, "sourceId", request.command);
    const newPath = expectString(payload.newPath, "newPath", request.command);
    return runBridgeMutationWithWorkspace(app, request, () => app.relocateLocalSource(id, newPath));
  },
  "absorb-local-scan-skill": async (app, request) => {
    const input = parseAbsorbLocalScanSkill(request.payload);
    return runBridgeMutationWithWorkspace(app, request, () => app.absorbLocalScanSkill(input));
  },
  "resolve-local-scan-group": async (app, request) => {
    const input = parseResolveLocalScanGroup(request.payload);
    return runBridgeMutationWithWorkspace(app, request, () => app.resolveLocalScanGroup(input));
  },
  "confirm-portable-sync-commit": async (app, request) => {
    const input = parseSyncConfirmation(request.payload);
    return runBridgeValue(request, () => app.confirmPortableSyncCommit(input));
  },
  "portable-sync-status": (app, request) => runBridgeValue(request, () => app.getPortableSyncStatus()),
  "set-portable-sync-enabled": async (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const enabled = expectBoolean(payload.enabled, "enabled", request.command);
    return runBridgeValue(request, () => app.setPortableSyncEnabled(enabled));
  },
  "export-portable-sync-bundle": (app, request) => runBridgeValue(request, () => app.exportPortableSyncBundle()),
  "reconcile-portable-sync-bundle": async (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const remoteFiles = parseRemoteFiles(payload.remoteFiles);
    const dryRun = expectOptionalBoolean(payload.dryRun, "dryRun", request.command) ?? false;
    const data = await app.reconcilePortableSyncBundle(remoteFiles, { dryRun });
    const result = async () => ({ ok: true as const, data, warnings: data.warnings, errors: [] });
    return data.changed && !dryRun
      ? runBridgeMutationWithWorkspace(app, request, result)
      : runBridgeResult(request, result);
  },
  bootstrap: async (app, request) => {
    const payload = expectOptionalObject(request.payload, "bootstrap");
    const includeExternalCandidates = payload?.includeExternalCandidates === true;
    const result = await app.bootstrapWorkspaceState();
    if (!result.ok || includeExternalCandidates) {
      return runBridgeResult(request, async () => result);
    }
    return runBridgeResult(request, async () => ({
      ...result,
      data: { ...result.data, externalCandidates: [] },
    }));
  },
  "scan-external-candidates": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "scan-external-candidates");
    if (payload?.refresh !== undefined) expectBoolean(payload.refresh, "refresh", "scan-external-candidates");
    // Bridge Protocol 1.0 keeps `refresh` in the request shape. The runtime performs a
    // fresh scan on every call and has no persisted candidate cache, so validating the
    // field preserves compatibility without introducing a second code path.
    return runBridgeResult(request, () => app.scanExternalCandidates());
  },
  list: (app, request) => runBridgeResult(request, () => app.listWorkflows()),
  "inspect-state-migration": (app, request) => runBridgeValue(request, () => app.inspectStateMigration()),
  "migrate-state": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "migrate-state");
    const to = expectMigrationTarget(payload.to);
    const dryRun = expectOptionalBoolean(payload.dryRun, "dryRun", "migrate-state");
    const backup = expectOptionalBoolean(payload.backup, "backup", "migrate-state");
    const tolerateOrphanSources = expectOptionalBoolean(
      payload.tolerateOrphanSources,
      "tolerateOrphanSources",
      "migrate-state",
    );
    return runBridgeValue(request, () => app.migrateState({
      to,
      ...(dryRun !== undefined ? { dryRun } : {}),
      ...(backup !== undefined ? { backup } : {}),
      ...(tolerateOrphanSources !== undefined ? { tolerateOrphanSources } : {}),
    }));
  },
  inspect: async (app, request) => {
    const payload = expectObjectPayload(request.payload, "inspect");
    const sourceId = expectString(payload.sourceId, "sourceId", "inspect");
    const scope = expectProjectScope(payload.scope);
    return runBridgeResult(request, () => app.inspectSource(sourceId, scope));
  },
  "inspect-router": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "inspect-router");
    const target = payload ? expectOptionalString(payload.target, "target", "inspect-router") : undefined;
    const sourceId = payload ? expectOptionalString(payload.sourceId, "sourceId", "inspect-router") : undefined;
    return runBridgeResult(request, () => app.inspectRouter({
      ...(target !== undefined ? { target } : {}),
      ...(sourceId !== undefined ? { sourceId } : {}),
    }));
  },
  "inspect-skill-security": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "inspect-skill-security");
    const sourceId = expectString(payload.sourceId, "sourceId", "inspect-skill-security");
    const leafId = expectString(payload.leafId, "leafId", "inspect-skill-security");
    const refresh = expectOptionalBoolean(payload.refresh, "refresh", "inspect-skill-security") ?? false;
    return runBridgeResult(request, () => app.inspectSkillSecurity(sourceId, leafId, refresh));
  },
  "inspect-enrichment": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "inspect-enrichment");
    const sourceId = expectString(payload.sourceId, "sourceId", "inspect-enrichment");
    return runBridgeResult(request, () => app.inspectSourceEnrichment(sourceId));
  },
  "search-import-groups": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "search-import-groups");
    const query = payload ? expectOptionalString(payload.query, "query", "search-import-groups") : undefined;
    return runBridgeResult(request, () => app.searchImportGroups(query ?? ""));
  },
  "scan-local-import-groups": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "scan-local-import-groups");
    const localPath = payload ? expectOptionalString(payload.path, "path", "scan-local-import-groups") : undefined;
    const includeSecurityScan = payload
      ? expectOptionalBoolean(payload.includeSecurityScan, "includeSecurityScan", "scan-local-import-groups")
      : undefined;
    return runBridgeResult(request, () => includeSecurityScan === undefined
      ? app.scanLocalImportGroups(localPath)
      : app.scanLocalImportGroups(localPath, includeSecurityScan));
  },
  "prepare-import-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "prepare-import-source");
    const locator = expectString(payload.locator, "locator", "prepare-import-source");
    const localMode = parseLocalMode(payload.localMode);
    return runBridgeResult(request, () => localMode ? app.prepareImportSource(locator, { localMode }) : app.prepareImportSource(locator));
  },
  "preview-import-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "preview-import-source");
    const locator = expectString(payload.locator, "locator", "preview-import-source");
    const includeSecurityScan = expectOptionalBoolean(payload.includeSecurityScan, "includeSecurityScan", "preview-import-source");
    const localMode = parseLocalMode(payload.localMode);
    if (localMode) return runBridgeResult(request, () => app.previewImportSource(locator, includeSecurityScan, { localMode }));
    return runBridgeResult(request, () => includeSecurityScan === undefined
      ? app.previewImportSource(locator)
      : app.previewImportSource(locator, includeSecurityScan));
  },
  "commit-import-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "commit-import-source");
    const preparationId = expectString(payload.preparationId, "preparationId", "commit-import-source");
    const draft = expectOptionalImportDraft(payload.draft);
    const scope = expectProjectScope(payload.scope);
    const acknowledgeSecurityWarnings = expectOptionalBoolean(
      payload.acknowledgeSecurityWarnings,
      "acknowledgeSecurityWarnings",
      "commit-import-source",
    ) ?? false;
    const localMode = parseLocalMode(payload.localMode);
    return runBridgeMutationWithWorkspace(app, request, () => app.commitPreparedImportSource(
      preparationId, draft, scope, acknowledgeSecurityWarnings, ...(localMode ? [{ localMode }] : []),
    ));
  },
  "import-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "import-source");
    const locator = expectString(payload.locator, "locator", "import-source");
    const draft = expectOptionalImportDraft(payload.draft);
    const scope = expectProjectScope(payload.scope);
    const acknowledgeSecurityWarnings = expectOptionalBoolean(
      payload.acknowledgeSecurityWarnings,
      "acknowledgeSecurityWarnings",
      "import-source",
    ) ?? false;
    const localMode = parseLocalMode(payload.localMode);
    return runBridgeMutationWithWorkspace(app, request, () => app.importSource(
      locator, draft, scope, acknowledgeSecurityWarnings, ...(localMode ? [{ localMode }] : []),
    ));
  },
  "toggle-pin": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "toggle-pin");
    const sourceId = expectString(payload.sourceId, "sourceId", "toggle-pin");
    return runBridgeResult(request, () => app.togglePinnedSource(sourceId));
  },
  "rename-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "rename-source");
    const sourceId = expectString(payload.sourceId, "sourceId", "rename-source");
    const displayName = expectPossiblyEmptyString(payload.displayName, "displayName", "rename-source");
    return runBridgeResult(request, () => app.renameSource(sourceId, displayName));
  },
  "virtual-group-catalog": (app, request) => runBridgeResult(request, () => app.listVirtualGroupCatalog()),
  "upsert-virtual-group": (app, request) => {
    const input = parseVirtualGroupInput(request.payload);
    return runBridgeResult(request, () => app.upsertVirtualGroup(input));
  },
  "assign-to-virtual-group": (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const input = parseVirtualGroupInput(payload);
    const groupId = expectString(payload.groupId, "groupId", request.command);
    const sourceId = expectOptionalString(payload.sourceId, "sourceId", request.command);
    const leafId = expectOptionalString(payload.leafId, "leafId", request.command);
    const relativePath = expectOptionalString(payload.relativePath, "relativePath", request.command);
    if (!sourceId && !input.wholeSourceIds?.length && !input.leafRefs?.length && !input.explicitOriginLeafRefs?.length) {
      throw new Error("Specify a source or skill to assign.");
    }
    if (leafId === "" || relativePath === "") throw new Error("Empty skill reference.");
    return runBridgeResult(request, () => app.assignToVirtualGroup({ ...input, groupId,
      ...(sourceId ? { sourceId } : {}), ...(leafId ? { leafId } : {}), ...(relativePath ? { relativePath } : {}) }));
  },
  "dissolve-virtual-group": (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const id = expectString(payload.groupId, "groupId", request.command);
    return runBridgeResult(request, () => app.dissolveVirtualGroup(id));
  },
  "preview-legacy-collection-upgrade": (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const id = expectString(payload.collectionId, "collectionId", request.command);
    return runBridgeResult(request, () => app.previewLegacyCollectionUpgrade(id));
  },
  "upgrade-legacy-collection": (app, request) => {
    const payload = expectObjectPayload(request.payload, request.command);
    const id = expectString(payload.collectionId, "collectionId", request.command);
    return runBridgeResult(request, () => app.upgradeLegacyCollection(id));
  },
  "create-collection": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "create-collection");
    const displayName = expectString(payload.displayName, "displayName", "create-collection");
    const skills = parseCollectionSkillRefs(payload.skills, "create-collection");
    const enabledTargets = parseOptionalStringArray(
      payload.enabledTargets,
      "create-collection.enabledTargets",
    ) ?? [];
    return runBridgeResult(request, () => (app as SkillFlowApp & CollectionBridgeApp).createCollection({
      displayName,
      skills,
      enabledTargets,
    }));
  },
  "merge-groups": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "merge-groups");
    const displayName = expectString(payload.displayName, "displayName", "merge-groups");
    const sourceIds = parseRequiredStringArray(payload.sourceIds, "merge-groups.sourceIds");
    const enabledTargets = parseOptionalStringArray(
      payload.enabledTargets,
      "merge-groups.enabledTargets",
    ) ?? [];
    return runBridgeResult(request, () => (app as SkillFlowApp & CollectionBridgeApp).mergeGroups({
      displayName,
      sourceIds,
      enabledTargets,
    }));
  },
  "restore-collection-sources": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "restore-collection-sources");
    const collectionId = expectString(
      payload.collectionId,
      "collectionId",
      "restore-collection-sources",
    );
    const force = expectOptionalBoolean(payload.force, "force", request.command);
    return runBridgeResult(request, () => force === undefined
      ? app.restoreCollectionSources(collectionId)
      : app.restoreCollectionSources(collectionId, { force }));
  },
  doctor: (app, request) => {
    const payload = request.payload === undefined ? {} : expectObjectPayload(request.payload, "doctor");
    if ("cache" in payload || "digest" in payload || "groups" in payload) {
      throw new Error("Use preview-cache or clear-cache for cache operations.");
    }
    const projectPath = expectOptionalString(payload.projectPath, "projectPath", "doctor");
    const includeProjectScope = expectOptionalBoolean(payload.includeProjectScope, "includeProjectScope", "doctor");
    return runBridgeResult(request, () => projectPath === undefined && includeProjectScope === undefined
      ? app.doctor()
      : app.doctor({
        ...(projectPath === undefined ? {} : { projectPath }),
        ...(includeProjectScope === undefined ? {} : { includeProjectScope }),
      }));
  },
  "preview-cache": (app, request) => {
    validateCachePreview(request.payload);
    return runBridgeResult(request, () => app.previewCache());
  },
  "clear-cache": (app, request) => {
    const { digest, groups } = parseClearCache(request.payload);
    return runBridgeResult(request, () => app.clearCache(digest, groups));
  },
  "adopt-external-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "adopt-external-source");
    const paths = parseRequiredStringArray(payload.paths, "adopt-external-source.paths");
    const displayName = expectOptionalString(payload.displayName, "displayName", "adopt-external-source");
    return runBridgeResult(request, () => app.adoptExternalSource(paths, {
      ...(displayName !== undefined ? { displayName } : {}),
    }));
  },
  "migrate-external-skill": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "migrate-external-skill");
    const targetIds = parseRequiredStringArray(payload.targetIds, "migrate-external-skill.targetIds");
    const strategyByTarget = parseOptionalStrategyByTarget(payload.strategyByTarget, "migrate-external-skill.strategyByTarget");
    const input: MigrateExternalSkillInput = {
      candidateId: expectString(payload.candidateId, "candidateId", "migrate-external-skill"),
      destination: expectString(payload.destination, "destination", "migrate-external-skill") as "managed-source",
      targetIds,
      ...(strategyByTarget ? { strategyByTarget } : {}),
      expectedContentHash: expectString(payload.expectedContentHash, "expectedContentHash", "migrate-external-skill"),
    };
    if (input.destination !== "managed-source") throw new Error("Field 'destination' must be 'managed-source'.");
    return runBridgeMutationWithWorkspace(app, request, () => app.migrateExternalSkill(input));
  },
  "configure-external-source": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "configure-external-source");
    const sourceId = expectString(payload.sourceId, "sourceId", "configure-external-source");
    const updateSteps = payload.updateSteps === undefined
      ? undefined
      : parseExternalCommandSteps(payload.updateSteps, "configure-external-source.updateSteps");
    const versionProbe = payload.versionProbe === undefined
      ? undefined
      : parseExternalCommandStep(payload.versionProbe, "configure-external-source.versionProbe");
    const upstream = payload.upstream === undefined
      ? undefined
      : parseExternalUpstream(payload.upstream);
    if (!updateSteps && !versionProbe && !upstream) {
      throw new Error("Bridge command 'configure-external-source' requires updateSteps, versionProbe, or upstream.");
    }
    return runBridgeResult(request, () => app.configureExternalSource(sourceId, {
      ...(updateSteps ? { updateSteps } : {}),
      ...(versionProbe ? { versionProbe } : {}),
      ...(upstream ? { upstream } : {}),
    }));
  },
  "external-status": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "external-status");
    const sourceId = expectString(payload.sourceId, "sourceId", "external-status");
    return runBridgeResult(request, () => app.refreshExternalSource(sourceId));
  },
  "external-update": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "external-update");
    const sourceId = expectString(payload.sourceId, "sourceId", "external-update");
    if (payload.confirmExternalUpdate !== true) {
      throw new Error("Bridge command 'external-update' requires confirmExternalUpdate: true.");
    }
    return runBridgeResult(request, () => app.updateExternalSource(sourceId));
  },
  "refresh-usage": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "refresh-usage");
    const trigger = expectOptionalUsageRefreshTrigger(payload?.trigger);
    return runBridgeValue(request, () => app.refreshUsageObservations({
      trigger: trigger ?? "scheduled",
    }));
  },
  "usage-snapshot": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "usage-snapshot");
    return runBridgeValue(request, () => app.getUsageSnapshot(parseUsageSnapshotFilters(payload)));
  },
  add: async (app, request) => {
    const payload = expectObjectPayload(request.payload, "add");
    const locator = expectString(payload.locator, "locator", "add");
    const options = expectOptionalObject(payload.options, "add.options");
    const applyNow = payload.applyNow === true;
    return runBridgeResult(request, () => applyNow
      ? app.addSource(locator, options as Parameters<SkillFlowApp["addSource"]>[1])
      : app.prepareAddSource(locator, options as Parameters<SkillFlowApp["prepareAddSource"]>[1]));
  },
  apply: async (app, request) => {
    const payload = expectObjectPayload(request.payload, "apply");
    const sourceId = expectString(payload.sourceId, "sourceId", "apply");
    const draft = expectDraftBinding(payload.draft);
    const scope = expectProjectScope(payload.scope);
    const syncProjectScope = expectOptionalBoolean(payload.syncProjectScope, "syncProjectScope", "apply");
    return runBridgeResult(request, () => syncProjectScope === undefined
      ? app.applyDraft(sourceId, draft, scope)
      : app.applyDraft(sourceId, draft, scope, { syncProjectScope }));
  },
  update: async (app, request, onUpdateProgress) => {
    const payload = expectOptionalObject(request.payload, "update");
    const sourceIds = parseOptionalStringArray(payload?.sourceIds, "update.sourceIds");
    const mode = parseOptionalUpdateMode(payload?.mode, "update.mode");
    const archive = parseOptionalArchiveMode(payload?.archive, "update.archive");
    const resolutions = parseOptionalUpdateResolutions(payload?.resolutions, "update.resolutions");
    const checkToken = expectOptionalString(payload?.checkToken, "checkToken", "update");
    // `checkToken` is part of the Bridge Protocol 1.0 request shape. updateSources always
    // re-runs its own update check under the mutation lock, so the token is forwarded for
    // caller compatibility and deliberately does not bypass that consistency check.
    return runBridgeMutationWithWorkspace(app, request, () => app.updateSources(sourceIds, onUpdateProgress, {
      ...(mode ? { mode } : {}),
      ...(archive ? { archive } : {}),
      ...(resolutions ? { resolutions } : {}),
      ...(checkToken ? { checkToken } : {}),
    }));
  },
  "check-updates": async (app, request) => {
    const payload = expectOptionalObject(request.payload, "check-updates");
    const sourceIds = parseOptionalStringArray(payload?.sourceIds, "check-updates.sourceIds");
    const projectIds = parseOptionalStringArray(payload?.projectIds, "check-updates.projectIds");
    const includeExternal = expectOptionalBoolean(payload?.includeExternal, "includeExternal", "check-updates");
    const forceScan = expectOptionalBoolean(payload?.forceScan, "forceScan", "check-updates");
    return runBridgeResult(request, () => app.checkUpdates({
      ...(sourceIds ? { sourceIds } : {}),
      ...(projectIds ? { projectIds } : {}),
      ...(includeExternal !== undefined ? { includeExternal } : {}),
      ...(forceScan !== undefined ? { forceScan } : {}),
    }));
  },
  uninstall: async (app, request) => {
    const payload = expectObjectPayload(request.payload, "uninstall");
    const sourceIds = parseRequiredStringArray(payload.sourceIds, "uninstall.sourceIds");
    const rawDisposition = expectOptionalString(payload.disposition, "disposition", "uninstall");
    let disposition: "backup" | "restore-original" | "trash" | undefined;
    if (rawDisposition !== undefined) {
      if (rawDisposition !== "backup" && rawDisposition !== "restore-original" && rawDisposition !== "trash") {
        throw new Error("Field 'disposition' must be 'backup', 'restore-original', or 'trash'.");
      }
      disposition = rawDisposition;
    }
    return runBridgeResult(
      request,
      () => app.uninstall(sourceIds, disposition ? { disposition } : {}),
      { includeSuccessWarnings: false },
    );
  },
  "upsert-project": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "upsert-project");
    const projectPath = expectString(payload.projectPath, "projectPath", "upsert-project");
    const projectId = expectOptionalString(payload.projectId, "projectId", "upsert-project");
    const title = expectOptionalString(payload.title, "title", "upsert-project");
    return runBridgeMutationWithWorkspace(app, request, () => app.upsertProject({
      projectPath,
      ...(projectId !== undefined ? { projectId } : {}),
      ...(title !== undefined ? { title } : {}),
    }));
  },
  "forget-project": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "forget-project");
    const projectId = expectString(payload.projectId, "projectId", "forget-project");
    return runBridgeResult(request, () => app.forgetProject(projectId));
  },
  "select-project-scope": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "select-project-scope");
    const scope = expectProjectScope(payload.scope);
    return runBridgeResult(request, () => app.selectProjectScope(scope));
  },
  "project-scope-status": async (app, request) => {
    const payload = request.payload === undefined ? {} : expectObjectPayload(request.payload, "project-scope-status");
    const projectId = expectOptionalString(payload.projectId, "projectId", "project-scope-status");
    const projectPath = expectOptionalString(payload.projectPath, "projectPath", "project-scope-status");
    const includeWorktrees = expectOptionalBoolean(payload.includeWorktrees, "includeWorktrees", "project-scope-status");
    return runBridgeResult(request, () => app.projectScopeStatus({
      ...(projectId !== undefined ? { projectId } : {}),
      ...(projectPath !== undefined ? { projectPath } : {}),
      ...(includeWorktrees !== undefined ? { includeWorktrees } : {}),
    }));
  },
  "sync-project-scope": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "sync-project-scope");
    const projectId = expectString(payload.projectId, "projectId", "sync-project-scope");
    const mode = payload.mode === undefined ? undefined : expectProjectScopeSyncMode(payload.mode);
    const includeWorktrees = expectOptionalBoolean(payload.includeWorktrees, "includeWorktrees", "sync-project-scope");
    const expectedPolicyUpdatedAt = expectOptionalString(payload.expectedPolicyUpdatedAt, "expectedPolicyUpdatedAt", "sync-project-scope");
    return runBridgeResult(request, () => app.syncProjectScope({
      projectId,
      ...(mode !== undefined ? { mode } : {}),
      ...(includeWorktrees !== undefined ? { includeWorktrees } : {}),
      ...(expectedPolicyUpdatedAt !== undefined ? { expectedPolicyUpdatedAt } : {}),
    }));
  },
  "set-project-skill-override": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "set-project-skill-override");
    const projectId = expectString(payload.projectId, "projectId", "set-project-skill-override");
    const target = expectString(payload.target, "target", "set-project-skill-override");
    if (target !== "claude-code") throw new Error("Field 'target' must be 'claude-code'.");
    const entries = parseProjectSkillOverrideEntries(payload.entries);
    const expectedPolicyUpdatedAt = expectOptionalString(payload.expectedPolicyUpdatedAt, "expectedPolicyUpdatedAt", "set-project-skill-override");
    return runBridgeResult(request, () => app.setProjectSkillOverride({
      projectId,
      target,
      entries,
      ...(expectedPolicyUpdatedAt !== undefined ? { expectedPolicyUpdatedAt } : {}),
    }));
  },
  "save-skill-document": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "save-skill-document");
    const sourceId = expectString(payload.sourceId, "sourceId", "save-skill-document");
    const leafId = expectString(payload.leafId, "leafId", "save-skill-document");
    const relativePath = expectString(payload.relativePath, "relativePath", "save-skill-document");
    const openedContentHash = expectString(payload.openedContentHash, "openedContentHash", "save-skill-document");
    const content = expectString(payload.content, "content", "save-skill-document");
    return runBridgeMutationWithWorkspace(app, request, () => app.saveSkillDocument({
      sourceId,
      leafId,
      relativePath,
      openedContentHash,
      content,
    }));
  },
  "save-settings": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "save-settings");
    const customTargets = payload.customTargets === undefined ? undefined : expectCustomTargets(payload.customTargets);
    const agentDisplayOrder = parseOptionalStringArray(
      payload.agentDisplayOrder,
      "save-settings.agentDisplayOrder",
    );
    const skillUpdateAutomation = parseOptionalSkillUpdateAutomation(
      payload.skillUpdateAutomation,
      "save-settings.skillUpdateAutomation",
    );
    const skillRouter = parseOptionalSkillRouterPreferences(payload.skillRouter, "save-settings.skillRouter");
    const targetStrategyOverrides = parseOptionalTargetStrategyOverrides(
      payload.targetStrategyOverrides,
      "save-settings.targetStrategyOverrides",
    );
    return runBridgeResult(request, () => app.saveSettings({
      ...(customTargets ? { customTargets } : {}),
      ...(agentDisplayOrder ? { agentDisplayOrder } : {}),
      ...(skillUpdateAutomation ? { skillUpdateAutomation } : {}),
      ...(skillRouter ? { skillRouter } : {}),
      ...(targetStrategyOverrides ? { targetStrategyOverrides } : {}),
    }));
  },
  "agent-effective-view": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "agent-effective-view");
    const agentId = expectString(payload.agentId, "agentId", "agent-effective-view");
    const scope = expectProjectScope(payload.scope);
    const sourceIds = parseOptionalStringArray(payload.sourceIds, "agent-effective-view.sourceIds");
    return runBridgeResult(request, () => app.getAgentEffectiveView({
      agentId,
      scope,
      ...(sourceIds ? { sourceIds } : {}),
    }));
  },
  "copy-agent-configuration": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "copy-agent-configuration");
    const fromAgentId = expectString(payload.fromAgentId, "fromAgentId", "copy-agent-configuration");
    const toAgentId = expectString(payload.toAgentId, "toAgentId", "copy-agent-configuration");
    const scope = expectProjectScope(payload.scope);
    const sourceIds = parseOptionalStringArray(payload.sourceIds, "copy-agent-configuration.sourceIds");
    const conflictPolicy = payload.conflictPolicy;
    if (conflictPolicy !== "replace-target-agent" && conflictPolicy !== "only-fill-empty") {
      throw new Error("Field 'conflictPolicy' must be 'replace-target-agent' or 'only-fill-empty'.");
    }
    return runBridgeResult(request, () => app.copyAgentConfiguration({
      fromAgentId,
      toAgentId,
      scope,
      conflictPolicy,
      ...(sourceIds ? { sourceIds } : {}),
    }));
  },
  "bulk-source-operation": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "bulk-source-operation");
    const operation = payload.operation;
    if (operation !== "set-targets" && operation !== "add-tags" && operation !== "update" && operation !== "uninstall") {
      throw new Error("Field 'operation' must be 'set-targets', 'add-tags', 'update', or 'uninstall'.");
    }
    const sourceIds = parseRequiredStringArray(payload.sourceIds, "bulk-source-operation.sourceIds");
    const targetIds = parseOptionalStringArray(payload.targetIds, "bulk-source-operation.targetIds");
    const tagIds = parseOptionalStringArray(payload.tagIds, "bulk-source-operation.tagIds");
    const scope = payload.scope === undefined ? undefined : expectProjectScope(payload.scope);
    return runBridgeMutationWithWorkspace(app, request, () => app.bulkSourceOperation({
      operation,
      sourceIds,
      ...(targetIds ? { targetIds } : {}),
      ...(tagIds ? { tagIds } : {}),
      ...(scope ? { scope } : {}),
    }));
  },
  "ai-get-snapshot": (app, request) => runBridgeResult(request, () => app.getAiSnapshot()),
  "ai-upsert-provider": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-upsert-provider");
    const id = expectOptionalString(payload.id, "id", "ai-upsert-provider");
    const presetId = expectOptionalString(payload.presetId, "presetId", "ai-upsert-provider");
    const name = expectOptionalString(payload.name, "name", "ai-upsert-provider");
    const kindRaw = expectOptionalString(payload.kind, "kind", "ai-upsert-provider");
    if (kindRaw !== undefined && kindRaw !== "remote-api" && kindRaw !== "local-service") {
      throw new Error("Field 'kind' must be 'remote-api' or 'local-service'.");
    }
    const regionId = expectOptionalString(payload.regionId, "regionId", "ai-upsert-provider");
    const icon = expectOptionalString(payload.icon, "icon", "ai-upsert-provider");
    const endpoint = expectOptionalString(payload.endpoint, "endpoint", "ai-upsert-provider");
    const enabled = expectOptionalBoolean(payload.enabled, "enabled", "ai-upsert-provider");
    const noKey = expectOptionalBoolean(payload.noKey, "noKey", "ai-upsert-provider");
    const noList = expectOptionalBoolean(payload.noList, "noList", "ai-upsert-provider");
    const apiKey = payload.apiKey === undefined
      ? undefined
      : expectPossiblyEmptyString(payload.apiKey, "apiKey", "ai-upsert-provider");
    const enabledModels = parseOptionalStringArray(payload.enabledModels, "ai-upsert-provider.enabledModels");
    return runBridgeResult(request, () => app.upsertAiProvider({
      ...(id !== undefined ? { id } : {}),
      ...(presetId !== undefined ? { presetId } : {}),
      ...(name !== undefined ? { name } : {}),
      ...(kindRaw !== undefined ? { kind: kindRaw } : {}),
      ...(regionId !== undefined ? { regionId } : {}),
      ...(icon !== undefined ? { icon } : {}),
      ...(endpoint !== undefined ? { endpoint } : {}),
      ...(enabled !== undefined ? { enabled } : {}),
      ...(noKey !== undefined ? { noKey } : {}),
      ...(noList !== undefined ? { noList } : {}),
      ...(apiKey !== undefined ? { apiKey } : {}),
      ...(enabledModels !== undefined ? { enabledModels } : {}),
    }));
  },
  "ai-delete-provider": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-delete-provider");
    const providerId = expectString(payload.providerId, "providerId", "ai-delete-provider");
    return runBridgeResult(request, () => app.deleteAiProvider(providerId));
  },
  "ai-set-provider-region": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-set-provider-region");
    const providerId = expectString(payload.providerId, "providerId", "ai-set-provider-region");
    const regionId = expectString(payload.regionId, "regionId", "ai-set-provider-region");
    return runBridgeResult(request, () => app.setAiProviderRegion(providerId, regionId));
  },
  "ai-toggle-provider": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-toggle-provider");
    const providerId = expectString(payload.providerId, "providerId", "ai-toggle-provider");
    const enabled = expectBoolean(payload.enabled, "enabled", "ai-toggle-provider");
    return runBridgeResult(request, () => app.toggleAiProvider(providerId, enabled));
  },
  "ai-set-api-key": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-set-api-key");
    const providerId = expectString(payload.providerId, "providerId", "ai-set-api-key");
    const apiKey = expectPossiblyEmptyString(payload.apiKey, "apiKey", "ai-set-api-key");
    return runBridgeResult(request, () => app.setAiApiKey(providerId, apiKey));
  },
  "ai-clear-api-key": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-clear-api-key");
    const providerId = expectString(payload.providerId, "providerId", "ai-clear-api-key");
    return runBridgeResult(request, () => app.clearAiApiKey(providerId));
  },
  "ai-reveal-api-key": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-reveal-api-key");
    const providerId = expectString(payload.providerId, "providerId", "ai-reveal-api-key");
    return runBridgeResult(request, () => app.revealAiApiKey(providerId));
  },
  "ai-fetch-provider-models": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-fetch-provider-models");
    const providerId = expectString(payload.providerId, "providerId", "ai-fetch-provider-models");
    return runBridgeResult(request, () => app.fetchAiProviderModels(providerId));
  },
  "ai-toggle-provider-model": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-toggle-provider-model");
    const providerId = expectString(payload.providerId, "providerId", "ai-toggle-provider-model");
    const modelId = expectString(payload.modelId, "modelId", "ai-toggle-provider-model");
    const enabled = expectBoolean(payload.enabled, "enabled", "ai-toggle-provider-model");
    return runBridgeResult(request, () => app.toggleAiProviderModel(providerId, modelId, enabled));
  },
  "ai-add-custom-models": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-add-custom-models");
    const providerId = expectString(payload.providerId, "providerId", "ai-add-custom-models");
    const rawModels = payload.models;
    let models: string | string[];
    if (typeof rawModels === "string") {
      models = rawModels;
    } else if (Array.isArray(rawModels) && rawModels.every((item) => typeof item === "string")) {
      models = rawModels;
    } else {
      throw new Error("Bridge command 'ai-add-custom-models' requires 'models' as a string or array of strings.");
    }
    return runBridgeResult(request, () => app.addAiCustomModels(providerId, models));
  },
  "ai-select-all-models": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-select-all-models");
    const providerId = expectString(payload.providerId, "providerId", "ai-select-all-models");
    return runBridgeResult(request, () => app.selectAllAiModels(providerId));
  },
  "ai-clear-all-models": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-clear-all-models");
    const providerId = expectString(payload.providerId, "providerId", "ai-clear-all-models");
    return runBridgeResult(request, () => app.clearAllAiModels(providerId));
  },
  "ai-update-settings": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-update-settings");
    const defaultModelId = expectOptionalNullableString(payload.defaultModelId, "defaultModelId", "ai-update-settings");
    const summaryModelId = expectOptionalNullableString(payload.summaryModelId, "summaryModelId", "ai-update-settings");
    const translationModelId = expectOptionalNullableString(payload.translationModelId, "translationModelId", "ai-update-settings");
    const tagsModelId = expectOptionalNullableString(payload.tagsModelId, "tagsModelId", "ai-update-settings");
    const targetLanguage = expectOptionalNullableString(payload.targetLanguage, "targetLanguage", "ai-update-settings");
    const autoDraftNotesOnImport = expectOptionalBoolean(payload.autoDraftNotesOnImport, "autoDraftNotesOnImport", "ai-update-settings");
    const enableTagSuggestions = expectOptionalBoolean(payload.enableTagSuggestions, "enableTagSuggestions", "ai-update-settings");
    return runBridgeResult(request, () => app.updateAiSettings({
      ...(defaultModelId !== undefined ? { defaultModelId } : {}),
      ...(summaryModelId !== undefined ? { summaryModelId } : {}),
      ...(translationModelId !== undefined ? { translationModelId } : {}),
      ...(tagsModelId !== undefined ? { tagsModelId } : {}),
      ...(targetLanguage !== undefined ? { targetLanguage } : {}),
      ...(autoDraftNotesOnImport !== undefined ? { autoDraftNotesOnImport } : {}),
      ...(enableTagSuggestions !== undefined ? { enableTagSuggestions } : {}),
    }));
  },
  "ai-test-provider-connection": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-test-provider-connection");
    const providerId = expectString(payload.providerId, "providerId", "ai-test-provider-connection");
    return runBridgeResult(request, () => app.testAiProviderConnection(providerId));
  },
  "ai-test-provider-model": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-test-provider-model");
    const providerId = expectString(payload.providerId, "providerId", "ai-test-provider-model");
    const modelId = expectString(payload.modelId, "modelId", "ai-test-provider-model");
    return runBridgeResult(request, () => app.testAiProviderModel(providerId, modelId));
  },
  "ai-draft-skill-note": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-draft-skill-note");
    const sourceId = expectString(payload.sourceId, "sourceId", "ai-draft-skill-note");
    const leafId = expectString(payload.leafId, "leafId", "ai-draft-skill-note");
    const language = expectOptionalString(payload.language, "language", "ai-draft-skill-note");
    const force = expectOptionalBoolean(payload.force, "force", "ai-draft-skill-note");
    return runBridgeResult(request, () => app.draftSkillNote({
      sourceId,
      leafId,
      ...(language !== undefined ? { language } : {}),
      ...(force !== undefined ? { force } : {}),
    }));
  },
  "ai-draft-group-note": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-draft-group-note");
    const sourceId = expectString(payload.sourceId, "sourceId", "ai-draft-group-note");
    const language = expectOptionalString(payload.language, "language", "ai-draft-group-note");
    const force = expectOptionalBoolean(payload.force, "force", "ai-draft-group-note");
    return runBridgeResult(request, () => app.draftGroupNote({
      sourceId,
      ...(language !== undefined ? { language } : {}),
      ...(force !== undefined ? { force } : {}),
    }));
  },
  "ai-fill-missing-group-notes": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-fill-missing-group-notes");
    const sourceId = expectString(payload.sourceId, "sourceId", "ai-fill-missing-group-notes");
    const language = expectOptionalString(payload.language, "language", "ai-fill-missing-group-notes");
    return runBridgeResult(request, () => app.fillMissingGroupNotes({
      sourceId,
      ...(language !== undefined ? { language } : {}),
    }));
  },
  "ai-translate-document": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-translate-document");
    const sourceId = expectString(payload.sourceId, "sourceId", "ai-translate-document");
    const leafId = expectOptionalString(payload.leafId, "leafId", "ai-translate-document");
    const relativePath = expectOptionalString(payload.relativePath, "relativePath", "ai-translate-document");
    const content = expectString(payload.content, "content", "ai-translate-document");
    const targetLanguage = expectOptionalString(payload.targetLanguage, "targetLanguage", "ai-translate-document");
    const forceRetranslate = expectOptionalBoolean(payload.forceRetranslate, "forceRetranslate", "ai-translate-document");
    return runBridgeResult(request, () => app.translateDocument({
      sourceId,
      ...(leafId !== undefined ? { leafId } : {}),
      ...(relativePath !== undefined ? { relativePath } : {}),
      content,
      ...(targetLanguage !== undefined ? { targetLanguage } : {}),
      ...(forceRetranslate !== undefined ? { forceRetranslate } : {}),
    }));
  },
  "ai-suggest-group-tags": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "ai-suggest-group-tags");
    const sourceId = expectString(payload.sourceId, "sourceId", "ai-suggest-group-tags");
    return runBridgeResult(request, () => app.suggestGroupTags({ sourceId }));
  },
  "detect-local-git-associations": async (app, request) => {
    const payload = isJsonObject(request.payload) ? request.payload : {};
    const sourceId = expectOptionalString(payload.sourceId, "sourceId", "detect-local-git-associations");
    return runBridgeResult(request, () => app.detectLocalGitAssociations({
      ...(sourceId !== undefined ? { sourceId } : {}),
    }));
  },
  "convert-local-sources-to-git": async (app, request) => {
    const payload = expectObjectPayload(request.payload, "convert-local-sources-to-git");
    const gitLocator = expectString(payload.gitLocator, "gitLocator", "convert-local-sources-to-git");
    const localSourceIds = parseRequiredStringArray(
      payload.localSourceIds,
      "convert-local-sources-to-git.localSourceIds",
    );
    const existingGitSourceId = expectOptionalString(
      payload.existingGitSourceId,
      "existingGitSourceId",
      "convert-local-sources-to-git",
    );
    return runBridgeResult(request, () => app.convertLocalSourcesToGit({
      gitLocator,
      localSourceIds,
      ...(existingGitSourceId !== undefined ? { existingGitSourceId } : {}),
    }));
  },
} satisfies BridgeCommandHandlerMap;

async function runBridgeResult<T>(
  request: BridgeRequest,
  command: BridgeResultCommand<T>,
  options: { includeSuccessWarnings?: boolean } = {},
): Promise<BridgeResponse> {
  const result = await command();
  if (!result.ok) {
    return toFailureResponse(request, result.errors, result.warnings);
  }
  return buildResponseWithRequest({
    request,
    ok: true,
    data: sanitizeForJson(result.data),
    ...(options.includeSuccessWarnings === false ? {} : {
      warnings: result.warnings.map((warning) => ({
        code: warning.code,
        message: warning.message,
      })),
    }),
  });
}

async function runBridgeMutationWithWorkspace<T>(
  app: SkillFlowApp,
  request: BridgeRequest,
  command: BridgeResultCommand<T>,
): Promise<BridgeResponse> {
  const result = await command();
  if (!result.ok) {
    return toFailureResponse(request, result.errors, result.warnings);
  }

  const workspace = await app.bootstrapWorkspaceState();
  const resultData = sanitizeForJson(result.data);
  const data = workspace.ok && isJsonObject(resultData)
    ? { ...resultData, workspace: sanitizeForJson(workspace.data) }
    : resultData;

  return buildResponseWithRequest({
    request,
    ok: true,
    data,
    warnings: result.warnings.map((warning) => ({
      code: warning.code,
      message: warning.message,
    })),
  });
}

async function runBridgeValue<T>(
  request: BridgeRequest,
  command: BridgeValueCommand<T>,
): Promise<BridgeResponse> {
  const result = await command();
  return buildResponseWithRequest({
    request,
    ok: true,
    data: sanitizeForJson(result),
  });
}

function toFailureResponse(
  request: BridgeRequest,
  errors: Array<{ code: string; message: string }>,
  warnings: Array<{ code: string; message: string }>,
): BridgeResponse {
  return buildResponseWithRequest({
    request,
    ok: false,
    warnings: warnings.map((warning) => ({ code: warning.code, message: warning.message })),
    errors: errors.map((error) => ({ code: error.code, message: error.message })),
  });
}

function buildResponseWithRequest(
  args: Omit<Parameters<typeof buildBridgeResponse>[0], "command" | "requestId"> & {
    request: BridgeRequest;
  },
): BridgeResponse {
  return buildBridgeResponse({
    command: args.request.command,
    ...(args.request.requestId ? { requestId: args.request.requestId } : {}),
    ok: args.ok,
    ...(args.data !== undefined ? { data: args.data } : {}),
    ...(args.warnings ? { warnings: args.warnings } : {}),
    ...(args.errors ? { errors: args.errors } : {}),
  });
}

function expectObjectPayload(payload: JsonValue | undefined, command: string): JsonObject {
  if (!isJsonObject(payload)) {
    throw new Error(`Bridge command '${command}' requires an object payload.`);
  }
  return payload;
}

function expectOptionalObject(value: JsonValue | undefined, field: string): JsonObject | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (!isJsonObject(value)) {
    throw new Error(`Field '${field}' must be a JSON object when provided.`);
  }
  return value;
}

function expectString(value: JsonValue | undefined, field: string, command: string): string {
  if (typeof value !== "string" || value.length === 0) {
    throw new Error(`Bridge command '${command}' requires a non-empty string field '${field}'.`);
  }
  return value;
}

function expectInteger(value: JsonValue | undefined, field: string, command: string): number {
  if (typeof value !== "number" || !Number.isInteger(value)) {
    throw new Error(`Bridge command '${command}' requires integer field '${field}'.`);
  }
  return value;
}

function expectPossiblyEmptyString(value: JsonValue | undefined, field: string, command: string): string {
  if (typeof value !== "string") {
    throw new Error(`Bridge command '${command}' requires string field '${field}'.`);
  }
  return value;
}

function expectOptionalString(
  value: JsonValue | undefined,
  field: string,
  command: string,
): string | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (typeof value !== "string") {
    throw new Error(`Bridge command '${command}' requires string field '${field}' when provided.`);
  }
  return value;
}

function expectOptionalNullableString(
  value: JsonValue | undefined,
  field: string,
  command: string,
): string | null | undefined {
  if (value === undefined || value === null) {
    return value;
  }
  if (typeof value !== "string") {
    throw new Error(`Bridge command '${command}' requires string or null field '${field}' when provided.`);
  }
  return value;
}

function expectOptionalBoolean(
  value: JsonValue | undefined,
  field: string,
  command: string,
): boolean | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (typeof value !== "boolean") {
    throw new Error(`Bridge command '${command}' requires boolean field '${field}' when provided.`);
  }
  return value;
}

function expectBoolean(value: JsonValue | undefined, field: string, command: string): boolean {
  if (typeof value !== "boolean") {
    throw new Error(`Bridge command '${command}' requires boolean field '${field}'.`);
  }
  return value;
}

function expectProjectScopeSyncMode(value: JsonValue): "check" | "apply" | "cleanup" {
  if (value !== "check" && value !== "apply" && value !== "cleanup") {
    throw new Error("Field 'mode' must be 'check', 'apply', or 'cleanup'.");
  }
  return value;
}

function parseProjectSkillOverrideEntries(value: JsonValue | undefined): Array<{
  sourceId: string;
  leafId: string;
  skillName: string;
  state: "off" | "inherit";
}> {
  if (!Array.isArray(value)) throw new Error("Field 'entries' must be an array.");
  return value.map((entry, index) => {
    if (!isJsonObject(entry)) throw new Error(`Field 'entries[${index}]' must be an object.`);
    const state = entry.state;
    if (state !== "off" && state !== "inherit") throw new Error(`Field 'entries[${index}].state' must be 'off' or 'inherit'.`);
    return {
      sourceId: expectString(entry.sourceId, `entries[${index}].sourceId`, "set-project-skill-override"),
      leafId: expectString(entry.leafId, `entries[${index}].leafId`, "set-project-skill-override"),
      skillName: expectString(entry.skillName, `entries[${index}].skillName`, "set-project-skill-override"),
      state,
    };
  });
}

function expectMigrationTarget(value: JsonValue | undefined): 2 {
  if (value !== 2) {
    throw new Error("Bridge command 'migrate-state' requires numeric field 'to' to be 2.");
  }
  return 2;
}

function parseRequiredStringArray(value: JsonValue | undefined, field: string): string[] {
  const parsed = parseOptionalStringArray(value, field);
  if (!parsed || parsed.length === 0) {
    throw new Error(`Field '${field}' must be a non-empty string array.`);
  }
  return parsed;
}

function parseOptionalStringArray(value: JsonValue | undefined, field: string): string[] | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string" || item.length === 0)) {
    throw new Error(`Field '${field}' must be a string array.`);
  }
  return value as string[];
}

function parseOptionalStrategyByTarget(
  value: JsonValue | undefined,
  field: string,
): Partial<Record<string, "symlink" | "copy">> | undefined {
  if (value === undefined) return undefined;
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  const parsed: Partial<Record<string, "symlink" | "copy">> = {};
  for (const [target, strategy] of Object.entries(value)) {
    if (strategy !== "symlink" && strategy !== "copy") {
      throw new Error(`Field '${field}.${target}' must be 'symlink' or 'copy'.`);
    }
    parsed[target] = strategy;
  }
  return parsed;
}

function parseOptionalTargetStrategyOverrides(
  value: JsonValue | undefined,
  field: string,
): Record<string, { strategy: "symlink" | "copy"; updatedAt: string; reason: "user" }> | undefined {
  if (value === undefined) return undefined;
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  const parsed: Record<string, { strategy: "symlink" | "copy"; updatedAt: string; reason: "user" }> = {};
  for (const [target, entry] of Object.entries(value)) {
    if (!isJsonObject(entry)) throw new Error(`Field '${field}.${target}' must be an object.`);
    const strategy = entry.strategy;
    if (strategy !== "symlink" && strategy !== "copy") throw new Error(`Field '${field}.${target}.strategy' must be 'symlink' or 'copy'.`);
    parsed[target] = {
      strategy,
      updatedAt: expectString(entry.updatedAt, `${field}.${target}.updatedAt`, "save-settings"),
      reason: "user",
    };
  }
  return parsed;
}

function parseExternalCommandSteps(value: JsonValue | undefined, field: string) {
  if (!Array.isArray(value) || value.length === 0) {
    throw new Error(`Field '${field}' must be a non-empty command-step array.`);
  }
  return value.map((entry, index) => parseExternalCommandStep(entry, `${field}[${index}]`));
}

function parseExternalCommandStep(value: JsonValue | undefined, field: string) {
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  const executable = expectString(value.executable, `${field}.executable`, "configure-external-source");
  const args = parseOptionalStringArray(value.args, `${field}.args`);
  if (!args) throw new Error(`Field '${field}.args' must be a string array.`);
  const workingDirectory = expectOptionalString(
    value.workingDirectory,
    `${field}.workingDirectory`,
    "configure-external-source",
  );
  return { executable, args, ...(workingDirectory !== undefined ? { workingDirectory } : {}) };
}

function parseExternalUpstream(value: JsonValue | undefined) {
  if (!isJsonObject(value)) throw new Error("Field 'upstream' must be an object.");
  const kind = expectString(value.kind, "upstream.kind", "configure-external-source");
  if (kind !== "github-release") throw new Error("Field 'upstream.kind' must be 'github-release'.");
  const repository = expectString(value.repository, "upstream.repository", "configure-external-source");
  const includePrerelease = expectOptionalBoolean(value.includePrerelease, "upstream.includePrerelease", "configure-external-source");
  return { kind: "github-release" as const, repository, ...(includePrerelease ? { includePrerelease: true } : {}) };
}

function parseCollectionSkillRefs(value: JsonValue | undefined, command: string): CollectionSkillRef[] {
  if (!Array.isArray(value)) {
    throw new Error(`Bridge command '${command}' requires array field 'skills'.`);
  }
  if (value.length === 0) {
    throw new Error(`Bridge command '${command}' requires non-empty array field 'skills'.`);
  }

  return value.map((entry, index) => {
    if (!isJsonObject(entry)) {
      throw new Error(`Field 'skills[${index}]' must be a JSON object.`);
    }

    const skillPath = expectOptionalString(entry.skillPath, `skills[${index}].skillPath`, command);
    return {
      sourceId: expectString(entry.sourceId, `skills[${index}].sourceId`, command),
      leafId: expectString(entry.leafId, `skills[${index}].leafId`, command),
      ...(skillPath !== undefined ? { skillPath } : {}),
    };
  });
}

function expectDraftBinding(value: JsonValue | undefined): DraftBinding {
  if (!isJsonObject(value)) {
    throw new Error("Bridge command 'apply' requires object field 'draft'.");
  }
  const selectedLeafIds = parseOptionalStringArray(value.selectedLeafIds, "draft.selectedLeafIds");
  if (!selectedLeafIds) {
    throw new Error("Field 'draft.selectedLeafIds' must be a string array.");
  }
  const enabledTargets = parseOptionalStringArray(value.enabledTargets, "draft.enabledTargets") ?? [];
  const enabledTargetsByLeafId = parseOptionalStringArrayMap(value.enabledTargetsByLeafId, "draft.enabledTargetsByLeafId");
  const directLeafIdsByTarget = parseOptionalStringArrayMap(
    value.directLeafIdsByTarget,
    "draft.directLeafIdsByTarget",
  );
  const expectedUpdatedAt = value.expectedUpdatedAt === undefined
    ? undefined
    : expectString(value.expectedUpdatedAt, "draft.expectedUpdatedAt", "apply");
  return {
    selectedLeafIds,
    enabledTargets: enabledTargets as DraftBinding["enabledTargets"],
    ...(enabledTargetsByLeafId ? { enabledTargetsByLeafId } : {}),
    ...(directLeafIdsByTarget ? { directLeafIdsByTarget } : {}),
    ...(expectedUpdatedAt ? { expectedUpdatedAt } : {}),
  };
}

function parseOptionalStringArrayMap(
  value: JsonValue | undefined,
  field: string,
): Record<string, string[]> | undefined {
  if (value === undefined) return undefined;
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  return Object.fromEntries(Object.entries(value).map(([key, item]) => {
    const values = parseOptionalStringArray(item, `${field}.${key}`);
    if (!values) throw new Error(`Field '${field}.${key}' must be a string array.`);
    return [key, values];
  }));
}

function parseOptionalSkillRouterPreferences(
  value: JsonValue | undefined,
  field: string,
): Partial<SkillRouterPreferences> | undefined {
  if (value === undefined) return undefined;
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  const enabled = value.enabled === undefined ? undefined : expectBoolean(value.enabled, `${field}.enabled`, "save-settings");
  const name = value.name === undefined ? undefined : expectString(value.name, `${field}.name`, "save-settings");
  const defaultTokenBudget = value.defaultTokenBudget === undefined
    ? undefined
    : expectInteger(value.defaultTokenBudget, `${field}.defaultTokenBudget`, "save-settings");
  let targets: SkillRouterPreferences["targets"] | undefined;
  if (value.targets !== undefined) {
    if (!isJsonObject(value.targets)) throw new Error(`Field '${field}.targets' must be an object.`);
    targets = Object.fromEntries(Object.entries(value.targets).map(([target, item]) => {
      if (!isJsonObject(item)) throw new Error(`Field '${field}.targets.${target}' must be an object.`);
      const targetEnabled = item.enabled === undefined ? undefined : expectBoolean(item.enabled, `${field}.targets.${target}.enabled`, "save-settings");
      const tokenBudget = item.tokenBudget === undefined ? undefined : expectInteger(item.tokenBudget, `${field}.targets.${target}.tokenBudget`, "save-settings");
      return [target, {
        ...(targetEnabled === undefined ? {} : { enabled: targetEnabled }),
        ...(tokenBudget === undefined ? {} : { tokenBudget }),
      }];
    }));
  }
  return {
    ...(enabled === undefined ? {} : { enabled }),
    ...(name === undefined ? {} : { name }),
    ...(defaultTokenBudget === undefined ? {} : { defaultTokenBudget }),
    ...(targets === undefined ? {} : { targets }),
  };
}

function expectOptionalImportDraft(value: JsonValue | undefined): ImportDraft | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (!isJsonObject(value)) {
    throw new Error("Field 'draft' must be a JSON object when provided.");
  }

  const skillSelectionMode = parseOptionalSkillSelectionMode(value.skillSelectionMode);
  const selectedSkills = parseOptionalImportSkillSelections(value.selectedSkills);
  if (skillSelectionMode !== "all" && !selectedSkills) {
    throw new Error("Field 'draft.selectedSkills' must be provided.");
  }

  const enabledTargets = parseOptionalStringArray(value.enabledTargets, "draft.enabledTargets") ?? [];

  return {
    ...(skillSelectionMode ? { skillSelectionMode } : {}),
    selectedSkills: selectedSkills ?? [],
    enabledTargets: enabledTargets as ImportDraft["enabledTargets"],
  };
}

function parseOptionalSkillSelectionMode(value: JsonValue | undefined): ImportDraft["skillSelectionMode"] {
  if (value === undefined) {
    return undefined;
  }
  if (value !== "all" && value !== "selected") {
    throw new Error("Field 'draft.skillSelectionMode' must be 'all' or 'selected'.");
  }
  return value;
}

function parseOptionalImportSkillSelections(value: JsonValue | undefined): ImportDraft["selectedSkills"] | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (!Array.isArray(value)) {
    throw new Error("Field 'draft.selectedSkills' must be an array.");
  }

  return value.map((entry, index) => {
    if (!isJsonObject(entry)) {
      throw new Error(`Field 'draft.selectedSkills[${index}]' must be a JSON object.`);
    }
    const selector = entry.selector;
    if (!isJsonObject(selector)) {
      throw new Error(`Field 'draft.selectedSkills[${index}].selector' must be a JSON object.`);
    }
    const kind = expectString(selector.kind, `draft.selectedSkills[${index}].selector.kind`, "import-source");
    if (kind !== "repoPath") {
      throw new Error(`Field 'draft.selectedSkills[${index}].selector.kind' must be 'repoPath'.`);
    }
    return {
      uiId: expectString(entry.uiId, `draft.selectedSkills[${index}].uiId`, "import-source"),
      selector: {
        kind,
        path: expectString(selector.path, `draft.selectedSkills[${index}].selector.path`, "import-source"),
      },
    };
  });
}

function expectCustomTargets(value: JsonValue | undefined) {
  if (!Array.isArray(value)) {
    throw new Error("Field 'customTargets' must be an array.");
  }

  return value.map((entry, index) => {
    if (!isJsonObject(entry)) {
      throw new Error(`Field 'customTargets[${index}]' must be an object.`);
    }

    return {
      id: expectString(entry.id, `customTargets[${index}].id`, "save-settings"),
      name: expectString(entry.name, `customTargets[${index}].name`, "save-settings"),
      globalPath: expectString(entry.globalPath, `customTargets[${index}].globalPath`, "save-settings"),
      projectPathTemplate: expectString(entry.projectPathTemplate, `customTargets[${index}].projectPathTemplate`, "save-settings"),
      strategy: expectString(entry.strategy, `customTargets[${index}].strategy`, "save-settings") as "symlink" | "copy",
      createdAt: expectString(entry.createdAt, `customTargets[${index}].createdAt`, "save-settings"),
      updatedAt: expectString(entry.updatedAt, `customTargets[${index}].updatedAt`, "save-settings"),
    };
  });
}

function parseOptionalUpdateMode(value: JsonValue | undefined, field: string): "apply" | "apply-safe" | undefined {
  if (value === undefined) return undefined;
  if (value === "apply" || value === "apply-safe") return value;
  throw new Error(`Field '${field}' must be 'apply' or 'apply-safe'.`);
}

function parseOptionalArchiveMode(value: JsonValue | undefined, field: string): "required" | "best-effort" | undefined {
  if (value === undefined) return undefined;
  if (value === "required" || value === "best-effort") return value;
  throw new Error(`Field '${field}' must be 'required' or 'best-effort'.`);
}

function parseOptionalUpdateResolutions(value: JsonValue | undefined, field: string): UpdateResolution[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value)) throw new Error(`Field '${field}' must be an array.`);
  return value.map((entry, index) => {
    if (!isJsonObject(entry)) throw new Error(`Field '${field}[${index}]' must be an object.`);
    const action = entry.action;
    if (action !== "use-upstream" && action !== "keep-local" && action !== "defer") {
      throw new Error(`Field '${field}[${index}].action' is invalid.`);
    }
    return {
      sourceId: expectString(entry.sourceId, `${field}[${index}].sourceId`, "update"),
      leafId: expectString(entry.leafId, `${field}[${index}].leafId`, "update"),
      action,
    } as UpdateResolution;
  });
}

function parseOptionalSkillUpdateAutomation(
  value: JsonValue | undefined,
  field: string,
): SkillUpdateAutomationPolicy | undefined {
  if (value === undefined) return undefined;
  if (!isJsonObject(value)) throw new Error(`Field '${field}' must be an object.`);
  const mode = value.mode;
  if (mode !== "check-only" && mode !== "safe-auto-update") {
    throw new Error(`Field '${field}.mode' is invalid.`);
  }
  const intervalMinutes = value.intervalMinutes;
  if (typeof intervalMinutes !== "number" || !Number.isInteger(intervalMinutes) || ![15, 30, 60, 180].includes(intervalMinutes)) {
    throw new Error(`Field '${field}.intervalMinutes' must be one of 15, 30, 60, or 180.`);
  }
  return {
    enabled: expectBoolean(value.enabled, `${field}.enabled`, "save-settings"),
    mode,
    intervalMinutes,
    updateRemovedSkills: expectBoolean(value.updateRemovedSkills, `${field}.updateRemovedSkills`, "save-settings"),
    updateChangedHere: expectBoolean(value.updateChangedHere, `${field}.updateChangedHere`, "save-settings"),
    ...(value.lastScheduledCheckAt !== undefined
      ? { lastScheduledCheckAt: expectString(value.lastScheduledCheckAt, `${field}.lastScheduledCheckAt`, "save-settings") }
      : {}),
  };
}

function expectProjectScope(value: JsonValue | undefined): ProjectScope {
  if (value === undefined) {
    return { kind: "global" };
  }

  if (!isJsonObject(value) || typeof value.kind !== "string") {
    throw new Error(
      "Field 'scope' must be a JSON object with kind 'global' or kind 'project' and a non-empty string 'projectId'.",
    );
  }

  if (value.kind === "global") {
    return { kind: "global" };
  }

  if (value.kind === "project") {
    if (typeof value.projectId === "string" && value.projectId.length > 0) {
      return { kind: "project", projectId: value.projectId };
    }

    throw new Error("Field 'scope.projectId' must be a non-empty string when scope.kind is 'project'.");
  }

  throw new Error("Field 'scope.kind' must be either 'global' or 'project'.");
}

function expectOptionalUsageRefreshTrigger(value: JsonValue | undefined): UsageRefreshTrigger | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (value !== "bootstrap" && value !== "scheduled" && value !== "manual") {
    throw new Error("Field 'trigger' must be 'bootstrap', 'scheduled', or 'manual'.");
  }
  return value;
}

function parseUsageSnapshotFilters(payload: JsonObject | undefined): UsageSnapshotFilters {
  if (!payload) {
    return {};
  }
  const range = payload.range === undefined ? undefined : parseUsageRange(payload.range);
  const filters = payload.filters === undefined ? undefined : parseUsageFilters(payload.filters);
  const limits = payload.limits === undefined ? undefined : parseUsageLimits(payload.limits);
  return {
    ...(range ? { range } : {}),
    ...(filters ? { filters } : {}),
    ...(limits ? { limits } : {}),
  };
}

function parseUsageRange(value: JsonValue | undefined): NonNullable<UsageSnapshotFilters["range"]> {
  if (!isJsonObject(value)) {
    throw new Error("Field 'range' must be an object when provided.");
  }
  const preset = value.preset;
  if (
    preset !== undefined &&
    preset !== "today" &&
    preset !== "24h" &&
    preset !== "7d" &&
    preset !== "30d" &&
    preset !== "90d" &&
    preset !== "available" &&
    preset !== "custom"
  ) {
    throw new Error("Field 'range.preset' must be 'today', '24h', '7d', '30d', '90d', 'available', or 'custom'.");
  }
  const from = expectOptionalString(value.from, "range.from", "usage-snapshot");
  const to = expectOptionalString(value.to, "range.to", "usage-snapshot");
  if ((preset === "custom" || from !== undefined || to !== undefined) && (!from || !to)) {
    throw new Error("Fields 'range.from' and 'range.to' must be provided together for a custom usage range.");
  }
  return {
    ...(preset ? { preset } : {}),
    ...(from !== undefined ? { from } : {}),
    ...(to !== undefined ? { to } : {}),
  };
}

function parseUsageFilters(value: JsonValue | undefined): NonNullable<UsageSnapshotFilters["filters"]> {
  if (!isJsonObject(value)) {
    throw new Error("Field 'filters' must be an object when provided.");
  }
  const agents = parseOptionalUsageAgents(value.agents);
  const skillRefs = parseOptionalStringArray(value.skillRefs, "filters.skillRefs");
  const projectRefs = parseOptionalStringArray(value.projectRefs, "filters.projectRefs");
  const confidence = parseOptionalUsageConfidence(value.confidence);
  const includeInferred = expectOptionalBoolean(value.includeInferred, "filters.includeInferred", "usage-snapshot");
  return {
    ...(agents ? { agents } : {}),
    ...(skillRefs ? { skillRefs } : {}),
    ...(projectRefs ? { projectRefs } : {}),
    ...(confidence ? { confidence } : {}),
    ...(includeInferred !== undefined ? { includeInferred } : {}),
  };
}

function parseOptionalUsageAgents(value: JsonValue | undefined): UsageAgent[] | undefined {
  if (value === undefined) {
    return undefined;
  }
  const agents = parseOptionalStringArray(value, "filters.agents");
  const allowed = new Set<UsageAgent>(USAGE_AGENTS);
  if (!agents?.every((agent): agent is UsageAgent => allowed.has(agent as UsageAgent))) {
    throw new Error("Field 'filters.agents' contains an unsupported usage agent.");
  }
  return agents;
}

function parseOptionalUsageConfidence(value: JsonValue | undefined): UsageConfidence[] | undefined {
  if (value === undefined) {
    return undefined;
  }
  const confidence = parseOptionalStringArray(value, "filters.confidence");
  if (!confidence?.every((item): item is UsageConfidence => item === "observed" || item === "inferred")) {
    throw new Error("Field 'filters.confidence' must contain only 'observed' or 'inferred'.");
  }
  return confidence;
}

function parseUsageLimits(value: JsonValue | undefined): NonNullable<UsageSnapshotFilters["limits"]> {
  if (!isJsonObject(value)) {
    throw new Error("Field 'limits' must be an object when provided.");
  }
  const topSkills = expectOptionalSafeInteger(value.topSkills, "limits.topSkills");
  const topAgents = expectOptionalSafeInteger(value.topAgents, "limits.topAgents");
  const chartSkills = expectOptionalSafeInteger(value.chartSkills, "limits.chartSkills");
  const projects = expectOptionalSafeInteger(value.projects, "limits.projects");
  const matrixEntries = expectOptionalSafeInteger(value.matrixEntries, "limits.matrixEntries");
  const recentObservations = expectOptionalSafeInteger(value.recentObservations, "limits.recentObservations");
  return {
    ...(topSkills !== undefined ? { topSkills } : {}),
    ...(topAgents !== undefined ? { topAgents } : {}),
    ...(chartSkills !== undefined ? { chartSkills } : {}),
    ...(projects !== undefined ? { projects } : {}),
    ...(matrixEntries !== undefined ? { matrixEntries } : {}),
    ...(recentObservations !== undefined ? { recentObservations } : {}),
  };
}

function expectOptionalSafeInteger(value: JsonValue | undefined, field: string): number | undefined {
  if (value === undefined) {
    return undefined;
  }
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) {
    throw new Error(`Field '${field}' must be a non-negative safe integer when provided.`);
  }
  return value;
}

function sanitizeForJson<T>(value: T): JsonValue {
  return stripUndefinedForJson(value);
}

function stripUndefinedForJson(value: unknown): JsonValue {
  if (value === null || typeof value === "string" || typeof value === "boolean") {
    return value;
  }
  if (typeof value === "number") {
    return Number.isFinite(value) ? value : null;
  }
  if (Array.isArray(value)) {
    return value.map((item) => (item === undefined ? null : stripUndefinedForJson(item)));
  }
  if (typeof value === "object") {
    if (value instanceof Date) {
      return value.toISOString();
    }
    const out: { [key: string]: JsonValue } = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (v !== undefined) {
        out[k] = stripUndefinedForJson(v);
      }
    }
    return out;
  }
  return null;
}
