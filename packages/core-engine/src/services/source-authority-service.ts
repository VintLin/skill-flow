import crypto from "node:crypto";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import type {
  Failure,
  LeafRecord,
  LockFile,
  Result,
  SourceCapabilities,
  SourceRevision,
  SourceKind,
  SourceManifestRecord,
  SourceRemovalDisposition,
  SourceRepairReason,
  SourceUpdateDiff,
  SourceUpdateFailureItem,
  SourceUpdateResult,
  SourceUpdateResultItem,
  SourceUpdateProgress,
  Warning,
} from "@skill-flow/domain/types";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import {
  ensureDir,
  hashDirectory,
  normalizePortableHomePath,
  pathExists,
  removePath,
} from "@skill-flow/integration/utils/fs";
import { fail, ok } from "@skill-flow/integration/utils/result";
import {
  validateLiveLocalPath,
  type PreparedSourceCheckout,
  type SourceCheckoutKind,
  type SourceCheckoutService,
} from "./source-checkout-service.js";
import type { AddSourceOptions } from "./source-types.js";
import { BackupStore } from "./backup-store.js";
import { discardGitUpdateCache, isGitCommitSha } from "./git-update-checkout.js";
import { resolveManagedCheckoutOwnership } from "../internal/managed-checkout-policy.js";

export type SourceAuthorityServiceOptions = {
  stateStore: StateStore;
  checkoutService: SourceCheckoutService;
  backupStore?: BackupStore;
};

export type RemoveSourceOptions = {
  /** Internal rollback only: skip pre-remove backup for uncommitted temporary checkouts. */
  skipLocalBackup?: boolean;
  transactionId?: string;
  disposition?: SourceRemovalDisposition;
};

export type PreservedSourceBackup = {
  sourceId: string;
  backupId: string;
  backupPath: string;
  originalPath: string;
  trashedPath?: string;
};

export function resolveSourceCapabilities(
  source: Pick<SourceManifestRecord, "kind" | "ownership" | "localMode" | "localImportMethod">,
  lock?: Pick<LockFile["sources"][string], "ownership" | "localMode" | "localImportMethod">,
): SourceCapabilities {
  const isExternal = source.ownership === "external" || lock?.ownership === "external";
  const isLiveLocal = source.localMode === "live" || lock?.localMode === "live";
  const importMethod = source.localImportMethod ?? lock?.localImportMethod;

  if (isExternal) {
    return {
      canRefreshFromUpstream: false,
      canProject: false,
      canModifyCheckout: false,
      removalPolicy: "preserve-external",
    };
  }
  if (source.kind === "local") {
    if (isLiveLocal) {
      return {
        canRefreshFromUpstream: true,
        canProject: true,
        canModifyCheckout: false,
        removalPolicy: "preserve-external",
      };
    }
    return {
      canRefreshFromUpstream: importMethod !== "absorbed",
      canProject: true,
      canModifyCheckout: true,
      removalPolicy: "preserve-managed",
    };
  }
  return {
    canRefreshFromUpstream: true,
    canProject: true,
    canModifyCheckout: true,
    removalPolicy: "remove-reproducible",
  };
}

export type AddSourceOptionsWithCheckout = AddSourceOptions & {
  checkoutPath?: string;
};

export type SourceSnapshot = {
  manifest: SourceManifestRecord;
  lock: LockFile["sources"][string];
  leafs: LeafRecord[];
  leafCount: number;
  invalidLeafCount: number;
};

export type SourceUpdatePrecheckResult = {
  unchanged: SourceUpdateResultItem[];
  updateRequiredSourceIds: string[];
  remoteChangedSourceIds: string[];
  precheckFallbackSourceIds: string[];
};

type SourceUpdateOptions = {
  checkoutBackupPath?: string;
  retainCheckoutBackup?: boolean;
  skipGitRemotePrecheck?: boolean;
  expectedGitCommit?: string;
};

type SourceUpdateTarget =
  | { kind: "collection"; sourceId: string }
  | {
      kind: "live-local";
      source: SourceManifestRecord;
      lock: LockFile["sources"][string];
    }
  | {
      kind: "managed";
      source: SourceManifestRecord;
      lock: LockFile["sources"][string];
    };

type SourceUpdatePrecheckItem = {
  sourceId: string;
  outcome: "unchanged" | "update-required";
  remoteChanged?: boolean;
  fallback?: boolean;
  warning?: Warning;
};

export class SourceAuthorityService {
  private readonly backupStore: BackupStore;

  constructor(private readonly options: SourceAuthorityServiceOptions) {
    this.backupStore = options.backupStore ?? new BackupStore({
      rootPath: path.join(options.stateStore.rootPath, "backups"),
    });
  }

  private withMutationLock<T>(task: () => Promise<T>): Promise<T> {
    return this.options.stateStore.withMutationLock(task);
  }

  async addSource(
    locator: string,
    options: AddSourceOptionsWithCheckout = {},
  ): Promise<Result<SourceSnapshot>> {
    const state = await this.options.stateStore.readState();
    const prepared = await this.options.checkoutService.prepareSourceCheckout(locator, {
      options,
      existingSources: state.manifest.sources.map((source) => ({
        id: source.id,
        locator: source.locator,
        displayName: source.displayName,
        ...(source.kind === "local" ? { kind: "local" as const } : {}),
      })),
      suffix: "add",
      ...(options.checkoutPath ? { checkoutPath: options.checkoutPath } : {}),
    });
    if (!prepared.ok) {
      return fail(prepared.errors, prepared.warnings);
    }

    const committed = await this.commitPreparedSource({
      preparedCheckout: prepared.data,
      removePreparedOnFailure: true,
    });
    return committed.ok
      ? ok(committed.data, [...prepared.warnings, ...committed.warnings])
      : fail(committed.errors, [...prepared.warnings, ...committed.warnings]);
  }

  async commitPreparedSource(input: {
    preparedCheckout: PreparedSourceCheckout;
    removePreparedOnFailure?: boolean;
    replaceUnavailable?: boolean;
  }): Promise<Result<SourceSnapshot>> {
    return this.withMutationLock(() => this.commitPreparedSourceUnlocked(input));
  }

  private async commitPreparedSourceUnlocked(input: {
    preparedCheckout: PreparedSourceCheckout;
    removePreparedOnFailure?: boolean;
    replaceUnavailable?: boolean;
  }): Promise<Result<SourceSnapshot>> {
    const state = await this.options.stateStore.readState();
    const prepared = input.preparedCheckout;
    const sourceId = prepared.sourceId;
    const isLiveLocal = prepared.kind === "local" && prepared.localMode === "live";
    const previous = state.manifest.sources.find(source => source.id === sourceId);
    const previousLock = state.lockFile.sources[sourceId];
    const restoring = input.replaceUnavailable && previous?.kind === prepared.kind
      && previous.ownership !== "external" && previousLock && previousLock.ownership !== "external"
      && (previousLock.availability === "blocked" || previousLock.availability === "missing"
        || (isLiveLocal && previous.localMode === "live") || !(await pathExists(previousLock.localPath)));
    if (previous && !restoring) {
      if (!isLiveLocal && input.removePreparedOnFailure) {
        await removePath(prepared.checkoutPath).catch(() => {});
      }
      return fail({
        code: "SOURCE_EXISTS",
        message: `Skills group id '${sourceId}' is already registered.`,
      });
    }

    const sourceKind = this.mapSourceKind(prepared.kind);
    let checkoutPath: string;
    let manifestLocator = prepared.locator;

    if (isLiveLocal) {
      const validated = await validateLiveLocalPath(
        prepared.checkoutPath,
        this.options.stateStore.rootPath,
      );
      if (!validated.ok) {
        return fail({
          code: validated.code,
          message: validated.message,
        });
      }
      checkoutPath = validated.realPath;
      manifestLocator = normalizePortableHomePath(validated.realPath);
    } else {
      const ownership = await resolveManagedCheckoutOwnership({
        stateRoot: this.options.stateStore.rootPath,
        sourceKind,
        sourceId,
      });
      if (!ownership.ok) {
        if (input.removePreparedOnFailure) {
          await removePath(prepared.checkoutPath).catch(() => {});
        }
        return fail({
          code: "SOURCE_CHECKOUT_PATH_INVALID",
          message: `Refusing to register source '${prepared.locator}' through an invalid managed path.`,
        });
      }
      checkoutPath = ownership.data.checkoutPath;
      if (await pathExists(checkoutPath)) {
        if (input.removePreparedOnFailure) {
          await removePath(prepared.checkoutPath).catch(() => {});
        }
        return fail({
          code: "SOURCE_CHECKOUT_PATH_EXISTS",
          message: `Unable to register source '${prepared.locator}' because checkout path already exists at ${checkoutPath}.`,
        });
      }

      try {
        await ensureDir(path.dirname(checkoutPath));
        await fs.rename(prepared.checkoutPath, checkoutPath);
      } catch (error) {
        if (input.removePreparedOnFailure) {
          await removePath(prepared.checkoutPath).catch(() => {});
        }
        return fail({
          code: "SOURCE_CHECKOUT_MOVE_FAILED",
          message: `Unable to finalize source '${prepared.locator}' at ${checkoutPath}: ${String(error)}`,
        });
      }
    }

    let leafs: LeafRecord[];
    try {
      leafs = await Promise.all(
        prepared.leafs.map((leaf) => this.toLeafRecord(leaf, sourceId, checkoutPath)),
      );
    } catch (error) {
      if (isLiveLocal) {
        return fail({
          code: "SOURCE_COMMIT_INVENTORY_FAILED",
          message: `Unable to build source inventory for '${prepared.locator}': ${String(error)}`,
        });
      }
      return this.rollbackPreparedCheckoutFailure(input, checkoutPath, {
        code: "SOURCE_COMMIT_INVENTORY_FAILED",
        message: `Unable to build source inventory for '${prepared.locator}': ${String(error)}`,
      });
    }
    const now = new Date().toISOString();
    const resolvedImportMethod = prepared.localImportMethod;
    const source: SourceManifestRecord = {
      id: sourceId,
      kind: sourceKind,
      ...(prepared.localMode ? { localMode: prepared.localMode } : {}),
      ...(resolvedImportMethod ? { localImportMethod: resolvedImportMethod } : {}),
      locator: manifestLocator,
      canonicalLocator: input.preparedCheckout.originLocator ?? manifestLocator,
      displayName: prepared.displayName,
      enabled: true,
      createdAt: now,
      updatedAt: now,
      ...(prepared.requestedPath ? { requestedPath: prepared.requestedPath } : {}),
    };
    const lock: LockFile["sources"][string] = {
      sourceId,
      canonicalLocator: source.canonicalLocator,
      revision: createSourceRevision(sourceKind, prepared.commitSha, now),
      localPath: checkoutPath,
      ...(prepared.localMode ? { localMode: prepared.localMode } : {}),
      ...(resolvedImportMethod ? { localImportMethod: resolvedImportMethod } : {}),
      ...(isLiveLocal ? { availability: "available" as const } : {}),
      ...(prepared.duplicateLeafs && prepared.duplicateLeafs.length > 0
        ? { duplicateLeafs: prepared.duplicateLeafs }
        : {}),
      leafIds: leafs.map((leaf) => leaf.id),
      ...(prepared.packageSlug ? { packageSlug: prepared.packageSlug } : {}),
      ...(prepared.resolvedVersion ? { resolvedVersion: prepared.resolvedVersion } : {}),
      ...(prepared.contentHash ? { contentHash: prepared.contentHash } : {}),
      ...(prepared.versionMode ? { versionMode: prepared.versionMode } : {}),
      ...(prepared.originBranch ? { originBranch: prepared.originBranch } : {}),
      ...(prepared.importedFromTargets ? { importedFromTargets: prepared.importedFromTargets } : {}),
      ...(prepared.observedTargets ? { observedTargets: prepared.observedTargets } : {}),
      ...(prepared.importMode ? { importMode: prepared.importMode } : {}),
    };

    try {
      await this.options.stateStore.writeState({
        ...state,
        manifest: {
          ...state.manifest,
          sources: previous
            ? state.manifest.sources.map(item => item.id === sourceId ? { ...item, ...source, createdAt: item.createdAt } : item)
            : [...state.manifest.sources, source],
          bindings: {
            ...state.manifest.bindings,
            [sourceId]: state.manifest.bindings[sourceId] ?? {
              sourceId,
              selectionMode: "selected",
              selectedLeafIds: [],
              enabledTargets: [],
            },
          },
        },
        lockFile: {
          ...state.lockFile,
          sources: {
            ...state.lockFile.sources,
            [sourceId]: lock,
          },
          leafInventory: [...state.lockFile.leafInventory.filter(leaf => leaf.sourceId !== sourceId), ...leafs],
        },
      });
    } catch (error) {
      if (isLiveLocal) {
        return fail({
          code: isStateWriteRollbackFailure(error)
            ? "SOURCE_COMMIT_AUTHORITY_ROLLBACK_FAILED"
            : "SOURCE_COMMIT_STATE_WRITE_FAILED",
          message: `Unable to persist live local source '${prepared.locator}': ${String(error)}`,
        });
      }
      if (isStateWriteRollbackFailure(error)) {
        const failure: Failure = {
          code: "SOURCE_COMMIT_AUTHORITY_ROLLBACK_FAILED",
          message: `Unable to persist source '${prepared.locator}', and authority rollback also failed: ${formatStateWriteRollbackFailure(error)}`,
        };
        if (error.details?.authorityMayContainNewState) {
          return fail({
            ...failure,
            message: `${failure.message}. The canonical checkout was preserved because authority may still reference the new source.`,
          });
        }
        return this.rollbackPreparedCheckoutFailure(input, checkoutPath, failure);
      }
      return this.rollbackPreparedCheckoutFailure(input, checkoutPath, {
        code: "SOURCE_COMMIT_STATE_WRITE_FAILED",
        message: `Unable to persist source '${prepared.locator}': ${String(error)}`,
      });
    }

    return ok({
      manifest: source,
      lock,
      leafs,
      leafCount: leafs.length,
      invalidLeafCount: (prepared.invalidLeafs ?? []).length,
    });
  }

  private async rollbackPreparedCheckoutFailure(
    input: {
      preparedCheckout: PreparedSourceCheckout;
      removePreparedOnFailure?: boolean;
    },
    checkoutPath: string,
    failure: Failure,
  ): Promise<Result<SourceSnapshot>> {
    try {
      if (input.removePreparedOnFailure) {
        await removePath(checkoutPath);
      } else {
        await fs.rename(checkoutPath, input.preparedCheckout.checkoutPath);
      }
    } catch (rollbackError) {
      return fail({
        code: "SOURCE_COMMIT_ROLLBACK_FAILED",
        message: `${failure.message} Checkout rollback also failed: ${String(rollbackError)}`,
      });
    }
    return fail(failure);
  }

  async removeSource(
    sourceIds: string[],
    options: RemoveSourceOptions = {},
  ): Promise<Result<{ removed: string[]; preservedBackups?: PreservedSourceBackup[] }>> {
    return this.withMutationLock(() => this.removeSourceUnlocked(sourceIds, options));
  }

  private async removeSourceUnlocked(
    sourceIds: string[],
    options: RemoveSourceOptions = {},
  ): Promise<Result<{ removed: string[]; preservedBackups?: PreservedSourceBackup[] }>> {
    const state = await this.options.stateStore.readState();
    const removed: string[] = [];
    const checkoutsToRemove: string[] = [];
    const preservedBackups: PreservedSourceBackup[] = [];
    const removalTxId = options.transactionId ?? `remove-source-${process.pid}-${crypto.randomUUID()}`;
    const nextManifestSources = [...state.manifest.sources];
    const nextBindings = { ...state.manifest.bindings };
    const nextLockSources = { ...state.lockFile.sources };
    let nextLeafInventory = [...state.lockFile.leafInventory];
    let nextProjections = [...state.lockFile.projections];

    for (const sourceId of sourceIds) {
      const source = nextManifestSources.find((item) => item.id === sourceId);
      const lock = nextLockSources[sourceId];
      if (!source || !lock) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }
      const capabilities = resolveSourceCapabilities(source, lock);
      if (capabilities.removalPolicy === "preserve-external") {
        delete nextLockSources[sourceId];
        delete nextBindings[sourceId];
        nextLeafInventory = nextLeafInventory.filter((leaf) => leaf.sourceId !== sourceId);
        nextProjections = nextProjections.filter((projection) => projection.sourceId !== sourceId);
        removed.push(sourceId);
        continue;
      }
      const ownership = await resolveManagedCheckoutOwnership({
        stateRoot: this.options.stateStore.rootPath,
        sourceKind: source.kind,
        sourceId,
        localPath: lock.localPath,
      });
      if (!ownership.ok) {
        return fail({
          code: "SOURCE_CHECKOUT_PATH_INVALID",
          message: `Refusing to delete checkout with invalid managed path: ${lock.localPath}`,
        });
      }

      if (
        capabilities.removalPolicy === "preserve-managed"
        && !options.skipLocalBackup
        && await pathExists(ownership.data.checkoutPath)
      ) {
        try {
          const archived = await this.backupStore.archive({
            sourceId,
            scope: "source-checkout",
            originalPath: ownership.data.checkoutPath,
            reason: "pre-remove",
            retentionClass: "pinned",
            transactionId: removalTxId,
          });
          const record = archived.records[0];
          if (!record) {
            throw new Error(`Backup manifest '${archived.backupId}' has no archived record.`);
          }
          preservedBackups.push({
            sourceId,
            backupId: archived.backupId,
            backupPath: record.backupPath,
            originalPath: ownership.data.checkoutPath,
          });
        } catch (error) {
          return fail({
            code: "SOURCE_BACKUP_FAILED",
            message: `Refusing to remove local source '${sourceId}' because preserving its files failed: ${String(error)}`,
          });
        }
      }

      checkoutsToRemove.push(ownership.data.checkoutPath);

      delete nextLockSources[sourceId];
      delete nextBindings[sourceId];
      nextLeafInventory = nextLeafInventory.filter((leaf) => leaf.sourceId !== sourceId);
      nextProjections = nextProjections.filter((projection) => projection.sourceId !== sourceId);
      removed.push(sourceId);
    }

    const ownershipRules = state.manifest.groupOwnershipBySourceId;
    const affectedGroups = new Set<string>();
    for (const id of removed) {
      const rule = ownershipRules?.[id];
      if (!rule || !ownershipRules) continue;
      if (rule.defaultGroupId) affectedGroups.add(rule.defaultGroupId);
      for (const owner of Object.values(rule.leafOwners ?? {})) if (owner) affectedGroups.add(owner);
      delete ownershipRules[id];
    }
    await this.options.stateStore.writeState({
      ...state,
      manifest: {
        ...state.manifest,
        sources: nextManifestSources.filter((source) => !removed.includes(source.id)),
        bindings: nextBindings,
      },
      lockFile: {
        ...state.lockFile,
        sources: nextLockSources,
        leafInventory: nextLeafInventory,
        projections: nextProjections,
      },
    });

    const warnings: Warning[] = [];
    for (const id of affectedGroups) {
      if (!Object.values(ownershipRules ?? {}).some(rule => rule.defaultGroupId === id || Object.values(rule.leafOwners ?? {}).includes(id))) {
        warnings.push({ code: "VIRTUAL_GROUP_EMPTY", message: `Virtual group '${id}' has no remaining sources.` });
      }
    }
    for (const checkoutPath of checkoutsToRemove) {
      try {
        if (options.disposition === "trash") {
          const trashDir = path.join(os.homedir(), ".Trash");
          if (await pathExists(trashDir)) {
            const trashTarget = path.join(
              trashDir,
              `${path.basename(checkoutPath)}-${Date.now()}-${crypto.randomUUID().slice(0, 8)}`,
            );
            try {
              await fs.rename(checkoutPath, trashTarget);
            } catch {
              await fs.cp(checkoutPath, trashTarget, { recursive: true, dereference: false });
              await removePath(checkoutPath);
            }
            const preserved = preservedBackups.find((item) => item.originalPath === checkoutPath);
            if (preserved) {
              preserved.trashedPath = trashTarget;
            }
            continue;
          }
        }
        await removePath(checkoutPath);
      } catch (error) {
        warnings.push({
          code: "SOURCE_CHECKOUT_REMOVE_FAILED",
          message: `Source authority was removed, but checkout cleanup failed at ${checkoutPath}: ${String(error)}`,
        });
      }
    }

    for (const source of state.manifest.sources) {
      if (source.kind === "git" && removed.includes(source.id)) {
        await discardGitUpdateCache({ stateRoot: this.options.stateStore.rootPath, sourceId: source.id });
      }
    }

    return ok(
      {
        removed,
        ...(preservedBackups.length > 0 ? { preservedBackups } : {}),
      },
      warnings,
    );
  }

  async updateSources(
    sourceIds?: string[],
    options: SourceUpdateOptions = {},
  ): Promise<Result<SourceUpdateResult>> {
    return this.withMutationLock(() => this.updateSourcesUnlocked(sourceIds, options));
  }

  async validateSourceUpdatePreflight(sourceIds?: string[]): Promise<Result<null>> {
    const state = await this.options.stateStore.readState();
    const requestedIds = sourceIds?.length
      ? [...new Set(sourceIds)]
      : state.manifest.sources.map((source) => source.id);
    const preflight = await this.preflightSourceUpdates(state, requestedIds, Boolean(sourceIds?.length));
    if (!preflight.ok) return fail(preflight.errors, preflight.warnings);
    return ok(null, preflight.warnings);
  }

  async precheckUpdateSources(
    sourceIds?: string[],
    onProgress?: (progress: SourceUpdateProgress) => void,
  ): Promise<Result<SourceUpdatePrecheckResult>> {
    const state = await this.options.stateStore.readState();
    const requestedIds = sourceIds?.length
      ? [...new Set(sourceIds)]
      : state.manifest.sources.map((source) => source.id);
    const preflight = await this.preflightSourceUpdates(
      state,
      requestedIds,
      Boolean(sourceIds?.length),
    );
    if (!preflight.ok) {
      return fail(preflight.errors, preflight.warnings);
    }

    const unchanged: SourceUpdateResultItem[] = [];
    const updateRequiredSourceIds: string[] = [];
    const remoteChangedSourceIds: string[] = [];
    const precheckFallbackSourceIds: string[] = [];
    const warnings: Warning[] = [...preflight.warnings];
    const checks = await this.mapConcurrent(preflight.data, 3, async (target) => {
      const sourceId = target.kind === "collection" ? target.sourceId : target.source.id;
      onProgress?.({ sourceId, phase: "checking" });
      const check = await this.precheckUpdateTarget(target, state.lockFile.leafInventory);
      onProgress?.({ sourceId, phase: check.outcome === "unchanged" ? "unchanged" : "queued" });
      return check;
    });
    for (const check of checks) {
      if (check.outcome === "unchanged") {
        unchanged.push(this.emptyUpdateResult(check.sourceId));
      } else {
        updateRequiredSourceIds.push(check.sourceId);
      }
      if (check.remoteChanged) remoteChangedSourceIds.push(check.sourceId);
      if (check.fallback) precheckFallbackSourceIds.push(check.sourceId);
      if (check.warning) warnings.push(check.warning);
    }

    return ok({
      unchanged,
      updateRequiredSourceIds,
      remoteChangedSourceIds,
      precheckFallbackSourceIds,
    }, warnings);
  }

  private async precheckUpdateTarget(
    target: SourceUpdateTarget,
    leafInventory: LeafRecord[],
  ): Promise<SourceUpdatePrecheckItem> {
    if (target.kind === "collection") {
      return { sourceId: target.sourceId, outcome: "unchanged" };
    }
    if (target.kind === "live-local") {
      return { sourceId: target.source.id, outcome: "update-required" };
    }
    const sourceId = target.source.id;
    const lockedCommit = this.readLockedCommitSha(target.lock.revision);
    if (target.source.kind !== "git" || !lockedCommit) {
      return { sourceId, outcome: "update-required" };
    }
    try {
      const remoteCommit = await this.options.checkoutService.readGitRemoteHeadCommit(
        target.source.locator,
        target.lock.originBranch ? { branch: target.lock.originBranch } : {},
      );
      if (!remoteCommit) {
        return {
          sourceId,
          outcome: "update-required",
          fallback: true,
          warning: {
            code: "SOURCE_REMOTE_PRECHECK_FALLBACK",
            message: `Remote HEAD could not be verified for '${sourceId}'; running a full update.`,
          },
        };
      }
      if (remoteCommit !== lockedCommit) {
        return { sourceId, outcome: "update-required", remoteChanged: true };
      }
      const integrity = await this.inspectCheckoutIntegrity(target.lock, leafInventory);
      return integrity.repairReason
        ? { sourceId, outcome: "update-required" }
        : { sourceId, outcome: "unchanged" };
    } catch (error) {
      return {
        sourceId,
        outcome: "update-required",
        fallback: true,
        warning: {
          code: "SOURCE_REMOTE_PRECHECK_FALLBACK",
          message: `Remote HEAD could not be verified for '${sourceId}'; running a full update: ${String(error)}`,
        },
      };
    }
  }

  private async updateSourcesUnlocked(
    sourceIds?: string[],
    options: SourceUpdateOptions = {},
  ): Promise<Result<SourceUpdateResult>> {
    const state = await this.options.stateStore.readState();
    const requestedIds = sourceIds?.length
      ? [...new Set(sourceIds)]
      : state.manifest.sources.map((source) => source.id);
    const preflight = await this.preflightSourceUpdates(
      state,
      requestedIds,
      Boolean(sourceIds?.length),
    );
    if (!preflight.ok) {
      return fail(preflight.errors, preflight.warnings);
    }

    let nextLockFile: LockFile = {
      ...state.lockFile,
      sources: { ...state.lockFile.sources },
      leafInventory: [...state.lockFile.leafInventory],
      projections: [...state.lockFile.projections],
    };
    const updated: SourceUpdateResultItem[] = [];
    const failed: SourceUpdateFailureItem[] = [];
    const warnings: Warning[] = [];
    const precheckFallbackSourceIds: string[] = [];
    const hardFailures: Failure[] = [];
    let appliedCheckoutCount = 0;

    for (const target of preflight.data) {
      if (target.kind === "collection") {
        updated.push(this.emptyUpdateResult(target.sourceId));
        continue;
      }
      if (target.kind === "live-local") {
        const { source, lock } = target;
        const sourceId = source.id;
        if (!(await pathExists(lock.localPath))) {
          const missingLockFile: LockFile = {
            ...nextLockFile,
            sources: {
              ...nextLockFile.sources,
              [sourceId]: {
                ...lock,
                localMode: "live",
                availability: "missing",
              },
            },
          };
          await this.options.stateStore.writeLock(missingLockFile);
          nextLockFile = missingLockFile;
          warnings.push({
            code: "LIVE_SOURCE_MISSING",
            message: `Live local source '${sourceId}' path '${lock.localPath}' is not present; marked availability as 'missing'.`,
          });
          updated.push(this.emptyUpdateResult(sourceId));
          continue;
        }

        const validated = await validateLiveLocalPath(
          lock.localPath,
          this.options.stateStore.rootPath,
        );
        if (!validated.ok) {
          const blockedLockFile: LockFile = {
            ...nextLockFile,
            sources: {
              ...nextLockFile.sources,
              [sourceId]: {
                ...lock,
                localMode: "live",
                availability: "blocked",
              },
            },
          };
          await this.options.stateStore.writeLock(blockedLockFile);
          nextLockFile = blockedLockFile;
          warnings.push({
            code: validated.code,
            message: validated.message,
          });
          updated.push(this.emptyUpdateResult(sourceId));
          continue;
        }

        const snapshot = await this.options.checkoutService.buildUpdateSnapshot({
          kind: "local",
          localMode: "live",
          sourceId,
          locator: source.locator,
          displayName: source.displayName,
          checkoutPath: validated.realPath,
          ...(source.requestedPath ? { requestedPath: source.requestedPath } : {}),
        });
        if (!snapshot.ok) {
          const code = snapshot.errors[0]?.code ?? "SOURCE_UPDATE_FAILED";
          const message = snapshot.errors[0]?.message
            ?? `Unable to rescan live local source '${sourceId}'.`;
          hardFailures.push(...snapshot.errors);
          failed.push({ sourceId, code, message });
          warnings.push(...snapshot.warnings);
          warnings.push({ code: "SOURCE_UPDATE_FAILED", message });
          continue;
        }
        warnings.push(...snapshot.warnings);

        const previousLeafs = nextLockFile.leafInventory.filter((leaf) => leaf.sourceId === sourceId);
        const nextLeafs = await Promise.all(
          snapshot.data.leafs.map((leaf) => this.toLeafRecord(leaf, sourceId, validated.realPath)),
        );
        const diff = this.buildSourceUpdateDiff(
          sourceId,
          previousLeafs,
          nextLeafs,
          snapshot.data.invalidLeafs ?? [],
        );
        const { duplicateLeafs: _previousDuplicates, ...restLock } = lock;
        const candidateLockFile: LockFile = {
          ...nextLockFile,
          sources: {
            ...nextLockFile.sources,
            [sourceId]: {
              ...restLock,
              localPath: validated.realPath,
              localMode: "live",
              availability: "available",
              revision: {
                ...lock.revision,
                capturedAt: new Date().toISOString(),
              },
              ...(snapshot.data.contentHash ? { contentHash: snapshot.data.contentHash } : {}),
              ...((snapshot.data.duplicateLeafs?.length ?? 0) > 0
                ? { duplicateLeafs: snapshot.data.duplicateLeafs }
                : {}),
              leafIds: nextLeafs.map((leaf) => leaf.id),
            },
          },
          leafInventory: [
            ...nextLockFile.leafInventory.filter((leaf) => leaf.sourceId !== sourceId),
            ...nextLeafs,
          ],
        };
        await this.options.stateStore.writeLock(candidateLockFile);
        appliedCheckoutCount += 1;
        nextLockFile = candidateLockFile;
        updated.push(diff);
        continue;
      }
      const { source, lock } = target;
      const sourceId = source.id;

      const lockedCommit = this.readLockedCommitSha(lock.revision);
      let repairReason: SourceRepairReason | undefined;
      if (source.kind === "git" && lockedCommit && !options.skipGitRemotePrecheck) {
        try {
          const remoteCommit = await this.options.checkoutService.readGitRemoteHeadCommit(
            source.locator,
            lock.originBranch ? { branch: lock.originBranch } : {},
          );
          if (!remoteCommit) {
            precheckFallbackSourceIds.push(sourceId);
            warnings.push({
              code: "SOURCE_REMOTE_PRECHECK_FALLBACK",
              message: `Remote HEAD could not be verified for '${sourceId}'; running a full update.`,
            });
          }
          if (
            remoteCommit
            && remoteCommit === lockedCommit
            && (!options.expectedGitCommit || options.expectedGitCommit === remoteCommit)
          ) {
            const integrity = await this.inspectCheckoutIntegrity(
              lock,
              nextLockFile.leafInventory,
            );
            if (!integrity.repairReason) {
              updated.push(this.emptyUpdateResult(sourceId));
              continue;
            }
            repairReason = integrity.repairReason;
          }
        } catch (error) {
          precheckFallbackSourceIds.push(sourceId);
          warnings.push({
            code: "SOURCE_REMOTE_PRECHECK_FALLBACK",
            message: `Remote HEAD could not be verified for '${sourceId}'; running a full update: ${String(error)}`,
          });
        }
      }

      const tempCheckoutPath = path.join(
        this.options.stateStore.rootPath,
        "source",
        source.kind,
        `.update-${sourceId}-${process.pid}-${Date.now()}`,
      );
      const prepared = await this.options.checkoutService.prepareSourceCheckout(source.locator, {
        options: {
          sourceIdOverride: sourceId,
          displayNameOverride: source.displayName,
          ...(lock.originBranch ? { originBranch: lock.originBranch } : {}),
          ...(source.requestedPath ? { path: source.requestedPath } : {}),
        },
        checkoutPath: tempCheckoutPath,
        existingCheckoutPath: lock.localPath,
        ...(source.kind === "git" && (isGitCommitSha(lockedCommit) || options.expectedGitCommit) ? {
          gitUpdate: {
            ...(isGitCommitSha(lockedCommit) ? { lockedCommit } : {}),
            ...(options.expectedGitCommit ? { expectedRemoteCommit: options.expectedGitCommit } : {}),
          },
        } : {}),
        allowEmptyLeafs: true,
      });
      if (!prepared.ok) {
        const code = prepared.errors[0]?.code ?? "SOURCE_UPDATE_FAILED";
        const message = prepared.errors[0]?.message
          ?? `Unable to update skills group '${sourceId}'.`;
        hardFailures.push(...prepared.errors);
        failed.push({ sourceId, code, message });
        warnings.push(...prepared.warnings);
        warnings.push({ code: "SOURCE_UPDATE_FAILED", message });
        continue;
      }
      if (options.expectedGitCommit && source.kind === "git" && prepared.data.commitSha !== options.expectedGitCommit) {
        await removePath(prepared.data.checkoutPath).catch(() => {});
        const failure = { code: "SOURCE_REMOTE_REVISION_CHANGED", message: `Remote Git revision changed for '${sourceId}' since the update check; check again.` };
        hardFailures.push(failure);
        failed.push({ sourceId, ...failure });
        continue;
      }
      warnings.push(...prepared.warnings);

      const previousLeafs = nextLockFile.leafInventory.filter((leaf) => leaf.sourceId === sourceId);

      const nextLeafs = await Promise.all(
        prepared.data.leafs.map((leaf) => this.toLeafRecord(
          leaf,
          sourceId,
          lock.localPath,
          prepared.data.checkoutPath,
        )),
      );
      const diff = this.buildSourceUpdateDiff(
        sourceId,
        previousLeafs,
        nextLeafs,
        prepared.data.invalidLeafs ?? [],
      );
      if (repairReason) {
        diff.repaired = true;
        diff.repairReason = repairReason;
      }

      const candidateLockFile: LockFile = {
        ...nextLockFile,
        sources: {
          ...nextLockFile.sources,
          [sourceId]: {
            ...lock,
            revision: {
              ...lock.revision,
              ...(prepared.data.commitSha ? { commit: prepared.data.commitSha } : {}),
              capturedAt: new Date().toISOString(),
            },
            leafIds: nextLeafs.map((leaf) => leaf.id),
          },
        },
        leafInventory: [
          ...nextLockFile.leafInventory.filter((leaf) => leaf.sourceId !== sourceId),
          ...nextLeafs,
        ],
      };
      const committed = await this.commitPreparedSourceUpdate({
        sourceId,
        checkoutPath: lock.localPath,
        preparedCheckoutPath: prepared.data.checkoutPath,
        nextLockFile: candidateLockFile,
        ...(options.checkoutBackupPath ? { backupPath: options.checkoutBackupPath } : {}),
        retainBackup: options.retainCheckoutBackup ?? false,
      });
      if (!committed.ok) {
        hardFailures.push(...committed.errors);
        const failure = committed.errors[0]!;
        failed.push({ sourceId, code: failure.code, message: failure.message });
        warnings.push(...committed.warnings);
        warnings.push({ code: "SOURCE_UPDATE_FAILED", message: failure.message });
        continue;
      }

      if (source.kind === "git") {
        await discardGitUpdateCache({
          stateRoot: this.options.stateStore.rootPath,
          sourceId,
          ...(prepared.data.commitSha ? { commit: prepared.data.commitSha } : {}),
        });
      }
      appliedCheckoutCount += 1;
      nextLockFile = candidateLockFile;
      warnings.push(...committed.warnings);
      updated.push(diff);
    }

    if (appliedCheckoutCount === 0 && hardFailures.length > 0) {
      return fail(hardFailures, warnings);
    }

    const status: SourceUpdateResult["status"] = failed.length === 0
      ? "updated"
      : updated.length === 0
        ? "failed"
        : "partial";

    return ok({
      status,
      updated,
      ...(failed.length > 0 ? { failed } : {}),
      ...(precheckFallbackSourceIds.length > 0 ? { precheckFallbackSourceIds } : {}),
    }, warnings);
  }

  private async preflightSourceUpdates(
    state: StateStoreState,
    requestedIds: string[],
    explicitSelection: boolean,
  ): Promise<Result<SourceUpdateTarget[]>> {
    const targets: SourceUpdateTarget[] = [];
    for (const sourceId of requestedIds) {
      const source = state.manifest.sources.find((item) => item.id === sourceId);
      const lock = state.lockFile.sources[sourceId];
      if (!source || !lock) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }

      if (source.ownership === "external" || lock.ownership === "external") {
        if (explicitSelection) {
          return fail({
            code: "SOURCE_EXTERNAL",
            message: `Skills group '${sourceId}' is externally managed; use external status or external update.`,
          });
        }
        continue;
      }

      if (source.kind === "collection") {
        targets.push({ kind: "collection", sourceId });
        continue;
      }

      if (source.localMode === "live" || lock.localMode === "live") {
        targets.push({ kind: "live-local", source, lock });
        continue;
      }

      const ownership = await resolveManagedCheckoutOwnership({
        stateRoot: this.options.stateStore.rootPath,
        sourceKind: source.kind,
        sourceId,
        localPath: lock.localPath,
      });
      if (!ownership.ok) {
        return fail({
          code: "SOURCE_CHECKOUT_PATH_INVALID",
          message: `Refusing to update checkout with invalid managed path: ${lock.localPath}`,
        });
      }
      targets.push({ kind: "managed", source, lock });
    }

    return ok(targets);
  }

  private async commitPreparedSourceUpdate(input: {
    sourceId: string;
    checkoutPath: string;
    preparedCheckoutPath: string;
    nextLockFile: LockFile;
    backupPath?: string;
    retainBackup?: boolean;
  }): Promise<Result<void>> {
    const backupPath = input.backupPath ?? `${input.checkoutPath}.${process.pid}.${Date.now()}.backup`;
    let previousCheckoutMoved = false;
    let preparedCheckoutMoved = false;

    try {
      if (await pathExists(input.checkoutPath)) {
        await fs.rename(input.checkoutPath, backupPath);
        previousCheckoutMoved = true;
      }
      await ensureDir(path.dirname(input.checkoutPath));
      await fs.rename(input.preparedCheckoutPath, input.checkoutPath);
      preparedCheckoutMoved = true;
    } catch (error) {
      const rollbackError = await this.rollbackPreparedSourceUpdate({
        checkoutPath: input.checkoutPath,
        preparedCheckoutPath: input.preparedCheckoutPath,
        backupPath,
        previousCheckoutMoved,
        preparedCheckoutMoved,
      });
      const message = rollbackError
        ? `Unable to replace checkout for '${input.sourceId}': ${String(error)}; rollback failed: ${String(rollbackError)}`
        : `Unable to replace checkout for '${input.sourceId}': ${String(error)}`;
      return fail({
        code: rollbackError ? "SOURCE_UPDATE_ROLLBACK_FAILED" : "SOURCE_CHECKOUT_REPLACE_FAILED",
        message,
      });
    }

    try {
      await this.options.stateStore.writeLock(input.nextLockFile);
    } catch (error) {
      const rollbackError = await this.rollbackPreparedSourceUpdate({
        checkoutPath: input.checkoutPath,
        preparedCheckoutPath: input.preparedCheckoutPath,
        backupPath,
        previousCheckoutMoved,
        preparedCheckoutMoved,
      });
      const message = rollbackError
        ? `Unable to persist lock state for '${input.sourceId}': ${String(error)}; rollback failed: ${String(rollbackError)}`
        : `Unable to persist lock state for '${input.sourceId}': ${String(error)}`;
      return fail({
        code: rollbackError ? "SOURCE_UPDATE_ROLLBACK_FAILED" : "SOURCE_UPDATE_STATE_WRITE_FAILED",
        message,
      });
    }

    const warnings: Warning[] = [];
    if (!input.retainBackup) {
      try {
        await removePath(backupPath);
      } catch (error) {
        warnings.push({
          code: "SOURCE_CHECKOUT_BACKUP_CLEANUP_FAILED",
          message: `Updated '${input.sourceId}', but failed to remove checkout backup at ${backupPath}: ${String(error)}`,
        });
      }
    }
    return ok(undefined, warnings);
  }

  private async rollbackPreparedSourceUpdate(input: {
    checkoutPath: string;
    preparedCheckoutPath: string;
    backupPath: string;
    previousCheckoutMoved: boolean;
    preparedCheckoutMoved: boolean;
  }): Promise<unknown | undefined> {
    try {
      if (input.preparedCheckoutMoved) {
        await removePath(input.checkoutPath);
      } else {
        await removePath(input.preparedCheckoutPath).catch(() => {});
      }
      if (input.previousCheckoutMoved && await pathExists(input.backupPath)) {
        await fs.rename(input.backupPath, input.checkoutPath);
      }
      return undefined;
    } catch (error) {
      return error;
    }
  }

  async reconcileInventory(
    sourceIds?: string[],
    options: { force?: boolean } = {},
  ): Promise<Result<{ updatedSourceIds: string[] }>> {
    return this.withMutationLock(() => this.reconcileInventoryUnlocked(sourceIds, options));
  }

  private async reconcileInventoryUnlocked(
    sourceIds?: string[],
    options: { force?: boolean } = {},
  ): Promise<Result<{ updatedSourceIds: string[] }>> {
    const state = await this.options.stateStore.readState();
    const selectedIds = sourceIds?.length
      ? [...new Set(sourceIds)]
      : state.manifest.sources.map((source) => source.id);
    const nextManifest = {
      ...state.manifest,
      sources: [...state.manifest.sources],
      bindings: { ...state.manifest.bindings },
    };
    const nextLockFile: LockFile = {
      ...state.lockFile,
      sources: { ...state.lockFile.sources },
      leafInventory: [...state.lockFile.leafInventory],
      projections: [...state.lockFile.projections],
    };
    const updatedSourceIds: string[] = [];
    const warnings: Warning[] = [];

    for (const sourceId of selectedIds) {
      const source = nextManifest.sources.find((item) => item.id === sourceId);
      const currentLock = nextLockFile.sources[sourceId];
      if (!source || !currentLock) {
        continue;
      }

      if (source.ownership === "external" || currentLock.ownership === "external") {
        continue;
      }

      const checkoutKind = this.toCheckoutKind(source.kind);
      if (!checkoutKind) {
        continue;
      }

      const isLiveLocal = source.localMode === "live" || currentLock.localMode === "live";
      if (isLiveLocal && !(await pathExists(currentLock.localPath))) {
        if (currentLock.availability !== "missing") {
          nextLockFile.sources[sourceId] = {
            ...currentLock,
            localMode: "live",
            availability: "missing",
          };
          updatedSourceIds.push(sourceId);
        }
        continue;
      }

      const effectiveLocalMode = source.localMode ?? currentLock.localMode;
      const previousLeafs = nextLockFile.leafInventory.filter((leaf) => leaf.sourceId === sourceId);
      const snapshot = await this.options.checkoutService.buildUpdateSnapshot({
        kind: checkoutKind,
        ...(effectiveLocalMode ? { localMode: effectiveLocalMode } : {}),
        sourceId,
        locator: source.locator,
        displayName: source.displayName,
        checkoutPath: currentLock.localPath,
      });
      if (!snapshot.ok) {
        return fail(snapshot.errors, [...warnings, ...snapshot.warnings]);
      }
      warnings.push(...snapshot.warnings);

      const nextLeafs = await Promise.all(
        snapshot.data.leafs.map((leaf) => this.toLeafRecord(leaf, sourceId, currentLock.localPath)),
      );
      const leafIdsChanged =
        JSON.stringify(currentLock.leafIds) !== JSON.stringify(nextLeafs.map((leaf) => leaf.id));
      const leafInventoryChanged = JSON.stringify(previousLeafs) !== JSON.stringify(nextLeafs);
      const currentCommit = "commit" in currentLock.revision
        ? currentLock.revision.commit
        : undefined;
      const revisionChanged =
        currentCommit !== snapshot.data.commitSha ||
        currentLock.revision.capturedAt.length === 0;
      const availabilityChanged = isLiveLocal && currentLock.availability !== "available";

      if (!options.force && !leafIdsChanged && !leafInventoryChanged && !revisionChanged && !availabilityChanged) {
        continue;
      }

      nextLockFile.sources[sourceId] = {
        ...currentLock,
        ...(isLiveLocal ? { localMode: "live" as const, availability: "available" as const } : {}),
        ...((snapshot.data.duplicateLeafs?.length ?? 0) > 0
          ? { duplicateLeafs: snapshot.data.duplicateLeafs }
          : {}),
        revision: {
          ...currentLock.revision,
          ...(snapshot.data.commitSha ? { commit: snapshot.data.commitSha } : {}),
          capturedAt: new Date().toISOString(),
        },
        leafIds: nextLeafs.map((leaf) => leaf.id),
      };
      nextLockFile.leafInventory = [
        ...nextLockFile.leafInventory.filter((leaf) => leaf.sourceId !== sourceId),
        ...nextLeafs,
      ];

      const nextLeafIdSet = new Set(nextLeafs.map((leaf) => leaf.id));
      const binding = nextManifest.bindings[sourceId];
      if (binding?.selectionMode === "selected") {
        nextManifest.bindings[sourceId] = {
          ...binding,
          selectedLeafIds: binding.selectedLeafIds.filter((leafId) => nextLeafIdSet.has(leafId)),
        };
      }

      updatedSourceIds.push(sourceId);
    }

    if (updatedSourceIds.length > 0) {
      await this.options.stateStore.writeState({
        ...state,
        manifest: nextManifest,
        lockFile: nextLockFile,
      });
    }

    return ok({ updatedSourceIds }, warnings);
  }

  private toCheckoutKind(kind: SourceKind): SourceCheckoutKind | undefined {
    switch (kind) {
      case "clawhub":
        return "git";
      case "git":
      case "local":
        return kind;
      case "collection":
        return undefined;
    }
  }

  private mapSourceKind(kind: PreparedSourceCheckout["kind"]): SourceManifestRecord["kind"] {
    return kind;
  }

  private readLockedCommitSha(revision: SourceRevision): string | undefined {
    return "commit" in revision ? revision.commit : undefined;
  }

  private async inspectCheckoutIntegrity(
    lock: LockFile["sources"][string],
    leafInventory: LeafRecord[],
  ): Promise<{ repairReason?: SourceRepairReason }> {
    if (!(await pathExists(lock.localPath))) {
      return { repairReason: "missing-checkout" };
    }

    const sourceLeafs = leafInventory.filter((leaf) => leaf.sourceId === lock.sourceId);
    for (const leaf of sourceLeafs) {
      const leafPath = path.resolve(lock.localPath, leaf.relativePath);
      const relativeLeafPath = path.relative(lock.localPath, leafPath);
      if (relativeLeafPath.startsWith("..") || path.isAbsolute(relativeLeafPath)) {
        return { repairReason: "content-drift" };
      }
      if (!(await pathExists(path.join(leafPath, "SKILL.md")))) {
        return { repairReason: "missing-skill-file" };
      }
      try {
        if (await hashDirectory(leafPath, { symlinkPolicy: "preserve-safe" }) !== leaf.contentHash) {
          return { repairReason: "content-drift" };
        }
      } catch {
        return { repairReason: "content-drift" };
      }
    }

    return {};
  }

  private async mapConcurrent<T, R>(
    items: readonly T[],
    concurrency: number,
    worker: (item: T, index: number) => Promise<R>,
  ): Promise<R[]> {
    if (items.length === 0) return [];
    const limit = Math.max(1, Math.min(concurrency, items.length));
    const results = new Array<R>(items.length);
    let nextIndex = 0;
    await Promise.all(Array.from({ length: limit }, async () => {
      while (nextIndex < items.length) {
        const currentIndex = nextIndex;
        nextIndex += 1;
        results[currentIndex] = await worker(items[currentIndex]!, currentIndex);
      }
    }));
    return results;
  }

  private emptyUpdateResult(sourceId: string): SourceUpdateResultItem {
    return {
      sourceId,
      changed: false,
      addedLeafIds: [],
      removedLeafIds: [],
      invalidatedLeafIds: [],
      diffs: [],
    };
  }

  private buildSourceUpdateDiff(
    sourceId: string,
    previousLeafs: LeafRecord[],
    nextLeafs: LeafRecord[],
    invalidLeafs: Array<{ path: string; reason: string }>,
  ): SourceUpdateResultItem {
    const previousById = new Map(previousLeafs.map((leaf) => [leaf.id, leaf]));
    const nextById = new Map(nextLeafs.map((leaf) => [leaf.id, leaf]));
    const invalidPaths = new Set(invalidLeafs.map((leaf) => leaf.path));
    const diffs: SourceUpdateDiff[] = [];

    for (const previous of previousLeafs) {
      const next = nextById.get(previous.id);
      if (!next) {
        diffs.push({
          kind: invalidPaths.has(previous.relativePath) ? "invalidated" : "removed",
          sourceId,
          leafId: previous.id,
          relativePath: previous.relativePath,
          contentHash: previous.contentHash,
        });
        continue;
      }

      if (next.contentHash !== previous.contentHash) {
        diffs.push({
          kind: "changed",
          sourceId,
          leafId: next.id,
          relativePath: next.relativePath,
          contentHash: next.contentHash,
          previousLeafId: previous.id,
          previousRelativePath: previous.relativePath,
          previousContentHash: previous.contentHash,
        });
      }
    }

    for (const next of nextLeafs) {
      if (previousById.has(next.id)) {
        continue;
      }
      diffs.push({
        kind: "added",
        sourceId,
        leafId: next.id,
        relativePath: next.relativePath,
        contentHash: next.contentHash,
      });
    }

    return {
      sourceId,
      changed: diffs.length > 0,
      addedLeafIds: diffs.filter((diff) => diff.kind === "added").map((diff) => diff.leafId),
      removedLeafIds: diffs.filter((diff) => diff.kind === "removed").map((diff) => diff.leafId),
      invalidatedLeafIds: diffs.filter((diff) => diff.kind === "invalidated").map((diff) => diff.leafId),
      diffs,
    };
  }

  private async toLeafRecord(
    leaf: LeafRecord,
    sourceId: string,
    checkoutPath: string,
    contentCheckoutPath = checkoutPath,
  ): Promise<LeafRecord> {
    const absolutePath = path.join(checkoutPath, leaf.relativePath);
    const contentPath = path.join(contentCheckoutPath, leaf.relativePath);
    return {
      id: `${sourceId}:${leaf.relativePath}`,
      sourceId,
      relativePath: leaf.relativePath,
      linkName: leaf.linkName,
      title: leaf.title ?? leaf.name ?? leaf.linkName,
      description: leaf.description ?? "",
      ...(leaf.author ? { author: leaf.author } : {}),
      absolutePath,
      skillFilePath: path.join(absolutePath, "SKILL.md"),
      contentHash: await hashDirectory(contentPath, { symlinkPolicy: "preserve-safe" }),
      selectors: {
        aliases: [leaf.id, leaf.relativePath].filter((value, index, values) =>
          value && values.indexOf(value) === index
        ),
      },
      valid: leaf.valid,
      diagnostics: (leaf.diagnostics ?? []).map((diagnostic) => ({ ...diagnostic })),
    };
  }
}

function isStateWriteRollbackFailure(
  error: unknown,
): error is {
  code: "STATE_WRITE_ROLLBACK_FAILED";
  details?: {
    writeError?: unknown;
    rollbackErrors?: unknown;
    authorityMayContainNewState?: unknown;
  };
} {
  return typeof error === "object"
    && error !== null
    && "code" in error
    && error.code === "STATE_WRITE_ROLLBACK_FAILED";
}

function formatStateWriteRollbackFailure(error: {
  details?: { writeError?: unknown; rollbackErrors?: unknown };
}): string {
  const writeError = error.details?.writeError;
  const rollbackErrors = error.details?.rollbackErrors;
  return [
    writeError === undefined ? undefined : `write error: ${String(writeError)}`,
    Array.isArray(rollbackErrors)
      ? `rollback errors: ${rollbackErrors.map(String).join("; ")}`
      : rollbackErrors === undefined
      ? undefined
      : `rollback error: ${String(rollbackErrors)}`,
  ].filter((part): part is string => Boolean(part)).join(". ") || "details unavailable";
}

function createSourceRevision(
  provider: SourceManifestRecord["kind"],
  commit: string | undefined,
  capturedAt: string,
): SourceRevision {
  switch (provider) {
    case "git":
    case "clawhub":
      return {
        provider,
        ...(commit ? { commit } : {}),
        capturedAt,
      };
    case "local":
      return { provider, capturedAt };
    case "collection":
      return { provider, capturedAt };
  }
}
