import fs from "node:fs/promises";
import path from "node:path";
import type {
  DeploymentAction,
  DeploymentPlan,
  LeafRecord,
  LockFile,
  ManifestFile,
  ProjectionRecord,
  Result,
  SkillLeafId,
  Warning,
} from "@skill-flow/domain/types";
import type { ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import {
  buildProjectedSkillNameCandidates,
  getHostedGitOwner,
} from "@skill-flow/integration/utils/naming";
import { hashDirectory, isPathInside } from "@skill-flow/integration/utils/fs";
import { fail, ok } from "@skill-flow/integration/utils/result";
import { parseSkillFrontmatter } from "./skill-frontmatter.js";

export class DeploymentPlanner {
  private readonly detectionByTarget = new Map<
    ChannelAdapter["target"],
    ReturnType<ChannelAdapter["detect"]>
  >();

  constructor(
    private readonly adapters: ChannelAdapter[],
    private readonly projectedLinkNamesByTarget: ReadonlyMap<ChannelAdapter["target"], ReadonlyMap<string, string>> = new Map(),
    private readonly protectedExternalPaths: readonly string[] = [],
    private readonly routerDirectLeafIdsByTarget: ReadonlyMap<string, ReadonlySet<string>> = new Map(),
    private readonly absorbLeafByPhysicalPath?: ReadonlyMap<string, string>,
  ) {}

  async planForSource(
    sourceId: string,
    manifest: ManifestFile,
    lockFile: LockFile,
  ): Promise<Result<DeploymentPlan>> {
    const sourceLock = lockFile.sources[sourceId];
    if (!sourceLock) {
      return fail({
        code: "SOURCE_LOCK_MISSING",
        message: `${sourceId} is missing from current lock sources.`,
      });
    }

    const realpathCache = new Map<string, Promise<string>>();
    const binding = manifest.bindings[sourceId];
    const sourceLeafs = this.resolveSourceLeafs(sourceLock.leafIds, lockFile);
    const activeProjectionsByPhysicalPath = await this.getActiveProjectionsByPhysicalPath(
      lockFile.projections,
      realpathCache,
    );
    const previousProjections = lockFile.projections.filter(
      (projection) => projection.sourceId === sourceId && projection.status === "active",
    );
    const source = manifest.sources.find((item) => item.id === sourceId);
    const actions: DeploymentAction[] = [];
    const warnings: Warning[] = [];

    const targetPlans = await Promise.all(this.adapters.map(async (adapter) => {
      const detection = await this.detectOnce(adapter);
      const desiredLeafIds = this.resolveDesiredLeafIds(adapter.target, binding, sourceLock.leafIds);
      return this.planTarget(
        sourceId,
        adapter,
        detection.available,
        detection.rootPath,
        detection.reason,
        desiredLeafIds,
        sourceLeafs,
        previousProjections,
        activeProjectionsByPhysicalPath,
        realpathCache,
        {
          id: sourceId,
          displayName: source?.displayName ?? sourceId,
          author: getHostedGitOwner(source?.locator ?? ""),
        },
      );
    }));
    for (const plannedForTarget of targetPlans) {
      actions.push(...plannedForTarget.actions);
      warnings.push(...plannedForTarget.warnings);
    }

    return ok({
      actions,
      warnings,
      blocked: actions.filter((action) => action.kind === "blocked"),
    });
  }

  private detectOnce(adapter: ChannelAdapter): ReturnType<ChannelAdapter["detect"]> {
    const cached = this.detectionByTarget.get(adapter.target);
    if (cached) {
      return cached;
    }
    const detection = adapter.detect();
    this.detectionByTarget.set(adapter.target, detection);
    return detection;
  }

  private resolveDesiredLeafIds(
    target: ChannelAdapter["target"],
    binding: ManifestFile["bindings"][string] | undefined,
    sourceLeafIds: SkillLeafId[],
  ): Set<SkillLeafId> {
    if (!binding?.enabledTargets.includes(target)) {
      return new Set();
    }

    if (binding.selectionMode === "all") {
      return new Set(sourceLeafIds);
    }

    return new Set(binding.selectedLeafIds);
  }

  private resolveSourceLeafs(
    sourceLeafIds: SkillLeafId[],
    lockFile: LockFile,
  ): LeafRecord[] {
    const leafById = new Map(lockFile.leafInventory.map((leaf) => [leaf.id, leaf]));
    return sourceLeafIds
      .map((leafId) => leafById.get(leafId))
      .filter((leaf): leaf is LeafRecord => Boolean(leaf));
  }

  private async planTarget(
    sourceId: string,
    adapter: ChannelAdapter,
    targetAvailable: boolean,
    rootPath: string,
    unavailableReason: string | undefined,
    desiredLeafIds: Set<SkillLeafId>,
    sourceLeafs: LeafRecord[],
    previousProjections: ProjectionRecord[],
    activeProjectionsByPhysicalPath: ReadonlyMap<string, ProjectionRecord[]>,
    realpathCache: Map<string, Promise<string>>,
    sourceRef: { id: string; displayName: string; author?: string | undefined },
  ): Promise<DeploymentPlan> {
    const actions: DeploymentAction[] = [];
    const warnings: Warning[] = [];
    const directLeafIds = this.routerDirectLeafIdsByTarget.get(adapter.target);
    const desiredLeafs = sourceLeafs.filter((leaf) =>
      desiredLeafIds.has(leaf.id) && (!directLeafIds || directLeafIds.has(leaf.id))
    );
    const desiredLeafIdSet = new Set(desiredLeafs.map((leaf) => leaf.id));
    const projectionsForTarget = previousProjections.filter(
      (projection) => projection.target === adapter.target,
    );
    const previousByLeafId = new Map(
      projectionsForTarget.map((projection) => [projection.leafId, projection]),
    );
    const availableLeafIds = new Set(sourceLeafs.map((leaf) => leaf.id));
    const missingDesiredLeafIds = [...desiredLeafIds].filter(
      (leafId) => !availableLeafIds.has(leafId),
    );

    for (const missingLeafId of missingDesiredLeafIds) {
      const existing = previousByLeafId.get(missingLeafId);
      warnings.push({
        code: "MISSING_LEAF_SELECTION",
        message: `${missingLeafId} no longer exists in source inventory.`,
      });
      if (existing) {
        actions.push(this.removeAction(sourceId, existing, "Selected leaf no longer exists in source inventory."));
      }
    }

    const resolvedTargetRootPath = desiredLeafs.length > 0
      ? await this.resolveCachedRealpath(rootPath, realpathCache)
      : path.resolve(rootPath);

    for (const leaf of desiredLeafs) {
      const existing = previousByLeafId.get(leaf.id);
      // Only a verified scan may reclaim a foreign path. Normal deployment still
      // resolves collisions by choosing a different name or relocating an exact copy.
      const absorbPath = this.absorbLeafByPhysicalPath && [...this.absorbLeafByPhysicalPath].find(
        ([entry, leafId]) => leafId === leaf.id && path.dirname(entry) === resolvedTargetRootPath,
      )?.[0];
      const targetPathCandidates = buildProjectedSkillNameCandidates({
        preferredName: absorbPath ? path.basename(absorbPath)
          : this.projectedLinkNamesByTarget.get(adapter.target)?.get(leaf.id) ?? leaf.linkName,
        groupId: sourceRef.id,
        groupName: sourceRef.displayName,
        groupAuthor: sourceRef.author,
        skillName: leaf.linkName,
      }).map((linkName) => ({
        linkName,
        targetPath: adapter.resolveTargetPath(rootPath, linkName),
      }));
      const preferredTargetPath =
        targetPathCandidates[0]?.targetPath ?? adapter.resolveTargetPath(rootPath, leaf.linkName);
      const targetRootPath = rootPath;
      const namedExternalPath = this.protectedExternalPaths.find((externalPath) =>
        path.dirname(externalPath) === resolvedTargetRootPath && path.basename(externalPath) === leaf.linkName,
      );
      if (namedExternalPath) {
        actions.push({
          kind: "blocked",
          sourceId,
          leafId: leaf.id,
          target: adapter.target,
          strategy: adapter.strategy,
          sourcePath: leaf.absolutePath,
          targetPath: path.join(rootPath, leaf.linkName),
          targetRootPath,
          reason: "Target path is owned by an externally managed source.",
          contentHash: leaf.contentHash,
        });
        continue;
      }
      const containedTargetPathCandidates = targetPathCandidates.filter((candidate) =>
        isPathInside(rootPath, candidate.targetPath),
      );

      const protectedExternalPath = containedTargetPathCandidates.find((candidate) =>
        this.protectedExternalPaths.some((externalPath) =>
          candidate.targetPath === externalPath ||
          isPathInside(externalPath, candidate.targetPath) ||
          isPathInside(candidate.targetPath, externalPath),
        )
      );
      if (protectedExternalPath) {
        actions.push({
          kind: "blocked",
          sourceId,
          leafId: leaf.id,
          target: adapter.target,
          strategy: adapter.strategy,
          sourcePath: leaf.absolutePath,
          targetPath: protectedExternalPath.targetPath,
          targetRootPath,
          reason: "Target path is owned by an externally managed source.",
          contentHash: leaf.contentHash,
        });
        continue;
      }

      if (!targetAvailable) {
        actions.push({
          kind: "blocked",
          sourceId,
          leafId: leaf.id,
          target: adapter.target,
          strategy: adapter.strategy,
          sourcePath: leaf.absolutePath,
          targetPath: preferredTargetPath,
          targetRootPath,
          contentHash: leaf.contentHash,
          ...(unavailableReason ? { reason: unavailableReason } : {}),
        });
        continue;
      }

      let chosenCandidate:
        | {
            linkName: string;
            targetPath: string;
            diskState: Awaited<ReturnType<DeploymentPlanner["inspectTargetPath"]>>;
            relocateExternalToTargetPath?: string;
          }
        | undefined;
      let preferredForeignCandidate:
        | {
            linkName: string;
            targetPath: string;
            diskState: Awaited<ReturnType<DeploymentPlanner["inspectTargetPath"]>>;
          }
        | undefined;
      for (const candidate of containedTargetPathCandidates) {
        const diskState = await this.inspectTargetPath(
          candidate.targetPath,
          leaf.absolutePath,
          leaf,
          sourceId,
          adapter.target,
          adapter.strategy,
          activeProjectionsByPhysicalPath,
          realpathCache,
        );

        if (
          diskState.managedBySkillFlow &&
          !this.matchesProjectionSourceLeaf(diskState.managedProjection, sourceId, leaf.id)
        ) {
          continue;
        }

        if (absorbPath && !diskState.managedBySkillFlow
          && path.join(resolvedTargetRootPath, path.basename(candidate.targetPath)) === absorbPath) {
          chosenCandidate = { ...candidate, diskState };
          break;
        }
        if (diskState.foreign) {
          if (candidate.targetPath === preferredTargetPath) {
            preferredForeignCandidate = { ...candidate, diskState };
          }
          if (
            candidate.targetPath === preferredTargetPath &&
            diskState.externalExactMatch
          ) {
            const relocationTargetPath = await this.resolveExternalRelocationTargetPath(
              preferredTargetPath,
              rootPath,
              activeProjectionsByPhysicalPath,
              realpathCache,
            );
            if (relocationTargetPath) {
              chosenCandidate = {
                ...candidate,
                diskState,
                relocateExternalToTargetPath: relocationTargetPath,
              };
              break;
            }
          }
          continue;
        }

        chosenCandidate = {
          ...candidate,
          diskState,
        };
        break;
      }

      if (!chosenCandidate && preferredForeignCandidate) {
        const relocationTargetPath = await this.resolveExternalRelocationTargetPath(
          preferredTargetPath,
          rootPath,
          activeProjectionsByPhysicalPath,
          realpathCache,
        );
        if (relocationTargetPath) {
          chosenCandidate = {
            ...preferredForeignCandidate,
            relocateExternalToTargetPath: relocationTargetPath,
          };
        }
      }

      if (!chosenCandidate) {
        actions.push({
          kind: "blocked",
          sourceId,
          leafId: leaf.id,
          target: adapter.target,
          strategy: adapter.strategy,
          sourcePath: leaf.absolutePath,
          targetPath: preferredTargetPath,
          targetRootPath,
          reason: "Target path is unavailable and no safe fallback name is available.",
          contentHash: leaf.contentHash,
        });
        continue;
      }

      if (
        chosenCandidate.targetPath !== preferredTargetPath &&
        !chosenCandidate.diskState.externalExactMatch
      ) {
        warnings.push({
          code: "EXTERNAL_NAME_COLLISION_RENAMED",
          message: `${leaf.linkName} kept existing target content at ${preferredTargetPath} and will deploy as ${chosenCandidate.linkName}.`,
        });
      }
      if (chosenCandidate.relocateExternalToTargetPath) {
        warnings.push({
          code: "EXTERNAL_SKILL_RELOCATED",
          message: `${leaf.linkName} reclaimed ${preferredTargetPath} and moved the external skill to ${chosenCandidate.relocateExternalToTargetPath}.`,
        });
      }

      actions.push({
        kind: this.resolveDesiredAction(
          existing,
          chosenCandidate.diskState.matchesExpected,
          leaf,
          chosenCandidate.targetPath,
          targetRootPath,
          adapter.strategy,
        ),
        sourceId,
        leafId: leaf.id,
        target: adapter.target,
        strategy: adapter.strategy,
        sourcePath: leaf.absolutePath,
        targetPath: chosenCandidate.targetPath,
        targetRootPath,
        ...(existing && existing.targetPath !== chosenCandidate.targetPath
          ? {
              previousTargetPath: existing.targetPath,
              ...(existing.targetRootPath
                ? { previousTargetRootPath: existing.targetRootPath }
                : {}),
            }
          : {}),
        ...(chosenCandidate.relocateExternalToTargetPath
          ? { relocateExternalToTargetPath: chosenCandidate.relocateExternalToTargetPath }
          : {}),
        contentHash: leaf.contentHash,
      });
    }

    for (const projection of projectionsForTarget) {
      if (desiredLeafIdSet.has(projection.leafId)) {
        continue;
      }

      actions.push(this.removeAction(sourceId, projection));
    }

    return { actions, warnings, blocked: actions.filter((action) => action.kind === "blocked") };
  }

  private resolveDesiredAction(
    existing: ProjectionRecord | undefined,
    matchesExpected: boolean,
    leaf: LeafRecord,
    targetPath: string,
    targetRootPath: string,
    strategy: ChannelAdapter["strategy"],
  ): DeploymentAction["kind"] {
    if (!existing) {
      return "create";
    }

    if (
      !matchesExpected ||
      existing.contentHash !== leaf.contentHash ||
      existing.targetPath !== targetPath ||
      existing.targetRootPath !== targetRootPath ||
      existing.strategy !== strategy
    ) {
      return "update";
    }

    return "noop";
  }

  private async inspectTargetPath(
    targetPath: string,
    expectedSourcePath: string,
    leaf: LeafRecord,
    sourceId: string,
    target: ChannelAdapter["target"],
    strategy: ChannelAdapter["strategy"],
    activeProjectionsByPhysicalPath: ReadonlyMap<string, ProjectionRecord[]>,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<{
    exists: boolean;
    matchesExpected: boolean;
    foreign: boolean;
    managedBySkillFlow: boolean;
    managedProjection?: ProjectionRecord;
    externalExactMatch: boolean;
    identity?: { name: string; description: string };
  }> {
    const activeOwners = await this.findActiveProjectionOwners(
      targetPath,
      activeProjectionsByPhysicalPath,
      realpathCache,
    );
    const blockingManagedProjection = activeOwners.find(
      (projection) => !this.matchesProjectionSourceLeaf(projection, sourceId, leaf.id),
    );
    const managedProjection =
      blockingManagedProjection ??
      activeOwners.find((projection) =>
        this.matchesProjection(projection, sourceId, leaf.id, target),
      ) ??
      activeOwners.find((projection) =>
        this.matchesProjectionSourceLeaf(projection, sourceId, leaf.id),
      );

    try {
      const stats = await fs.lstat(targetPath);
      if (stats.isSymbolicLink()) {
        const linked = await fs.readlink(targetPath);
        const resolved = path.resolve(path.dirname(targetPath), linked);
        const matchesExpected = strategy === "symlink" && resolved === expectedSourcePath;
        return {
          exists: true,
          matchesExpected,
          foreign: !matchesExpected && !managedProjection,
          managedBySkillFlow: Boolean(managedProjection),
          ...(managedProjection ? { managedProjection } : {}),
          ...(await this.buildExternalIdentityState(targetPath, leaf, managedProjection)),
        };
      }

      const matchesExpected =
        strategy === "copy" &&
        this.matchesProjection(managedProjection, sourceId, leaf.id, target) &&
        (await this.copyTargetMatchesExpected(targetPath, expectedSourcePath, leaf.contentHash));
      return {
        exists: true,
        matchesExpected,
        foreign: !matchesExpected && !managedProjection,
        managedBySkillFlow: activeOwners.length > 0,
        ...(managedProjection ? { managedProjection } : {}),
        ...(await this.buildExternalIdentityState(targetPath, leaf, managedProjection)),
      };
    } catch {
      return {
        exists: false,
        matchesExpected: false,
        foreign: false,
        managedBySkillFlow: activeOwners.length > 0,
        ...(managedProjection ? { managedProjection } : {}),
        externalExactMatch: false,
      };
    }
  }

  private async copyTargetMatchesExpected(
    targetPath: string,
    expectedSourcePath: string,
    contentHash: string,
  ): Promise<boolean> {
    try {
      const [targetHash, sourceHash] = await Promise.all([
        hashDirectory(targetPath, { symlinkPolicy: "preserve-safe" }),
        hashDirectory(expectedSourcePath, { symlinkPolicy: "preserve-safe" }),
      ]);
      return targetHash === contentHash && sourceHash === contentHash;
    } catch {
      return false;
    }
  }

  private matchesProjectionSourceLeaf(
    projection: ProjectionRecord | undefined,
    sourceId: string,
    leafId: string,
  ): boolean {
    return projection?.sourceId === sourceId && projection.leafId === leafId;
  }

  private async buildExternalIdentityState(
    targetPath: string,
    leaf: LeafRecord,
    managedProjection: ProjectionRecord | undefined,
  ) {
    const identity = !managedProjection ? await this.readSkillIdentity(targetPath) : undefined;
    return {
      externalExactMatch:
        !managedProjection &&
        identity?.name === leaf.linkName &&
        identity.description === leaf.description,
      ...(identity ? { identity } : {}),
    };
  }

  private async readSkillIdentity(targetPath: string) {
    try {
      const raw = await fs.readFile(path.join(targetPath, "SKILL.md"), "utf8");
      const parsed = parseSkillFrontmatter(raw);
      const name = parsed?.data.name?.trim();
      const description = parsed?.data.description?.trim();
      if (!name || !description) {
        return undefined;
      }
      return { name, description };
    } catch {
      return undefined;
    }
  }

  private async resolveExternalRelocationTargetPath(
    preferredTargetPath: string,
    rootPath: string,
    activeProjectionsByPhysicalPath: ReadonlyMap<string, ProjectionRecord[]>,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<string | undefined> {
    const currentLinkName = path.basename(preferredTargetPath);
    for (const relocationLinkName of this.buildExternalRelocationLinkNames(currentLinkName)) {
      const relocationTargetPath = path.join(rootPath, relocationLinkName);
      if (!isPathInside(rootPath, relocationTargetPath)) {
        continue;
      }
      if (await this.isExistingOrManagedTargetPath(relocationTargetPath, activeProjectionsByPhysicalPath, realpathCache)) {
        continue;
      }

      return relocationTargetPath;
    }

    return undefined;
  }

  private buildExternalRelocationLinkNames(currentLinkName: string) {
    return Array.from({ length: 12 }, (_, index) =>
      index === 0 ? `${currentLinkName}-external` : `${currentLinkName}-external-${index + 1}`,
    );
  }

  private async isExistingOrManagedTargetPath(
    targetPath: string,
    activeProjectionsByPhysicalPath: ReadonlyMap<string, ProjectionRecord[]>,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<boolean> {
    if ((await this.findActiveProjectionOwners(targetPath, activeProjectionsByPhysicalPath, realpathCache)).length > 0) {
      return true;
    }

    try {
      await fs.lstat(targetPath);
      return true;
    } catch {
      return false;
    }
  }

  private async getActiveProjectionsByPhysicalPath(
    projections: ProjectionRecord[],
    realpathCache: Map<string, Promise<string>>,
  ): Promise<Map<string, ProjectionRecord[]>> {
    const index = new Map<string, ProjectionRecord[]>();
    const active = projections.filter((projection) => projection.status === "active");
    const physicalPaths = await Promise.all(
      active.map((projection) => this.resolvePhysicalTargetPath(projection.targetPath, realpathCache)),
    );
    for (let i = 0; i < active.length; i++) {
      const physicalPath = physicalPaths[i]!;
      const list = index.get(physicalPath);
      if (list) {
        list.push(active[i]!);
      } else {
        index.set(physicalPath, [active[i]!]);
      }
    }
    return index;
  }

  private async findActiveProjectionOwners(
    targetPath: string,
    activeProjectionsByPhysicalPath: ReadonlyMap<string, ProjectionRecord[]>,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<ProjectionRecord[]> {
    const expectedPath = await this.resolvePhysicalTargetPath(targetPath, realpathCache);
    return activeProjectionsByPhysicalPath.get(expectedPath) ?? [];
  }

  private resolveCachedRealpath(
    dirPath: string,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<string> {
    const resolved = path.resolve(dirPath);
    let cached = realpathCache.get(resolved);
    if (!cached) {
      cached = fs.realpath(resolved).catch(() => resolved);
      realpathCache.set(resolved, cached);
    }
    return cached;
  }

  private async resolvePhysicalTargetPath(
    targetPath: string,
    realpathCache: Map<string, Promise<string>>,
  ): Promise<string> {
    const resolvedPath = path.resolve(targetPath);
    const parentPath = path.dirname(resolvedPath);
    const physicalParentPath = await this.resolveCachedRealpath(parentPath, realpathCache);
    return path.join(physicalParentPath, path.basename(resolvedPath));
  }

  private matchesProjection(
    projection: ProjectionRecord | undefined,
    sourceId: string,
    leafId: string,
    target: ChannelAdapter["target"],
  ): boolean {
    return (
      projection?.sourceId === sourceId &&
      projection.leafId === leafId &&
      projection.target === target
    );
  }

  private removeAction(
    sourceId: string,
    projection: ProjectionRecord,
    reason?: string,
  ): DeploymentAction {
    return {
      kind: "remove",
      sourceId,
      leafId: projection.leafId,
      target: projection.target,
      strategy: projection.strategy,
      sourcePath: "",
      targetPath: projection.targetPath,
      ...(projection.targetRootPath ? { targetRootPath: projection.targetRootPath } : {}),
      contentHash: projection.contentHash,
      ...(reason ? { reason } : {}),
    };
  }
}
