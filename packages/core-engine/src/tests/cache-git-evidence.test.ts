import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { legacyGitEvidence } from "../services/cache-git-evidence.js";
import { createRepo, useSkillFlowSandbox } from "./test-helpers.js";

describe("legacy update checkout hints", () => {
  const sandbox = useSkillFlowSandbox();

  test("shows the origin and revision without credentials or running Git helpers", async () => {
    const dir = await createRepo(sandbox.sandboxRoot, { "note": "example" });
    const git = path.join(dir, ".git");
    const config = path.join(git, "config");
    const head = path.join(git, "HEAD");
    const ref = (await fs.readFile(head, "utf8")).trim().slice("ref: ".length);
    const commit = (await fs.readFile(path.join(git, ref), "utf8")).trim();
    await fs.appendFile(config, [
      '[remote "origin"]',
      '  url = https://me:secret@example.org/team/repo.git?token=secret#private',
      '[remote "upstream"]',
      '  url = https://example.org/other/repo',
      '[core]',
      '  fsmonitor = touch invoked',
      '',
    ].join("\n"));
    expect(await legacyGitEvidence(dir)).toEqual({ remote: "https://example.org/team/repo", commit });
    await expect(fs.stat(path.join(dir, "invoked"))).rejects.toMatchObject({ code: "ENOENT" });
    await fs.writeFile(head, commit + "\n");
    await fs.writeFile(config, '[remote "origin"]\nurl = git@github.com:team/repo.git\n');
    expect(await legacyGitEvidence(dir)).toEqual({ remote: "ssh://github.com/team/repo", commit });
  });

  test("ignores redirected Git metadata and local origins", async () => {
    const dir = sandbox.sandboxRoot;
    const git = path.join(dir, ".git");
    await fs.mkdir(git);
    await fs.writeFile(path.join(git, "config"), '[remote "origin"]\nurl = file:///private/other\n');
    const target = path.join(dir, "other");
    await fs.writeFile(target, "a".repeat(40));
    await fs.symlink(target, path.join(git, "HEAD"));
    expect(await legacyGitEvidence(dir)).toEqual({});
  });
});
