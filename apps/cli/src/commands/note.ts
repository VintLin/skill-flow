import type { Command } from "commander";
import type { SkillFlowApp, SourcePrivateNoteMutationView } from "@skill-flow/query/runtime";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { readTextInput } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

function formatMutationSummary(view: SourcePrivateNoteMutationView, dryRun: boolean): string {
  const prefix = dryRun ? "[dry-run] " : "";
  switch (view.action) {
    case "create":
      return `${prefix}Created private note for ${view.sourceName} [${view.sourceId}]`;
    case "update":
      return `${prefix}Updated private note for ${view.sourceName} [${view.sourceId}]`;
    case "clear":
      return `${prefix}Cleared private note for ${view.sourceName} [${view.sourceId}]`;
    case "unchanged":
      return `${prefix}Private note unchanged for ${view.sourceName} [${view.sourceId}]`;
  }
}

export function registerNoteCommand(program: Command, getApp: () => SkillFlowApp): void {
  const noteProgram = program
    .command("note")
    .description("Read, set, or clear local private notes for registered skills groups");

  noteProgram
    .command("get")
    .description("Read the local private note for a registered skills group (read-only)")
    .argument("<sourceId>", "Skills group id")
    .option("--json", "Print structured JSON envelope")
    .action(async (sourceId: string, options: { json?: boolean }) => {
      const result = await getApp().getSourcePrivateNote(sourceId);
      if (!result.ok) {
        emitFailure({
          command: "note get",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "note get",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      const view = result.data;
      console.log(`${view.sourceName} [${view.sourceId}]`);
      console.log(`Revision: ${view.revision}`);
      if (!view.exists) {
        console.log("Note: (none)");
      } else {
        console.log(`Updated: ${view.updatedAt}`);
        console.log(view.text);
      }
      printTextWarnings(result.warnings);
    });

  noteProgram
    .command("set")
    .description("Set (replace) the local private note for a registered skills group")
    .argument("<sourceId>", "Skills group id")
    .option("--text <value>", "Private note text (replaces existing note)")
    .option("--text-file <fileOrDash>", "UTF-8 file path (or '-' for stdin) containing the private note")
    .option("--expected-revision <revision>", "Require current note revision to match before writing")
    .option("--dry-run", "Preview note changes without modifying desktop.json")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceId: string,
      options: {
        text?: string;
        textFile?: string;
        expectedRevision?: string;
        dryRun?: boolean;
        json?: boolean;
      },
    ) => {
      const hasText = options.text !== undefined;
      const hasTextFile = options.textFile !== undefined;
      if (hasText === hasTextFile) {
        emitFailure({
          command: "note set",
          json: options.json,
          errors: [
            {
              code: "INVALID_OPTION",
              message: "Provide exactly one of --text <value> or --text-file <file|->.",
            },
          ],
          ...(options.dryRun ? { meta: { dryRun: true } } : {}),
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      let rawText: string;
      if (hasTextFile) {
        try {
          rawText = await readTextInput(options.textFile!);
        } catch (error) {
          emitFailure({
            command: "note set",
            json: options.json,
            errors: [
              {
                code: "INVALID_OPTION",
                message: `Failed to read --text-file: ${error instanceof Error ? error.message : String(error)}`,
              },
            ],
            ...(options.dryRun ? { meta: { dryRun: true } } : {}),
            exitCode: CLI_EXIT_CODE.USAGE_ERROR,
          });
          return;
        }
      } else {
        rawText = options.text!;
      }

      const result = await getApp().setSourcePrivateNote({
        sourceId,
        text: rawText,
        ...(options.expectedRevision !== undefined ? { expectedRevision: options.expectedRevision } : {}),
        ...(options.dryRun ? { dryRun: true } : {}),
      });
      if (!result.ok) {
        const isUsageError = result.errors.some(
          (err) => err.code === "NOTE_TEXT_EMPTY" || err.code === "NOTE_TOO_LONG",
        );
        emitFailure({
          command: "note set",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          ...(options.dryRun ? { meta: { dryRun: true } } : {}),
          exitCode: isUsageError ? CLI_EXIT_CODE.USAGE_ERROR : CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "note set",
          data: result.data,
          warnings: result.warnings,
          ...(options.dryRun ? { meta: { dryRun: true } } : {}),
        });
        return;
      }

      console.log(formatMutationSummary(result.data, Boolean(options.dryRun)));
      if (result.data.next.revision) {
        console.log(`Revision: ${result.data.next.revision}`);
      }
      printTextWarnings(result.warnings);
    });

  noteProgram
    .command("clear")
    .description("Clear the local private note for a registered skills group")
    .argument("<sourceId>", "Skills group id")
    .option("--expected-revision <revision>", "Require current note revision to match before clearing")
    .option("--dry-run", "Preview clearing without modifying desktop.json")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceId: string,
      options: {
        expectedRevision?: string;
        dryRun?: boolean;
        json?: boolean;
      },
    ) => {
      const result = await getApp().clearSourcePrivateNote({
        sourceId,
        ...(options.expectedRevision !== undefined ? { expectedRevision: options.expectedRevision } : {}),
        ...(options.dryRun ? { dryRun: true } : {}),
      });
      if (!result.ok) {
        emitFailure({
          command: "note clear",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          ...(options.dryRun ? { meta: { dryRun: true } } : {}),
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "note clear",
          data: result.data,
          warnings: result.warnings,
          ...(options.dryRun ? { meta: { dryRun: true } } : {}),
        });
        return;
      }

      console.log(formatMutationSummary(result.data, Boolean(options.dryRun)));
      console.log(`Revision: ${result.data.next.revision ?? "absent"}`);
      printTextWarnings(result.warnings);
    });
}
