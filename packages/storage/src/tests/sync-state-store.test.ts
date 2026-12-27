import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import {
  PORTABLE_STATE_SCHEMA_VERSION,
  computePortableContentDigest,
  createEmptyPortablePreferences,
  type PortableStateEnvelopeV1,
} from "@skill-flow/domain";
import {
  SyncStateStore,
  SyncStateStoreError,
  readPortableBundle,
  resolveContainedBundleEntityPath,
  writePortableBundle,
} from "../sync-state-store.js";

function makeValidEnvelope(
  overrides: Partial<PortableStateEnvelopeV1> = {},
): PortableStateEnvelopeV1 {
  const sources = overrides.sources ?? {
    sync_alpha: {
      syncId: "sync_alpha",
      kind: "git",
      canonicalLocator: "https://github.com/acme/alpha",
      displayName: "Alpha Skills",
      enabled: true,
      originBranch: "main",
      updatedAt: "2026-12-26T10:00:00.000Z",
      updatedByDeviceId: "dev_mac_a",
    },
  };
  const bindings = overrides.bindings ?? {
    sync_alpha: {
      syncId: "sync_alpha",
      selectionMode: "selected",
      selectedRelativePaths: ["skills/one", "skills/two"],
      enabledTargets: ["claude-code", "codex"],
      fieldsUpdatedAt: {
        selectionMode: "2026-12-26T10:00:00.000Z",
        selectedRelativePaths: "2026-12-26T10:00:00.000Z",
        enabledTargets: "2026-12-26T10:00:00.000Z",
      },
      updatedByDeviceId: "dev_mac_a",
    },
  };
  const tombstones = overrides.tombstones ?? {};
  const preferences = overrides.preferences ?? createEmptyPortablePreferences({
    pinnedSyncIds: "2026-12-26T10:00:00.000Z",
  });

  const contentDigest = overrides.contentDigest ?? computePortableContentDigest({
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    sources,
    bindings,
    tombstones,
    preferences,
  });

  return {
    schemaVersion: PORTABLE_STATE_SCHEMA_VERSION,
    deviceId: overrides.deviceId ?? "dev_mac_a",
    revision: overrides.revision ?? 1,
    exportedAt: overrides.exportedAt ?? "2026-12-26T10:00:00.000Z",
    contentDigest,
    sources,
    bindings,
    tombstones,
    preferences,
  };
}

describe("SyncStateStore", () => {
  let stateRoot = "";

  beforeEach(async () => {
    stateRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-sync-state-"));
  });

  afterEach(async () => {
    await fs.rm(stateRoot, { recursive: true, force: true });
  });

  test("generates a stable random deviceId once and preserves it across restarts", async () => {
    const store1 = new SyncStateStore(stateRoot);
    expect(await store1.readReadonly()).toBeUndefined();

    const first = await store1.ensureInitialized({ enabled: true });
    expect(first.schemaVersion).toBe(1);
    expect(first.deviceId).toMatch(/^dev_/);
    expect(first.enabled).toBe(true);
    expect(first.lastSyncedRevision).toBe(0);

    // Re-open with a brand new store instance simulating app restart
    const store2 = new SyncStateStore(stateRoot);
    const second = await store2.ensureInitialized({ enabled: false, deviceId: "dev_should_not_replace" });
    expect(second).toEqual(first);
    expect(second.deviceId).toBe(first.deviceId);
  });

  test("preserves localPathOverridesBySyncId and syncId mappings across restarts and concurrent updates", async () => {
    const store = new SyncStateStore(stateRoot);
    const initialized = await store.ensureInitialized({ enabled: true });

    await Promise.all([
      store.setSourceMapping("src-local-1", "sync_local_1"),
      store.setSourceMapping("src-git-1", "sync_git_1"),
      store.setLocalPathOverride("sync_local_1", "/Users/bob/Work/my-skills"),
    ]);

    const restarted = new SyncStateStore(stateRoot);
    const loaded = await restarted.read();
    expect(loaded).toBeDefined();
    expect(loaded!.deviceId).toBe(initialized.deviceId);
    expect(loaded!.syncIdBySourceId).toEqual({
      "src-local-1": "sync_local_1",
      "src-git-1": "sync_git_1",
    });
    expect(loaded!.sourceIdBySyncId).toEqual({
      sync_local_1: "src-local-1",
      sync_git_1: "src-git-1",
    });
    expect(loaded!.localPathOverridesBySyncId).toEqual({
      sync_local_1: "/Users/bob/Work/my-skills",
    });

    // Updating a baseSnapshot preserves localPathOverridesBySyncId and mappings
    const snapshot = makeValidEnvelope();
    await restarted.update((current) => ({
      ...current,
      lastSyncedRevision: snapshot.revision,
      lastSyncedContentDigest: snapshot.contentDigest,
      lastSyncedAt: snapshot.exportedAt,
      baseSnapshot: snapshot,
    }));

    const afterSnapshot = await new SyncStateStore(stateRoot).readReadonly();
    expect(afterSnapshot?.localPathOverridesBySyncId).toEqual({
      sync_local_1: "/Users/bob/Work/my-skills",
    });
    expect(afterSnapshot?.baseSnapshot).toEqual(snapshot);

    // Verify no leftover temp or lock files remain
    const entries = await fs.readdir(stateRoot);
    expect(entries).toEqual(["sync-state.json"]);
  });

  test("strictly validates sync-state.json schema and rejects invalid/unsupported payloads", async () => {
    const store = new SyncStateStore(stateRoot);

    await fs.writeFile(store.filePath, "{not-valid-json", "utf8");
    await expect(store.read()).rejects.toMatchObject({
      name: "SyncStateStoreError",
      code: "SYNC_STATE_INVALID",
    });

    await fs.writeFile(
      store.filePath,
      JSON.stringify({
        schemaVersion: 99,
        deviceId: "dev_1",
        enabled: true,
        lastSyncedRevision: 0,
        syncIdBySourceId: {},
        sourceIdBySyncId: {},
        localPathOverridesBySyncId: {},
      }),
      "utf8",
    );
    await expect(store.read()).rejects.toMatchObject({
      name: "SyncStateStoreError",
      code: "SYNC_STATE_SCHEMA_UNSUPPORTED",
    });

    // Rejects path-traversal syncId in mappings
    await expect(
      store.setLocalPathOverride("../escape", "/tmp/evil"),
    ).rejects.toMatchObject({
      name: "SyncStateStoreError",
      code: "PORTABLE_BUNDLE_PATH_UNSAFE",
    });
  });

  test("writes and reads split-file portable bundle layout accurately and cleans up stale files", async () => {
    const bundleDir = path.join(stateRoot, "sync-v1");
    const envelope1 = makeValidEnvelope({
      sources: {
        sync_alpha: {
          syncId: "sync_alpha",
          kind: "git",
          canonicalLocator: "https://github.com/acme/alpha",
          displayName: "Alpha",
          enabled: true,
          updatedAt: "2026-12-26T10:00:00.000Z",
          updatedByDeviceId: "dev_mac_a",
        },
        sync_beta: {
          syncId: "sync_beta",
          kind: "local",
          localMode: "live",
          canonicalLocator: "~/Projects/beta-skills",
          displayName: "Beta",
          enabled: true,
          updatedAt: "2026-12-26T10:00:00.000Z",
          updatedByDeviceId: "dev_mac_a",
        },
      },
      bindings: {
        sync_alpha: {
          syncId: "sync_alpha",
          selectionMode: "all",
          selectedRelativePaths: [],
          enabledTargets: ["codex"],
          fieldsUpdatedAt: { selectionMode: "2026-12-26T10:00:00.000Z" },
          updatedByDeviceId: "dev_mac_a",
        },
        sync_beta: {
          syncId: "sync_beta",
          selectionMode: "selected",
          selectedRelativePaths: ["beta-skill"],
          enabledTargets: ["claude-code"],
          fieldsUpdatedAt: { selectedRelativePaths: "2026-12-26T10:00:00.000Z" },
          updatedByDeviceId: "dev_mac_a",
        },
      },
      tombstones: {
        sync_old: {
          syncId: "sync_old",
          entityKind: "source",
          version: 1,
          deletedAt: "2026-12-25T10:00:00.000Z",
          deletedByDeviceId: "dev_mac_a",
        },
      },
    });

    await writePortableBundle(bundleDir, envelope1);

    // Verify exact split-file layout on disk
    expect((await fs.readdir(bundleDir)).sort()).toEqual([
      "bindings",
      "manifest-meta.json",
      "preferences.json",
      "sources",
      "tombstones.json",
    ]);
    expect((await fs.readdir(path.join(bundleDir, "sources"))).sort()).toEqual([
      "sync_alpha.json",
      "sync_beta.json",
    ]);
    expect((await fs.readdir(path.join(bundleDir, "bindings"))).sort()).toEqual([
      "sync_alpha.json",
      "sync_beta.json",
    ]);

    // Hidden iCloud placeholder files in sources/ are safely ignored
    await fs.writeFile(path.join(bundleDir, "sources", ".sync_pending.json.icloud"), "placeholder", "utf8");

    const loaded1 = await readPortableBundle(bundleDir);
    expect(loaded1).toEqual(envelope1);

    // Overwriting with sync_beta removed cleans up stale sync_beta.json
    const envelope2 = makeValidEnvelope({
      revision: 2,
      tombstones: {
        sync_beta: {
          syncId: "sync_beta",
          entityKind: "source",
          version: 1,
          deletedAt: "2026-12-26T12:00:00.000Z",
          deletedByDeviceId: "dev_mac_a",
        },
      },
    });
    await writePortableBundle(bundleDir, envelope2);
    expect((await fs.readdir(path.join(bundleDir, "sources"))).filter((f) => !f.startsWith("."))).toEqual([
      "sync_alpha.json",
    ]);
    expect(await readPortableBundle(bundleDir)).toEqual(envelope2);
  });

  test("blocks path-traversal syncId and symlink escapes in portable bundle read/write", async () => {
    const bundleDir = path.join(stateRoot, "sync-v1-security");

    expect(() => resolveContainedBundleEntityPath(path.join(bundleDir, "sources"), "../evil")).toThrow(
      SyncStateStoreError,
    );
    expect(() => resolveContainedBundleEntityPath(path.join(bundleDir, "sources"), "a/b")).toThrow(
      SyncStateStoreError,
    );
    expect(() => resolveContainedBundleEntityPath(path.join(bundleDir, "sources"), "..")).toThrow(
      SyncStateStoreError,
    );

    const maliciousEnvelope = makeValidEnvelope();
    maliciousEnvelope.sources["../escape"] = {
      syncId: "../escape",
      kind: "git",
      canonicalLocator: "https://github.com/acme/evil",
      displayName: "Evil",
      enabled: true,
      updatedAt: "2026-12-26T10:00:00.000Z",
      updatedByDeviceId: "dev_evil",
    };

    await expect(writePortableBundle(bundleDir, maliciousEnvelope)).rejects.toMatchObject({
      name: "SyncStateStoreError",
      code: "PORTABLE_BUNDLE_PATH_UNSAFE",
    });

    // Write valid bundle, then inject a symlink in sources/ and verify readPortableBundle rejects it
    const valid = makeValidEnvelope();
    await writePortableBundle(bundleDir, valid);
    const outsideFile = path.join(stateRoot, "secret.json");
    await fs.writeFile(outsideFile, JSON.stringify(valid.sources.sync_alpha), "utf8");
    await fs.symlink(outsideFile, path.join(bundleDir, "sources", "sync_link.json"));

    await expect(readPortableBundle(bundleDir)).rejects.toMatchObject({
      name: "SyncStateStoreError",
      code: "PORTABLE_BUNDLE_PATH_UNSAFE",
    });
  });

  test("returns undefined when bundle directory has not been initialized yet", async () => {
    expect(await readPortableBundle(path.join(stateRoot, "non-existent"))).toBeUndefined();
  });
});
