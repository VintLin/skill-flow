import type { Command } from "commander";
import type { ProjectScope } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { requireConfirmation } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export function registerProjectCommand(program: Command, getApp: () => SkillFlowApp): void {
  const projectProgram = program
    .command("project")
    .description("Manage registered projects, project scopes, and git-exclude isolation");

  projectProgram
    .command("list")
    .description("List registered projects and the currently selected scope (read-only)")
    .option("--json", "Print structured JSON envelope")
    .action(async (options: { json?: boolean }) => {
      const result = await getApp().listWorkflowsReadonly();
      if (!result.ok) {
        emitFailure({
          command: "project list",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      const data = {
        selectedProjectScope: result.data.selectedProjectScope,
        projects: result.data.recentProjects,
      };
      if (options.json) {
        emitJsonSuccess({
          command: "project list",
          data,
          warnings: result.warnings,
        });
        return;
      }

      const activeId =
        data.selectedProjectScope.kind === "project"
          ? data.selectedProjectScope.projectId
          : undefined;
      console.log(`Active scope: ${activeId ? `project:${activeId}` : "global"}`);
      if (data.projects.length === 0) {
        console.log("No registered projects.");
        return;
      }
      for (const project of data.projects) {
        const mark = project.projectId === activeId ? "*" : " ";
        console.log(`  [${mark}] ${project.projectId}  ${project.title}  (${project.projectPath})`);
      }
    });

  projectProgram
    .command("add")
    .description("Register or update a project directory")
    .argument("<projectPath>", "Absolute or relative path to the project directory")
    .option("--id <projectId>", "Explicit project id")
    .option("--title <title>", "Display title for the project")
    .option("--json", "Print structured JSON envelope")
    .action(async (projectPath: string, options: { id?: string; title?: string; json?: boolean }) => {
      const result = await getApp().upsertProject({
        projectPath,
        ...(options.id ? { projectId: options.id } : {}),
        ...(options.title ? { title: options.title } : {}),
      });
      if (!result.ok) {
        emitFailure({
          command: "project add",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "project add",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Registered project: ${result.data.project.title} [${result.data.project.projectId}] (${result.data.project.projectPath})`);
      printTextWarnings(result.warnings);
    });

  projectProgram
    .command("remove")
    .description("Forget a registered project and clean up managed project projections")
    .argument("<projectId>", "Registered project id")
    .option("--yes", "Confirm destructive project removal in non-interactive mode")
    .option("--json", "Print structured JSON envelope")
    .action(async (projectId: string, options: { yes?: boolean; json?: boolean }) => {
      if (
        !requireConfirmation({
          command: "project remove",
          yes: options.yes,
          json: options.json,
          actionSummary: `forgetting project '${projectId}' and cleaning up its projections`,
        })
      ) {
        return;
      }

      const result = await getApp().forgetProject(projectId);
      if (!result.ok) {
        emitFailure({
          command: "project remove",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "project remove",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Removed project: ${projectId} (cleanup: ${result.data.projectCleanup.status}, removed projections: ${result.data.projectCleanup.removedProjectionCount})`);
      printTextWarnings(result.warnings);
    });

  projectProgram
    .command("select")
    .description("Select active project scope ('global' or a registered projectId)")
    .argument("<scope>", "'global' or registered projectId")
    .option("--json", "Print structured JSON envelope")
    .action(async (scopeArg: string, options: { json?: boolean }) => {
      const scope: ProjectScope =
        scopeArg === "global"
          ? { kind: "global" }
          : { kind: "project", projectId: scopeArg };
      const result = await getApp().selectProjectScope(scope);
      if (!result.ok) {
        emitFailure({
          command: "project select",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "project select",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(
        `Selected scope: ${result.data.selectedProjectScope.kind === "project" ? result.data.selectedProjectScope.projectId : "global"}`,
      );
      printTextWarnings(result.warnings);
    });

  projectProgram
    .command("status")
    .description("Inspect git isolation, worktrees, and Claude overrides for a project")
    .argument("[projectId]", "Registered project id")
    .option("--project <path>", "Inspect an unregistered project path")
    .option("--json", "Print structured JSON envelope")
    .action(async (projectId: string | undefined, options: { project?: string; json?: boolean }) => {
      const result = await getApp().projectScopeStatus({
        ...(projectId ? { projectId } : {}),
        ...(options.project ? { projectPath: options.project } : {}),
      });
      if (!result.ok) {
        emitFailure({
          command: "project status",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "project status",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      const status = result.data.scopeStatus;
      console.log(`Git: ${status.git.kind} (${status.git.status})`);
      console.log(`Worktrees: ${status.git.worktrees.length}`);
      console.log(`Exclude: ${status.exclude.status}`);
      console.log(`Claude overrides: ${status.overrides.supported ? "supported" : "unavailable"}`);
      printTextWarnings(result.warnings);
    });

  projectProgram
    .command("sync")
    .description("Check, apply, or cleanup project git-exclude isolation")
    .argument("<projectId>", "Registered project id")
    .option("--mode <mode>", "check, apply, or cleanup", "apply")
    .option("--dry-run", "Equivalent to --mode check without mutating files")
    .option("--yes", "Confirm cleanup mode in non-interactive mode")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      projectId: string,
      options: { mode: string; dryRun?: boolean; yes?: boolean; json?: boolean },
    ) => {
      const effectiveMode = options.dryRun ? "check" : options.mode;
      if (effectiveMode !== "check" && effectiveMode !== "apply" && effectiveMode !== "cleanup") {
        emitFailure({
          command: "project sync",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: "Mode must be check, apply, or cleanup." }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      if (effectiveMode === "cleanup") {
        if (
          !requireConfirmation({
            command: "project sync",
            yes: options.yes,
            json: options.json,
            actionSummary: `cleaning up project scope '${projectId}'`,
            dryRunHint: `skill-flow project sync ${projectId} --dry-run --json`,
          })
        ) {
          return;
        }
      }

      const app = getApp();
      const result = options.dryRun
        ? await app.previewProjectScopeSync({ projectId })
        : await app.syncProjectScope({ projectId, mode: effectiveMode });
      if (!result.ok) {
        emitFailure({
          command: "project sync",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          meta: options.dryRun ? { dryRun: true } : undefined,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "project sync",
          data: result.data,
          warnings: result.warnings,
          meta: options.dryRun ? { dryRun: true } : undefined,
        });
        return;
      }

      console.log(`Exclude: ${result.data.scopeStatus.exclude.status}`);
      console.log(`Mutations: ${result.data.mutations.length}`);
      printTextWarnings(result.warnings);
    });
}
