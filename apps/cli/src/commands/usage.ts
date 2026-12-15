import type { Command } from "commander";
import type { UsageAgent, UsageRangePreset, UsageSnapshotFilters } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { parseCsvOption } from "../io/guardrails.js";
import { emitFailure, emitJsonSuccess } from "../io/output.js";
import { parsePositiveIntOption } from "../views/agent-views.js";

const VALID_RANGE_PRESETS = new Set(["7d", "30d", "90d", "all"]);

export function registerUsageCommand(program: Command, getApp: () => SkillFlowApp): void {
  const usageProgram = program
    .command("usage")
    .description("Inspect local skill usage telemetry snapshots");

  usageProgram
    .command("snapshot")
    .description("Return a usage snapshot with optional range, agent, and limit filters")
    .option("--range <preset>", "Time range preset: 7d, 30d, 90d, or all", "30d")
    .option("--from <isoDate>", "Custom range start ISO date")
    .option("--to <isoDate>", "Custom range end ISO date")
    .option("--agent <ids>", "Comma-separated agent ids to include")
    .option("--limit <n>", "Limit top skills/projects returned")
    .option("--json", "Print structured JSON envelope")
    .action(async (options: {
      range?: string;
      from?: string;
      to?: string;
      agent?: string;
      limit?: string;
      json?: boolean;
    }) => {
      if (options.range && !VALID_RANGE_PRESETS.has(options.range)) {
        emitFailure({
          command: "usage snapshot",
          json: options.json,
          errors: [
            {
              code: "INVALID_OPTION",
              message: `--range must be one of: ${Array.from(VALID_RANGE_PRESETS).join(", ")}.`,
            },
          ],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      const limitParsed = parsePositiveIntOption(options.limit, "--limit");
      if (!limitParsed.ok) {
        emitFailure({
          command: "usage snapshot",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: limitParsed.message }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      const agents = parseCsvOption(options.agent) as UsageAgent[] | undefined;
      const filters: UsageSnapshotFilters = {
        range: {
          ...(options.range ? { preset: options.range as UsageRangePreset } : {}),
          ...(options.from ? { from: options.from } : {}),
          ...(options.to ? { to: options.to } : {}),
        },
        ...(agents ? { filters: { agents } } : {}),
        ...(limitParsed.value
          ? {
              limits: {
                topSkills: limitParsed.value,
                projects: limitParsed.value,
                chartSkills: limitParsed.value,
              },
            }
          : {}),
      };

      try {
        const snapshot = await getApp().getUsageSnapshot(filters);
        if (options.json) {
          emitJsonSuccess({
            command: "usage snapshot",
            data: snapshot,
          });
          return;
        }

        console.log(
          `Usage (${options.range ?? "30d"}): ${snapshot.topSkills.length} skill(s), ${snapshot.topAgents.length} agent(s)`,
        );
        for (const skill of snapshot.topSkills.slice(0, limitParsed.value ?? 10)) {
          console.log(`  ${skill.skillLabel}  observed:${skill.observedUses}`);
        }
      } catch (error) {
        emitFailure({
          command: "usage snapshot",
          json: options.json,
          errors: [
            {
              code: "USAGE_SNAPSHOT_FAILED",
              message: error instanceof Error ? error.message : String(error),
            },
          ],
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
      }
    });
}
