import type { Command } from "commander";
import type { UpdateResolution } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { formatGroupRef } from "@skill-flow/integration/utils/naming";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { readJsonInput } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export function registerUpdateCommands(program: Command, getApp: () => SkillFlowApp): void {
  program
    .command("check-updates")
    .description("Check upstream updates and local edit conflicts without mutating managed sources")
    .argument("[sourceIds...]", "Optional skills group ids to check")
    .option("--include-external", "Include externally managed sources in update checks")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceIds: string[],
      options: { includeExternal?: boolean; json?: boolean },
    ) => {
      const result = await getApp().checkUpdates({
        ...(sourceIds.length > 0 ? { sourceIds } : {}),
        ...(options.includeExternal ? { includeExternal: true } : {}),
      });
      if (!result.ok) {
        emitFailure({
          command: "check-updates",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "check-updates",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Checked ${result.data.items.length} source(s) (status: ${result.data.status})`);
      for (const item of result.data.items) {
        console.log(
          `  ${item.sourceId}  status:${item.status}  +${item.added.length}  -${item.removed.length}  ~${item.changed.length}  localChanges:${item.localChanges.length}`,
        );
      }
      printTextWarnings(result.warnings);
    });

  program
    .command("update")
    .description("Update one or all managed skills groups")
    .argument("[sourceId]", "Optional skills group id")
    .option("--all", "Update all registered skills groups")
    .option("--mode <mode>", "Update mode: apply-safe")
    .option("--archive <policy>", "Backup archive policy: required or best-effort")
    .option("--resolutions <fileOrDash>", "JSON file (or '-' for stdin) with UpdateResolution[]")
    .option("--dry-run", "Run check-updates to preview planned updates without mutating state")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceId: string | undefined,
      options: {
        all?: boolean;
        mode?: string;
        archive?: string;
        resolutions?: string;
        dryRun?: boolean;
        json?: boolean;
      },
    ) => {
      const app = getApp();
      const ids = options.all || !sourceId ? undefined : [sourceId];

      if (options.mode && options.mode !== "apply-safe") {
        emitFailure({
          command: "update",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: "--mode must be 'apply-safe'." }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }
      const archivePolicy = options.archive === "strict"
        ? "required"
        : options.archive;
      if (archivePolicy && archivePolicy !== "required" && archivePolicy !== "best-effort") {
        emitFailure({
          command: "update",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: "--archive must be 'required', 'strict', or 'best-effort'." }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      if (options.dryRun) {
        const checked = await app.previewUpdateCheck(ids ? { sourceIds: ids } : {});
        if (!checked.ok) {
          emitFailure({
            command: "update",
            json: options.json,
            errors: checked.errors,
            warnings: checked.warnings,
            meta: { dryRun: true },
            exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
          });
          return;
        }
        if (options.json) {
          emitJsonSuccess({
            command: "update",
            data: {
              command: "update",
              check: checked.data,
            },
            warnings: checked.warnings,
            meta: { dryRun: true },
          });
          return;
        }
        console.log(`Dry-run update check: ${checked.data.items.length} source(s) (status: ${checked.data.status})`);
        for (const item of checked.data.items) {
          console.log(
            `  ${item.sourceId}  status:${item.status}  +${item.added.length}  -${item.removed.length}  ~${item.changed.length}  localChanges:${item.localChanges.length}`,
          );
        }
        printTextWarnings(checked.warnings);
        return;
      }

      let resolutions: UpdateResolution[] | undefined;
      if (options.resolutions) {
        try {
          const parsed = await readJsonInput(options.resolutions);
          if (!Array.isArray(parsed)) {
            emitFailure({
              command: "update",
              json: options.json,
              errors: [{ code: "INVALID_OPTION", message: "--resolutions must be a JSON array." }],
              exitCode: CLI_EXIT_CODE.USAGE_ERROR,
            });
            return;
          }
          resolutions = parsed as UpdateResolution[];
        } catch (error) {
          emitFailure({
            command: "update",
            json: options.json,
            errors: [
              {
                code: "INVALID_OPTION",
                message: `Failed to read --resolutions: ${error instanceof Error ? error.message : String(error)}`,
              },
            ],
            exitCode: CLI_EXIT_CODE.USAGE_ERROR,
          });
          return;
        }
      }

      const result = await app.updateSources(ids, undefined, {
        ...(options.mode === "apply-safe" ? { mode: "apply-safe" } : {}),
        ...(archivePolicy === "required" || archivePolicy === "best-effort"
          ? { archive: archivePolicy }
          : {}),
        ...(resolutions ? { resolutions } : {}),
      });
      if (!result.ok) {
        emitFailure({
          command: "update",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "update",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      const summariesResult = await app.listWorkflowsReadonly();
      const summaries = summariesResult.ok ? summariesResult.data.summaries : [];
      for (const item of result.data.updated) {
        const summary = summaries.find((summary) => summary.source.id === item.sourceId);
        const groupRef = summary ? formatGroupRef(summary.source) : item.sourceId;
        const repair = item.repaired ? `  repaired:${item.repairReason}` : "";
        console.log(
          `${groupRef}  changed:${item.changed}${repair}  +${item.addedLeafIds.length}  -${item.removedLeafIds.length}  invalidated:${item.invalidatedLeafIds.length}`,
        );
      }
      printTextWarnings(result.warnings);
    });
}
