import type { Command } from "commander";
import type { DraftBinding, ProjectScope } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { formatActionSummary } from "@skill-flow/integration/utils/format";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { collectOption, readJsonInput } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export function registerApplyCommand(program: Command, getApp: () => SkillFlowApp): void {
  program
    .command("apply")
    .description("Apply fine-grained skill and target bindings for a skills group")
    .argument("<sourceId>", "Skills group id")
    .option("--draft <fileOrDash>", "JSON file (or '-' for stdin) with selectedLeafIds, enabledTargets, optional enabledTargetsByLeafId")
    .option("--skill <leafId>", "Select a specific skill leaf id (repeatable)", collectOption, [])
    .option("--all-skills", "Select all skills in the group")
    .option("--target <id>", "Enable a deployment target (repeatable)", collectOption, [])
    .option("--clear-targets", "Disable all targets for this group")
    .option("--project <projectId>", "Apply bindings within a registered project scope")
    .option("--dry-run", "Preview planned deployment actions without modifying state or projections")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceId: string,
      options: {
        draft?: string;
        skill?: string[];
        allSkills?: boolean;
        target?: string[];
        clearTargets?: boolean;
        project?: string;
        dryRun?: boolean;
        json?: boolean;
      },
    ) => {
      const app = getApp();
      const scope: ProjectScope = options.project
        ? { kind: "project", projectId: options.project }
        : { kind: "global" };

      let draft: DraftBinding;
      if (options.draft) {
        try {
          const parsed = await readJsonInput(options.draft);
          if (
            !parsed ||
            typeof parsed !== "object" ||
            !Array.isArray((parsed as { selectedLeafIds?: unknown }).selectedLeafIds) ||
            !Array.isArray((parsed as { enabledTargets?: unknown }).enabledTargets)
          ) {
            emitFailure({
              command: "apply",
              json: options.json,
              errors: [
                {
                  code: "INVALID_DRAFT",
                  message: "--draft JSON must contain array fields 'selectedLeafIds' and 'enabledTargets'.",
                },
              ],
              exitCode: CLI_EXIT_CODE.USAGE_ERROR,
            });
            return;
          }
          draft = parsed as DraftBinding;
        } catch (error) {
          emitFailure({
            command: "apply",
            json: options.json,
            errors: [
              {
                code: "INVALID_DRAFT",
                message: `Failed to read --draft: ${error instanceof Error ? error.message : String(error)}`,
              },
            ],
            exitCode: CLI_EXIT_CODE.USAGE_ERROR,
          });
          return;
        }
      } else {
        const hasSkillArg = Boolean(options.allSkills || (options.skill && options.skill.length > 0));
        const hasTargetArg = Boolean(options.clearTargets || (options.target && options.target.length > 0));
        if (!hasSkillArg && !hasTargetArg) {
          emitFailure({
            command: "apply",
            json: options.json,
            errors: [
              {
                code: "INVALID_OPTION",
                message: "Provide --draft <file|-> or at least one of --skill, --all-skills, --target, --clear-targets.",
              },
            ],
            exitCode: CLI_EXIT_CODE.USAGE_ERROR,
          });
          return;
        }

        const inspected = await app.inspectSource(sourceId, scope);
        if (!inspected.ok) {
          emitFailure({
            command: "apply",
            json: options.json,
            errors: inspected.errors,
            warnings: inspected.warnings,
            exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
          });
          return;
        }

        const currentTargets = Object.entries(inspected.data.binding.targets)
          .filter(([, binding]) => binding?.enabled)
          .map(([target]) => target);

        const selectedLeafIds = options.allSkills
          ? inspected.data.leafs.map((leaf) => leaf.id)
          : options.skill && options.skill.length > 0
            ? options.skill
            : inspected.data.summary.source.selectionMode === "all"
              ? inspected.data.leafs.map(leaf => leaf.id)
              : inspected.data.binding.selectedLeafIds;

        const enabledTargets = options.clearTargets
          ? []
          : options.target && options.target.length > 0
            ? options.target
            : currentTargets;

        draft = {
          selectedLeafIds,
          enabledTargets,
          ...(!hasTargetArg && inspected.data.binding.enabledTargetsByLeafId
            ? { enabledTargetsByLeafId: inspected.data.binding.enabledTargetsByLeafId } : {}),
        };
      }

      if (options.dryRun) {
        const preview = await app.previewDraft(sourceId, draft, scope);
        if (!preview.ok) {
          emitFailure({
            command: "apply",
            json: options.json,
            errors: preview.errors,
            warnings: preview.warnings,
            meta: { dryRun: true },
            exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
          });
          return;
        }

        const planData = {
          command: "apply",
          scope,
          sourceId,
          draft,
          summary: `${preview.data.plan.actions.length} planned deployment action(s) for '${sourceId}'.`,
          actions: preview.data.plan.actions,
          requiresConfirmation: false,
        };
        if (options.json) {
          emitJsonSuccess({
            command: "apply",
            data: planData,
            warnings: preview.warnings,
            meta: { dryRun: true },
          });
          return;
        }
        console.log(planData.summary);
        const actionSummary = formatActionSummary(preview.data.plan.actions);
        if (actionSummary) console.log(actionSummary);
        printTextWarnings(preview.warnings);
        return;
      }

      const result = await app.applyDraft(sourceId, draft, scope);
      if (!result.ok) {
        emitFailure({
          command: "apply",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "apply",
          data: {
            sourceId,
            scope,
            actions: result.data.actions,
            selectedLeafIds: draft.selectedLeafIds,
            enabledTargets: draft.enabledTargets,
          },
          warnings: result.warnings,
        });
        return;
      }

      const summary = formatActionSummary(result.data.actions);
      console.log(summary || `Applied bindings for ${sourceId}.`);
      printTextWarnings(result.warnings);
    });
}
