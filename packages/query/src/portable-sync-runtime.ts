import { randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import fs from "node:fs/promises";
import path from "node:path";
import { isDeepStrictEqual } from "node:util";
import type {
  AiConfigFile,
  AiModelCatalog,
  AiModelProvider,
  LocalSyncStateFile,
  PortableSyncAiConfigV1,
  PortableSyncSourceV1,
} from "@skill-flow/domain";
import { AI_CONFIG_SCHEMA_VERSION, findAiProviderPreset, getAiPresetCandidateModels } from "@skill-flow/domain/ai";
import type { PreferencesFile, Result, Warning } from "@skill-flow/domain/types";
import { PortableSyncService, type LocalReconcilePlan } from "@skill-flow/core-engine/services/portable-sync-service";
import { validateLiveLocalPath, type PreparedSourceCheckout } from "@skill-flow/core-engine/services/source-checkout-service";
import { expandHomePath, removePath } from "@skill-flow/integration/utils/fs";
import type { ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import type { AiConfigStore } from "@skill-flow/storage/ai-config-store";
import { parsePortableBundle, serializePortableBundle } from "@skill-flow/storage/portable-bundle-files";
import type { DesktopWorkspaceFile, DesktopWorkspaceStore } from "@skill-flow/storage/desktop-workspace-store";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import { createInitialLocalSyncState, type SyncStateStore } from "@skill-flow/storage/sync-state-store";
import type { DeploymentReconciler } from "./deployment-reconciler.js";
import type { SourceLifecycle } from "./source-lifecycle.js";
import type { SkillFlowApp } from "./runtime.js";

type SyncDependencies = Pick<SkillFlowApp, "sourceCheckoutService" | "sourceAuthorityService" | "securityScanner" | "operationRecoveryService"> & {
  state: StateStore;
  desktop: DesktopWorkspaceStore;
  aiConfig: AiConfigStore;
  sync: SyncStateStore;
  lifecycle: SourceLifecycle;
  deployments: DeploymentReconciler;
  adapters: (preferences: PreferencesFile) => ChannelAdapter[];
  emptyPreferences: () => PreferencesFile;
};

function checked<T>(result: Result<T>, warnings: Warning[]): T {
  if (!result.ok) throw new Error(result.errors.map(error => error.message).join("\n"));
  warnings.push(...result.warnings);
  return result.data;
}

function status({ enabled, deviceId, lastSyncedRevision, lastSyncedAt, lastSyncedContentDigest }: LocalSyncStateFile) {
  return { enabled, deviceId, lastSyncedRevision, lastSyncedAt, lastSyncedContentDigest };
}

function patchDesktop(current: DesktopWorkspaceFile, patch: LocalReconcilePlan["desktopWorkspacePatch"], managed: Set<string>): DesktopWorkspaceFile {
  const localTags = Object.entries(current.groupTags.tagsByGroupKey).filter(([key]) => !managed.has(key));
  const hasViewPatch = patch.homeLayout !== undefined || patch.homeGroupingMode !== undefined;
  return {
    ...current,
    agentDisplayVisibility: patch.agentDisplayVisibility,
    groupTags: {
      ...current.groupTags,
      tagsByGroupKey: { ...Object.fromEntries(localTags), ...patch.groupTagsByGroupKey },
      orderedTagKeys: patch.orderedTagKeys,
      orderingMode: patch.tagOrderingMode,
    },
    ...(hasViewPatch ? { viewPreferences: {
      homeLayout: "cards" as const,
      collapsedMatrixGroupIds: [], isHomeBulkSelectionMode: false,
      ...current.viewPreferences,
      ...(patch.homeLayout !== undefined ? { homeLayout: patch.homeLayout } : {}),
      ...(patch.homeGroupingMode !== undefined ? { homeGroupingMode: patch.homeGroupingMode } : {}),
    } } : {}),
  };
}

function patchAiConfig(current: AiConfigFile, patch: PortableSyncAiConfigV1): AiConfigFile {
  const existingById = new Map(current.providers.map((provider) => [provider.id, provider]));
  const providers: AiModelProvider[] = patch.providers.map((synced) => {
    const existing = existingById.get(synced.id);
    return {
      id: synced.id,
      name: synced.name,
      kind: synced.kind,
      ...(synced.presetId !== undefined ? { presetId: synced.presetId } : {}),
      ...(synced.regionId !== undefined ? { regionId: synced.regionId } : {}),
      ...(synced.icon !== undefined ? { icon: synced.icon } : {}),
      endpoint: synced.endpoint,
      enabled: synced.enabled,
      ...(synced.noKey !== undefined ? { noKey: synced.noKey } : {}),
      ...(synced.noList !== undefined ? { noList: synced.noList } : {}),
      createdAt: existing?.createdAt ?? synced.updatedAt,
      updatedAt: synced.updatedAt,
    };
  });

  const catalogs: Record<string, AiModelCatalog> = {};
  for (const synced of patch.providers) {
    const existingCatalog = current.catalogs[synced.id];
    const preset = findAiProviderPreset(synced.presetId);
    const presetModels = getAiPresetCandidateModels(preset, synced.regionId);
    const customModels = synced.customModels ?? [];
    const availableModels = Array.from(new Set([
      ...(existingCatalog?.availableModels ?? []),
      ...presetModels,
      ...customModels,
      ...synced.enabledModels,
    ]));
    catalogs[synced.id] = {
      providerId: synced.id,
      availableModels,
      enabledModels: [...synced.enabledModels],
      customModels: [...customModels],
      ...(existingCatalog?.lastFetchedAt ? { lastFetchedAt: existingCatalog.lastFetchedAt } : {}),
    };
  }

  return {
    schemaVersion: AI_CONFIG_SCHEMA_VERSION,
    providers,
    catalogs,
    settings: {
      featureBindings: { ...patch.featureBindings },
      ...(patch.targetLanguage !== undefined ? { targetLanguage: patch.targetLanguage } : {}),
      autoDraftNotesOnImport: patch.autoDraftNotesOnImport,
      enableTagSuggestions: patch.enableTagSuggestions,
    },
    updatedAt: patch.updatedAt,
  };
}

export class PortableSyncRuntime {
  private readonly service = new PortableSyncService();
  constructor(private readonly deps: SyncDependencies) {}

  async getStatus() {
    return status(await this.deps.sync.ensureInitialized());
  }

  async setEnabled(enabled: boolean) {
    return this.deps.state.withMutationLock(async () => {
      if (enabled) await this.assignSyncIds();
      return status(await this.deps.sync.update(current => ({ ...current, enabled })));
    });
  }

  // Called with the authority lock held, including before pruning newly added sources.
  async assignSyncIds() {
    const snapshot = await this.snapshot(false);
    const { authority, syncState, local: { nextSyncState, envelope } } = snapshot;
    let changed = false;
    for (const source of authority.manifest.sources) {
      const id = nextSyncState.syncIdBySourceId[source.id];
      if (id && envelope.sources[id] && source.syncId !== id) {
        source.syncId = id;
        changed = true;
      }
    }
    if (changed) await this.deps.state.writeState(authority);
    if (!isDeepStrictEqual(syncState, nextSyncState)) await this.save(syncState, nextSyncState);
    return snapshot;
  }

  private async snapshot(dryRun: boolean) {
    const { state, sync, desktop, aiConfig: aiConfigStore } = this.deps;
    const preferences = this.deps.emptyPreferences();
    const header = { schemaVersion: 2 as const, migrationGeneration: preferences.migrationGeneration };
    const authority: StateStoreState = dryRun ? await state.readStateReadonly() ?? {
      manifest: { ...header, sources: [], bindings: {} },
      lockFile: { ...header, sources: {}, leafInventory: [], projections: [] },
      preferences, collections: { ...header, collections: {} },
    } : await state.readState();
    const syncState = dryRun ? await sync.readReadonly() ?? createInitialLocalSyncState() : await sync.ensureInitialized();
    const desktopWorkspace = await desktop.readReadonly();
    const aiConfig = await aiConfigStore.readReadonly();
    const local = this.service.exportState({
      ...authority,
      syncState,
      ...(desktopWorkspace ? { desktopWorkspace } : {}),
      aiConfig,
    });
    return { authority, syncState, desktopWorkspace, aiConfig, local };
  }

  async exportBundle() {
    return this.deps.state.withMutationLock(async () => {
      const { local: { envelope, nextSyncState } } = await this.assignSyncIds();
      const files = serializePortableBundle(envelope);
      await this.save(nextSyncState, { ...nextSyncState, pendingBaseSnapshot: envelope });
      return { contentDigest: envelope.contentDigest, revision: envelope.revision, files };
    });
  }

  async confirmCommit({ expectedDigest, revision }: { expectedDigest: string; revision: number }) {
    return this.deps.state.withMutationLock(async () => status(await this.deps.sync.update(current => {
      const { pendingBaseSnapshot, ...rest } = current;
      if (!pendingBaseSnapshot || pendingBaseSnapshot.contentDigest !== expectedDigest || pendingBaseSnapshot.revision !== revision) {
        throw new Error("No matching pending sync commit. Retry sync.");
      }
      return this.service.confirmCommit(rest, pendingBaseSnapshot, new Date().toISOString());
    })));
  }

  private async save(previous: LocalSyncStateFile, next: LocalSyncStateFile) {
    await this.deps.sync.update(current => {
      if (!isDeepStrictEqual({ ...current, enabled: previous.enabled }, previous)) throw new Error("Sync state changed. Retry reconcile.");
      return { ...next, enabled: current.enabled };
    });
  }

  async reconcile(remoteFiles: Record<string, string>, dryRun = false) {
    const remote = parsePortableBundle(remoteFiles);
    const warnings: Warning[] = [];
    const { state, desktop, aiConfig: aiConfigStore, operationRecoveryService } = this.deps;
    const { authority, syncState, desktopWorkspace, aiConfig, local } = dryRun ? await this.snapshot(true)
      : await state.withMutationLock(async () => {
        checked(await operationRecoveryService.recover(), warnings);
        return this.snapshot(false);
      });
    const merged = this.service.mergeStates({
      ...(syncState.baseSnapshot ? { base: syncState.baseSnapshot } : {}), local: local.envelope, remote,
    });
    const envelope = merged.envelope;
    const mappings = local.nextSyncState;
    for (const [loser, winner] of Object.entries(merged.remappedSyncIds)) {
      const id = mappings.sourceIdBySyncId[loser];
      if (!id || mappings.sourceIdBySyncId[winner]) continue;
      delete mappings.sourceIdBySyncId[loser];
      mappings.sourceIdBySyncId[winner] = id;
      mappings.syncIdBySourceId[id] = winner;
      const override = mappings.localPathOverridesBySyncId[loser];
      if (override) {
        mappings.localPathOverridesBySyncId = { ...mappings.localPathOverridesBySyncId, [winner]: override };
        delete mappings.localPathOverridesBySyncId[loser];
      }
    }
    const plan = this.service.planReconcile({
      merged: envelope, syncState: mappings, currentManifest: authority.manifest,
      currentLock: authority.lockFile, currentPreferences: authority.preferences,
      ...(desktopWorkspace ? { currentDesktopWorkspace: desktopWorkspace } : {}),
      currentAiConfig: aiConfig,
      isLocalPathAvailable: existsSync,
    });
    const summary = `${plan.sourcesToAdd.length} added, ${plan.sourcesToUpdate.length} updated, ${plan.sourcesToRemove.length} removed, ${plan.bindingsToApply.length} bindings`;
    const mergedFiles = Object.hasOwn(remoteFiles, "virtual-groups.json") && envelope.contentDigest === remote.contentDigest && envelope.revision === remote.revision
      ? remoteFiles : serializePortableBundle(envelope);
    const outcome = {
      mergedContentDigest: envelope.contentDigest, revision: envelope.revision, mergedFiles,
      deletedRelativePaths: Object.keys(remoteFiles).filter(key => !Object.hasOwn(mergedFiles, key)),
      summary, warnings,
    };
    if (dryRun) return { ...outcome, changed: plan.hasChanges, plan };

    // Network preparation happens outside the authority lock. Only commit against the exact snapshot planned above.
    const prepared = new Map<string, PreparedSourceCheckout>();
    try {
      const pending = await this.prepare(authority, plan, prepared, warnings);
      return await state.withMutationLock(async () => {
        const current = await state.readState();
        if (!isDeepStrictEqual(current, authority) || !isDeepStrictEqual(await desktop.readReadonly(), desktopWorkspace)
          || !isDeepStrictEqual(await aiConfigStore.readReadonly(), aiConfig)
          || !isDeepStrictEqual(await this.deps.sync.readReadonly(), syncState)) {
          throw new Error("Local state changed during sync. Retry reconcile.");
        }
        if (plan.sourcesToRemove.length) {
          const directory = path.join(state.rootPath, "backups", "portable-sync");
          await fs.mkdir(directory, { recursive: true });
          await fs.writeFile(path.join(directory, randomUUID() + ".json"), JSON.stringify({
            removals: plan.sourcesToRemove, notices: merged.backupNotices,
            sources: plan.sourcesToRemove.map(({ syncId }) => local.envelope.sources[syncId]),
            bindings: plan.sourcesToRemove.map(({ syncId }) => local.envelope.bindings[syncId]),
          }, null, 2), { flag: "wx" });
          checked(await this.deps.lifecycle.uninstall(plan.sourcesToRemove.map(item => item.sourceId)), warnings);
        }
        for (const checkout of prepared.values()) {
          checked(await this.deps.sourceAuthorityService.commitPreparedSource({
            preparedCheckout: checkout, removePreparedOnFailure: true, replaceUnavailable: true,
          }), warnings);
        }
        const next = await state.readState();
        const managed = new Set<string>();
        const active: string[] = [];
        for (const source of Object.values(envelope.sources)) {
          const id = plan.nextSyncState.sourceIdBySyncId[source.syncId]!;
          managed.add("source:" + id);
          this.applySource(next, source, id, pending.get(id));
          if (next.lockFile.sources[id]?.availability === "available") active.push(id);
        }
        for (const { sourceId } of plan.sourcesToRemove) managed.add("source:" + sourceId);
        for (const { sourceId, binding } of plan.bindingsToApply) next.manifest.bindings[sourceId] = binding;
        for (const id of [...Object.keys(authority.manifest.virtualGroups ?? {}), ...Object.keys(plan.virtualGroups),
          ...Object.keys(envelope.deletedVirtualGroups)]) {
          managed.add("source:" + id);
          managed.add(id);
        }
        if (Object.keys(plan.virtualGroups).length) next.manifest.virtualGroups = plan.virtualGroups;
        else delete next.manifest.virtualGroups;
        if (Object.keys(plan.groupOwnershipBySourceId).length) next.manifest.groupOwnershipBySourceId = plan.groupOwnershipBySourceId;
        else delete next.manifest.groupOwnershipBySourceId;
        const localPins = next.preferences.pinnedSourceIds.filter(id => !managed.has("source:" + id));
        next.preferences = { ...next.preferences, ...plan.preferencesPatch,
          pinnedSourceIds: [...plan.preferencesPatch.pinnedSourceIds, ...localPins] };
        const tags = plan.desktopWorkspacePatch;
        const desktopChanged = desktopWorkspace
          ? !isDeepStrictEqual(patchDesktop(desktopWorkspace, tags, managed), desktopWorkspace)
          : Boolean(tags.homeLayout || tags.homeGroupingMode || tags.orderedTagKeys.length
            || Object.keys(tags.groupTagsByGroupKey).length
            || Object.keys(tags.agentDisplayVisibility).length || tags.tagOrderingMode !== "defaultCount");
        const aiConfigChanged = Boolean(
          plan.aiConfigPatch && !isDeepStrictEqual(patchAiConfig(aiConfig, plan.aiConfigPatch), aiConfig),
        );
        const authorityChanged = !isDeepStrictEqual(next, authority);
        if (authorityChanged) {
          state.validateState(next);
          const adapters = this.deps.adapters(next.preferences);
          const detected = await Promise.all(adapters.map(adapter => adapter.detect()));
          const available = adapters.filter((_, index) => detected[index]?.available);
          if (active.length && available.length) {
            checked(await this.deps.deployments.reconcile({
              manifest: next.manifest, lockFile: next.lockFile, preferences: next.preferences,
              sourceIds: active, adapters: available,
            }), warnings);
          }
          await state.writeState(next);
        }
        if (desktopChanged) await desktop.update(current => patchDesktop(current, tags, managed));
        if (aiConfigChanged && plan.aiConfigPatch) {
          await aiConfigStore.update(current => patchAiConfig(current, plan.aiConfigPatch!));
        }
        await this.save(syncState, { ...plan.nextSyncState, pendingBaseSnapshot: envelope });
        return { ...outcome, changed: authorityChanged || desktopChanged || aiConfigChanged };
      });
    } finally {
      for (const checkout of prepared.values()) {
        if (checkout.kind !== "local") await removePath(checkout.checkoutPath);
      }
    }
  }

  private async prepare(authority: StateStoreState, plan: LocalReconcilePlan,
    prepared: Map<string, PreparedSourceCheckout>, warnings: Warning[]) {
    const pending = new Map<string, { localPath: string; availability: "missing" | "blocked" }>();
    for (const source of Object.values(plan.pendingBaseSnapshot.sources)) {
      const { syncId, kind, canonicalLocator } = source;
      const id = plan.nextSyncState.sourceIdBySyncId[syncId]!;
      const existing = authority.manifest.sources.find(item => item.id === id);
      const lock = authority.lockFile.sources[id];
      if (existing && (existing.kind !== kind || existing.ownership === "external" || lock?.ownership === "external"
        || (kind === "local" && (existing.localMode ?? "copy") !== (source.localMode ?? "copy")))) {
        throw new Error(`Incompatible source ownership for '${id}'.`);
      }
      const live = kind === "local" && source.localMode === "live";
      const override = plan.nextSyncState.localPathOverridesBySyncId[syncId];
      let localPath = live ? path.resolve(expandHomePath(override || canonicalLocator))
        : path.join(this.deps.state.rootPath, "source", kind, id);
      if (live && existsSync(localPath)) {
        const validated = await validateLiveLocalPath(localPath, this.deps.state.rootPath,
          authority.preferences.customTargets.map(target => target.globalPath));
        if (!validated.ok) throw new Error(validated.message);
        localPath = validated.realPath;
      }
      if (existing && lock && existsSync(lock.localPath) && lock.availability !== "blocked"
        && (!live || (lock.leafIds.length && lock.availability !== "missing" && path.resolve(lock.localPath) === localPath))) continue;
      if (!existing && !live && existsSync(localPath)) {
        throw new Error(`Refusing to claim an existing unmanaged checkout at ${localPath}.`);
      }
      if (kind === "local" && (!live || !existsSync(localPath))) {
        pending.set(id, { localPath, availability: "missing" });
        warnings.push({ code: "SYNC_SOURCE_MISSING", message: `${source.displayName} is missing on this Mac.` });
        continue;
      }
      const locator = live ? localPath : kind === "clawhub" && source.pinnedVersion
        ? canonicalLocator + "@" + source.pinnedVersion : canonicalLocator;
      try {
        const result = await this.deps.sourceCheckoutService.prepareSourceCheckout(locator, {
          suffix: "sync", options: {
            sourceIdOverride: id, displayNameOverride: source.displayName, originLocator: canonicalLocator,
            ...(live ? { localMode: "live" } : {}),
            ...(source.requestedPath ? { path: source.requestedPath } : {}),
            ...(source.originBranch ? { originBranch: source.originBranch } : {}),
          },
        });
        const checkout = checked(result, warnings);
        prepared.set(id, checkout);
        if (checkout.kind !== kind) throw new Error("Unexpected checkout kind.");
        const report = await this.deps.securityScanner.scanSkillDirectory(checkout.checkoutPath);
        if (report.status === "failed") throw new Error("Security scan failed.");
      } catch (error) {
        const checkout = prepared.get(id);
        if (checkout && checkout.kind !== "local") await removePath(checkout.checkoutPath);
        prepared.delete(id);
        pending.set(id, { localPath, availability: "blocked" });
        warnings.push({ code: "SYNC_SOURCE_BLOCKED", message: `${source.displayName}: ${String(error)}` });
      }
    }
    return pending;
  }

  private applySource(state: StateStoreState, source: PortableSyncSourceV1, id: string,
    pending?: { localPath: string; availability: "blocked" | "missing" }) {
    const { kind, syncId, displayName, canonicalLocator, enabled, updatedAt, requestedPath } = source;
    const mode = kind === "local" ? { localMode: source.localMode ?? "copy" as const } : {};
    let record = state.manifest.sources.find(item => item.id === id);
    if (!record) {
      record = { id, kind, locator: canonicalLocator, canonicalLocator, displayName, enabled, createdAt: updatedAt, updatedAt };
      state.manifest.sources.push(record);
    }
    Object.assign(record, { syncId, displayName, enabled, updatedAt, ...mode });
    if (pending || kind !== "local") {
      record.canonicalLocator = canonicalLocator;
      if (kind === "clawhub" && source.pinnedVersion) record.locator = canonicalLocator + "@" + source.pinnedVersion;
    }
    if (requestedPath) record.requestedPath = requestedPath;
    else delete record.requestedPath;
    const lock = state.lockFile.sources[id] ??= {
      sourceId: id, canonicalLocator, revision: { provider: kind, capturedAt: updatedAt },
      localPath: pending!.localPath, leafIds: [], ...mode,
    };
    lock.canonicalLocator = record.canonicalLocator;
    if (source.originBranch) lock.originBranch = source.originBranch;
    if (pending) Object.assign(lock, pending);
    else lock.availability = "available";
    state.manifest.bindings[id] ??= { sourceId: id, selectionMode: "selected", selectedLeafIds: [], enabledTargets: [] };
  }
}
