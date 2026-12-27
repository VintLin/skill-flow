import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test, vi } from "vitest";
import type { Result } from "@skill-flow/domain/types";
import { StateStore } from "@skill-flow/storage/state-store";
import { SkillFlowApp } from "../runtime.js";
import { DeploymentReconciler } from "../deployment-reconciler.js";
import { skillDoc, useSkillFlowSandbox, writeRepoFiles, pathExists } from "./test-helpers.js";

function unwrap<T>(result: Result<T>): T {
  if (!result.ok) throw new Error(JSON.stringify(result.errors));
  return result.data;
}

describe.sequential("virtual groups", () => {
  const sandbox = useSkillFlowSandbox();
  const file = (name: string, text = name) => ({ [`skills/${name}/SKILL.md`]: skillDoc(name, text) });
  async function source(app: SkillFlowApp, id: string, names: string[]) {
    const root = path.join(sandbox.sandboxRoot, id);
    await writeRepoFiles(root, Object.assign({}, ...names.map(name => file(name, id + name))));
    unwrap(await app.addSource(root, { sourceIdOverride: id, localMode: "live", project: false }));
    return root;
  }
  const read = () => new StateStore(sandbox.stateRoot).readState();

  test("39 skills split into 2 + 37, preserving deployment and selection across edits and dissolution", async () => {
    const app = new SkillFlowApp();
    const names = Array.from({ length: 39 }, (_, i) => `demo-${i}`);
    const root = await source(app, "pack", names);
    const all = names.map(name => `pack:skills/${name}`);
    const selected = all.slice(0, 2);
    unwrap(await app.applyDraft("pack", { selectedLeafIds: all, enabledTargets: ["claude-code"] }));
    const before = await read();
    const { group } = unwrap(await app.upsertVirtualGroup({ displayName: "Small", leafRefs:
      selected.map(leafId => ({ sourceId: "pack", leafId })) }));
    expect((await read()).lockFile).toEqual(before.lockFile);
    expect((await read()).manifest.bindings).toEqual(before.manifest.bindings);
    const detail = unwrap(await app.inspectSource(group.id));
    expect(detail.virtualGroupSources?.[0]).toMatchObject({ sourceId: "pack", totalLeafCount: 39, assignedLeafCount: 2 });
    expect(detail.leafs[0]).toMatchObject({ sourceId: "pack", skillFilePath: path.join(await fs.realpath(root), "skills/demo-0/SKILL.md") });
    expect(detail.deployments).toHaveLength(2);
    const original = unwrap(await app.inspectSource("pack"));
    expect(original.leafs).toHaveLength(37);
    expect(original.movedOutGroups).toEqual([{ groupId: group.id, displayName: "Small", count: 2 }]);
    unwrap(await app.configure(group.id, { selectedLeafIds: selected, enabledTargets: ["codex"] }));
    const check = async () => {
      const active = (await read()).lockFile.projections.filter(p => p.status === "active");
      expect(active).toHaveLength(39);
      expect(active.filter(p => p.target === "codex").map(p => p.leafId).sort()).toEqual(selected);
      expect(new Set(active.map(p => p.targetPath)).size).toBe(39);
    };
    await check();
    unwrap(await app.applyDraft("pack", { selectedLeafIds: [], enabledTargets: ["claude-code"] }));
    expect(unwrap(await app.inspectSource(group.id)).deployments).toHaveLength(2);
    unwrap(await app.applyDraft("pack", { selectedLeafIds: all.slice(2), enabledTargets: ["claude-code"] }));
    await check();
    const dryRun = unwrap(await app.planSourceMutation({ operation: "disable", sourceIds: [group.id] }));
    expect(dryRun.affectedProjectionCount).toBe(2);
    unwrap(await app.disableSources([group.id]));
    expect(unwrap(await app.inspectSource("pack")).deployments).toHaveLength(37);
    unwrap(await app.enableSources([group.id], ["codex"]));
    await check();
    unwrap(await app.renameSource(group.id, "Renamed"));
    unwrap(await app.togglePinnedSource(group.id));
    expect(unwrap(await app.listWorkflows()).pinnedSourceIds).toContain(group.id);
    unwrap(await app.dissolveVirtualGroup(group.id));
    await check();
    expect(unwrap(await app.inspectSource("pack")).binding.targets.codex).toMatchObject({ selectionState: "partial" });
    expect(unwrap(await app.getAgentEffectiveView({ agentId: "codex", scope: { kind: "global" } })).skills).toHaveLength(2);
  });

  test("whole sources follow updates while explicit paths and null exceptions stay exclusive", async () => {
    const app = new SkillFlowApp();
    const root = await source(app, "pkg", ["one", "two", "three"]);
    const { group: a } = unwrap(await app.upsertVirtualGroup({ displayName: "Whole", wholeSourceIds: ["pkg"] }));
    expect(unwrap(await app.listVirtualGroupCatalog()).sources[0]?.isHiddenInHome).toBe(true);
    expect(unwrap(await app.inspectSource("pkg")).leafs).toEqual([]);
    await writeRepoFiles(root, file("four"));
    unwrap(await app.updateSource(a.id));
    expect(unwrap(await app.inspectSource(a.id)).leafs).toHaveLength(4);
    const one = { sourceId: "pkg", relativePath: "skills/one" };
    const { group: b } = unwrap(await app.upsertVirtualGroup({ displayName: "One", leafRefs: [one] }));
    unwrap(await app.assignToVirtualGroup({ groupId: b.id, sourceId: "pkg", relativePath: "skills/two" }));
    unwrap(await app.dissolveVirtualGroup(b.id));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/one"]).toBeNull();
    unwrap(await app.upsertVirtualGroup({ groupId: a.id, wholeSourceIds: ["pkg"], explicitOriginLeafRefs: [one] }));
    unwrap(await app.updateAll());
    expect(unwrap(await app.inspectSource("pkg")).leafs.map(leaf => leaf.relativePath)).toContain("skills/one");
    const summaries = unwrap(await app.listWorkflows()).summaries;
    const ids = summaries.flatMap(summary => summary.leafs.map(leaf => leaf.id));
    expect(ids.length).toBe(4);
    expect(new Set(ids).size).toBe(4);
    await fs.rm(path.join(root, "skills/four"), { recursive: true });
    unwrap(await app.updateSource(a.id));
    const updated = unwrap(await app.inspectSource(a.id));
    expect(updated.summary.virtualGroupMeta?.missingLeafRefs).toEqual([{ sourceId: "pkg", relativePath: "skills/four" }]);
    expect(updated.leafs.some(leaf => leaf.relativePath === "skills/four")).toBe(false);
    expect((await app.upsertVirtualGroup({ displayName: "nested", wholeSourceIds: [a.id] })).ok).toBe(false);
    // Folder-like empty virtual group creation succeeds, stays in catalog, and stays hidden on Home until populated
    const { group: emptyFolder } = unwrap(await app.upsertVirtualGroup({ displayName: "Untitled Group" }));
    expect(unwrap(await app.listVirtualGroupCatalog()).virtualGroups.some(item => item.id === emptyFolder.id)).toBe(true);
    expect(unwrap(await app.listWorkflows()).summaries.some(summary => summary.source.id === emptyFolder.id)).toBe(false);
    // Moving the sole skill out of another group into emptyFolder preserves that other group with 0 members in catalog
    const { group: solo } = unwrap(await app.upsertVirtualGroup({
      displayName: "Solo",
      leafRefs: [{ sourceId: "pkg", relativePath: "skills/two" }],
    }));
    unwrap(await app.upsertVirtualGroup({
      groupId: emptyFolder.id,
      displayName: "Untitled Group",
      leafRefs: [{ sourceId: "pkg", relativePath: "skills/two" }],
    }));
    expect(unwrap(await app.listVirtualGroupCatalog()).virtualGroups.some(item => item.id === solo.id)).toBe(true);
    expect(unwrap(await app.listWorkflows()).summaries.some(summary => summary.source.id === solo.id)).toBe(false);
    expect(unwrap(await app.listWorkflows()).summaries.some(summary => summary.source.id === emptyFolder.id)).toBe(true);
    unwrap(await app.dissolveVirtualGroup(emptyFolder.id));
    unwrap(await app.dissolveVirtualGroup(solo.id));
    expect((await app.uninstallSource("pkg")).warnings.map(w => w.code)).toContain("VIRTUAL_GROUP_EMPTY");
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg).toBeUndefined();
  });

  test("same-named leaves from different sources coexist, scoped project changes are isolated", async () => {
    const app = new SkillFlowApp();
    const first = await source(app, "left", ["same"]);
    await source(app, "right", ["same"]);
    const { group } = unwrap(await app.upsertVirtualGroup({ displayName: "Pair",
      leafRefs: ["left", "right"].map(sourceId => ({ sourceId, relativePath: "skills/same" })) }));
    const selectedLeafIds = ["left:skills/same", "right:skills/same"];
    unwrap(await app.applyDraft(group.id, { selectedLeafIds, enabledTargets: ["codex"] }));
    expect(new Set(unwrap(await app.inspectSource(group.id)).deployments.map(item => item.targetPath)).size).toBe(2);
    const projectPath = path.join(sandbox.sandboxRoot, "project");
    await fs.mkdir(projectPath);
    const { project } = unwrap(await app.upsertProject({ projectPath }));
    const scope = { kind: "project" as const, projectId: project.projectId };
    unwrap(await app.applyDraft(group.id, { selectedLeafIds, enabledTargets: ["claude-code"] }, scope));
    expect(unwrap(await app.inspectSource(group.id, scope)).deployments).toHaveLength(2);
    expect(unwrap(await app.inspectSource(group.id)).deployments.every(item => item.target === "codex")).toBe(true);
    await writeRepoFiles(first, file("new"));
    unwrap(await app.updateAll());
    expect(unwrap(await app.inspectSource("left")).leafs.map(leaf => leaf.linkName)).toEqual(["new"]);
  });

  test("mixed targets survive selection edits, configuration copy and Router planning", async () => {
    const app = new SkillFlowApp();
    await source(app, "pack", ["one", "two", "three"]);
    const ids = ["one", "two", "three"].map(name => `pack:skills/${name}`);
    const { group } = unwrap(await app.upsertVirtualGroup({ displayName: "Split", wholeSourceIds: ["pack"] }));
    unwrap(await app.applyDraft(group.id, { selectedLeafIds: ids, enabledTargets: ["codex"],
      enabledTargetsByLeafId: { [ids[1]!]: ["claude-code"], [ids[2]!]: [] } }));
    const initial = unwrap(await app.listWorkflows()).initialDrafts[group.id]!;
    expect(initial.enabledTargetsByLeafId?.[ids[2]!]).toEqual([]);
    unwrap(await app.applyDraft(group.id, { ...initial, selectedLeafIds: ids.slice(0, 2) }));
    const copied = unwrap(await app.copyAgentConfiguration({ fromAgentId: "codex", toAgentId: "cursor",
      sourceIds: [group.id], scope: { kind: "global" }, conflictPolicy: "replace-target-agent" }));
    expect(copied.changedSourceIds).toEqual([group.id]);
    expect(unwrap(await app.inspectSource(group.id)).binding.targets.cursor?.leafIds).toEqual([ids[0]]);
    unwrap(await app.saveSettings({ skillRouter: { enabled: true } }));
    const router = unwrap(await app.inspectRouter({ sourceId: group.id }));
    for (const [target, id] of [["codex", ids[0]], ["claude-code", ids[1]]]) {
      const summary = router.summaries.find(item => item.target === target)!;
      expect(summary.directCount + summary.routedCount).toBe(1);
      if (summary.routedCount) expect(router.projections.find(item => item.target === target)?.routedSkills.map(skill => skill.leafId)).toEqual([id]);
    }
  });

  test.each(["create", "merge"])("upgrades %s snapshots with live references and a verified fallback copy", async kind => {
    const app = new SkillFlowApp();
    await source(app, "alpha", ["one"]);
    await source(app, "beta", ["two"]);
    const options = { displayName: "Frozen", enabledTargets: ["codex"] };
    const skills = [{ sourceId: "alpha", leafId: "alpha:skills/one" }, { sourceId: "beta", leafId: "beta:skills/two" }];
    unwrap(await app.applyDraft("alpha", { selectedLeafIds: [skills[0]!.leafId], enabledTargets: ["claude-code"] }));
    const { group } = unwrap(kind === "create" ? await app.createCollection({ ...options, skills })
      : await app.mergeGroups({ ...options, sourceIds: ["alpha", "beta"] }));
    const root = (await read()).lockFile.sources[group.id]!.localPath;
    expect((await app.upsertVirtualGroup({ displayName: "Nested", wholeSourceIds: [group.id] })).ok).toBe(false);
    unwrap(await app.uninstallSource("beta"));
    const before = await read();
    const preview = unwrap(await app.previewLegacyCollectionUpgrade(group.id));
    expect(preview).toMatchObject({ collectionKind: kind, localCopyCount: 1, liveReferenceCount: 1 });
    expect(await read()).toEqual(before);
    const originalApply = DeploymentReconciler.prototype.apply;
    vi.spyOn(DeploymentReconciler.prototype, "apply").mockImplementationOnce(async function(input) {
      await originalApply.call(this, input);
      throw new Error("injected after deployment");
    });
    const failed = await app.upgradeLegacyCollection(group.id);
    expect(failed.errors[0]?.message).toContain("injected");
    expect(await read()).toEqual(before);
    for (const deployed of before.lockFile.projections.filter(item => item.status === "active")) {
      expect(await pathExists(path.join(deployed.targetPath, "SKILL.md"))).toBe(true);
    }
    const upgraded = unwrap(await app.upgradeLegacyCollection(group.id));
    expect(upgraded.recoveredSourceIds).toHaveLength(1);
    expect(await pathExists(root)).toBe(false);
    const detail = unwrap(await app.inspectSource(upgraded.group.id));
    expect(detail.binding.targets.codex?.leafIds).toHaveLength(2);
    expect(detail.binding.targets["claude-code"]?.leafIds ?? []).toHaveLength(kind === "create" ? 1 : 0);
    expect(detail.virtualGroupSources?.some(source => source.localMode === "copy")).toBe(true);
    for (const leaf of detail.leafs) expect(await fs.readFile(leaf.skillFilePath, "utf8")).toContain("description:");
    expect((await read()).collections.collections[group.id]).toBeUndefined();
  });

  test("re-checking an excluded whole-source leaf clears null exclusion and renaming preserves temporarily missing explicit leaves", async () => {
    const app = new SkillFlowApp();
    const root = await source(app, "pkg", ["one", "two", "three"]);
    const oneRef = { sourceId: "pkg", relativePath: "skills/one" };
    const { group: whole } = unwrap(await app.upsertVirtualGroup({
      displayName: "Whole",
      wholeSourceIds: ["pkg"],
      explicitOriginLeafRefs: [oneRef],
    }));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/one"]).toBeNull();
    expect(unwrap(await app.inspectSource(whole.id)).leafs.map(leaf => leaf.relativePath)).not.toContain("skills/one");

    // Re-check the excluded leaf via full upsert -> null exclusion must clear cleanly
    unwrap(await app.upsertVirtualGroup({
      groupId: whole.id,
      displayName: "Whole",
      wholeSourceIds: ["pkg"],
      leafRefs: [oneRef],
    }));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/one"]).toBeUndefined();
    expect(unwrap(await app.inspectSource(whole.id)).leafs.map(leaf => leaf.relativePath).sort()).toEqual([
      "skills/one", "skills/three", "skills/two",
    ]);

    // Explicit leaf group where one member temporarily disappears from disk
    const { group: explicit } = unwrap(await app.upsertVirtualGroup({
      displayName: "Explicit",
      leafRefs: [
        { sourceId: "pkg", relativePath: "skills/one" },
        { sourceId: "pkg", relativePath: "skills/two" },
      ],
    }));
    await fs.rm(path.join(root, "skills/two"), { recursive: true });
    unwrap(await app.updateSource("pkg"));
    expect(unwrap(await app.inspectSource(explicit.id)).summary.virtualGroupMeta?.missingLeafRefs).toEqual([
      { sourceId: "pkg", relativePath: "skills/two" },
    ]);

    // Edit/rename while passing the preserved missing leafRef -> ownership rule survives
    unwrap(await app.upsertVirtualGroup({
      groupId: explicit.id,
      displayName: "Explicit Renamed",
      wholeSourceIds: [],
      leafRefs: [
        { sourceId: "pkg", relativePath: "skills/one" },
        { sourceId: "pkg", relativePath: "skills/two" },
      ],
    }));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/two"]).toBe(explicit.id);

    // Restore the skill on disk and update -> automatically rejoins the virtual group
    await writeRepoFiles(root, file("two"));
    unwrap(await app.updateSource("pkg"));
    expect(unwrap(await app.inspectSource(explicit.id)).leafs.map(leaf => leaf.relativePath).sort()).toEqual([
      "skills/one", "skills/two",
    ]);
  });

  test("preserves explicit origin exclusions (null) for temporarily missing skills across unrelated edits", async () => {
    const app = new SkillFlowApp();
    const root = await source(app, "pkg", ["one", "two", "three"]);
    const { group } = unwrap(await app.upsertVirtualGroup({
      displayName: "Whole With Exclusion",
      wholeSourceIds: ["pkg"],
      explicitOriginLeafRefs: [{ sourceId: "pkg", relativePath: "skills/two" }],
    }));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/two"]).toBeNull();

    // Skill "two" temporarily disappears on disk and source updates
    await fs.rm(path.join(root, "skills", "two"), { recursive: true, force: true });
    unwrap(await app.updateSource("pkg"));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/two"]).toBeNull();

    // Unrelated membership edit on the whole-source group (UI only sees visible leaves one & three)
    unwrap(await app.upsertVirtualGroup({
      groupId: group.id,
      displayName: "Whole With Exclusion",
      wholeSourceIds: ["pkg"],
      leafRefs: [],
      explicitOriginLeafRefs: [{ sourceId: "pkg", relativePath: "skills/three" }],
    }));
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/two"]).toBeNull();
    expect((await read()).manifest.groupOwnershipBySourceId?.pkg?.leafOwners?.["skills/three"]).toBeNull();

    // When skill "two" returns, it must remain in its original source (null), not be sucked back into the group
    await writeRepoFiles(root, file("two"));
    unwrap(await app.updateSource("pkg"));
    expect(unwrap(await app.inspectSource(group.id)).leafs.map(leaf => leaf.relativePath)).toEqual(["skills/one"]);
    expect(unwrap(await app.inspectSource("pkg")).leafs.map(leaf => leaf.relativePath).sort()).toEqual([
      "skills/three", "skills/two",
    ]);
  });
});
