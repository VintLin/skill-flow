import fs from "node:fs/promises";
import path from "node:path";
import type {
  DeploymentAction,
  DeploymentTargetId,
  LockFile,
  ProjectionRecord,
  Result,
} from "@skill-flow/domain/types";
import type { ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import {
  copyDirectory,
  createSymlink,
  ensureDir,
  isPathInside,
  pathExists,
  removePath,
} from "@skill-flow/integration/utils/fs";
import { ok } from "@skill-flow/integration/utils/result";

export type DeploymentApplierOptions = {
  adapters?: ChannelAdapter[];
  trustedTargetRoots?: Partial<Record<DeploymentTargetId, string>>;
};

export class DeploymentApplier {
  private readonly adapters: ChannelAdapter[];
  private readonly trustedTargetRoots: Partial<Record<DeploymentTargetId, string>>;

  constructor(options: ChannelAdapter[] | DeploymentApplierOptions = {}) {
    if (Array.isArray(options)) {
      this.adapters = options;
      this.trustedTargetRoots = {};
      return;
    }

    this.adapters = options.adapters ?? [];
    this.trustedTargetRoots = options.trustedTargetRoots ?? {};
  }

  async applyPlan(
    lockFile: LockFile,
    actions: DeploymentAction[],
  ): Promise<Result<{ applied: DeploymentAction[] }>> {
    const applied: DeploymentAction[] = [];
    const actionableTargets = new Set(
      actions.filter((action) => action.kind !== "noop").map((action) => action.target),
    );
    if (actionableTargets.size === 0) {
      return ok({ applied });
    }
    const targetRoots = await this.resolveTrustedTargetRoots(actionableTargets);

    const projectionsByKey = new Map<string, ProjectionRecord>();
    const activeKeysByTargetPath = new Map<string, Set<string>>();
    for (const projection of lockFile.projections) {
      const key = this.projectionKey(projection);
      projectionsByKey.set(key, projection);
      if (projection.status === "active") {
        this.addActivePathIndex(activeKeysByTargetPath, projection.targetPath, key);
      }
    }

    const plannedActionByKey = new Map<string, DeploymentAction>();
    for (const action of actions) {
      plannedActionByKey.set(this.projectionKey(action), action);
    }

    const ensuredDirs = new Set<string>();
    const ensureDirOnce = async (dirPath: string): Promise<void> => {
      if (ensuredDirs.has(dirPath)) return;
      await ensureDir(dirPath);
      ensuredDirs.add(dirPath);
    };

    try {
      for (const action of actions) {
        if (action.kind === "noop") {
          continue;
        }

        this.assertManagedTargetPath(
          action.target,
          action.targetPath,
          targetRoots,
          action.kind === "remove" ? action.targetRootPath : undefined,
        );

        if (action.kind === "blocked") {
          this.upsertIndexedProjection(projectionsByKey, activeKeysByTargetPath, action, "blocked");
          applied.push(action);
          continue;
        }

        if (action.kind === "remove") {
          if (
            (await pathExists(action.targetPath)) &&
            !this.hasPersistentOwnerForPath(activeKeysByTargetPath, plannedActionByKey, action)
          ) {
            await removePath(action.targetPath);
          }
          this.upsertIndexedProjection(projectionsByKey, activeKeysByTargetPath, action, "removed");
          applied.push(action);
          continue;
        }

        await ensureDirOnce(path.dirname(action.targetPath));
        if (
          action.previousTargetPath &&
          action.previousTargetPath !== action.targetPath &&
          (await pathExists(action.previousTargetPath))
        ) {
          this.assertManagedTargetPath(
            action.target,
            action.previousTargetPath,
            targetRoots,
            action.previousTargetRootPath,
          );
          if (!this.hasPersistentOwnerForPath(activeKeysByTargetPath, plannedActionByKey, action, action.previousTargetPath)) {
            await removePath(action.previousTargetPath);
          }
        }

        if (
          action.relocateExternalToTargetPath &&
          (await pathExists(action.targetPath))
        ) {
          this.assertManagedTargetPath(
            action.target,
            action.relocateExternalToTargetPath,
            targetRoots,
          );
          await ensureDirOnce(path.dirname(action.relocateExternalToTargetPath));
          await fs.rename(action.targetPath, action.relocateExternalToTargetPath);
        }

        if (
          action.kind === "update" &&
          !action.relocateExternalToTargetPath &&
          await pathExists(action.targetPath)
        ) {
          await removePath(action.targetPath);
        }

        if (
          action.strategy === "symlink" &&
          !action.relocateExternalToTargetPath &&
          (await this.isExactSymlink(action.targetPath, action.sourcePath))
        ) {
          this.upsertIndexedProjection(projectionsByKey, activeKeysByTargetPath, action, "active");
          applied.push(action);
          continue;
        }

        if (action.strategy === "symlink") {
          await createSymlink(action.sourcePath, action.targetPath);
        } else {
          await copyDirectory(action.sourcePath, action.targetPath);
        }

        this.upsertIndexedProjection(projectionsByKey, activeKeysByTargetPath, action, "active");
        applied.push(action);
      }
    } finally {
      lockFile.projections = [...projectionsByKey.values()];
    }

    return ok({ applied });
  }

  private async isExactSymlink(targetPath: string, sourcePath: string): Promise<boolean> {
    try {
      const stats = await fs.lstat(targetPath);
      if (!stats.isSymbolicLink()) {
        return false;
      }

      const linked = await fs.readlink(targetPath);
      return path.resolve(path.dirname(targetPath), linked) === path.resolve(sourcePath);
    } catch {
      return false;
    }
  }

  private hasPersistentOwnerForPath(
    activeKeysByTargetPath: ReadonlyMap<string, Set<string>>,
    plannedActionByKey: ReadonlyMap<string, DeploymentAction>,
    action: DeploymentAction,
    targetPath = action.targetPath,
  ): boolean {
    const keys = activeKeysByTargetPath.get(targetPath);
    if (!keys || keys.size === 0) {
      return false;
    }
    const selfKey = this.projectionKey(action);
    for (const key of keys) {
      if (key === selfKey) {
        continue;
      }
      if (plannedActionByKey.get(key)?.kind !== "remove") {
        return true;
      }
    }
    return false;
  }

  private projectionKey(item: Pick<ProjectionRecord, "projectId" | "sourceId" | "leafId" | "target">): string {
    return `${item.projectId ?? ""}\0${item.sourceId}\0${item.leafId}\0${item.target}`;
  }

  private addActivePathIndex(
    index: Map<string, Set<string>>,
    targetPath: string,
    key: string,
  ): void {
    let set = index.get(targetPath);
    if (!set) {
      set = new Set();
      index.set(targetPath, set);
    }
    set.add(key);
  }

  private removeActivePathIndex(
    index: Map<string, Set<string>>,
    targetPath: string,
    key: string,
  ): void {
    const set = index.get(targetPath);
    if (!set) {
      return;
    }
    set.delete(key);
    if (set.size === 0) {
      index.delete(targetPath);
    }
  }

  private async resolveTrustedTargetRoots(
    targets: ReadonlySet<DeploymentTargetId>,
  ): Promise<Map<DeploymentTargetId, string>> {
    const detectedRoots = await Promise.all(
      this.adapters.filter((adapter) => targets.has(adapter.target)).map(async (adapter) => {
        const detection = await adapter.detect();
        return [adapter.target, detection.rootPath] as const;
      }),
    );
    const explicitRoots = Object.entries(this.trustedTargetRoots).filter(
      (entry): entry is [DeploymentTargetId, string] =>
        targets.has(entry[0] as DeploymentTargetId) && Boolean(entry[1]),
    );

    return new Map([...detectedRoots, ...explicitRoots]);
  }

  private upsertIndexedProjection(
    projectionsByKey: Map<string, ProjectionRecord>,
    activeKeysByTargetPath: Map<string, Set<string>>,
    action: DeploymentAction,
    status: ProjectionRecord["status"],
  ): void {
    const key = this.projectionKey(action);
    const previous = projectionsByKey.get(key);
    if (previous?.status === "active") {
      this.removeActivePathIndex(activeKeysByTargetPath, previous.targetPath, key);
    }

    const nextProjection: ProjectionRecord = {
      ...(action.projectId ? { projectId: action.projectId } : {}),
      target: action.target,
      sourceId: action.sourceId,
      leafId: action.leafId,
      targetPath: action.targetPath,
      ...(action.targetRootPath ? { targetRootPath: action.targetRootPath } : {}),
      strategy: action.strategy,
      contentHash: action.contentHash,
      status,
      updatedAt: new Date().toISOString(),
    };

    projectionsByKey.delete(key);
    projectionsByKey.set(key, nextProjection);
    if (status === "active") {
      this.addActivePathIndex(activeKeysByTargetPath, nextProjection.targetPath, key);
    }
  }

  private assertManagedTargetPath(
    target: DeploymentAction["target"],
    targetPath: string,
    targetRoots: Map<DeploymentAction["target"], string>,
    explicitRootPath?: string,
  ) {
    const currentRoot = targetRoots.get(target);
    if (!currentRoot) {
      throw new Error(`Managed target root is unavailable for ${target}.`);
    }
    const roots = [explicitRootPath, currentRoot]
      .filter((value): value is string => Boolean(value));

    if (!roots.some((rootPath) => isPathInside(rootPath, targetPath))) {
      throw new Error(`Refusing to modify path outside managed root for ${target}: ${targetPath}`);
    }
  }
}
