import { describe, expect, test } from "vitest";
import {
  buildRouterBudgetResult,
  estimateSkillTokens,
  normalizeSkillRouterName,
  normalizeTokenBudget,
} from "./skill-router.js";

describe("skill router token estimator", () => {
  test("normalizes BOM and line endings deterministically", () => {
    expect(estimateSkillTokens("\uFEFFabcd\r\n中文")).toBe(5);
    expect(estimateSkillTokens("abcd\n中文")).toBe(5);
  });

  test("counts Unicode scalar values so emoji are not split into UTF-16 units", () => {
    expect(estimateSkillTokens("😀")).toBe(2);
    expect(estimateSkillTokens("😀😀")).toBe(3);
  });

  test("keeps names when summaries overflow the budget", () => {
    const result = buildRouterBudgetResult({
      budget: 128,
      entries: [
        { leafId: "a", name: "alpha", summary: "A short summary.", path: "/skills/alpha/SKILL.md" },
        { leafId: "b", name: "beta", summary: "B short summary.", path: "/skills/beta/SKILL.md" },
      ],
    });
    expect(result.includedLeafIds).toEqual(["a", "b"]);
    expect(result.omittedLeafCount).toBe(0);
    expect(result.status).toBe("within-budget");
  });

  test("reports omitted entries without truncating their names", () => {
    const result = buildRouterBudgetResult({
      budget: 128,
      entries: [
        { leafId: "a", name: "alpha", summary: "x".repeat(800), path: "/skills/alpha/SKILL.md" },
        { leafId: "b", name: "beta", summary: "y".repeat(800), path: "/skills/beta/SKILL.md" },
      ],
    });
    expect(result.includedLeafIds).toEqual(["a", "b"]);
    expect(result.omittedLeafCount).toBe(2);
    expect(result.omittedLeafNames).toEqual(["alpha", "beta"]);
    expect(result.status).toBe("routed-overflow");
  });

  test("normalizes router names and token budgets", () => {
    expect(normalizeSkillRouterName(" My Router ")).toBe("skillflow-router");
    expect(normalizeSkillRouterName("my-router")).toBe("my-router");
    expect(normalizeTokenBudget(1)).toBe(128);
    expect(normalizeTokenBudget(100_000)).toBe(16_384);
  });
});
