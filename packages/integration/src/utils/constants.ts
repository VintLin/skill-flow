import os from "node:os";
import path from "node:path";
import type {
  CustomTargetDefinition,
  DeploymentStrategy,
  DeploymentTargetName,
  MergedTargetDefinition,
  TargetStrategyOverride,
} from "@skill-flow/domain/types";

export function getStateRoot(): string {
  return process.env.SKILL_FLOW_STATE_ROOT
    ? path.resolve(process.env.SKILL_FLOW_STATE_ROOT)
    : path.join(os.homedir(), ".skillflow");
}

export type TargetDefinition = {
  label: string;
  strategy: DeploymentStrategy;
  isStrategyMutable: boolean;
  copyWhy?: string;
  envVar: string;
  writerKey: string;
  writeRootCandidates: string[];
  detectionRootCandidates?: string[];
  compatReadRootCandidates: string[];
  // Reserved for future project-scope installs. Current runtime still writes via writeRootCandidates.
  documentedProjectPath?: string;
  // Mirrors the external README contract and may differ from today's runtime write root.
  documentedGlobalPath: string;
  iconAssetName?: string;
  documentedAgentIds?: string[];
};

export const TARGET_ORDER: DeploymentTargetName[] = [
  "claude-code",
  "codex",
  "zcode",
  "cursor",
  "grok-build",
  "pi",
  "workbuddy",
  "codebuddy",
  "trae",
  "trae-cn",
  "kimi-code",
  "opencode",
  "minimax-code",
  "hermes-agent",
  "openclaw",
  "github-copilot",
  "gemini-cli",
  "windsurf",
  "amp",
  "kiro",
  "roo-code",
  "cline",
  "deepseek-harness",
  "antigravity",
  "junie",
  "mistral-vibe",
  "openhands",
  "qoder",
  "qwen-code",
  "zencoder",
  "kilo-code",
  "goose",
];

const home = (...segments: string[]) => path.join(os.homedir(), ...segments);

function defineTarget(
  id: DeploymentTargetName,
  label: string,
  rootSegments: string[],
  iconAssetName: string,
  options: {
    strategy?: DeploymentStrategy;
    isStrategyMutable?: boolean;
    copyWhy?: string;
    writerKey?: string;
    compatReadRootCandidates?: string[];
    detectionRootCandidates?: string[];
    documentedProjectPath?: string;
    documentedAgentIds?: string[];
  } = {},
): TargetDefinition {
  const skillsDir = home(...rootSegments, "skills");
  const baseDir = home(...rootSegments);
  const documentedGlobalPath = `~/${rootSegments.join("/")}/skills/`;
  const defaultProjectPath = `${rootSegments[rootSegments.length - 1]}/skills/`;
  return {
    label,
    strategy: options.strategy ?? "symlink",
    isStrategyMutable: options.isStrategyMutable ?? options.strategy !== "copy",
    ...(options.copyWhy ? { copyWhy: options.copyWhy } : {}),
    envVar: `SKILL_FLOW_TARGET_${id.replace(/-/g, "_").toUpperCase()}`,
    writerKey: options.writerKey ?? `${id}-home`,
    writeRootCandidates: [skillsDir],
    detectionRootCandidates: options.detectionRootCandidates ?? [baseDir],
    compatReadRootCandidates: options.compatReadRootCandidates ?? [],
    documentedProjectPath: options.documentedProjectPath ?? defaultProjectPath,
    documentedGlobalPath,
    iconAssetName,
    ...(options.documentedAgentIds ? { documentedAgentIds: options.documentedAgentIds } : {}),
  };
}

export const TARGET_DEFINITIONS: Record<DeploymentTargetName, TargetDefinition> = {
  "claude-code": defineTarget("claude-code", "Claude Code", [".claude"], "claude-code.svg", { writerKey: "claude-home" }),
  codex: defineTarget("codex", "Codex", [".codex"], "codex.svg", {
    writerKey: "agents-skills",
    compatReadRootCandidates: [home(".agents", "skills"), home(".codex", ".agents", "skills"), path.join("/etc", "codex", "skills")],
    documentedProjectPath: ".agents/skills/",
  }),
  cursor: defineTarget("cursor", "Cursor", [".cursor"], "cursor.svg", {
    compatReadRootCandidates: [home(".agents", "skills"), home(".claude", "skills"), home(".codex", "skills")],
    documentedProjectPath: ".agents/skills/",
  }),
  "grok-build": defineTarget("grok-build", "Grok Build", [".grok"], "grok-build.svg", { writerKey: "grok-home", documentedAgentIds: ["grok"] }),
  "github-copilot": defineTarget("github-copilot", "GitHub Copilot", [".copilot"], "copilot.svg", {
    writerKey: "copilot-home",
    compatReadRootCandidates: [home(".claude", "skills"), home(".agents", "skills")],
    documentedProjectPath: ".agents/skills/",
  }),
  "gemini-cli": defineTarget("gemini-cli", "Gemini CLI", [".gemini"], "gemini.svg", {
    writerKey: "gemini-home",
    compatReadRootCandidates: [home(".agents", "skills")],
    documentedProjectPath: ".agents/skills/",
  }),
  opencode: defineTarget("opencode", "OpenCode", [".config", "opencode"], "opencode.svg", {
    compatReadRootCandidates: [home(".opencode", "skills"), home(".claude", "skills"), home(".agents", "skills")],
    documentedProjectPath: ".opencode/skills/",
  }),
  openclaw: defineTarget("openclaw", "OpenClaw", [".openclaw"], "openclaw.svg", {
    strategy: "copy",
    isStrategyMutable: false,
    copyWhy: "OpenClaw requires copied skill directories for runtime discovery.",
    documentedProjectPath: "skills/",
  }),
  "hermes-agent": defineTarget("hermes-agent", "Hermes Agent", [".hermes"], "hermesagent.svg", { writerKey: "hermes-home", documentedAgentIds: ["hermes"] }),
  "minimax-code": defineTarget("minimax-code", "MiniMax Code", [".minimax"], "minimax.svg", {
    writerKey: "minimax-home",
    documentedProjectPath: ".mavis/skills/",
    documentedAgentIds: ["minimax"],
  }),
  "kimi-code": defineTarget("kimi-code", "Kimi Code", [".kimi-code"], "kimi.svg", {
    writerKey: "kimi-home",
    compatReadRootCandidates: [home(".agents", "skills")],
  }),
  workbuddy: defineTarget("workbuddy", "WorkBuddy", [".workbuddy"], "codebuddy.svg"),
  codebuddy: defineTarget("codebuddy", "CodeBuddy", [".codebuddy"], "codebuddy.svg"),
  pi: defineTarget("pi", "Pi", [".pi", "agent"], "pi.svg", {
    compatReadRootCandidates: [home(".agents", "skills"), home(".claude", "skills"), home(".codex", "skills")],
    documentedProjectPath: ".pi/skills/",
  }),
  trae: defineTarget("trae", "Trae", [".trae"], "trae.svg"),
  "trae-cn": defineTarget("trae-cn", "Trae CN", [".trae-cn"], "trae.svg", { documentedProjectPath: ".trae/skills/" }),
  windsurf: defineTarget("windsurf", "Windsurf", [".codeium", "windsurf"], "windsurf.svg", {
    compatReadRootCandidates: [path.join("/Library", "Application Support", "Windsurf", "skills")],
    documentedProjectPath: ".windsurf/skills/",
  }),
  "roo-code": defineTarget("roo-code", "Roo Code", [".roo"], "roo.svg", { writerKey: "roo-home", documentedAgentIds: ["roo"] }),
  cline: defineTarget("cline", "Cline", [".cline"], "cline.svg", { compatReadRootCandidates: [home(".claude", "skills")] }),
  amp: defineTarget("amp", "Amp", [".config", "agents"], "amp.svg", {
    compatReadRootCandidates: [home(".config", "amp", "skills"), home(".claude", "skills")],
    documentedProjectPath: ".agents/skills/",
  }),
  kiro: defineTarget("kiro", "Kiro", [".kiro"], "kiro-cli.svg", { documentedAgentIds: ["kiro-cli"] }),
  zcode: defineTarget("zcode", "ZCode", [".zcode"], "zcode.svg"),
  "deepseek-harness": defineTarget("deepseek-harness", "DeepSeek Harness", [".dsh"], "deepseek.svg"),
  antigravity: defineTarget("antigravity", "Antigravity", [".gemini", "config"], "antigravity.svg", {
    detectionRootCandidates: [home(".gemini", "config"), home(".gemini", "antigravity")],
    documentedProjectPath: ".agents/skills/",
  }),
  junie: defineTarget("junie", "Junie", [".junie"], "junie.svg"),
  "mistral-vibe": defineTarget("mistral-vibe", "Mistral Vibe", [".vibe"], "mistral.svg"),
  openhands: defineTarget("openhands", "OpenHands", [".openhands"], "openhands.svg"),
  qoder: defineTarget("qoder", "Qoder", [".qoder"], "qoder.svg"),
  "qwen-code": defineTarget("qwen-code", "Qwen Code", [".qwen"], "qwen.svg"),
  zencoder: defineTarget("zencoder", "Zencoder", [".zencoder"], "zencoder.svg"),
  "kilo-code": defineTarget("kilo-code", "Kilo Code", [".kilocode"], "kilocode.svg"),
  goose: defineTarget("goose", "Goose", [".config", "goose"], "goose.svg", { documentedProjectPath: ".goose/skills/" }),
};

export function getBuiltInTargetDefinitions(
  targetStrategyOverrides: Partial<Record<string, TargetStrategyOverride>> = {},
): MergedTargetDefinition[] {
  return TARGET_ORDER.map((target) => {
    const definition = TARGET_DEFINITIONS[target];
    const override = targetStrategyOverrides[target];
    const strategy = definition.isStrategyMutable && override ? override.strategy : definition.strategy;
    const mergedDefinition: MergedTargetDefinition = {
      id: target,
      label: definition.label,
      strategy,
      strategyOrigin: definition.isStrategyMutable && override ? "user-override" : "builtin-default",
      isStrategyMutable: definition.isStrategyMutable,
      ...(definition.copyWhy ? { copyWhy: definition.copyWhy } : {}),
      kind: "builtin",
      isMutable: false,
      globalPath: definition.documentedGlobalPath,
    };

    if (definition.documentedProjectPath) {
      mergedDefinition.projectPathTemplate = definition.documentedProjectPath;
    }

    if (definition.iconAssetName) {
      mergedDefinition.iconAssetName = definition.iconAssetName;
    }

    return mergedDefinition;
  });
}

export function getMergedTargetDefinitions(
  customTargets: CustomTargetDefinition[] = [],
  agentDisplayOrder?: string[],
  targetStrategyOverrides: Partial<Record<string, TargetStrategyOverride>> = {},
): MergedTargetDefinition[] {
  const builtIns = getBuiltInTargetDefinitions(targetStrategyOverrides);
  const merged = [
    ...builtIns,
    ...customTargets.map<MergedTargetDefinition>((target) => {
      const mergedDefinition: MergedTargetDefinition = {
        id: target.id,
        label: target.name ?? target.id,
        strategy: target.strategy,
        strategyOrigin: "custom",
        isStrategyMutable: true,
        kind: "custom",
        isMutable: true,
        globalPath: target.globalPath,
      };

      if (target.projectPathTemplate.length > 0) {
        mergedDefinition.projectPathTemplate = target.projectPathTemplate;
      }

      return mergedDefinition;
    }),
  ];

  const indexById = new Map<string, MergedTargetDefinition>(
    merged.map((definition) => [definition.id, definition]),
  );

  if (!agentDisplayOrder || agentDisplayOrder.length === 0) {
    return [...indexById.values()];
  }

  const ordered: MergedTargetDefinition[] = [];
  const seen = new Set<string>();

  for (const targetId of agentDisplayOrder) {
    const definition = indexById.get(targetId);
    if (!definition || seen.has(targetId)) {
      continue;
    }
    seen.add(targetId);
    ordered.push(definition);
  }

  for (const definition of merged) {
    if (!seen.has(definition.id)) {
      seen.add(definition.id);
      ordered.push(definition);
    }
  }

  return ordered;
}

export function getMergedTargetDefinitionById(
  targetId: string,
  customTargets: CustomTargetDefinition[] = [],
): MergedTargetDefinition | undefined {
  return getMergedTargetDefinitions(customTargets).find((target) => target.id === targetId);
}

export const TARGET_LABELS: Record<DeploymentTargetName, string> = Object.fromEntries(
  TARGET_ORDER.map((target) => [target, TARGET_DEFINITIONS[target].label]),
) as Record<DeploymentTargetName, string>;

export const TARGET_PATH_CANDIDATES: Record<DeploymentTargetName, string[]> =
  Object.fromEntries(
    TARGET_ORDER.map((target) => [target, TARGET_DEFINITIONS[target].writeRootCandidates]),
  ) as Record<DeploymentTargetName, string[]>;

export const TARGET_COMPAT_READ_CANDIDATES: Record<DeploymentTargetName, string[]> =
  Object.fromEntries(
    TARGET_ORDER.map((target) => [
      target,
      TARGET_DEFINITIONS[target].compatReadRootCandidates,
    ]),
  ) as Record<DeploymentTargetName, string[]>;

export const TARGET_DOCUMENTED_PROJECT_PATHS: Record<DeploymentTargetName, string | undefined> =
  Object.fromEntries(
    TARGET_ORDER.map((target) => [target, TARGET_DEFINITIONS[target].documentedProjectPath]),
  ) as Record<DeploymentTargetName, string | undefined>;

export const TARGET_DOCUMENTED_GLOBAL_PATHS: Record<DeploymentTargetName, string> =
  Object.fromEntries(
    TARGET_ORDER.map((target) => [target, TARGET_DEFINITIONS[target].documentedGlobalPath]),
  ) as Record<DeploymentTargetName, string>;

export function resolveDocumentedProjectSkillPath(
  target: DeploymentTargetName,
  projectPath: string,
): string | null {
  const normalizedProjectPath = projectPath.trim();
  if (normalizedProjectPath.length === 0) {
    return null;
  }

  const documentedProjectPath = TARGET_DEFINITIONS[target].documentedProjectPath?.trim();
  if (!documentedProjectPath) {
    return null;
  }

  const resolvedPath = path.join(normalizedProjectPath, documentedProjectPath);
  return resolvedPath.endsWith(path.sep) ? resolvedPath.slice(0, -path.sep.length) : resolvedPath;
}

export const TARGET_ICON_ASSET_NAMES: Record<DeploymentTargetName, string | undefined> =
  Object.fromEntries(
    TARGET_ORDER.map((target) => [target, TARGET_DEFINITIONS[target].iconAssetName]),
  ) as Record<DeploymentTargetName, string | undefined>;

export function getExplicitTargetNames(): DeploymentTargetName[] {
  return TARGET_ORDER.filter((target) => {
    const value = process.env[TARGET_DEFINITIONS[target].envVar]?.trim();
    return Boolean(value);
  });
}

export function isExplicitTargetMode(): boolean {
  return getExplicitTargetNames().length > 0;
}

export function getTargetDetectionCandidates(target: DeploymentTargetName): string[] {
  const definition = TARGET_DEFINITIONS[target];
  const override = process.env[definition.envVar]?.trim();

  if (isExplicitTargetMode()) {
    return override ? [override] : [];
  }

  return override
    ? [override]
    : [
      ...new Set([
        ...definition.writeRootCandidates,
        ...(definition.detectionRootCandidates ?? []),
      ]),
    ];
}

export function getTargetWriteRootCandidates(target: DeploymentTargetName): string[] {
  const definition = TARGET_DEFINITIONS[target];
  const override = process.env[definition.envVar]?.trim();

  if (isExplicitTargetMode()) {
    return override ? [override] : [];
  }

  return override ? [override] : definition.writeRootCandidates;
}

export function getTargetScanRoots(target: DeploymentTargetName): string[] {
  const definition = TARGET_DEFINITIONS[target];
  const override = process.env[definition.envVar]?.trim();

  if (isExplicitTargetMode()) {
    return override ? [override] : [];
  }

  return [
    ...new Set([
      ...(override ? [override] : []),
      ...definition.writeRootCandidates,
      ...definition.compatReadRootCandidates,
    ]),
  ];
}
