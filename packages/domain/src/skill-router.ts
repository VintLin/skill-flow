import type {
  LeafRecord,
  SkillLeafId,
  SkillRouterBudgetResult,
} from "./types.js";

export const SKILL_ROUTER_TOKEN_ALGORITHM = "char-estimate-v1" as const;
export const DEFAULT_SKILL_ROUTER_NAME = "skillflow-router";
export const DEFAULT_SKILL_ROUTER_TOKEN_BUDGET = 2048;
export const MIN_SKILL_ROUTER_TOKEN_BUDGET = 128;
export const MAX_SKILL_ROUTER_TOKEN_BUDGET = 16_384;
export const ROUTER_FIXED_TOKEN_RESERVE = 64;

const MARKDOWN_PUNCTUATION = new Set(" \t\n\r.,;:!?-_/*#`~()[]{}<>|=+\"'\\".split(""));

export function normalizeSkillText(text: string): string {
  return text.replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n");
}

/** A deterministic approximation for comparisons and UI estimates. */
export function estimateSkillTokens(text: string): number {
  const normalized = normalizeSkillText(text);
  let asciiWeight = 0;
  let nonAsciiScalarCount = 0;
  let punctuationWeight = 0;

  for (const character of normalized) {
    const codePoint = character.codePointAt(0) ?? 0;
    if (codePoint > 0x7f) {
      nonAsciiScalarCount += 1;
    } else if (MARKDOWN_PUNCTUATION.has(character)) {
      punctuationWeight += 1;
    } else {
      asciiWeight += 1;
    }
  }

  return Math.max(
    1,
    Math.ceil(asciiWeight / 4 + nonAsciiScalarCount * 1.5 + punctuationWeight * 0.5),
  );
}

export type RouterBudgetEntry = {
  leafId: SkillLeafId;
  name: string;
  summary: string;
  path: string;
};

export function buildRouterBudgetResult(input: {
  entries: RouterBudgetEntry[];
  directTexts?: string[];
  budget: number;
  unsupported?: boolean;
}): SkillRouterBudgetResult {
  const budget = normalizeTokenBudget(input.budget);
  const available = Math.max(1, budget - ROUTER_FIXED_TOKEN_RESERVE);
  const includedLeafIds: SkillLeafId[] = [];
  const omittedLeafNames: string[] = [];
  let usedTokens = ROUTER_FIXED_TOKEN_RESERVE;

  for (const entry of input.entries) {
    const fullText = `${entry.name}\n${entry.summary}\n${entry.path}`;
    const fullCost = estimateSkillTokens(fullText);
    const nameCost = estimateSkillTokens(entry.name);
    if (usedTokens + fullCost <= budget) {
      includedLeafIds.push(entry.leafId);
      usedTokens += fullCost;
      continue;
    }
    if (usedTokens + nameCost <= budget) {
      includedLeafIds.push(entry.leafId);
      usedTokens += nameCost;
      omittedLeafNames.push(entry.name);
      continue;
    }
    omittedLeafNames.push(entry.name);
  }

  const directEstimatedTokens = (input.directTexts ?? []).reduce(
    (total, text) => total + estimateSkillTokens(text),
    0,
  );
  const omittedLeafCount = omittedLeafNames.length;
  return {
    budget,
    usedTokens,
    directEstimatedTokens,
    includedLeafIds,
    omittedLeafCount,
    omittedLeafNames,
    status: input.unsupported
      ? "unsupported"
      : omittedLeafCount > 0
        ? "routed-overflow"
        : directEstimatedTokens > budget
          ? "direct-over-budget"
          : "within-budget",
    algorithm: SKILL_ROUTER_TOKEN_ALGORITHM,
  };
}

export function summarizeSkillForRouter(leaf: Pick<LeafRecord, "name" | "linkName" | "description" | "skillFilePath">): RouterBudgetEntry {
  const name = leaf.name?.trim() || leaf.linkName;
  const summary = firstSentence(leaf.description);
  return {
    leafId: "" as SkillLeafId,
    name,
    summary,
    path: leaf.skillFilePath,
  };
}

export function normalizeSkillRouterName(name: unknown): string {
  if (typeof name !== "string") return DEFAULT_SKILL_ROUTER_NAME;
  const value = name.trim().toLowerCase();
  return /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value) && value.length <= 64
    ? value
    : DEFAULT_SKILL_ROUTER_NAME;
}

export function normalizeTokenBudget(value: unknown): number {
  const numeric = typeof value === "number" && Number.isFinite(value)
    ? Math.floor(value)
    : DEFAULT_SKILL_ROUTER_TOKEN_BUDGET;
  return Math.min(MAX_SKILL_ROUTER_TOKEN_BUDGET, Math.max(MIN_SKILL_ROUTER_TOKEN_BUDGET, numeric));
}

function firstSentence(value: string): string {
  const normalized = value.trim().replace(/\s+/g, " ");
  const match = normalized.match(/^(.+?[.!?。！？](?:\s|$)|.+$)/);
  return (match?.[1] ?? normalized).trim();
}
