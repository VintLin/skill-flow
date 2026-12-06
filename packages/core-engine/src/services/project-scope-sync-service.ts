import type {
  ProjectGitIdentity,
  ProjectScopePolicy,
  ProjectScopeStatus,
  ProjectSkillOverride,
  ProjectionRecord,
} from "@skill-flow/domain/types";
import { ProjectGitService } from "@skill-flow/integration";
import { ProjectScopeFileService } from "./project-scope-file-service.js";

export class ProjectScopeSyncService {
  constructor(
    private readonly gitService = new ProjectGitService(),
    private readonly fileService = new ProjectScopeFileService(),
  ) {}

  async discover(projectPath: string): Promise<{ git: ProjectGitIdentity; warnings: Array<{ code: string; message: string }> }> {
    const result = await this.gitService.discover(projectPath);
    return result.ok
      ? { git: result.data, warnings: [] }
      : { git: result.data, warnings: result.code === "PROJECT_GIT_UNAVAILABLE" ? [] : [{ code: result.code, message: result.message }] };
  }

  async status(input: {
    projectId: string;
    projectPath: string;
    policy: ProjectScopePolicy;
    projections: ProjectionRecord[];
  }): Promise<{ status: ProjectScopeStatus; warnings: Array<{ code: string; message: string }> }> {
    const discovered = await this.discover(input.projectPath);
    const fileStatus = await this.fileService.inspect({ ...input, git: discovered.git });
    const issues = discovered.warnings.map((warning) => ({
      sourceId: "project",
      severity: "warning" as const,
      code: warning.code,
      path: input.projectPath,
      message: warning.message,
    }));
    return {
      status: {
        projectId: input.projectId,
        projectPath: input.projectPath,
        git: discovered.git,
        exclude: {
          status: fileStatus.status,
          managedEntries: fileStatus.managedEntries,
          foreignEntries: fileStatus.foreignEntries,
          ...(fileStatus.path ? { path: fileStatus.path } : {}),
        },
        overrides: fileStatus.overrides,
        externalSkills: [],
        issues,
      },
      warnings: discovered.warnings,
    };
  }

  async sync(input: {
    projectId: string;
    projectPath: string;
    policy: ProjectScopePolicy;
    projections: ProjectionRecord[];
    ownedSkillOverrides?: ProjectSkillOverride[];
  }) {
    const discovered = await this.discover(input.projectPath);
    const mutation = await this.fileService.sync({ ...input, git: discovered.git });
    return {
      ...mutation,
      warnings: [...discovered.warnings, ...mutation.warnings],
      errors: mutation.errors,
      git: discovered.git,
    };
  }
}
