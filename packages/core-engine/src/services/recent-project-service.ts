import fs from "node:fs/promises";
import path from "node:path";
import type { ProjectPathStatus, RecentProject } from "@skill-flow/domain";
import {
  collectProjectObservationScan,
  type ProjectObservation,
} from "@skill-flow/integration";

export function aggregateRecentProjects(
  observations: ProjectObservation[],
): RecentProject[] {
  const groups = new Set<ProjectObservationGroup>();

  for (const observation of observations) {
    const stableProjectId = isPathProjectId(observation.projectId)
      ? null
      : observation.projectId.trim();
    const pathKey = normalizeProjectPathKey(observation.projectPath);
    const matchingGroups = new Set(
      Array.from(groups).filter((group) => {
        if (stableProjectId && group.stableProjectIds.has(stableProjectId)) {
          return true;
        }
        if (!pathKey || !group.pathKeys.has(pathKey)) {
          return false;
        }
        return !stableProjectId
          || group.stableProjectIds.size === 0
          || group.stableProjectIds.has(stableProjectId);
      }),
    );

    const group = matchingGroups.values().next().value ?? {
      stableProjectIds: new Set<string>(),
      pathKeys: new Set<string>(),
      observations: [],
    } satisfies ProjectObservationGroup;
    groups.add(group);

    for (const duplicateGroup of matchingGroups) {
      if (duplicateGroup === group) {
        continue;
      }
      group.observations.push(...duplicateGroup.observations);
      for (const projectId of duplicateGroup.stableProjectIds) group.stableProjectIds.add(projectId);
      for (const key of duplicateGroup.pathKeys) group.pathKeys.add(key);
      groups.delete(duplicateGroup);
    }

    if (stableProjectId) group.stableProjectIds.add(stableProjectId);
    if (pathKey) group.pathKeys.add(pathKey);
    group.observations.push(observation);
  }

  return Array.from(groups)
    .map((group) => mergeProjectObservationGroup(group.observations))
    .sort(
      (a, b) =>
        new Date(b.lastActivityAt).getTime() -
        new Date(a.lastActivityAt).getTime(),
    );
}

export type RecentProjectPage = {
  projects: RecentProject[];
  page: number;
  pageSize: number;
  total: number;
  totalPages: number;
  hasPreviousPage: boolean;
  hasNextPage: boolean;
};

export type ProjectDiscoveryStatus = "complete" | "partial" | "failed" | "unsupported";

export type ProjectDiscoverySourceStatus = {
  sourceId: string;
  status: ProjectDiscoveryStatus;
  error?: string;
};

export type ProjectDiscoveryResult = {
  projects: RecentProject[];
  status: ProjectDiscoveryStatus;
  sources: ProjectDiscoverySourceStatus[];
};

export function paginateRecentProjects(
  projects: RecentProject[],
  requestedPage = 1,
  requestedPageSize = 10,
): RecentProjectPage {
  const pageSize = Math.max(1, Math.floor(requestedPageSize));
  const total = projects.length;
  const totalPages = Math.max(1, Math.ceil(total / pageSize));
  const page = Math.min(totalPages, Math.max(1, Math.floor(requestedPage)));
  const start = (page - 1) * pageSize;

  return {
    projects: projects.slice(start, start + pageSize),
    page,
    pageSize,
    total,
    totalPages,
    hasPreviousPage: page > 1,
    hasNextPage: page < totalPages,
  };
}

type ProjectObservationGroup = {
  stableProjectIds: Set<string>;
  pathKeys: Set<string>;
  observations: ProjectObservation[];
};

function normalizeProjectPathKey(projectPath: string | undefined): string | null {
  const trimmedPath = projectPath?.trim();
  if (!trimmedPath) {
    return null;
  }

  const isWindowsPath = /^[A-Za-z]:[\\/]/.test(trimmedPath) || trimmedPath.includes("\\");
  if (isWindowsPath) {
    const normalizedPath = path.win32.normalize(trimmedPath).replaceAll("\\", "/");
    const root = path.win32.parse(normalizedPath).root.replaceAll("\\", "/");
    if (normalizedPath === root) {
      return normalizedPath.toLowerCase();
    }
    return normalizedPath.replace(/\/+$/, "").toLowerCase() || null;
  }

  const normalizedPath = path.posix.normalize(trimmedPath);
  if (normalizedPath === path.posix.parse(normalizedPath).root) {
    return normalizedPath;
  }
  return normalizedPath.replace(/\/+$/, "") || null;
}

function isPathProjectId(projectId: string): boolean {
  return projectId.startsWith("/")
    || projectId.startsWith("./")
    || projectId.startsWith("../")
    || /^[A-Za-z]:[\\/]/.test(projectId)
    || projectId.includes("\\");
}

function mergeProjectObservationGroup(observations: ProjectObservation[]): RecentProject {
  const first = observations[0]!;
  let projectId = first.projectId;
  let title = first.title;
  let lastActivityAt = first.observedAt;
  let projectPath = first.projectPath;
  const tools = new Set<string>([first.tool]);

  for (const observation of observations.slice(1)) {
    const isNewer = new Date(observation.observedAt).getTime() > new Date(lastActivityAt).getTime();
    if (isNewer) {
      title = observation.title;
      lastActivityAt = observation.observedAt;
    }
    if (observation.projectPath && (!projectPath || isNewer)) {
      projectPath = observation.projectPath;
    }
    if (isPathProjectId(projectId) && !isPathProjectId(observation.projectId)) {
      projectId = observation.projectId;
    }
    tools.add(observation.tool);
  }

  return {
    projectId,
    title,
    lastActivityAt,
    ...(projectPath ? { projectPath } : {}),
    tools: Array.from(tools).sort(),
  };
}

export async function resolveUsableProjectPath(projectPath: string | undefined): Promise<string | null> {
  const trimmedPath = projectPath?.trim();
  if (!trimmedPath) {
    return null;
  }

  try {
    const resolvedPath = await fs.realpath(trimmedPath);
    const stat = await fs.stat(resolvedPath);
    return stat.isDirectory() ? resolvedPath : null;
  } catch {
    return null;
  }
}

export async function probeProjectPathStatus(projectPath: string | undefined): Promise<ProjectPathStatus> {
  const trimmedPath = projectPath?.trim();
  if (!trimmedPath) {
    return "unknown";
  }

  try {
    const resolvedPath = await fs.realpath(trimmedPath);
    const stat = await fs.stat(resolvedPath);
    return stat.isDirectory() ? "usable" : "missing";
  } catch (error) {
    const code = typeof error === "object" && error !== null && "code" in error
      ? error.code
      : undefined;
    return code === "ENOENT" || code === "ENOTDIR" ? "missing" : "unreadable";
  }
}

export class RecentProjectService {
  constructor(
    private readonly homeDir?: string,
    private readonly cacheRoot?: string,
  ) {}

  async discoverRecentProjects(
    fallbackProjects: RecentProject[] = [],
  ): Promise<ProjectDiscoveryResult> {
    let scan: Awaited<ReturnType<typeof collectProjectObservationScan>>;
    try {
      scan = await collectProjectObservationScan(this.homeDir, this.cacheRoot);
    } catch (error) {
      return {
        projects: fallbackProjects,
        status: "failed",
        sources: [{
          sourceId: "project-observations",
          status: "failed",
          error: error instanceof Error ? error.message : String(error),
        }],
      };
    }

    return {
      projects: aggregateRecentProjects(scan.observations),
      status: scan.status,
      sources: scan.sources,
    };
  }

  async listRecentProjects(fallbackProjects: RecentProject[] = []): Promise<RecentProject[]> {
    let scan: Awaited<ReturnType<typeof collectProjectObservationScan>>;
    try {
      scan = await collectProjectObservationScan(this.homeDir, this.cacheRoot);
    } catch {
      return fallbackProjects;
    }
    if (scan.status === "failed" || scan.status === "unsupported") {
      return fallbackProjects;
    }
    const validatedObservations = await this.validateObservations(scan.observations);
    const projects = aggregateRecentProjects(validatedObservations);
    if (projects.length === 0 && fallbackProjects.length > 0) {
      return fallbackProjects;
    }
    return projects.filter((project) => Boolean(project.projectPath));
  }

  private async validateObservations(
    observations: ProjectObservation[],
  ): Promise<ProjectObservation[]> {
    const validatedObservations = (
      await Promise.all(
        observations.map(async (observation) => {
          if (!observation.projectPath) {
            return observation;
          }

          const resolvedProjectPath = await resolveUsableProjectPath(observation.projectPath);
          if (!resolvedProjectPath) {
            return null;
          }

          return {
            ...observation,
            projectPath: resolvedProjectPath,
          } satisfies ProjectObservation;
        }),
      )
    ).filter((observation): observation is ProjectObservation => observation !== null);
    return validatedObservations;
  }

  async listRecentProjectsPage(
    requestedPage = 1,
    requestedPageSize = 10,
    fallbackProjects: RecentProject[] = [],
  ): Promise<RecentProjectPage> {
    const projects = await this.listRecentProjects(fallbackProjects);
    return paginateRecentProjects(projects, requestedPage, requestedPageSize);
  }
}
