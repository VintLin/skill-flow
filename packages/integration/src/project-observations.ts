import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";

export type ProjectObservation = {
  tool: "claude-code" | "codex" | "gemini-cli" | "opencode" | "mistral-vibe";
  projectId: string;
  title: string;
  observedAt: string;
  projectPath?: string;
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
  const normalized = path.normalize(inputPath).replace(/[\\/]+$/, "");
  return normalized || null;
}

function basenameMaybe(inputPath: string | undefined): string | null {
  const normalizedPath = normalizeProjectPath(inputPath);
  if (!normalizedPath) {
    return null;
  }
  const base = path.basename(normalizedPath);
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
      let lastCwd: string | null = null;
      let lastRepoUrl: string | null = null;
      for (const line of content.split("\n")) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        try {
          const parsed = JSON.parse(trimmed) as ClaudeLogLine;
          const ts = toIsoString(parsed.timestamp);
          if (ts) lastTimestamp = ts;
          if (typeof parsed.cwd === "string") lastCwd = parsed.cwd;
          const repoUrl = parsed.git?.repository_url;
          if (typeof repoUrl === "string") lastRepoUrl = repoUrl;
        } catch {
          // Ignore malformed lines.
        }
      }

      const observedAt =
        lastTimestamp ?? (await statMtimeIso(filePath)) ?? new Date(0).toISOString();
      const project = deriveProjectIdentity({
        repositoryUrl: lastRepoUrl ?? undefined,
        projectPath: lastCwd ?? undefined,
      });
      if (!project) continue;

      observations.push({
        tool: "claude-code",
        projectId: project.projectId,
        title: project.title,
        observedAt,
        ...(lastCwd ? { projectPath: lastCwd } : {}),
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

  return observations;
}

type VibeSessionMetadata = {
  cwd?: string;
  projectPath?: string;
  project_path?: string;
  workingDirectory?: string;
  working_directory?: string;
  environment?: VibeSessionMetadata;
};

function projectPathFromVibeValue(value: unknown): string | undefined {
  if (!value || typeof value !== "object") {
    return undefined;
  }

  const data = value as VibeSessionMetadata & { project?: VibeSessionMetadata; session?: VibeSessionMetadata };
  return data.cwd
    ?? data.projectPath
    ?? data.project_path
    ?? data.workingDirectory
    ?? data.working_directory
    ?? (data.project ? projectPathFromVibeValue(data.project) : undefined)
    ?? (data.session ? projectPathFromVibeValue(data.session) : undefined)
    ?? (data.environment ? projectPathFromVibeValue(data.environment) : undefined);
}

async function collectVibeObservations(homeDir: string): Promise<ProjectObservation[]> {
  const vibeHome = process.env.VIBE_HOME?.trim() || path.join(homeDir, ".vibe");
  const sessionsRoot = path.join(vibeHome, "logs", "session");
  const roots = [sessionsRoot, path.join(sessionsRoot, "unified")];
  const sessionRoots = new Set<string>();
  for (const root of roots) {
    for (const entry of await readDirSafe(root)) {
      sessionRoots.add(path.join(root, entry));
    }
  }
  const observations: ProjectObservation[] = [];

  for (const sessionRoot of sessionRoots) {
    const metadataPath = path.join(sessionRoot, "meta.json");
    const metadataContent = await readFileSafe(metadataPath);
    if (!metadataContent) {
      continue;
    }

    let metadata: unknown;
    try {
      metadata = JSON.parse(metadataContent);
    } catch {
      continue;
    }

    const projectPath = normalizeProjectPath(projectPathFromVibeValue(metadata));
    const project = deriveProjectIdentity({ projectPath: projectPath ?? undefined, repositoryUrl: undefined });
    if (!project) {
      continue;
    }

    const messagesPath = path.join(sessionRoot, "messages.jsonl");
    const observedAt = (await statMtimeIso(messagesPath)) ?? (await statMtimeIso(metadataPath)) ?? new Date(0).toISOString();
    observations.push({
      tool: "mistral-vibe",
      projectId: project.projectId,
      title: project.title,
      observedAt,
      ...(projectPath ? { projectPath } : {}),
    });
  }

  return observations;
}

export async function collectProjectObservations(
  homeDir = os.homedir(),
): Promise<ProjectObservation[]> {
  return [
    ...(await collectClaudeObservations(homeDir)),
    ...(await collectCodexObservations(homeDir)),
    ...(await collectGeminiObservations(homeDir)),
    ...(await collectOpencodeObservations(homeDir)),
    ...(await collectVibeObservations(homeDir)),
  ];
}
