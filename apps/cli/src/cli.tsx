#!/usr/bin/env node
import { realpathSync } from "node:fs";
import fs from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { Command, Option } from "commander";
import packageJson from "../package.json" with { type: "json" };
import { SkillFlowApp } from "@skill-flow/query/runtime";
import { formatGroupRef } from "@skill-flow/integration/utils/naming";
import {
  formatActionSummary,
  formatDoctorIssue,
  formatWorkflowList,
} from "@skill-flow/integration/utils/format";
import { filterAddWarnings, resolveAddSourceLocator } from "@skill-flow/integration/utils/cli";
import { buildFindCommand } from "@skill-flow/integration/utils/find-command";
import { runBridgeCommand } from "./bridge-runner.js";
import { runMigrateStateCli } from "./state-migration-command.js";
import { parseImportManifestText } from "./import-manifest-command.js";
import { CLI_EXIT_CODE } from "./io/exit-codes.js";
import { collectOption, parseCsvOption, requireConfirmation } from "./io/guardrails.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "./io/output.js";
import { checkInteractiveTty } from "./io/tty.js";
import {
  applyLimit,
  filterWorkflowSummaries,
  LIST_ITEM_FIELDS,
  parseFieldsOption,
  parsePositiveIntOption,
  projectRecordFields,
  toCompactListItem,
} from "./views/agent-views.js";
import { registerVirtualGroupCommands } from "./commands/virtual-groups.js";
import { registerMetaCommands } from "./commands/meta.js";
import { registerInspectCommand } from "./commands/inspect.js";
import { registerApplyCommand } from "./commands/apply.js";
import { registerSyncCommands } from "./commands/sync.js";
import { registerImportCommand } from "./commands/import.js";
import { registerProjectCommand } from "./commands/project.js";
import { registerUsageCommand } from "./commands/usage.js";
import { registerUpdateCommands } from "./commands/updates.js";
import { registerNoteCommand } from "./commands/note.js";
import { runCacheDoctor, type DoctorOptions } from "./commands/doctor-cache.js";

export const cliProgram = new Command();
const program = cliProgram;
let cachedApp: SkillFlowApp | undefined;
const getApp = (): SkillFlowApp => {
  cachedApp ??= new SkillFlowApp();
  return cachedApp;
};

process.env.SKILL_FLOW_CALLER ??= "cli";

program
  .name("skill-flow")
  .description("Workflow-first skill projection manager")
  .version(packageJson.version);

registerMetaCommands(program);
registerVirtualGroupCommands(program, getApp);
registerInspectCommand(program, getApp);
registerApplyCommand(program, getApp);
registerImportCommand(program, getApp);
registerSyncCommands(program, getApp);
registerProjectCommand(program, getApp);
registerUsageCommand(program, getApp);
registerUpdateCommands(program, getApp);
registerNoteCommand(program, getApp);

const securityProgram = program
  .command("security")
  .description("Inspect local Skill content with the deterministic security scanner");

securityProgram
  .command("scan")
  .argument("<skillPath>", "Local Skill directory or source checkout")
  .option("--json", "Print structured JSON envelope")
  .action(async (skillPath: string, options: { json?: boolean }) => {
    try {
      const report = await getApp().securityScanner.scanSkillDirectory(skillPath);
      if (options.json) {
        if (report.status === "failed") {
          emitFailure({
            command: "security scan",
            json: true,
            data: report,
            errors: [
              {
                code: "SECURITY_SCAN_FAILED",
                message: `Security scan failed with ${report.warningCount} warning(s).`,
              },
            ],
            exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
          });
          return;
        }
        emitJsonSuccess({
          command: "security scan",
          data: report,
        });
        return;
      }
      console.log(`${report.status} · ${report.coverage} · ${report.warningCount} warning(s) · ${report.noteCount} note(s)`);
      for (const finding of report.findings) {
        console.log(`${finding.file}:${finding.line}  ${finding.kind} ${finding.level}  ${finding.snippet}`);
      }
      if (report.more > 0) console.log(`... ${report.more} more finding(s)`);
      if (report.status === "failed") process.exitCode = CLI_EXIT_CODE.RUNTIME_ERROR;
    } catch (error) {
      emitFailure({
        command: "security scan",
        json: options.json,
        errors: [
          {
            code: "SECURITY_SCAN_ERROR",
            message: error instanceof Error ? error.message : String(error),
          },
        ],
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
    }
  });

program
  .command("add")
  .addOption(new Option("--local-mode <live|copy>", "Link a local workspace or copy it into managed storage").choices(["live", "copy"]))
  .argument("<source>", "Source locator")
  .option("--path <repoSubpath>", "Filter Git sources to a specific repo subpath")
  .option("--from <catalog>", "Interpret source using a named catalog")
  .option("--skill <id>", "Enable a specific skill selector", collectOption, [])
  .option("--agent <target>", "Enable a specific deployment target", collectOption, [])
  .option("--yes", "Skip prompts and use default selections")
  .option("--all", "Enable all discovered skills and all detected targets")
  .option("--json", "Print structured JSON envelope (requires --yes or --all)")
  .action(async (
    source: string,
    options: {
      path?: string;
      localMode?: "live" | "copy";
      from?: string;
      skill?: string[];
      agent?: string[];
      yes?: boolean;
      all?: boolean;
      json?: boolean;
    },
  ) => {
    const nonInteractive = Boolean(options.all || options.yes);
    if (!nonInteractive) {
      const ttyFailure = checkInteractiveTty(
        "add",
        "Pass --yes or --all for non-interactive add, or use 'skill-flow import preview/prepare/commit --json'.",
      );
      if (ttyFailure || options.json) {
        emitFailure({
          command: "add",
          json: options.json,
          errors: [
            ttyFailure ?? {
              code: "NON_INTERACTIVE_REQUIRED",
              message: "'skill-flow add --json' requires --yes or --all.",
              hint: "Pass --yes or --all, or use 'skill-flow import preview/prepare/commit --json'.",
            },
          ],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }
    }

    let resolvedSource: string;
    try {
      resolvedSource = resolveAddSourceLocator(source, options.from);
    } catch (error) {
      emitFailure({
        command: "add",
        json: options.json,
        errors: [
          {
            code: "INVALID_LOCATOR",
            message: error instanceof Error ? error.message : String(error),
          },
        ],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }

    const request = {
      locator: resolvedSource,
      ...(options.localMode ? { localMode: options.localMode } : {}),
      ...(options.path ? { path: options.path } : {}),
      ...(options.skill?.length ? { requestedSkills: options.skill } : {}),
      ...(options.agent?.length ? { requestedAgents: options.agent } : {}),
      ...(options.yes ? { yes: true } : {}),
      ...(options.all ? { all: true } : {}),
    };

    if (nonInteractive) {
      const { runAddFlowNonInteractive } = await import("@skill-flow/tui/add-flow.js");
      const result = await runAddFlowNonInteractive(
        createProgressReportingAddApp(getApp(), Boolean(options.json)),
        request,
      );
      handleAddFlowResult(result, { json: Boolean(options.json) });
      return;
    }

    const { runRenderedAddFlow } = await import("./tui-runners.js");
    const result = await runRenderedAddFlow(getApp(), request);
    handleAddFlowResult(result, { rendered: true, json: false });
  });

program
  .command("adopt")
  .argument("<paths...>", "Absolute paths owned by another installer")
  .option("--name <displayName>", "External source display name")
  .option("--json", "Print structured JSON envelope")
  .action(async (paths: string[], options: { name?: string; json?: boolean }) => {
    const result = await getApp().adoptExternalSource(paths, {
      ...(options.name ? { displayName: options.name } : {}),
    });
    if (!result.ok) {
      emitFailure({
        command: "adopt",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "adopt",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(`Adopted external source: ${formatGroupRef(result.data.manifest)}`);
    printTextWarnings(result.warnings);
  });

const externalProgram = program
  .command("external")
  .description("Inspect and update externally managed skill sources");

externalProgram
  .command("status")
  .argument("[sourceId]", "Optional external source id")
  .action(async (sourceId: string | undefined) => {
    const app = getApp();
    const listed = sourceId ? undefined : await app.listWorkflows();
    if (listed && !listed.ok) {
      emitFailure({ command: "external status", errors: listed.errors });
      return;
    }
    const ids = sourceId
      ? [sourceId]
      : listed?.data.summaries
          .filter((summary) => summary.source.ownership === "external")
          .map((summary) => summary.source.id) ?? [];
    for (const id of ids) {
      const result = await app.refreshExternalSource(id);
      if (!result.ok) {
        emitFailure({ command: "external status", errors: result.errors });
        continue;
      }
      console.log(`${formatGroupRef(result.data.manifest)}  ${result.data.lock.externalStatus}`);
      if (result.data.lock.externalVersionStatus) {
        console.log(`  version: ${result.data.lock.installedVersion ?? "unknown"} -> ${result.data.lock.upstreamVersion ?? "unknown"} (${result.data.lock.externalVersionStatus})`);
      }
      printTextWarnings(result.warnings);
    }
  });

externalProgram
  .command("configure")
  .argument("<sourceId>", "External source id")
  .option("--update-step <json>", "One JSON command step; repeat for multi-step updates", collectOption, [])
  .option("--version-probe <json>", "JSON command step that prints the installed version")
  .option("--github-release <owner/repository>", "GitHub repository used for release comparison")
  .option("--include-prerelease", "Allow prerelease comparison when supported")
  .action(async (
    sourceId: string,
    options: {
      updateStep: string[];
      versionProbe?: string;
      githubRelease?: string;
      includePrerelease?: boolean;
    },
  ) => {
    let updateSteps: Array<{ executable: string; args: string[]; workingDirectory?: string }> | undefined;
    let versionProbe: { executable: string; args: string[]; workingDirectory?: string } | undefined;
    try {
      updateSteps = options.updateStep.length
        ? options.updateStep.map(
            (step) =>
              JSON.parse(step) as {
                executable: string;
                args: string[];
                workingDirectory?: string;
              },
          )
        : undefined;
      versionProbe = options.versionProbe
        ? (JSON.parse(options.versionProbe) as {
            executable: string;
            args: string[];
            workingDirectory?: string;
          })
        : undefined;
    } catch (error) {
      emitFailure({
        command: "external configure",
        errors: [{ code: "INVALID_OPTION", message: `Invalid --update-step JSON: ${String(error)}` }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    if (!updateSteps && !versionProbe && !options.githubRelease) {
      emitFailure({
        command: "external configure",
        errors: [
          {
            code: "INVALID_OPTION",
            message: "Provide --update-step, --version-probe, or --github-release.",
          },
        ],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    const result = await getApp().configureExternalSource(sourceId, {
      ...(updateSteps ? { updateSteps } : {}),
      ...(versionProbe ? { versionProbe } : {}),
      ...(options.githubRelease
        ? {
            upstream: {
              kind: "github-release" as const,
              repository: options.githubRelease,
              ...(options.includePrerelease ? { includePrerelease: true } : {}),
            },
          }
        : {}),
    });
    if (!result.ok) {
      emitFailure({ command: "external configure", errors: result.errors });
      return;
    }
    console.log(`Configured external source: ${result.data.displayName}`);
  });

externalProgram
  .command("update")
  .argument("<sourceId>", "External source id")
  .requiredOption("--confirm-external-update", "Confirm execution of the configured external updater")
  .action(async (sourceId: string) => {
    const result = await getApp().updateExternalSource(sourceId);
    if (!result.ok) {
      emitFailure({ command: "external update", errors: result.errors });
      return;
    }
    console.log(`Updated external source: ${formatGroupRef(result.data.manifest)}`);
    printTextWarnings(result.warnings);
  });

program
  .command("list")
  .option("--ids", "Show source ids next to display names")
  .option("--warnings", "Show warning details under affected groups")
  .option("--compact", "Emit compact agent-oriented group records without local paths")
  .option("--status <health>", "Filter by group health (HEALTHY, PARTIAL, BLOCKED, INACTIVE)")
  .option("--target <id>", "Filter to groups enabled on a specific target")
  .option("--kind <kind>", "Filter by source kind (git, local, clawhub, etc.)")
  .option("--fields <list>", `Comma-separated compact fields (${LIST_ITEM_FIELDS.join(", ")})`)
  .option("--limit <n>", "Limit number of returned groups")
  .option("--json", "Print structured JSON envelope (read-only snapshot)")
  .action(async (options: {
    ids?: boolean;
    warnings?: boolean;
    compact?: boolean;
    status?: string;
    target?: string;
    kind?: string;
    fields?: string;
    limit?: string;
    json?: boolean;
  }) => {
    const fieldsParsed = parseFieldsOption(options.fields, LIST_ITEM_FIELDS);
    if (!fieldsParsed.ok) {
      emitFailure({
        command: "list",
        json: options.json,
        errors: [{ code: "INVALID_OPTION", message: fieldsParsed.message }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    const limitParsed = parsePositiveIntOption(options.limit, "--limit");
    if (!limitParsed.ok) {
      emitFailure({
        command: "list",
        json: options.json,
        errors: [{ code: "INVALID_OPTION", message: limitParsed.message }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }

    const result = await getApp().listWorkflowsReadonly();
    if (!result.ok) {
      emitFailure({
        command: "list",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }

    const filtered = filterWorkflowSummaries(result.data.summaries, {
      status: options.status,
      target: options.target,
      kind: options.kind,
    });
    const pinnedSet = new Set(result.data.pinnedSourceIds);
    const useCompact = Boolean(options.compact || fieldsParsed.fields);

    if (options.json) {
      const includeLocator = Boolean(fieldsParsed.fields?.includes("locator"));
      const records = useCompact
        ? filtered.map((summary) =>
            projectRecordFields(
              toCompactListItem(summary, pinnedSet, { includeLocator }) as unknown as Record<string, unknown>,
              fieldsParsed.fields,
            ),
          )
        : filtered;
      const limited = applyLimit(records, limitParsed.value);
      emitJsonSuccess({
        command: "list",
        data: {
          items: limited.items,
          availableTargets: result.data.availableTargets,
          initialized: result.data.initialized,
        },
        warnings: result.warnings,
        meta: {
          total: limited.total,
          truncated: limited.truncated,
        },
      });
      return;
    }

    const limitedSummaries = applyLimit(filtered, limitParsed.value);
    console.log(
      formatWorkflowList(limitedSummaries.items, {
        showIds: Boolean(options.ids),
        showWarnings: Boolean(options.warnings),
      }),
    );
    if (limitedSummaries.truncated) {
      console.log(`... ${limitedSummaries.total - limitedSummaries.items.length} more group(s)`);
    }
  });

const routerProgram = program
  .command("router")
  .description("Inspect and configure Skill Router projection mode");

routerProgram
  .command("status")
  .option("--target <id>", "Limit the status to one target")
  .option("--source <sourceId>", "Limit the status to targets enabled for a source group")
  .option("--json", "Print structured JSON envelope")
  .action(async (options: { target?: string; source?: string; json?: boolean }) => {
    const result = await getApp().inspectRouter({
      ...(options.target ? { target: options.target } : {}),
      ...(options.source ? { sourceId: options.source } : {}),
    });
    if (!result.ok) {
      emitFailure({
        command: "router status",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "router status",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(`Router: ${result.data.preferences.enabled ? "enabled" : "disabled"}  ${result.data.preferences.name}  budget:${result.data.preferences.defaultTokenBudget}`);
    for (const summary of result.data.summaries) {
      console.log(`${summary.target}  ${summary.mode}  ${summary.usedTokens}/${summary.budget} tokens  routed:${summary.routedCount} direct:${summary.directCount}${summary.omittedLeafCount ? ` omitted:${summary.omittedLeafCount}` : ""}`);
    }
    printTextWarnings(result.warnings);
  });

routerProgram
  .command("enable")
  .option("--target <id>", "Enable Router for one target")
  .action(async (options: { target?: string }) => {
    const target = options.target;
    const result = await getApp().saveSettings({
      skillRouter: target
        ? { targets: { [target]: { enabled: true } } }
        : { enabled: true },
    });
    handleRouterSettingsResult(result);
  });

routerProgram
  .command("disable")
  .option("--target <id>", "Disable Router for one target")
  .action(async (options: { target?: string }) => {
    const target = options.target;
    const result = await getApp().saveSettings({
      skillRouter: target
        ? { targets: { [target]: { enabled: false } } }
        : { enabled: false },
    });
    handleRouterSettingsResult(result);
  });

routerProgram
  .command("name")
  .argument("<routerName>", "Router Skill name")
  .action(async (routerName: string) => {
    handleRouterSettingsResult(await getApp().saveSettings({ skillRouter: { name: routerName } }));
  });

routerProgram
  .command("budget")
  .argument("<tokens>", "Router description token budget")
  .option("--target <id>", "Set a target-specific budget")
  .action(async (tokens: string, options: { target?: string }) => {
    const budget = Number(tokens);
    if (!Number.isInteger(budget)) {
      emitFailure({
        command: "router budget",
        errors: [{ code: "INVALID_OPTION", message: "Router budget must be an integer." }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    const result = await getApp().saveSettings({
      skillRouter: options.target
        ? { targets: { [options.target]: { tokenBudget: budget } } }
        : { defaultTokenBudget: budget },
    });
    handleRouterSettingsResult(result);
  });

for (const mode of ["direct", "routed"] as const) {
  routerProgram
    .command(mode)
    .argument("<sourceId>/<leafId>", "Source and Skill id")
    .requiredOption("--target <id>", "Deployment target")
    .action(async (ref: string, options: { target: string }) => {
      const [sourceId, ...leafParts] = ref.split("/");
      const leafId = leafParts.join("/");
      if (!sourceId || !leafId) {
        emitFailure({
          command: `router ${mode}`,
          errors: [{ code: "INVALID_OPTION", message: "Use <sourceId>/<leafId>." }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }
      const result = await getApp().setDirectSkillMode({ sourceId, leafId, target: options.target, mode });
      if (!result.ok) {
        emitFailure({ command: `router ${mode}`, errors: result.errors });
        return;
      }
      console.log(`${ref} ${mode} on ${options.target}`);
      printTextWarnings(result.warnings);
    });
}

program
  .command("enable")
  .argument("<sourceIds...>", "Skills group ids to enable")
  .option("--targets <ids>", "Comma-separated target ids to enable")
  .option("--all-skills", "If a group has no selected skills, select all current skills before enabling targets")
  .option("--dry-run", "Preview planned changes without modifying state or projections")
  .option("--json", "Print structured JSON envelope")
  .action(async (
    sourceIds: string[],
    options: { targets?: string; allSkills?: boolean; dryRun?: boolean; json?: boolean },
  ) => {
    const targets = parseCsvOption(options.targets);
    if (options.dryRun) {
      const plan = await getApp().planSourceMutation({
        operation: "enable",
        sourceIds,
        ...(targets ? { targets } : {}),
        allSkills: Boolean(options.allSkills),
      });
      handleDryRunSourceMutation("enable", plan, Boolean(options.json));
      return;
    }
    const result = await getApp().enableSources(sourceIds, targets as never, {
      allSkills: Boolean(options.allSkills),
    });
    handleSourceTargetUpdate("enable", result, Boolean(options.json));
  });

program
  .command("disable")
  .argument("<sourceIds...>", "Skills group ids to disable")
  .option("--dry-run", "Preview planned changes without modifying state or projections")
  .option("--json", "Print structured JSON envelope")
  .action(async (sourceIds: string[], options: { dryRun?: boolean; json?: boolean }) => {
    if (options.dryRun) {
      const plan = await getApp().planSourceMutation({
        operation: "disable",
        sourceIds,
      });
      handleDryRunSourceMutation("disable", plan, Boolean(options.json));
      return;
    }
    const result = await getApp().disableSources(sourceIds);
    handleSourceTargetUpdate("disable", result, Boolean(options.json));
  });

program
  .command("only")
  .argument("<sourceIds...>", "Skills group ids to keep enabled")
  .option("--targets <ids>", "Comma-separated target ids to enable")
  .option("--all-skills", "If a group has no selected skills, select all current skills before enabling targets")
  .option("--dry-run", "Preview planned changes without modifying state or projections")
  .option("--json", "Print structured JSON envelope")
  .action(async (
    sourceIds: string[],
    options: { targets?: string; allSkills?: boolean; dryRun?: boolean; json?: boolean },
  ) => {
    const targets = parseCsvOption(options.targets);
    if (options.dryRun) {
      const plan = await getApp().planSourceMutation({
        operation: "only",
        sourceIds,
        ...(targets ? { targets } : {}),
        allSkills: Boolean(options.allSkills),
      });
      handleDryRunSourceMutation("only", plan, Boolean(options.json));
      return;
    }
    const result = await getApp().onlySources(sourceIds, targets as never, {
      allSkills: Boolean(options.allSkills),
    });
    handleSourceTargetUpdate("only", result, Boolean(options.json));
  });

program
  .command("find")
  .alias("search")
  .argument("<query>", "Search query")
  .option("--limit <n>", "Limit number of returned candidates")
  .option("--installed-only", "Only return candidates that are already installed")
  .option("--json", "Print structured JSON envelope")
  .action(async (
    query: string,
    options: { limit?: string; installedOnly?: boolean; json?: boolean },
  ) => {
    const limitParsed = parsePositiveIntOption(options.limit, "--limit");
    if (!limitParsed.ok) {
      emitFailure({
        command: "find",
        json: options.json,
        errors: [{ code: "INVALID_OPTION", message: limitParsed.message }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }

    if (options.json) {
      const result = await getApp().findSkills(query);
      if (!result.ok) {
        emitFailure({
          command: "find",
          json: true,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      let candidates = result.data.candidates.map((candidate) => ({
        ...candidate,
        nextCommand: buildFindCommand(candidate),
      }));
      if (options.installedOnly) {
        candidates = candidates.filter((candidate) => candidate.installed);
      }
      const limited = applyLimit(candidates, limitParsed.value);
      emitJsonSuccess({
        command: "find",
        data: {
          query,
          candidates: limited.items,
        },
        warnings: result.warnings,
        meta: {
          total: limited.total,
          truncated: limited.truncated,
        },
      });
      return;
    }

    const ttyFailure = checkInteractiveTty(
      "find",
      `Run 'skill-flow find ${JSON.stringify(query)} --json' in non-interactive mode.`,
    );
    if (ttyFailure) {
      emitFailure({
        command: "find",
        json: false,
        errors: [ttyFailure],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }

    const { runRenderedFindFlow } = await import("./tui-runners.js");
    await runRenderedFindFlow(getApp(), query);
  });

program.command("config").action(async () => {
  const ttyFailure = checkInteractiveTty(
    "config",
    "Use non-interactive commands such as 'skill-flow list --json', 'skill-flow inspect <id> --json', or 'skill-flow apply ...'.",
    "TTY_REQUIRED",
  );
  if (ttyFailure) {
    emitFailure({
      command: "config",
      json: false,
      errors: [ttyFailure],
      exitCode: CLI_EXIT_CODE.USAGE_ERROR,
    });
    return;
  }

  const { runRenderedConfigFlow } = await import("./tui-runners.js");
  await runRenderedConfigFlow(getApp());
});

program
  .command("repair-source")
  .argument("[sourceId]", "Optional skills group id")
  .option("--all", "Repair owned source checkouts for all registered skills groups")
  .option("--json", "Print structured JSON envelope")
  .action(async (sourceId: string | undefined, options: { all?: boolean; json?: boolean }) => {
    const ids = options.all || !sourceId ? undefined : [sourceId];
    const result = await getApp().repairSource(ids);
    if (!result.ok) {
      emitFailure({
        command: "repair-source",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "repair-source",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    for (const item of result.data.updated) {
      console.log(
        `${item.sourceId}  changed:${item.changed}  +${item.addedLeafIds.length}  -${item.removedLeafIds.length}  invalidated:${item.invalidatedLeafIds.length}`,
      );
    }
    printTextWarnings(result.warnings);
  });

program
  .command("repair-state")
  .argument("[sourceId]", "Optional skills group id")
  .option("--all", "Rebuild source-side state for all registered skills groups")
  .option("--yes", "Confirm destructive state rebuild in non-interactive mode")
  .option("--json", "Print structured JSON envelope")
  .action(async (
    sourceId: string | undefined,
    options: { all?: boolean; yes?: boolean; json?: boolean },
  ) => {
    if (
      !requireConfirmation({
        command: "repair-state",
        yes: options.yes,
        json: options.json,
        actionSummary: "rebuilding source-side state",
      })
    ) {
      return;
    }
    const ids = options.all || !sourceId ? undefined : [sourceId];
    const result = await getApp().repairState(ids);
    if (!result.ok) {
      emitFailure({
        command: "repair-state",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "repair-state",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(
      `repaired sources:${result.data.repairedSourceIds.length}  removed deployments:${result.data.removedDeploymentCount}`,
    );
    printTextWarnings(result.warnings);
  });

program
  .command("migrate-state")
  .requiredOption("--to <version>", "Target state schema version")
  .option("--dry-run", "Print planned migration actions without modifying state")
  .option("--state-root <path>", "Override the skill-flow state root for this command")
  .option("--no-backup", "Do not create a backup before migration")
  .option("--tolerate-orphans", "Drop legacy virtual sources that have no virtual group definition")
  .action(async (options: {
    to: string;
    dryRun?: boolean;
    stateRoot?: string;
    backup?: boolean;
    tolerateOrphans?: boolean;
  }) => {
    const runtime = options.stateRoot ? createAppForStateRoot(options.stateRoot) : getApp();
    process.exitCode = await runMigrateStateCli(runtime, {
      ...options,
      ...(options.tolerateOrphans !== undefined
        ? { tolerateOrphanSources: options.tolerateOrphans }
        : {}),
    });
  });

program
  .command("import-manifest")
  .argument("<file>", "Import manifest file")
  .option("--dry-run", "Validate and summarize without writing state")
  .option("--apply", "Apply the import manifest")
  .option("--continue-on-error", "Continue after per-source failures")
  .option("--skip-existing", "Skip sources already in state")
  .option("--skip-local-missing", "Skip missing local source paths")
  .option("--summary <path>", "Write JSON summary to a file")
  .action(async (
    file: string,
    options: {
      dryRun?: boolean;
      apply?: boolean;
      continueOnError?: boolean;
      skipExisting?: boolean;
      skipLocalMissing?: boolean;
      summary?: string;
    },
  ) => {
    let manifest;
    try {
      manifest = parseImportManifestText(await fs.readFile(file, "utf8"), file);
    } catch (error) {
      emitFailure({
        command: "import-manifest",
        errors: [{ code: "INVALID_MANIFEST", message: error instanceof Error ? error.message : String(error) }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    const result = await getApp().importManifest({
      ...manifest,
      dryRun: options.apply ? Boolean(options.dryRun) : true,
      apply: Boolean(options.apply),
      skipExisting: Boolean(options.skipExisting),
      continueOnError: Boolean(options.continueOnError),
      skipLocalMissing: Boolean(options.skipLocalMissing),
    });
    await handleImportManifestResult(result, options.summary);
  });

program
  .command("repair-targets")
  .argument("[sourceId]", "Optional skills group id")
  .option("--all", "Repair targets for all registered skills groups")
  .option("--json", "Print structured JSON envelope")
  .action(async (sourceId: string | undefined, options: { all?: boolean; json?: boolean }) => {
    const ids = options.all || !sourceId ? undefined : [sourceId];
    const result = await getApp().repairTargets(ids);
    if (!result.ok) {
      emitFailure({
        command: "repair-targets",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "repair-targets",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(formatActionSummary(result.data.actions));
    printTextWarnings(result.warnings);
  });

program
  .command("doctor")
  .option("--project <path>", "Inspect a project path without modifying it")
  .option("--readonly", "Inspect global state without pruning, reconciling, or writing audit logs")
  .option("--cache", "Preview cache sizes, eligible files, and legacy checkouts without changing state")
  .option("--confirm <digest>", "Clear eligible cache entries from this preview with --cache --yes", collectOption, [])
  .option("--only <metadata|work|results>", "Limit confirmed cache cleanup to one group", collectOption, [])
  .option("--yes", "Confirm cache cleanup with --cache --confirm <digest>")
  .option("--json", "Print structured JSON envelope")
  .action(async (options: DoctorOptions) => {
    if (options.cache || options.confirm.length || options.only.length || options.yes) {
      return runCacheDoctor(getApp(), options);
    }
    const result = await getApp().doctor({
      ...(options.project !== undefined ? { projectPath: options.project } : {}),
      ...(options.readonly ? { readonly: true } : {}),
    });
    if (!result.ok) {
      emitFailure({
        command: "doctor",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "doctor",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(result.data.status);
    if (result.data.scope === "project") {
      console.log(`Project: ${result.data.projectPath}`);
      console.log(`Baseline: ${result.data.baseline ?? "unavailable"}`);
      console.log(`Coverage: ${result.data.coverage?.complete ? "complete" : "incomplete"}`);
      for (const root of result.data.coverage?.roots ?? []) {
        console.log(`  ${root.status}: ${root.path} [${root.targets.join(", ")}]`);
      }
      console.log(`Managed Skills: ${result.data.managedSkillCount ?? 0}; External Skills: ${result.data.externalSkillCount ?? 0}`);
    }
    if (result.data.issues.length === 0) {
      console.log("No issues detected.");
      return;
    }
    for (const issue of result.data.issues) {
      console.log(formatDoctorIssue(issue));
    }
  });

program
  .command("project-scope-status")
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
        command: "project-scope-status",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "project-scope-status",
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

program
  .command("sync-project-scope")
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
        command: "sync-project-scope",
        json: options.json,
        errors: [{ code: "INVALID_OPTION", message: "Mode must be check, apply, or cleanup." }],
        exitCode: CLI_EXIT_CODE.USAGE_ERROR,
      });
      return;
    }
    if (effectiveMode === "cleanup") {
      if (
        !requireConfirmation({
          command: "sync-project-scope",
          yes: options.yes,
          json: options.json,
          actionSummary: `cleaning up project scope '${projectId}'`,
          dryRunHint: `skill-flow sync-project-scope ${projectId} --dry-run --json`,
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
        command: "sync-project-scope",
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
        command: "sync-project-scope",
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

for (const cmdName of ["uninstall", "remove"] as const) {
  program
    .command(cmdName)
    .argument("<sourceIds...>", cmdName === "uninstall" ? "Skills group ids to remove" : "Skills group ids to unregister")
    .option("--dry-run", "Preview planned removal without modifying state or projections")
    .option("--yes", "Confirm destructive removal in non-interactive mode")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceIds: string[],
      options: { dryRun?: boolean; yes?: boolean; json?: boolean },
    ) => {
      if (options.dryRun) {
        const plan = await getApp().planSourceMutation({
          operation: "uninstall",
          sourceIds,
        });
        handleDryRunSourceMutation(cmdName, plan, Boolean(options.json));
        return;
      }
      if (
        !requireConfirmation({
          command: cmdName,
          yes: options.yes,
          json: options.json,
          actionSummary: `removing ${sourceIds.length} skills group(s)`,
          dryRunHint: `skill-flow ${cmdName} ${sourceIds.join(" ")} --dry-run --json`,
        })
      ) {
        return;
      }
      const result = await getApp().uninstall(sourceIds);
      if (!result.ok) {
        emitFailure({
          command: cmdName,
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      if (options.json) {
        emitJsonSuccess({
          command: cmdName,
          data: result.data,
          warnings: [...result.warnings, ...result.data.warnings],
        });
        return;
      }
      const removed = result.data.removedRefs.map((source) => formatGroupRef(source));
      console.log(`Removed: ${removed.join(", ")}`);
      printTextWarnings(result.data.warnings);
    });
}

program
  .command("agent-effective-view")
  .argument("<agentId>", "Deployment target id")
  .option("--project <projectId>", "Use a project scope")
  .option("--source <sourceId>", "Limit the view to a source group", collectOption, [])
  .option("--json", "Print structured JSON envelope")
  .action(async (agentId: string, options: { project?: string; source?: string[]; json?: boolean }) => {
    const result = await getApp().getAgentEffectiveView({
      agentId,
      scope: options.project ? { kind: "project", projectId: options.project } : { kind: "global" },
      ...(options.source?.length ? { sourceIds: options.source } : {}),
    });
    if (!result.ok) {
      emitFailure({
        command: "agent-effective-view",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "agent-effective-view",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(`${result.data.label}: ${result.data.enabledGroupIds.length} group(s), ${result.data.skills.length} skill(s)`);
    console.log(`Tokens: ${result.data.incompleteTokenEstimate ? "unavailable" : result.data.estimatedTokenCount ?? 0}`);
    for (const skill of result.data.skills) console.log(`  ${skill.groupTitle} / ${skill.skillTitle}`);
  });

program
  .command("copy-agent-configuration")
  .argument("<fromAgentId>", "Source deployment target id")
  .argument("<toAgentId>", "Target deployment target id")
  .option("--project <projectId>", "Use a project scope")
  .option("--source <sourceId>", "Limit the copy to a source group", collectOption, [])
  .option("--replace", "Replace target agent bindings instead of filling empty groups")
  .option("--dry-run", "Preview planned copy changes without modifying state or projections")
  .option("--yes", "Confirm --replace overwrite in non-interactive mode")
  .option("--json", "Print structured JSON envelope")
  .action(async (
    fromAgentId: string,
    toAgentId: string,
    options: {
      project?: string;
      source?: string[];
      replace?: boolean;
      dryRun?: boolean;
      yes?: boolean;
      json?: boolean;
    },
  ) => {
    const scope = options.project
      ? ({ kind: "project", projectId: options.project } as const)
      : ({ kind: "global" } as const);
    const conflictPolicy = options.replace
      ? ("replace-target-agent" as const)
      : ("only-fill-empty" as const);

    if (options.dryRun) {
      const plan = await getApp().planCopyAgentConfiguration({
        fromAgentId,
        toAgentId,
        scope,
        conflictPolicy,
        ...(options.source?.length ? { sourceIds: options.source } : {}),
      });
      if (!plan.ok) {
        emitFailure({
          command: "copy-agent-configuration",
          json: options.json,
          errors: plan.errors,
          warnings: plan.warnings,
          meta: { dryRun: true },
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }
      if (options.json) {
        emitJsonSuccess({
          command: "copy-agent-configuration",
          data: plan.data,
          warnings: plan.warnings,
          meta: { dryRun: true },
        });
        return;
      }
      console.log(`Dry-run copy: changed:${plan.data.changedSourceIds.length} skipped:${plan.data.skippedSourceIds.length} conflicts:${plan.data.conflicts.length}`);
      return;
    }

    if (options.replace) {
      if (
        !requireConfirmation({
          command: "copy-agent-configuration",
          yes: options.yes,
          json: options.json,
          actionSummary: `replacing bindings on target '${toAgentId}'`,
          dryRunHint: `skill-flow copy-agent-configuration ${fromAgentId} ${toAgentId} --replace --dry-run --json`,
        })
      ) {
        return;
      }
    }

    const result = await getApp().copyAgentConfiguration({
      fromAgentId,
      toAgentId,
      scope,
      conflictPolicy,
      ...(options.source?.length ? { sourceIds: options.source } : {}),
    });
    if (!result.ok) {
      emitFailure({
        command: "copy-agent-configuration",
        json: options.json,
        errors: result.errors,
        warnings: result.warnings,
        exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      });
      return;
    }
    if (options.json) {
      emitJsonSuccess({
        command: "copy-agent-configuration",
        data: result.data,
        warnings: result.warnings,
      });
      return;
    }
    console.log(`Changed: ${result.data.changedSourceIds.length}; skipped: ${result.data.skippedSourceIds.length}; conflicts: ${result.data.conflicts.length}`);
  });

program
  .command("bridge")
  .description("Execute machine protocol requests for desktop/helper integrations")
  .option("--json", "Require JSON request/response envelope")
  .option("--request <json>", "Raw request JSON (falls back to stdin if omitted)")
  .action(async (options: { json?: boolean; request?: string }) => {
    process.exitCode = await runBridgeCommand(getApp(), options);
  });

if (isCliEntryPoint()) {
  await program.parseAsync(process.argv);
}

function isCliEntryPoint(): boolean {
  const entryPath = process.argv[1];
  if (!entryPath) return false;
  try {
    return realpathSync(entryPath) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
}

function handleRouterSettingsResult(result: Awaited<ReturnType<SkillFlowApp["saveSettings"]>>) {
  if (!result.ok) {
    emitFailure({ command: "router", errors: result.errors });
    return;
  }
  console.log(`Router: ${result.data.skillRouter.enabled ? "enabled" : "disabled"}  ${result.data.skillRouter.name}  budget:${result.data.skillRouter.defaultTokenBudget}`);
  printTextWarnings(result.warnings);
}

function handleDryRunSourceMutation(
  command: string,
  plan: Awaited<ReturnType<SkillFlowApp["planSourceMutation"]>>,
  json: boolean,
) {
  if (!plan.ok) {
    emitFailure({
      command,
      json,
      errors: plan.errors,
      warnings: plan.warnings,
      meta: { dryRun: true },
      exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
    });
    return;
  }
  if (json) {
    emitJsonSuccess({
      command,
      data: plan.data,
      warnings: plan.warnings,
      meta: { dryRun: true },
    });
    return;
  }
  console.log(
    `Dry-run ${command}: affected:${plan.data.affectedSourceIds.length} enabled:${plan.data.enabledSourceIds.length} disabled:${plan.data.disabledSourceIds.length} removed:${plan.data.removedSourceIds.length} projections:${plan.data.affectedProjectionCount}`,
  );
  printTextWarnings(plan.warnings);
}

function handleSourceTargetUpdate(
  command: string,
  result: Awaited<ReturnType<SkillFlowApp["onlySources"]>>,
  json: boolean,
) {
  if (!result.ok) {
    emitFailure({
      command,
      json,
      errors: result.errors,
      warnings: result.warnings,
      exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
    });
    return;
  }
  if (json) {
    emitJsonSuccess({
      command,
      data: result.data,
      warnings: result.warnings,
    });
    return;
  }
  if (result.data.backupPath) {
    console.log(`Backup: ${result.data.backupPath}`);
  }
  console.log(`Enabled: ${result.data.enabledSourceIds.length}`);
  console.log(`Disabled: ${result.data.disabledSourceIds.length}`);
  const summary = formatActionSummary(result.data.actions);
  if (summary) {
    console.log(summary);
  }
  printTextWarnings(result.warnings);
}

async function handleImportManifestResult(
  result: Awaited<ReturnType<SkillFlowApp["importManifest"]>>,
  summaryPath: string | undefined,
) {
  if (!result.ok) {
    emitFailure({ command: "import-manifest", errors: result.errors });
    return;
  }

  if (result.data.backupPath) {
    console.log(`Backup: ${result.data.backupPath}`);
  }
  console.log(`Imported: ${result.data.imported}`);
  console.log(`Enabled: ${result.data.enabled}`);
  console.log(`Inactive: ${result.data.inactive}`);
  console.log(`Skipped existing: ${result.data.skippedExisting}`);
  console.log(`Skipped local missing: ${result.data.skippedLocalMissing}`);
  console.log(`Failed: ${result.data.failed}`);
  if (summaryPath) {
    await fs.writeFile(summaryPath, `${JSON.stringify(result.data, null, 2)}\n`, "utf8");
  }
  printTextWarnings(result.warnings);
}

function createAppForStateRoot(stateRoot: string): SkillFlowApp {
  const previousStateRoot = process.env.SKILL_FLOW_STATE_ROOT;
  process.env.SKILL_FLOW_STATE_ROOT = stateRoot;
  const runtime = new SkillFlowApp();
  if (previousStateRoot === undefined) {
    delete process.env.SKILL_FLOW_STATE_ROOT;
  } else {
    process.env.SKILL_FLOW_STATE_ROOT = previousStateRoot;
  }
  return runtime;
}

function createProgressReportingAddApp(runtime: SkillFlowApp, progressToStderr: boolean): SkillFlowApp {
  const logProgress = progressToStderr
    ? (message: string) => console.error(message)
    : (message: string) => console.log(message);
  const progressApp = Object.create(runtime) as SkillFlowApp;
  progressApp.prepareAddSource = (locator, options) =>
    runtime.prepareAddSource(locator, {
      ...options,
      onProgress: logProgress,
    });
  progressApp.applyDraft = (sourceId, draft, scope) => {
    logProgress("Applying projections");
    return runtime.applyDraft(sourceId, draft, scope);
  };
  return progressApp;
}

function handleAddFlowResult(
  result: {
    status: "applied" | "cancelled" | "error";
    message: string;
    warnings?: string[];
  },
  options?: { rendered?: boolean; json?: boolean },
) {
  const filteredWarnings = filterAddWarnings(result.warnings ?? []);
  if (result.status === "applied") {
    if (options?.json) {
      emitJsonSuccess({
        command: "add",
        data: { status: "applied", message: result.message },
        warnings: filteredWarnings,
      });
      return;
    }
    if (!options?.rendered) {
      console.log(result.message);
    }
    printTextWarnings(filteredWarnings);
    return;
  }

  if (result.status === "cancelled") {
    if (options?.json) {
      emitJsonSuccess({
        command: "add",
        data: { status: "cancelled", message: result.message },
        warnings: filteredWarnings,
      });
      return;
    }
    console.log(result.message);
    return;
  }

  emitFailure({
    command: "add",
    json: options?.json,
    errors: [{ code: "ADD_FAILED", message: result.message }],
    warnings: filteredWarnings,
    exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
  });
}
