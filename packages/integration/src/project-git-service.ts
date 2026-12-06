import fs from "node:fs/promises";
import path from "node:path";
import type {
  ProjectGitIdentity,
  ProjectGitRepositoryKind,
  ProjectWorktreeRecord,
} from "@skill-flow/domain/types";
import { git } from "./utils/git.js";

export type ProjectGitDiscoveryResult =
  | { ok: true; data: ProjectGitIdentity }
  | { ok: false; code: "PROJECT_GIT_UNAVAILABLE" | "PROJECT_GIT_UNREADABLE"; message: string; data: ProjectGitIdentity };

/** Read-only Git boundary and worktree discovery for a registered project. */
export class ProjectGitService {
  async discover(projectPath: string): Promise<ProjectGitDiscoveryResult> {
    const resolvedProjectPath = await fs.realpath(projectPath).catch(() => path.resolve(projectPath));
    const detectedAt = new Date().toISOString();
    try {
      const [topPathRaw, gitDirRaw, commonDirRaw, bareRaw, superProjectRaw] = await Promise.all([
        git(["rev-parse", "--show-toplevel"], { cwd: resolvedProjectPath }),
        git(["rev-parse", "--git-dir"], { cwd: resolvedProjectPath }),
        git(["rev-parse", "--git-common-dir"], { cwd: resolvedProjectPath }),
        git(["rev-parse", "--is-bare-repository"], { cwd: resolvedProjectPath }),
        git(["rev-parse", "--show-superproject-working-tree"], { cwd: resolvedProjectPath }).catch(() => ""),
      ]);
      const topPath = await fs.realpath(topPathRaw);
      const absoluteGitDir = await fs.realpath(path.resolve(topPath, gitDirRaw));
      const commonDir = await fs.realpath(path.resolve(topPath, commonDirRaw));
      const relativeProjectPath = path.relative(topPath, resolvedProjectPath);
      if (path.isAbsolute(relativeProjectPath) || relativeProjectPath.startsWith("..")) {
        return this.unavailable("PROJECT_GIT_UNREADABLE", "Project path is outside the detected Git worktree.", detectedAt);
      }

      const topGitEntry = await fs.lstat(path.join(topPath, ".git"));
      const kind: ProjectGitRepositoryKind = bareRaw === "true"
        ? "bare-worktree"
        : superProjectRaw.trim()
          ? "submodule"
          : topGitEntry.isFile()
            ? "linked-worktree"
            : "repository";
      const worktrees = await this.discoverWorktrees(topPath, relativeProjectPath, resolvedProjectPath);
      const identity: ProjectGitIdentity = {
        status: "detected",
        kind,
        topPath,
        commonDir,
        canonicalRepositoryKey: commonDir,
        currentRelativeProjectPath: relativeProjectPath || ".",
        worktrees,
        detectedAt,
      };
      void absoluteGitDir;
      return { ok: true, data: identity };
    } catch (error) {
      const code = isGitUnavailableError(error) ? "PROJECT_GIT_UNAVAILABLE" : "PROJECT_GIT_UNREADABLE";
      return this.unavailable(code, `Unable to inspect Git metadata for '${resolvedProjectPath}': ${formatError(error)}`, detectedAt);
    }
  }

  private async discoverWorktrees(
    currentTopPath: string,
    relativeProjectPath: string,
    currentProjectPath: string,
  ): Promise<ProjectWorktreeRecord[]> {
    const output = await git(["worktree", "list", "--porcelain"], { cwd: currentTopPath }).catch(() => "");
    const paths = parseWorktreePaths(output);
    const records: ProjectWorktreeRecord[] = [];
    for (const [index, topPath] of paths.entries()) {
      const realTopPath = await fs.realpath(topPath).catch(() => path.resolve(topPath));
      const projectPath = path.resolve(realTopPath, relativeProjectPath);
      const exists = await isDirectory(projectPath);
      records.push({
        worktreeId: realTopPath,
        topPath: realTopPath,
        projectPath: realTopPath === currentTopPath ? currentProjectPath : projectPath,
        relativeProjectPath: relativeProjectPath || ".",
        isCurrent: realTopPath === currentTopPath,
        isMain: index === 0,
        exists,
        writable: exists && await isWritable(projectPath),
      });
    }
    if (records.length === 0) {
      records.push({
        worktreeId: currentTopPath,
        topPath: currentTopPath,
        projectPath: currentProjectPath,
        relativeProjectPath: relativeProjectPath || ".",
        isCurrent: true,
        isMain: true,
        exists: true,
        writable: await isWritable(currentProjectPath),
      });
    }
    return records;
  }

  private unavailable(
    code: "PROJECT_GIT_UNAVAILABLE" | "PROJECT_GIT_UNREADABLE",
    message: string,
    detectedAt: string,
  ): ProjectGitDiscoveryResult {
    return {
      ok: false,
      code,
      message,
      data: { status: code === "PROJECT_GIT_UNAVAILABLE" ? "unavailable" : "unreadable", kind: "none", worktrees: [], detectedAt },
    };
  }
}

function parseWorktreePaths(output: string): string[] {
  return output.split(/\r?\n/)
    .filter((line) => line.startsWith("worktree "))
    .map((line) => line.slice("worktree ".length).trim())
    .filter(Boolean);
}

async function isDirectory(targetPath: string): Promise<boolean> {
  return (await fs.stat(targetPath).catch(() => undefined))?.isDirectory() ?? false;
}

async function isWritable(targetPath: string): Promise<boolean> {
  try {
    await fs.access(targetPath, fs.constants.W_OK);
    return true;
  } catch {
    return false;
  }
}

function isGitUnavailableError(error: unknown): boolean {
  if (Boolean(error && typeof error === "object" && "code" in error && (error.code === "ENOENT" || error.code === "ENOTDIR"))) return true;
  const candidate = typeof error === "object" && error !== null
    ? `${formatError(error)} ${"stderr" in error ? String(error.stderr) : ""}`
    : String(error);
  return candidate.toLowerCase().includes("not a git repository");
}

function formatError(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}
