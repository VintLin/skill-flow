import type { Command } from "commander";
import { buildAgentSkillMarkdown, buildCliContractDocument } from "../command-manifest.js";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { emitFailure, emitJsonSuccess } from "../io/output.js";

export function registerMetaCommands(program: Command): void {
  program
    .command("skill")
    .description("Print the concise authoritative SkillFlow handbook for AI Agents")
    .option("--json", "Print handbook wrapped in structured JSON envelope")
    .action((options: { json?: boolean }) => {
      const markdown = buildAgentSkillMarkdown();
      if (options.json) {
        emitJsonSuccess({
          command: "skill",
          data: {
            format: "markdown",
            content: markdown,
          },
        });
        return;
      }
      console.log(markdown);
    });

  program
    .command("contract")
    .description("Print machine-readable CLI contract, exit codes, and command metadata")
    .option("--command <name>", "Filter contract to a specific command prefix")
    .option("--json", "Print structured JSON envelope")
    .action((options: { command?: string; json?: boolean }) => {
      const doc = buildCliContractDocument(options.command);
      if (options.command && doc.commands.length === 0) {
        emitFailure({
          command: "contract",
          json: options.json,
          errors: [
            {
              code: "COMMAND_NOT_FOUND",
              message: `No CLI command matches '${options.command}'.`,
            },
          ],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      if (options.json) {
        emitJsonSuccess({
          command: "contract",
          data: doc,
        });
        return;
      }

      console.log(`SkillFlow CLI Contract v${doc.schemaVersion} (CLI ${doc.cliVersion}, Bridge ${doc.bridgeProtocolVersion})`);
      for (const entry of doc.commands) {
        const flags = [
          entry.effect,
          entry.supportsJson ? "json" : "",
          entry.supportsDryRun ? "dry-run" : "",
          entry.requiresYesInNonTty ? "yes-required" : "",
          entry.requiresTty ? "tty-only" : "",
        ].filter(Boolean).join(", ");
        console.log(`  ${entry.command}  [${flags}]  ${entry.summary}`);
      }
    });
}
