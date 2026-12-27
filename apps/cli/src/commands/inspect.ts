import type { Command } from "commander";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";
import {
  applyLimit,
  INSPECT_SKILL_FIELDS,
  parseFieldsOption,
  parsePositiveIntOption,
  projectRecordFields,
} from "../views/agent-views.js";

export function registerInspectCommand(program: Command, getApp: () => SkillFlowApp): void {
  program
    .command("inspect")
    .description("Inspect a skills group, its skills, bindings, projections, and router status")
    .argument("<sourceId>", "Skills group id")
    .option("--project <projectId>", "Inspect bindings in a specific project scope")
    .option("--target <id>", "Filter deployments and router summary to one target")
    .option("--include-paths", "Include absolute filesystem paths in skill and deployment records")
    .option("--fields <list>", `Comma-separated skill fields (${INSPECT_SKILL_FIELDS.join(", ")})`)
    .option("--limit <n>", "Limit the number of returned skills")
    .option("--json", "Print structured JSON envelope")
    .action(async (
      sourceId: string,
      options: {
        project?: string;
        target?: string;
        includePaths?: boolean;
        fields?: string;
        limit?: string;
        json?: boolean;
      },
    ) => {
      const fieldsParsed = parseFieldsOption(options.fields, INSPECT_SKILL_FIELDS);
      if (!fieldsParsed.ok) {
        emitFailure({
          command: "inspect",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: fieldsParsed.message }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }
      const limitParsed = parsePositiveIntOption(options.limit, "--limit");
      if (!limitParsed.ok) {
        emitFailure({
          command: "inspect",
          json: options.json,
          errors: [{ code: "INVALID_OPTION", message: limitParsed.message }],
          exitCode: CLI_EXIT_CODE.USAGE_ERROR,
        });
        return;
      }

      const scope = options.project
        ? ({ kind: "project", projectId: options.project } as const)
        : ({ kind: "global" } as const);
      const result = await getApp().inspectSource(sourceId, scope);
      if (!result.ok) {
        emitFailure({
          command: "inspect",
          json: options.json,
          errors: result.errors,
          warnings: result.warnings,
          exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
        });
        return;
      }

      const selectedSet = new Set(result.data.binding.selectedLeafIds);
      const rawSkills = result.data.leafs.map((leaf) => {
        const base: Record<string, unknown> = {
          id: leaf.id,
          ...(result.data.virtualGroupSources ? { sourceId: leaf.sourceId, sourceTitle: leaf.sourceTitle } : {}),
          name: leaf.name,
          title: leaf.title,
          relativePath: leaf.relativePath,
          valid: leaf.valid,
          selected: result.data.summary.source.selectionMode === "all" || selectedSet.has(leaf.id),
        };
        if (options.includePaths || fieldsParsed.fields?.includes("description")) {
          base.description = leaf.description;
        }
        if (options.includePaths || fieldsParsed.fields?.includes("absolutePath")) {
          base.absolutePath = leaf.absolutePath;
        }
        if (options.includePaths || fieldsParsed.fields?.includes("skillFilePath")) {
          base.skillFilePath = leaf.skillFilePath;
        }
        if (options.includePaths || fieldsParsed.fields?.includes("contentHash")) {
          base.contentHash = leaf.contentHash;
        }
        return projectRecordFields(base, fieldsParsed.fields);
      });

      const limitedSkills = applyLimit(rawSkills, limitParsed.value);

      const deployments = result.data.deployments
        .filter((deployment) => !options.target || deployment.target === options.target)
        .map((deployment) => ({
          target: deployment.target,
          leafId: deployment.leafId,
          status: deployment.status,
          strategy: deployment.strategy,
          ...(options.includePaths
            ? { targetPath: deployment.targetPath, targetRootPath: deployment.targetRootPath }
            : {}),
        }));

      const routerSummary = result.data.routerSummary?.filter(
        (entry) => !options.target || entry.target === options.target,
      );

      const enabledTargets = Object.entries(result.data.binding.targets)
        .filter(([, binding]) => binding?.enabled)
        .map(([target]) => target);

      const view = {
        scope,
        source: {
          id: result.data.source.id,
          name: result.data.source.displayName,
          kind: result.data.source.kind,
          ownership: result.data.source.ownership ?? "managed",
          locator: result.data.source.locator,
          health: result.data.summary.health,
          ...(result.data.summary.lock?.updatedAt
            ? { updatedAt: result.data.summary.lock.updatedAt }
            : {}),
        },
        bindings: {
          selectedLeafIds: result.data.binding.selectedLeafIds,
          resolvedSelectedLeafCount: result.data.binding.resolvedSelectedLeafCount,
          enabledTargets,
          ...(Object.values(result.data.binding.targets).some(target => target?.selectionState) ? { targets: result.data.binding.targets } : {}),
        },
        ...(result.data.virtualGroupSources ? { virtualGroupSources: result.data.virtualGroupSources.map(
          ({ checkoutPath, ...source }) => options.includePaths ? { ...source, checkoutPath } : source,
        ) } : {}),
        ...(result.data.movedOutGroups ? { movedOutGroups: result.data.movedOutGroups } : {}),
        ...(result.data.summary.legacyFrozenCollection ? { legacyFrozenCollection: true } : {}),
        skills: limitedSkills.items,
        deployments,
        ...(routerSummary ? { routerSummary } : {}),
      };

      if (options.json) {
        emitJsonSuccess({
          command: "inspect",
          data: view,
          warnings: result.warnings,
          meta: {
            total: limitedSkills.total,
            truncated: limitedSkills.truncated,
          },
        });
        return;
      }

      console.log(
        `${view.source.name} [${view.source.id}]  ${view.source.kind}  ${view.source.health}  ${view.bindings.resolvedSelectedLeafCount}/${limitedSkills.total} skills`,
      );
      console.log(`Targets: ${enabledTargets.length > 0 ? enabledTargets.join(", ") : "(none)"}`);
      for (const skill of result.data.leafs.slice(0, limitParsed.value ?? result.data.leafs.length)) {
        const mark = selectedSet.has(skill.id) ? "*" : " ";
        console.log(`  [${mark}] ${skill.id}  (${skill.name})`);
      }
      if (limitedSkills.truncated) {
        console.log(`... ${limitedSkills.total - limitedSkills.items.length} more skill(s)`);
      }
      printTextWarnings(result.warnings);
    });
}
