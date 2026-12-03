import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { beforeEach, describe, expect, test, vi } from "vitest";
import { execFileSync } from "node:child_process";
import type { ProjectObservation } from "@skill-flow/integration";
import * as integration from "@skill-flow/integration";
import {
  aggregateRecentProjects,
  paginateRecentProjects,
  RecentProjectService,
} from "../services/recent-project-service.js";

describe("recent project service", () => {
  let tempRoot = "";

  beforeEach(async () => {
    vi.restoreAllMocks();
    tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-recent-projects-"));
  });

  function completeScan(observations: ProjectObservation[]) {
    return {
      observations,
      status: "complete" as const,
      sources: [],
      cacheStats: {
        fullCacheHit: false,
        reusedFiles: 0,
        incrementallyParsedFiles: 0,
        fullyParsedFiles: 0,
        removedFiles: 0,
        bytesRead: 0,
      },
    };
  }

  test("aggregateRecentProjects aggregates by latest activity", () => {
    const observations: ProjectObservation[] = [
      {
        tool: "codex",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-01-01T00:00:00.000Z",
      },
      {
        tool: "claude-code",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-02-01T00:00:00.000Z",
      },
      {
        tool: "codex",
        projectId: "repo-b",
        title: "repo-b",
        observedAt: "2026-01-15T00:00:00.000Z",
      },
    ];

    const aggregated = aggregateRecentProjects(observations);

    expect(aggregated[0]).toMatchObject({
      projectId: "repo-a",
      title: "repo-a",
      lastActivityAt: "2026-02-01T00:00:00.000Z",
      tools: ["claude-code", "codex"],
    });
  });

  test("aggregateRecentProjects collapses repository and cwd identities for the same project path", () => {
    const observations: ProjectObservation[] = [
      {
        tool: "codex",
        projectId: "acme/todo-flow",
        title: "030_TodoFlow",
        observedAt: "2026-03-02T00:00:00.000Z",
        projectPath: "/Users/test/Repos/030_TodoFlow",
      },
      {
        tool: "claude-code",
        projectId: "/Users/test/Repos/030_TodoFlow",
        title: "030_TodoFlow",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: "/Users/test/Repos/030_TodoFlow/",
      },
    ];

    const aggregated = aggregateRecentProjects(observations);

    expect(aggregated).toHaveLength(1);
    expect(aggregated[0]).toMatchObject({
      projectId: "acme/todo-flow",
      projectPath: "/Users/test/Repos/030_TodoFlow",
      tools: ["claude-code", "codex"],
    });
  });

  test("keeps different repositories separate when they reuse a path", () => {
    const projects = aggregateRecentProjects([
      {
        tool: "codex",
        projectId: "acme/first",
        title: "shared",
        observedAt: "2026-08-23T00:00:00.000Z",
        projectPath: "/work/shared",
      },
      {
        tool: "claude-code",
        projectId: "acme/second",
        title: "shared",
        observedAt: "2026-08-23T00:01:00.000Z",
        projectPath: "/work/shared",
      },
    ]);

    expect(projects.map((project) => project.projectId)).toEqual([
      "acme/second",
      "acme/first",
    ]);
  });

  test("aggregateRecentProjects keeps same-name projects at different paths separate", () => {
    const aggregated = aggregateRecentProjects([
      {
        tool: "codex",
        projectId: "/Users/test/client-a/app",
        title: "app",
        observedAt: "2026-03-02T00:00:00.000Z",
        projectPath: "/Users/test/client-a/app",
      },
      {
        tool: "codex",
        projectId: "/Users/test/client-b/app",
        title: "app",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: "/Users/test/client-b/app",
      },
    ]);

    expect(aggregated.map((project) => project.projectId)).toEqual([
      "/Users/test/client-a/app",
      "/Users/test/client-b/app",
    ]);
  });

  test("aggregateRecentProjects preserves the complete project list", () => {
    const observations: ProjectObservation[] = Array.from({ length: 12 }, (_, index) => ({
      tool: "codex",
      projectId: `repo-${index}`,
      title: `repo-${index}`,
      observedAt: `2026-03-${String(index + 1).padStart(2, "0")}T00:00:00.000Z`,
    }));

    const aggregated = aggregateRecentProjects(observations);

    expect(aggregated).toHaveLength(12);
    expect(aggregated[0]?.projectId).toBe("repo-11");
    expect(aggregated[11]?.projectId).toBe("repo-0");
  });

  test("paginateRecentProjects returns complete pages and metadata", () => {
    const projects = Array.from({ length: 23 }, (_, index) => ({
      projectId: `repo-${index}`,
      title: `repo-${index}`,
      lastActivityAt: `2026-03-${String(index + 1).padStart(2, "0")}T00:00:00.000Z`,
    }));

    const firstPage = paginateRecentProjects(projects, 1, 10);
    const secondPage = paginateRecentProjects(projects, 2, 10);
    const lastPage = paginateRecentProjects(projects, 9, 10);

    expect(firstPage).toMatchObject({
      page: 1,
      pageSize: 10,
      total: 23,
      totalPages: 3,
      hasPreviousPage: false,
      hasNextPage: true,
    });
    expect(firstPage.projects.map((project) => project.projectId)).toEqual(
      projects.slice(0, 10).map((project) => project.projectId),
    );
    expect(secondPage.projects.map((project) => project.projectId)).toEqual(
      projects.slice(10, 20).map((project) => project.projectId),
    );
    expect(lastPage.page).toBe(3);
    expect(lastPage.projects.map((project) => project.projectId)).toEqual(
      projects.slice(20).map((project) => project.projectId),
    );
    expect(lastPage.hasPreviousPage).toBe(true);
    expect(lastPage.hasNextPage).toBe(false);
  });

  test("aggregateRecentProjects preserves an existing projectPath when a newer observation lacks one", () => {
    const observations: ProjectObservation[] = [
      {
        tool: "codex",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: "/Users/test/src/repo-a",
      },
      {
        tool: "claude-code",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-02T00:00:00.000Z",
      },
    ];

    const aggregated = aggregateRecentProjects(observations);

    expect(aggregated[0]).toMatchObject({
      projectId: "repo-a",
      lastActivityAt: "2026-03-02T00:00:00.000Z",
      projectPath: "/Users/test/src/repo-a",
      tools: ["claude-code", "codex"],
    });
  });

  test("listRecentProjects drops projects whose only observations lack a valid projectPath", async () => {
    const repoPath = path.join(tempRoot, "repo-a");
    await fs.mkdir(repoPath, { recursive: true });
    const resolvedRepoPath = await fs.realpath(repoPath);
    vi.spyOn(integration, "collectProjectObservationScan").mockResolvedValue(completeScan([
      {
        tool: "codex",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: repoPath,
      },
      {
        tool: "claude-code",
        projectId: "repo-b",
        title: "repo-b",
        observedAt: "2026-03-02T00:00:00.000Z",
      },
      {
        tool: "gemini-cli",
        projectId: "repo-c",
        title: "repo-c",
        observedAt: "2026-03-03T00:00:00.000Z",
        projectPath: path.join(tempRoot, "missing-repo"),
      },
    ]));

    const projects = await new RecentProjectService().listRecentProjects();

    expect(projects.map((project) => project.projectId)).toEqual(["repo-a"]);
    expect(projects[0]?.projectPath).toBe(resolvedRepoPath);
  });

  test("listRecentProjects falls back to an older valid path when the newest observed path is invalid", async () => {
    const validRepoPath = path.join(tempRoot, "repo-a");
    await fs.mkdir(validRepoPath, { recursive: true });
    const resolvedRepoPath = await fs.realpath(validRepoPath);
    vi.spyOn(integration, "collectProjectObservationScan").mockResolvedValue(completeScan([
      {
        tool: "codex",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: validRepoPath,
      },
      {
        tool: "claude-code",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-03T00:00:00.000Z",
        projectPath: path.join(tempRoot, "repo-a-renamed"),
      },
      {
        tool: "gemini-cli",
        projectId: "repo-a",
        title: "repo-a",
        observedAt: "2026-03-02T00:00:00.000Z",
      },
    ]));

    const projects = await new RecentProjectService().listRecentProjects();

    expect(projects).toHaveLength(1);
    expect(projects[0]).toMatchObject({
      projectId: "repo-a",
      lastActivityAt: "2026-03-02T00:00:00.000Z",
      projectPath: resolvedRepoPath,
      tools: ["codex", "gemini-cli"],
    });
  });

  test("discoverRecentProjects preserves fallback projects when observation fails", async () => {
    vi.spyOn(integration, "collectProjectObservationScan").mockRejectedValue(new Error("scan unavailable"));
    const fallback = [{
      projectId: "repo-a",
      title: "Repo A",
      lastActivityAt: "2026-03-01T00:00:00.000Z",
      projectPath: path.join(tempRoot, "repo-a"),
    }];

    const discovery = await new RecentProjectService().discoverRecentProjects(fallback);

    expect(discovery.status).toBe("failed");
    expect(discovery.projects).toEqual(fallback);
    expect(discovery.sources[0]).toMatchObject({
      sourceId: "project-observations",
      status: "failed",
    });
  });

  test("listRecentProjects preserves fallback projects when discovery is partial", async () => {
    vi.spyOn(integration, "collectProjectObservationScan").mockResolvedValue({
      observations: [{
        tool: "codex",
        projectId: "partial-repo",
        title: "Partial Repo",
        observedAt: "2026-03-01T00:00:00.000Z",
        projectPath: path.join(tempRoot, "partial-repo"),
      }],
      status: "partial",
      sources: [{ sourceId: "codex", status: "failed", error: "temporarily unavailable" }],
      cacheStats: {
        fullCacheHit: false,
        reusedFiles: 0,
        incrementallyParsedFiles: 0,
        fullyParsedFiles: 0,
        removedFiles: 0,
        bytesRead: 0,
      },
    });
    const fallback = [{
      projectId: "remembered-repo",
      title: "Remembered Repo",
      lastActivityAt: "2026-02-01T00:00:00.000Z",
      projectPath: path.join(tempRoot, "remembered-repo"),
    }];

    const projects = await new RecentProjectService().listRecentProjects(fallback);

    expect(projects).toEqual(fallback);
  });

  test("listRecentProjects prunes cached OpenCode observations after the session store disappears", async () => {
    const homeDir = path.join(tempRoot, "home");
    const cacheRoot = path.join(tempRoot, "cache");
    const projectPath = path.join(tempRoot, "opencode-project");
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(projectPath, { recursive: true });
    const resolvedProjectPath = await fs.realpath(projectPath);
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [databasePath, `CREATE TABLE session (directory TEXT); INSERT INTO session VALUES ('${projectPath}');`]);

    const service = new RecentProjectService(homeDir, cacheRoot);
    const first = await service.listRecentProjects();
    await fs.rm(databasePath);
    const second = await service.listRecentProjects();

    expect(first).toEqual(expect.arrayContaining([
      expect.objectContaining({ projectPath: resolvedProjectPath }),
    ]));
    expect(second).toEqual([]);
  });

  test("listRecentProjects preserves OpenCode projects across SQLite session refreshes", async () => {
    const homeDir = path.join(tempRoot, "home");
    const cacheRoot = path.join(tempRoot, "cache");
    const projectA = path.join(tempRoot, "opencode-project-a");
    const projectB = path.join(tempRoot, "opencode-project-b");
    const databasePath = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(projectA, { recursive: true });
    await fs.mkdir(projectB, { recursive: true });
    await fs.mkdir(path.dirname(databasePath), { recursive: true });
    execFileSync("sqlite3", [
      databasePath,
      `CREATE TABLE session (id TEXT, directory TEXT); INSERT INTO session VALUES ('session-a', '${projectA}');`,
    ]);

    const service = new RecentProjectService(homeDir, cacheRoot);
    const first = await service.listRecentProjects();
    execFileSync("sqlite3", [
      databasePath,
      `INSERT INTO session VALUES ('session-b', '${projectB}');`,
    ]);
    const second = await service.listRecentProjects();
    const third = await service.listRecentProjects();

    expect(first.map((project) => project.projectPath)).toEqual([await fs.realpath(projectA)]);
    expect(second.map((project) => project.projectPath).sort()).toEqual([
      await fs.realpath(projectA),
      await fs.realpath(projectB),
    ].sort());
    expect(third.map((project) => project.projectPath).sort()).toEqual(
      second.map((project) => project.projectPath).sort(),
    );
  });

  test("listRecentProjects aggregates every registered Agent source into one project", async () => {
    const homeDir = path.join(tempRoot, "all-agents-home");
    const cacheRoot = path.join(tempRoot, "all-agents-cache");
    const projectPath = path.join(tempRoot, "all-agents-project");
    await fs.mkdir(projectPath, { recursive: true });

    for (const source of integration.PROJECT_OBSERVATION_SOURCES) {
      if (source.discovery !== "generic") {
        continue;
      }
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
          ? { type: "user", cwd: projectPath }
          : source.sourceId === "copilot-cli"
            ? { type: "session.start", context: { cwd: projectPath } }
            : source.sourceId === "trae-cli"
              ? { metadata: { cwd: projectPath } }
              : source.sourceId === "qoder" || source.sourceId === "qoder-cn"
                ? { type: "workspace-directories", directories: [projectPath] }
                : { type: "message", cwd: projectPath };
        await fs.writeFile(
          path.join(fileRoot, fileName),
          fileName.endsWith(".json") ? JSON.stringify(record) : `${JSON.stringify(record)}\n`,
        );
      }
    }

    const claudeSession = path.join(homeDir, ".claude", "projects", "session.jsonl");
    await fs.mkdir(path.dirname(claudeSession), { recursive: true });
    await fs.writeFile(claudeSession, `${JSON.stringify({ cwd: projectPath, timestamp: "2026-08-23T00:00:00.000Z" })}\n`);

    const codexSession = path.join(homeDir, ".codex", "sessions", "session.jsonl");
    await fs.mkdir(path.dirname(codexSession), { recursive: true });
    await fs.writeFile(codexSession, `${JSON.stringify({ type: "session_meta", payload: { cwd: projectPath } })}\n`);

    const geminiMarker = path.join(homeDir, ".gemini", "history", "project", ".project_root");
    await fs.mkdir(path.dirname(geminiMarker), { recursive: true });
    await fs.writeFile(geminiMarker, `${projectPath}\n`);

    const opencodeDatabase = path.join(homeDir, ".local", "share", "opencode", "opencode.db");
    await fs.mkdir(path.dirname(opencodeDatabase), { recursive: true });
    execFileSync("sqlite3", [opencodeDatabase, `CREATE TABLE session (directory TEXT); INSERT INTO session VALUES ('${projectPath}');`]);

    const service = new RecentProjectService(homeDir, cacheRoot);
    const projects = await service.listRecentProjects();
    const refreshedProjects = await service.listRecentProjects();
    expect(projects).toHaveLength(1);
    expect(projects[0]?.projectPath).toBe(await fs.realpath(projectPath));
    expect(refreshedProjects).toEqual(projects);
    expect(projects[0]?.tools).toEqual(expect.arrayContaining(
      integration.PROJECT_OBSERVATION_SOURCES
        .filter((source) => source.discovery !== "none")
        .map((source) => source.sourceId),
    ));
  });
});
