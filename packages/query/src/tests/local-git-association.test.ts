import { execFile } from "node:child_process";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import {
  normalizeGitRepoIdentity,
  detectLocalGitAssociations,
  findMatchingSkillSubpathInCheckout,
} from "@skill-flow/core-engine/services/local-git-association-service";
import {
  buildSkillPrivateNoteKey,
  buildSourcePrivateNoteKey,
  DesktopWorkspaceStore,
} from "@skill-flow/storage/desktop-workspace-store";
import { SkillFlowApp } from "../runtime.js";

const execFileAsync = promisify(execFile);

async function runGit(cwd: string, args: string[]) {
  await execFileAsync("git", args, {
    cwd,
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: "VintLin",
      GIT_AUTHOR_EMAIL: "vintlin@example.com",
      GIT_COMMITTER_NAME: "VintLin",
      GIT_COMMITTER_EMAIL: "vintlin@example.com",
    },
  });
}

async function createGitSkillRepo(
  parentDir: string,
  name: string,
  files: Record<string, string>,
  remoteUrl?: string,
): Promise<string> {
  const repoDir = path.join(parentDir, name);
  await fs.mkdir(repoDir, { recursive: true });
  await runGit(repoDir, ["init"]);
  for (const [relPath, content] of Object.entries(files)) {
    const absPath = path.join(repoDir, relPath);
    await fs.mkdir(path.dirname(absPath), { recursive: true });
    await fs.writeFile(absPath, content, "utf8");
  }
  await runGit(repoDir, ["add", "."]);
  await runGit(repoDir, ["commit", "-m", "initial"]);
  if (remoteUrl) {
    await runGit(repoDir, ["remote", "add", "origin", remoteUrl]);
  }
  return repoDir;
}

describe("local-to-git provenance detection and conversion", () => {
  let sandboxRoot: string;
  let stateRoot: string;
  let fakeHome: string;
  let previousStateRoot: string | undefined;
  let previousHome: string | undefined;
  let previousCodexTarget: string | undefined;
  let previousClaudeTarget: string | undefined;

  beforeEach(async () => {
    sandboxRoot = await fs.mkdtemp(path.join(os.tmpdir(), "sf-local-git-assoc-"));
    stateRoot = path.join(sandboxRoot, "state");
    fakeHome = path.join(sandboxRoot, "home");
    const codexTarget = path.join(fakeHome, ".codex", "skills");
    const claudeTarget = path.join(fakeHome, ".claude", "skills");
    await fs.mkdir(stateRoot, { recursive: true });
    await fs.mkdir(codexTarget, { recursive: true });
    await fs.mkdir(claudeTarget, { recursive: true });
    previousStateRoot = process.env.SKILL_FLOW_STATE_ROOT;
    previousHome = process.env.HOME;
    previousCodexTarget = process.env.SKILL_FLOW_TARGET_CODEX;
    previousClaudeTarget = process.env.SKILL_FLOW_TARGET_CLAUDE_CODE;
    process.env.SKILL_FLOW_STATE_ROOT = stateRoot;
    process.env.HOME = fakeHome;
    process.env.SKILL_FLOW_TARGET_CODEX = codexTarget;
    process.env.SKILL_FLOW_TARGET_CLAUDE_CODE = claudeTarget;
  });

  afterEach(async () => {
    if (previousStateRoot === undefined) delete process.env.SKILL_FLOW_STATE_ROOT;
    else process.env.SKILL_FLOW_STATE_ROOT = previousStateRoot;
    if (previousHome === undefined) delete process.env.HOME;
    else process.env.HOME = previousHome;
    if (previousCodexTarget === undefined) delete process.env.SKILL_FLOW_TARGET_CODEX;
    else process.env.SKILL_FLOW_TARGET_CODEX = previousCodexTarget;
    if (previousClaudeTarget === undefined) delete process.env.SKILL_FLOW_TARGET_CLAUDE_CODE;
    else process.env.SKILL_FLOW_TARGET_CLAUDE_CODE = previousClaudeTarget;
    await fs.rm(sandboxRoot, { recursive: true, force: true });
  });

  test("normalizeGitRepoIdentity normalizes URLs, SSH, shorthand and rejects local/credential URLs", () => {
    expect(normalizeGitRepoIdentity("https://github.com/actionbook/actionbook.git")?.canonicalRepo).toBe(
      "actionbook/actionbook",
    );
    expect(normalizeGitRepoIdentity("git@github.com:trycua/cua.git")?.canonicalRepo).toBe("trycua/cua");
    expect(normalizeGitRepoIdentity("github:vintlin/vint-drop")?.canonicalRepo).toBe("vintlin/vint-drop");
    expect(normalizeGitRepoIdentity("https://github.com/trycua/cua/tree/main/libs/cua-driver")?.canonicalRepo).toBe(
      "trycua/cua",
    );
    expect(normalizeGitRepoIdentity("https://github.com/trycua/cua/tree/main/libs/cua-driver/rust")?.requestedPath).toBe(
      "libs/cua-driver/rust",
    );
    expect(normalizeGitRepoIdentity("https://github.com/trycua/cua/tree/main/libs/cua-driver/rust")?.gitLocator).toBe(
      "https://github.com/trycua/cua/tree/main/libs/cua-driver/rust",
    );
    expect(normalizeGitRepoIdentity("/Users/Vint/local-skill")).toBeUndefined();
    expect(normalizeGitRepoIdentity("https://user:token@github.com/acme/private.git")).toBeUndefined();
    expect(normalizeGitRepoIdentity("https://github.com/features/actions")).toBeUndefined();
  });

  test("detects all 4 signals, groups multi-skill lock entries, and ignores uncorroborated same-name skills", async () => {
    const app = new SkillFlowApp();

    // 1. Existing installed git source (vintlin/vint-drop + anthropics/skills)
    const vintRepo = await createGitSkillRepo(sandboxRoot, "upstream-vint-drop", {
      "SKILL.md": "---\nname: vint-drop\ndescription: Drop files\n---\n# vint-drop\n",
    });
    const anthropicRepo = await createGitSkillRepo(sandboxRoot, "upstream-anthropic", {
      "skills/pdf/SKILL.md": "---\nname: pdf\ndescription: Official Anthropic PDF skill\n---\n# pdf\n",
    });

    // Seed manifest/lock via app.addSource then rewrite git locators to GitHub URLs in manifest for testing
    const addVint = await app.addSource(vintRepo, { project: false, sourceIdOverride: "vintlin-vint-drop" });
    expect(addVint.ok).toBe(true);
    const addAnthropic = await app.addSource(anthropicRepo, { project: false, sourceIdOverride: "anthropics-skills" });
    expect(addAnthropic.ok).toBe(true);

    // 2. Local skills:
    // (a) 2 local skills referenced by ~/.agents/.skill-lock.json -> same repo actionbook/actionbook
    const actionbookDir = path.join(sandboxRoot, "local-actionbook");
    const extractDir = path.join(sandboxRoot, "local-extract");
    await fs.mkdir(actionbookDir, { recursive: true });
    await fs.mkdir(extractDir, { recursive: true });
    await fs.writeFile(path.join(actionbookDir, "SKILL.md"), "---\nname: actionbook\ndescription: Browser\n---\n# actionbook\n");
    await fs.writeFile(path.join(extractDir, "SKILL.md"), "---\nname: extract\ndescription: Extract\n---\n# extract\n");

    await fs.mkdir(path.join(fakeHome, ".agents"), { recursive: true });
    await fs.writeFile(
      path.join(fakeHome, ".agents", ".skill-lock.json"),
      JSON.stringify({
        version: 3,
        skills: {
          actionbook: {
            source: "actionbook/actionbook",
            sourceType: "github",
            sourceUrl: "https://github.com/actionbook/actionbook.git",
          },
          extract: {
            source: "actionbook/actionbook",
            sourceType: "github",
            sourceUrl: "https://github.com/actionbook/actionbook.git",
          },
        },
      }),
      "utf8",
    );

    // (b) Local skill with .git remote origin
    const remoteLocalDir = await createGitSkillRepo(
      sandboxRoot,
      "local-with-remote",
      { "SKILL.md": "---\nname: my-tool\ndescription: Tool\n---\n# my-tool\n" },
      "https://github.com/acme/my-tool.git",
    );

    // (c) Local skill matching vintlin/vint-drop by name + LICENSE author corroboration (with local edit!)
    const localVintDir = path.join(sandboxRoot, "006-vint-drop");
    await fs.mkdir(localVintDir, { recursive: true });
    await fs.writeFile(path.join(localVintDir, "SKILL.md"), "---\nname: vint-drop\ndescription: Local edited drop\n---\n# vint-drop local\n");
    await fs.writeFile(path.join(localVintDir, "LICENSE"), "MIT License\nCopyright (c) 2026 VintLin\n");

    // (d) Local skill with README GitHub URL referencing skill name (cua-driver -> trycua/cua)
    const cuaDir = path.join(sandboxRoot, "cua-driver");
    await fs.mkdir(cuaDir, { recursive: true });
    await fs.writeFile(path.join(cuaDir, "SKILL.md"), "---\nname: cua-driver\ndescription: GUI\n---\n# cua-driver\n");
    await fs.writeFile(path.join(cuaDir, "README.md"), "# cua-driver\nSee [`cua-driver`](https://github.com/trycua/cua/tree/main/libs/cua-driver/rust)\n");

    // (e) Uncorroborated same-name local skill `pdf` (should NOT falsely match anthropics/skills)
    const codexPdfDir = path.join(sandboxRoot, "local-pdf");
    await fs.mkdir(codexPdfDir, { recursive: true });
    await fs.writeFile(path.join(codexPdfDir, "SKILL.md"), "---\nname: pdf\ndescription: Different PDF tool\n---\n# different pdf\n");

    await app.addSource(actionbookDir, { project: false, sourceIdOverride: "actionbook", localMode: "live" });
    await app.addSource(extractDir, { project: false, sourceIdOverride: "extract", localMode: "live" });
    await app.addSource(remoteLocalDir, { project: false, sourceIdOverride: "my-tool", localMode: "live" });
    await app.addSource(localVintDir, { project: false, sourceIdOverride: "006-vint-drop", localMode: "live" });
    await app.addSource(cuaDir, { project: false, sourceIdOverride: "cua-driver", localMode: "live" });
    await app.addSource(codexPdfDir, { project: false, sourceIdOverride: "pdf", localMode: "live" });

    // Patch manifest git sources to have github.com locators for provenance matching
    const manifestPath = path.join(stateRoot, "manifest.json");
    const manifestRaw = JSON.parse(await fs.readFile(manifestPath, "utf8"));
    for (const src of manifestRaw.sources) {
      if (src.id === "vintlin-vint-drop") {
        src.kind = "git";
        src.locator = "vintlin/vint-drop";
      }
      if (src.id === "anthropics-skills") {
        src.kind = "git";
        src.locator = "anthropics/skills";
      }
    }
    await fs.writeFile(manifestPath, JSON.stringify(manifestRaw, null, 2));

    const detected = await app.detectLocalGitAssociations({ homeDir: fakeHome });
    expect(detected.ok).toBe(true);
    if (!detected.ok) return;

    const byRepo = new Map(detected.data.groups.map((g) => [g.canonicalRepo, g]));

    // actionbook + extract grouped into ONE candidate group
    const actionbookGroup = byRepo.get("actionbook/actionbook");
    expect(actionbookGroup).toBeDefined();
    expect(actionbookGroup?.signalKind).toBe("agents-skill-lock");
    expect(actionbookGroup?.confidence).toBe("high");
    expect(actionbookGroup?.members.map((m) => m.sourceId)).toEqual(["actionbook", "extract"]);

    // git remote origin detected
    const acmeGroup = byRepo.get("acme/my-tool");
    expect(acmeGroup?.signalKind).toBe("git-remote");
    expect(acmeGroup?.confidence).toBe("high");

    // 006-vint-drop corroborated with existing installed vintlin/vint-drop and flagged as locally modified
    const vintGroup = byRepo.get("vintlin/vint-drop");
    expect(vintGroup?.existingGitSourceId).toBe("vintlin-vint-drop");
    expect(vintGroup?.signalKind).toBe("installed-git-match");
    expect(vintGroup?.members[0]?.localDiffersFromInstalled).toBe(true);

    // cua-driver extracted from README.md with monorepo subpath preserved
    const cuaGroup = byRepo.get("trycua/cua");
    expect(cuaGroup?.signalKind).toBe("skill-doc-url");
    expect(cuaGroup?.confidence).toBe("medium");
    expect(cuaGroup?.gitLocator).toBe("https://github.com/trycua/cua/tree/main/libs/cua-driver/rust");

    // Monorepo fallback scan finds nested skill even when top-level skills/ exists
    const fakeMonorepo = path.join(sandboxRoot, "fake-cua-monorepo");
    await fs.mkdir(path.join(fakeMonorepo, "skills", "other"), { recursive: true });
    await fs.writeFile(path.join(fakeMonorepo, "skills", "other", "SKILL.md"), "---\nname: other\n---\n");
    await fs.mkdir(path.join(fakeMonorepo, "libs", "cua-driver", "rust", "Skills", "cua-driver"), { recursive: true });
    await fs.writeFile(
      path.join(fakeMonorepo, "libs", "cua-driver", "rust", "Skills", "cua-driver", "SKILL.md"),
      "---\nname: cua-driver\n---\n",
    );
    const nestedPath = await findMatchingSkillSubpathInCheckout(
      fakeMonorepo,
      new Map([["cua-driver", ["cua-driver"]]]),
    );
    expect(nestedPath).toBe("libs/cua-driver/rust/Skills/cua-driver");

    // uncorroborated `pdf` must NOT falsely match anthropics/skills
    expect(byRepo.has("anthropics/skills")).toBe(false);
  });

  test("converts local source into existing Git source, merges bindings/tags/notes/pin, and rolls back on missing skill", async () => {
    const app = new SkillFlowApp();

    const upstreamRepo = await createGitSkillRepo(sandboxRoot, "upstream-pack", {
      "skills/alpha/SKILL.md": "---\nname: alpha\ndescription: Alpha skill\n---\n# alpha\n",
      "skills/beta/SKILL.md": "---\nname: beta\ndescription: Beta skill\n---\n# beta\n",
    });

    const addGit = await app.addSource(upstreamRepo, {
      project: false,
      sourceIdOverride: "acme-pack",
    });
    expect(addGit.ok).toBe(true);
    if (!addGit.ok) return;

    // Enable only `alpha` on codex initially
    const alphaLeaf = addGit.data.leafs.find((l) => l.linkName === "alpha")!;
    const betaLeaf = addGit.data.leafs.find((l) => l.linkName === "beta")!;
    const applyAlpha = await app.applyDraft("acme-pack", {
      enabledTargets: ["codex"],
      selectedLeafIds: [alphaLeaf.id],
    });
    expect(applyAlpha.ok).toBe(true);

    // Create a local source for `beta` enabled on `claude` with tag, private note, and pin
    const localBetaDir = path.join(sandboxRoot, "local-beta");
    await fs.mkdir(localBetaDir, { recursive: true });
    await fs.writeFile(
      path.join(localBetaDir, "SKILL.md"),
      "---\nname: beta\ndescription: Beta skill\n---\n# beta\n",
    );
    const addLocal = await app.addSource(localBetaDir, {
      project: false,
      sourceIdOverride: "local-beta",
      localMode: "copy",
    });
    expect(addLocal.ok).toBe(true);
    if (!addLocal.ok) return;
    const localBetaLeaf = addLocal.data.leafs[0]!;
    const applyLocal = await app.applyDraft("local-beta", {
      enabledTargets: ["claude-code"],
      selectedLeafIds: [localBetaLeaf.id],
    });
    expect(applyLocal.ok).toBe(true);
    await app.togglePinnedSource("local-beta");

    const workspaceStore = new DesktopWorkspaceStore(stateRoot);
    await workspaceStore.update((current) => ({
      ...current,
      groupTags: {
        ...current.groupTags,
        tagsByGroupKey: {
          ...current.groupTags.tagsByGroupKey,
          "source:local-beta": [{ title: "dev-tools", accentRawValue: "blue", tagId: "dev-tools" }],
        },
      },
      privateNotesByKey: {
        ...current.privateNotesByKey,
        [buildSourcePrivateNoteKey("local-beta")]: {
          text: "My beta group note",
          source: "user",
          updatedAt: "2026-12-28T08:00:00.000Z",
        },
        [buildSkillPrivateNoteKey("local-beta", localBetaLeaf.id)]: {
          text: "My beta skill note",
          source: "user",
          updatedAt: "2026-12-28T08:00:00.000Z",
        },
      },
    }));

    // Patch acme-pack manifest entry to kind: git so conversion sees it as an existing git source
    const manifestPath = path.join(stateRoot, "manifest.json");
    const manifestRaw = JSON.parse(await fs.readFile(manifestPath, "utf8"));
    for (const src of manifestRaw.sources) {
      if (src.id === "acme-pack") {
        src.kind = "git";
        src.locator = "acme/pack";
      }
    }
    await fs.writeFile(manifestPath, JSON.stringify(manifestRaw, null, 2));

    // Also test safety: converting an unmatched local skill fails cleanly without deleting it
    const unmatchedDir = path.join(sandboxRoot, "local-gamma");
    await fs.mkdir(unmatchedDir, { recursive: true });
    await fs.writeFile(path.join(unmatchedDir, "SKILL.md"), "---\nname: gamma\ndescription: Gamma\n---\n# gamma\n");
    await app.addSource(unmatchedDir, { project: false, sourceIdOverride: "local-gamma", localMode: "copy" });

    const failedConvert = await app.convertLocalSourcesToGit({
      gitLocator: "acme/pack",
      localSourceIds: ["local-gamma"],
      existingGitSourceId: "acme-pack",
    });
    expect(failedConvert.ok).toBe(false);
    if (!failedConvert.ok) {
      expect(failedConvert.errors[0]?.code).toBe("LOCAL_GIT_SKILL_NOT_FOUND");
    }

    // Now convert local-beta into existing acme-pack
    const converted = await app.convertLocalSourcesToGit({
      gitLocator: "acme/pack",
      localSourceIds: ["local-beta"],
      existingGitSourceId: "acme-pack",
    });
    if (!converted.ok) {
      throw new Error(`convert failed: ${JSON.stringify(converted.errors)}`);
    }
    expect(converted.ok).toBe(true);

    expect(converted.data.targetSourceId).toBe("acme-pack");
    expect(converted.data.createdNewGitSource).toBe(false);
    expect(converted.data.mergedLocalSourceIds).toEqual(["local-beta"]);
    expect(converted.data.migratedTagCount).toBe(1);
    expect(converted.data.migratedNoteCount).toBe(2);

    // Verify old local-beta is gone, local-gamma untouched, acme-pack has BOTH alpha & beta selected and pinned
    const updatedManifest = JSON.parse(await fs.readFile(manifestPath, "utf8"));
    expect(updatedManifest.sources.some((s: { id: string }) => s.id === "local-beta")).toBe(false);
    expect(updatedManifest.sources.some((s: { id: string }) => s.id === "local-gamma")).toBe(true);
    const binding = updatedManifest.bindings["acme-pack"];
    if (binding.selectionMode === "all") {
      expect(binding.selectionMode).toBe("all");
    } else {
      expect(binding.selectedLeafIds).toContain(alphaLeaf.id);
      expect(binding.selectedLeafIds).toContain(betaLeaf.id);
    }
    const updatedLock = JSON.parse(await fs.readFile(path.join(stateRoot, "lock.json"), "utf8"));
    const activeProjections = updatedLock.projections.filter(
      (p: { sourceId: string; status: string }) => p.sourceId === "acme-pack" && p.status === "active",
    );
    expect(
      activeProjections.some(
        (p: { leafId: string; target: string }) => p.leafId === alphaLeaf.id && p.target === "codex",
      ),
    ).toBe(true);
    expect(
      activeProjections.some(
        (p: { leafId: string; target: string }) => p.leafId === betaLeaf.id && p.target === "claude-code",
      ),
    ).toBe(true);

    // Verify tags & notes migrated to acme-pack and removed from local-beta
    const workspaceAfter = await workspaceStore.readReadonly();
    expect(workspaceAfter?.groupTags.tagsByGroupKey["source:local-beta"]).toBeUndefined();
    expect(workspaceAfter?.groupTags.tagsByGroupKey["source:acme-pack"]?.map((t) => t.title)).toContain("dev-tools");
    expect(workspaceAfter?.privateNotesByKey[buildSourcePrivateNoteKey("acme-pack")]?.text).toBe("My beta group note");
    expect(workspaceAfter?.privateNotesByKey[buildSkillPrivateNoteKey("acme-pack", betaLeaf.id)]?.text).toBe(
      "My beta skill note",
    );
  });
});
