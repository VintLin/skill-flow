import fs from "node:fs/promises";
import { execFile } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { getStateRoot } from "./utils/constants.js";

const execFileAsync = promisify(execFile);

export type ProjectObservation = {
  tool: "claude-code" | "codex" | "gemini-cli" | "opencode";
  projectId: string;
  title: string;
  observedAt: string;
  projectPath?: string;
};

export type ProjectObservationSource = {
  sourceId: ProjectObservation["tool"];
  parserRevision: string;
  roots: (homeDir: string) => string[];
};

export const PROJECT_OBSERVATION_SOURCES: readonly ProjectObservationSource[] = [
  {
    sourceId: "claude-code",
    parserRevision: "claude-project-observation@2",
    roots: (homeDir) => [path.join(homeDir, ".claude", "projects"), path.join(homeDir, ".claude", "transcripts")],
  },
  {
    sourceId: "codex",
    parserRevision: "codex-project-observation@2",
    roots: (homeDir) => [path.join(homeDir, ".codex", "sessions"), path.join(homeDir, ".codex", "archived_sessions")],
  },
  {
    sourceId: "gemini-cli",
    parserRevision: "gemini-project-observation@2",
    roots: (homeDir) => [path.join(homeDir, ".gemini", "history"), path.join(homeDir, ".gemini", "tmp")],
  },
  {
    sourceId: "opencode",
    parserRevision: "opencode-project-observation@2",
    roots: (homeDir) => [
      path.join(homeDir, ".config", "opencode"),
      path.join(homeDir, ".opencode"),
      path.join(homeDir, ".local", "share", "opencode"),
    ],
  },
];

type ProjectObservationCache = {
  schemaVersion: 1;
  sources: Record<string, {
    parserRevision: string;
    signature: string;
    observations: ProjectObservation[];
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
  if (!inputPath) {
    return null;
  }
  const isWindowsPath = /^[A-Za-z]:[\\/]/.test(inputPath) || inputPath.includes("\\");
  const normalized = (isWindowsPath ? path.win32.normalize(inputPath) : path.normalize(inputPath))
    .replace(/[\\/]+$/, "");
  return normalized || null;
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
  // Accept common Git URL forms and extract the first 2 path segments.
  let rawPath: string | null = null;

  if (/^https?:\/\//i.test(repositoryUrl)) {
    try {
      const url = new URL(repositoryUrl);
      rawPath = url.pathname;
    } catch {
      rawPath = null;
    }
  } else {
    const scpLike = repositoryUrl.match(/^[^@]+@[^:]+:(.+)$/);
    if (scpLike) {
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
  return `${parts[0]}/${parts[1]}`;
}

function deriveProjectIdentity(args: {
  repositoryUrl: string | undefined;
  projectPath: string | undefined;
}): { projectId: string; title: string } | null {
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
        ...(projectPath
          ? { projectPath }
          : {}),
      } satisfies ProjectObservation;
    })
    .filter((observation): observation is ProjectObservation => observation !== null);
}

async function readDirSafe(dirPath: string): Promise<string[]> {
  try {
    return await fs.readdir(dirPath);
  } catch {
    return [];
  }
}

async function readFileSafe(filePath: string): Promise<string | null> {
  try {
    return await fs.readFile(filePath, "utf8");
  } catch {
    return null;
  }
}

async function statMtimeIso(filePath: string): Promise<string | null> {
  try {
    const stat = await fs.stat(filePath);
    return stat.mtime.toISOString();
  } catch {
    return null;
  }
}

async function collectFilesMatching(
  rootDir: string,
  matcher: (filePath: string) => boolean,
  maxDepth = 4,
): Promise<string[]> {
  async function visit(currentDir: string, depth: number): Promise<string[]> {
    if (depth > maxDepth) {
      return [];
    }

    const entries = await fs.readdir(currentDir, { withFileTypes: true }).catch(() => []);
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

async function collectCodexObservations(homeDir: string): Promise<ProjectObservation[]> {
  const roots = [
    path.join(homeDir, ".codex", "sessions"),
    path.join(homeDir, ".codex", "archived_sessions"),
  ];
  const jsonlFiles = (await Promise.all(roots.map((root) => collectFilesMatching(root, (filePath) => filePath.endsWith(".jsonl"))))).flat();

  const sessions: Array<{ payload?: SessionPayload; observedAt?: string }> = [];
  for (const fileName of jsonlFiles) {
    const session = await readSessionPayloadFromJsonl(fileName);
    if (!session?.payload) {
      continue;
    }
    sessions.push(session);
  }

  return collectProjectObservationsFromSessionPayloads(sessions, "codex");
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
        ...(firstCwd ? { projectPath: firstCwd } : {}),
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
      ...(projectPath ? { projectPath } : {}),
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
    const { stdout } = await execFileAsync("sqlite3", [
      "-json",
      databasePath,
      "SELECT directory FROM session WHERE directory IS NOT NULL AND directory <> '' GROUP BY directory;",
    ], { timeout: 5000, maxBuffer: 1024 * 1024 });
    const rows = JSON.parse(stdout.trim() || "[]") as unknown;
    if (!Array.isArray(rows)) return [];
    const observedAt = (await statMtimeIso(databasePath)) ?? new Date(0).toISOString();
    return rows.flatMap((row) => {
      if (typeof row !== "object" || row === null) return [];
      const projectPath = normalizeProjectPath((row as Record<string, unknown>).directory as string | undefined);
      const project = deriveProjectIdentity({ projectPath: projectPath ?? undefined, repositoryUrl: undefined });
      if (!project) return [];
      return [{
        tool: "opencode" as const,
        projectId: project.projectId,
        title: project.title,
        observedAt,
        ...(projectPath ? { projectPath } : {}),
      }];
    });
  } catch {
    return [];
  }
}

export async function collectProjectObservations(
  homeDir = os.homedir(),
  cacheRoot?: string,
): Promise<ProjectObservation[]> {
  const cachePath = cacheRoot
    ? path.join(cacheRoot, "project-observations-v1.json")
    : homeDir === os.homedir()
      ? path.join(getStateRoot(), "cache", "project-observations-v1.json")
    : null;
  const cached = cachePath ? await readProjectObservationCache(cachePath) : null;
  const signatures = cachePath ? await projectObservationSourceSignatures(homeDir) : null;
  const hasCurrentSessionFiles = signatures
    ? Object.values(signatures).some((signature) => signature.includes("|/"))
    : false;
  if (cached && signatures && !hasCurrentSessionFiles && Object.values(cached.sources).some((source) => source.observations.length > 0)) {
    return Object.values(cached.sources).flatMap((source) => source.observations);
  }
  if (cached && signatures && cacheMatches(cached, signatures)) {
    return Object.values(cached.sources).flatMap((source) => source.observations);
  }

  const observations = [
    ...(await collectClaudeObservations(homeDir)),
    ...(await collectCodexObservations(homeDir)),
    ...(await collectGeminiObservations(homeDir)),
    ...(await collectOpencodeObservations(homeDir)),
  ];
  if (cachePath && signatures) {
    await writeProjectObservationCache(cachePath, observations, signatures);
  }
  return observations;
}

async function projectObservationSourceSignatures(homeDir: string): Promise<Record<string, string>> {
  const signatures: Record<string, string> = {};
  for (const source of PROJECT_OBSERVATION_SOURCES) {
    const files = (await Promise.all(
      source.roots(homeDir).map((root) => collectFilesMatching(root, () => true)),
    )).flat().sort();
    const parts: string[] = [];
    for (const filePath of files) {
      const stat = await fs.stat(filePath).catch(() => null);
      if (stat) parts.push(`${filePath}:${stat.size}:${stat.mtimeMs}:${stat.ino}`);
    }
    signatures[source.sourceId] = `${source.parserRevision}|${parts.join("|")}`;
  }
  return signatures;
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
    if (parsed.schemaVersion !== 1 || !parsed.sources) return null;
    return parsed;
  } catch {
    return null;
  }
}

async function writeProjectObservationCache(
  filePath: string,
  observations: ProjectObservation[],
  signatures: Record<string, string>,
): Promise<void> {
  const bySource = new Map<ProjectObservation["tool"], ProjectObservation[]>();
  for (const observation of observations) {
    bySource.set(observation.tool, [...(bySource.get(observation.tool) ?? []), observation]);
  }
  const sources = Object.fromEntries(PROJECT_OBSERVATION_SOURCES.map((source) => [source.sourceId, {
    parserRevision: source.parserRevision,
    signature: signatures[source.sourceId] ?? "",
    observations: bySource.get(source.sourceId) ?? [],
  }]));
  await fs.mkdir(path.dirname(filePath), { recursive: true });
  const tempPath = `${filePath}.${process.pid}.tmp`;
  try {
    await fs.writeFile(tempPath, `${JSON.stringify({ schemaVersion: 1, sources })}\n`, "utf8");
    await fs.rename(tempPath, filePath);
  } catch {
    await fs.rm(tempPath, { force: true }).catch(() => undefined);
  }
}
