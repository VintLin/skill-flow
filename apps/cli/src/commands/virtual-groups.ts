import type { Command } from "commander";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { PROTOCOL_VERSION, type JsonValue } from "@skill-flow/shared-types/protocol";
import { executeBridgeRequest } from "../bridge-command.js";
import { CLI_COMMAND_MANIFEST } from "../command-manifest.js";
import { readJsonInput } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export function registerVirtualGroupCommands(program: Command, getApp: () => SkillFlowApp) {
  for (const command of ["virtual-group-catalog", "upsert-virtual-group", "assign-to-virtual-group",
    "dissolve-virtual-group", "preview-legacy-collection-upgrade", "upgrade-legacy-collection"] as const) {
    const spec = CLI_COMMAND_MANIFEST.find(item => item.command === command)!;
    const cli = program.command(command).description(spec.summary).option("--json", "Print a structured JSON envelope");
    const needsInput = command === "upsert-virtual-group" || command === "assign-to-virtual-group";
    if (needsInput) cli.requiredOption("--input <fileOrDash>", "Bridge 1.0 JSON payload file or '-' for stdin");
    else if (command === "dissolve-virtual-group") cli.argument("<groupId>");
    else if (command !== "virtual-group-catalog") cli.argument("<collectionId>");
    cli.action(async (...args: unknown[]) => {
      const options = cli.opts<{ input?: string; json?: boolean }>();
      try {
        const payload: JsonValue = options.input ? await readJsonInput(options.input) as JsonValue
          : command === "virtual-group-catalog" ? {}
          : command === "dissolve-virtual-group" ? { groupId: String(args[0]) } : { collectionId: String(args[0]) };
        const result = await executeBridgeRequest(getApp(), { protocolVersion: PROTOCOL_VERSION, command, payload });
        if (!result.ok) {
          emitFailure({ command, json: options.json, errors: result.errors, warnings: result.warnings });
        } else if (options.json) {
          emitJsonSuccess({ command, data: result.data, warnings: result.warnings });
        } else {
          console.log(JSON.stringify(result.data, null, 2));
          printTextWarnings(result.warnings);
        }
      } catch (error) {
        emitFailure({ command, json: options.json, errors: [{ code: "INVALID_GROUP_INPUT", message: String(error) }] });
      }
    });
  }
}
