import { randomUUID } from "node:crypto";
import path from "node:path";
import type {
  Diagnostic,
  LeafRecord,
  LockFile,
  LocalChangeEvidence,
  Result,
  SourceManifestRecord,
  SourceRevision,
  SourceUpdateDiff,
  UpdateCheckItem,
  UpdateCheckResult,
  Warning,
} from "@skill-flow/domain/types";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import {
  hashDirectory,
  pathExists,
  removePath,
} from "@skill-flow/integration/utils/fs";
import { git } from "@skill-flow/integration/utils/git";
import { fail, ok } from "@skill-flow/integration/utils/result";
import type { SourceCheckoutService } from "./source-checkout-service.js";

export type SourceUpdateCheckOptions = {
  sourceIds?: string[];
  projectIds?: string[];
  includeExternal?: boolean;
  forceScan?: boolean;
  /** When false, return the check result without writing the rebuildable update-check cache. */
  persistCache?: boolean;
};

export type SourceUpdateCheckServiceOptions = {
  stateStore: StateStore;
  checkoutService: SourceCheckoutService;
  cacheStore: UpdateCheckCacheStore;
};

export class SourceUpdateCheckService {
  constructor(private readonly options: SourceUpdateCheckServiceOptions) {}

  async check(options: SourceUpdateCheckOptions = {}): Promise<Result<UpdateCheckResult>> {
    const state = await this.options.stateStore.readStateReadonly();
    if (!state) {
      return fail({ code: "STATE_NOT_INITIALIZED", message: "SkillFlow state is not initialized." });
    }

    if (options.persistCache === false) return this.checkSources(state, options);

    let workspace: string;
    try {
      workspace = await this.options.cacheStore.createWorkspace();
    } catch (error) {
      return fail({ code: "UPDATE_CHECK_FAILED", message: `Cannot prepare update check workspace: ${String(error)}` });
    }
    try {
      return await this.checkSources(state, options, workspace);
    } finally {
      await removePath(workspace).catch(() => {});
    }
  }

  private async checkSources(
    state: StateStoreState,
    options: SourceUpdateCheckOptions,
    workspace?: string,
  ): Promise<Result<UpdateCheckResult>> {
    const requested = options.sourceIds?.length ? new Set(options.sourceIds) : undefined;
    const sources = state.manifest.sources.filter((source) => {
      if (requested && !requested.has(source.id)) return false;
      if (source.ownership === "external" && !options.includeExternal) return false;
      return source.kind !== "collection";
    });
    const checkedAt = new Date().toISOString();
    const items: UpdateCheckItem[] = [];
    const warnings: Warning[] = [];

    for (const source of sources) {
      const item = await this.checkSource(source, state, options, workspace).catch((error): UpdateCheckItem => ({
        sourceId: source.id,
        status: "check-failed",
        added: [],
        removed: [],
        changed: [],
        localChanges: [],
        affectedProjections: [],
        checkedAt,
        diagnostics: [{
          code: "UPDATE_CHECK_FAILED",
          message: `Unable to check source '${source.id}': ${String(error)}`,
          retryable: true,
        }],
      }));
      items.push(item);
      if (options.persistCache !== false) {
        await this.options.cacheStore.write(source.id, { checkedAt: item.checkedAt, status: this.statusForItems([item]), items: [item], warnings: [] });
      }
      warnings.push(...item.diagnostics.filter((diagnostic) => diagnostic.retryable).map((diagnostic) => ({
        code: diagnostic.code,
        message: diagnostic.message,
      })));
    }

    return ok({
      checkedAt,
      status: this.statusForItems(items),
      items,
      warnings,
    }, warnings);
  }

  private async checkSource(
    source: SourceManifestRecord,
    state: StateStoreState,
    options: SourceUpdateCheckOptions,
    workspace?: string,
  ): Promise<UpdateCheckItem> {
    const checkedAt = new Date().toISOString();
    const lock = state.lockFile.sources[source.id];
    if (!lock) {
      return {
        sourceId: source.id,
        status: "check-failed",
        added: [],
        removed: [],
        changed: [],
        localChanges: [],
        affectedProjections: [],
        checkedAt,
        diagnostics: [{ code: "SOURCE_LOCK_MISSING", message: `No lock record exists for source '${source.id}'.` }],
      };
    }
    if (source.ownership === "external") {
      return {
        sourceId: source.id,
        status: "unsupported",
        currentRevision: lock.revision,
        added: [],
        removed: [],
        changed: [],
        localChanges: [],
        affectedProjections: [],
        checkedAt,
        diagnostics: [{ code: "EXTERNAL_SOURCE_CHECK_UNSUPPORTED", message: "External sources use the external-status lifecycle." }],
      };
    }

    const existingSources = state.manifest.sources.map((candidate) => ({
      id: candidate.id,
      kind: candidate.kind,
      locator: candidate.locator,
      displayName: candidate.displayName,
    }));
    const prepared = await this.options.checkoutService.prepareSourceCheckout(source.locator, {
      ...(workspace ? { checkoutPath: path.join(workspace, `.check-${process.pid}-${randomUUID()}`) } : {}),
      options: {
        sourceIdOverride: source.id,
        ...(source.requestedPath ? { path: source.requestedPath } : {}),
      },
      existingSources,
      suffix: "check",
      allowEmptyLeafs: true,
    });
    if (!prepared.ok) {
      return {
        sourceId: source.id,
        status: "check-failed",
        currentRevision: lock.revision,
        added: [],
        removed: [],
        changed: [],
        localChanges: [],
        affectedProjections: [],
        checkedAt,
        diagnostics: prepared.errors.map((error) => ({ code: error.code, message: error.message, retryable: true })),
      };
    }

    try {
      const oldLeafs = state.lockFile.leafInventory.filter((leaf) => leaf.sourceId === source.id);
      const diff = diffSourceInventories(source.id, oldLeafs, prepared.data.leafs);
      const localChanges = await this.findLocalChanges(
        source.id,
        lock.localPath,
        oldLeafs,
        state.lockFile,
        state.lockFile.projections,
        options.projectIds,
      );
      const affectedProjections = state.lockFile.projections
        .filter((projection) => projection.sourceId === source.id && projection.status === "active")
        .filter((projection) => !options.projectIds?.length || !projection.projectId || options.projectIds.includes(projection.projectId));
      const diagnostics: Diagnostic[] = [...prepared.warnings.map((warning) => ({ code: warning.code, message: warning.message }))];
      const hasRemoved = diff.removed.length > 0;
      const hasChanges = diff.added.length > 0 || diff.removed.length > 0 || diff.changed.length > 0;
      const status: UpdateCheckItem["status"] = localChanges.length > 0
        ? "changed-here"
        : hasRemoved
          ? "upstream-removed"
          : hasChanges || options.forceScan
            ? "update-available"
            : "up-to-date";

      const upstreamRevision = this.revisionForPrepared(source.kind, prepared.data);
      return {
        sourceId: source.id,
        status,
        currentRevision: lock.revision,
        upstreamRevision,
        added: diff.added,
        removed: diff.removed,
        changed: diff.changed,
        localChanges,
        affectedProjections,
        preparationId: path.basename(prepared.data.checkoutPath),
        checkedAt,
        diagnostics,
      };
    } finally {
      await removePath(prepared.data.checkoutPath).catch(() => {});
    }
  }

  private async findLocalChanges(
    sourceId: string,
    checkoutPath: string,
    leafs: LeafRecord[],
    lockFile: LockFile,
    projections: StateStoreState["lockFile"]["projections"],
    projectIds?: string[],
  ): Promise<LocalChangeEvidence[]> {
    const detectedAt = new Date().toISOString();
    const localChanges: LocalChangeEvidence[] = [];
    const sourceLeaf = leafs[0];
    if (sourceLeaf && await pathExists(checkoutPath)) {
      const lock = lockFile.sources[sourceId];
      if (!lock) return localChanges;
      let drifted = false;
      if (lock.revision.provider === "git") {
        try {
          drifted = Boolean(await git(["status", "--porcelain"], { cwd: checkoutPath }));
        } catch {
          drifted = false;
        }
      } else if (lock.revision.provider === "local" && lock.revision.contentHash) {
        drifted = await hashDirectory(checkoutPath, { symlinkPolicy: "preserve-safe" }) !== lock.revision.contentHash;
      }
      if (drifted) {
        let baselineHash = sourceLeaf.contentHash;
        if (lock.revision.provider === "git" || lock.revision.provider === "clawhub") {
          baselineHash = lock.revision.commit ?? baselineHash;
        } else if (lock.revision.provider === "local") {
          baselineHash = lock.revision.contentHash ?? baselineHash;
        }
        localChanges.push({
          scope: "source-checkout",
          path: checkoutPath,
          baselineHash,
          currentHash: sourceLeaf.contentHash,
          sourceId,
          leafId: sourceLeaf.id,
          detectedAt,
        });
      }
    }

    for (const projection of projections.filter((candidate) => candidate.sourceId === sourceId && candidate.strategy === "copy" && candidate.status === "active")) {
      if (projection.projectId && projectIds?.length && !projectIds.includes(projection.projectId)) continue;
      const currentHash = await hashDirectory(projection.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
      if (currentHash === projection.contentHash) continue;
      localChanges.push({
        scope: projection.projectId ? "project-target" : "global-target",
        path: projection.targetPath,
        baselineHash: projection.contentHash,
        ...(currentHash ? { currentHash } : {}),
        sourceId,
        leafId: projection.leafId,
        target: projection.target,
        detectedAt,
      });
    }
    return localChanges;
  }

  private revisionForPrepared(kind: SourceManifestRecord["kind"], prepared: { commitSha?: string; contentHash?: string }): SourceRevision {
    const capturedAt = new Date().toISOString();
    if (kind === "git") return { provider: "git", ...(prepared.commitSha ? { commit: prepared.commitSha } : {}), capturedAt };
    if (kind === "clawhub") return { provider: "clawhub", ...(prepared.contentHash ? { commit: prepared.contentHash } : {}), capturedAt };
    if (kind === "local") return { provider: "local", ...(prepared.contentHash ? { contentHash: prepared.contentHash } : {}), capturedAt };
    return { provider: "collection", capturedAt };
  }

  private statusForItems(items: UpdateCheckItem[]): UpdateCheckResult["status"] {
    if (items.length === 0) return "up-to-date";
    if (items.every((item) => item.status === "check-failed")) return "failed";
    if (items.some((item) => item.status === "check-failed")) return "partial";
    if (items.some((item) => item.status !== "up-to-date")) return "updates-available";
    return "up-to-date";
  }
}

export function diffSourceInventories(
  sourceId: string,
  previous: LeafRecord[],
  current: LeafRecord[],
): { added: SourceUpdateDiff[]; removed: SourceUpdateDiff[]; changed: SourceUpdateDiff[] } {
  const previousByIdentity = new Map(previous.map((leaf) => [leafIdentity(leaf), leaf]));
  const currentByIdentity = new Map(current.map((leaf) => [leafIdentity(leaf), leaf]));
  const added: SourceUpdateDiff[] = [];
  const removed: SourceUpdateDiff[] = [];
  const changed: SourceUpdateDiff[] = [];

  for (const leaf of current) {
    const old = previousByIdentity.get(leafIdentity(leaf));
    if (!old) {
      added.push({ kind: "added", sourceId, leafId: leaf.id, relativePath: leaf.relativePath, contentHash: leaf.contentHash, current: leaf });
      continue;
    }
    if (old.relativePath !== leaf.relativePath) {
      changed.push({ kind: "moved", sourceId, leafId: leaf.id, relativePath: leaf.relativePath, previousLeafId: old.id, previousRelativePath: old.relativePath, current: leaf, previous: old });
    } else if (old.contentHash !== leaf.contentHash || old.valid !== leaf.valid) {
      changed.push({ kind: leaf.valid ? "changed" : "invalidated", sourceId, leafId: leaf.id, relativePath: leaf.relativePath, contentHash: leaf.contentHash, previousContentHash: old.contentHash, current: leaf, previous: old });
    }
  }
  for (const leaf of previous) {
    if (!currentByIdentity.has(leafIdentity(leaf))) {
      removed.push({ kind: "removed", sourceId, leafId: leaf.id, previousRelativePath: leaf.relativePath, previousContentHash: leaf.contentHash, previous: leaf });
    }
  }
  return { added, removed, changed };
}

function leafIdentity(leaf: LeafRecord): string {
  return leaf.selectors?.providerSkillId || leaf.id;
}
