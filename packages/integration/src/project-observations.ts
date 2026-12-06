import fs from "node:fs/promises";
import type { Dirent, Stats } from "node:fs";
import crypto from "node:crypto";
import { execFile } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { getStateRoot } from "./utils/constants.js";

const execFileAsync = promisify(execFile);

function isMissingFilesystemError(error: unknown): boolean {
  return typeof error === "object"
    && error !== null
    && "code" in error
    && (error.code === "ENOENT" || error.code === "ENOTDIR");
}

export type ProjectObservation = {
  tool: string;
  projectId: string;
  title: string;
  observedAt: string;
  projectPath?: string;
};

type ProjectObservationDiscovery = "claude" | "codex" | "gemini" | "opencode" | "generic" | "none";

export type ProjectObservationSource = {
  sourceId: string;
  parserRevision: string;
  roots: (homeDir: string) => string[];
  discovery: ProjectObservationDiscovery;
  includeFile?: (filePath: string) => boolean;
  includeRecord?: (value: unknown) => boolean;
  sqliteTables?: readonly string[];
  sqliteColumns?: readonly string[];
};

export type ProjectObservationScanStatus = "complete" | "partial" | "failed" | "unsupported";

export type ProjectObservationSourceStatus = {
  sourceId: string;
  status: ProjectObservationScanStatus;
  error?: string;
};

export type ProjectObservationCacheStats = {
  fullCacheHit: boolean;
  reusedFiles: number;
  incrementallyParsedFiles: number;
  fullyParsedFiles: number;
  removedFiles: number;
  bytesRead: number;
};

export type ProjectObservationScanResult = {
  observations: ProjectObservation[];
  status: ProjectObservationScanStatus;
  sources: ProjectObservationSourceStatus[];
  cacheStats: ProjectObservationCacheStats;
};

const projectObservationSource = (
  sourceId: string,
  relativeRoots: string[],
  discovery: ProjectObservationDiscovery = "generic",
  parserRevision = `${sourceId}-project-observation@1`,
  options: Pick<ProjectObservationSource, "includeFile" | "includeRecord" | "sqliteTables" | "sqliteColumns"> = {},
): ProjectObservationSource => ({
  sourceId,
  parserRevision,
  roots: (homeDir) => relativeRoots.map((relativeRoot) => path.join(homeDir, relativeRoot)),
  discovery,
  ...options,
});

function piSessionRecord(value: unknown): boolean {
  if (typeof value !== "object" || value === null) return false;
  const record = value as Record<string, unknown>;
  return record.type === "session" || record.type === "message";
}

function workBuddySessionRecord(value: unknown): boolean {
  if (typeof value !== "object" || value === null) return false;
  const record = value as Record<string, unknown>;
  if (Array.isArray(record.sessions)) return true;
  return typeof record.cwd === "string"
    && (record.type === "message" || record.type === "function_call" || record.type === "session");
}

function codeBuddySessionRecord(value: unknown): boolean {
  if (typeof value !== "object" || value === null) return false;
  const record = value as Record<string, unknown>;
  return record.type === "message" || record.type === "assistant";
}

function qoderSessionRecord(value: unknown): boolean {
  if (typeof value !== "object" || value === null) return false;
  const record = value as Record<string, unknown>;
  return record.type === "workspace-directories"
    || record.type === "user"
    || record.type === "assistant";
}

const PROJECT_OBSERVATION_SOURCE_DEFINITIONS: readonly ProjectObservationSource[] = [
  projectObservationSource("claude-code", [".claude/projects", ".claude/transcripts"], "claude", "claude-project-observation@2"),
  projectObservationSource("codex", [".codex/sessions", ".codex/archived_sessions"], "codex", "codex-project-observation@2"),
  projectObservationSource("zcode", [".zcode/cli/db/db.sqlite"], "generic", "zcode-project-observation@1", { sqliteTables: ["session"], sqliteColumns: ["directory"] }),
  projectObservationSource("cursor", [".cursor/projects", "Library/Application Support/Cursor/User/globalStorage/state.vscdb"], "none"),
  projectObservationSource("grok", [".grok/sessions"], "generic", "grok-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "chat_history.jsonl" || path.basename(filePath) === ".cwd", includeRecord: (value) => typeof value === "object" && value !== null && ("cwd" in value || (value as Record<string, unknown>).type === "session") }),
  projectObservationSource("grok-build", [".grok/sessions"], "generic", "grok-build-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "chat_history.jsonl" || path.basename(filePath) === ".cwd", includeRecord: (value) => typeof value === "object" && value !== null && ("cwd" in value || (value as Record<string, unknown>).type === "session") }),
  projectObservationSource("pi", [".pi/agent/sessions"], "generic", "pi-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("pi-coding-agent", [".pi/agent/sessions"], "generic", "pi-coding-agent-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("omp", [".omp/agent/sessions"], "generic", "omp-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("workbuddy", [".workbuddy-ai/projects", ".workbuddy/projects", ".workbuddy-ai/app"], "generic", "workbuddy-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "sessions.json" || filePath.endsWith(".jsonl"), includeRecord: workBuddySessionRecord }),
  projectObservationSource("codebuddy", [".codebuddy/projects"], "generic", "codebuddy-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl") && filePath.includes(`${path.sep}projects${path.sep}`), includeRecord: codeBuddySessionRecord }),
  projectObservationSource("trae", [".trae/sessions"], "none"),
  projectObservationSource("trae-cn", [".trae-cn/sessions"], "none"),
  projectObservationSource("trae-cli", ["Library/Caches/trae-cli/sessions"], "generic", "trae-cli-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "session.json", includeRecord: (value) => typeof value === "object" && value !== null && (value as Record<string, unknown>).metadata !== undefined }),
  projectObservationSource("kimi-code", [".kimi-code/sessions", ".kimi/sessions"], "generic", "kimi-code-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("opencode", [".config/opencode", ".opencode", ".local/share/opencode"], "opencode", "opencode-project-observation@3"),
  projectObservationSource("minimax-code", [".minimax/v2/sqlite/runtime-state.sqlite", ".minimax-code/v2/sqlite/runtime-state.sqlite", ".mavis/v2/sqlite/runtime-state.sqlite"], "generic", "minimax-code-project-observation@1", { sqliteTables: ["local_runtime_sessions"], sqliteColumns: ["workspace_dir", "project_workspace_dir"] }),
  projectObservationSource("mcode", [".minimax/v2/sqlite/runtime-state.sqlite", ".minimax-code/v2/sqlite/runtime-state.sqlite", ".mavis/v2/sqlite/runtime-state.sqlite"], "generic", "mcode-project-observation@1", { sqliteTables: ["local_runtime_sessions"], sqliteColumns: ["workspace_dir", "project_workspace_dir"] }),
  projectObservationSource("mimocode", [".local/share/mimocode/mimocode.db"]),
  projectObservationSource("hermes-agent", [".hermes"], "none"),
  projectObservationSource("hermes", [".hermes"], "none"),
  projectObservationSource("openclaw", [".openclaw/agents", ".openclaw"], "none"),
  projectObservationSource("github-copilot", [".copilot/session-state", "Library/Application Support/Code/User/globalStorage/github.copilot-chat"], "none"),
  projectObservationSource("copilot-cli", [".copilot/session-state"], "generic", "copilot-cli-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "events.jsonl", includeRecord: (value) => typeof value === "object" && value !== null && typeof (value as Record<string, unknown>).type === "string" && String((value as Record<string, unknown>).type).startsWith("session.") }),
  projectObservationSource("gemini-cli", [".gemini/history", ".gemini/tmp"], "gemini", "gemini-project-observation@2"),
  projectObservationSource("windsurf", [".codeium/windsurf"], "none"),
  projectObservationSource("amp", [".local/share/amp/threads"], "none"),
  projectObservationSource("kiro", [".kiro", "Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent"], "none"),
  projectObservationSource("roo-code", [".roo", "Library/Application Support/Code/User/globalStorage/rooveterinaryinc.roo-cline"], "generic", "roo-code-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "history_item.json" || path.basename(filePath) === "_index.json" }),
  projectObservationSource("cline", [".cline", "Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"], "generic", "cline-project-observation@1", { includeFile: (filePath) => path.basename(filePath) === "taskHistory.json" }),
  projectObservationSource("deepseek-harness", [".dsh/sessions"]),
  projectObservationSource("dsh", [".dsh/sessions"]),
  projectObservationSource("antigravity", [".gemini/antigravity"], "none"),
  projectObservationSource("junie", [".junie"], "none"),
  projectObservationSource("mistral-vibe", [".vibe"], "none"),
  projectObservationSource("openhands", [".openhands"], "none"),
  projectObservationSource("qoder", [".qoder/projects"], "generic", "qoder-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: qoderSessionRecord }),
  projectObservationSource("qoder-cn", [".qoder-cn/projects"], "generic", "qoder-cn-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: qoderSessionRecord }),
  projectObservationSource("qwen-code", [".qwen/tmp"], "generic", "qwen-code-project-observation@1", { includeFile: (filePath) => filePath.includes(`${path.sep}chats${path.sep}`) && filePath.endsWith(".jsonl"), includeRecord: (value) => typeof value === "object" && value !== null && ((value as Record<string, unknown>).type === "user" || (value as Record<string, unknown>).type === "assistant") }),
  projectObservationSource("zencoder", [".zencoder"], "none"),
  projectObservationSource("kilo-code", [".kilocode"], "none"),
  projectObservationSource("kilo", [".local/share/kilo", ".config/kilo"], "generic", "kilo-project-observation@1", { sqliteTables: ["session"], sqliteColumns: ["directory"] }),
  projectObservationSource("goose", [".config/goose"], "none"),
  projectObservationSource("alma", ["Library/Application Support/alma/chat_threads.db", ".config/alma/chat_threads.db"], "none"),
  projectObservationSource("cindy", [".cindy"], "none"),
  projectObservationSource("codearts-agent", [".codearts-agent"], "generic", "codearts-agent-project-observation@1", { sqliteTables: ["session"], sqliteColumns: ["directory"] }),
  projectObservationSource("cola", [".cola/sessions"], "generic", "cola-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("craft-agent", [".craft-agent/workspaces"], "generic", "craft-agent-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
  projectObservationSource("dimagent", [".dimcode/v2/dimcode.sqlite", ".dimcode/v2/rust/dimcode.sqlite", ".dimcode/rust/dimcode.sqlite"], "generic", "dimagent-project-observation@1", { sqliteTables: ["sessions"], sqliteColumns: ["cwd"] }),
  projectObservationSource("droid", [".factory/sessions"], "none"),
  projectObservationSource("devin", [".local/share/devin/cli/sessions.db"], "generic", "devin-project-observation@1", { sqliteTables: ["sessions"], sqliteColumns: ["working_directory"] }),
  projectObservationSource("kiki", [".kiki/sessions"], "generic", "kiki-project-observation@1", { includeFile: (filePath) => filePath.endsWith(".jsonl"), includeRecord: piSessionRecord }),
];

export const PROJECT_OBSERVATION_SOURCES = PROJECT_OBSERVATION_SOURCE_DEFINITIONS;

type ProjectObservationFileCache = {
  size: number;
  mtimeMs: number;
  ino?: number;
  prefixLength: number;
  prefixHash: string;
  offset: number;
  remainder: string;
  observations: ProjectObservation[];
};

type IncrementalFileScan = {
  file: ProjectObservationFileCache;
  mode: "reused" | "incremental" | "full";
  bytesRead: number;
};

type ObservationScanStats = Omit<ProjectObservationCacheStats, "fullCacheHit">;

function emptyObservationScanStats(): ObservationScanStats {
  return {
    reusedFiles: 0,
    incrementallyParsedFiles: 0,
    fullyParsedFiles: 0,
    removedFiles: 0,
    bytesRead: 0,
  };
}

function addObservationScanStats(
  target: ObservationScanStats,
  source: ObservationScanStats,
): void {
  target.reusedFiles += source.reusedFiles;
  target.incrementallyParsedFiles += source.incrementallyParsedFiles;
  target.fullyParsedFiles += source.fullyParsedFiles;
  target.removedFiles += source.removedFiles;
  target.bytesRead += source.bytesRead;
}

type ProjectObservationCache = {
  schemaVersion: 2;
  sources: Record<string, {
    parserRevision: string;
    signature: string;
    observations: ProjectObservation[];
    files: Record<string, ProjectObservationFileCache>;
  }>;
};

export type CodexSessionLike = {
  session_meta?: {
    payload?: {
      cwd?: string;
      git?: { repository_url?: string };
    };
  };
  observedAt?: string;
};

type SessionPayload = {
  cwd?: string;
  projectPath?: string;
  workspace_root?: string;
  directories?: string[];
  git?: { repository_url?: string };
};

function normalizeProjectPath(inputPath: string | undefined): string | null {
  const trimmedPath = inputPath?.trim();
  if (!trimmedPath) {
    return null;
  }

  const isWindowsPath = /^[A-Za-z]:[\\/]/.test(trimmedPath) || trimmedPath.includes("\\");
  const normalized = isWindowsPath
    ? path.win32.normalize(path.win32.isAbsolute(trimmedPath) ? trimmedPath : path.win32.resolve(trimmedPath))
    : path.resolve(trimmedPath);
  const root = isWindowsPath ? path.win32.parse(normalized).root : path.parse(normalized).root;
  return (normalized === root ? normalized : normalized.replace(/[\\/]+$/, "")) || null;
}

function basenameMaybe(inputPath: string | undefined): string | null {
  const normalizedPath = normalizeProjectPath(inputPath);
  if (!normalizedPath) {
    return null;
  }
  const base = /^[A-Za-z]:[\\/]/.test(normalizedPath) || normalizedPath.includes("\\")
    ? path.win32.basename(normalizedPath)
    : path.basename(normalizedPath);
  return base || null;
}

function toIsoString(value: unknown): string | null {
  if (typeof value !== "string") {
    return null;
  }
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) {
    return null;
  }
  return date.toISOString();
}

function repositoryUrlToProjectId(repositoryUrl: string): string | null {
  // Keep GitHub's established owner/repository identity while retaining the
  // host and full namespace for GitLab and self-hosted Git servers.
  let rawPath: string | null = null;
  let host: string | null = null;

  if (/^https?:\/\//i.test(repositoryUrl)) {
    try {
      const url = new URL(repositoryUrl);
      host = url.hostname.toLowerCase();
      rawPath = url.pathname;
    } catch {
      rawPath = null;
    }
  } else {
    const scpLike = repositoryUrl.match(/^[^@]+@[^:]+:(.+)$/);
    if (scpLike) {
      host = repositoryUrl.slice(repositoryUrl.indexOf("@") + 1, repositoryUrl.indexOf(":"));
      rawPath = `/${scpLike[1]}`;
    }
  }

  if (!rawPath) {
    return null;
  }

  const cleaned = rawPath.replace(/\.git$/i, "").replace(/^\/+/, "");
  const parts = cleaned.split("/").filter(Boolean);
  if (parts.length < 2) {
    return null;
  }
  return host === "github.com"
    ? `${parts[0]}/${parts[1]}`
    : `${host ?? "unknown-host"}/${parts.join("/")}`;
}

function deriveProjectIdentity(args: {
  repositoryUrl: string | undefined;
  projectPath: string | undefined;
}): { projectId: string; title: string; projectPath?: string } | null {
  const projectPath = normalizeProjectPath(args.projectPath);
  const repositoryProjectId = args.repositoryUrl
    ? repositoryUrlToProjectId(args.repositoryUrl)
    : null;
  const projectId = repositoryProjectId ?? projectPath;

  if (!projectId) {
    return null;
  }

  return {
    projectId,
    title: basenameMaybe(projectPath ?? projectId) ?? projectId,
    ...(projectPath ? { projectPath } : {}),
  };
}

export function collectProjectObservationsFromCodexSessions(
  codexSessions: CodexSessionLike[],
): ProjectObservation[] {
  return collectProjectObservationsFromSessionPayloads(
    codexSessions.map((session) => ({
      ...(session.session_meta?.payload
        ? { payload: session.session_meta.payload }
        : {}),
      ...(session.observedAt ? { observedAt: session.observedAt } : {}),
    })),
    "codex",
  );
}

function collectProjectObservationsFromSessionPayloads(
  sessions: Array<{ payload?: SessionPayload; observedAt?: string }>,
  tool: ProjectObservation["tool"],
): ProjectObservation[] {
  return sessions
    .map((session) => {
      const payload = session.payload;
      const projectPath = payload?.cwd
        ?? payload?.projectPath
        ?? payload?.workspace_root
        ?? payload?.directories?.[0];
      const observedAt =
        toIsoString(session.observedAt) ?? new Date(0).toISOString();
      const project = deriveProjectIdentity({
        repositoryUrl: payload?.git?.repository_url,
        projectPath,
      });

      if (!project) {
        return null;
      }

      return {
        tool,
        projectId: project.projectId,
        title: project.title,
        observedAt,
        ...(project.projectPath ? { projectPath: project.projectPath } : {}),
      } satisfies ProjectObservation;
    })
    .filter((observation): observation is ProjectObservation => observation !== null);
}

async function readDirSafe(dirPath: string): Promise<string[]> {
  try {
    return await fs.readdir(dirPath);
  } catch (error) {
    if (!isMissingFilesystemError(error)) {
      throw error;
    }
    return [];
  }
}

async function readFileSafe(filePath: string): Promise<string | null> {
  try {
    return await fs.readFile(filePath, "utf8");
  } catch (error) {
    if (!isMissingFilesystemError(error)) {
      throw error;
    }
    return null;
  }
}

async function statMtimeIso(filePath: string): Promise<string | null> {
  try {
    const stat = await fs.stat(filePath);
    return stat.mtime.toISOString();
  } catch (error) {
    if (!isMissingFilesystemError(error)) {
      throw error;
    }
    return null;
  }
}

async function collectFilesMatching(
  rootDir: string,
  matcher: (filePath: string) => boolean,
  maxDepth = 4,
): Promise<string[]> {
  let rootStat: Stats | null;
  try {
    rootStat = await fs.stat(rootDir);
  } catch (error) {
    if (!isMissingFilesystemError(error)) {
      throw error;
    }
    rootStat = null;
  }
  if (rootStat?.isFile()) {
    return matcher(rootDir) ? [rootDir] : [];
  }

  async function visit(currentDir: string, depth: number): Promise<string[]> {
    if (depth > maxDepth) {
      return [];
    }

    let entries: Dirent[];
    try {
      entries = await fs.readdir(currentDir, { withFileTypes: true });
    } catch (error) {
      if (!isMissingFilesystemError(error)) {
        throw error;
      }
      entries = [];
    }
    const matches: string[] = [];

    for (const entry of entries) {
      const entryPath = path.join(currentDir, entry.name);
      if (entry.isDirectory()) {
        matches.push(...(await visit(entryPath, depth + 1)));
        continue;
      }
      if (entry.isFile() && matcher(entryPath)) {
        matches.push(entryPath);
      }
    }

    return matches;
  }

  return visit(rootDir, 0);
}

async function readSessionPayloadFromJsonl(filePath: string): Promise<{
  payload?: SessionPayload;
  observedAt?: string;
} | null> {
  const content = await readFileSafe(filePath);
  if (!content) {
    return null;
  }

  for (const line of content.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed) {
      continue;
    }

    try {
      const parsed = JSON.parse(trimmed) as {
        type?: string;
        payload?: unknown;
        cwd?: string;
        projectPath?: string;
        workspace_root?: string;
        directories?: string[];
        git?: { repository_url?: string };
        timestamp?: string;
      };
      if (parsed.type === "session_meta" && parsed.payload && typeof parsed.payload === "object") {
        const observedAt = (await statMtimeIso(filePath)) ?? null;
        return {
          payload: parsed.payload as SessionPayload,
          ...(observedAt ? { observedAt } : {}),
        };
      }
      if (
        typeof parsed.cwd === "string"
        || typeof parsed.projectPath === "string"
        || typeof parsed.workspace_root === "string"
        || Array.isArray(parsed.directories)
        || typeof parsed.git?.repository_url === "string"
      ) {
        const observedAt = toIsoString(parsed.timestamp) ?? (await statMtimeIso(filePath)) ?? null;
        return {
          payload: {
            ...(typeof parsed.cwd === "string" ? { cwd: parsed.cwd } : {}),
            ...(typeof parsed.projectPath === "string" ? { projectPath: parsed.projectPath } : {}),
            ...(typeof parsed.workspace_root === "string" ? { workspace_root: parsed.workspace_root } : {}),
            ...(Array.isArray(parsed.directories) ? { directories: parsed.directories.filter((item): item is string => typeof item === "string") } : {}),
            ...(typeof parsed.git?.repository_url === "string"
              ? { git: { repository_url: parsed.git.repository_url } }
              : {}),
          },
          ...(observedAt ? { observedAt } : {}),
        };
      }
    } catch {
      // Ignore malformed lines.
    }
  }

  return null;
}

function parseCodexJsonlObservations(content: string, fallbackTimestamp: string): ProjectObservation[] {
  const sessions: Array<{ payload?: SessionPayload; observedAt?: string }> = [];
  for (const line of content.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    try {
      const parsed = JSON.parse(trimmed) as { type?: string; payload?: unknown };
      if (parsed.type === "session_meta" && parsed.payload && typeof parsed.payload === "object") {
        sessions.push({ payload: parsed.payload as SessionPayload, observedAt: fallbackTimestamp });
      }
    } catch {
      // Ignore malformed lines.
    }
  }
  return collectProjectObservationsFromSessionPayloads(sessions, "codex");
}

async function collectCodexObservations(
  homeDir: string,
  cachedFiles: Record<string, ProjectObservationFileCache> = {},
): Promise<{ observations: ProjectObservation[]; files: Record<string, ProjectObservationFileCache>; stats: ObservationScanStats }> {
  const roots = [
    path.join(homeDir, ".codex", "sessions"),
    path.join(homeDir, ".codex", "archived_sessions"),
  ];
  const jsonlFiles = (await Promise.all(roots.map((root) => collectFilesMatching(root, (filePath) => filePath.endsWith(".jsonl"))))).flat();

  const observations: ProjectObservation[] = [];
  const files: Record<string, ProjectObservationFileCache> = {};
  const stats = emptyObservationScanStats();
  for (const fileName of jsonlFiles) {
    const fileScan = await collectIncrementalJsonlObservations(
      "codex",
      fileName,
      undefined,
      cachedFiles[fileName],
      parseCodexJsonlObservations,
    );
    files[fileName] = fileScan.file;
    observations.push(...fileScan.file.observations);
    if (fileScan.mode === "reused") stats.reusedFiles += 1;
    if (fileScan.mode === "incremental") stats.incrementallyParsedFiles += 1;
    if (fileScan.mode === "full") stats.fullyParsedFiles += 1;
    stats.bytesRead += fileScan.bytesRead;
  }
  stats.removedFiles = Object.keys(cachedFiles).filter((filePath) => !files[filePath]).length;

  return { observations, files, stats };
}

type ClaudeLogLine = {
  timestamp?: string;
  cwd?: string;
  git?: { repository_url?: string };
};

async function collectClaudeObservations(homeDir: string): Promise<ProjectObservation[]> {
  const roots = [
    path.join(homeDir, ".claude", "projects"),
    path.join(homeDir, ".claude", "transcripts"),
  ];
  const sessionFiles = (await Promise.all(roots.map((root) => collectFilesMatching(root, (filePath) => filePath.endsWith(".jsonl"))))).flat();

  const observations: ProjectObservation[] = [];
  for (const filePath of sessionFiles) {
      const content = await readFileSafe(filePath);
      if (!content) continue;

      let lastTimestamp: string | null = null;
      let firstCwd: string | null = null;
      let firstRepoUrl: string | null = null;
      for (const line of content.split("\n")) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        try {
          const parsed = JSON.parse(trimmed) as ClaudeLogLine;
          const ts = toIsoString(parsed.timestamp);
          if (ts) lastTimestamp = ts;
          if (!firstCwd && typeof parsed.cwd === "string") firstCwd = parsed.cwd;
          const repoUrl = parsed.git?.repository_url;
          if (!firstRepoUrl && typeof repoUrl === "string") firstRepoUrl = repoUrl;
        } catch {
          // Ignore malformed lines.
        }
      }

      const observedAt =
        lastTimestamp ?? (await statMtimeIso(filePath)) ?? new Date(0).toISOString();
      const project = deriveProjectIdentity({
        repositoryUrl: firstRepoUrl ?? undefined,
        projectPath: firstCwd ?? undefined,
      });
      if (!project) continue;

      observations.push({
        tool: "claude-code",
        projectId: project.projectId,
        title: project.title,
        observedAt,
        ...(project.projectPath ? { projectPath: project.projectPath } : {}),
      });
  }

  return observations;
}

async function collectGeminiObservations(homeDir: string): Promise<ProjectObservation[]> {
  const historyRoot = path.join(homeDir, ".gemini", "history");
  const entries = await readDirSafe(historyRoot);

  const observations: ProjectObservation[] = [];
  for (const entry of entries) {
    const projectRootFile = path.join(historyRoot, entry, ".project_root");
    const content = await readFileSafe(projectRootFile);
    if (!content) continue;

    const projectRoot = normalizeProjectPath(content.trim());
    if (!projectRoot) continue;

    observations.push({
      tool: "gemini-cli",
      projectId: projectRoot,
      title: basenameMaybe(projectRoot) ?? projectRoot,
      observedAt: (await statMtimeIso(projectRootFile)) ?? new Date(0).toISOString(),
      projectPath: projectRoot,
    });
  }

  const chatFiles = await collectFilesMatching(
    path.join(homeDir, ".gemini", "tmp"),
    (filePath) => filePath.endsWith(".jsonl") || filePath.endsWith(".json"),
  );
  for (const filePath of chatFiles) {
    const session = await readSessionPayloadFromJsonl(filePath);
    if (!session?.payload) continue;
    const projectPath = session.payload.cwd
      ?? session.payload.projectPath
      ?? session.payload.workspace_root
      ?? session.payload.directories?.[0];
    const project = deriveProjectIdentity({
      repositoryUrl: session.payload.git?.repository_url,
      projectPath,
    });
    if (!project) continue;
    observations.push({
      tool: "gemini-cli",
      projectId: project.projectId,
      title: project.title,
      observedAt: session.observedAt ?? new Date(0).toISOString(),
      ...(project.projectPath ? { projectPath: project.projectPath } : {}),
    });
  }

  return observations;
}

async function collectOpencodeObservations(_homeDir: string): Promise<ProjectObservation[]> {
  const candidateRoots = [
    path.join(_homeDir, ".config", "opencode"),
    path.join(_homeDir, ".opencode"),
    path.join(_homeDir, ".local", "share", "opencode"),
  ];
  const observations: ProjectObservation[] = [];
  const seen = new Set<string>();

  for (const rootDir of candidateRoots) {
    const projectRootFiles = await collectFilesMatching(
      rootDir,
      (filePath) => path.basename(filePath) === ".project_root",
    );

    for (const filePath of projectRootFiles) {
      if (seen.has(filePath)) {
        continue;
      }
      seen.add(filePath);

      const content = await readFileSafe(filePath);
      const projectRoot = normalizeProjectPath(content?.trim());
      if (!projectRoot) {
        continue;
      }

      observations.push({
        tool: "opencode",
        projectId: projectRoot,
        title: basenameMaybe(projectRoot) ?? projectRoot,
        observedAt: (await statMtimeIso(filePath)) ?? new Date(0).toISOString(),
        projectPath: projectRoot,
      });
    }

    const jsonlFiles = await collectFilesMatching(
      rootDir,
      (filePath) => filePath.endsWith(".jsonl"),
    );
    const sessions = (
      await Promise.all(jsonlFiles.map((filePath) => readSessionPayloadFromJsonl(filePath)))
    ).filter((session): session is { payload?: SessionPayload; observedAt?: string } => session !== null);

    observations.push(...collectProjectObservationsFromSessionPayloads(sessions, "opencode"));
  }

  const databasePath = path.join(_homeDir, ".local", "share", "opencode", "opencode.db");
  if (await pathExists(databasePath)) {
    const databaseObservations = await collectOpenCodeDatabaseObservations(databasePath);
    observations.push(...databaseObservations);
  }

  return observations;
}

async function pathExists(filePath: string): Promise<boolean> {
  try {
    await fs.access(filePath);
    return true;
  } catch {
    return false;
  }
}

async function collectOpenCodeDatabaseObservations(databasePath: string): Promise<ProjectObservation[]> {
  try {
    const allowedTableColumns: Record<string, readonly string[]> = {
      session: ["directory"],
      session_v2: ["directory"],
      project: ["worktree", "path"],
      project_directory: ["directory"],
      workspace: ["directory"],
    };
    const { stdout: tablesOutput } = await execFileAsync("sqlite3", [
      "-json",
      databasePath,
      `SELECT name FROM sqlite_master WHERE type = 'table' AND name IN (${Object.keys(allowedTableColumns).map(quoteSqlIdentifier).join(", ")});`,
    ], { timeout: 5000, maxBuffer: 1024 * 1024 });
    const tables = JSON.parse(tablesOutput.trim() || "[]") as unknown;
    if (!Array.isArray(tables)) return [];
    const tableNames = tables.flatMap((table) => {
      if (typeof table !== "object" || table === null) return [];
      const name = (table as Record<string, unknown>).name;
      return typeof name === "string" && name in allowedTableColumns ? [name] : [];
    });
    if (tableNames.length === 0) return [];

    const rows: unknown[] = [];
    for (const tableName of tableNames) {
      const { stdout: columnsOutput } = await execFileAsync("sqlite3", [
        "-json",
        databasePath,
        `PRAGMA table_info(${quoteSqlIdentifier(tableName)});`,
      ], { timeout: 5000, maxBuffer: 1024 * 1024 });
      const columns = JSON.parse(columnsOutput.trim() || "[]") as unknown;
      if (!Array.isArray(columns)) continue;
      const availableColumns = new Set(
        columns.flatMap((column) => {
          if (typeof column !== "object" || column === null) return [];
          const name = (column as Record<string, unknown>).name;
          return typeof name === "string" ? [name] : [];
        }),
      );
      for (const columnName of allowedTableColumns[tableName] ?? []) {
        if (!availableColumns.has(columnName)) continue;
        const quotedColumn = quoteSqlIdentifier(columnName);
        const { stdout } = await execFileAsync("sqlite3", [
          "-json",
          databasePath,
          `SELECT ${quotedColumn} AS projectPath FROM ${quoteSqlIdentifier(tableName)} WHERE ${quotedColumn} IS NOT NULL AND CAST(${quotedColumn} AS TEXT) <> '' GROUP BY ${quotedColumn};`,
        ], { timeout: 5000, maxBuffer: 1024 * 1024 });
        const parsedRows = JSON.parse(stdout.trim() || "[]") as unknown;
        if (Array.isArray(parsedRows)) rows.push(...parsedRows);
      }
    }
    const observedAt = (await statMtimeIso(databasePath)) ?? new Date(0).toISOString();
    const seen = new Set<string>();
    return rows.flatMap((row) => {
      if (typeof row !== "object" || row === null) return [];
      const projectPath = normalizeProjectPath((row as Record<string, unknown>).projectPath as string | undefined);
      const project = deriveProjectIdentity({ projectPath: projectPath ?? undefined, repositoryUrl: undefined });
      if (!project) return [];
      const key = `${project.projectId}|${projectPath ?? ""}`;
      if (seen.has(key)) return [];
      seen.add(key);
      return [{
        tool: "opencode" as const,
        projectId: project.projectId,
        title: project.title,
        observedAt,
        ...(projectPath ? { projectPath } : {}),
      }];
    });
  } catch (error) {
    throw error;
  }
}

const PROJECT_PATH_KEYS = new Set([
  "cwd",
  "projectPath",
  "project_path",
  "workspace_root",
  "workspaceRoot",
  "workspacePath",
  "workspace_path",
  "working_directory",
  "workingDirectory",
  "project_workspace_dir",
  "workspace_dir",
  "directory",
  "workDir",
  "work_dir",
  "workspaceDir",
  "rootPath",
  "root_path",
  "projectDir",
  "project_dir",
  "workspace",
  "cwdOnTaskInitialization",
  "shadowGitConfigWorkTree",
  "projectRoot",
  "project_root",
]);

function projectPathFromUnknown(value: unknown): string | undefined {
  if (typeof value === "string") {
    return value.trim() || undefined;
  }
  if (Array.isArray(value)) {
    for (const item of value) {
      const candidate = projectPathFromUnknown(item);
      if (candidate) return candidate;
    }
    return undefined;
  }
  if (typeof value !== "object" || value === null) {
    return undefined;
  }

  const record = value as Record<string, unknown>;
  for (const key of PROJECT_PATH_KEYS) {
    const candidate = projectPathFromUnknown(record[key]);
    if (candidate) return candidate;
  }
  const directories = projectPathFromUnknown(record.directories);
  if (directories) return directories;

  for (const key of ["context", "metadata", "session", "sessions", "workspace", "project"]) {
    const candidate = projectPathFromUnknown(record[key]);
    if (candidate) return candidate;
  }
  return undefined;
}

function repositoryUrlFromUnknown(value: unknown): string | undefined {
  if (typeof value !== "object" || value === null) {
    return undefined;
  }
  const record = value as Record<string, unknown>;
  const git = record.git;
  if (typeof git === "object" && git !== null && typeof (git as Record<string, unknown>).repository_url === "string") {
    return (git as Record<string, unknown>).repository_url as string;
  }
  for (const key of ["repository_url", "repositoryUrl", "repoUrl", "remoteUrl"]) {
    if (typeof record[key] === "string") return record[key] as string;
  }
  for (const child of Object.values(record)) {
    const candidate = repositoryUrlFromUnknown(child);
    if (candidate) return candidate;
  }
  return undefined;
}

function timestampFromUnknown(value: unknown): string | undefined {
  if (typeof value !== "object" || value === null) {
    return undefined;
  }
  const record = value as Record<string, unknown>;
  for (const key of ["timestamp", "createdAt", "created_at", "updatedAt", "updated_at", "time_created"]) {
    const timestamp = toIsoString(record[key]);
    if (timestamp) return timestamp;
  }
  return undefined;
}

function observationFromSessionValue(
  tool: string,
  value: unknown,
  observedAt: string,
): ProjectObservation | null {
  const projectPath = projectPathFromUnknown(value);
  const project = deriveProjectIdentity({
    repositoryUrl: repositoryUrlFromUnknown(value),
    projectPath,
  });
  if (!project) return null;
  return {
    tool,
    projectId: project.projectId,
    title: project.title,
    observedAt: timestampFromUnknown(value) ?? observedAt,
    ...(projectPath ? { projectPath: normalizeProjectPath(projectPath) ?? projectPath } : {}),
  };
}

async function collectGenericJsonObservations(
  tool: string,
  filePath: string,
  includeRecord?: (value: unknown) => boolean,
): Promise<ProjectObservation[]> {
  const content = await readFileSafe(filePath);
  if (!content) return [];
  const fallbackTimestamp = (await statMtimeIso(filePath)) ?? new Date(0).toISOString();
  return parseGenericJsonObservations(tool, filePath, content, fallbackTimestamp, includeRecord);
}

function parseGenericJsonObservations(
  tool: string,
  filePath: string,
  content: string,
  fallbackTimestamp: string,
  includeRecord?: (value: unknown) => boolean,
): ProjectObservation[] {
  const observations: ProjectObservation[] = [];
  const seen = new Set<string>();
  const add = (value: unknown) => {
    if (includeRecord && !includeRecord(value)) return;
    const observation = observationFromSessionValue(tool, value, fallbackTimestamp);
    if (!observation) return;
    const key = `${observation.projectId}|${observation.projectPath ?? ""}`;
    if (seen.has(key)) return;
    seen.add(key);
    observations.push(observation);
  };

  if (path.basename(filePath) === ".cwd") {
    const observation = observationFromSessionValue(tool, { cwd: content.trim() }, fallbackTimestamp);
    return observation ? [observation] : [];
  }

  if (filePath.endsWith(".jsonl") || filePath.endsWith(".ndjson")) {
    for (const line of content.split("\n")) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      try {
        add(JSON.parse(trimmed));
      } catch {
        // Ignore malformed session records.
      }
    }
    return observations;
  }

  try {
    add(JSON.parse(content));
  } catch {
    return [];
  }
  return observations;
}

function observationCachePrefixHash(buffer: Buffer): string {
  return crypto.createHash("sha1").update(buffer).digest("hex");
}

async function readFileBytes(filePath: string, offset: number, length: number): Promise<Buffer> {
  if (length <= 0) return Buffer.alloc(0);
  const handle = await fs.open(filePath, "r");
  try {
    const buffer = Buffer.alloc(length);
    const { bytesRead } = await handle.read(buffer, 0, length, offset);
    return buffer.subarray(0, bytesRead);
  } finally {
    await handle.close();
  }
}

async function readFilePrefix(filePath: string, length: number): Promise<Buffer> {
  return readFileBytes(filePath, 0, length);
}

async function collectIncrementalJsonlObservations(
  tool: string,
  filePath: string,
  includeRecord: ((value: unknown) => boolean) | undefined,
  previous: ProjectObservationFileCache | undefined,
  parseContent: (content: string, fallbackTimestamp: string) => ProjectObservation[] = (content, fallbackTimestamp) =>
    parseGenericJsonObservations(tool, filePath, content, fallbackTimestamp, includeRecord),
): Promise<IncrementalFileScan> {
  const stat = await fs.stat(filePath);
  const previousPrefixLength = previous && typeof previous.prefixLength === "number"
    ? previous.prefixLength
    : null;
  const prefixLength = previousPrefixLength === null
    ? Math.min(stat.size, 4096)
    : Math.min(previousPrefixLength, stat.size);
  const prefix = await readFilePrefix(filePath, prefixLength);
  const prefixHash = observationCachePrefixHash(prefix);
  const samePrefix = previous
    && previousPrefixLength !== null
    && previous.ino === stat.ino
    && previous.prefixHash === prefixHash;

  if (samePrefix && previous.size === stat.size && previous.mtimeMs === stat.mtimeMs) {
    return { file: previous, mode: "reused", bytesRead: 0 };
  }

  const incremental = samePrefix && previous.size < stat.size;
  const offset = incremental ? Math.max(0, Math.min(previous.offset, stat.size)) : 0;
  const chunk = await readFileBytes(filePath, offset, stat.size - offset);
  const lastNewlineByte = chunk.lastIndexOf(0x0a);
  const completeByteCount = lastNewlineByte >= 0 ? lastNewlineByte + 1 : 0;
  const completeText = completeByteCount > 0 ? chunk.subarray(0, completeByteCount).toString("utf8") : "";
  const remainderBuffer = chunk.subarray(completeByteCount);
  const remainder = remainderBuffer.toString("utf8");
  const fallbackTs = (await statMtimeIso(filePath)) ?? new Date(0).toISOString();
  const addedObservations = completeText
    ? parseContent(completeText, fallbackTs)
    : [];
  const nextOffset = offset + completeByteCount;
  const observations = incremental
    ? [...previous.observations, ...addedObservations]
    : addedObservations;

  return {
    file: {
      size: stat.size,
      mtimeMs: stat.mtimeMs,
      ...(typeof stat.ino === "number" ? { ino: stat.ino } : {}),
      prefixLength,
      prefixHash,
      offset: nextOffset,
      remainder,
      observations,
    },
    mode: incremental ? "incremental" : "full",
    bytesRead: chunk.length,
  };
}

function quoteSqlIdentifier(identifier: string): string {
  return `"${identifier.replaceAll("\"", "\"\"")}"`;
}

async function collectGenericSqliteObservations(
  tool: string,
  databasePath: string,
  allowedTables?: readonly string[],
  allowedColumns?: readonly string[],
): Promise<ProjectObservation[]> {
  try {
    const { stdout: tablesOutput } = await execFileAsync("sqlite3", [
      "-json",
      databasePath,
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%';",
    ], { timeout: 5000, maxBuffer: 1024 * 1024 });
    const tables = JSON.parse(tablesOutput.trim() || "[]") as unknown;
    if (!Array.isArray(tables)) return [];
    const observedAt = (await statMtimeIso(databasePath)) ?? new Date(0).toISOString();
    const observations: ProjectObservation[] = [];
    const seen = new Set<string>();

    for (const table of tables) {
      if (typeof table !== "object" || table === null || typeof (table as Record<string, unknown>).name !== "string") continue;
      const tableName = (table as Record<string, unknown>).name as string;
      if (allowedTables && !allowedTables.includes(tableName)) continue;
      const { stdout: columnsOutput } = await execFileAsync("sqlite3", [
        "-json",
        databasePath,
        `PRAGMA table_info(${quoteSqlIdentifier(tableName)});`,
      ], { timeout: 5000, maxBuffer: 1024 * 1024 });
      const columns = JSON.parse(columnsOutput.trim() || "[]") as unknown;
      if (!Array.isArray(columns)) continue;
      const candidateColumns = columns
        .flatMap((column) => {
          if (typeof column !== "object" || column === null) return [];
          const name = (column as Record<string, unknown>).name;
          return typeof name === "string"
            && PROJECT_PATH_KEYS.has(name)
            && (!allowedColumns || allowedColumns.includes(name))
            ? [name]
            : [];
        });

      for (const columnName of candidateColumns) {
        const { stdout: rowsOutput } = await execFileAsync("sqlite3", [
          "-json",
          databasePath,
          `SELECT ${quoteSqlIdentifier(columnName)} AS projectPath FROM ${quoteSqlIdentifier(tableName)} WHERE ${quoteSqlIdentifier(columnName)} IS NOT NULL AND CAST(${quoteSqlIdentifier(columnName)} AS TEXT) <> '' GROUP BY ${quoteSqlIdentifier(columnName)};`,
        ], { timeout: 5000, maxBuffer: 1024 * 1024 });
        const rows = JSON.parse(rowsOutput.trim() || "[]") as unknown;
        if (!Array.isArray(rows)) continue;
        for (const row of rows) {
          if (typeof row !== "object" || row === null) continue;
          const projectPath = (row as Record<string, unknown>).projectPath;
          const observation = observationFromSessionValue(tool, { projectPath }, observedAt);
          if (!observation) continue;
          const key = `${observation.projectId}|${observation.projectPath ?? ""}`;
          if (seen.has(key)) continue;
          seen.add(key);
          observations.push(observation);
        }
      }
    }
    return observations;
  } catch (error) {
    throw error;
  }
}

async function collectGenericAgentObservations(
  source: ProjectObservationSource,
  homeDir: string,
  cachedFiles: Record<string, ProjectObservationFileCache> = {},
): Promise<{
  observations: ProjectObservation[];
  files: Record<string, ProjectObservationFileCache>;
  stats: ObservationScanStats;
}> {
  const files = (await Promise.all(
    source.roots(homeDir).map((root) => collectFilesMatching(root, source.includeFile ?? (() => true), 6)),
  )).flat();
  const observations: ProjectObservation[] = [];
  const filesCache: Record<string, ProjectObservationFileCache> = {};
  const stats = emptyObservationScanStats();
  for (const filePath of files) {
    if (/\.(?:db|sqlite|sqlite3|vscdb)$/i.test(filePath)) {
      observations.push(...await collectGenericSqliteObservations(
        source.sourceId,
        filePath,
        source.sqliteTables,
        source.sqliteColumns,
      ));
      continue;
    }
    if (/\.(?:jsonl|ndjson)$/i.test(filePath)) {
      const fileScan = await collectIncrementalJsonlObservations(
        source.sourceId,
        filePath,
        source.includeRecord,
        cachedFiles[filePath],
      );
      filesCache[filePath] = fileScan.file;
      observations.push(...fileScan.file.observations);
      if (fileScan.mode === "reused") stats.reusedFiles += 1;
      if (fileScan.mode === "incremental") stats.incrementallyParsedFiles += 1;
      if (fileScan.mode === "full") stats.fullyParsedFiles += 1;
      stats.bytesRead += fileScan.bytesRead;
      continue;
    }
    if (/\.json$/i.test(filePath) || path.basename(filePath) === ".cwd") {
      observations.push(...await collectGenericJsonObservations(source.sourceId, filePath, source.includeRecord));
    }
  }
  stats.removedFiles = Object.keys(cachedFiles).filter((filePath) => !filesCache[filePath]).length;
  return { observations, files: filesCache, stats };
}

export async function collectProjectObservationScan(
  homeDir = os.homedir(),
  cacheRoot?: string,
): Promise<ProjectObservationScanResult> {
  const cachePath = cacheRoot
    ? path.join(cacheRoot, "project-observations-v1.json")
    : homeDir === os.homedir()
      ? path.join(getStateRoot(), "cache", "project-observations-v1.json")
    : null;
  const cached = cachePath ? await readProjectObservationCache(cachePath) : null;
  const signatures = cachePath ? await projectObservationSourceSignatures(homeDir) : null;
  if (cached && signatures && cacheMatches(cached, signatures)) {
    const reusedFiles = Object.values(cached.sources).reduce(
      (count, source) => count + Object.keys(source.files).length,
      0,
    );
    return {
      observations: Object.values(cached.sources).flatMap((source) => source.observations),
      status: "complete",
      sources: PROJECT_OBSERVATION_SOURCES.map((source) => ({
        sourceId: source.sourceId,
        status: source.discovery === "none" ? "unsupported" as const : "complete" as const,
      })),
      cacheStats: {
        fullCacheHit: true,
        reusedFiles,
        incrementallyParsedFiles: 0,
        fullyParsedFiles: 0,
        removedFiles: 0,
        bytesRead: 0,
      },
    };
  }
  const sourceResults = await Promise.all(PROJECT_OBSERVATION_SOURCES.map(async (source) => {
    if (source.discovery === "none") {
      return {
        observations: [] as ProjectObservation[],
        files: {} as Record<string, ProjectObservationFileCache>,
        stats: emptyObservationScanStats(),
        status: "unsupported" as const,
        sourceId: source.sourceId,
      } satisfies ProjectObservationSourceStatus & { observations: ProjectObservation[]; files: Record<string, ProjectObservationFileCache>; stats: ObservationScanStats };
    }

    const cachedSource = cached?.sources[source.sourceId];
    if (
      cachedSource &&
      signatures &&
      cachedSource.parserRevision === source.parserRevision &&
      cachedSource.signature === signatures[source.sourceId]
    ) {
      return {
        observations: cachedSource.observations,
        files: cachedSource.files,
        stats: {
          ...emptyObservationScanStats(),
          reusedFiles: Object.keys(cachedSource.files).length,
        },
        status: "complete" as const,
        sourceId: source.sourceId,
      } satisfies ProjectObservationSourceStatus & { observations: ProjectObservation[]; files: Record<string, ProjectObservationFileCache>; stats: ObservationScanStats };
    }

    try {
      const result = await (async () => {
      switch (source.discovery) {
        case "claude":
          return { observations: await collectClaudeObservations(homeDir), files: {}, stats: emptyObservationScanStats() };
        case "codex":
          return collectCodexObservations(
            homeDir,
            cached?.sources[source.sourceId]?.files,
          );
        case "gemini":
          return { observations: await collectGeminiObservations(homeDir), files: {}, stats: emptyObservationScanStats() };
        case "opencode":
          return { observations: await collectOpencodeObservations(homeDir), files: {}, stats: emptyObservationScanStats() };
        case "generic":
          return collectGenericAgentObservations(
            source,
            homeDir,
            cached?.sources[source.sourceId]?.files,
          );
        case "none":
          return { observations: [], files: {}, stats: emptyObservationScanStats() };
      }
      })();
      return {
        observations: result.observations,
        files: result.files,
        stats: result.stats,
        status: "complete" as const,
        sourceId: source.sourceId,
      } satisfies ProjectObservationSourceStatus & { observations: ProjectObservation[]; files: Record<string, ProjectObservationFileCache>; stats: ObservationScanStats };
    } catch (error) {
      return {
        observations: [] as ProjectObservation[],
        files: {} as Record<string, ProjectObservationFileCache>,
        stats: emptyObservationScanStats(),
        status: "failed" as const,
        sourceId: source.sourceId,
        error: error instanceof Error ? error.message : String(error),
      } satisfies ProjectObservationSourceStatus & { observations: ProjectObservation[]; files: Record<string, ProjectObservationFileCache>; stats: ObservationScanStats };
    }
  }));
  const observations = sourceResults.flatMap((result) => result.observations);
  const supportedResults = sourceResults.filter((result) => result.status !== "unsupported");
  const failedCount = supportedResults.filter((result) => result.status === "failed").length;
  const status: ProjectObservationScanStatus = supportedResults.length === 0
    ? "unsupported"
    : failedCount === 0
      ? "complete"
      : failedCount === supportedResults.length
        ? "failed"
        : "partial";
  const cacheStats = emptyObservationScanStats();
  for (const sourceResult of sourceResults) {
    addObservationScanStats(cacheStats, sourceResult.stats);
  }
  if (cachePath && signatures && status === "complete") {
    await writeProjectObservationCache(cachePath, sourceResults, signatures);
  }
  return {
    observations,
    status,
    sources: sourceResults.map(({ observations: _observations, files: _files, stats: _stats, ...source }) => source),
    cacheStats: {
      fullCacheHit: false,
      ...cacheStats,
    },
  };
}

export async function collectProjectObservations(
  homeDir = os.homedir(),
  cacheRoot?: string,
): Promise<ProjectObservation[]> {
  const scan = await collectProjectObservationScan(homeDir, cacheRoot);
  return scan.observations;
}

async function projectObservationSourceSignatures(homeDir: string): Promise<Record<string, string>> {
  const entries = await Promise.all(
    PROJECT_OBSERVATION_SOURCES.map(async (source): Promise<[string, string]> => {
      if (source.discovery === "none") {
        return [source.sourceId, `${source.parserRevision}|`];
      }
      const files = (await Promise.all(
        source.roots(homeDir).map((root) => collectFilesMatching(root, source.includeFile ?? (() => true), 6)),
      )).flat().sort();
      const stats = await Promise.all(files.map((filePath) => fs.stat(filePath).catch(() => null)));
      const parts: string[] = [];
      for (let i = 0; i < files.length; i++) {
        const stat = stats[i];
        if (stat) parts.push(`${files[i]}:${stat.size}:${stat.mtimeMs}:${stat.ino}`);
      }
      return [source.sourceId, `${source.parserRevision}|${parts.join("|")}`];
    }),
  );
  return Object.fromEntries(entries);
}

function cacheMatches(cache: ProjectObservationCache, signatures: Record<string, string>): boolean {
  return PROJECT_OBSERVATION_SOURCES.every((source) =>
    cache.sources[source.sourceId]?.parserRevision === source.parserRevision
      && cache.sources[source.sourceId]?.signature === signatures[source.sourceId],
  );
}

async function readProjectObservationCache(filePath: string): Promise<ProjectObservationCache | null> {
  try {
    const parsed = JSON.parse(await fs.readFile(filePath, "utf8")) as ProjectObservationCache;
    if (parsed.schemaVersion !== 2 || !parsed.sources) return null;
    if (PROJECT_OBSERVATION_SOURCES.some((source) => !parsed.sources[source.sourceId]?.files)) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

async function writeProjectObservationCache(
  filePath: string,
  sourceResults: Array<{
    sourceId: string;
    observations: ProjectObservation[];
    files: Record<string, ProjectObservationFileCache>;
  }>,
  signatures: Record<string, string>,
): Promise<void> {
  const bySource = new Map(sourceResults.map((result) => [result.sourceId, result]));
  const sources = Object.fromEntries(PROJECT_OBSERVATION_SOURCES.map((source) => [source.sourceId, {
    parserRevision: source.parserRevision,
    signature: signatures[source.sourceId] ?? "",
    observations: bySource.get(source.sourceId)?.observations ?? [],
    files: bySource.get(source.sourceId)?.files ?? {},
  }]));
  await fs.mkdir(path.dirname(filePath), { recursive: true });
  const tempPath = `${filePath}.${process.pid}.${crypto.randomUUID()}.tmp`;
  try {
    await fs.writeFile(tempPath, `${JSON.stringify({ schemaVersion: 2, sources })}\n`, "utf8");
    await fs.rename(tempPath, filePath);
  } catch {
    await fs.rm(tempPath, { force: true }).catch(() => undefined);
  }
}
