import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import type { LockFile, ManifestFile } from "@skill-flow/domain/types";
import { hashDirectory } from "@skill-flow/integration/utils/fs";
import {
  WorkspaceBootstrapService,
  detectGitRepoRootProvenance,
  detectPluginRootProvenance,
  readAgentsSkillLock,
  readClawHubOriginMetadata,
} from "../services/workspace-bootstrap-service.js";
import { skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

const capturedAt = "2026-12-26T00:00:00.000Z";

describe("WorkspaceBootstrapService 5-step discovery & provenance helpers", () => {
  const sandbox = useSkillFlowSandbox();

  test("returns unmanaged external copies matching installed hashes when includeHashMatchedExternalCopies is enabled", async () => {
    const installedRoot = path.join(sandbox.stateRoot, "source", "git", "mattpocock-skills");
    const installedLeafPath = path.join(installedRoot, "skills", "tdd");
    await fs.mkdir(installedLeafPath, { recursive: true });
    await fs.writeFile(path.join(installedLeafPath, "SKILL.md"), skillDoc("tdd", "Test driven dev."), "utf8");
    const tddHash = await hashDirectory(installedLeafPath, { symlinkPolicy: "preserve-safe" });

    // Active managed projection in Codex (must be filtered out)
    const managedCodexPath = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "tdd");
    await fs.symlink(installedLeafPath, managedCodexPath, "junction");

    // Unmanaged identical copy in Cursor (must be returned with matchedInstalledSourceIds)
    const unmanagedCursorPath = path.join(process.env.SKILL_FLOW_TARGET_CURSOR!, "tdd");
    await fs.mkdir(unmanagedCursorPath, { recursive: true });
    await fs.writeFile(path.join(unmanagedCursorPath, "SKILL.md"), skillDoc("tdd", "Test driven dev."), "utf8");

    // Unmanaged drifted copy with same name in Claude (must be returned with matchedInstalledByNameSourceIds)
    const driftedClaudePath = path.join(process.env.SKILL_FLOW_TARGET_CLAUDE_CODE!, "tdd");
    await fs.mkdir(driftedClaudePath, { recursive: true });
    await fs.writeFile(path.join(driftedClaudePath, "SKILL.md"), skillDoc("tdd", "Modified local TDD."), "utf8");

    const manifest: ManifestFile = {
      schemaVersion: 2,
      migrationGeneration: "mg_test",
      sources: [{
        id: "mattpocock-skills",
        kind: "git",
        locator: "https://github.com/mattpocock/skills.git",
        canonicalLocator: "https://github.com/mattpocock/skills.git",
        displayName: "mattpocock-skills",
        enabled: true,
        createdAt: capturedAt,
        updatedAt: capturedAt,
      }],
      bindings: {
        "mattpocock-skills": {
          sourceId: "mattpocock-skills",
          selectionMode: "selected",
          selectedLeafIds: ["mattpocock-skills:skills/tdd"],
          enabledTargets: ["codex"],
        },
      },
    };
    const lockFile: LockFile = {
      schemaVersion: 2,
      migrationGeneration: "mg_test",
      sources: {
        "mattpocock-skills": {
          sourceId: "mattpocock-skills",
          canonicalLocator: "https://github.com/mattpocock/skills.git",
          revision: { provider: "git", commit: "abc123", capturedAt },
          localPath: installedRoot,
          leafIds: ["mattpocock-skills:skills/tdd"],
        },
      },
      leafInventory: [{
        id: "mattpocock-skills:skills/tdd",
        sourceId: "mattpocock-skills",
        name: "tdd",
        relativePath: "skills/tdd",
        linkName: "tdd",
        title: "tdd",
        description: "Test driven dev.",
        absolutePath: installedLeafPath,
        skillFilePath: path.join(installedLeafPath, "SKILL.md"),
        contentHash: tddHash,
        valid: true,
      }],
      projections: [{
        target: "codex",
        sourceId: "mattpocock-skills",
        leafId: "mattpocock-skills:skills/tdd",
        targetPath: managedCodexPath,
        targetRootPath: process.env.SKILL_FLOW_TARGET_CODEX!,
        strategy: "symlink",
        contentHash: tddHash,
        status: "active",
        updatedAt: capturedAt,
      }],
    };

    const service = new WorkspaceBootstrapService({ stateRoot: sandbox.stateRoot });

    // Legacy default skips hash-matched external copy
    const legacy = await service.scanUnmanagedLocalSkills(manifest, lockFile);
    expect(legacy).toHaveLength(1);
    expect(legacy[0]?.importedFromTargets).toEqual(["claude-code"]);

    // Phase 2C mode keeps hash-matched external copy while still filtering SkillFlow's managed Codex projection
    const scanned = await service.scanUnmanagedLocalSkills(manifest, lockFile, undefined, {
      includeHashMatchedExternalCopies: true,
    });
    expect(scanned).toHaveLength(2);

    const exact = scanned.find((item) => item.importedFromTargets.includes("cursor"));
    expect(exact).toMatchObject({
      displayName: "tdd",
      contentHash: tddHash,
      matchedInstalledSourceIds: ["mattpocock-skills"],
    });
    expect(exact?.matchedInstalledByNameSourceIds).toBeUndefined();

    const drifted = scanned.find((item) => item.importedFromTargets.includes("claude-code"));
    expect(drifted).toMatchObject({
      displayName: "tdd",
      matchedInstalledByNameSourceIds: ["mattpocock-skills"],
    });
    expect(drifted?.matchedInstalledSourceIds).toBeUndefined();
  });

  test("reads ~/.agents/.skill-lock.json v3 and .clawhub/origin.json metadata", async () => {
    const fakeHome = path.join(sandbox.sandboxRoot, "fake-home");
    await fs.mkdir(path.join(fakeHome, ".agents"), { recursive: true });
    await fs.writeFile(
      path.join(fakeHome, ".agents", ".skill-lock.json"),
      JSON.stringify({
        version: 3,
        skills: {
          "find-skills": {
            source: "vercel-labs/skills",
            sourceType: "github",
            sourceUrl: "https://github.com/vercel-labs/skills.git",
            skillFolderHash: "vercel-specific-hash",
          },
        },
      }),
      "utf8",
    );

    const lock = await readAgentsSkillLock(fakeHome);
    expect(lock).toEqual({
      version: 3,
      skills: {
        "find-skills": {
          source: "vercel-labs/skills",
          sourceType: "github",
          sourceUrl: "https://github.com/vercel-labs/skills.git",
          skillFolderHash: "vercel-specific-hash",
        },
      },
    });

    const clawSkillDir = path.join(sandbox.sandboxRoot, "claw-skill");
    await fs.mkdir(path.join(clawSkillDir, ".clawhub"), { recursive: true });
    await fs.writeFile(
      path.join(clawSkillDir, ".clawhub", "origin.json"),
      JSON.stringify({
        slug: "find-skills",
        registry: "clawhub",
        installedVersion: "1.2.0",
      }),
      "utf8",
    );
    const origin = await readClawHubOriginMetadata(clawSkillDir);
    expect(origin).toEqual({
      slug: "find-skills",
      registry: "clawhub",
      installedVersion: "1.2.0",
      upstreamLocator: "clawhub:find-skills",
      label: "find-skills",
    });
  });

  test("detects third-party plugin roots and shared git repo / worktree roots while excluding shared agent roots", async () => {
    expect(
      detectPluginRootProvenance(["/Users/demo/.cursor/extensions/acme.pack-1.0.0/skills/alpha"]),
    ).toEqual({
      groupKey: "plugin:cursor:acme.pack-1.0.0",
      label: "acme.pack-1.0.0",
      pluginRoot: "/Users/demo/.cursor/extensions/acme.pack-1.0.0",
    });

    expect(
      detectPluginRootProvenance(["/Users/demo/.claude/plugins/cache/official/superpowers/skills/tdd"]),
    ).toEqual({
      groupKey: "plugin:claude-cache:official/superpowers",
      label: "official/superpowers",
      pluginRoot: "/Users/demo/.claude/plugins/cache/official/superpowers",
    });

    // Standard .git directory
    const gitRepo = path.join(sandbox.sandboxRoot, "team-skills");
    await fs.mkdir(path.join(gitRepo, ".git"), { recursive: true });
    await fs.writeFile(
      path.join(gitRepo, ".git", "config"),
      '[remote "origin"]\n\turl = https://github.com/acme/team-skills.git\n',
      "utf8",
    );
    const skillInRepo = path.join(gitRepo, "skills", "alpha");
    await fs.mkdir(skillInRepo, { recursive: true });
    const repoProvenance = await detectGitRepoRootProvenance(skillInRepo);
    expect(repoProvenance).toEqual({
      repoRoot: await fs.realpath(gitRepo),
      remoteUrl: "https://github.com/acme/team-skills.git",
    });

    // Linked git worktree (.git file pointing to gitdir with commondir)
    const worktreeRoot = path.join(sandbox.sandboxRoot, "team-skills-wt");
    const worktreeGitDir = path.join(gitRepo, ".git", "worktrees", "wt-1");
    await fs.mkdir(worktreeGitDir, { recursive: true });
    await fs.writeFile(path.join(worktreeGitDir, "commondir"), "../..\n", "utf8");
    await fs.mkdir(path.join(worktreeRoot, "skills", "beta"), { recursive: true });
    await fs.writeFile(path.join(worktreeRoot, ".git"), `gitdir: ${worktreeGitDir}\n`, "utf8");
    const wtProvenance = await detectGitRepoRootProvenance(path.join(worktreeRoot, "skills", "beta"));
    expect(wtProvenance).toEqual({
      repoRoot: await fs.realpath(worktreeRoot),
      remoteUrl: "https://github.com/acme/team-skills.git",
    });

    // Shared agent root (~/.agents/skills) must be excluded even if parent has .git
    const fakeHome = path.join(sandbox.sandboxRoot, "home-with-git");
    await fs.mkdir(path.join(fakeHome, ".git"), { recursive: true });
    const sharedAgentSkill = path.join(fakeHome, ".agents", "skills", "wild");
    await fs.mkdir(sharedAgentSkill, { recursive: true });
    const excludedProvenance = await detectGitRepoRootProvenance(sharedAgentSkill, { homeDir: fakeHome });
    expect(excludedProvenance).toBeUndefined();
  });
});
