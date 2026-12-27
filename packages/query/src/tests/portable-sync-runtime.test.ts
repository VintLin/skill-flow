import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test, vi } from "vitest";
import { computePortableContentDigest } from "@skill-flow/domain";
import { StateStore } from "@skill-flow/storage/state-store";
import { SyncStateStore } from "@skill-flow/storage/sync-state-store";
import { DesktopWorkspaceStore } from "@skill-flow/storage/desktop-workspace-store";
import { parsePortableBundle, serializePortableBundle } from "@skill-flow/storage/portable-bundle-files";
import { SkillFlowApp } from "../runtime.js";
import { pathExists, skillDoc, useSkillFlowSandbox, writeRepoFiles } from "./test-helpers.js";

describe.sequential("portable sync runtime", () => {
  const sandbox = useSkillFlowSandbox();
  async function fixture(sourceIdOverride?: string) {
    const original = new SkillFlowApp();
    const dir = path.join(sandbox.sandboxRoot, "portable");
    await writeRepoFiles(dir, { "skills/alpha/SKILL.md": skillDoc("alpha", "A portable skill") });
    expect((await original.addSource(dir, { localMode: "live", project: false, ...(sourceIdOverride ? { sourceIdOverride } : {}) })).ok).toBe(true);
    const store = new StateStore(sandbox.stateRoot);
    const state = await store.readState();
    const id = state.manifest.sources[0]!.id;
    state.manifest.bindings[id] = {
      sourceId: id, enabledTargets: ["codex", "not-installed"], selectionMode: "selected", selectedLeafIds: [id + ":skills/alpha"],
    };
    state.preferences.pinnedSourceIds = [id];
    await store.writeState(state);
    await new DesktopWorkspaceStore(sandbox.stateRoot).updateNote("source:" + id, "local secret");
    const bundle = await original.exportPortableSyncBundle();
    expect(JSON.stringify(bundle.files)).not.toContain("local secret");
    const envelope = parsePortableBundle(bundle.files);
    const syncId = Object.keys(envelope.sources)[0]!;
    expect((await new SyncStateStore(sandbox.stateRoot).readReadonly())?.syncIdBySourceId[id]).toBe(syncId);
    const root = path.join(sandbox.sandboxRoot, "receiver");
    process.env.SKILL_FLOW_STATE_ROOT = root;
    return { app: new SkillFlowApp(), root, dir, bundle, envelope, syncId, original };
  }
  async function reconcileAndConfirm(app: SkillFlowApp, files: Record<string, string>) {
    const data = await app.reconcilePortableSyncBundle(files);
    await app.confirmPortableSyncCommit({ expectedDigest: data.mergedContentDigest, revision: data.revision });
    return data;
  }

  test("only matching persisted export and reconcile confirmations advance the baseline", async () => {
    const { app, root, original, bundle } = await fixture();
    const sender = new SyncStateStore(sandbox.stateRoot);
    expect((await sender.readReadonly())?.baseSnapshot).toBeUndefined();
    await original.confirmPortableSyncCommit({ expectedDigest: bundle.contentDigest, revision: bundle.revision });
    expect((await sender.readReadonly())?.baseSnapshot?.contentDigest).toBe(bundle.contentDigest);

    const data = await app.reconcilePortableSyncBundle(bundle.files);
    const receiver = new SyncStateStore(root);
    const pending = await receiver.readReadonly();
    expect(pending?.baseSnapshot).toBeUndefined();
    expect(pending?.lastSyncedAt).toBeUndefined();
    expect(pending?.pendingBaseSnapshot?.contentDigest).toBe(data.mergedContentDigest);
    const valid = { expectedDigest: data.mergedContentDigest, revision: data.revision };
    await expect(app.confirmPortableSyncCommit({ ...valid, expectedDigest: "stale" })).rejects.toThrow(/pending/);
    await expect(app.confirmPortableSyncCommit({ ...valid, revision: valid.revision + 1 })).rejects.toThrow(/pending/);
    expect(await receiver.readReadonly()).toEqual(pending);
    await new SkillFlowApp().confirmPortableSyncCommit(valid);
    const committed = await receiver.readReadonly();
    expect(committed?.pendingBaseSnapshot).toBeUndefined();
    expect(committed).toMatchObject({
      baseSnapshot: pending?.pendingBaseSnapshot, lastSyncedAt: expect.any(String),
      lastSyncedRevision: data.revision, lastSyncedContentDigest: data.mergedContentDigest,
    });
    await expect(app.confirmPortableSyncCommit(valid)).rejects.toThrow(/pending/);
  });

  test("enabling sync protects legacy checkouts before the first upload and after disabling sync", async () => {
    const app = new SkillFlowApp();
    const repo = path.join(sandbox.sandboxRoot, "legacy");
    await writeRepoFiles(repo, { "SKILL.md": skillDoc("legacy", "Preserve intent") });
    expect((await app.addSource(repo, { project: false })).ok).toBe(true);
    await app.setPortableSyncEnabled(true);
    const store = new StateStore(sandbox.stateRoot);
    const { manifest, lockFile } = await store.readState();
    expect(manifest.sources[0]?.syncId).toBeTruthy();
    await app.setPortableSyncEnabled(false);
    await fs.rm(lockFile.sources.legacy!.localPath, { recursive: true });
    expect((await app.bootstrapWorkspaceState()).ok).toBe(true);
    const after = await store.readState();
    expect(after.manifest.sources).toEqual(manifest.sources);
    expect(after.manifest.bindings).toEqual(manifest.bindings);
    expect(after.lockFile.sources.legacy?.availability).toBe("missing");
  });

  test("preview is read-only, missing live intent survives and reattaches, tombstones archive without deleting original", async () => {
    const { app, root, dir, bundle, syncId, original } = await fixture();
    const parked = dir + "-moved";
    await fs.rename(dir, parked);
    const preview = await app.reconcilePortableSyncBundle(bundle.files, { dryRun: true });
    expect(preview).toMatchObject({ plan: { sourcesToAdd: [{ action: "missing-live" }] } });
    expect(await pathExists(root)).toBe(false);
    const desktop = new DesktopWorkspaceStore(root);
    await desktop.updateNote("source:private", "untouched");
    const stateStore = new StateStore(root);
    const previous = await stateStore.readState();
    const applied = await reconcileAndConfirm(app, bundle.files);
    const sync = (await new SyncStateStore(root).readReadonly())!;
    const id = sync.sourceIdBySyncId[syncId]!;
    expect(sync.lastSyncedContentDigest).toBe(applied.mergedContentDigest);
    const missing = await stateStore.readState();
    expect(missing.manifest.migrationGeneration).toBe(previous.manifest.migrationGeneration);
    expect(missing.lockFile.sources[id]).toMatchObject({ availability: "missing", localMode: "live" });
    expect(missing.manifest.bindings[id]?.enabledTargets).toContain("not-installed");
    expect((await desktop.readReadonly())?.privateNotesByKey["source:private"]?.text).toBe("untouched");
    await fs.rename(parked, dir);
    await reconcileAndConfirm(app, applied.mergedFiles);
    const restored = await stateStore.readState();
    expect(restored.lockFile.sources[id]?.availability).toBe("available");
    expect(restored.manifest.bindings[id]?.enabledTargets).toContain("not-installed");
    expect(restored.lockFile.projections.some(p => p.target === "codex")).toBe(true);
    expect((await reconcileAndConfirm(app, applied.mergedFiles)).changed).toBe(false);
    await reconcileAndConfirm(original, applied.mergedFiles);
    const sourceId = (await new StateStore(sandbox.stateRoot).readState()).manifest.sources[0]!.id;
    expect((await original.uninstall([sourceId])).ok).toBe(true);
    const deleted = await original.exportPortableSyncBundle();
    await reconcileAndConfirm(app, deleted.files);
    expect((await stateStore.readState()).manifest.sources).toEqual([]);
    expect(await fs.readdir(path.join(root, "backups", "portable-sync"))).toHaveLength(1);
    expect(await pathExists(dir)).toBe(true);
  });
  test("moves groups, tags and overrides across different local IDs, redeploys and records dissolution", async () => {
    const { app, root, original, syncId } = await fixture("sender-only");
    const sender = new StateStore(sandbox.stateRoot);
    const state = await sender.readState();
    const id = state.manifest.sources[0]!.id;
    const leaf = state.lockFile.leafInventory[0]!;
    const now = new Date().toISOString();
    const group = { id: "vg_demo", displayName: "Demo", createdAt: now, updatedAt: now };
    state.manifest.virtualGroups = { vg_demo: group };
    state.manifest.groupOwnershipBySourceId = { [id]: { defaultGroupId: "vg_demo", leafOwners: { "skills/alpha": "vg_demo" } } };
    state.manifest.bindings[id]!.enabledTargetsByLeafId = { [leaf.id]: ["cursor"] };
    state.preferences.pinnedSourceIds = ["vg_demo", id];
    await sender.writeState(state);
    const tags = [{ title: "Team", accentRawValue: "blue" }];
    await new DesktopWorkspaceStore(sandbox.stateRoot).update(current => ({
      ...current, groupTags: { ...current.groupTags, tagsByGroupKey: { "source:vg_demo": tags } },
    }));
    const bundle = await original.exportPortableSyncBundle();
    const snapshot = parsePortableBundle(bundle.files);
    expect(snapshot.preferences.pinnedSyncIds).toEqual(["vg_demo", syncId]);
    expect(snapshot.preferences.groupTagsBySyncId.vg_demo).toEqual(tags);
    expect(snapshot.bindings[syncId]?.enabledTargetsByRelativePath).toEqual({ "skills/alpha": ["cursor"] });
    expect(JSON.stringify(bundle.files)).not.toContain("sender-only");
    // A retry before remote confirmation must not turn unchanged ownership into a newer edit.
    expect((await original.exportPortableSyncBundle()).contentDigest).toBe(bundle.contentDigest);
    await original.confirmPortableSyncCommit({ expectedDigest: bundle.contentDigest, revision: bundle.revision });
    const result = await reconcileAndConfirm(app, bundle.files);
    const receiver = new StateStore(root);
    const local = await receiver.readState();
    const localId = local.manifest.sources[0]!.id;
    const localLeaf = local.lockFile.leafInventory[0]!;
    expect(localId).not.toBe(id);
    expect(localLeaf.id).not.toBe(leaf.id);
    expect(local.manifest.virtualGroups).toEqual({ vg_demo: group });
    expect(local.manifest.groupOwnershipBySourceId?.[localId]).toEqual(state.manifest.groupOwnershipBySourceId[id]);
    expect(local.manifest.bindings[localId]?.enabledTargetsByLeafId).toEqual({ [localLeaf.id]: ["cursor"] });
    expect(local.lockFile.projections.map(p => p.target)).toEqual(["cursor"]);
    expect(local.preferences.pinnedSourceIds).toEqual(["vg_demo", localId]);
    const desktop = new DesktopWorkspaceStore(root);
    expect((await desktop.readReadonly())?.groupTags.tagsByGroupKey["source:vg_demo"]).toEqual(tags);
    expect((await reconcileAndConfirm(app, result.mergedFiles)).changed).toBe(false);

    const edited = await sender.readState();
    delete edited.manifest.virtualGroups;
    delete edited.manifest.groupOwnershipBySourceId;
    edited.manifest.bindings[id]!.enabledTargetsByLeafId = { [leaf.id]: [] };
    await sender.writeState(edited);
    const removed = await original.exportPortableSyncBundle();
    expect(parsePortableBundle(removed.files).deletedVirtualGroups.vg_demo?.entityKind).toBe("virtual-group");
    expect((await original.exportPortableSyncBundle()).contentDigest).toBe(removed.contentDigest);
    const pending = await app.reconcilePortableSyncBundle(removed.files);
    const sync = new SyncStateStore(root);
    expect((await sync.readReadonly())?.baseSnapshot).toMatchObject({ virtualGroups: { vg_demo: group } });
    const cleared = await receiver.readState();
    expect(cleared.manifest.virtualGroups).toBeUndefined();
    expect(cleared.manifest.groupOwnershipBySourceId?.[localId]?.defaultGroupId).toBeUndefined();
    expect(cleared.preferences.pinnedSourceIds).toEqual([localId]);
    expect((await desktop.readReadonly())?.groupTags.tagsByGroupKey["source:vg_demo"]).toBeUndefined();
    expect(cleared.lockFile.projections.filter(p => p.status === "active")).toEqual([]);
    await app.confirmPortableSyncCommit({ expectedDigest: pending.mergedContentDigest, revision: pending.revision });
    expect((await sync.readReadonly())?.baseSnapshot).toMatchObject({ virtualGroups: {}, deletedVirtualGroups: { vg_demo: {} } });
  });

  test("reconciles v1 baseline and remote into v2 without advancing the baseline before confirmation", async () => {
    const { app, root, bundle, envelope } = await fixture();
    const { virtualGroups, groupOwnershipBySyncId, deletedVirtualGroups, ...payload } = envelope;
    const legacy = { ...payload, schemaVersion: 1 as const };
    legacy.contentDigest = computePortableContentDigest(legacy);
    const files = { ...bundle.files };
    delete files["virtual-groups.json"];
    files["manifest-meta.json"] = JSON.stringify({ ...JSON.parse(files["manifest-meta.json"]!),
      schemaVersion: 1, contentDigest: legacy.contentDigest });
    await reconcileAndConfirm(app, bundle.files);
    const sync = new SyncStateStore(root);
    await sync.update(current => ({ ...current, baseSnapshot: legacy, lastSyncedContentDigest: legacy.contentDigest }));
    const result = await app.reconcilePortableSyncBundle(files);
    expect(JSON.parse(result.mergedFiles["manifest-meta.json"]!).schemaVersion).toBe(2);
    expect(parsePortableBundle(result.mergedFiles).contentDigest).toBe(result.mergedContentDigest);
    expect((await sync.readReadonly())?.baseSnapshot?.schemaVersion).toBe(1);
    await app.confirmPortableSyncCommit({ expectedDigest: result.mergedContentDigest, revision: result.revision });
    expect((await sync.readReadonly())?.baseSnapshot?.schemaVersion).toBe(2);
  });

  test("malformed bundles cannot initialize authority or change the baseline", async () => {
    const { app, root, bundle, syncId } = await fixture();
    for (const extra of [
      { "../evil": "{}" }, { "sources/../evil.json": "{}" },
      { "manifest-meta.json": '{"schemaVersion":2}' },
      { "manifest-meta.json": JSON.stringify({ ...JSON.parse(bundle.files["manifest-meta.json"]!), schemaVersion: 3 }) },
      { ["sources/" + syncId + ".json"]: JSON.stringify({ ...JSON.parse(bundle.files["sources/" + syncId + ".json"]!), privateNotesByKey: {} }) },
      { "preferences.json": JSON.stringify({ ...JSON.parse(bundle.files["preferences.json"]!), homeLayout: "listMatrix", unexpected: true }) },
    ]) await expect(app.reconcilePortableSyncBundle({ ...bundle.files, ...extra })).rejects.toThrow();
    expect(await pathExists(root)).toBe(false);
  });
  test("failed network access is nonfatal and local commit failure does not advance sync state", async () => {
    const { app, root, envelope, syncId } = await fixture();
    envelope.sources.git = { ...envelope.sources[syncId]!, kind: "git", syncId: "git", canonicalLocator: "https://github.com/example/private.git" };
    delete envelope.sources.git.localMode;
    envelope.contentDigest = computePortableContentDigest(envelope);
    const prepare = app.sourceCheckoutService.prepareSourceCheckout.bind(app.sourceCheckoutService);
    vi.spyOn(app.sourceCheckoutService, "prepareSourceCheckout").mockImplementation((locator, args) => {
      if (locator.startsWith("https:")) throw new Error("private repository");
      return prepare(locator, args);
    });
    const files = serializePortableBundle(envelope);
    const result = await app.reconcilePortableSyncBundle(files);
    expect(result.warnings.some(item => item.code === "SYNC_SOURCE_BLOCKED")).toBe(true);
    const state = await new StateStore(root).readState();
    expect(Object.values(state.lockFile.sources).map(lock => lock.availability).sort()).toEqual(["available", "blocked"]);
    const sync = new SyncStateStore(root);
    const previous = await sync.readReadonly();
    const write = vi.spyOn(StateStore.prototype, "writeState").mockRejectedValueOnce(new Error("disk full"));
    try {
      envelope.sources[syncId]!.displayName = "changed";
      envelope.contentDigest = computePortableContentDigest(envelope);
      await expect(app.reconcilePortableSyncBundle(serializePortableBundle(envelope))).rejects.toThrow("disk full");
      expect(await sync.readReadonly()).toEqual(previous);
    } finally { write.mockRestore(); }
  });
});
