import { describe, expect, test } from "vitest";
import type { LeafRecord } from "@skill-flow/domain/types";
import { diffSourceInventories } from "../services/source-update-check-service.js";

function leaf(id: string, relativePath: string, contentHash: string, providerSkillId?: string): LeafRecord {
  return {
    id,
    sourceId: "source",
    relativePath,
    linkName: relativePath.split("/").at(-2) ?? relativePath,
    title: relativePath,
    description: "",
    absolutePath: `/tmp/${relativePath}`,
    skillFilePath: `/tmp/${relativePath}/SKILL.md`,
    contentHash,
    valid: true,
    ...(providerSkillId ? { selectors: { providerSkillId, aliases: [] } } : {}),
  };
}

describe("diffSourceInventories", () => {
  test("reports added, removed, moved, and content changes by stable identity", () => {
    const previous = [
      leaf("source:old", "old", "one", "old"),
      leaf("source:moved", "before", "two", "moved"),
      leaf("source:changed", "changed", "three", "changed"),
    ];
    const current = [
      leaf("source:moved-new", "after", "two", "moved"),
      leaf("source:changed", "changed", "four", "changed"),
      leaf("source:new", "new", "five", "new"),
    ];
    const result = diffSourceInventories("source", previous, current);
    expect(result.added.map((item) => item.leafId)).toEqual(["source:new"]);
    expect(result.removed.map((item) => item.leafId)).toEqual(["source:old"]);
    expect(result.changed.map((item) => item.kind)).toEqual(["moved", "changed"]);
  });
});
