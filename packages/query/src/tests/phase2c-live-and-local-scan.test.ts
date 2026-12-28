import { createHash } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { afterEach, describe, expect, test, vi } from "vitest";
import { DesktopWorkspaceStore } from "@skill-flow/storage/desktop-workspace-store";
import { StateStore } from "@skill-flow/storage/state-store";
import { DeploymentReconciler } from "../deployment-reconciler.js";
import { SkillFlowApp, recommendLocalMode } from "../runtime.js";
import { createRepo, pathExists, skillDoc, useSkillFlowSandbox, writeRepoFiles } from "./test-helpers.js";

describe.sequential("Phase 2C live source safety, local scan 5-step pipeline, and transactional absorb", () => {
  const sandbox = useSkillFlowSandbox();

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllEnvs();
  });

  test("recommendLocalMode recommends copy for temporary/download/volume paths and live for workspaces", () => {
    const fakeHome = "/Users/tester";
    expect(recommendLocalMode("~/Downloads/my-skills", fakeHome)).toBe("copy");
    expect(recommendLocalMode("/Users/tester/Downloads/pack", fakeHome)).toBe("copy");
    expect(recommendLocalMode("/tmp/scratch-skill", fakeHome)).toBe("copy");
    expect(recommendLocalMode("/var/folders/ab/cd/T/skill", fakeHome)).toBe("copy");
    expect(recommendLocalMode("/Volumes/ExternalSSD/skills", fakeHome)).toBe("copy");
    expect(recommendLocalMode("~/Projects/my-skills", fakeHome)).toBe("live");
    expect(recommendLocalMode("/Users/tester/Home/005_Skills", fakeHome)).toBe("live");
  });

  test("missing live source is NOT pruned by bootstrapWorkspaceState and recovers via path return or relocateLocalSource", async () => {
    const workspaceDir = path.join(sandbox.sandboxRoot, "my-live-workspace");
    await writeRepoFiles(workspaceDir, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha live skill."),
      "skills/beta/SKILL.md": skillDoc("beta", "Beta live skill."),
      "skills/gamma/SKILL.md": skillDoc("gamma", "Gamma live skill."),
    });
    const relocatedDir = path.join(sandbox.sandboxRoot, "my-live-workspace-moved");
    await writeRepoFiles(relocatedDir, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha relocated live skill."),
    });

    const app = new SkillFlowApp();
    const added = await app.addSource(workspaceDir, {
      sourceIdOverride: "live-ws",
      localMode: "live",
      project: false,
    });
    expect(added.ok).toBe(true);
    if (!added.ok) return;

    const applied = await app.applyDraft("live-ws", {
      selectedLeafIds: ["live-ws:skills/alpha", "live-ws:skills/beta"],
      enabledTargets: ["codex"],
      directLeafIdsByTarget: { codex: ["live-ws:skills/alpha"] },
    });
    expect(applied.ok).toBe(true);
    const codexAlphaLink = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "alpha");
    expect(await pathExists(codexAlphaLink)).toBe(true);

    // Simulate missing live directory (e.g. unmounted or moved on disk)
    const parkedDir = path.join(sandbox.sandboxRoot, "parked-live-workspace");
    await fs.rename(workspaceDir, parkedDir);

    const bootMissing = await app.configCoordinator.bootstrapWorkspaceState();
    expect(bootMissing.ok).toBe(true);
    if (!bootMissing.ok) return;

    // Live source must NOT be pruned, bindings and projections must be preserved
    expect(bootMissing.warnings.map((w) => w.code)).toContain("LIVE_SOURCE_PATH_MISSING");
    const stateAfterMissing = await new StateStore(app.store.rootPath).readState();
    expect(stateAfterMissing.manifest.sources.some((s) => s.id === "live-ws")).toBe(true);
    expect(stateAfterMissing.manifest.bindings["live-ws"]?.enabledTargets).toEqual(["codex"]);
    expect(stateAfterMissing.manifest.bindings["live-ws"]?.selectedLeafIds).toEqual([
      "live-ws:skills/alpha",
      "live-ws:skills/beta",
    ]);
    expect(stateAfterMissing.lockFile.sources["live-ws"]?.availability).toBe("missing");
    expect(await pathExists(codexAlphaLink)).toBe(true);

    const missingSummary = bootMissing.data.summaries.find((s) => s.source.id === "live-ws");
    expect(missingSummary?.health).toBe("BLOCKED");
    expect(missingSummary?.healthReason).toBe("local source directory missing");
    expect(missingSummary?.source.localMode).toBe("live");
    expect(missingSummary?.lock?.availability).toBe("missing");

    // When directory returns at original path, bootstrap restores availability to "available"
    await fs.rename(parkedDir, workspaceDir);
    const bootReturned = await app.configCoordinator.bootstrapWorkspaceState();
    expect(bootReturned.ok).toBe(true);
    if (!bootReturned.ok) return;
    const stateReturned = await new StateStore(app.store.rootPath).readState();
    expect(stateReturned.lockFile.sources["live-ws"]?.availability).toBe("available");

    // Move again and recover via relocateLocalSource
    await fs.rm(workspaceDir, { recursive: true, force: true });
    await app.configCoordinator.bootstrapWorkspaceState();

    const relocated = await app.relocateLocalSource("live-ws", relocatedDir);
    expect(relocated.ok).toBe(true);
    if (!relocated.ok) return;
    expect(relocated.data.availability).toBe("available");
    expect(relocated.data.localPath).toBe(await fs.realpath(relocatedDir));
    expect(relocated.data.preservedSelectedLeafIds).toEqual(["live-ws:skills/alpha"]);
    expect(relocated.data.droppedSelectedLeafIds).toEqual(["live-ws:skills/beta"]);

    // Codex symlink now points to the relocated alpha leaf directory
    const linkTarget = await fs.readlink(codexAlphaLink);
    expect(path.resolve(linkTarget)).toBe(path.join(await fs.realpath(relocatedDir), "skills", "alpha"));
    const stateRelocated = await new StateStore(app.store.rootPath).readState();
    expect(stateRelocated.manifest.bindings["live-ws"]?.directLeafIdsByTarget).toEqual({
      codex: ["live-ws:skills/alpha"],
    });
  });

  test("saving a copied document keeps deep workspace leaves and normalized link names", async () => {
    const repo = path.join(sandbox.sandboxRoot, "copy-workspace");
    const content = skillDoc("normalized-name", "Original description.");
    await writeRepoFiles(repo, {
      "packs/deep/Folder One/SKILL.md": content,
      "other/nested/Folder Two/SKILL.md": skillDoc("other-name", "Other skill."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repo, { localMode: "copy", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) return;
    const sourceId = added.data.manifest.id;
    const result = await app.saveSkillDocument({
      sourceId, leafId: sourceId + ":packs/deep/Folder One", relativePath: "packs/deep/Folder One/SKILL.md",
      openedContentHash: createHash("sha256").update(content).digest("hex"),
      content: skillDoc("normalized-name", "Edited description."),
    });
    expect(result).toMatchObject({ ok: true });
    const { lockFile } = await new StateStore(sandbox.stateRoot).readState();
    expect(lockFile.leafInventory.map(leaf => leaf.linkName).sort()).toEqual(["normalized-name", "other-name"]);
  });

  test("saveSkillDocument rejects live local sources with LIVE_SOURCE_READONLY", async () => {
    const workspaceDir = path.join(sandbox.sandboxRoot, "readonly-live-ws");
    await writeRepoFiles(workspaceDir, {
      "alpha/SKILL.md": skillDoc("alpha", "Original live doc."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(workspaceDir, {
      sourceIdOverride: "readonly-live",
      localMode: "live",
      project: false,
    });
    expect(added.ok).toBe(true);
    if (!added.ok) return;

    const saved = await app.saveSkillDocument({
      sourceId: "readonly-live",
      leafId: "readonly-live:alpha",
      relativePath: "alpha/SKILL.md",
      openedContentHash: "any-hash",
      content: skillDoc("alpha", "Attempted inline edit."),
    });

    expect(saved.ok).toBe(false);
    if (!saved.ok) {
      expect(saved.errors[0]?.code).toBe("LIVE_SOURCE_READONLY");
    }
  });

  test("previewImportSource propagates duplicateLeafs and prepare/commit supports live localMode", async () => {
    const workspaceDir = path.join(sandbox.sandboxRoot, "dup-live-ws");
    await writeRepoFiles(workspaceDir, {
      "skills/review/SKILL.md": skillDoc("review", "Primary review skill."),
      "extra/review/SKILL.md": skillDoc("review", "Duplicate review skill."),
    });

    const app = new SkillFlowApp();
    const preview = await app.previewImportSource(workspaceDir, false, { localMode: "live" });
    expect(preview.ok).toBe(true);
    if (!preview.ok || preview.data.status !== "ready") return;
    expect(preview.data.duplicateLeafs).toEqual([
      { path: "extra/review", keptPath: "skills/review" },
    ]);

    const prepared = await app.prepareImportSource(workspaceDir, { localMode: "live" });
    expect(prepared.ok).toBe(true);
    if (!prepared.ok || prepared.data.status !== "ready") return;

    const committed = await app.commitPreparedImportSource(
      prepared.data.preparationId,
      {
        selectedSkills: preview.data.selectedSkills,
        enabledTargets: ["codex"],
        localMode: "live",
      },
    );
    expect(committed.ok).toBe(true);
    if (!committed.ok || committed.data.status !== "ready") return;

    const state = await new StateStore(app.store.rootPath).readState();
    const source = state.manifest.sources.find((s) => s.id === committed.data.sourceId);
    const lock = state.lockFile.sources[committed.data.sourceId];
    expect(source?.localMode).toBe("live");
    expect(lock?.localMode).toBe("live");
    expect(lock?.localPath).toBe(await fs.realpath(workspaceDir));
    expect(lock?.duplicateLeafs).toEqual([
      { path: "extra/review", keptPath: "skills/review" },
    ]);
    // User workspace directory was never moved or copied into ~/.skillflow/source/local/
    expect(await pathExists(workspaceDir)).toBe(true);
  });

  test("restoreCollectionSources protects frozen copy when hidden origin is missing unless force=true", async () => {
    const alphaRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha."),
    });
    const betaRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/beta/SKILL.md": skillDoc("beta", "Beta."),
    });
    const app = new SkillFlowApp();
    await app.addSource(alphaRepo, { sourceIdOverride: "alpha", project: false });
    await app.addSource(betaRepo, { sourceIdOverride: "beta", project: false });
    await app.applyDraft("alpha", { selectedLeafIds: ["alpha:skills/alpha"], enabledTargets: ["codex"] });
    await app.applyDraft("beta", { selectedLeafIds: ["beta:skills/beta"], enabledTargets: ["cursor"] });

    // 1. Create collection (no hiddenSourceIds) emits structured warning and preserves frozen copy
    const created = await app.createCollection({
      displayName: "Created Snapshot",
      skills: [{ sourceId: "alpha", leafId: "alpha:skills/alpha" }],
      enabledTargets: ["codex"],
    });
    expect(created.ok).toBe(true);
    if (!created.ok) return;
    const createRestore = await app.restoreCollectionSources(created.data.group.id);
    expect(createRestore.ok).toBe(false);
    expect(createRestore.errors[0]?.code).toBe("COLLECTION_RESTORE_UNAVAILABLE");
    expect(createRestore.warnings.map((w) => w.code)).toContain("COLLECTION_CREATE_NO_HIDDEN_SOURCES");

    // 2. Merge collection with missing origin refuses without force=true
    const merged = await app.mergeGroups({
      displayName: "Merged Stack",
      sourceIds: ["alpha", "beta"],
      enabledTargets: ["codex"],
    });
    expect(merged.ok).toBe(true);
    if (!merged.ok) return;

    const stateBefore = await new StateStore(app.store.rootPath).readState();
    const betaCheckout = stateBefore.lockFile.sources.beta!.localPath;
    await fs.rm(betaCheckout, { recursive: true, force: true });

    const blocked = await app.restoreCollectionSources(merged.data.group.id);
    expect(blocked.ok).toBe(false);
    expect(blocked.errors[0]?.code).toBe("COLLECTION_ORIGIN_MISSING");
    // Frozen collection snapshot was NOT destroyed
    const stateStillSafe = await new StateStore(app.store.rootPath).readState();
    expect(stateStillSafe.collections.collections[merged.data.group.id]).toBeDefined();
    expect(await pathExists(stateStillSafe.lockFile.sources[merged.data.group.id]!.localPath)).toBe(true);

    // 3. Explicit force=true unpacks available origin and reports missingOriginSourceIds
    const forced = await app.restoreCollectionSources(merged.data.group.id, { force: true });
    expect(forced.ok).toBe(true);
    if (!forced.ok) return;
    expect(forced.data.restoredSourceIds).toEqual(["alpha"]);
    expect(forced.data.skippedSourceIds).toEqual(["beta"]);
    expect(forced.data.missingOriginSourceIds).toEqual(["beta"]);
    expect(forced.warnings.map((w) => w.code)).toContain("COLLECTION_RESTORE_FORCED_WITH_MISSING_ORIGINS");
  });

  test("5-step local scan groups L1 exact/drift, L2 .skill-lock.json v3, L3 git repo & worktree, and L5 unsorted without false version-conflict", async () => {
    const fakeHome = path.join(sandbox.sandboxRoot, "scan-home");
    await fs.mkdir(path.join(fakeHome, ".agents"), { recursive: true });
    vi.stubEnv("HOME", fakeHome);

    const app = new SkillFlowApp();

    // Setup installed multi-skill source (mattpocock-skills)
    const mattpocockRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/tdd/SKILL.md": skillDoc("tdd", "Red green refactor."),
      "skills/grill-me/SKILL.md": skillDoc("grill-me", "Stress test design."),
    });
    const added = await app.addSource(mattpocockRepo, {
      sourceIdOverride: "mattpocock-skills",
      displayNameOverride: "mattpocock-skills",
      project: false,
    });
    expect(added.ok).toBe(true);

    // L1 exact copy in Claude + L1 name-drift copy in Cursor
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CLAUDE_CODE!, "tdd"), {
      "SKILL.md": skillDoc("tdd", "Red green refactor."),
    });
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CURSOR!, "grill-me"), {
      "SKILL.md": skillDoc("grill-me", "Locally edited grill-me."),
    });

    // L2 ~/.agents/.skill-lock.json v3 grouping (2 distinct skills sharing same source)
    await fs.writeFile(
      path.join(fakeHome, ".agents", ".skill-lock.json"),
      JSON.stringify({
        version: 3,
        skills: {
          "react-best": {
            source: "vercel-labs/agent-skills",
            sourceType: "github",
            sourceUrl: "https://github.com/vercel-labs/agent-skills.git",
            skillFolderHash: "non-matching-vercel-hash-1",
          },
          "deploy-check": {
            source: "vercel-labs/agent-skills",
            sourceType: "github",
            sourceUrl: "https://github.com/vercel-labs/agent-skills.git",
            skillFolderHash: "non-matching-vercel-hash-2",
          },
        },
      }),
      "utf8",
    );
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "react-best"), {
      "SKILL.md": skillDoc("react-best", "React best practices."),
    });
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "deploy-check"), {
      "SKILL.md": skillDoc("deploy-check", "Deploy checklist."),
    });

    // L3 shared .git repo root (2 distinct skills symlinked into Codex) + linked worktree (.git file)
    const sharedGitRepo = path.join(sandbox.sandboxRoot, "my-git-pack");
    await fs.mkdir(path.join(sharedGitRepo, ".git"), { recursive: true });
    await fs.writeFile(
      path.join(sharedGitRepo, ".git", "config"),
      '[remote "origin"]\n\turl = https://github.com/acme/my-git-pack.git\n',
      "utf8",
    );
    const gitSkillA = path.join(sharedGitRepo, "skills", "git-a");
    const gitSkillB = path.join(sharedGitRepo, "skills", "git-b");
    await writeRepoFiles(gitSkillA, { "SKILL.md": skillDoc("git-a", "Git skill A.") });
    await writeRepoFiles(gitSkillB, { "SKILL.md": skillDoc("git-b", "Git skill B.") });
    await fs.symlink(gitSkillA, path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "git-a"), "junction");
    await fs.symlink(gitSkillB, path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "git-b"), "junction");

    const worktreeRoot = path.join(sandbox.sandboxRoot, "my-git-pack-wt");
    const wtGitDir = path.join(sharedGitRepo, ".git", "worktrees", "feature");
    await fs.mkdir(wtGitDir, { recursive: true });
    await fs.writeFile(path.join(wtGitDir, "commondir"), "../..\n", "utf8");
    await fs.mkdir(worktreeRoot, { recursive: true });
    await fs.writeFile(path.join(worktreeRoot, ".git"), `gitdir: ${wtGitDir}\n`, "utf8");
    const wtSkill = path.join(worktreeRoot, "skills", "wt-skill");
    await writeRepoFiles(wtSkill, { "SKILL.md": skillDoc("wt-skill", "Worktree skill.") });
    await fs.symlink(wtSkill, path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "wt-skill"), "junction");

    // L5 ungrouped wild skills (2 distinct skills -> 1 Local Skills group, NOT version-conflict)
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "wild-one"), {
      "SKILL.md": skillDoc("wild-one", "Wild one."),
    });
    await writeRepoFiles(path.join(process.env.SKILL_FLOW_TARGET_CURSOR!, "wild-two"), {
      "SKILL.md": skillDoc("wild-two", "Wild two."),
    });

    const scan = await app.scanLocalImportGroups();
    expect(scan.ok).toBe(true);
    if (!scan.ok) return;

    const groups = scan.data.localScanGroups;

    // L1 merged card per installed source (preserving per-skill exact vs name-drift semantics!)
    const l1Merged = groups.find((g) => g.id === "local:installed:mattpocock-skills");
    expect(l1Merged).toMatchObject({
      title: "mattpocock-skills",
      status: "local-only",
      provenance: { tier: "L1-installed", matchedSourceId: "mattpocock-skills", matchKind: "name-drift" },
      commitStrategy: "link-to-installed",
    });
    const tddSkill = l1Merged?.skills.find((s) => s.id === "tdd");
    expect(tddSkill?.matchKind).toBe("exact");
    expect(tddSkill?.selectionRequired).toBe(false);
    expect(tddSkill?.variants[0]?.selectedByDefault).toBe(true);

    // L1 name-drift skill inside the same merged card (never auto-selected!)
    const driftSkill = l1Merged?.skills.find((s) => s.id !== "tdd");
    expect(driftSkill?.matchKind).toBe("name-drift");
    expect(driftSkill?.selectionRequired).toBe(true);
    expect(driftSkill?.variants[0]?.selectedByDefault).toBe(false);

    // L2 .skill-lock.json v3 (multi-skill group NOT falsely version-conflict!)
    const l2Group = groups.find((g) => g.provenance?.tier === "L2-installer");
    expect(l2Group).toMatchObject({
      status: "local-only",
      provenance: {
        tier: "L2-installer",
        label: "vercel-labs/agent-skills",
        upstreamLocator: "https://github.com/vercel-labs/agent-skills.git",
        installerKind: "agents-skill-lock",
      },
      commitStrategy: "group-source",
    });
    expect(l2Group?.skills.map((s) => s.id).sort()).toEqual(["deploy-check", "react-best"]);

    // L3 shared git repo (multi-skill group NOT falsely version-conflict!)
    const sharedGitRepoReal = await fs.realpath(sharedGitRepo);
    const l3Main = groups.find(
      (g) => g.provenance?.tier === "L3-git-root" && g.provenance.repoRoot === path.resolve(sharedGitRepoReal),
    );
    expect(l3Main).toMatchObject({
      status: "local-only",
      provenance: {
        tier: "L3-git-root",
        remoteUrl: "https://github.com/acme/my-git-pack.git",
      },
    });
    expect(l3Main?.skills.map((s) => s.id).sort()).toEqual(["git-a", "git-b"]);

    // L3 worktree (.git file)
    const worktreeRootReal = await fs.realpath(worktreeRoot);
    const l3Wt = groups.find(
      (g) => g.provenance?.tier === "L3-git-root" && g.provenance.repoRoot === path.resolve(worktreeRootReal),
    );
    expect(l3Wt).toMatchObject({
      status: "local-only",
      provenance: {
        tier: "L3-git-root",
        remoteUrl: "https://github.com/acme/my-git-pack.git",
      },
    });

    // L5 independent local skills get dedicated per-skill cards (no mixed catch-all soup!)
    const l5Groups = groups.filter((g) => g.provenance?.tier === "L5-unsorted");
    expect(l5Groups.map((g) => g.id).sort()).toEqual(["local:skill:wild-one", "local:skill:wild-two"]);
    for (const group of l5Groups) {
      expect(group).toMatchObject({
        status: "local-only",
        provenance: { tier: "L5-unsorted" },
        commitStrategy: "individual-sources-with-tag",
        autoTag: "local-imported",
      });
    }

    // Commit L5 skills as individual sources with autoTag
    const l5Absorb = await app.absorbLocalScanSkill({
      mode: "individual-sources-with-tag",
      autoTag: "local-imported",
      skills: l5Groups.flatMap((group) =>
        group.skills.map((skill) => ({
          skillPath: skill.variants[0]!.path,
          expectedContentHash: skill.variants[0]!.contentHash,
          displayName: skill.id,
        })),
      ),
      targetIds: ["codex"],
    });
    expect(l5Absorb.ok).toBe(true);
    if (!l5Absorb.ok) return;
    expect(l5Absorb.data.absorbedSources).toHaveLength(2);
    expect(l5Absorb.data.autoTag).toBe("local-imported");
    const uniqueSourceIds = new Set(l5Absorb.data.absorbedSources.map((s) => s.sourceId));
    expect(uniqueSourceIds.size).toBe(2);
    const workspacePrefs = await new DesktopWorkspaceStore(app.store.rootPath).read();
    for (const sourceId of uniqueSourceIds) {
      expect(workspacePrefs.groupTags.tagsByGroupKey[`source:${sourceId}`]?.map((t) => t.title))
        .toContain("local-imported");
    }
  });

  test("transactional absorb backs up real dirs, preserves external symlink targets, links to leaf.absolutePath, and recovers cleanly on failure", async () => {
    const app = new SkillFlowApp();

    // 1. Install a multi-skill source and absorb an unmanaged copy via L1 link-to-installed
    const packRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/tdd/SKILL.md": skillDoc("tdd", "TDD workflow."),
      "skills/qa/SKILL.md": skillDoc("qa", "QA workflow."),
    });
    const added = await app.addSource(packRepo, { sourceIdOverride: "dev-pack", project: false });
    expect(added.ok).toBe(true);
    if (!added.ok) return;

    const unmanagedDir = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "tdd");
    await writeRepoFiles(unmanagedDir, {
      "SKILL.md": skillDoc("tdd", "TDD workflow."),
    });
    const scan1 = await app.scanLocalImportGroups();
    expect(scan1.ok).toBe(true);
    if (!scan1.ok) return;
    const l1 = scan1.data.localScanGroups.find((g) => g.id === "local:installed:dev-pack");
    expect(l1).toBeDefined();
    const tddVariant = l1!.skills[0]!.variants[0]!;

    const linked = await app.absorbLocalScanSkill({
      mode: "link-to-installed",
      targetSourceId: "dev-pack",
      skills: [{
        skillPath: tddVariant.path,
        expectedContentHash: tddVariant.contentHash,
        displayName: "tdd",
        observedTargetPaths: [{
          target: "codex",
          rootPath: process.env.SKILL_FLOW_TARGET_CODEX!,
          targetPath: unmanagedDir,
        }],
      }],
      targetIds: ["codex"],
    });
    expect(linked.ok).toBe(true);
    if (!linked.ok) return;

    // Verified backup created in <stateRoot>/backups/ BEFORE replacement
    const backups = await app.backupStore.list();
    expect(backups.length).toBeGreaterThanOrEqual(1);
    expect(linked.data.absorbedSources[0]!.backupIds.length).toBe(1);

    // Codex symlink points to leaf.absolutePath (.../skills/tdd), NOT source.localPath
    const linkStats = await fs.lstat(unmanagedDir);
    expect(linkStats.isSymbolicLink()).toBe(true);
    const linkDest = await fs.readlink(unmanagedDir);
    expect(linkDest).toBe(linked.data.absorbedSources[0]!.leafPath);
    expect(linkDest).not.toBe(linked.data.absorbedSources[0]!.sourcePath);
    expect(linkDest.endsWith(path.join("skills", "tdd"))).toBe(true);

    // 2. Replacing an external symlink NEVER deletes the symlink's target directory
    const externalOrigin = path.join(sandbox.sandboxRoot, "external-symlink-origin", "my-linked");
    await writeRepoFiles(externalOrigin, {
      "SKILL.md": skillDoc("my-linked", "External symlink target."),
    });
    const externalSymlinkInCodex = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "my-linked");
    await fs.symlink(externalOrigin, externalSymlinkInCodex, "junction");

    const scan2 = await app.scanExternalCandidates();
    expect(scan2.ok).toBe(true);
    if (!scan2.ok) return;
    const symlinkCandidate = scan2.data.candidates.find((c) => c.displayName === "my-linked");
    expect(symlinkCandidate).toBeDefined();

    const migrated = await app.migrateExternalSkill({
      candidateId: symlinkCandidate!.candidateId,
      destination: "managed-source",
      targetIds: ["codex"],
      expectedContentHash: symlinkCandidate!.contentHash,
    });
    expect(migrated.ok).toBe(true);
    // Original symlink target directory is completely untouched!
    expect(await pathExists(path.join(externalOrigin, "SKILL.md"))).toBe(true);
    // Codex target is now a managed symlink pointing to the managed leaf
    expect((await fs.lstat(externalSymlinkInCodex)).isSymbolicLink()).toBe(true);
    expect(await fs.readlink(externalSymlinkInCodex)).toContain(app.store.rootPath);

    // 3. Simulated failure during absorb rolls back authority, target, AND preferences.targetStrategyOverrides!
    const rollbackTarget = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "rollback-skill");
    await writeRepoFiles(rollbackTarget, {
      "SKILL.md": skillDoc("rollback-skill", "Must survive failure."),
    });
    const scan3 = await app.scanExternalCandidates();
    expect(scan3.ok).toBe(true);
    if (!scan3.ok) return;
    const rollbackCandidate = scan3.data.candidates.find((c) => c.displayName === "rollback-skill");
    expect(rollbackCandidate).toBeDefined();

    const stateStore = (app as unknown as { stateStore: StateStore }).stateStore;
    const origWriteState = stateStore.writeState.bind(stateStore);
    let writeCalls = 0;
    const writeSpy = vi.spyOn(stateStore, "writeState").mockImplementation(async (nextState) => {
      writeCalls += 1;
      // Fail on the apply state write (second writeState: first is commitPreparedSource inside promote)
      if (writeCalls === 2) {
        throw new Error("Simulated crash during absorb apply");
      }
      return origWriteState(nextState);
    });

    const failed = await app.migrateExternalSkill({
      candidateId: rollbackCandidate!.candidateId,
      destination: "managed-source",
      targetIds: ["codex"],
      strategyByTarget: { codex: "copy" },
      expectedContentHash: rollbackCandidate!.contentHash,
    });
    writeSpy.mockRestore();

    expect(failed.ok).toBe(false);
    // Original unmanaged directory was restored cleanly
    const restoredStats = await fs.lstat(rollbackTarget);
    expect(restoredStats.isDirectory()).toBe(true);
    expect(restoredStats.isSymbolicLink()).toBe(false);
    expect(await fs.readFile(path.join(rollbackTarget, "SKILL.md"), "utf8")).toContain("Must survive failure.");

    // Authority & preferences.targetStrategyOverrides were NOT mutated
    const stateAfterRollback = await new StateStore(app.store.rootPath).readState();
    expect(stateAfterRollback.preferences.targetStrategyOverrides?.codex).toBeUndefined();
    expect(stateAfterRollback.manifest.sources.some((s) => s.displayName === "rollback-skill")).toBe(false);
  });

  test("failed drift attachment restores the original directory between clearing and projecting", async () => {
    const app = new SkillFlowApp();
    const repo = await createRepo(sandbox.sandboxRoot, { "demo/SKILL.md": skillDoc("demo", "Installed version.") });
    expect((await app.addSource(repo, { sourceIdOverride: "pack", project: false })).ok).toBe(true);
    const target = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "demo");
    const original = skillDoc("demo", "User changes.");
    await writeRepoFiles(target, { "SKILL.md": original });
    const scan = await app.scanLocalImportGroups();
    if (!scan.ok) throw new Error("Scan failed");
    const variant = scan.data.localScanGroups[0]!.skills[0]!.variants[0]!;
    const store = new StateStore(sandbox.stateRoot);
    const before = await store.readState();
    let cleared = false;
    vi.spyOn(DeploymentReconciler.prototype, "apply").mockImplementationOnce(async () => {
      cleared = !(await pathExists(target));
      throw new Error("Interrupted before projection");
    });
    const result = await app.absorbLocalScanSkill({
      candidateId: variant.candidateId!, expectedContentHash: variant.contentHash, targetIds: ["codex"],
      commitStrategy: "attach-existing", matchedSourceId: "pack", matchKind: "name-drift",
    });
    expect(result).toMatchObject({ ok: false, errors: [{ code: "PROTECTED_OPERATION_FAILED" }] });
    expect(cleared).toBe(true);
    expect(await fs.readFile(path.join(target, "SKILL.md"), "utf8")).toBe(original);
    expect(await store.readState()).toEqual(before);
  });

  test("transactional absorb handles shared target roots once and rejects stale contentHash", async () => {
    const sharedRoot = path.join(sandbox.targetsRoot, "shared-agents-skills");
    await fs.mkdir(sharedRoot, { recursive: true });
    vi.stubEnv("SKILL_FLOW_TARGET_CODEX", sharedRoot);
    vi.stubEnv("SKILL_FLOW_TARGET_GEMINI_CLI", sharedRoot);

    const sharedSkillDir = path.join(sharedRoot, "shared-skill");
    await writeRepoFiles(sharedSkillDir, {
      "SKILL.md": skillDoc("shared-skill", "Shared across codex and gemini-cli."),
    });

    const app = new SkillFlowApp();
    const scanned = await app.scanExternalCandidates();
    expect(scanned.ok).toBe(true);
    if (!scanned.ok) return;
    const candidate = scanned.data.candidates.find((c) => c.displayName === "shared-skill");
    expect(candidate).toBeDefined();

    // Stale hash check rejects before mutating anything
    const stale = await app.absorbLocalScanSkill({
      mode: "managed-source",
      skills: [{
        candidateId: candidate!.candidateId,
        skillPath: candidate!.path,
        expectedContentHash: "0000000000000000000000000000000000000000000000000000000000000000",
        displayName: "shared-skill",
      }],
      targetIds: ["codex", "gemini-cli"],
    });
    expect(stale.ok).toBe(false);
    if (!stale.ok) expect(stale.errors[0]?.code).toBe("CANDIDATE_STALE");

    // Valid absorb across both targets sharing the exact same physical root succeeds cleanly once
    const absorbed = await app.absorbLocalScanSkill({
      mode: "managed-source",
      skills: [{
        candidateId: candidate!.candidateId,
        skillPath: candidate!.path,
        expectedContentHash: candidate!.contentHash,
        displayName: "shared-skill",
        observedTargetPaths: candidate!.observedTargets.map(({ target, rootPath, targetPath }) => ({
          target,
          rootPath,
          targetPath,
        })),
      }],
      targetIds: ["codex", "gemini-cli"],
    });
    expect(absorbed.ok).toBe(true);
    if (!absorbed.ok) return;
    // Shared physical root was backed up ONCE
    expect(absorbed.data.absorbedSources[0]!.backupIds).toHaveLength(1);
    expect((await fs.lstat(sharedSkillDir)).isSymbolicLink()).toBe(true);
    expect(await fs.readlink(sharedSkillDir)).toBe(absorbed.data.absorbedSources[0]!.leafPath);
  });

  test("cleanup-only strategy backs up and removes overlapping external copy without enabling disabled agents", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "skills/find-skills/SKILL.md": skillDoc("find-skills", "Discover skills."),
    });
    const app = new SkillFlowApp();
    const added = await app.addSource(repo, {
      sourceIdOverride: "vercel-labs-skills",
      displayNameOverride: "skills",
      project: false,
    });
    expect(added.ok).toBe(true);

    // Leave the managed group disabled on codex (enabledTargets = []), while an unmanaged copy exists in codex
    const externalCopyDir = path.join(process.env.SKILL_FLOW_TARGET_CODEX!, "find-skills");
    await writeRepoFiles(externalCopyDir, {
      "SKILL.md": skillDoc("find-skills", "Discover skills."),
    });

    const scanned = await app.scanLocalImportGroups(undefined, false);
    expect(scanned.ok).toBe(true);
    if (!scanned.ok) return;
    const overlapGroup = scanned.data.localScanGroups.find((g) => g.id === "local:installed:vercel-labs-skills");
    expect(overlapGroup).toBeDefined();
    expect(overlapGroup?.provenance?.tier).toBe("L1-installed");
    const variant = overlapGroup!.skills[0]!.variants[0]!;

    const cleaned = await app.absorbLocalScanSkill({
      candidateId: variant.candidateId,
      expectedContentHash: variant.contentHash,
      targetIds: [],
      commitStrategy: "cleanup-only",
      matchedSourceId: "vercel-labs-skills",
      matchKind: "exact",
      sourcePath: variant.path,
    });
    expect(cleaned.ok).toBe(true);
    if (!cleaned.ok) return;
    expect(cleaned.data.mode).toBe("cleanup-only");
    expect(cleaned.data.absorbedSources[0]!.backupIds).toHaveLength(1);
    expect(await pathExists(externalCopyDir)).toBe(false);

    // Managed group's binding must remain untouched (codex NOT enabled)
    const state = await new StateStore(app.store.rootPath).readState();
    expect(state.manifest.bindings["vercel-labs-skills"]?.enabledTargets ?? []).toEqual([]);

    // Re-scanning no longer reports the cleaned overlap
    const rescan = await app.scanLocalImportGroups(undefined, false);
    expect(rescan.ok).toBe(true);
    if (!rescan.ok) return;
    expect(rescan.data.localScanGroups.some((g) => g.id === "local:installed:vercel-labs-skills")).toBe(false);
  });

  test("corroborates sibling unmanaged skills into discovered Git repo bucket and absorbs identical cross-root copies together", async () => {
    const codexRoot = process.env.SKILL_FLOW_TARGET_CODEX!;
    const cursorRoot = process.env.SKILL_FLOW_TARGET_CURSOR!;

    // Skill 1 has explicit GitHub URL in README.md -> establishes `trycua/cua` bucket
    const driverFiles = {
      "SKILL.md": skillDoc("cua-driver", "Control desktop with Cua driver."),
      "README.md": "See https://github.com/trycua/cua/tree/main/libs/cua-driver/rust for details.\n",
    };
    // Siblings only reference owner container, brand domain, prefix, or brand word across the same multi-root copies
    const sandboxFiles = {
      "SKILL.md": `${skillDoc("cua-sandboxes", "Manage Cua sandboxes.")}\nUse image ghcr.io/trycua/linux:24.04.\n`,
    };
    const guiFiles = {
      "SKILL.md": `${skillDoc("gui-automation", "GUI automation.")}\nInstall via https://cua.ai/install.sh.\n`,
    };
    const supercomputerFiles = {
      "SKILL.md": `${skillDoc("supercomputer", "Manage cloud VMs.")}\nRun cua spaces list.\n`,
    };
    // Unrelated local skill must stay separate
    const unrelatedFiles = {
      "SKILL.md": skillDoc("bilibili-subtitle-article", "Convert subtitles to markdown."),
    };

    for (const root of [codexRoot, cursorRoot]) {
      await writeRepoFiles(path.join(root, "cua-driver"), driverFiles);
      await writeRepoFiles(path.join(root, "cua-sandboxes"), sandboxFiles);
      await writeRepoFiles(path.join(root, "gui-automation"), guiFiles);
      await writeRepoFiles(path.join(root, "supercomputer"), supercomputerFiles);
    }
    await writeRepoFiles(path.join(codexRoot, "bilibili-subtitle-article"), unrelatedFiles);

    const app = new SkillFlowApp();
    const scanned = await app.scanLocalImportGroups(undefined, false);
    expect(scanned.ok).toBe(true);
    if (!scanned.ok) return;

    const cuaGroup = scanned.data.localScanGroups.find((g) => g.title === "trycua/cua");
    expect(cuaGroup).toBeDefined();
    expect(cuaGroup!.skills.map((s) => s.id)).toEqual([
      "cua-driver",
      "cua-sandboxes",
      "gui-automation",
      "supercomputer",
    ]);
    // Unrelated skill remains its own standalone local card
    expect(scanned.data.localScanGroups.some((g) => g.id === "local:skill:bilibili-subtitle-article")).toBe(true);
    expect(scanned.data.localScanGroups).toHaveLength(2);

    // Absorbing one skill variant replaces BOTH byte-identical copies in codexRoot AND cursorRoot
    const driverVariant = cuaGroup!.skills.find((s) => s.id === "cua-driver")!.variants[0]!;
    const absorbed = await app.absorbLocalScanSkill({
      candidateId: driverVariant.candidateId,
      expectedContentHash: driverVariant.contentHash,
      targetIds: ["codex", "cursor"],
      commitStrategy: "single-group",
      sourcePath: driverVariant.path,
    });
    expect(absorbed.ok).toBe(true);
    expect((await fs.lstat(path.join(codexRoot, "cua-driver"))).isSymbolicLink()).toBe(true);
    expect((await fs.lstat(path.join(cursorRoot, "cua-driver"))).isSymbolicLink()).toBe(true);
  });
});
