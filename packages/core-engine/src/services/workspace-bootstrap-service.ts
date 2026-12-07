import fs from "node:fs/promises";
import crypto from "node:crypto";
import path from "node:path";
import type {
  DeploymentTargetName,
  ProjectionRecord,
  LockFile,
  ManifestFile,
} from "@skill-flow/domain/types";
import { getTargetScanRoots, TARGET_DEFINITIONS, TARGET_ORDER } from "@skill-flow/integration/utils/constants";
import { hashDirectory, pathExists } from "@skill-flow/integration/utils/fs";
import { deriveSourceId } from "@skill-flow/integration/utils/source-id";
import { parseSkillFrontmatter } from "./skill-frontmatter.js";

export type BootstrapEvent = {
  phase:
    | "detect-targets"
    | "scan-external-roots"
    | "import-unmanaged-skills"
    | "refresh-sources"
    | "normalize-bindings"
    | "audit-projections"
    | "build-summaries"
    | "done";
  level: "info" | "warning" | "error" | "success";
  message: string;
};

export type DetectedExternalSkill = {
  candidateId: string;
  path: string;
  displayName: string;
  sourceId: string;
  contentHash: string;
  importedFromTargets: DeploymentTargetName[];
  observedTargets: Array<{
    target: DeploymentTargetName;
    rootPath: string;
    targetPath: string;
  }>;
  sharedRoots: Array<{
    path: string;
    targetIds: DeploymentTargetName[];
    inherited: true;
  }>;
  suggestedTargetIds: DeploymentTargetName[];
};

export type LocalSkillScanResult = Omit<DetectedExternalSkill, "observedTargets"> & {
  observedTargets: Array<{
    target: DeploymentTargetName;
    rootPath: string;
    targetPath: string;
    rootKind: "write" | "compatibility" | "shared";
  }>;
  title: string;
  description: string;
};

export type WorkspaceBootstrapServiceOptions = {
  stateRoot: string;
};

export class WorkspaceBootstrapService {
  private readonly stateRoot: string;

  constructor(options: WorkspaceBootstrapServiceOptions) {
    this.stateRoot = options.stateRoot;
  }

  async detectUnmanagedExternalSkills(
    manifest: ManifestFile,
    lockFile: LockFile,
    onEvent?: (event: BootstrapEvent) => void,
  ): Promise<DetectedExternalSkill[]> {
    const managedLocators = new Set(
      manifest.sources
        .filter((source) => source.kind === "local")
        .map((source) => path.resolve(source.locator)),
    );
    const managedCheckouts = new Set(
      sourceLocks(lockFile).map((source) => path.resolve(source.localPath)),
    );
    const managedTargetPaths = new Set(
      activeProjections(lockFile).map((deployment) => path.resolve(deployment.targetPath)),
    );
    const managedContentHashes = collectManagedContentHashes(lockFile);
    const grouped = new Map<
      string,
      {
        path: string;
        displayName: string;
        hash: string;
        targets: Set<DeploymentTargetName>;
        observedTargets: Array<{
          target: DeploymentTargetName;
          rootPath: string;
          targetPath: string;
          rootKind: "write" | "compatibility" | "shared";
        }>;
      }
    >();
    const rootTargets = new Map<string, Set<DeploymentTargetName>>();
    for (const target of TARGET_ORDER) {
      for (const root of getTargetScanRoots(target).map((item) => path.resolve(item))) {
        const targets = rootTargets.get(root) ?? new Set<DeploymentTargetName>();
        targets.add(target);
        rootTargets.set(root, targets);
      }
    }

    onEvent?.({
      phase: "scan-external-roots",
      level: "info",
      message: "Scanning detected agent roots for unmanaged skills...",
    });

    for (const target of TARGET_ORDER) {
      const roots = getTargetScanRoots(target).map((root) => path.resolve(root));
      for (const root of roots) {
        if (!(await pathExists(root))) {
          continue;
        }

        const entries = await fs.readdir(root, { withFileTypes: true });
        for (const entry of entries) {
          const skillDir = path.join(root, entry.name);
          const isDirectoryLike =
            entry.isDirectory() ||
            (entry.isSymbolicLink() &&
              (await fs.stat(skillDir).then((stats) => stats.isDirectory()).catch(() => false)));
          if (!isDirectoryLike) {
            continue;
          }

          if (!(await pathExists(path.join(skillDir, "SKILL.md")))) {
            continue;
          }

          if (isRelocatedExternalBackup(root, entry.name, managedTargetPaths)) {
            continue;
          }

          const resolvedPath = await fs.realpath(skillDir).catch(() => path.resolve(skillDir));
          if (this.isUnderSkillFlowStore(resolvedPath)) {
            continue;
          }
          if (
            managedLocators.has(resolvedPath) ||
            managedCheckouts.has(resolvedPath) ||
            managedTargetPaths.has(resolvedPath)
          ) {
            continue;
          }

          const contentHash = await hashDirectory(resolvedPath, { symlinkPolicy: "preserve-safe" });
          if (managedContentHashes.has(contentHash)) {
            continue;
          }
          const groupKey = `${resolvedPath}\n${contentHash}`;
          const current = grouped.get(groupKey);
          if (current) {
            current.targets.add(target);
            current.observedTargets.push({
              target,
              rootPath: root,
              targetPath: skillDir,
              rootKind: classifyRootKind(target, root, rootTargets),
            });
            continue;
          }

          grouped.set(groupKey, {
            path: resolvedPath,
            displayName: entry.name,
            hash: contentHash,
            targets: new Set([target]),
            observedTargets: [{
              target,
              rootPath: root,
              targetPath: skillDir,
              rootKind: classifyRootKind(target, root, rootTargets),
            }],
          });
        }
      }
    }

    const takenSourceIds = new Set(manifest.sources.map((source) => source.id));
    const results: DetectedExternalSkill[] = [];

    for (const item of grouped.values()) {
      const baseId = deriveSourceId(item.path);
      const sourceId = this.allocateSourceId(baseId, item.targets, takenSourceIds);
      takenSourceIds.add(sourceId);
      const sharedRoots = [...new Set(
        item.observedTargets
          .filter((observed) => observed.rootKind === "shared")
          .map((observed) => observed.rootPath),
      )].map((sharedRoot) => ({
        path: sharedRoot,
        targetIds: [...(rootTargets.get(sharedRoot) ?? [])],
        inherited: true as const,
      }));
      const candidateId = `candidate:${crypto
        .createHash("sha256")
        .update(`${item.path}\n${item.hash}`, "utf8")
        .digest("hex")}`;
      results.push({
        candidateId,
        path: item.path,
        displayName: item.displayName,
        sourceId,
        contentHash: item.hash,
        importedFromTargets: TARGET_ORDER.filter((target) => item.targets.has(target)),
        observedTargets: item.observedTargets.map(({ target, rootPath, targetPath }) => ({
          target,
          rootPath,
          targetPath,
        })),
        sharedRoots,
        suggestedTargetIds: TARGET_ORDER.filter((target) => item.targets.has(target)),
      });
    }

    return results.sort((left, right) => left.displayName.localeCompare(right.displayName));
  }

  async scanUnmanagedLocalSkills(
    manifest: ManifestFile,
    lockFile: LockFile,
    onEvent?: (event: BootstrapEvent) => void,
  ): Promise<LocalSkillScanResult[]> {
    const detected = await this.detectUnmanagedExternalSkills(manifest, lockFile, onEvent);
    const enriched: LocalSkillScanResult[] = [];
    const rootTargets = buildRootTargets();

    for (const item of detected) {
      const metadata = await this.readSkillMetadata(
        path.join(item.path, "SKILL.md"),
        item.displayName,
      );
      enriched.push({
        ...item,
        observedTargets: item.observedTargets.map((observed) => ({
          ...observed,
          rootKind: classifyRootKind(observed.target, observed.rootPath, rootTargets),
        })),
        title: metadata.title,
        description: metadata.description,
      });
    }

    return enriched;
  }

  private isUnderSkillFlowStore(candidatePath: string) {
    const relative = path.relative(this.stateRoot, candidatePath);
    return relative !== "" && !relative.startsWith("..") && !path.isAbsolute(relative);
  }

  private allocateSourceId(
    baseId: string,
    targets: Set<DeploymentTargetName>,
    takenSourceIds: Set<string>,
  ) {
    if (!takenSourceIds.has(baseId)) {
      return baseId;
    }

    for (const target of TARGET_ORDER) {
      if (!targets.has(target)) {
        continue;
      }
      const suffixed = `${baseId}-${TARGET_DEFINITIONS[target].writerKey}`;
      if (!takenSourceIds.has(suffixed)) {
        return suffixed;
      }
    }

    let index = 2;
    while (takenSourceIds.has(`${baseId}-${index}`)) {
      index += 1;
    }
    return `${baseId}-${index}`;
  }

  private async readSkillMetadata(
    skillFilePath: string,
    fallbackName: string,
  ): Promise<{ title: string; description: string }> {
    const content = (await fs.readFile(skillFilePath, "utf8").catch(() => "")).replace(
      /\r\n?/g,
      "\n",
    );
    const frontmatter = parseSkillFrontmatter(content);
    const title = frontmatter?.data.name?.trim() || fallbackName;
    const description = frontmatter?.data.description?.trim() ?? "";

    return { title, description };
  }
}

function buildRootTargets(): Map<string, Set<DeploymentTargetName>> {
  const rootTargets = new Map<string, Set<DeploymentTargetName>>();
  for (const target of TARGET_ORDER) {
    for (const root of getTargetScanRoots(target).map((item) => path.resolve(item))) {
      const targets = rootTargets.get(root) ?? new Set<DeploymentTargetName>();
      targets.add(target);
      rootTargets.set(root, targets);
    }
  }
  return rootTargets;
}

function sourceLocks(lockFile: LockFile): Array<{ sourceId: string; localPath: string }> {
  return Object.values(lockFile.sources).map((source) => ({
    sourceId: source.sourceId,
    localPath: source.localPath,
  }));
}

function activeProjections(lockFile: LockFile): ProjectionRecord[] {
  return lockFile.projections.filter((projection) => projection.status === "active");
}

function collectManagedContentHashes(lockFile: LockFile): Set<string> {
  const hashes = new Set<string>();
  for (const source of Object.values(lockFile.sources)) {
    if (source.contentHash) {
      hashes.add(source.contentHash);
    }
  }
  for (const leaf of Object.values(lockFile.leafInventory ?? {})) {
    if (leaf.contentHash) {
      hashes.add(leaf.contentHash);
    }
  }
  return hashes;
}

function isRelocatedExternalBackup(
  root: string,
  entryName: string,
  managedTargetPaths: ReadonlySet<string>,
): boolean {
  const match = /^(.+)-external(?:-\d+)?$/.exec(entryName);
  if (!match?.[1]) {
    return false;
  }
  return managedTargetPaths.has(path.resolve(path.join(root, match[1])));
}

function classifyRootKind(
  target: DeploymentTargetName,
  root: string,
  rootTargets: ReadonlyMap<string, Set<DeploymentTargetName>>,
): "write" | "compatibility" | "shared" {
  if ((rootTargets.get(root)?.size ?? 0) > 1) {
    return "shared";
  }
  const definition = TARGET_DEFINITIONS[target];
  return definition.compatReadRootCandidates.map((item) => path.resolve(item)).includes(root)
    ? "compatibility"
    : "write";
}
