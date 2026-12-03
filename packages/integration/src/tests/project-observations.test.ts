import fs from "node:fs/promises";
import { execFileSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { USAGE_AGENTS } from "@skill-flow/domain/types";
import {
  collectProjectObservations,
  collectProjectObservationScan,
  collectProjectObservationsFromCodexSessions,
  PROJECT_OBSERVATION_SOURCES,
} from "../project-observations.js";

describe("project observations", () => {
  test("exposes revisioned Agent session sources for cache invalidation", () => {
    expect(PROJECT_OBSERVATION_SOURCES.map((source) => source.sourceId)).toEqual(expect.arrayContaining([
      "claude-code",
      "codex",
      "cursor",
      "gemini-cli",
      "opencode",
      "pi-coding-agent",
      "qoder",
      "qwen-code",
      "devin",
    ]));
    expect(new Set(PROJECT_OBSERVATION_SOURCES.map((source) => source.sourceId)).size)
      .toBe(PROJECT_OBSERVATION_SOURCES.length);
    const sourceIds = new Set(PROJECT_OBSERVATION_SOURCES.map((source) => source.sourceId));
    expect(USAGE_AGENTS.filter((agent) => agent !== "unknown").every((agent) => sourceIds.has(agent))).toBe(true);
    expect(PROJECT_OBSERVATION_SOURCES.every((source) => source.parserRevision.length > 0)).toBe(true);
    expect(PROJECT_OBSERVATION_SOURCES.find((source) => source.sourceId === "codex")?.roots("/tmp")).toEqual([
      "/tmp/.codex/sessions",
      "/tmp/.codex/archived_sessions",
    ]);
  });

  test("discovers a project path for every generic Agent session source", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-all-agent-sources-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-all-agent-sources-cache-"));
    const projectPath = path.join(homeDir, "workspace", "shared-project");
    const genericSources = PROJECT_OBSERVATION_SOURCES.filter((source) => source.discovery === "generic");

    for (const source of genericSources) {
      const root = source.roots(homeDir)[0]!;
      if (/\.(?:db|sqlite|sqlite3|vscdb)$/i.test(root)) {
        await fs.mkdir(path.dirname(root), { recursive: true });
        const table = source.sqliteTables?.[0] ?? "session";
        const column = source.sqliteColumns?.[0] ?? "directory";
        execFileSync("sqlite3", [root, `CREATE TABLE IF NOT EXISTS "${table}" ("${column}" TEXT); INSERT INTO "${table}" ("${column}") VALUES ('${projectPath}');`]);
      } else {
        const isQwen = source.sourceId === "qwen-code";
        const fileRoot = isQwen ? path.join(root, "project-hash", "chats") : root;
        await fs.mkdir(fileRoot, { recursive: true });
        const fileName = source.sourceId === "grok" || source.sourceId === "grok-build"
          ? "chat_history.jsonl"
          : source.sourceId === "trae-cli"
            ? "session.json"
            : source.sourceId === "copilot-cli"
              ? "events.jsonl"
              : source.sourceId === "roo-code"
                ? "history_item.json"
                : source.sourceId === "cline"
                  ? "taskHistory.json"
                  : "session.jsonl";
        const record = source.sourceId === "qwen-code"
          ? { type: "user", cwd: projectPath, timestamp: "2026-08-23T00:00:00.000Z" }
          : source.sourceId === "copilot-cli"
            ? { type: "session.start", context: { cwd: projectPath } }
            : source.sourceId === "trae-cli"
              ? { metadata: { cwd: projectPath } }
              : source.sourceId === "qoder" || source.sourceId === "qoder-cn"
                ? { type: "workspace-directories", directories: [projectPath] }
                : source.sourceId === "grok" || source.sourceId === "grok-build"
                  ? { type: "session", cwd: projectPath }
                  : { type: "message", cwd: projectPath };
        await fs.writeFile(
          path.join(fileRoot, fileName),
          fileName.endsWith(".json") ? JSON.stringify(record) : `${JSON.stringify(record)}\n`,
        );
      }
    }

    const observations = await collectProjectObservations(homeDir, cacheRoot);

    for (const source of genericSources) {
      expect(observations).toEqual(expect.arrayContaining([
        expect.objectContaining({ tool: source.sourceId, projectPath }),
      ]));
    }
  });
  test("collectProjectObservations prefers codex repository_url and falls back to unique cwd project roots", () => {
    const observations = collectProjectObservationsFromCodexSessions([
      {
        session_meta: {
          payload: {
            cwd: "/Users/test/src/skill-flow",
            git: { repository_url: "https://github.com/acme/skill-flow" },
          },
        },
      },
      { session_meta: { payload: { cwd: "/tmp/fallback-project" } } },
    ]);

    expect(observations.map((observation) => observation.projectId)).toEqual([
      "acme/skill-flow",
      "/tmp/fallback-project",
    ]);
    expect(observations.map((observation) => observation.projectPath)).toEqual([
      "/Users/test/src/skill-flow",
      "/tmp/fallback-project",
    ]);
    expect(observations.map((observation) => observation.title)).toEqual([
      "skill-flow",
      "fallback-project",
    ]);
  });

  test("collectProjectObservations normalizes git suffix from codex repository_url", () => {
    const observations = collectProjectObservationsFromCodexSessions([
      {
        session_meta: {
          payload: { git: { repository_url: "git@github.com:acme/skill-flow.git" } },
        },
      },
    ]);

    expect(observations[0]?.projectId).toBe("acme/skill-flow");
  });

  test("keeps GitLab namespaces and hosts in repository identities", () => {
    const observations = collectProjectObservationsFromCodexSessions([
      {
        session_meta: {
          payload: {
            cwd: "/work/repo-a",
            git: { repository_url: "https://gitlab.com/org/team/repo-a.git" },
          },
        },
      },
      {
        session_meta: {
          payload: {
            cwd: "/work/repo-b",
            git: { repository_url: "https://github.com/org/repo-a.git" },
          },
        },
      },
    ]);

    expect(observations.map((observation) => observation.projectId)).toEqual([
      "gitlab.com/org/team/repo-a",
      "org/repo-a",
    ]);
  });

  test("collectProjectObservations keeps cwd fallback project ids unique per project root", () => {
    const observations = collectProjectObservationsFromCodexSessions([
      { session_meta: { payload: { cwd: "/work/client-a/app" } } },
      { session_meta: { payload: { cwd: "/work/client-b/app" } } },
    ]);

    expect(observations.map((observation) => observation.projectId)).toEqual([
      "/work/client-a/app",
      "/work/client-b/app",
    ]);
    expect(observations.map((observation) => observation.title)).toEqual(["app", "app"]);
  });

  test("collectProjectObservations preserves projectPath for claude, gemini, and opencode", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-observations-"));
    const claudeProjectPath = path.join(homeDir, "src", "claude-repo");
    const geminiProjectPath = path.join(homeDir, "src", "gemini-repo");
    const opencodeProjectPath = path.join(homeDir, "src", "opencode-repo");

    await fs.mkdir(path.join(homeDir, ".claude", "projects", "claude-repo"), { recursive: true });
    await fs.mkdir(path.join(homeDir, ".gemini", "history", "gemini-repo"), { recursive: true });
    await fs.mkdir(path.join(homeDir, ".opencode", "history", "workspace"), { recursive: true });

    await fs.writeFile(
      path.join(homeDir, ".claude", "projects", "claude-repo", "session.jsonl"),
      `${JSON.stringify({
        timestamp: "2026-03-30T00:00:00.000Z",
        cwd: claudeProjectPath,
      })}\n`,
    );
    await fs.writeFile(
      path.join(homeDir, ".gemini", "history", "gemini-repo", ".project_root"),
      `${geminiProjectPath}\n`,
    );
    await fs.writeFile(
      path.join(homeDir, ".opencode", "history", "workspace", ".project_root"),
      `${opencodeProjectPath}\n`,
    );

    const observations = await collectProjectObservations(homeDir);
    const byTool = new Map(observations.map((observation) => [observation.tool, observation]));

    expect(byTool.get("claude-code")?.projectPath).toBe(claudeProjectPath);
    expect(byTool.get("gemini-cli")?.projectPath).toBe(geminiProjectPath);
    expect(byTool.get("opencode")?.projectPath).toBe(opencodeProjectPath);
  });

  test("collectProjectObservations scans live Codex sessions and Gemini chat directories", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-current-session-observations-"));
    const codexPath = path.join(homeDir, "src", "codex-repo");
    const geminiPath = path.join(homeDir, "src", "gemini-repo");

    await fs.mkdir(path.join(homeDir, ".codex", "sessions", "2026", "08"), { recursive: true });
    await fs.mkdir(path.join(homeDir, ".gemini", "tmp", "project-hash", "chats"), { recursive: true });
    await fs.writeFile(
      path.join(homeDir, ".codex", "sessions", "2026", "08", "live.jsonl"),
      `${JSON.stringify({ type: "session_meta", payload: { cwd: codexPath } })}\n`,
    );
    await fs.writeFile(
      path.join(homeDir, ".gemini", "tmp", "project-hash", "chats", "session-1.jsonl"),
      `${JSON.stringify({ directories: [geminiPath], timestamp: "2026-08-23T00:00:00.000Z" })}\n`,
    );

    const observations = await collectProjectObservations(homeDir);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "codex", projectPath: codexPath, projectId: codexPath }),
      expect.objectContaining({ tool: "gemini-cli", projectPath: geminiPath, projectId: geminiPath }),
    ]));
  });

  test("Claude project identity uses the session-start cwd", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-claude-start-cwd-"));
    await fs.mkdir(path.join(homeDir, ".claude", "projects", "session"), { recursive: true });
    await fs.writeFile(
      path.join(homeDir, ".claude", "projects", "session", "session.jsonl"),
      [
        JSON.stringify({ timestamp: "2026-08-23T00:00:00.000Z", cwd: "/work/start-project" }),
        JSON.stringify({ timestamp: "2026-08-23T00:01:00.000Z", cwd: "/work/entered-later" }),
      ].join("\n"),
    );

    const observation = (await collectProjectObservations(homeDir))
      .find((item) => item.tool === "claude-code");

    expect(observation?.projectPath).toBe("/work/start-project");
  });

  test("project identity normalizes Windows paths on every host", () => {
    const observations = collectProjectObservationsFromCodexSessions([
      { session_meta: { payload: { cwd: "C:\\\\work\\\\skill-flow\\\\" } } },
    ]);

    expect(observations[0]?.projectId).toBe("C:\\work\\skill-flow");
    expect(observations[0]?.title).toBe("skill-flow");
  });

  test("prunes cached observations when source files disappear after a complete scan", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-cache-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-cache-state-"));
    const projectPath = path.join(homeDir, "src", "cached-project");
    const sessionPath = path.join(homeDir, ".codex", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    await fs.writeFile(sessionPath, `${JSON.stringify({ type: "session_meta", payload: { cwd: projectPath } })}\n`);

    const first = await collectProjectObservations(homeDir, cacheRoot);
    await fs.rm(sessionPath);
    const second = await collectProjectObservations(homeDir, cacheRoot);

    expect(first).toEqual(expect.arrayContaining([expect.objectContaining({ projectPath })]));
    expect(second).toEqual([]);
    await expect(fs.stat(path.join(cacheRoot, "project-observations-v1.json"))).resolves.toBeTruthy();
  });

  test("scans only appended JSONL bytes after a cached file offset", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-incremental-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-incremental-cache-"));
    const sessionPath = path.join(homeDir, ".pi", "agent", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    const firstRecord = JSON.stringify({ type: "session", cwd: "/work/project-a", timestamp: "2026-09-03T00:00:00.000Z" });
    await fs.writeFile(sessionPath, `${firstRecord}\n`);

    const first = await collectProjectObservationScan(homeDir, cacheRoot);
    const cachePath = path.join(cacheRoot, "project-observations-v1.json");
    const firstCache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { files: Record<string, { offset: number; observations: unknown[] }> }>;
    };
    const firstFile = firstCache.sources.pi?.files[sessionPath];
    expect(firstFile?.offset).toBe(Buffer.byteLength(`${firstRecord}\n`));
    expect(first.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a" }),
    ]));

    const secondRecord = JSON.stringify({ type: "session", cwd: "/work/project-b", timestamp: "2026-09-03T00:01:00.000Z" });
    await fs.appendFile(sessionPath, `${secondRecord}\n`);
    const second = await collectProjectObservationScan(homeDir, cacheRoot);
    const secondCache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { files: Record<string, { offset: number; observations: unknown[] }> }>;
    };
    const secondFile = secondCache.sources.pi?.files[sessionPath];

    expect(second.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a" }),
      expect.objectContaining({ projectPath: "/work/project-b" }),
    ]));
    expect(secondFile?.offset).toBe((await fs.stat(sessionPath)).size);
    expect(secondFile?.observations).toHaveLength(2);
    expect(second.cacheStats).toMatchObject({
      fullCacheHit: false,
      incrementallyParsedFiles: 2,
      fullyParsedFiles: 0,
    });
    expect(second.cacheStats?.bytesRead).toBe(Buffer.byteLength(`${secondRecord}\n`) * 2);

    const unchanged = await collectProjectObservationScan(homeDir, cacheRoot);
    expect(unchanged.cacheStats).toMatchObject({
      fullCacheHit: true,
      reusedFiles: 2,
      incrementallyParsedFiles: 0,
      fullyParsedFiles: 0,
      bytesRead: 0,
    });
  });

  test("fully reparses an in-place JSONL rewrite with the same byte length", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-rewrite-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-rewrite-cache-"));
    const sessionPath = path.join(homeDir, ".pi", "agent", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    const firstRecord = JSON.stringify({ type: "session", cwd: "/work/project-a" });
    const replacementRecord = JSON.stringify({ type: "session", cwd: "/work/project-b" });
    expect(Buffer.byteLength(firstRecord)).toBe(Buffer.byteLength(replacementRecord));
    await fs.writeFile(sessionPath, `${firstRecord}\n`);
    await collectProjectObservationScan(homeDir, cacheRoot);

    await fs.writeFile(sessionPath, `${replacementRecord}\n`);
    const result = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(result.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-b", tool: "pi" }),
    ]));
    expect(result.observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a", tool: "pi" }),
    ]));
    expect(result.cacheStats).toMatchObject({
      fullCacheHit: false,
      incrementallyParsedFiles: 0,
      fullyParsedFiles: 2,
    });
  });

  test("applies the byte offset cache to Codex session JSONL", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-codex-incremental-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-codex-incremental-cache-"));
    const sessionPath = path.join(homeDir, ".codex", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    const firstRecord = JSON.stringify({ type: "session_meta", payload: { cwd: "/work/codex-a" } });
    await fs.writeFile(sessionPath, `${firstRecord}\n`);
    await collectProjectObservationScan(homeDir, cacheRoot);

    const secondRecord = JSON.stringify({ type: "session_meta", payload: { cwd: "/work/codex-b" } });
    await fs.appendFile(sessionPath, `${secondRecord}\n`);
    const result = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(result.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "codex", projectPath: "/work/codex-a" }),
      expect.objectContaining({ tool: "codex", projectPath: "/work/codex-b" }),
    ]));
  });

  test("reuses the cached remainder when an appended byte completes a JSONL record", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-remainder-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-remainder-cache-"));
    const sessionPath = path.join(homeDir, ".pi", "agent", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    const record = JSON.stringify({ type: "session", cwd: "/work/project-remainder" });
    await fs.writeFile(sessionPath, record);
    const first = await collectProjectObservationScan(homeDir, cacheRoot);
    expect(first.observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-remainder", tool: "pi" }),
    ]));

    await fs.appendFile(sessionPath, "\n");
    const second = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(second.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-remainder", tool: "pi" }),
    ]));
    expect(second.cacheStats).toMatchObject({
      incrementallyParsedFiles: 2,
      fullyParsedFiles: 0,
    });
  });

  test("falls back to a full parse when a JSONL file is truncated", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-truncate-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-truncate-cache-"));
    const sessionPath = path.join(homeDir, ".pi", "agent", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    const firstRecord = JSON.stringify({ type: "session", cwd: "/work/project-a" });
    const secondRecord = JSON.stringify({ type: "session", cwd: "/work/project-b" });
    await fs.writeFile(sessionPath, `${firstRecord}\n${secondRecord}\n`);
    await collectProjectObservationScan(homeDir, cacheRoot);

    await fs.writeFile(sessionPath, `${firstRecord}\n`);
    const result = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(result.observations).toHaveLength(2);
    expect(result.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a", tool: "pi" }),
      expect.objectContaining({ projectPath: "/work/project-a", tool: "pi-coding-agent" }),
    ]));
  });

  test("rebuilds the file cache after cache corruption", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-corrupt-cache-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-corrupt-cache-state-"));
    const sessionPath = path.join(homeDir, ".pi", "agent", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    await fs.writeFile(sessionPath, `${JSON.stringify({ type: "session", cwd: "/work/project-a" })}\n`);
    await collectProjectObservationScan(homeDir, cacheRoot);
    const cachePath = path.join(cacheRoot, "project-observations-v1.json");
    await fs.writeFile(cachePath, "{broken cache\n");

    const result = await collectProjectObservationScan(homeDir, cacheRoot);
    const repaired = JSON.parse(await fs.readFile(cachePath, "utf8")) as { schemaVersion: number };

    expect(result.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a" }),
    ]));
    expect(repaired.schemaVersion).toBe(2);
  });

  test("invalidates a cached source when its parser revision changes", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-revision-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-revision-cache-"));
    const sessionPath = path.join(homeDir, ".codex", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    await fs.writeFile(
      sessionPath,
      `${JSON.stringify({ type: "session_meta", payload: { cwd: "/work/project-a" } })}\n`,
    );
    await collectProjectObservations(homeDir, cacheRoot);

    const cachePath = path.join(cacheRoot, "project-observations-v1.json");
    const cache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { parserRevision: string; observations: unknown[] }>;
    };
    const codexCache = cache.sources.codex;
    expect(codexCache).toBeDefined();
    if (!codexCache) return;
    codexCache.parserRevision = "codex-project-observation@test-revision";
    codexCache.observations = [{
      tool: "codex",
      projectId: "/work/fake-cache-project",
      title: "fake-cache-project",
      observedAt: "2026-01-01T00:00:00.000Z",
      projectPath: "/work/fake-cache-project",
    }];
    await fs.writeFile(cachePath, `${JSON.stringify(cache)}\n`);

    const observations = await collectProjectObservations(homeDir, cacheRoot);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "codex", projectPath: "/work/project-a" }),
    ]));
    expect(observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "codex", projectPath: "/work/fake-cache-project" }),
    ]));

    const refreshedCache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { parserRevision: string; observations: unknown[] }>;
    };
    const refreshedCodexCache = refreshedCache.sources.codex;
    expect(refreshedCodexCache).toBeDefined();
    if (!refreshedCodexCache) return;
    expect(refreshedCodexCache.parserRevision).toBe(
      PROJECT_OBSERVATION_SOURCES.find((source) => source.sourceId === "codex")?.parserRevision,
    );
    expect(refreshedCodexCache.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/project-a" }),
    ]));
  });

  test("does not use an old parser revision as the missing-source fallback", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-revision-fallback-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-project-revision-fallback-cache-"));
    const sessionPath = path.join(homeDir, ".codex", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(sessionPath), { recursive: true });
    await fs.writeFile(sessionPath, `${JSON.stringify({ type: "session_meta", payload: { cwd: "/work/project-a" } })}\n`);
    await collectProjectObservations(homeDir, cacheRoot);
    await fs.rm(sessionPath);

    const cachePath = path.join(cacheRoot, "project-observations-v1.json");
    const cache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { parserRevision: string; observations: unknown[] }>;
    };
    const codexCache = cache.sources.codex;
    expect(codexCache).toBeDefined();
    if (!codexCache) return;
    codexCache.parserRevision = "codex-project-observation@old-revision";
    codexCache.observations = [{
      tool: "codex",
      projectId: "/work/stale-cache-project",
      title: "stale-cache-project",
      observedAt: "2026-01-01T00:00:00.000Z",
      projectPath: "/work/stale-cache-project",
    }];
    await fs.writeFile(cachePath, `${JSON.stringify(cache)}\n`);

    const observations = await collectProjectObservations(homeDir, cacheRoot);

    expect(observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/stale-cache-project" }),
    ]));
  });

  test("reads OpenCode project directories from the current SQLite session store", async () => {
    const sqlitePath = execFileSync("mktemp", ["-t", "skill-flow-opencode.XXXXXX"], { encoding: "utf8" }).trim();
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-home-"));
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    await fs.writeFile(databasePath, await fs.readFile(sqlitePath));
    await fs.rm(sqlitePath, { force: true });
    execFileSync("sqlite3", [databasePath, "CREATE TABLE session (directory TEXT); INSERT INTO session VALUES ('/work/opencode-project');"]);

    const observations = await collectProjectObservations(homeDir);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project" }),
    ]));
  });

  test("reads OpenCode 2.x session_v2 directories without treating message fields as paths", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-v2-home-"));
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [databasePath, "CREATE TABLE session_v2 (id TEXT, directory TEXT); INSERT INTO session_v2 VALUES ('session-1', '/work/opencode-v2-project'); CREATE TABLE session_message (id TEXT, session_id TEXT, data TEXT);"]);

    const observations = await collectProjectObservations(homeDir);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-v2-project" }),
    ]));
  });

  test("reads OpenCode project and workspace tables without scanning message payloads", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-schema-home-"));
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [
      databasePath,
      [
        "CREATE TABLE project (id TEXT, worktree TEXT, path TEXT);",
        "CREATE TABLE project_directory (project_id TEXT, directory TEXT);",
        "CREATE TABLE workspace (id TEXT, directory TEXT);",
        "CREATE TABLE session (id TEXT, directory TEXT);",
        "CREATE TABLE session_message (id TEXT, session_id TEXT, data TEXT);",
        "INSERT INTO project VALUES ('project-a', '/work/opencode-worktree', '/work/opencode-project');",
        "INSERT INTO project_directory VALUES ('project-a', '/work/opencode-directory');",
        "INSERT INTO workspace VALUES ('workspace-a', '/work/opencode-workspace');",
        "INSERT INTO session VALUES ('session-a', '/work/opencode-session');",
        "INSERT INTO session_message VALUES ('message-a', 'session-a', '{\"cwd\":\"/work/false-message-path\"}');",
      ].join(" "),
    ]);

    const observations = await collectProjectObservations(homeDir);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-worktree" }),
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project" }),
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-directory" }),
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-workspace" }),
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-session" }),
    ]));
    expect(observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/false-message-path" }),
    ]));
  });

  test("refreshes OpenCode SQLite sessions without dropping earlier projects", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-refresh-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-refresh-cache-"));
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [
      databasePath,
      "CREATE TABLE session (id TEXT, directory TEXT); INSERT INTO session VALUES ('session-a', '/work/opencode-project-a');",
    ]);

    const first = await collectProjectObservationScan(homeDir, cacheRoot);
    execFileSync("sqlite3", [
      databasePath,
      "INSERT INTO session VALUES ('session-b', '/work/opencode-project-b');",
    ]);
    const second = await collectProjectObservationScan(homeDir, cacheRoot);
    const third = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(first.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project-a" }),
    ]));
    expect(second.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project-a" }),
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project-b" }),
    ]));
    expect(third.observations).toEqual(second.observations);
    expect(third.cacheStats).toMatchObject({ fullCacheHit: true, bytesRead: 0 });
  });

  test("invalidates cached OpenCode observations when the parser revision changes", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-revision-home-"));
    const cacheRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-opencode-revision-cache-"));
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [
      databasePath,
      "CREATE TABLE project (id TEXT, worktree TEXT); INSERT INTO project VALUES ('project-a', '/work/opencode-project-a');",
    ]);
    await collectProjectObservationScan(homeDir, cacheRoot);

    const cachePath = path.join(cacheRoot, "project-observations-v1.json");
    const cache = JSON.parse(await fs.readFile(cachePath, "utf8")) as {
      sources: Record<string, { parserRevision: string; observations: unknown[] }>;
    };
    const opencodeCache = cache.sources.opencode;
    expect(opencodeCache).toBeDefined();
    if (!opencodeCache) return;
    opencodeCache.parserRevision = "opencode-project-observation@old-revision";
    opencodeCache.observations = [{
      tool: "opencode",
      projectId: "/work/stale-opencode-project",
      title: "stale-opencode-project",
      observedAt: "2026-01-01T00:00:00.000Z",
      projectPath: "/work/stale-opencode-project",
    }];
    await fs.writeFile(cachePath, `${JSON.stringify(cache)}\n`);

    const observations = await collectProjectObservationScan(homeDir, cacheRoot);

    expect(observations.observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "opencode", projectPath: "/work/opencode-project-a" }),
    ]));
    expect(observations.observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: "/work/stale-opencode-project" }),
    ]));
    expect(observations.cacheStats.fullCacheHit).toBe(false);
  });

  test("uses real Qwen, CodeBuddy, and Copilot session shapes and rejects pathless lifecycle events", async () => {
    const homeDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-real-session-shapes-home-"));
    const qwenChats = path.join(homeDir, ".qwen", "tmp", "project-hash", "chats");
    const codeBuddyProjects = path.join(homeDir, ".codebuddy", "projects", "private-work-demo-project");
    const copilotSessions = path.join(homeDir, ".copilot", "session-state", "session-1");
    const workBuddyApp = path.join(homeDir, ".workbuddy-ai", "app");
    const grokSession = path.join(homeDir, ".grok", "sessions", "encoded-project", "session-1");
    const piSessions = path.join(homeDir, ".pi", "agent", "sessions");
    await Promise.all([
      fs.mkdir(qwenChats, { recursive: true }),
      fs.mkdir(codeBuddyProjects, { recursive: true }),
      fs.mkdir(copilotSessions, { recursive: true }),
      fs.mkdir(workBuddyApp, { recursive: true }),
      fs.mkdir(grokSession, { recursive: true }),
      fs.mkdir(piSessions, { recursive: true }),
    ]);
    await fs.writeFile(
      path.join(qwenChats, "session-1.jsonl"),
      [
        { type: "user", cwd: "/work/qwen-project", timestamp: "2026-09-03T16:43:22.740Z" },
        { type: "assistant", cwd: "/work/qwen-project", timestamp: "2026-09-03T16:43:25.697Z", usageMetadata: { promptTokenCount: 1200, candidatesTokenCount: 40 } },
      ].map((record) => JSON.stringify(record)).join("\n") + "\n",
    );
    await fs.writeFile(
      path.join(codeBuddyProjects, "session-1.jsonl"),
      [
        { id: "user-1", type: "message", role: "user", cwd: "/work/codebuddy-project", sessionId: "session-1" },
        { id: "assistant-1", type: "assistant", cwd: "/work/codebuddy-project", sessionId: "session-1", message: { role: "assistant" } },
      ].map((record) => JSON.stringify(record)).join("\n") + "\n",
    );
    await fs.writeFile(
      path.join(copilotSessions, "events.jsonl"),
      [
        { type: "session.start", sessionId: "session-1" },
        { type: "session.resume", sessionId: "session-1", context: { cwd: "/work/copilot-project", gitRoot: "/work/copilot-project" } },
      ].map((record) => JSON.stringify(record)).join("\n") + "\n",
    );
    await fs.writeFile(
      path.join(workBuddyApp, "sessions.json"),
      JSON.stringify({ sessions: [{ conversationId: "workbuddy-1", workDir: "/work/workbuddy-project" }] }),
    );
    await fs.writeFile(path.join(grokSession, ".cwd"), "/work/grok-project\n");
    await fs.writeFile(
      path.join(piSessions, "session.jsonl"),
      `${JSON.stringify({ type: "session", id: "pi-1", cwd: "/work/pi-project", timestamp: "2026-09-03T16:43:22.740Z" })}\n`,
    );

    const observations = await collectProjectObservations(homeDir);

    expect(observations).toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "qwen-code", projectPath: "/work/qwen-project" }),
      expect.objectContaining({ tool: "codebuddy", projectPath: "/work/codebuddy-project" }),
      expect.objectContaining({ tool: "copilot-cli", projectPath: "/work/copilot-project" }),
      expect.objectContaining({ tool: "workbuddy", projectPath: "/work/workbuddy-project" }),
      expect.objectContaining({ tool: "grok", projectPath: "/work/grok-project" }),
      expect.objectContaining({ tool: "pi", projectPath: "/work/pi-project" }),
    ]));
    expect(observations).not.toEqual(expect.arrayContaining([
      expect.objectContaining({ tool: "copilot-cli", projectPath: "session.start" }),
    ]));
  });
});
