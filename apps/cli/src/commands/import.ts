import { type Command, Option } from "commander";
import type { ImportDraft, ProjectScope } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { collectOption, readJsonInput } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export function registerImportCommand(program: Command, getApp: () => SkillFlowApp): void {
  const importProgram = program
    .command("import")
    .description("Two-stage import workflow: preview, prepare, and commit skill sources");

  importProgram
    .command("preview")
    .description("Preview skills discovered from a source locator without committing")
    .argument("<locator>", "Git URL, GitHub shorthand, ClawHub slug, or local path")
    .option("--security-scan", "Run local static security scan during preview")
    .option("--json", "Print structured JSON envelope")
    .action(async (locator: string, options: { securityScan?: boolean; json?: boolean }) => {
      const result = await getApp().previewImportSource(locator, Boolean(options.securityScan));
      if (!result.ok) {
        emitFailure({
          command: "import preview",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      if (result.data.status === "failed") {
        emitFailure({
          command: "import preview",
          json: options.json,
          data: result.data,
          warnings: result.warnings,
          errors: [
            {
              code: result.data.reasonCode,
              message: `Import preview failed (${result.data.reasonCode}).`,
            },
          ],
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "import preview",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Preview: ${result.data.canonicalRepo}  ${result.data.skills.length} skill(s)`);
      for (const skill of result.data.skills) {
        console.log(`  ${skill.providerSkillId}  ${skill.title}`);
      }
      printTextWarnings(result.warnings);
    });

  importProgram
    .command("prepare")
    .addOption(new Option("--local-mode <live|copy>", "Link a local workspace or copy it into managed storage").choices(["live", "copy"]))
    .description("Prepare a source for staged commit and return a preparationId")
    .argument("<locator>", "Git URL, GitHub shorthand, ClawHub slug, or local path")
    .option("--json", "Print structured JSON envelope")
    .action(async (locator: string, options: { json?: boolean; localMode?: "live" | "copy" }) => {
      const result = await getApp().prepareImportSource(locator, options.localMode ? { localMode: options.localMode } : undefined);
      if (!result.ok) {
        emitFailure({
          command: "import prepare",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      if (result.data.status === "failed") {
        emitFailure({
          command: "import prepare",
          json: options.json,
          data: result.data,
          warnings: result.warnings,
          errors: [
            {
              code: result.data.reasonCode,
              message: `Import prepare failed (${result.data.reasonCode}).`,
            },
          ],
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "import prepare",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Prepared: ${result.data.preparationId}  ${result.data.canonicalRepo}  status:${result.data.status}`);
      printTextWarnings(result.warnings);
    });

  importProgram
    .command("commit")
    .addOption(new Option("--local-mode <live|copy>", "Link a local workspace or copy it into managed storage").choices(["live", "copy"]))
    .description("Commit a previously prepared source with explicit skill/target selections")
    .argument("<preparationId>", "Preparation id returned by 'import prepare'")
    .option("--draft <fileOrDash>", "JSON file (or '-' for stdin) with ImportDraft")
    .option("--skill <selector>", "Select a skill selector (repeatable)", collectOption, [])
    .option("--target <id>", "Enable a deployment target (repeatable; defaults to OFF)", collectOption, [])
    .option("--name <displayName>", "Override display name for the imported group")
    .option("--project <projectId>", "Commit into a registered project scope")
    .option("--ack-security-warnings", "Acknowledge static security scan warnings")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      preparationId: string,
      options: {
        localMode?: "live" | "copy";
        draft?: string;
        skill?: string[];
        target?: string[];
        name?: string;
        project?: string;
        ackSecurityWarnings?: boolean;
        json?: boolean;
      },
    ) => {
      let draft: ImportDraft | undefined;
      if (options.draft) {
        try {
          const parsed = await readJsonInput(options.draft);
          if (!parsed || typeof parsed !== "object") {
            emitFailure({
              command: "import commit",
              json: options.json,
              errors: [{ code: "INVALID_DRAFT", message: "--draft must be a JSON object." }],
              exitCode: CLI_EXIT_CODE.USAGE_ERROR,
            });
            return;
          }
          draft = parsed as ImportDraft;
        } catch (error) {
          emitFailure({
            command: "import commit",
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
        draft = {
          skillSelectionMode: options.skill && options.skill.length > 0 ? "selected" : "all",
          selectedSkills: (options.skill ?? []).map((selector) => ({
            uiId: selector,
            selector: { kind: "repoPath" as const, path: selector },
          })),
          enabledTargets: options.target ?? [],
        };
      }

      const scope: ProjectScope = options.project
        ? { kind: "project", projectId: options.project }
        : { kind: "global" };

      const result = await getApp().commitPreparedImportSource(
        preparationId,
        draft,
        scope,
        Boolean(options.ackSecurityWarnings),
        options.localMode ? { localMode: options.localMode } : undefined,
      );
      if (!result.ok) {
        emitFailure({
          command: "import commit",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      if (result.data.status === "failed") {
        emitFailure({
          command: "import commit",
          json: options.json,
          data: result.data,
          warnings: result.warnings,
          errors: [
            {
              code: result.data.reasonCode,
              message: `Import commit failed (${result.data.reasonCode}).`,
            },
          ],
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "import commit",
          data: result.data,
          warnings: result.warnings,
        });
        return;
      }

      console.log(`Committed: ${result.data.canonicalRepo} [${result.data.sourceId}]`);
      printTextWarnings(result.warnings);
    });
}
