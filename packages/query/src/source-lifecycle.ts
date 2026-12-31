import crypto from "node:crypto";
import fs from "node:fs/promises";
import { normalizedRelativePath, resolveLeafGroupOwner } from "@skill-flow/core-engine/services/group-projection-service";
import type { SkillRouterPlan } from "@skill-flow/core-engine/services/skill-router";
import path from "node:path";
import type {
  ChannelAdapter,
} from "@skill-flow/integration/adapters/channel-adapters";
import { fail, ok } from "@skill-flow/integration/utils/result";
import { ensureDir, hashDirectory, isPathInside, pathExists, removePath } from "@skill-flow/integration/utils/fs";
import type {
  DeploymentTargetId,
  DraftBinding,
  ImportDraft,
  ImportSourceResult,
  LocalSourceMode,
  LockFile,
  ManifestFile,
  PreferencesFile,
  Result,
  ProjectScope,
  SourceRemovalDisposition,
  SourceUpdateResult,
  SourceUpdateResultItem,
  SourceUpdateProgress,
  UpdateCheckItem,
  Warning,
} from "@skill-flow/domain/types";
import { BackupStore } from "@skill-flow/core-engine/services/backup-store";
import { ExternalSourceLifecycle } from "@skill-flow/core-engine/services/external-source-lifecycle";
import {
  ProtectedGroupOperationService,
} from "@skill-flow/core-engine/services/protected-group-operation-service";
import { SecurityScanner } from "@skill-flow/core-engine/services/security-scanner";
import {
  SourceAuthorityService,
  type SourceUpdatePrecheckResult,
  type PreservedSourceBackup,
} from "@skill-flow/core-engine/services/source-authority-service";
import {
  SourceCheckoutService,
  validateLiveLocalPath,
} from "@skill-flow/core-engine/services/source-checkout-service";
import type { StateStore } from "@skill-flow/storage/state-store";
import type { ImportPreparationCacheStore } from "@skill-flow/storage/import-preparation-cache-store";
import { ImportPreparationService } from "@skill-flow/core-engine/services/import-preparation-service";
import type { SelectableImportLeaf } from "@skill-flow/core-engine/services/import-source-policy";
import type { OperationRecoveryTransaction } from "@skill-flow/core-engine/services/operation-recovery-service";
import { DeploymentReconciler } from "./deployment-reconciler.js";

type ApplyDraftOutcome = Result<{ draft: DraftBinding }>;
type AddSourceLifecycleOptions = {
  project?: boolean;
  draft?: DraftBinding;
  onProgress?: (message: string) => void;
};
type AddSourceLifecycleResult = {
  sourceId: string;
  draft: DraftBinding;
  projected: boolean;
};

export type SourceUninstallOptions = {
  disposition?: SourceRemovalDisposition;
};

export type SourceUninstallResult = {
  removed: string[];
  removedRefs: Array<{ id: string; locator: string; displayName: string }>;
  warnings: string[];
  preservedBackups?: PreservedSourceBackup[];
  restoredPaths?: Array<{ sourceId: string; restoredPath: string }>;
};
export type SourceRepairStateResult = {
  repairedSourceIds: string[];
  removedDeploymentCount: number;
};

type SourceLifecycleDependencies = {
  stateStore: StateStore;
  backupStore?: BackupStore;
  sourceAuthorityService: SourceAuthorityService;
  sourceCheckoutService?: SourceCheckoutService;
  securityScanner?: SecurityScanner;
  protectedGroupOperationService: ProtectedGroupOperationService;
  externalSourceLifecycle: ExternalSourceLifecycle;
  deploymentReconciler: DeploymentReconciler;
  createAdaptersForPreferences: (
    preferences: Pick<PreferencesFile, "customTargets" | "agentDisplayOrder">,
  ) => ChannelAdapter[];
  cloneAuthorityManifest: (manifest: ManifestFile) => ManifestFile;
  cloneLockFile: (lockFile: LockFile) => LockFile;
  importPreparationCacheStore: ImportPreparationCacheStore;
  importPreparationService: ImportPreparationService;
  getAvailableTargets: () => Promise<DeploymentTargetId[]>;
  readAuthorityLockFile: () => Promise<LockFile>;
  resolveImportDraftForPreparedSource: (
    sourceLeafs: SelectableImportLeaf[],
    availableTargets: DeploymentTargetId[],
    canonicalRepo: string | undefined,
    draft?: ImportDraft,
  ) => Result<DraftBinding>;
  applyDraft: (
    sourceId: string,
    draft: DraftBinding,
    scope: ProjectScope,
    transaction?: OperationRecoveryTransaction,
  ) => Promise<ApplyDraftOutcome>;
  replaceLocalImportWithManagedSymlink: (
    localSkillPath: string | undefined,
    sourceId: string,
    transaction?: OperationRecoveryTransaction,
  ) => Promise<void>;
};

/**
 * Owns the mutation lifecycle for managed source groups.
 *
 * Source authority promotion, target reconciliation, recovery, state writes,
 * and warning aggregation belong to this module. The runtime facade remains
 * responsible for composing this module and preserving the public CLI/TUI/
 * desktop methods.
 */
export class SourceLifecycle {
  constructor(private readonly dependencies: SourceLifecycleDependencies) {}

  async addSource<T extends AddSourceLifecycleResult>(
    options: AddSourceLifecycleOptions | undefined,
    prepare: () => Promise<Result<T>>,
    applyDraft: (sourceId: string, draft: DraftBinding) => Promise<ApplyDraftOutcome>,
  ): Promise<Result<T>> {
    const prepared = await prepare();
    if (!prepared.ok) {
      return prepared;
    }

    if (options?.project === false) {
      return prepared;
    }

    options?.onProgress?.("Applying projections");
    const applied = await applyDraft(
      prepared.data.sourceId,
      options?.draft ?? prepared.data.draft,
    );
    if (!applied.ok) {
      return fail(applied.errors, [...prepared.warnings, ...applied.warnings]);
    }

    return ok(
      {
        ...prepared.data,
        draft: applied.data.draft,
        projected: true,
      },
      [...prepared.warnings, ...applied.warnings],
    );
  }

  async uninstall(
    sourceIds: string[],
    options: SourceUninstallOptions = {},
  ): Promise<Result<SourceUninstallResult>> {
    const {
      stateStore,
      backupStore,
      deploymentReconciler,
      createAdaptersForPreferences,
      sourceAuthorityService,
    } = this.dependencies;
    const state = await stateStore.readState();
    const warnings: string[] = [];
    const uninstallTxId = `uninstall-${process.pid}-${crypto.randomUUID()}`;
    const resolvedBackupStore = backupStore ?? new BackupStore({
      rootPath: path.join(stateStore.rootPath, "backups"),
    });

    // Preflight: preserve managed local checkouts BEFORE touching any target projections.
    for (const sourceId of sourceIds) {
      const source = state.manifest.sources.find((item) => item.id === sourceId);
      const lock = state.lockFile.sources[sourceId];
      if (
        source?.kind === "local"
        && source.ownership !== "external"
        && lock?.ownership !== "external"
        && source.localMode !== "live"
        && lock?.localMode !== "live"
        && lock?.localPath
        && await pathExists(lock.localPath)
      ) {
        try {
          await resolvedBackupStore.archive({
            sourceId,
            scope: "source-checkout",
            originalPath: lock.localPath,
            reason: "pre-remove",
            retentionClass: "pinned",
            transactionId: uninstallTxId,
          });
        } catch (error) {
          return fail({
            code: "SOURCE_BACKUP_FAILED",
            message: `Refusing to remove local source '${sourceId}' because preserving its files failed: ${String(error)}`,
          });
        }
      }
    }

    const removedRefs = sourceIds
      .map((sourceId) => state.manifest.sources.find((source) => source.id === sourceId))
      .filter((source): source is ManifestFile["sources"][number] => Boolean(source))
      .map((source) => ({
        id: source.id,
        locator: source.locator,
        displayName: source.displayName,
      }));
    const importedCleanupWarnings = await deploymentReconciler.cleanupImportedTargetPaths({
      manifest: state.manifest,
      lockFile: state.lockFile,
      sourceIds,
      adapters: createAdaptersForPreferences(state.preferences),
    });

    for (const sourceId of sourceIds) {
      const sourceLock = state.lockFile.sources[sourceId];
      const checkoutRoot = sourceLock?.localPath
        ? await fs.realpath(sourceLock.localPath).catch(() => path.resolve(sourceLock.localPath))
        : undefined;
      const projections = state.lockFile.projections.filter(
        (projection) => projection.sourceId === sourceId,
      );

      for (const projection of projections) {
        if (!(await pathExists(projection.targetPath))) {
          continue;
        }
        if (
          !projection.targetRootPath ||
          !isPathInside(projection.targetRootPath, projection.targetPath)
        ) {
          warnings.push(`Refusing to remove unmanaged target path ${projection.targetPath}.`);
          continue;
        }
        try {
          const hasPersistentOwner = state.lockFile.projections.some((candidate) =>
            candidate.targetPath === projection.targetPath &&
            !(
              candidate.sourceId === projection.sourceId &&
              candidate.leafId === projection.leafId &&
              candidate.target === projection.target
            )
          );
          if (!hasPersistentOwner) {
            const stat = await fs.lstat(projection.targetPath).catch(() => undefined);
            if (stat?.isSymbolicLink() && checkoutRoot) {
              const resolvedTarget = await fs.realpath(projection.targetPath).catch(async () => {
                const rawLink = await fs.readlink(projection.targetPath);
                return path.resolve(path.dirname(projection.targetPath), rawLink);
              });
              if (resolvedTarget !== checkoutRoot && !isPathInside(checkoutRoot, resolvedTarget)) {
                warnings.push(
                  `Refusing to remove symlink at ${projection.targetPath} because it points outside managed checkout ${checkoutRoot}.`,
                );
                continue;
              }
            } else if (stat && !stat.isSymbolicLink()) {
              let shouldPreserveTarget = projection.strategy === "symlink";
              if (!shouldPreserveTarget && projection.strategy === "copy" && stat.isDirectory()) {
                const leaf = state.lockFile.leafInventory.find((item) => item.id === projection.leafId);
                if (leaf?.contentHash) {
                  const currentHash = await hashDirectory(projection.targetPath, {
                    symlinkPolicy: "preserve-safe",
                  }).catch(() => undefined);
                  if (currentHash && currentHash !== leaf.contentHash) {
                    shouldPreserveTarget = true;
                  }
                }
              }
              if (shouldPreserveTarget) {
                await resolvedBackupStore.archive({
                  sourceId: projection.sourceId,
                  leafId: projection.leafId,
                  scope: projection.projectId ? "project-target" : "global-target",
                  originalPath: projection.targetPath,
                  target: projection.target,
                  reason: "changed-here",
                  retentionClass: "pinned",
                  transactionId: uninstallTxId,
                });
              }
            }
            await removePath(projection.targetPath);
          }
        } catch (error) {
          warnings.push(`Unable to remove ${projection.targetPath}: ${String(error)}`);
        }
      }
    }

    if (warnings.length > 0) {
      return fail(
        {
          code: "GROUP_DELETE_INCOMPLETE",
          message: `Unable to fully delete ${warnings.length} managed path${warnings.length === 1 ? "" : "s"}.`,
        },
        warnings.map((message) => ({
          code: "GROUP_DELETE_PATH_FAILED",
          message,
        })),
      );
    }

    let removed;
    try {
      removed = await sourceAuthorityService.removeSource(sourceIds, {
        transactionId: uninstallTxId,
        ...(options.disposition ? { disposition: options.disposition } : {}),
      });
    } catch (error) {
      return fail({
        code: "GROUP_DELETE_INCOMPLETE",
        message: `Unable to fully delete selected skills groups: ${String(error)}`,
      });
    }
    if (!removed.ok) {
      return fail(removed.errors, removed.warnings);
    }

    const restoredPaths: Array<{ sourceId: string; restoredPath: string }> = [];
    const restorationWarnings: Warning[] = [];
    if (options.disposition === "restore-original" && removed.data.preservedBackups?.length) {
      for (const preserved of removed.data.preservedBackups) {
        const ref = removedRefs.find((item) => item.id === preserved.sourceId);
        const targetOriginalPath = ref?.locator;
        if (
          !targetOriginalPath
          || !path.isAbsolute(targetOriginalPath)
          || isPathInside(stateStore.rootPath, targetOriginalPath)
        ) {
          restorationWarnings.push({
            code: "LOCAL_RESTORE_PATH_UNSAFE",
            message: `Preserved backup ${preserved.backupId} for '${preserved.sourceId}', but original path '${targetOriginalPath ?? ""}' is not eligible for automatic restore.`,
          });
          continue;
        }
        if (await pathExists(targetOriginalPath)) {
          restorationWarnings.push({
            code: "LOCAL_RESTORE_PATH_OCCUPIED",
            message: `Preserved backup ${preserved.backupId} for '${preserved.sourceId}', but '${targetOriginalPath}' already exists.`,
          });
          continue;
        }
        try {
          await ensureDir(path.dirname(targetOriginalPath));
          await fs.cp(preserved.backupPath, targetOriginalPath, { recursive: true, dereference: false });
          restoredPaths.push({ sourceId: preserved.sourceId, restoredPath: targetOriginalPath });
        } catch (error) {
          restorationWarnings.push({
            code: "LOCAL_RESTORE_FAILED",
            message: `Preserved backup ${preserved.backupId} for '${preserved.sourceId}', but restoring '${targetOriginalPath}' failed: ${String(error)}`,
          });
        }
      }
    }

    return ok(
      {
        removed: removed.data.removed,
        removedRefs,
        warnings,
        ...(removed.data.preservedBackups?.length
          ? { preservedBackups: removed.data.preservedBackups }
          : {}),
        ...(restoredPaths.length > 0 ? { restoredPaths } : {}),
      },
      [...importedCleanupWarnings, ...removed.warnings, ...restorationWarnings],
    );
  }

  async repairState(
    sourceIds: string[] | undefined,
    pruneMissingCheckouts: () => Promise<Result<{
      removedSourceIds: string[];
      missingLiveSourceIds?: string[];
      restoredLiveSourceIds?: string[];
    }>>,
  ): Promise<Result<SourceRepairStateResult>> {
    const {
      stateStore,
      sourceAuthorityService,
      deploymentReconciler,
      createAdaptersForPreferences,
      cloneAuthorityManifest,
      cloneLockFile,
    } = this.dependencies;
    const pruned = await pruneMissingCheckouts();
    if (!pruned.ok) {
      return fail(pruned.errors, pruned.warnings);
    }

    const requestedIds = sourceIds?.filter(
      (sourceId) => !pruned.data.removedSourceIds.includes(sourceId),
    );
    if (sourceIds?.length && requestedIds?.length === 0) {
      return ok(
        { repairedSourceIds: [], removedDeploymentCount: 0 },
        pruned.warnings,
      );
    }

    const reconciled = await sourceAuthorityService.reconcileInventory(requestedIds, {
      force: true,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, [...pruned.warnings, ...reconciled.warnings]);
    }

    const state = await stateStore.readState();
    const manifest = cloneAuthorityManifest(state.manifest);
    const lockFile = cloneLockFile(state.lockFile);
    const planSourceIds = requestedIds?.length
      ? requestedIds
      : manifest.sources.map((source) => source.id);
    const requestedSet = new Set(planSourceIds);
    const previousActiveProjectionCount = lockFile.projections.filter((projection) =>
      projection.status === "active" && requestedSet.has(projection.sourceId)
    ).length;

    const applied = await deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: planSourceIds,
      adapters: createAdaptersForPreferences(state.preferences),
      preferences: state.preferences,
    });
    if (!applied.ok) {
      return fail(applied.errors, [
        ...pruned.warnings,
        ...reconciled.warnings,
        ...applied.warnings,
      ]);
    }

    const nextActiveProjectionCount = lockFile.projections.filter((projection) =>
      projection.status === "active" && requestedSet.has(projection.sourceId)
    ).length;
    await stateStore.writeState({
      ...state,
      manifest,
      lockFile,
    });
    return ok(
      {
        repairedSourceIds: reconciled.data.updatedSourceIds,
        removedDeploymentCount: Math.max(
          0,
          previousActiveProjectionCount - nextActiveProjectionCount,
        ),
      },
      [...pruned.warnings, ...reconciled.warnings, ...applied.warnings],
    );
  }

  async updateSources(
    sourceIds?: string[],
    onProgress?: (progress: SourceUpdateProgress) => void,
    checked?: readonly UpdateCheckItem[],
  ): Promise<Result<SourceUpdateResult>> {
    const {
      stateStore,
      sourceAuthorityService,
      protectedGroupOperationService,
      externalSourceLifecycle,
      deploymentReconciler,
      createAdaptersForPreferences,
      cloneAuthorityManifest,
      cloneLockFile,
    } = this.dependencies;
    const initialState = await stateStore.readState();
    const requestedIds = sourceIds?.length
      ? [...new Set(sourceIds)]
      : initialState.manifest.sources
        .filter((source) => source.ownership !== "external")
        .map((source) => source.id);
    const checks = new Map((checked ?? []).map((item) => [item.sourceId, item]));
    const failedGitSourceIds = new Set(
      requestedIds.filter((sourceId) =>
        checks.get(sourceId)?.status === "check-failed"
        && initialState.lockFile.sources[sourceId]?.revision.provider === "git"),
    );
    const preflightCheck = await sourceAuthorityService.validateSourceUpdatePreflight(sourceIds);
    if (!preflightCheck.ok) {
      return fail(preflightCheck.errors, preflightCheck.warnings);
    }
    const precheckIds = requestedIds.filter((sourceId) => !failedGitSourceIds.has(sourceId));
    const precheck = precheckIds.length > 0
      ? await sourceAuthorityService.precheckUpdateSources(precheckIds, onProgress)
      : ok<SourceUpdatePrecheckResult>({
        unchanged: [],
        updateRequiredSourceIds: [],
        remoteChangedSourceIds: [],
        precheckFallbackSourceIds: [],
      });
    if (!precheck.ok) {
      return fail(precheck.errors, precheck.warnings);
    }

    const externalSourceIds = sourceIds?.length
      ? []
      : initialState.manifest.sources
        .filter((source) => source.ownership === "external")
        .map((source) => source.id);
    const updatedItems: SourceUpdateResultItem[] = [];
    const failed: NonNullable<SourceUpdateResult["failed"]> = [];
    const warnings: Warning[] = [];
    const warningKeys = new Set<string>();
    const appendWarnings = (nextWarnings: readonly Warning[]) => {
      for (const warning of nextWarnings) {
        const key = `${warning.code}\0${warning.message}`;
        if (warningKeys.has(key)) {
          continue;
        }
        warningKeys.add(key);
        warnings.push(warning);
      }
    };

    appendWarnings(preflightCheck.warnings);
    appendWarnings(precheck.warnings);
    const precheckFallbackSourceIds: string[] = [...precheck.data.precheckFallbackSourceIds];
    const unchangedBySourceId = new Map(
      precheck.data.unchanged.map((item) => [item.sourceId, item]),
    );
    const skipRemotePrecheckSourceIds = new Set([
      ...precheck.data.remoteChangedSourceIds,
      ...precheck.data.precheckFallbackSourceIds,
    ]);
    const hardErrors: Array<{ code: string; message: string }> = [];

    for (const sourceId of requestedIds) {
      const item = checks.get(sourceId);
      const revision = item?.upstreamRevision;
      const expectedGitCommit = revision?.provider === "git" ? revision.commit : undefined;
      if (item?.status === "check-failed" && initialState.lockFile.sources[sourceId]?.revision.provider === "git") {
        const error = {
          code: item.diagnostics[0]?.code ?? "UPDATE_CHECK_FAILED",
          message: item.diagnostics[0]?.message ?? "Unable to verify the Git source.",
        };
        hardErrors.push(error);
        failed.push({ sourceId, ...error });
        onProgress?.({ sourceId, phase: "failed" });
        continue;
      }
      const unchanged = unchangedBySourceId.get(sourceId);
      if (unchanged) {
        updatedItems.push(unchanged);
        continue;
      }

      onProgress?.({ sourceId, phase: "updating" });

      const currentState = await stateStore.readState();
      const source = currentState.manifest.sources.find((candidate) => candidate.id === sourceId);
      const lock = currentState.lockFile.sources[sourceId];
      const managed = source
        && lock
        && source.kind !== "collection"
        && source.ownership !== "external"
        && lock.ownership !== "external";

      try {
        if (!managed) {
          const updated = await sourceAuthorityService.updateSources([sourceId], {
            ...(skipRemotePrecheckSourceIds.has(sourceId) ? { skipGitRemotePrecheck: true } : {}),
          });
          appendWarnings(updated.warnings);
          if (!updated.ok) {
            hardErrors.push(...updated.errors);
            failed.push({
              sourceId,
              code: updated.errors[0]?.code ?? "SOURCE_UPDATE_FAILED",
              message: updated.errors[0]?.message ?? "Source update failed.",
            });
            onProgress?.({ sourceId, phase: "failed" });
            continue;
          }
          precheckFallbackSourceIds.push(...(updated.data.precheckFallbackSourceIds ?? []));
          updatedItems.push(...updated.data.updated);
          onProgress?.({ sourceId, phase: "completed" });
          continue;
        }

        const isLiveLocal = source.localMode === "live" || lock.localMode === "live";
        const protectedResult = await protectedGroupOperationService.execute<
          SourceUpdateResultItem[],
          SourceUpdateResult
        >(
          {
            kind: "update",
            sourceId,
            sourceKind: source.kind,
            ...(isLiveLocal ? { checkoutOwnership: "live-readonly" as const } : {}),
          },
          {
            promote: async (transaction) => {
              const updated = await sourceAuthorityService.updateSources([sourceId], {
                ...(skipRemotePrecheckSourceIds.has(sourceId) ? { skipGitRemotePrecheck: true } : {}),
                ...(expectedGitCommit ? { expectedGitCommit } : {}),
                checkoutBackupPath: transaction.checkoutBackupPath,
                retainCheckoutBackup: true,
              });
              appendWarnings(updated.warnings);
              if (!updated.ok) return fail<SourceUpdateResult>(updated.errors, updated.warnings);
              precheckFallbackSourceIds.push(...(updated.data.precheckFallbackSourceIds ?? []));
              return ok(updated.data, updated.warnings);
            },
            apply: async (updated, transaction) => {
              const sourceUpdate = updated.updated.find((item) => item.sourceId === sourceId);
              if (sourceUpdate && !sourceUpdate.changed && !sourceUpdate.repaired) {
                return ok(updated.updated);
              }

              const state = await stateStore.readState();
              const manifest = cloneAuthorityManifest(state.manifest);
              // Retain a repairable placeholder even when the removed path was inherited from a whole-source rule.
              const rule = manifest.groupOwnershipBySourceId?.[sourceId];
              if (rule?.defaultGroupId) {
                for (const diff of sourceUpdate?.diffs ?? []) {
                  if ((diff.kind !== "removed" && diff.kind !== "invalidated") || !diff.relativePath) continue;
                  const owner = resolveLeafGroupOwner(sourceId, diff.relativePath, manifest);
                  if (owner) rule.leafOwners = { ...rule.leafOwners, [normalizedRelativePath(diff.relativePath)]: owner };
                }
              }
              const lockFile = cloneLockFile(state.lockFile);
              const adapters = createAdaptersForPreferences(state.preferences);
              const planned = await deploymentReconciler.plan({
                manifest,
                lockFile,
                sourceIds: [sourceId],
                adapters, preferences: state.preferences,
              });
              appendWarnings(planned.warnings);
              if (!planned.ok) return fail<SourceUpdateResultItem[]>(planned.errors, planned.warnings);
              await transaction.prepareTargetMutations(planned.data.actions);
              const applied = await deploymentReconciler.apply({
                lockFile,
                actions: planned.data.actions,
                adapters,
                ...(planned.data.routerPlan ? {
                  routerPlan: planned.data.routerPlan as SkillRouterPlan,
                } : {}),
              });
              appendWarnings(applied.warnings);
              if (!applied.ok) return fail<SourceUpdateResultItem[]>(applied.errors, applied.warnings);
              await stateStore.writeState({ ...state, manifest, lockFile });
              return ok(updated.updated);
            },
          },
        );
        if (!protectedResult.ok) {
          hardErrors.push(...protectedResult.errors);
          failed.push({
            sourceId,
            code: protectedResult.errors[0]?.code ?? "SOURCE_UPDATE_FAILED",
            message: protectedResult.errors[0]?.message ?? "Source update failed.",
          });
          appendWarnings(protectedResult.warnings);
          onProgress?.({ sourceId, phase: "failed" });
          continue;
        }
        updatedItems.push(...protectedResult.data);
        onProgress?.({ sourceId, phase: "completed" });
      } catch (error) {
        const failure = {
          code: "SOURCE_UPDATE_FAILED",
          message: `Unable to update skills group '${sourceId}': ${String(error)}`,
        };
        hardErrors.push(failure);
        failed.push({ sourceId, ...failure });
        onProgress?.({ sourceId, phase: "failed" });
      }
    }

    if (updatedItems.length === 0 && hardErrors.length > 0) {
      return fail(hardErrors, warnings);
    }

    const externalWarnings: Warning[] = [];
    for (const sourceId of externalSourceIds) {
      const refreshed = await externalSourceLifecycle.refresh(sourceId);
      if (!refreshed.ok) {
        externalWarnings.push(...refreshed.errors.map((error) => ({
          code: error.code,
          message: `External source '${sourceId}' was not refreshed: ${error.message}`,
        })));
      } else {
        externalWarnings.push(...refreshed.warnings);
      }
    }

    const status: SourceUpdateResult["status"] = failed.length === 0
      ? "updated"
      : updatedItems.length === 0
        ? "failed"
        : "partial";
    return ok({
      status,
      updated: updatedItems,
      ...(failed.length > 0 ? { failed } : {}),
      ...(precheckFallbackSourceIds.length > 0 ? { precheckFallbackSourceIds } : {}),
    }, [...warnings, ...externalWarnings]);
  }

  async commitPreparedImportSource(
    preparationId: string,
    draft?: ImportDraft,
    canonicalRepo?: string,
    localSkillPath?: string,
    scope: ProjectScope = { kind: "global" },
    acknowledgeSecurityWarnings = false,
    localMode?: LocalSourceMode,
  ): Promise<Result<ImportSourceResult>> {
    const {
      stateStore,
      sourceAuthorityService,
      sourceCheckoutService,
      securityScanner,
      importPreparationCacheStore,
      importPreparationService,
      protectedGroupOperationService,
      getAvailableTargets,
      readAuthorityLockFile,
      resolveImportDraftForPreparedSource,
      applyDraft,
      replaceLocalImportWithManagedSymlink,
    } = this.dependencies;
    const preparation = (await importPreparationCacheStore.readImportPreparationCache()).records[preparationId];
    if (!preparation || preparation.status !== "ready") {
      return importPreparationService.commitPreparedImportSource(preparationId);
    }

    const expectedCacheCheckoutPath = importPreparationCacheStore.getImportPreparationCheckoutPath(preparationId);
    const isPreparedLiveLocal = preparation.sourceKind === "local"
      && path.resolve(preparation.checkoutPath) !== path.resolve(expectedCacheCheckoutPath);
    const effectiveLocalMode = localMode ?? draft?.localMode ?? (isPreparedLiveLocal ? "live" : undefined);
    // A live preparation points at the user's original directory, never a promotable checkout.
    if (isPreparedLiveLocal && effectiveLocalMode !== "live") {
      return ok({ status: "failed", reasonCode: "IMPORT_LOCAL_MODE_MISMATCH", retryable: false });
    }
    const isLiveLocal = preparation.sourceKind === "local" && effectiveLocalMode === "live";

    if (isLiveLocal && sourceCheckoutService) {
      const liveTargetCandidate = isPreparedLiveLocal ? preparation.checkoutPath : preparation.locator;
      const state = await stateStore.readState();
      const customTargetRoots = state.preferences.customTargets.map((target) => target.globalPath);
      const validated = await validateLiveLocalPath(
        liveTargetCandidate,
        stateStore.rootPath,
        customTargetRoots,
      );
      if (!validated.ok) {
        return ok({
          status: "failed",
          reasonCode: validated.code,
          retryable: false,
        }, [{ code: validated.code, message: validated.message }]);
      }

      if (securityScanner) {
        try {
          const scanTarget = preparation.requestedPath
            ? path.join(validated.realPath, preparation.requestedPath)
            : validated.realPath;
          const report = await securityScanner.scanSkillDirectory(scanTarget);
          const summary = securityScanner.summary(report);
          if (summary.status === "failed") {
            return ok({
              status: "failed",
              reasonCode: "IMPORT_SECURITY_SCAN_FAILED",
              retryable: true,
            });
          }
          if (
            preparation.securityScan
            && isPreparedLiveLocal
            && (
              preparation.securityScan.rootContentHash !== summary.rootContentHash
              || preparation.securityScan.scannerRevision !== summary.scannerRevision
            )
          ) {
            await importPreparationCacheStore.writeImportPreparationRecord({ ...preparation, status: "stale" });
            return ok({
              status: "failed",
              reasonCode: "IMPORT_PREPARATION_CONTENT_CHANGED",
              retryable: true,
            });
          }
        } catch (error) {
          return ok({
            status: "failed",
            reasonCode: "IMPORT_SECURITY_SCAN_FAILED",
            retryable: true,
          }, [{ code: "IMPORT_SECURITY_SCAN_FAILED", message: String(error) }]);
        }
      }

      type LiveImportPromotion = {
        committed: ImportSourceResult;
        warnings: Warning[];
        transaction: OperationRecoveryTransaction;
      };
      const protectedLiveResult = await protectedGroupOperationService.execute<
        ImportSourceResult,
        LiveImportPromotion
      >(
        {
          kind: "import",
          sourceId: preparation.sourceId,
          sourceKind: "local",
          checkoutOwnership: "live-readonly",
          preparationId,
        },
        {
          promote: async (transaction) => {
            const snapshot = await sourceCheckoutService.buildUpdateSnapshot({
              kind: "local",
              localMode: "live",
              sourceId: preparation.sourceId,
              locator: preparation.locator,
              displayName: preparation.displayName,
              checkoutPath: validated.realPath,
              ...(preparation.requestedPath ? { requestedPath: preparation.requestedPath } : {}),
            });
            if (!snapshot.ok || snapshot.data.leafs.length === 0) {
              const code = snapshot.ok
                ? "IMPORT_PREPARATION_EMPTY"
                : snapshot.errors[0]?.code ?? "IMPORT_PREPARATION_INVALID";
              const message = snapshot.ok
                ? "Prepared live local import contains no valid skills."
                : snapshot.errors[0]?.message ?? "Unable to read prepared live local import.";
              return fail({ code, message }, snapshot.warnings);
            }
            const committed = await sourceAuthorityService.commitPreparedSource({
              preparedCheckout: {
                locator: preparation.locator,
                displayName: preparation.displayName,
                ...(preparation.requestedPath ? { requestedPath: preparation.requestedPath } : {}),
                kind: "local",
                localMode: "live",
                sourceId: preparation.sourceId,
                checkoutPath: validated.realPath,
                leafs: snapshot.data.leafs,
                invalidLeafs: snapshot.data.invalidLeafs,
                ...(snapshot.data.duplicateLeafs ? { duplicateLeafs: snapshot.data.duplicateLeafs } : {}),
                ...(snapshot.data.contentHash ? { contentHash: snapshot.data.contentHash } : {}),
              },
              removePreparedOnFailure: false,
            });
            if (!committed.ok) {
              return fail(committed.errors, [...snapshot.warnings, ...committed.warnings]);
            }
            await importPreparationCacheStore.deleteImportPreparationRecord(preparationId);
            if (!isPreparedLiveLocal && await pathExists(expectedCacheCheckoutPath)) {
              await removePath(expectedCacheCheckoutPath).catch(() => {});
            }
            return ok({
              committed: {
                status: "ready",
                sourceId: committed.data.manifest.id,
                canonicalRepo: preparation.canonicalRepo,
                preparationId,
                usedPreparation: true,
              },
              warnings: [...snapshot.warnings, ...committed.warnings],
              transaction,
            });
          },
          apply: async ({ committed, warnings: committedWarnings, transaction }): Promise<Result<ImportSourceResult>> => {
            if (committed.status !== "ready") {
              return ok(committed, committedWarnings);
            }
            const lockFile = await readAuthorityLockFile();
            const sourceLeafs = lockFile.leafInventory.filter((leaf) => leaf.sourceId === committed.sourceId);
            const availableTargets = await getAvailableTargets();
            const finalDraft = resolveImportDraftForPreparedSource(
              sourceLeafs,
              availableTargets,
              canonicalRepo ?? committed.canonicalRepo,
              draft,
            );
            if (!finalDraft.ok) {
              return fail({
                code: finalDraft.errors[0]?.code ?? "IMPORT_PREVIEW_INVALID",
                message: "Unable to resolve the final import draft.",
              }, [...committedWarnings, ...finalDraft.warnings]);
            }
            const applied = await applyDraft(
              committed.sourceId,
              finalDraft.data,
              scope,
              transaction,
            );
            if (!applied.ok) {
              return fail({
                code: applied.errors[0]?.code ?? "IMPORT_APPLY_FAILED",
                message: "Unable to apply the imported live local group.",
              }, [...committedWarnings, ...finalDraft.warnings, ...applied.warnings]);
            }
            return ok(committed, [...committedWarnings, ...finalDraft.warnings, ...applied.warnings]);
          },
        },
      );
      if (protectedLiveResult.ok) return protectedLiveResult;
      return ok({
        status: "failed",
        reasonCode: protectedLiveResult.errors[0]?.code ?? "IMPORT_APPLY_FAILED",
        retryable: true,
      }, protectedLiveResult.warnings);
    }

    const canonicalCheckoutPath = path.join(
      stateStore.rootPath,
      "source",
      preparation.sourceKind,
      preparation.sourceId,
    );
    type ImportPromotion = {
      committed: ImportSourceResult;
      warnings: Warning[];
      transaction: OperationRecoveryTransaction;
    };
    const protectedResult = await protectedGroupOperationService.execute<ImportSourceResult, ImportPromotion>(
      {
        kind: "import",
        sourceId: preparation.sourceId,
        sourceKind: preparation.sourceKind,
        checkoutPath: canonicalCheckoutPath,
        preparationId,
      },
      {
        promote: (transaction) => importPreparationService
          .commitPreparedImportSource(preparationId)
          .then((committed) => {
            if (!committed.ok) return fail<ImportPromotion>(committed.errors, committed.warnings);
            return ok({ committed: committed.data, warnings: committed.warnings, transaction });
          }),
        apply: async ({ committed, warnings: committedWarnings, transaction }): Promise<Result<ImportSourceResult>> => {
          if (committed.status !== "ready") {
            return ok(committed, committedWarnings);
          }
          const lockFile = await readAuthorityLockFile();
          const sourceLeafs = lockFile.leafInventory.filter((leaf) => leaf.sourceId === committed.sourceId);
          const availableTargets = await getAvailableTargets();
          const finalDraft = resolveImportDraftForPreparedSource(
            sourceLeafs,
            availableTargets,
            canonicalRepo ?? committed.canonicalRepo,
            draft,
          );
          if (!finalDraft.ok) {
            return fail({
              code: finalDraft.errors[0]?.code ?? "IMPORT_PREVIEW_INVALID",
              message: "Unable to resolve the final import draft.",
            }, [...committedWarnings, ...finalDraft.warnings]);
          }
          const applied = await applyDraft(
            committed.sourceId,
            finalDraft.data,
            scope,
            transaction,
          );
          if (!applied.ok) {
            return fail({
              code: applied.errors[0]?.code ?? "IMPORT_APPLY_FAILED",
              message: "Unable to apply the imported group.",
            }, [...committedWarnings, ...finalDraft.warnings, ...applied.warnings]);
          }
          await replaceLocalImportWithManagedSymlink(localSkillPath, committed.sourceId, transaction);
          return ok(committed, [...committedWarnings, ...finalDraft.warnings, ...applied.warnings]);
        },
      },
    );
    if (protectedResult.ok) return protectedResult;
    return ok({
      status: "failed",
      reasonCode: protectedResult.errors[0]?.code ?? "IMPORT_APPLY_FAILED",
      retryable: true,
    }, protectedResult.warnings);
  }
}
