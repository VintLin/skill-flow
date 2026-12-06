import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type {
  ProjectGitIdentity,
  ProjectScopePolicy,
  ProjectScopeStatus,
  ProjectSkillOverride,
  ProjectionRecord,
} from "@skill-flow/domain/types";
import { isPathInside } from "@skill-flow/integration/utils/fs";

export type ProjectScopeFileServiceInput = {
  projectId: string;
  projectPath: string;
  git: ProjectGitIdentity;
  policy: ProjectScopePolicy;
  projections: ProjectionRecord[];
  ownedSkillOverrides?: ProjectSkillOverride[];
};

export type ProjectScopeFileMutationResult = {
  warnings: Array<{ code: string; message: string }>;
  errors: Array<{ code: string; message: string }>;
  managedExcludeEntries: string[];
  overrideEntries: ProjectSkillOverride[];
  evidence: Array<{
    role: "git-exclude" | "claude-settings";
    path: string;
    beforeFingerprint?: string;
    mutationFingerprint?: string;
  }>;
};

const START_PREFIX = "# >>> skillflow: project ";
const END_PREFIX = "# <<< skillflow: project ";

/** Owns only the external project files explicitly described by a scope policy. */
export class ProjectScopeFileService {
  async sync(input: ProjectScopeFileServiceInput): Promise<ProjectScopeFileMutationResult> {
    const result = this.emptyResult();
    if (input.git.status === "detected") {
      const entries = input.policy.exclude.enabled ? this.excludeEntries(input) : [];
      if (input.git.commonDir) {
        const excludePath = path.join(input.git.commonDir, "info", "exclude");
        const changed = await this.writeExclude(excludePath, input, entries, result);
        result.managedExcludeEntries = changed.entries;
        if (changed.beforeFingerprint || changed.mutationFingerprint) {
          result.evidence.push({
            role: "git-exclude",
            path: excludePath,
            ...(changed.beforeFingerprint ? { beforeFingerprint: changed.beforeFingerprint } : {}),
            ...(changed.mutationFingerprint ? { mutationFingerprint: changed.mutationFingerprint } : {}),
          });
        }
      }
    }

    const settingsPath = path.join(input.projectPath, ".claude", "settings.local.json");
    const override = await this.writeClaudeOverrides(
      settingsPath,
      input.policy.skillOverrides,
      input.ownedSkillOverrides ?? input.policy.skillOverrides,
      result,
    );
    result.overrideEntries = override.entries;
    if (override.beforeFingerprint || override.mutationFingerprint) {
      result.evidence.push({
        role: "claude-settings",
        path: settingsPath,
        ...(override.beforeFingerprint ? { beforeFingerprint: override.beforeFingerprint } : {}),
        ...(override.mutationFingerprint ? { mutationFingerprint: override.mutationFingerprint } : {}),
      });
    }
    return result;
  }

  async inspect(input: ProjectScopeFileServiceInput): Promise<ProjectScopeStatus["exclude"] & { overrides: ProjectScopeStatus["overrides"] }> {
    const managedEntries: string[] = [];
    const foreignEntries: string[] = [];
    let excludeStatus: ProjectScopeStatus["exclude"]["status"] = "not-applicable";
    let excludePath: string | undefined;
    if (input.git.status === "detected" && input.git.commonDir) {
      excludeStatus = "in-sync";
      excludePath = path.join(input.git.commonDir, "info", "exclude");
      try {
        const raw = await fs.readFile(excludePath, "utf8");
        const parsed = parseSkillFlowExclude(raw, input.projectId);
        if (parsed.invalid) {
          excludeStatus = "drifted";
          foreignEntries.push("PROJECT_EXCLUDE_BLOCK_INVALID");
        } else {
          managedEntries.push(...parsed.entries);
          const expected = this.excludeEntries(input);
          if (!sameStringArray(parsed.entries, expected)) excludeStatus = "drifted";
          foreignEntries.push(...parsed.foreignEntries);
        }
      } catch (error) {
        if (isMissing(error)) {
          if (this.excludeEntries(input).length > 0) excludeStatus = "drifted";
        } else {
          excludeStatus = "unavailable";
        }
      }
    }
    const settingsPath = path.join(input.projectPath, ".claude", "settings.local.json");
    const overrides = await this.inspectClaudeOverrides(settingsPath, input.policy.skillOverrides);
    return {
      status: excludeStatus,
      managedEntries,
      foreignEntries,
      ...(excludePath ? { path: excludePath } : {}),
      overrides,
    };
  }

  private excludeEntries(input: ProjectScopeFileServiceInput): string[] {
    if (!input.policy.exclude.enabled) return [];
    const worktrees = input.policy.exclude.propagateToWorktrees && input.policy.worktreeMode === "same-repository"
      ? input.git.worktrees.filter((worktree) => worktree.exists && worktree.writable)
      : input.git.worktrees.filter((worktree) => worktree.isCurrent);
    const entries = new Set<string>();
    for (const worktree of worktrees) {
      const relativeProjectPath = worktree.relativeProjectPath === "." ? "" : worktree.relativeProjectPath;
      const targetPaths = input.policy.exclude.includeManagedProjectTargets
        ? input.projections
          .filter((projection) => projection.status === "active" && projection.projectId === input.projectId)
          .map((projection) => projection.targetPath)
        : [];
      if (input.policy.exclude.includeManagedAgentFiles && input.policy.skillOverrides.length > 0) {
        targetPaths.push(path.join(worktree.topPath, relativeProjectPath, ".claude", "settings.local.json"));
      }
      for (const targetPath of targetPaths) {
        const expectedPath = worktree.isCurrent && path.resolve(worktree.projectPath) === path.resolve(input.projectPath)
          ? targetPath
          : path.join(worktree.topPath, relativeProjectPath, path.relative(input.projectPath, targetPath));
        if (!isPathInside(worktree.projectPath, expectedPath)) continue;
        const relative = path.relative(worktree.topPath, expectedPath);
        if (!relative || relative.startsWith("..") || path.isAbsolute(relative)) continue;
        entries.add(`/${relative.split(path.sep).join("/")}`);
      }
    }
    return [...entries].sort();
  }

  private async writeExclude(
    excludePath: string,
    input: ProjectScopeFileServiceInput,
    entries: string[],
    result: ProjectScopeFileMutationResult,
  ): Promise<{ entries: string[]; beforeFingerprint?: string; mutationFingerprint?: string }> {
    const before = await readFileState(excludePath);
    if (before.invalid) {
      result.errors.push({ code: "PROJECT_EXCLUDE_BLOCK_INVALID", message: `SkillFlow exclude block in '${excludePath}' is incomplete. The file was left unchanged.` });
      return { entries: [], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    }
    const parsed = parseSkillFlowExclude(before.text, input.projectId);
    if (parsed.invalid) {
      result.errors.push({ code: "PROJECT_EXCLUDE_BLOCK_INVALID", message: `SkillFlow exclude block in '${excludePath}' is incomplete. The file was left unchanged.` });
      return { entries: [], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    }
    const newline = before.text.includes("\r\n") ? "\r\n" : "\n";
    const next = renderExclude(before.text, input.projectId, input.git.canonicalRepositoryKey ?? input.git.commonDir ?? "repository", entries, newline);
    if (next === before.text) return { entries, ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    try {
      const latestBeforeWrite = await readFileState(excludePath);
      if (!sameFileState(before, latestBeforeWrite)) {
        result.warnings.push({ code: "PROJECT_EXCLUDE_CONCURRENT_CHANGE", message: `Git exclude '${excludePath}' changed while SkillFlow was preparing an update. The file was left unchanged.` });
        return { entries: parsed.entries, ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
      }
      await writeAtomic(excludePath, next, before.mode ?? 0o644);
    } catch (error) {
      result.warnings.push({ code: "PROJECT_EXCLUDE_WRITE_FAILED", message: `Unable to update Git exclude '${excludePath}': ${formatError(error)}` });
      return { entries: parsed.entries, ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    }
    const after = await readFileState(excludePath);
    return { entries, ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}), ...(after.fingerprint ? { mutationFingerprint: after.fingerprint } : {}) };
  }

  private async writeClaudeOverrides(
    settingsPath: string,
    desiredEntries: ProjectSkillOverride[],
    ownedEntries: ProjectSkillOverride[],
    result: ProjectScopeFileMutationResult,
  ): Promise<{ entries: ProjectSkillOverride[]; beforeFingerprint?: string; mutationFingerprint?: string }> {
    const before = await readFileState(settingsPath);
    if (desiredEntries.length === 0 && before.missing) {
      return { entries: [] };
    }
    if (before.invalid) {
      result.errors.push({ code: "PROJECT_OVERRIDE_FILE_INVALID", message: `Claude Code settings '${settingsPath}' is not valid JSON. The file was left unchanged.` });
      return { entries: [], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    }
    let object: Record<string, unknown> = {};
    if (before.text) {
      try {
        const parsed: unknown = JSON.parse(before.text);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("root must be an object");
        object = parsed as Record<string, unknown>;
      } catch (error) {
        result.errors.push({ code: "PROJECT_OVERRIDE_FILE_INVALID", message: `Claude Code settings '${settingsPath}' is not safe to modify: ${formatError(error)}` });
        return { entries: [], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
      }
    }
    const current = object.skillOverrides;
    if (current !== undefined && (!current || typeof current !== "object" || Array.isArray(current))) {
      result.errors.push({ code: "PROJECT_OVERRIDE_FILE_INVALID", message: `Claude Code settings '${settingsPath}' has a non-object skillOverrides value. The file was left unchanged.` });
      return { entries: [], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
    }
    const skillOverrides = { ...(current as Record<string, unknown> | undefined) };
    const unique = new Map<string, ProjectSkillOverride>();
    for (const entry of desiredEntries) {
      if (entry.target !== "claude-code") continue;
      const existing = unique.get(entry.skillName);
      if (existing && (existing.sourceId !== entry.sourceId || existing.leafId !== entry.leafId)) {
        result.errors.push({ code: "PROJECT_OVERRIDE_CONFLICT", message: `More than one Skill maps to Claude Code skill '${entry.skillName}'.` });
        continue;
      }
      unique.set(entry.skillName, entry);
    }
    for (const [name, entry] of unique) {
      const existing = skillOverrides[name];
      if (existing !== undefined && existing !== "off") {
        result.warnings.push({ code: "PROJECT_OVERRIDE_USER_OWNED", message: `Claude Code override '${name}' already has a user-owned value and was preserved.` });
        unique.delete(name);
        continue;
      }
      skillOverrides[name] = "off";
      unique.set(name, entry);
    }
    const desiredNames = new Set(desiredEntries.map((entry) => entry.skillName));
    const ownedNames = new Set(ownedEntries.map((entry) => entry.skillName));
    for (const name of Object.keys(skillOverrides)) {
      if (!desiredNames.has(name) && ownedNames.has(name) && skillOverrides[name] === "off") {
        delete skillOverrides[name];
      }
    }
    for (const entry of ownedEntries) {
      if (!desiredNames.has(entry.skillName) && skillOverrides[entry.skillName] !== undefined && skillOverrides[entry.skillName] !== "off") {
        result.warnings.push({ code: "PROJECT_OVERRIDE_USER_OWNED", message: `Claude Code override '${entry.skillName}' changed after SkillFlow wrote it and was preserved.` });
      }
    }
    if (Object.keys(skillOverrides).length > 0) object.skillOverrides = skillOverrides;
    else delete object.skillOverrides;
    const next = JSON.stringify(object, null, 2) + "\n";
    if (next !== before.text) {
      try {
        await writeAtomic(settingsPath, next, before.mode ?? 0o600);
      } catch (error) {
        result.warnings.push({ code: "PROJECT_OVERRIDE_WRITE_FAILED", message: `Unable to update Claude Code settings '${settingsPath}': ${formatError(error)}` });
        return { entries: [...unique.values()], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}) };
      }
    }
    const after = await readFileState(settingsPath);
    return { entries: [...unique.values()], ...(before.fingerprint ? { beforeFingerprint: before.fingerprint } : {}), ...(after.fingerprint ? { mutationFingerprint: after.fingerprint } : {}) };
  }

  private async inspectClaudeOverrides(settingsPath: string, desiredEntries: ProjectSkillOverride[]): Promise<ProjectScopeStatus["overrides"]> {
    const checkedAt = new Date().toISOString();
    const base: ProjectScopeStatus["overrides"] = { supported: true, settingsPath, entries: [], conflicts: [], checkedAt };
    const raw = await readFileState(settingsPath);
    if (raw.missing) return base;
    if (raw.invalid) return { ...base, conflicts: desiredEntries.map((entry) => ({ skillName: entry.skillName, existingValue: null, reason: "invalid-file" as const })) };
    let parsed: unknown;
    try { parsed = JSON.parse(raw.text); } catch { return { ...base, conflicts: desiredEntries.map((entry) => ({ skillName: entry.skillName, existingValue: null, reason: "invalid-file" as const })) }; }
    const values = parsed && typeof parsed === "object" && !Array.isArray(parsed) ? (parsed as Record<string, unknown>).skillOverrides : undefined;
    for (const entry of desiredEntries) {
      if (!values || typeof values !== "object" || Array.isArray(values)) continue;
      if ((values as Record<string, unknown>)[entry.skillName] === "off") base.entries.push(entry);
      else if ((values as Record<string, unknown>)[entry.skillName] !== undefined) base.conflicts.push({ skillName: entry.skillName, existingValue: (values as Record<string, unknown>)[entry.skillName], reason: "user-owned" });
    }
    return base;
  }

  private emptyResult(): ProjectScopeFileMutationResult {
    return { warnings: [], errors: [], managedExcludeEntries: [], overrideEntries: [], evidence: [] };
  }
}

function parseSkillFlowExclude(text: string, projectId: string): { entries: string[]; foreignEntries: string[]; invalid: boolean } {
  const lines = text.split(/\r?\n/);
  const entries: string[] = [];
  const foreignEntries: string[] = [];
  let inside = false;
  let found = false;
  for (const line of lines) {
    if (line.startsWith(START_PREFIX)) {
      if (inside) return { entries: [], foreignEntries: [], invalid: true };
      inside = line.startsWith(`${START_PREFIX}${projectId} `);
      if (inside) { found = true; continue; }
    }
    if (line.startsWith(END_PREFIX)) {
      if (inside && !line.startsWith(`${END_PREFIX}${projectId} `)) return { entries: [], foreignEntries: [], invalid: true };
      if (inside) { inside = false; continue; }
    }
    if (inside && line.trim()) entries.push(line.trim());
    else if (!inside && line.trim() && !line.startsWith("#")) foreignEntries.push(line.trim());
  }
  return { entries: found && inside ? [] : entries, foreignEntries, invalid: inside };
}

function renderExclude(text: string, projectId: string, repositoryKey: string, entries: string[], newline: string): string {
  const lines = text.split(/\r?\n/);
  const kept: string[] = [];
  let inside = false;
  for (const line of lines) {
    if (line.startsWith(START_PREFIX) && line.startsWith(`${START_PREFIX}${projectId} `)) { inside = true; continue; }
    if (inside && line.startsWith(`${END_PREFIX}${projectId} `)) { inside = false; continue; }
    if (!inside) kept.push(line);
  }
  const base = kept.join(newline);
  if (entries.length > 0) {
    const separator = base.length > 0 && !base.endsWith(newline) ? newline : "";
    return base + separator + [
      `${START_PREFIX}${projectId} ${repositoryKey} >>>`,
      ...entries,
      `${END_PREFIX}${projectId} <<<`,
    ].join(newline) + newline;
  }
  return base;
}

async function readFileState(filePath: string): Promise<{ text: string; fingerprint?: string; mode?: number; missing: boolean; invalid: boolean }> {
  try {
    const [text, stats] = await Promise.all([fs.readFile(filePath, "utf8"), fs.stat(filePath)]);
    return { text, fingerprint: fingerprint(text), mode: stats.mode & 0o777, missing: false, invalid: false };
  } catch (error) {
    if (isMissing(error)) return { text: "", missing: true, invalid: false };
    return { text: "", missing: false, invalid: true };
  }
}

async function writeAtomic(filePath: string, content: string, mode: number): Promise<void> {
  await fs.mkdir(path.dirname(filePath), { recursive: true });
  const tempPath = `${filePath}.${process.pid}.${crypto.randomUUID()}.tmp`;
  try {
    const handle = await fs.open(tempPath, "w", mode);
    try {
      await handle.writeFile(content, "utf8");
      await handle.sync();
    } finally {
      await handle.close();
    }
    await fs.rename(tempPath, filePath);
  } finally {
    await fs.rm(tempPath, { force: true }).catch(() => undefined);
  }
}

function fingerprint(text: string): string {
  return crypto.createHash("sha256").update(text).digest("hex");
}

function sameStringArray(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((item, index) => item === right[index]);
}

function sameFileState(
  left: { missing: boolean; fingerprint?: string },
  right: { missing: boolean; fingerprint?: string },
): boolean {
  return left.missing === right.missing && left.fingerprint === right.fingerprint;
}

function isMissing(error: unknown): boolean {
  return Boolean(error && typeof error === "object" && "code" in error && (error.code === "ENOENT" || error.code === "ENOTDIR"));
}

function formatError(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}
