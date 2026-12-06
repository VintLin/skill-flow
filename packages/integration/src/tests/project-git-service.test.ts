import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { git } from "../utils/git.js";
import { ProjectGitService } from "../project-git-service.js";

async function initRepo(): Promise<{ root: string; linked: string }> {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), "skillflow-git-discovery-"));
  await git(["init", "-q", root]);
  await git(["-C", root, "config", "user.email", "test@example.com"]);
  await git(["-C", root, "config", "user.name", "SkillFlow Test"]);
  await fs.writeFile(path.join(root, "README.md"), "test\n");
  await git(["-C", root, "add", "README.md"]);
  await git(["-C", root, "commit", "-qm", "init"]);
  const linked = path.join(root, "linked");
  await git(["-C", root, "worktree", "add", "-q", linked, "-b", "linked"]);
  return { root, linked };
}

describe("ProjectGitService", () => {
  test("distinguishes ordinary and linked worktrees", async () => {
    const repo = await initRepo();
    const service = new ProjectGitService();
    const main = await service.discover(repo.root);
    const linked = await service.discover(repo.linked);
    expect(main.ok).toBe(true);
    expect(linked.ok).toBe(true);
    if (!main.ok || !linked.ok) return;
    expect(main.data.kind).toBe("repository");
    expect(linked.data.kind).toBe("linked-worktree");
    expect(linked.data.commonDir).toBe(main.data.commonDir);
    expect(linked.data.worktrees.length).toBeGreaterThanOrEqual(2);
    expect(linked.data.worktrees.some((item) => item.isCurrent)).toBe(true);
  });

  test("returns an explicit unavailable result for a non-Git directory", async () => {
    const project = await fs.mkdtemp(path.join(os.tmpdir(), "skillflow-no-git-"));
    const result = await new ProjectGitService().discover(project);
    expect(result.ok).toBe(false);
    if (result.ok) return;
    expect(result.code).toBe("PROJECT_GIT_UNAVAILABLE");
    expect(result.data.status).toBe("unavailable");
  });
});
