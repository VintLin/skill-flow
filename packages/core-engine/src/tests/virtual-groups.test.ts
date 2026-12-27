import { expect, test } from "vitest";
import type { ManifestFile, SourceBinding } from "@skill-flow/domain/types";
import {
  applyScopedSelectionChange, applyScopedTargetChange, resolveDesiredLeafIdsForTarget, resolveLeafEnabledTargets,
} from "../services/effective-binding-resolver.js";
import { resolveLeafGroupOwner } from "../services/group-projection-service.js";

test("sparse binding changes preserve every other leaf and compact identical defaults", () => {
  const all = Array.from({ length: 39 }, (_, i) => String(i));
  const initial: SourceBinding = {
    sourceId: "pkg", selectionMode: "all", selectedLeafIds: [], enabledTargets: ["claude-code"],
  };
  const off = applyScopedTargetChange(initial, all, ["0", "1"], "claude-code", false);
  expect(off.enabledTargetsByLeafId).toEqual({ "0": [], "1": [] });
  const split = applyScopedTargetChange(off, all, ["0", "1"], "codex", true);
  expect(resolveDesiredLeafIdsForTarget("codex", split, all)).toEqual(new Set(["0", "1"]));
  expect(resolveDesiredLeafIdsForTarget("claude-code", split, all)).toEqual(new Set(all.slice(2)));
  const selected = applyScopedSelectionChange(split, all, ["0", "1"], []);
  expect(selected.selectedLeafIds).toEqual(all.slice(2));
  expect(resolveLeafEnabledTargets(selected, "0")).toEqual(["codex"]);
  expect(applyScopedSelectionChange(selected, all, ["0", "1"], all)).toEqual(split);
  expect(applyScopedTargetChange(off, all, ["0", "1"], "claude-code", true)).toEqual(initial);
  expect(initial.enabledTargetsByLeafId).toBeUndefined();
});

test("path overrides, explicit origin exceptions, and invalid group references have stable precedence", () => {
  const group = (id: string) => ({ id, displayName: id, createdAt: "t", updatedAt: "t" });
  const manifest: ManifestFile = {
    schemaVersion: 2, migrationGeneration: "mg_test", sources: [], bindings: {},
    virtualGroups: { vg_a: group("vg_a"), vg_b: group("vg_b") },
    groupOwnershipBySourceId: { pkg: { defaultGroupId: "vg_a", leafOwners: {
      "skills/x": "vg_b", "skills/y": null, "skills/z": "vg_missing",
    } } },
  };
  expect(resolveLeafGroupOwner("pkg", "./skills\\x/", manifest)).toBe("vg_b");
  expect(resolveLeafGroupOwner("pkg", "skills/y", manifest)).toBeNull();
  expect(resolveLeafGroupOwner("pkg", "skills/z", manifest)).toBe("vg_a");
  expect(resolveLeafGroupOwner("pkg", "skills/new", manifest)).toBe("vg_a");
  expect(resolveLeafGroupOwner("other", "skills/x", manifest)).toBeNull();
});
