import fs from "node:fs/promises";
import { execFileSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import {
  collectProjectObservations,
  collectProjectObservationsFromCodexSessions,
  PROJECT_OBSERVATION_SOURCES,
} from "../project-observations.js";

describe("project observations", () => {
  test("exposes revisioned Agent session sources for cache invalidation", () => {
    expect(PROJECT_OBSERVATION_SOURCES.map((source) => source.sourceId)).toEqual([
      "claude-code",
      "codex",
      "gemini-cli",
      "opencode",
    ]);
    expect(PROJECT_OBSERVATION_SOURCES.every((source) => source.parserRevision.length > 0)).toBe(true);
    expect(PROJECT_OBSERVATION_SOURCES.find((source) => source.sourceId === "codex")?.roots("/tmp")).toEqual([
      "/tmp/.codex/sessions",
      "/tmp/.codex/archived_sessions",
    ]);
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

  test("reuses the project observation cache when source files disappear", async () => {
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
    expect(second).toEqual(first);
    await expect(fs.stat(path.join(cacheRoot, "project-observations-v1.json"))).resolves.toBeTruthy();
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
});
