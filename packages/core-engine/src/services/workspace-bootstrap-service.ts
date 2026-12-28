import fs from "node:fs/promises";
import crypto from "node:crypto";
import os from "node:os";
import path from "node:path";
import type {
  DeploymentTargetName,
  ProjectionRecord,
  LockFile,
  ManifestFile,
} from "@skill-flow/domain/types";
import { getTargetScanRoots, TARGET_DEFINITIONS, TARGET_ORDER } from "@skill-flow/integration/utils/constants";
import { hashDirectory, pathExists, readJsonFile } from "@skill-flow/integration/utils/fs";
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

export type DetectUnmanagedExternalSkillsOptions = {
  includeHashMatchedExternalCopies?: boolean;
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
  matchedInstalledSourceIds?: string[];
  matchedInstalledByNameSourceIds?: string[];
};

export type AgentsSkillLockEntry = {
  source: string;
  sourceType?: string;
  sourceUrl?: string;
  skillPath?: string;
  skillFolderHash?: string;
};

export type AgentsSkillLockData = {
  version: number;
  skills: Record<string, AgentsSkillLockEntry>;
};

export type ClawHubOriginMetadata = {
  slug: string;
  registry?: string;
  installedVersion?: string;
  upstreamLocator: string;
  label: string;
};

export type PluginRootProvenance = {
  groupKey: string;
  label: string;
  pluginRoot: string;
};

export type HostAppProvenance = {
  groupKey: string;
  label: string;
  appName: string;
  appRoot: string;
};

export type GitRepoRootProvenance = {
  repoRoot: string;
  remoteUrl?: string;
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
    options?: DetectUnmanagedExternalSkillsOptions,
  ): Promise<DetectedExternalSkill[]> {
    const includeHashMatchedExternalCopies = options?.includeHashMatchedExternalCopies === true;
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
    const installedMatchIndex = buildInstalledMatchIndex(manifest, lockFile);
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
          const resolvedSkillDir = path.resolve(skillDir);
          if (managedTargetPaths.has(resolvedSkillDir)) {
            continue;
          }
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

          const resolvedPath = await fs.realpath(skillDir).catch(() => resolvedSkillDir);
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
          if (!includeHashMatchedExternalCopies && managedContentHashes.has(contentHash)) {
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
      const matchedInstalledSourceIds = [...(installedMatchIndex.byHash.get(item.hash) ?? [])].sort();
      const matchedHashSet = new Set(matchedInstalledSourceIds);
      const matchedInstalledByNameSourceIds = [
        ...(installedMatchIndex.byName.get(normalizeSkillMatchKey(item.displayName)) ?? []),
      ]
        .filter((id) => !matchedHashSet.has(id))
        .sort();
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
        ...(matchedInstalledSourceIds.length > 0 ? { matchedInstalledSourceIds } : {}),
        ...(matchedInstalledByNameSourceIds.length > 0 ? { matchedInstalledByNameSourceIds } : {}),
      });
    }

    return results.sort((left, right) => left.displayName.localeCompare(right.displayName));
  }

  async scanUnmanagedLocalSkills(
    manifest: ManifestFile,
    lockFile: LockFile,
    onEvent?: (event: BootstrapEvent) => void,
    options?: DetectUnmanagedExternalSkillsOptions,
  ): Promise<LocalSkillScanResult[]> {
    const detected = await this.detectUnmanagedExternalSkills(manifest, lockFile, onEvent, options);
    const enriched: LocalSkillScanResult[] = [];
    const rootTargets = buildRootTargets();
    const installedMatchIndex = buildInstalledMatchIndex(manifest, lockFile);

    for (const item of detected) {
      const metadata = await this.readSkillMetadata(
        path.join(item.path, "SKILL.md"),
        item.displayName,
      );
      const exactSet = new Set(item.matchedInstalledSourceIds ?? []);
      const nameMatches = new Set(item.matchedInstalledByNameSourceIds ?? []);
      const titleKey = normalizeSkillMatchKey(metadata.title);
      for (const sourceId of installedMatchIndex.byName.get(titleKey) ?? []) {
        if (!exactSet.has(sourceId)) {
          nameMatches.add(sourceId);
        }
      }
      const matchedInstalledByNameSourceIds = [...nameMatches].sort();
      enriched.push({
        ...item,
        ...(matchedInstalledByNameSourceIds.length > 0 ? { matchedInstalledByNameSourceIds } : {}),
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
  _root: string,
  entryName: string,
  _managedTargetPaths: ReadonlySet<string>,
): boolean {
  // SkillFlow's DeploymentPlanner relocates displaced unmanaged directories to
  // `<name>-external` / `<name>-external-<n>` inside agent skill roots. Never
  // resurface those backup folders as active unmanaged skill candidates.
  return /^.+?-external(?:-\d+)?$/.test(entryName);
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

function normalizeSkillMatchKey(value: string): string {
  return value.trim().toLowerCase();
}

function buildInstalledMatchIndex(
  manifest: ManifestFile,
  lockFile: LockFile,
): {
  byHash: Map<string, Set<string>>;
  byName: Map<string, Set<string>>;
} {
  const byHash = new Map<string, Set<string>>();
  const byName = new Map<string, Set<string>>();
  const eligibleSourceIds = new Set(
    manifest.sources
      .filter((source) =>
        source.kind !== "collection"
        && source.ownership !== "external"
        && lockFile.sources[source.id]?.ownership !== "external",
      )
      .map((source) => source.id),
  );

  const addMatch = (map: Map<string, Set<string>>, key: string | undefined, sourceId: string) => {
    if (!key) return;
    const set = map.get(key) ?? new Set<string>();
    set.add(sourceId);
    map.set(key, set);
  };

  for (const source of Object.values(lockFile.sources)) {
    if (!eligibleSourceIds.has(source.sourceId)) continue;
    addMatch(byHash, source.contentHash, source.sourceId);
  }

  for (const leaf of lockFile.leafInventory ?? []) {
    if (!leaf.valid || !eligibleSourceIds.has(leaf.sourceId)) continue;
    addMatch(byHash, leaf.contentHash, leaf.sourceId);
    if (leaf.linkName) addMatch(byName, normalizeSkillMatchKey(leaf.linkName), leaf.sourceId);
    if (leaf.name) addMatch(byName, normalizeSkillMatchKey(leaf.name), leaf.sourceId);
    if (leaf.title) addMatch(byName, normalizeSkillMatchKey(leaf.title), leaf.sourceId);
  }

  return { byHash, byName };
}

export async function readAgentsSkillLock(
  homeDir = process.env.HOME ?? os.homedir(),
): Promise<AgentsSkillLockData | undefined> {
  const lockPath = path.join(path.resolve(homeDir), ".agents", ".skill-lock.json");
  const raw = await readJsonFile<Record<string, unknown> | undefined>(lockPath, undefined);
  if (!raw || typeof raw !== "object" || typeof raw.skills !== "object" || !raw.skills) {
    return undefined;
  }
  const version = typeof raw.version === "number" ? raw.version : 0;
  const skills: Record<string, AgentsSkillLockEntry> = {};
  for (const [skillName, value] of Object.entries(raw.skills as Record<string, unknown>)) {
    if (!value || typeof value !== "object") continue;
    const entry = value as Record<string, unknown>;
    const source = typeof entry.source === "string" ? entry.source.trim() : "";
    if (!source) continue;
    skills[skillName] = {
      source,
      ...(typeof entry.sourceType === "string" && entry.sourceType.trim()
        ? { sourceType: entry.sourceType.trim() }
        : {}),
      ...(typeof entry.sourceUrl === "string" && entry.sourceUrl.trim()
        ? { sourceUrl: entry.sourceUrl.trim() }
        : {}),
      ...(typeof entry.skillPath === "string" && entry.skillPath.trim()
        ? { skillPath: entry.skillPath.trim() }
        : {}),
      ...(typeof entry.skillFolderHash === "string" && entry.skillFolderHash.trim()
        ? { skillFolderHash: entry.skillFolderHash.trim() }
        : {}),
    };
  }
  return { version, skills };
}

export async function readClawHubOriginMetadata(
  skillPath: string,
): Promise<ClawHubOriginMetadata | undefined> {
  const candidates = [
    path.join(skillPath, ".clawhub", "origin.json"),
    path.join(path.dirname(skillPath), ".clawhub", "origin.json"),
  ];
  for (const originPath of candidates) {
    const raw = await readJsonFile<Record<string, unknown> | undefined>(originPath, undefined);
    if (!raw || typeof raw !== "object") continue;
    const slug = (
      typeof raw.slug === "string" ? raw.slug
        : typeof raw.package === "string" ? raw.package
          : typeof raw.source === "string" ? raw.source
            : ""
    ).trim();
    if (!slug) continue;
    const registry = typeof raw.registry === "string" && raw.registry.trim()
      ? raw.registry.trim()
      : undefined;
    const installedVersion = typeof raw.installedVersion === "string" && raw.installedVersion.trim()
      ? raw.installedVersion.trim()
      : undefined;
    const upstreamLocator = slug.startsWith("clawhub:") ? slug : `clawhub:${slug}`;
    return {
      slug,
      ...(registry ? { registry } : {}),
      ...(installedVersion ? { installedVersion } : {}),
      upstreamLocator,
      label: slug,
    };
  }
  return undefined;
}

export function detectHostAppProvenance(
  candidatePaths: Iterable<string>,
): HostAppProvenance | undefined {
  for (const rawPath of candidatePaths) {
    const normalized = rawPath.replaceAll("\\", "/");
    // Non-greedy match requiring `/Contents/` so outer `.app` bundle wins over nested helpers
    // and plain folders ending in `.app` (e.g. `~/dev/web.app/skills/x`) do not false-positive.
    const appMatch = /^(.*?\/([^/]+)\.app)\/Contents\//.exec(normalized);
    if (appMatch?.[1] && appMatch[2]) {
      const appName = appMatch[2].trim();
      if (!appName) continue;
      return {
        groupKey: `host-app:${appName.toLowerCase()}`,
        label: `${appName}.app`,
        appName,
        appRoot: appMatch[1],
      };
    }
  }
  return undefined;
}

export function detectPluginRootProvenance(
  candidatePaths: Iterable<string>,
): PluginRootProvenance | undefined {
  for (const rawPath of candidatePaths) {
    const normalized = rawPath.replaceAll("\\", "/");
    const cursorMatch = /^(.*\/\.cursor\/extensions\/([^/]+))(?:\/|$)/.exec(normalized);
    if (cursorMatch?.[1] && cursorMatch[2]) {
      return {
        groupKey: `plugin:cursor:${cursorMatch[2].toLowerCase()}`,
        label: cursorMatch[2],
        pluginRoot: cursorMatch[1],
      };
    }
    const claudeCacheMatch = /^(.*\/\.claude\/plugins\/cache\/([^/]+)\/([^/]+))(?:\/|$)/.exec(normalized);
    if (claudeCacheMatch?.[1] && claudeCacheMatch[2] && claudeCacheMatch[3]) {
      const label = `${claudeCacheMatch[2]}/${claudeCacheMatch[3]}`;
      return {
        groupKey: `plugin:claude-cache:${label.toLowerCase()}`,
        label,
        pluginRoot: claudeCacheMatch[1],
      };
    }
    const claudeMarketplaceMatch = /^(.*\/\.claude\/plugins\/marketplaces\/([^/]+))(?:\/|$)/.exec(normalized);
    if (claudeMarketplaceMatch?.[1] && claudeMarketplaceMatch[2]) {
      return {
        groupKey: `plugin:claude-marketplace:${claudeMarketplaceMatch[2].toLowerCase()}`,
        label: claudeMarketplaceMatch[2],
        pluginRoot: claudeMarketplaceMatch[1],
      };
    }
    const claudePluginMatch = /^(.*\/\.claude\/plugins\/([^/]+))(?:\/|$)/.exec(normalized);
    if (claudePluginMatch?.[1] && claudePluginMatch[2]) {
      return {
        groupKey: `plugin:claude:${claudePluginMatch[2].toLowerCase()}`,
        label: claudePluginMatch[2],
        pluginRoot: claudePluginMatch[1],
      };
    }
  }
  return undefined;
}

export async function detectGitRepoRootProvenance(
  skillPath: string,
  options: {
    excludedRoots?: Iterable<string>;
    homeDir?: string;
  } = {},
): Promise<GitRepoRootProvenance | undefined> {
  const realPath = await fs.realpath(skillPath).catch(() => path.resolve(skillPath));
  const homeDir = path.resolve(options.homeDir ?? process.env.HOME ?? os.homedir());
  const realHome = await fs.realpath(homeDir).catch(() => homeDir);
  const fsRoot = path.parse(realPath).root;

  const excluded = new Set<string>([
    fsRoot,
    homeDir,
    realHome,
    path.join(homeDir, ".agents"),
    path.join(homeDir, ".agents", "skills"),
    path.join(realHome, ".agents"),
    path.join(realHome, ".agents", "skills"),
  ]);
  for (const target of TARGET_ORDER) {
    for (const root of getTargetScanRoots(target)) {
      const resolved = path.resolve(root);
      excluded.add(resolved);
      const realRoot = await fs.realpath(resolved).catch(() => undefined);
      if (realRoot) excluded.add(realRoot);
    }
  }
  if (options.excludedRoots) {
    for (const root of options.excludedRoots) {
      const resolved = path.resolve(root);
      excluded.add(resolved);
      const realRoot = await fs.realpath(resolved).catch(() => undefined);
      if (realRoot) excluded.add(realRoot);
    }
  }

  let current = realPath;
  while (true) {
    if (excluded.has(current)) {
      return undefined;
    }
    const gitEntry = path.join(current, ".git");
    const stats = await fs.lstat(gitEntry).catch(() => undefined);
    if (stats && (stats.isDirectory() || stats.isFile())) {
      const remoteUrl = await readGitOriginRemoteUrl(current, gitEntry, stats.isFile());
      return {
        repoRoot: current,
        ...(remoteUrl ? { remoteUrl } : {}),
      };
    }
    const parent = path.dirname(current);
    if (parent === current) {
      return undefined;
    }
    current = parent;
  }
}

async function readGitOriginRemoteUrl(
  repoRoot: string,
  gitEntry: string,
  isGitFile: boolean,
): Promise<string | undefined> {
  let gitDir = gitEntry;
  if (isGitFile) {
    const content = await fs.readFile(gitEntry, "utf8").catch(() => "");
    const match = /^gitdir:\s*(.+)$/im.exec(content);
    if (!match?.[1]) {
      return undefined;
    }
    gitDir = path.resolve(repoRoot, match[1].trim());
    const commonDirRaw = await fs.readFile(path.join(gitDir, "commondir"), "utf8").catch(() => "");
    if (commonDirRaw.trim()) {
      gitDir = path.resolve(gitDir, commonDirRaw.trim());
    }
  }

  const configText = await fs.readFile(path.join(gitDir, "config"), "utf8").catch(() => "");
  if (!configText) {
    return undefined;
  }

  let inOriginSection = false;
  for (const rawLine of configText.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#") || line.startsWith(";")) {
      continue;
    }
    if (line.startsWith("[")) {
      inOriginSection = /^\[remote\s+"origin"\]$/i.test(line);
      continue;
    }
    if (inOriginSection) {
      const urlMatch = /^url\s*=\s*(.+)$/i.exec(line);
      if (urlMatch?.[1]) {
        return urlMatch[1].trim();
      }
    }
  }
  return undefined;
}
