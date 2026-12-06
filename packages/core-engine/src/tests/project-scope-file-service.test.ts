import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { ProjectGitService, git } from "@skill-flow/integration";
import { ProjectScopeFileService } from "../services/project-scope-file-service.js";
import type { ProjectScopePolicy, ProjectionRecord } from "@skill-flow/domain/types";

async function makeRepo(): Promise<string> {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), "skillflow-project-scope-"));
  await git(["init", "-q", root]);
  await fs.writeFile(path.join(root, ".git", "info", "exclude"), "# user entry\n*.local\n");
  return root;
}

function policy(overrides: ProjectScopePolicy["skillOverrides"] = []): ProjectScopePolicy {
  return {
    projectId: "project-a",
    exclude: {
      enabled: true,
      includeManagedProjectTargets: true,
      includeManagedAgentFiles: true,
      propagateToWorktrees: false,
    },
    worktreeMode: "current-only",
    skillOverrides: overrides,
    updatedAt: new Date().toISOString(),
  };
}

function projection(projectPath: string): ProjectionRecord {
  return {
    projectId: "project-a",
    target: "claude-code",
    sourceId: "source-a",
    leafId: "leaf-a",
    targetPath: path.join(projectPath, ".claude", "skills", "demo"),
    strategy: "symlink",
    contentHash: "hash",
    status: "active",
    updatedAt: new Date().toISOString(),
  };
}

describe("ProjectScopeFileService", () => {
  test("preserves user exclude content and removes only its complete block", async () => {
    const projectPath = await makeRepo();
    const git = await new ProjectGitService().discover(projectPath);
    expect(git.ok).toBe(true);
    if (!git.ok) return;
    const service = new ProjectScopeFileService();
    const synced = await service.sync({
      projectId: "project-a",
      projectPath,
      git: git.data,
      policy: policy(),
      projections: [projection(projectPath)],
    });
    expect(synced.errors).toEqual([]);
    const excludePath = path.join(projectPath, ".git", "info", "exclude");
    const content = await fs.readFile(excludePath, "utf8");
    expect(content).toContain("# user entry\n*.local\n");
    expect(content).toContain("# >>> skillflow: project project-a ");
    expect(content).toContain("/.claude/skills/demo\n");

    const cleaned = await service.sync({
      projectId: "project-a",
      projectPath,
      git: git.data,
      policy: { ...policy(), exclude: { ...policy().exclude, enabled: false } },
      projections: [],
    });
    expect(cleaned.errors).toEqual([]);
    expect(await fs.readFile(excludePath, "utf8")).toBe("# user entry\n*.local\n");
  });

  test("merges and unsets Claude local overrides without touching user settings", async () => {
    const projectPath = await makeRepo();
    const git = await new ProjectGitService().discover(projectPath);
    expect(git.ok).toBe(true);
    if (!git.ok) return;
    const settingsPath = path.join(projectPath, ".claude", "settings.local.json");
    await fs.mkdir(path.dirname(settingsPath), { recursive: true });
    await fs.writeFile(settingsPath, JSON.stringify({ hooks: { enabled: true }, skillOverrides: { userSkill: "on" } }, null, 2) + "\n");
    const entry = {
      sourceId: "source-a",
      leafId: "leaf-a",
      target: "claude-code" as const,
      skillName: "demo",
      state: "off" as const,
      ownership: "skillflow" as const,
      lastAppliedValue: "off" as const,
      updatedAt: new Date().toISOString(),
    };
    const service = new ProjectScopeFileService();
    const synced = await service.sync({ projectId: "project-a", projectPath, git: git.data, policy: policy([entry]), projections: [] });
    expect(synced.errors).toEqual([]);
    expect(JSON.parse(await fs.readFile(settingsPath, "utf8"))).toEqual({
      hooks: { enabled: true },
      skillOverrides: { userSkill: "on", demo: "off" },
    });

    const unset = await service.sync({
      projectId: "project-a",
      projectPath,
      git: git.data,
      policy: policy(),
      ownedSkillOverrides: [entry],
      projections: [],
    });
    expect(unset.errors).toEqual([]);
    expect(JSON.parse(await fs.readFile(settingsPath, "utf8"))).toEqual({ hooks: { enabled: true }, skillOverrides: { userSkill: "on" } });
  });
});
