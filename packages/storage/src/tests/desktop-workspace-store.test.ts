import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import {
  DesktopWorkspaceNoteConflictError,
  DesktopWorkspaceStore,
  PRIVATE_NOTE_ABSENT_REVISION,
  type DesktopWorkspaceFile,
  type DesktopWorkspaceLegacyCandidate,
} from "../desktop-workspace-store.js";

function tags(title: string) {
  return {
    schemaVersion: 3 as const,
    tagsByGroupKey: {
      "source:alpha": [{ title, accentRawValue: "blue", tagId: title.toLowerCase() }],
    },
    orderedTagKeys: [],
    orderingMode: "defaultCount" as const,
  };
}

function candidate(
  source: DesktopWorkspaceLegacyCandidate["source"],
  priority: number,
  overrides: Partial<DesktopWorkspaceLegacyCandidate> = {},
): DesktopWorkspaceLegacyCandidate {
  return {
    source,
    priority,
    agentDisplayPreferences: [{ targetId: "codex", isVisible: false, sortOrder: 0 }],
    groupTags: tags(source),
    ...overrides,
  };
}

describe("DesktopWorkspaceStore", () => {
  let stateRoot = "";

  beforeEach(async () => {
    stateRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-desktop-workspace-"));
  });

  afterEach(async () => {
    await fs.rm(stateRoot, { recursive: true, force: true });
  });

  test("creates an explicit empty file and one migration generation", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);

    const file = await store.ensureMigrated([]);

    expect(file).toEqual({
      schemaVersion: 2,
      migrationGeneration: file.migrationGeneration,
      agentDisplayVisibility: {},
      groupTags: {
        schemaVersion: 3,
        tagsByGroupKey: {},
        orderedTagKeys: [],
        orderingMode: "defaultCount",
      },
      privateNotesByKey: {},
      viewPreferences: {
        homeLayout: "cards",
        collapsedMatrixGroupIds: [],
        isHomeBulkSelectionMode: false,
      },
    });
    expect(file.migrationGeneration).toMatch(/^mg_/);
    expect(JSON.parse(await fs.readFile(store.filePath, "utf8"))).toEqual(file);
  });

  test("merges legacy candidates by priority and never lets empty data erase content", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    const production = candidate("production", 200, {
      agentDisplayPreferences: [{ targetId: "cursor", isVisible: true, sortOrder: 1 }],
      groupTags: {
        ...tags("production"),
        tagsByGroupKey: {
          "source:alpha": [{ title: "Production", accentRawValue: "blue", tagId: "production" }],
          "source:production": [{ title: "Only production", accentRawValue: "green", tagId: "prod-only" }],
        },
      },
    });
    const development = candidate("development", 100, {
      agentDisplayPreferences: [{ targetId: "codex", isVisible: true, sortOrder: 0 }],
      groupTags: {
        ...tags("development"),
        tagsByGroupKey: {
          "source:alpha": [{ title: "Development", accentRawValue: "orange", tagId: "dev" }],
          "source:development": [{ title: "Only development", accentRawValue: "purple", tagId: "dev-only" }],
        },
      },
    });
    const file = await store.ensureMigrated([production, development]);

    expect(file.agentDisplayVisibility).toEqual({ cursor: true, codex: true });
    expect(file.groupTags.tagsByGroupKey).toEqual({
      "source:alpha": [{ title: "Production", accentRawValue: "blue", tagId: "production" }],
      "source:production": [{ title: "Only production", accentRawValue: "green", tagId: "prod-only" }],
      "source:development": [{ title: "Only development", accentRawValue: "purple", tagId: "dev-only" }],
    });
  });

  test("does not rerun migration or overwrite a valid file", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    const first = await store.ensureMigrated([candidate("production", 200)]);
    const second = await store.ensureMigrated([candidate("production", 200, {
      agentDisplayPreferences: [{ targetId: "cursor", isVisible: false, sortOrder: 0 }],
    })]);

    expect(second).toEqual(first);
  });

  test("serializes read-modify-write updates under the desktop lock", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    await store.ensureMigrated([]);

    await Promise.all(
      ["codex", "cursor", "claude-code"].map((targetId) => store.update((current) => ({
        ...current,
        agentDisplayVisibility: {
          ...current.agentDisplayVisibility,
          [targetId]: false,
        },
      }))),
    );

    const result = await store.read();
    expect(result?.agentDisplayVisibility).toEqual({
      codex: false,
      cursor: false,
      "claude-code": false,
    });
  });

  test("backs up malformed desktop.json and refuses to replace it with empty state", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    await fs.writeFile(store.filePath, "{broken", "utf8");

    await expect(store.ensureMigrated([])).rejects.toMatchObject({
      code: "DESKTOP_WORKSPACE_INVALID",
    });

    const entries = await fs.readdir(stateRoot);
    const backup = entries.find((entry) => entry.startsWith("desktop.json.invalid-") && entry.endsWith(".bak"));
    expect(backup).toBeDefined();
    expect(await fs.readFile(path.join(stateRoot, backup ?? ""), "utf8")).toBe("{broken");
    await expect(fs.access(store.filePath)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("migrates schema 1 files and preserves notes through locked updates", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    await fs.writeFile(store.filePath, JSON.stringify({
      schemaVersion: 1,
      migrationGeneration: "mg_legacy",
      agentDisplayVisibility: { codex: true },
      groupTags: tags("legacy"),
    }), "utf8");

    const migrated = await store.read();
    expect(migrated?.schemaVersion).toBe(2);
    expect(migrated?.privateNotesByKey).toEqual({});

    await Promise.all([
      store.updateNote("source:alpha", "first"),
      store.updateNote("source:beta", "second"),
    ]);
    expect((await store.read())?.privateNotesByKey).toEqual(expect.objectContaining({
      "source:alpha": expect.objectContaining({ text: "first" }),
      "source:beta": expect.objectContaining({ text: "second" }),
    }));
    await store.updateNote("source:alpha", "   ");
    expect((await store.read())?.privateNotesByKey["source:alpha"]).toBeUndefined();
  });

  test("preserves unknown top-level fields while updating takeover memory", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    await store.ensureMigrated([]);
    await store.update((current) => ({
      ...current,
      futureSpec06: { viewPreferences: { mode: "list" } },
    } as typeof current & { futureSpec06: unknown }));

    await store.setExternalCandidateDisposition({
      candidateId: "candidate:test",
      realPath: "/tmp/test-skill",
      contentHash: "sha256:test",
      disposition: "ignored",
      updatedAt: "2026-12-07T00:00:00.000Z",
    });

    const raw = JSON.parse(await fs.readFile(store.filePath, "utf8")) as Record<string, unknown>;
    expect(raw.futureSpec06).toEqual({ viewPreferences: { mode: "list" } });
    expect(raw.externalCandidateDispositions).toMatchObject({ "candidate:test": { disposition: "ignored" } });
  });

  test("persists view preferences and preserves unknown top-level fields", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);
    await store.ensureMigrated([]);
    const current = JSON.parse(await fs.readFile(store.filePath, "utf8")) as Record<string, unknown>;
    current.parallelSpec07 = { retained: true };
    await fs.writeFile(store.filePath, JSON.stringify(current), "utf8");

    await store.updateViewPreferences({
      homeLayout: "listMatrix",
      lastAgentViewId: "codex",
      collapsedMatrixGroupIds: ["source:alpha"],
      isHomeBulkSelectionMode: true,
    });

    const persisted = JSON.parse(await fs.readFile(store.filePath, "utf8")) as Record<string, any>;
    expect(persisted.parallelSpec07).toEqual({ retained: true });
    expect(persisted.viewPreferences).toEqual({
      homeLayout: "listMatrix",
      lastAgentViewId: "codex",
      collapsedMatrixGroupIds: ["source:alpha"],
      isHomeBulkSelectionMode: true,
    });
  });

  test("readReadonly and readNoteReadonly never create stateRoot or lock files", async () => {
    const freshRoot = path.join(stateRoot, "uninitialized-child");
    const store = new DesktopWorkspaceStore(freshRoot);

    expect(await store.readReadonly()).toBeUndefined();
    const note = await store.readNoteReadonly("source:alpha");
    expect(note).toEqual({
      exists: false,
      text: null,
      updatedAt: null,
      revision: PRIVATE_NOTE_ABSENT_REVISION,
    });
    await expect(fs.stat(freshRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("compareAndSetNote enforces expectedRevision, idempotency, and clear semantics", async () => {
    const store = new DesktopWorkspaceStore(stateRoot);

    // Clear when absent is a zero-write no-op
    const emptyClear = await store.compareAndSetNote("source:alpha", null, {
      expectedRevision: PRIVATE_NOTE_ABSENT_REVISION,
    });
    expect(emptyClear.action).toBe("unchanged");
    expect(emptyClear.changed).toBe(false);
    await expect(fs.stat(store.filePath)).rejects.toMatchObject({ code: "ENOENT" });

    // Create with expectedRevision = absent
    const created = await store.compareAndSetNote("source:alpha", "  Line 1\r\nLine 2  ", {
      expectedRevision: PRIVATE_NOTE_ABSENT_REVISION,
      updatedAt: "2026-12-16T10:00:00.000Z",
    });
    expect(created.action).toBe("create");
    expect(created.changed).toBe(true);
    expect(created.next.exists).toBe(true);
    expect(created.next.text).toBe("Line 1\nLine 2");
    expect(created.next.updatedAt).toBe("2026-12-16T10:00:00.000Z");

    // Repeated identical set is idempotent and preserves updatedAt
    const repeated = await store.compareAndSetNote("source:alpha", "Line 1\nLine 2", {
      expectedRevision: created.next.revision,
      updatedAt: "2026-12-16T11:00:00.000Z",
    });
    expect(repeated.action).toBe("unchanged");
    expect(repeated.changed).toBe(false);
    expect(repeated.next.updatedAt).toBe("2026-12-16T10:00:00.000Z");
    expect(repeated.next.revision).toBe(created.next.revision);

    // Simulate concurrent edit (e.g., GUI update)
    await store.updateNote("source:alpha", "GUI edited", "2026-12-16T12:00:00.000Z");

    // Stale expectedRevision is rejected with NOTE_CONFLICT without overwriting GUI edit
    await expect(
      store.compareAndSetNote("source:alpha", "CLI overwrite attempt", {
        expectedRevision: created.next.revision,
      }),
    ).rejects.toBeInstanceOf(DesktopWorkspaceNoteConflictError);
    expect((await store.readNoteReadonly("source:alpha")).text).toBe("GUI edited");

    // Re-read latest revision and clear
    const latest = await store.readNoteReadonly("source:alpha");
    const cleared = await store.compareAndSetNote("source:alpha", null, {
      expectedRevision: latest.revision,
    });
    expect(cleared.action).toBe("clear");
    expect(cleared.changed).toBe(true);
    expect(cleared.next.exists).toBe(false);
    expect(cleared.next.revision).toBe(PRIVATE_NOTE_ABSENT_REVISION);
  });
});
