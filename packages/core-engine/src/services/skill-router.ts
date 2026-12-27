import { resolveProjectedSkillNames } from "@skill-flow/integration/utils/naming";
import { resolveDesiredLeafIdsForTarget } from "./effective-binding-resolver.js";
import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type {
  LeafRecord,
  LockFile,
  ManifestFile,
  PreferencesFile,
  RouterProjectionRecord,
  Result,
  SkillRouterBudgetResult,
  SkillRouterSummary,
  Warning,
} from "@skill-flow/domain/types";
import {
  buildRouterBudgetResult,
  DEFAULT_SKILL_ROUTER_NAME,
  DEFAULT_SKILL_ROUTER_TOKEN_BUDGET,
  normalizeSkillRouterName,
  normalizeTokenBudget,
  summarizeSkillForRouter,
} from "@skill-flow/domain/skill-router";
import type { ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import {
  copyDirectory,
  createSymlink,
  ensureDir,
  isPathInside,
  pathExists,
  removePath,
} from "@skill-flow/integration/utils/fs";
import { ok, fail } from "@skill-flow/integration/utils/result";

export type SkillRouterPlan = {
  directLeafIdsByTarget: Map<string, Set<string>>;
  projections: RouterProjectionRecord[];
  warnings: Warning[];
  summaries: SkillRouterSummary[];
};

type RoutedEntry = ReturnType<typeof summarizeSkillForRouter> & { leaf: LeafRecord };

function unsupportedCapability(): NonNullable<ChannelAdapter["skillRouter"]> {
  return {
    mode: "unsupported",
    supportsHiddenDirectoryLinks: false,
    supportsCopyBundle: false,
    supportsReadAllowRules: false,
    sharedReadRoots: [],
  };
}

export class SkillRouterPlanner {
  async plan(input: {
    manifest: ManifestFile;
    lockFile: LockFile;
    preferences?: PreferencesFile;
    adapters: ChannelAdapter[];
  }): Promise<SkillRouterPlan> {
    const router = input.preferences?.skillRouter;
    if (!router?.enabled) {
      return {
        directLeafIdsByTarget: new Map(),
        projections: [],
        warnings: [],
        summaries: [],
      };
    }

    const leafById = new Map(input.lockFile.leafInventory.map((leaf) => [leaf.id, leaf]));
    const directLeafIdsByTarget = new Map<string, Set<string>>();
    const projections: RouterProjectionRecord[] = [];
    const warnings: Warning[] = [];
    const summaries: SkillRouterSummary[] = [];
    const name = normalizeSkillRouterName(router.name || DEFAULT_SKILL_ROUTER_NAME);
    const previousByTarget = new Map((input.lockFile.routerProjections ?? []).map((record) => [record.target, record]));

    for (const adapter of input.adapters) {
      const selected = this.selectedLeafsForTarget(input.manifest, input.lockFile, adapter.target, leafById);
      const direct = new Set<string>();
      for (const [leafId, leaf] of selected) {
        if (this.isDirect(input.manifest, leaf.sourceId, adapter.target, leafId)) {
          direct.add(leafId);
        }
      }
      const routed = [...selected.entries()].filter(([leafId]) => !direct.has(leafId));
      directLeafIdsByTarget.set(adapter.target, direct);
      const targetPolicy = router.targets[adapter.target];
      const enabled = targetPolicy?.enabled ?? true;
      const budget = normalizeTokenBudget(targetPolicy?.tokenBudget ?? router.defaultTokenBudget ?? DEFAULT_SKILL_ROUTER_TOKEN_BUDGET);
      const detection = await adapter.detect();
      const capability = adapter.skillRouter ?? unsupportedCapability();
      const reason = await this.resolveUnsafeReason(adapter, input.adapters, detection.rootPath);
      const unsupported = !enabled || capability.mode === "unsupported" || !detection.available || Boolean(reason);
      const entries: RoutedEntry[] = routed.map(([, leaf]) => ({
        ...summarizeSkillForRouter(leaf),
        leaf,
        leafId: leaf.id,
      }));
      const names = resolveProjectedSkillNames(entries.map(({ leaf, name }) => ({
        leafId: leaf.id, groupId: leaf.sourceId, skillName: name,
        groupName: input.manifest.sources.find(source => source.id === leaf.sourceId)?.displayName ?? leaf.sourceId,
        groupAuthor: undefined,
      })));
      for (const entry of entries) entry.name = names.get(entry.leafId) ?? entry.name;
      const budgetResult = buildRouterBudgetResult({
        entries,
        budget,
        directTexts: [...selected.entries()]
          .filter(([leafId]) => direct.has(leafId))
          .map(([, leaf]) => `${leaf.name ?? leaf.linkName}\n${leaf.description}`),
        unsupported,
      });
      const directCount = direct.size + (unsupported ? routed.length : 0);
      const routedCount = unsupported ? 0 : routed.length;
      const status = unsupported ? "direct" : "routed";
      const summary: SkillRouterSummary = {
        ...budgetResult,
        target: adapter.target,
        mode: status,
        routerName: name,
        directCount,
        routedCount,
        ...(reason ? { reasonCode: reason } : {}),
      };
      summaries.push(summary);

      if (unsupported) {
        for (const [leafId] of routed) direct.add(leafId);
        directLeafIdsByTarget.set(adapter.target, direct);
        if (router.enabled && (routed.length > 0 || direct.size > 0)) {
          warnings.push({
            code: reason ?? (capability.mode === "unsupported" ? "ROUTER_UNSUPPORTED" : "ROUTER_DISABLED_FOR_TARGET"),
            message: `${adapter.target} is using direct mode${reason ? ` (${reason})` : "."}`,
          });
        }
        continue;
      }

      if (routed.length === 0) continue;

      const previous = previousByTarget.get(adapter.target);
      const projection = await this.buildProjection({
        adapter,
        detectionRootPath: detection.rootPath,
        name,
        entries,
        budgetResult,
        ...(previous ? { previous } : {}),
      });
      if (projection.ok) {
        projections.push(projection.data);
      } else {
        warnings.push(...projection.warnings);
        for (const leafId of routed.map(([id]) => id)) direct.add(leafId);
        directLeafIdsByTarget.set(adapter.target, direct);
        summaries[summaries.length - 1] = {
          ...summary,
          mode: "direct",
          directCount: direct.size,
          routedCount: 0,
          status: "unsupported",
          reasonCode: projection.errors[0]?.code ?? "ROUTER_BLOCKED",
        };
      }
    }

    return { directLeafIdsByTarget, projections, warnings, summaries };
  }

  async apply(lockFile: LockFile, plan: SkillRouterPlan): Promise<{ warnings: Warning[] }> {
    const warnings = [...plan.warnings];
    const previous = lockFile.routerProjections ?? [];
    const desiredByTarget = new Map(plan.projections.map((record) => [record.target, record]));
    for (const old of previous) {
      const next = desiredByTarget.get(old.target);
      if (next && next.routerPath === old.routerPath && next.contentHash === old.contentHash) continue;
      warnings.push(...await this.removeProjection(old));
    }

    const applied: RouterProjectionRecord[] = [];
    for (const projection of plan.projections) {
      try {
        await this.writeProjection(projection);
        applied.push(projection);
      } catch (error) {
        warnings.push({
          code: "ROUTER_APPLY_FAILED",
          message: `Unable to apply Router for ${projection.target}: ${String(error)}`,
        });
      }
    }
    lockFile.routerProjections = applied;
    return { warnings };
  }

  private selectedLeafsForTarget(
    manifest: ManifestFile,
    lockFile: LockFile,
    target: string,
    leafById: ReadonlyMap<string, LeafRecord>,
  ): Map<string, LeafRecord> {
    const result = new Map<string, LeafRecord>();
    for (const source of manifest.sources) {
      if (source.ownership === "external") continue;
      const binding = manifest.bindings[source.id];
      const sourceLock = lockFile.sources[source.id];
      if (!sourceLock) continue;
      const leafIds = resolveDesiredLeafIdsForTarget(target, binding, sourceLock.leafIds);
      for (const leafId of leafIds) {
        const leaf = leafById.get(leafId);
        if (leaf?.valid && leaf.sourceId === source.id) result.set(leafId, leaf);
      }
    }
    return result;
  }

  private isDirect(manifest: ManifestFile, sourceId: string, target: string, leafId: string): boolean {
    return manifest.bindings[sourceId]?.directLeafIdsByTarget?.[target]?.includes(leafId) ?? false;
  }

  private async resolveUnsafeReason(
    adapter: ChannelAdapter,
    adapters: ChannelAdapter[],
    rootPath: string,
  ): Promise<string | undefined> {
    if ((adapter.skillRouter ?? unsupportedCapability()).mode === "unsupported") return "unsupported";
    const rootKey = await fs.realpath(rootPath).catch(() => path.resolve(rootPath));
    for (const reader of adapters) {
      if (reader.target === adapter.target) continue;
      const capability = reader.skillRouter ?? unsupportedCapability();
      if (capability.mode !== "unsupported") continue;
      const roots = capability.sharedReadRoots;
      for (const candidate of roots) {
        const candidateKey = await fs.realpath(candidate).catch(() => path.resolve(candidate));
        if (candidateKey === rootKey) return "shared-directory-unverified";
      }
    }
    return undefined;
  }

  private async buildProjection(input: {
    adapter: ChannelAdapter;
    detectionRootPath: string;
    name: string;
    entries: RoutedEntry[];
    budgetResult: SkillRouterBudgetResult;
    previous?: RouterProjectionRecord;
  }): Promise<Result<RouterProjectionRecord>> {
    const rootPath = path.resolve(input.detectionRootPath);
    const capability = input.adapter.skillRouter ?? unsupportedCapability();
    const routerPath = path.join(rootPath, input.name);
    const previous = input.previous;
    if (await pathExists(routerPath) && (!previous || path.resolve(previous.routerPath) !== routerPath)) {
      return fail({ code: "ROUTER_NAME_CONFLICT", message: `Router path is already owned by another file: ${routerPath}.` });
    }

    const included = new Set(input.budgetResult.includedLeafIds);
    const routedSkills: RouterProjectionRecord["routedSkills"] = input.entries.map((entry) => ({
      sourceId: entry.leaf.sourceId,
      leafId: entry.leaf.id,
      name: entry.name,
      summary: entry.summary,
      sourcePath: entry.leaf.absolutePath,
      projectedPath: path.join(routerPath, ".skills", entry.name),
      contentHash: entry.leaf.contentHash,
      strategy: input.adapter.strategy,
    }));
    const stubPaths: string[] = [];
    const commandPaths: string[] = [];
    for (const entry of input.entries) {
      const stubPath = input.adapter.target === "codex"
        ? path.join(rootPath, entry.name, "SKILL.md")
        : path.join(path.dirname(rootPath), "commands", `${entry.name}.md`);
      if (await pathExists(stubPath) && !previous?.stubPaths.includes(stubPath)) {
        return fail({ code: "ROUTER_STUB_CONFLICT", message: `Router stub path is already in use: ${stubPath}.` });
      }
      stubPaths.push(stubPath);
      if (input.adapter.target === "claude-code") commandPaths.push(stubPath);
      if (input.adapter.target === "codex") commandPaths.push(path.join(rootPath, entry.name, "openai.yaml"));
    }
    const rootKey = await fs.realpath(rootPath).catch(() => rootPath);
    const record: RouterProjectionRecord = {
      id: `${input.adapter.target}:${rootKey}:${input.name}`,
      target: input.adapter.target,
      physicalRootKey: `${rootKey}\0${input.adapter.strategy}\0${input.name}`,
      rootPath,
      routerName: input.name,
      routerPath,
      entryPath: path.join(routerPath, "SKILL.md"),
      contentHash: "",
      strategy: input.adapter.strategy,
      routedSkills,
      stubPaths,
      commandPaths,
      readRules: capability.supportsReadAllowRules
        ? [{ filePath: capability.settingsPath ?? path.join(path.dirname(rootPath), "settings.json"), rule: `Read(${routerPath}/**)`, ownedHash: "" }]
        : [],
      status: "active",
      updatedAt: new Date().toISOString(),
      budgetResult: input.budgetResult,
    };
    record.contentHash = crypto.createHash("sha256")
      .update(this.renderRouterEntryFromRecord(record))
      .digest("hex");
    record.readRules = record.readRules.map((rule) => ({ ...rule, ownedHash: record.contentHash }));
    return ok(record);
  }

  private renderRouterEntry(name: string, entries: RoutedEntry[], included: Set<string>, budget: SkillRouterBudgetResult): string {
    const lines = [
      "---",
      `name: ${name}`,
      "description: Route selected Skill descriptions to their full SKILL.md files.",
      "user-invocable: true",
      "---",
      "",
      "Use the skill path below when the task requires it.",
    ];
    for (const entry of entries) {
      const summary = included.has(entry.leaf.id) && !budget.omittedLeafNames?.includes(entry.name)
        ? entry.summary
        : "Open this Skill manually when needed.";
      lines.push(`- ${entry.name}: ${summary} (${entry.leaf.skillFilePath})`);
    }
    if (budget.omittedLeafCount > 0) lines.push(`- ${budget.omittedLeafCount} more Skill${budget.omittedLeafCount === 1 ? "" : "s"} omitted from the summary due to the token budget.`);
    return `${lines.join("\n")}\n`;
  }

  private async writeProjection(projection: RouterProjectionRecord): Promise<void> {
    await ensureDir(projection.routerPath);
    await fs.writeFile(projection.entryPath, this.renderRouterEntryFromRecord(projection), "utf8");
    for (const skill of projection.routedSkills) {
      if (!isPathInside(projection.routerPath, skill.projectedPath)) throw new Error("Router link escaped the managed root.");
      if (skill.strategy === "copy") await copyDirectory(skill.sourcePath, skill.projectedPath);
      else await createSymlink(skill.sourcePath, skill.projectedPath);
      const stubPath = projection.stubPaths.find((candidate) => candidate.endsWith(`/${skill.name}/SKILL.md`) || candidate.endsWith(`/${skill.name}.md`));
      if (!stubPath) continue;
      await ensureDir(path.dirname(stubPath));
      const body = projection.target === "codex"
        ? `---\nname: ${skill.name}\ndisable-model-invocation: true\n---\n\nRead ${path.relative(path.dirname(stubPath), skill.projectedPath)}/SKILL.md and follow it.\n`
        : `---\ndisable-model-invocation: true\n---\n\nRead ${path.relative(path.dirname(stubPath), skill.projectedPath)}/SKILL.md and follow it.\n`;
      await fs.writeFile(stubPath, body, "utf8");
      if (projection.target === "codex") {
        const openaiPath = projection.commandPaths.find((candidate) => candidate.endsWith(`/${skill.name}/openai.yaml`));
        if (openaiPath) {
          await fs.writeFile(openaiPath, [
            "interface:",
            `  display_name: ${skill.name}`,
            `  short_description: Open ${skill.name} through Skill Router`,
            `  default_prompt: Read ${path.relative(path.dirname(openaiPath), skill.projectedPath)}/SKILL.md and follow it.`,
            "",
          ].join("\n"), "utf8");
        }
      }
    }
    for (const rule of projection.readRules) {
      await this.updateReadRule(rule.filePath, rule.rule, true);
    }
  }

  private renderRouterEntryFromRecord(projection: RouterProjectionRecord): string {
    const lines = [
      "---",
      `name: ${projection.routerName}`,
      "description: Route selected Skill descriptions to their full SKILL.md files.",
      "user-invocable: true",
      "---",
      "",
      "Use the skill path below when the task requires it.",
    ];
    const included = new Set(projection.budgetResult.includedLeafIds);
    for (const skill of projection.routedSkills) {
      const summary = included.has(skill.leafId) && !projection.budgetResult.omittedLeafNames?.includes(skill.name)
        ? skill.summary ?? ""
        : "Open this Skill manually when needed.";
      lines.push(`- ${skill.name}: ${summary} (${path.join(".skills", skill.name, "SKILL.md")})`);
    }
    if (projection.budgetResult.omittedLeafCount > 0) lines.push(`- ${projection.budgetResult.omittedLeafCount} more Skill omitted from the summary due to the token budget.`);
    return `${lines.join("\n")}\n`;
  }

  private async removeProjection(projection: RouterProjectionRecord): Promise<Warning[]> {
    const warnings: Warning[] = [];
    if (await pathExists(projection.routerPath)) {
      const currentHash = await this.hashEntry(projection.entryPath);
      if (currentHash && currentHash !== projection.contentHash) {
        warnings.push({ code: "ROUTER_USER_MODIFIED", message: `Kept modified Router output at ${projection.routerPath}.` });
      } else {
        await removePath(projection.routerPath);
      }
    }
    for (const stubPath of new Set([...projection.stubPaths, ...projection.commandPaths])) {
      if (!(await pathExists(stubPath))) continue;
      const content = await fs.readFile(stubPath, "utf8").catch(() => "");
      const owned = stubPath.endsWith("openai.yaml")
        ? content.includes("short_description: Open ") && content.includes("through Skill Router")
        : content.includes("disable-model-invocation: true") && content.includes("Read ");
      if (owned) {
        await removePath(stubPath);
      } else {
        warnings.push({ code: "ROUTER_USER_MODIFIED", message: `Kept modified Router stub at ${stubPath}.` });
      }
    }
    for (const rule of projection.readRules) {
      await this.updateReadRule(rule.filePath, rule.rule, false).catch(() => undefined);
    }
    return warnings;
  }

  private async hashEntry(entryPath: string): Promise<string | undefined> {
    try {
      return crypto.createHash("sha256").update(await fs.readFile(entryPath)).digest("hex");
    } catch {
      return undefined;
    }
  }

  private async updateReadRule(filePath: string, rule: string, add: boolean): Promise<void> {
    const parsed: Record<string, unknown> = await fs.readFile(filePath, "utf8")
      .then((text) => JSON.parse(text) as Record<string, unknown>)
      .catch(() => ({} as Record<string, unknown>));
    const permissions = parsed.permissions && typeof parsed.permissions === "object" && !Array.isArray(parsed.permissions)
      ? parsed.permissions as Record<string, unknown>
      : {};
    const allow = Array.isArray(permissions.allow)
      ? permissions.allow.filter((item): item is string => typeof item === "string")
      : [];
    const nextAllow = add
      ? [...new Set([...allow, rule])]
      : allow.filter((item) => item !== rule);
    const next = {
      ...parsed,
      permissions: {
        ...permissions,
        allow: nextAllow,
      },
    };
    await ensureDir(path.dirname(filePath));
    await fs.writeFile(filePath, `${JSON.stringify(next, null, 2)}\n`, "utf8");
  }
}
