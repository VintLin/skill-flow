import path from "node:path";
import type {
  DraftBinding,
  PreferencesFile,
  ProjectPathStatus,
  ProjectScope,
  ProjectScopePolicy,
  RecentProject,
} from "@skill-flow/domain/types";
import {
  isDisallowedProjectPath,
  probeProjectPathStatus,
  resolveMainWorktreePath,
  type ProjectDiscoveryResult,
} from "@skill-flow/core-engine/services/recent-project-service";

export type ProjectPathProbe = (
  projectPath: string | undefined,
) => Promise<ProjectPathStatus>;

export type ProjectScopeRegistryResult = {
  preferences: PreferencesFile;
  projects: RecentProject[];
  discoveryStatus: ProjectDiscoveryResult["status"];
};

type ProjectScopeRegistryOptions = {
  probeProjectPath?: ProjectPathProbe;
  retentionMs?: number;
};

const EMPTY_DRAFT: DraftBinding = {
  selectedLeafIds: [],
  enabledTargets: [],
};

export class ProjectScopeRegistry {
  private readonly probeProjectPath: ProjectPathProbe;
  private readonly retentionMs: number;

  constructor(options: ProjectScopeRegistryOptions = {}) {
    this.probeProjectPath = options.probeProjectPath ?? probeProjectPathStatus;
    this.retentionMs = options.retentionMs ?? 180 * 24 * 60 * 60 * 1000;
  }

  resolveDraft(
    preferences: PreferencesFile,
    scope: ProjectScope,
    sourceId: string,
    globalDraft: DraftBinding,
  ): DraftBinding {
    if (scope.kind === "global") {
      return { ...globalDraft };
    }

    const projectDraft = preferences.projectSourceDrafts[scope.projectId]?.[sourceId];
    return projectDraft
      ? {
          selectedLeafIds: [...projectDraft.selectedLeafIds],
          enabledTargets: [...projectDraft.enabledTargets],
          ...(projectDraft.enabledTargetsByLeafId ? { enabledTargetsByLeafId: structuredClone(projectDraft.enabledTargetsByLeafId) } : {}),
          ...(projectDraft.directLeafIdsByTarget ? {
            directLeafIdsByTarget: Object.fromEntries(
              Object.entries(projectDraft.directLeafIdsByTarget).map(([target, leafIds]) => [target, [...(leafIds ?? [])]]),
            ),
          } : {}),
        }
      : { ...EMPTY_DRAFT };
  }

  resolvePolicy(preferences: PreferencesFile, projectId: string, now = new Date().toISOString()): ProjectScopePolicy {
    const existing = preferences.projectScopePolicies?.[projectId];
    if (existing) {
      return {
        ...existing,
        exclude: { ...existing.exclude },
        skillOverrides: existing.skillOverrides.map((entry) => ({ ...entry })),
      };
    }
    return {
      projectId,
      exclude: {
        enabled: true,
        includeManagedProjectTargets: true,
        includeManagedAgentFiles: true,
        propagateToWorktrees: false,
      },
      worktreeMode: "current-only",
      skillOverrides: [],
      updatedAt: now,
    };
  }

  commitPolicy(
    preferences: PreferencesFile,
    policy: ProjectScopePolicy,
    expectedUpdatedAt?: string,
  ): PreferencesFile | undefined {
    const current = preferences.projectScopePolicies?.[policy.projectId];
    if (expectedUpdatedAt !== undefined && current?.updatedAt !== expectedUpdatedAt) return undefined;
    return {
      ...preferences,
      projectScopePolicies: {
        ...(preferences.projectScopePolicies ?? {}),
        [policy.projectId]: {
          ...policy,
          exclude: { ...policy.exclude },
          skillOverrides: policy.skillOverrides.map((entry) => ({ ...entry })),
        },
      },
    };
  }

  async reconcile(
    preferences: PreferencesFile,
    discovery: ProjectDiscoveryResult,
    sourceIds: Set<string>,
    now = new Date(),
  ): Promise<ProjectScopeRegistryResult> {
    if (discovery.status !== "complete") {
      return {
        preferences,
        projects: preferences.recentProjects,
        discoveryStatus: discovery.status,
      };
    }

    const existingProjects = new Map(
      preferences.recentProjects.map((project) => [project.projectId, project]),
    );
    const observedProjects = new Map(
      discovery.projects.map((project) => [project.projectId, project]),
    );
    const projectIds = new Set([
      ...existingProjects.keys(),
      ...observedProjects.keys(),
      ...Object.keys(preferences.projectSourceDrafts),
    ]);
    const projects: RecentProject[] = [];

    for (const projectId of projectIds) {
      const observed = observedProjects.get(projectId);
      const existing = existingProjects.get(projectId);
      const projectDrafts = preferences.projectSourceDrafts[projectId];
      const base = observed ?? existing ?? this.projectFromDraft(projectId, projectDrafts);
      if (!base) {
        continue;
      }

      if (observed) {
        const preferredPath = existing?.isManual && existing.projectPath
          ? existing.projectPath
          : (observed.projectPath ?? existing?.projectPath);
        const tools = observed.tools ?? existing?.tools;
        const pathStatus = preferredPath
          ? await this.probeProjectPath(preferredPath)
          : existing?.pathStatus ?? "unknown" as const;
        const resolvedTitle = existing?.customTitle?.trim()
          ? existing.customTitle.trim()
          : observed.title;
        const mergedProject = {
          projectId: observed.projectId,
          title: resolvedTitle,
          lastActivityAt: observed.lastActivityAt,
          ...(preferredPath ? { projectPath: preferredPath } : {}),
          ...(tools ? { tools: [...new Set([...(existing?.tools ?? []), ...(observed.tools ?? [])])] } : {}),
          ...(existing?.isManual ? { isManual: true } : {}),
          ...(existing?.customTitle ? { customTitle: existing.customTitle } : {}),
        } satisfies RecentProject;
        projects.push({
          ...mergedProject,
          pathStatus,
          lastSeenAt: now.toISOString(),
        });
        continue;
      }

      const pathStatus = base.projectPath
        ? await this.probeProjectPath(base.projectPath)
        : "unknown" as const;
      projects.push({
        ...base,
        pathStatus: base.isManual
          ? pathStatus
          : (pathStatus === "usable" ? "stale" : pathStatus),
      });
    }

    const retainedProjects = projects.filter((project) =>
      this.shouldRetainProject(project, preferences, now),
    );
    const retainedProjectIds = new Set(retainedProjects.map((project) => project.projectId));
    const nextPreferences: PreferencesFile = {
      ...preferences,
      recentProjects: retainedProjects,
      selectedProjectScope: this.normalizeSelectedScope(preferences.selectedProjectScope, retainedProjects),
      projectSourceDrafts: this.pruneMissingSources(
        Object.fromEntries(
          Object.entries(preferences.projectSourceDrafts).filter(([projectId]) =>
            retainedProjectIds.has(projectId) || Object.keys(preferences.projectSourceDrafts[projectId] ?? {}).length > 0,
          ),
        ),
        sourceIds,
      ),
    };

    return {
      preferences: nextPreferences,
      projects: retainedProjects,
      discoveryStatus: discovery.status,
    };
  }

  commitProjectDraft(
    preferences: PreferencesFile,
    projectId: string,
    sourceId: string,
    draft: DraftBinding,
    updatedAt = new Date().toISOString(),
    expectedUpdatedAt?: string,
  ): PreferencesFile | undefined {
    if (!this.matchesProjectDraftRevision(preferences, projectId, sourceId, expectedUpdatedAt)) {
      return undefined;
    }
    return {
      ...preferences,
      projectSourceDrafts: {
        ...preferences.projectSourceDrafts,
        [projectId]: {
          ...(preferences.projectSourceDrafts[projectId] ?? {}),
          [sourceId]: {
            sourceId,
            selectedLeafIds: [...new Set(draft.selectedLeafIds)],
            enabledTargets: [...new Set(draft.enabledTargets)],
            ...(draft.enabledTargetsByLeafId ? { enabledTargetsByLeafId: structuredClone(draft.enabledTargetsByLeafId) } : {}),
            ...(draft.directLeafIdsByTarget ? {
              directLeafIdsByTarget: Object.fromEntries(
                Object.entries(draft.directLeafIdsByTarget).map(([target, leafIds]) => [target, [...new Set(leafIds ?? [])]]),
              ),
            } : {}),
            updatedAt,
          },
        },
      },
    };
  }

  matchesProjectDraftRevision(
    preferences: PreferencesFile,
    projectId: string,
    sourceId: string,
    expectedUpdatedAt?: string,
  ): boolean {
    if (expectedUpdatedAt === undefined) {
      return true;
    }
    return preferences.projectSourceDrafts[projectId]?.[sourceId]?.updatedAt === expectedUpdatedAt;
  }

  selectScope(preferences: PreferencesFile, scope: ProjectScope): PreferencesFile {
    if (scope.kind === "project" && !preferences.recentProjects.some((project) => project.projectId === scope.projectId)) {
      throw new Error(`Project scope '${scope.projectId}' is not known.`);
    }
    return {
      ...preferences,
      selectedProjectScope: scope,
    };
  }

  async upsertProject(
    preferences: PreferencesFile,
    input: {
      projectId?: string;
      projectPath: string;
      title?: string;
      now?: string;
    },
  ): Promise<{ preferences: PreferencesFile; project: RecentProject }> {
    const rawPath = input.projectPath.trim();
    if (!rawPath) {
      throw new Error("Project path cannot be empty.");
    }
    const resolvedPath = await resolveMainWorktreePath(rawPath);
    if (isDisallowedProjectPath(resolvedPath)) {
      throw new Error("System root and home directory cannot be registered as a project.");
    }
    const pathStatus = await this.probeProjectPath(resolvedPath);
    if (pathStatus !== "usable") {
      throw new Error(`Project directory is not accessible or writable: ${resolvedPath}`);
    }

    const now = input.now ?? new Date().toISOString();
    const customTitle = input.title?.trim();
    const requestedId = input.projectId?.trim();
    const existingById = requestedId
      ? preferences.recentProjects.find((project) => project.projectId === requestedId)
      : undefined;
    const existingByPath = preferences.recentProjects.find(
      (project) => project.projectPath === resolvedPath,
    );
    const target = existingById ?? existingByPath;
    const nextProject: RecentProject = {
      projectId: target?.projectId ?? resolvedPath,
      title: customTitle || path.basename(resolvedPath) || resolvedPath,
      ...(customTitle ? { customTitle } : {}),
      lastActivityAt: target?.lastActivityAt ?? now,
      projectPath: resolvedPath,
      ...(target?.tools ? { tools: target.tools } : {}),
      pathStatus: "usable",
      lastSeenAt: now,
      isManual: true,
    };

    const remaining = preferences.recentProjects.filter(
      (project) => project.projectId !== nextProject.projectId && project.projectPath !== resolvedPath,
    );
    return {
      preferences: {
        ...preferences,
        recentProjects: [nextProject, ...remaining],
      },
      project: nextProject,
    };
  }

  forgetProject(preferences: PreferencesFile, projectId: string): PreferencesFile {
    const { [projectId]: _removedDrafts, ...remainingProjectDrafts } = preferences.projectSourceDrafts;
    const { [projectId]: _removedPolicy, ...remainingProjectPolicies } = preferences.projectScopePolicies ?? {};
    return {
      ...preferences,
      selectedProjectScope:
        preferences.selectedProjectScope.kind === "project" &&
          preferences.selectedProjectScope.projectId === projectId
          ? { kind: "global" }
          : preferences.selectedProjectScope,
      recentProjects: preferences.recentProjects.filter((project) => project.projectId !== projectId),
      projectSourceDrafts: remainingProjectDrafts,
      projectScopePolicies: remainingProjectPolicies,
    };
  }

  pruneMissingSources(
    projectSourceDrafts: PreferencesFile["projectSourceDrafts"],
    sourceIds: Set<string>,
  ): PreferencesFile["projectSourceDrafts"] {
    return Object.fromEntries(
      Object.entries(projectSourceDrafts).flatMap(([projectId, drafts]) => {
        const remainingDrafts = Object.fromEntries(
          Object.entries(drafts).filter(([sourceId]) => sourceIds.has(sourceId)),
        );
        return Object.keys(remainingDrafts).length > 0
          ? [[projectId, remainingDrafts]]
          : [];
      }),
    );
  }

  private normalizeSelectedScope(
    scope: ProjectScope,
    projects: RecentProject[],
  ): ProjectScope {
    if (scope.kind === "project" && projects.some((project) => project.projectId === scope.projectId)) {
      return scope;
    }
    return { kind: "global" };
  }

  private projectFromDraft(
    projectId: string,
    drafts: PreferencesFile["projectSourceDrafts"][string] | undefined,
  ): RecentProject | undefined {
    const updatedAt = Object.values(drafts ?? {})
      .map((draft) => draft.updatedAt)
      .sort()
      .at(-1);
    if (!updatedAt) {
      return undefined;
    }
    return {
      projectId,
      title: projectId,
      lastActivityAt: updatedAt,
      pathStatus: "unknown",
    };
  }

  private shouldRetainProject(
    project: RecentProject,
    preferences: PreferencesFile,
    now: Date,
  ): boolean {
    if (project.isManual) {
      return true;
    }
    if (project.projectPath && isDisallowedProjectPath(project.projectPath) &&
      Object.keys(preferences.projectSourceDrafts[project.projectId] ?? {}).length === 0 &&
      !(preferences.selectedProjectScope.kind === "project" && preferences.selectedProjectScope.projectId === project.projectId)) {
      return false;
    }
    if (!project.pathStatus || project.pathStatus === "usable") {
      return true;
    }
    if (preferences.selectedProjectScope.kind === "project" &&
      preferences.selectedProjectScope.projectId === project.projectId) {
      return true;
    }
    if (Object.keys(preferences.projectSourceDrafts[project.projectId] ?? {}).length > 0) {
      return true;
    }
    const lastReferenceAt = Date.parse(project.lastActivityAt);
    return Number.isFinite(lastReferenceAt) && now.getTime() - lastReferenceAt < this.retentionMs;
  }
}
