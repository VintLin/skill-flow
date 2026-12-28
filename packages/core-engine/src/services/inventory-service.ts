import fs from "node:fs/promises";
import path from "node:path";
import type {
  DuplicateLeafRecord,
  InvalidLeafRecord,
  LeafRecord,
  Warning,
} from "@skill-flow/domain/types";
import {
  IGNORED_LOCAL_SKILL_DIRECTORIES,
  hashDirectory,
  isPathInside,
  pathExists,
  slugify,
} from "@skill-flow/integration/utils/fs";
import { parseSkillFrontmatter } from "./skill-frontmatter.js";

export type InventoryScanMode = "remote" | "local-workspace";

export type InventoryScanOptions = {
  scanMode?: InventoryScanMode;
  maxDepth?: number;
  requestedPath?: string;
};

type InventoryScan = {
  leafs: LeafRecord[];
  invalidLeafs: InvalidLeafRecord[];
  duplicateLeafs: DuplicateLeafRecord[];
  skillFileCount: number;
  warnings?: Warning[];
};

export type ParsedSkillDiagnostic = {
  code: string;
  message: string;
  severity: "info" | "warning" | "error";
};

type ParsedSkillFile =
  | {
      valid: true;
      name: string;
      title: string;
      description: string;
      author?: string;
      metadataWarnings: string[];
      metadataDiagnostics: ParsedSkillDiagnostic[];
    }
  | { valid: false; reason: string };

const VALID_SKILL_NAME_PATTERN = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const LEADING_NUMERIC_PREFIX_PATTERN = /^\d+[_-]/;
const DEFAULT_LOCAL_WORKSPACE_MAX_DEPTH = 4;

function isValidSkillName(name: string): boolean {
  return name.length >= 1 && name.length <= 64 && VALID_SKILL_NAME_PATTERN.test(name);
}

export class InventoryService {
  private static readonly IGNORED_DIRECTORIES = new Set([
    ".git",
    "node_modules",
  ]);
  private static readonly MONOREPO_WORKSPACE_ROOTS = [
    "packages",
    "libs",
    "apps",
    "plugins",
    "crates",
    "modules",
    "extensions",
    "services",
  ] as const;
  private static readonly MONOREPO_IGNORED_SUBDIRECTORIES = new Set([
    ".git",
    "node_modules",
    "dist",
    "build",
    "target",
    "out",
    "coverage",
    "test",
    "tests",
    "__tests__",
    "fixtures",
    "__fixtures__",
  ]);
  private static readonly PRIORITY_SKILL_DIRECTORIES = [
    "skills",
    "skills/.curated",
    "skills/.experimental",
    "skills/.system",
    ".agents/skills",
    ".claude/skills",
    ".cline/skills",
    ".codebuddy/skills",
    ".codex/skills",
    ".commandcode/skills",
    ".continue/skills",
    ".github/skills",
    ".goose/skills",
    ".hermes/skills",
    ".iflow/skills",
    ".junie/skills",
    ".kilocode/skills",
    ".kiro/skills",
    ".kimi-code/skills",
    ".mavis/skills",
    ".mux/skills",
    ".neovate/skills",
    ".opencode/skills",
    ".openhands/skills",
    ".pi/skills",
    ".qoder/skills",
    ".roo/skills",
    ".trae/skills",
    ".trae-cn/skills",
    ".windsurf/skills",
    ".workbuddy/skills",
    ".zencoder/skills",
  ] as const;

  async scanSource(
    sourceId: string,
    checkoutPath: string,
    rootLinkName = sourceId,
    options: InventoryScanOptions = {},
  ): Promise<InventoryScan> {
    const scanMode: InventoryScanMode = options.scanMode ?? "remote";
    const maxDepth = options.maxDepth ?? DEFAULT_LOCAL_WORKSPACE_MAX_DEPTH;
    const scanWarnings: Warning[] = [];
    const skillFiles = scanMode === "local-workspace"
      ? await this.findLocalWorkspaceSkillFiles(checkoutPath, maxDepth, scanWarnings)
      : await this.findSkillFiles(checkoutPath, options.requestedPath);
    const candidates: Array<LeafRecord & { dedupeKey: string }> = [];
    const invalidLeafs: InvalidLeafRecord[] = [];
    const duplicateLeafs: DuplicateLeafRecord[] = [];

    for (const skillFilePath of skillFiles) {
      const leafRoot = path.dirname(skillFilePath);
      const relativePath = path.relative(checkoutPath, leafRoot) || ".";
      let raw: string;
      try {
        raw = await fs.readFile(skillFilePath, "utf8");
      } catch (error) {
        invalidLeafs.push({
          path: relativePath,
          reason: error instanceof Error ? error.message : String(error),
        });
        continue;
      }
      const dirLinkName =
        relativePath === "."
          ? rootLinkName
          : (path.basename(leafRoot) || rootLinkName);
      const openAiDisplayName = await this.readOpenAiDisplayName(leafRoot);
      const parsed = parseSkillFile(raw, dirLinkName, openAiDisplayName);

      if (!parsed.valid) {
        invalidLeafs.push({
          path: relativePath,
          reason: parsed.reason,
        });
        continue;
      }

      const linkName = scanMode === "local-workspace" && isValidSkillName(parsed.name)
        ? parsed.name
        : dirLinkName;
      const safeName = slugify(parsed.name) || linkName || sourceId;

      let contentHash: string;
      try {
        contentHash = await hashDirectory(leafRoot, { symlinkPolicy: "preserve-safe" });
      } catch (error) {
        invalidLeafs.push({
          path: relativePath,
          reason: error instanceof Error ? error.message : String(error),
        });
        continue;
      }

      candidates.push({
        id: `${sourceId}:${relativePath}`,
        sourceId,
        name: safeName,
        linkName,
        title: parsed.title,
        description: parsed.description,
        ...(parsed.author ? { author: parsed.author } : {}),
        relativePath,
        absolutePath: leafRoot,
        skillFilePath,
        contentHash,
        diagnostics: parsed.metadataDiagnostics.map((diagnostic) => ({
          code: diagnostic.code,
          message: diagnostic.message,
          severity: diagnostic.severity,
          retryable: false,
        })),
        valid: true,
        dedupeKey: parsed.name || relativePath,
      });
    }

    const leafs = this.dedupeCandidates(candidates, duplicateLeafs);
    leafs.sort((left, right) => left.relativePath.localeCompare(right.relativePath));
    duplicateLeafs.sort((left, right) => left.path.localeCompare(right.path));
    invalidLeafs.sort((left, right) => left.path.localeCompare(right.path));

    return {
      leafs,
      invalidLeafs,
      duplicateLeafs,
      skillFileCount: skillFiles.length,
      ...(scanWarnings.length > 0 ? { warnings: scanWarnings } : {}),
    };
  }

  private async findLocalWorkspaceSkillFiles(
    rootPath: string,
    maxDepth: number,
    scanWarnings: Warning[],
  ): Promise<string[]> {
    const discovered: string[] = [];
    const seen = new Set<string>();
    const seenLeafDirs = new Set<string>();
    const resolvedRoot = path.resolve(rootPath);
    const realRootPath = await fs.realpath(resolvedRoot).catch(() => resolvedRoot);
    const visitedRealDirs = new Set<string>([realRootPath]);
    let depthLimitNoted = false;

    const rootSkill = await this.checkSafeSkillFile(resolvedRoot, resolvedRoot, realRootPath, scanWarnings);
    if (rootSkill) {
      discovered.push(rootSkill);
      seen.add(rootSkill);
      seenLeafDirs.add(resolvedRoot);
      return discovered;
    }

    const walk = async (currentPath: string, depth: number): Promise<void> => {
      if (depth > 0) {
        const skillFile = await this.checkSafeSkillFile(currentPath, resolvedRoot, realRootPath, scanWarnings);
        if (skillFile) {
          if (!seen.has(skillFile)) {
            seen.add(skillFile);
            discovered.push(skillFile);
          }
          seenLeafDirs.add(path.resolve(currentPath));
          return;
        }
      }

      // 1. Check standard skill buckets under currentPath first so they win deduplication precedence.
      for (const bucketRel of InventoryService.PRIORITY_SKILL_DIRECTORIES) {
        const bucketSegments = bucketRel.split("/");
        const leafDepth = depth + bucketSegments.length + 1;
        if (leafDepth > maxDepth) {
          continue;
        }
        const bucketPath = path.join(currentPath, bucketRel);
        const bucketReal = await this.resolveSafeDirectory(bucketPath, resolvedRoot, realRootPath, scanWarnings);
        if (!bucketReal) {
          continue;
        }
        let bucketEntries;
        try {
          bucketEntries = await fs.readdir(bucketPath, { withFileTypes: true });
        } catch (error) {
          scanWarnings.push({
            code: "UNREADABLE_DIRECTORY",
            message: `Skipped unreadable directory '${path.relative(resolvedRoot, bucketPath) || "."}': ${String(error)}`,
          });
          continue;
        }
        bucketEntries.sort((left, right) => left.name.localeCompare(right.name));
        for (const entry of bucketEntries) {
          if (IGNORED_LOCAL_SKILL_DIRECTORIES.has(entry.name)) {
            continue;
          }
          if (!entry.isDirectory() && !entry.isSymbolicLink()) {
            continue;
          }
          const childPath = path.join(bucketPath, entry.name);
          if (seenLeafDirs.has(path.resolve(childPath))) {
            continue;
          }
          const childReal = await this.resolveSafeDirectory(childPath, resolvedRoot, realRootPath, scanWarnings);
          if (!childReal) {
            continue;
          }
          const skillFile = await this.checkSafeSkillFile(childPath, resolvedRoot, realRootPath, scanWarnings);
          if (skillFile && !seen.has(skillFile)) {
            seen.add(skillFile);
            seenLeafDirs.add(path.resolve(childPath));
            discovered.push(skillFile);
          }
        }
      }

      // 2. Recurse into remaining subdirectories up to maxDepth.
      let entries;
      try {
        entries = await fs.readdir(currentPath, { withFileTypes: true });
      } catch (error) {
        scanWarnings.push({
          code: "UNREADABLE_DIRECTORY",
          message: `Skipped unreadable directory '${path.relative(resolvedRoot, currentPath) || "."}': ${String(error)}`,
        });
        return;
      }

      const candidateDirs = entries.filter(
        (entry) =>
          (entry.isDirectory() || entry.isSymbolicLink())
          && !IGNORED_LOCAL_SKILL_DIRECTORIES.has(entry.name),
      );
      const visibleDirs = candidateDirs
        .filter((entry) => !entry.name.startsWith("."))
        .sort((left, right) => left.name.localeCompare(right.name));
      const hiddenDirs = candidateDirs
        .filter((entry) => entry.name.startsWith("."))
        .sort((left, right) => left.name.localeCompare(right.name));

      for (const entry of [...visibleDirs, ...hiddenDirs]) {
        const entryPath = path.join(currentPath, entry.name);
        if (seenLeafDirs.has(path.resolve(entryPath))) {
          continue;
        }
        const entryReal = await this.resolveSafeDirectory(entryPath, resolvedRoot, realRootPath, scanWarnings);
        if (!entryReal) {
          continue;
        }
        if (visitedRealDirs.has(entryReal)) {
          continue;
        }
        if (depth + 1 > maxDepth) {
          if (!depthLimitNoted) {
            depthLimitNoted = true;
            scanWarnings.push({
              code: "LOCAL_SCAN_MAX_DEPTH_EXCEEDED",
              message: `Skipped subdirectories deeper than maxDepth (${maxDepth}) in local workspace.`,
            });
          }
          continue;
        }
        visitedRealDirs.add(entryReal);
        await walk(entryPath, depth + 1);
      }
    };

    await walk(resolvedRoot, 0);
    return discovered;
  }

  private async resolveSafeDirectory(
    targetPath: string,
    resolvedRoot: string,
    realRootPath: string,
    scanWarnings: Warning[],
  ): Promise<string | undefined> {
    let lstats;
    try {
      lstats = await fs.lstat(targetPath);
    } catch {
      return undefined;
    }

    if (lstats.isSymbolicLink()) {
      const realTarget = await fs.realpath(targetPath).catch(() => undefined);
      if (
        !realTarget
        || (realTarget !== realRootPath && !isPathInside(realRootPath, realTarget))
      ) {
        scanWarnings.push({
          code: "OUT_OF_BOUNDS_SYMLINK",
          message: `Skipped out-of-bounds symbolic link '${path.relative(resolvedRoot, targetPath)}'.`,
        });
        return undefined;
      }
      const targetStats = await fs.stat(realTarget).catch(() => undefined);
      return targetStats?.isDirectory() ? realTarget : undefined;
    }

    if (!lstats.isDirectory()) {
      return undefined;
    }

    const realTarget = await fs.realpath(targetPath).catch(() => undefined);
    if (
      !realTarget
      || (realTarget !== realRootPath && !isPathInside(realRootPath, realTarget))
    ) {
      return undefined;
    }
    return realTarget;
  }

  private async checkSafeSkillFile(
    dirPath: string,
    resolvedRoot: string,
    realRootPath: string,
    scanWarnings: Warning[],
  ): Promise<string | undefined> {
    const skillFilePath = path.join(dirPath, "SKILL.md");
    let lstats;
    try {
      lstats = await fs.lstat(skillFilePath);
    } catch {
      return undefined;
    }

    if (lstats.isSymbolicLink()) {
      const realTarget = await fs.realpath(skillFilePath).catch(() => undefined);
      if (
        !realTarget
        || (realTarget !== realRootPath && !isPathInside(realRootPath, realTarget))
      ) {
        scanWarnings.push({
          code: "OUT_OF_BOUNDS_SYMLINK",
          message: `Skipped out-of-bounds symbolic link '${path.relative(resolvedRoot, skillFilePath)}'.`,
        });
        return undefined;
      }
    }

    const stats = await fs.stat(skillFilePath).catch(() => undefined);
    return stats?.isFile() ? skillFilePath : undefined;
  }

  async findSkillFilePaths(checkoutPath: string, requestedPath?: string): Promise<string[]> {
    return this.findSkillFiles(checkoutPath, requestedPath);
  }

  private async findSkillFiles(rootPath: string, requestedPath?: string): Promise<string[]> {
    const discovered: string[] = [];
    const seen = new Set<string>();

    const rootSkillPath = path.join(rootPath, "SKILL.md");
    if (await pathExists(rootSkillPath)) {
      discovered.push(rootSkillPath);
      seen.add(rootSkillPath);
    }

    await this.collectDirectChildSkillFiles(rootPath, discovered, seen);

    for (const relativePath of InventoryService.PRIORITY_SKILL_DIRECTORIES) {
      await this.collectDirectChildSkillFiles(path.join(rootPath, relativePath), discovered, seen);
    }

    await this.collectMonorepoSkillFiles(rootPath, discovered, seen);

    if (discovered.length === 0) {
      await this.walkSkillTree(rootPath, discovered, seen, 0);
    }

    // When a monorepo subpath was explicitly requested (e.g. `libs/cua-driver/rust`),
    // also scan within that subpath so top-level `skills/` does not shadow nested skills.
    const normalizedRequested = requestedPath?.trim().replace(/^\.\/+/, "").replace(/\/+$/, "");
    if (normalizedRequested && normalizedRequested !== ".") {
      const scopedRoot = path.resolve(rootPath, normalizedRequested);
      const realRoot = await fs.realpath(rootPath).catch(() => path.resolve(rootPath));
      const realScoped = await fs.realpath(scopedRoot).catch(() => undefined);
      const scopedStats = realScoped ? await fs.stat(realScoped).catch(() => undefined) : undefined;
      if (
        realScoped
        && scopedStats?.isDirectory()
        && (realScoped === realRoot || isPathInside(realRoot, realScoped))
      ) {
        const scopedFiles = await this.findSkillFiles(scopedRoot);
        for (const file of scopedFiles) {
          if (!seen.has(file)) {
            seen.add(file);
            discovered.push(file);
          }
        }
      }
    }

    return discovered;
  }

  private async collectDirectChildSkillFiles(
    currentPath: string,
    discovered: string[],
    seen: Set<string>,
  ): Promise<void> {
    if (!(await pathExists(currentPath))) {
      return;
    }

    const entries = await fs.readdir(currentPath, { withFileTypes: true });
    const directories = entries
      .filter(
        (entry) =>
          entry.isDirectory() &&
          !entry.isSymbolicLink() &&
          !InventoryService.IGNORED_DIRECTORIES.has(entry.name),
      )
      .sort((left, right) => left.name.localeCompare(right.name));

    for (const entry of directories) {
      const skillFilePath = path.join(currentPath, entry.name, "SKILL.md");
      if (!(await pathExists(skillFilePath)) || seen.has(skillFilePath)) {
        continue;
      }
      seen.add(skillFilePath);
      discovered.push(skillFilePath);
    }
  }

  private async collectMonorepoSkillFiles(
    rootPath: string,
    discovered: string[],
    seen: Set<string>,
  ): Promise<void> {
    for (const workspaceRoot of InventoryService.MONOREPO_WORKSPACE_ROOTS) {
      const containerPath = path.join(rootPath, workspaceRoot);
      if (!(await pathExists(containerPath))) {
        continue;
      }
      let packages;
      try {
        packages = await fs.readdir(containerPath, { withFileTypes: true });
      } catch {
        continue;
      }
      const pkgDirs = packages
        .filter(
          (entry) =>
            entry.isDirectory()
            && !entry.isSymbolicLink()
            && !entry.name.startsWith(".")
            && !InventoryService.MONOREPO_IGNORED_SUBDIRECTORIES.has(entry.name),
        )
        .sort((left, right) => left.name.localeCompare(right.name));

      for (const pkg of pkgDirs) {
        const pkgPath = path.join(containerPath, pkg.name);
        await this.collectSkillsSubdirInPackage(pkgPath, discovered, seen, 1);
      }
    }
  }

  private async collectSkillsSubdirInPackage(
    packagePath: string,
    discovered: string[],
    seen: Set<string>,
    remainingNesting: number,
  ): Promise<void> {
    let entries;
    try {
      entries = await fs.readdir(packagePath, { withFileTypes: true });
    } catch {
      return;
    }
    const subdirs = entries
      .filter(
        (entry) =>
          entry.isDirectory()
          && !entry.isSymbolicLink()
          && !entry.name.startsWith(".")
          && !InventoryService.MONOREPO_IGNORED_SUBDIRECTORIES.has(entry.name),
      )
      .sort((left, right) => left.name.localeCompare(right.name));

    for (const entry of subdirs) {
      if (entry.name.toLowerCase() === "skills") {
        await this.collectDirectChildSkillFiles(path.join(packagePath, entry.name), discovered, seen);
      } else if (remainingNesting > 0) {
        await this.collectSkillsSubdirInPackage(
          path.join(packagePath, entry.name),
          discovered,
          seen,
          remainingNesting - 1,
        );
      }
    }
  }

  private async walkSkillTree(
    currentPath: string,
    discovered: string[],
    seen: Set<string>,
    depth: number,
  ): Promise<void> {
    if (depth > 5 || !(await pathExists(currentPath))) {
      return;
    }

    const entries = await fs.readdir(currentPath, { withFileTypes: true });
    const files = entries
      .filter((entry) => entry.isFile())
      .sort((left, right) => left.name.localeCompare(right.name));
    const visibleDirectories = entries
      .filter(
        (entry) =>
          entry.isDirectory() &&
          !InventoryService.IGNORED_DIRECTORIES.has(entry.name) &&
          !entry.name.startsWith("."),
      )
      .sort((left, right) => left.name.localeCompare(right.name));
    const hiddenDirectories = entries
      .filter(
        (entry) =>
          entry.isDirectory() &&
          !InventoryService.IGNORED_DIRECTORIES.has(entry.name) &&
          entry.name.startsWith("."),
      )
      .sort((left, right) => left.name.localeCompare(right.name));

    for (const entry of files) {
      if (entry.name !== "SKILL.md") {
        continue;
      }

      const skillFilePath = path.join(currentPath, entry.name);
      if (seen.has(skillFilePath)) {
        continue;
      }
      seen.add(skillFilePath);
      discovered.push(skillFilePath);
    }

    for (const entry of [...visibleDirectories, ...hiddenDirectories]) {
      await this.walkSkillTree(path.join(currentPath, entry.name), discovered, seen, depth + 1);
    }
  }

  private dedupeCandidates(
    candidates: Array<LeafRecord & { dedupeKey: string }>,
    duplicateLeafs: DuplicateLeafRecord[],
  ): LeafRecord[] {
    const keptByKey = new Map<string, LeafRecord>();
    for (const candidate of candidates) {
      if (keptByKey.has(candidate.dedupeKey)) {
        const kept = keptByKey.get(candidate.dedupeKey)!;
        duplicateLeafs.push({
          path: candidate.relativePath,
          keptPath: kept.relativePath,
        });
        continue;
      }
      const { dedupeKey: _dedupeKey, ...leaf } = candidate;
      keptByKey.set(candidate.dedupeKey, leaf);
    }

    return [...keptByKey.values()];
  }

  private async readOpenAiDisplayName(leafRoot: string): Promise<string | undefined> {
    const configPath = path.join(leafRoot, "agents", "openai.yaml");
    if (!(await pathExists(configPath))) {
      return undefined;
    }

    try {
      const raw = await fs.readFile(configPath, "utf8");
      const match = raw.match(/^\s*display_name:\s*(?:"([^"]*)"|'([^']*)'|(.+?))\s*$/m);
      const value = match?.[1] ?? match?.[2] ?? match?.[3];
      const trimmed = value?.trim();
      return trimmed || undefined;
    } catch {
      return undefined;
    }
  }

}
export function parseSkillFile(
  raw: string,
  parentDirName: string,
  openAiDisplayName?: string,
): ParsedSkillFile {
  const lines = raw.split(/\r?\n/);
  const frontmatter = parseSkillFrontmatter(raw);
  if (!frontmatter) {
    return { valid: false, reason: "SKILL.md must start with YAML frontmatter" };
  }

  if (!Object.hasOwn(frontmatter.data, "name")) {
    return {
      valid: false,
      reason: "SKILL.md frontmatter must include required field 'name'",
    };
  }

  if (!Object.hasOwn(frontmatter.data, "description")) {
    return {
      valid: false,
      reason: "SKILL.md frontmatter must include required field 'description'",
    };
  }

  const bodyLines = lines.slice(frontmatter.bodyStartLine);
  const firstHeading = bodyLines.find((line) => line.trim().startsWith("# "));
  const rawName = (frontmatter.data.name ?? "").trim();
  const rawDescription = frontmatter.data.description ?? "";
  const rawAuthor = (frontmatter.data.author ?? "").trim();
  const metadataWarnings: string[] = [];
  const metadataDiagnostics: ParsedSkillDiagnostic[] = [];

  if (!isValidSkillName(rawName)) {
    const message =
      "name should be 1-64 chars, lowercase letters/numbers/hyphens only, with no leading/trailing hyphen or consecutive '--'";
    metadataWarnings.push(message);
    metadataDiagnostics.push({
      code: "LEAF_METADATA_WARNING",
      message,
      severity: "warning",
    });
  }

  const strippedParentDirName = parentDirName.replace(LEADING_NUMERIC_PREFIX_PATTERN, "");
  if (rawName !== parentDirName && rawName !== strippedParentDirName) {
    metadataDiagnostics.push({
      code: "LEAF_METADATA_WARNING",
      message: `name should match parent directory name '${parentDirName}'`,
      severity: "info",
    });
  }

  if (rawDescription.trim().length === 0) {
    const message = "description should be non-empty";
    metadataWarnings.push(message);
    metadataDiagnostics.push({
      code: "LEAF_METADATA_WARNING",
      message,
      severity: "warning",
    });
  }

  if (rawDescription.length > 1024) {
    const message = "description should be at most 1024 characters";
    metadataWarnings.push(message);
    metadataDiagnostics.push({
      code: "LEAF_METADATA_WARNING",
      message,
      severity: "warning",
    });
  }

  const title =
    rawName ||
    parentDirName ||
    openAiDisplayName ||
    firstHeading?.trim().slice(2).trim() ||
    "Untitled skill";

  return {
    valid: true,
    name: rawName,
    title,
    description: rawDescription.trim(),
    ...(rawAuthor ? { author: rawAuthor } : {}),
    metadataWarnings,
    metadataDiagnostics,
  };
}
