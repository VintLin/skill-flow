import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { cliProgram } from "../cli.js";
import { CLI_COMMAND_MANIFEST } from "../command-manifest.js";
import { createRepo, skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

const cliCwd = path.resolve(import.meta.dirname, "../..");

function runCliRaw(args: string[]) {
  return spawnSync(process.execPath, ["--import", "tsx", "src/cli.tsx", ...args], {
    cwd: cliCwd,
    env: process.env,
    encoding: "utf8",
    stdio: ["pipe", "pipe", "pipe"],
  });
}

async function snapshotTree(root: string): Promise<string> {
  const hash = createHash("sha256");

  async function walk(current: string): Promise<void> {
    let entries;
    try {
      entries = await fs.readdir(current, { withFileTypes: true });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return;
      throw error;
    }
    entries.sort((left, right) => left.name.localeCompare(right.name));
    for (const entry of entries) {
      const absolutePath = path.join(current, entry.name);
      const relativePath = path.relative(root, absolutePath);
      if (entry.isDirectory()) {
        hash.update(`dir:${relativePath}\n`);
        await walk(absolutePath);
      } else if (entry.isSymbolicLink()) {
        hash.update(`link:${relativePath}:${await fs.readlink(absolutePath)}\n`);
      } else if (entry.isFile()) {
        hash.update(`file:${relativePath}:`);
        hash.update(await fs.readFile(absolutePath));
        hash.update("\n");
      }
    }
  }

  await walk(root);
  return hash.digest("hex");
}

function registeredCommandPaths(): string[] {
  const paths: string[] = [];
  for (const command of cliProgram.commands) {
    if (command.commands.length > 0) {
      for (const subcommand of command.commands) {
        paths.push(`${command.name()} ${subcommand.name()}`);
      }
    } else {
      paths.push(command.name());
    }
  }
  return paths.sort();
}

function parseJsonOutput<T = Record<string, unknown>>(output: string): T {
  return JSON.parse(output) as T;
}

describe.sequential("agent-first CLI contract, guardrails, and workflows", () => {
  const sandbox = useSkillFlowSandbox();

  test("CLI_COMMAND_MANIFEST matches every registered top-level and second-level command", () => {
    const manifestPaths = CLI_COMMAND_MANIFEST.map((entry) => entry.command).sort();
    expect(new Set(manifestPaths).size).toBe(manifestPaths.length);
    expect(manifestPaths).toEqual(registeredCommandPaths());
  });

  test("metadata and pure read-only commands do not initialize shared state", async () => {
    for (const args of [
      ["--version"],
      ["skill"],
      ["contract", "--json"],
      ["list", "--json"],
      ["doctor", "--readonly", "--json"],
      ["project", "list", "--json"],
    ]) {
      const res = runCliRaw(args);
      expect(res.status, `args=${args.join(" ")} stderr=${res.stderr}`).toBe(0);
    }

    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("skill handbook stays concise and contract --json exposes exit codes and commands", () => {
    const skillRes = runCliRaw(["skill"]);
    expect(skillRes.status).toBe(0);
    const lines = skillRes.stdout.trim().split(/\r?\n/);
    expect(lines.length).toBeLessThan(150);
    expect(skillRes.stdout).toContain("CliEnvelopeV1");
    expect(skillRes.stdout).toContain("doctor --readonly --json");

    const contractRes = runCliRaw(["contract", "--command", "apply", "--json"]);
    expect(contractRes.status).toBe(0);
    const envelope = JSON.parse(contractRes.stdout) as {
      schemaVersion: number;
      ok: boolean;
      command: string;
      data: {
        cliVersion: string;
        bridgeProtocolVersion: string;
        commands: Array<{ command: string; supportsDryRun?: boolean }>;
      };
    };
    expect(envelope.schemaVersion).toBe(1);
    expect(envelope.ok).toBe(true);
    expect(envelope.command).toBe("contract");
    expect(envelope.data.bridgeProtocolVersion).toBe("1.0");
    expect(envelope.data.commands).toEqual([
      expect.objectContaining({ command: "apply", supportsDryRun: true }),
    ]);
  });

  test("non-TTY interactive commands fail fast with exit code 2 without touching state", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/review/SKILL.md": skillDoc("review", "Review code."),
    });

    for (const args of [["add", repoPath], ["find", "review"], ["config"]]) {
      const res = runCliRaw(args);
      expect(res.status, `args=${args.join(" ")}`).toBe(2);
      expect(res.stderr).toMatch(/TTY|non-interactive|interactive/i);
    }

    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("import preview/prepare/commit works end-to-end and maps domain failures to failure envelopes", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha skill."),
      "skills/beta/SKILL.md": skillDoc("beta", "Beta skill."),
    });

    const previewRes = runCliRaw(["import", "preview", repoPath, "--json"]);
    expect(previewRes.status, previewRes.stderr).toBe(0);
    const preview = parseJsonOutput<{
      ok: boolean;
      command: string;
      data: {
        status: string;
        skills: Array<{ selector: { path: string } }>;
      };
    }>(previewRes.stdout);
    expect(preview.ok).toBe(true);
    expect(preview.command).toBe("import preview");
    expect(preview.data.status).toBe("ready");
    expect(preview.data.skills).toHaveLength(2);
    const selectedSelector = preview.data.skills[0]!.selector.path;

    const prepareRes = runCliRaw(["import", "prepare", repoPath, "--json"]);
    expect(prepareRes.status, prepareRes.stderr).toBe(0);
    const prepare = parseJsonOutput<{
      ok: boolean;
      command: string;
      data: { status: string; preparationId: string };
    }>(prepareRes.stdout);
    expect(prepare.ok).toBe(true);
    expect(prepare.command).toBe("import prepare");
    expect(prepare.data.status).toBe("ready");

    const commitRes = runCliRaw([
      "import",
      "commit",
      prepare.data.preparationId,
      "--skill",
      selectedSelector,
      "--json",
    ]);
    expect(commitRes.status, commitRes.stderr).toBe(0);
    const commit = parseJsonOutput<{
      ok: boolean;
      command: string;
      data: { status: string; sourceId: string };
    }>(commitRes.stdout);
    expect(commit.ok).toBe(true);
    expect(commit.command).toBe("import commit");
    expect(commit.data.status).toBe("ready");

    const inspectRes = runCliRaw(["inspect", commit.data.sourceId, "--json"]);
    expect(inspectRes.status, inspectRes.stderr).toBe(0);
    const inspect = parseJsonOutput<{
      ok: boolean;
      data: {
        bindings: { selectedLeafIds: string[]; enabledTargets: string[] };
      };
    }>(inspectRes.stdout);
    expect(inspect.ok).toBe(true);
    expect(inspect.data.bindings.selectedLeafIds).toHaveLength(1);
    expect(inspect.data.bindings.enabledTargets).toEqual([]);

    const missingPreview = runCliRaw([
      "import",
      "preview",
      path.join(sandbox.sandboxRoot, "missing-import-source"),
      "--json",
    ]);
    expect(missingPreview.status).toBe(1);
    const missingPreviewEnvelope = parseJsonOutput<{
      ok: boolean;
      data: { status: string; reasonCode: string };
      errors: Array<{ code: string }>;
    }>(missingPreview.stdout);
    expect(missingPreviewEnvelope.ok).toBe(false);
    expect(missingPreviewEnvelope.data.status).toBe("failed");
    expect(missingPreviewEnvelope.errors[0]?.code).toBe(missingPreviewEnvelope.data.reasonCode);

    const missingCommit = runCliRaw(["import", "commit", "prep-missing", "--json"]);
    expect(missingCommit.status).toBe(1);
    const missingCommitEnvelope = parseJsonOutput<{
      ok: boolean;
      errors: Array<{ code: string }>;
    }>(missingCommit.stdout);
    expect(missingCommitEnvelope.ok).toBe(false);
    expect(missingCommitEnvelope.errors[0]?.code).toBe("IMPORT_PREPARATION_STALE");
  });

  test("enable/disable/only dry-runs are read-only and real mutations reach the expected bindings", async () => {
    const repoA = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha skill."),
    });
    const repoB = await createRepo(sandbox.sandboxRoot, {
      "skills/beta/SKILL.md": skillDoc("beta", "Beta skill."),
    });
    for (const repoPath of [repoA, repoB]) {
      const added = runCliRaw(["add", repoPath, "--yes", "--agent", "claude-code", "--json"]);
      expect(added.status, added.stderr).toBe(0);
    }

    const list = parseJsonOutput<{
      data: { items: Array<{ source: { id: string; locator: string } }> };
    }>(runCliRaw(["list", "--json"]).stdout);
    const sourceA = list.data.items.find((item) => item.source.locator === repoA)?.source.id;
    const sourceB = list.data.items.find((item) => item.source.locator === repoB)?.source.id;
    expect(sourceA).toBeTruthy();
    expect(sourceB).toBeTruthy();

    const compactLimit = runCliRaw(["list", "--compact", "--limit", "1", "--json"]);
    expect(compactLimit.status, compactLimit.stderr).toBe(0);
    expect(compactLimit.stdout).not.toContain(sandbox.sandboxRoot);

    const explicitLocator = runCliRaw(["list", "--fields", "id,locator", "--json"]);
    expect(explicitLocator.status, explicitLocator.stderr).toBe(0);
    const explicitLocatorEnv = parseJsonOutput<{
      data: { items: Array<{ id: string; locator?: string }> };
    }>(explicitLocator.stdout);
    expect(explicitLocatorEnv.data.items.some((item) => item.locator === repoA)).toBe(true);
    const compactLimitEnv = parseJsonOutput<{
      data: { items: unknown[] };
      meta: { total: number; truncated: boolean };
    }>(compactLimit.stdout);
    expect(compactLimitEnv.data.items).toHaveLength(1);
    expect(compactLimitEnv.meta).toMatchObject({ total: 2, truncated: true });

    const snapshot = async () => ({
      state: await snapshotTree(sandbox.stateRoot),
      targets: await snapshotTree(sandbox.targetsRoot),
    });

    let before = await snapshot();
    const enableDry = runCliRaw(["enable", sourceA!, "--targets", "codex", "--dry-run", "--json"]);
    expect(enableDry.status, enableDry.stderr).toBe(0);
    const enableDryEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
      data: { enabledSourceIds: string[] };
    }>(enableDry.stdout);
    expect(enableDryEnvelope.ok).toBe(true);
    expect(enableDryEnvelope.meta.dryRun).toBe(true);
    expect(enableDryEnvelope.data.enabledSourceIds).toContain(sourceA);
    expect(await snapshot()).toEqual(before);

    const enableReal = runCliRaw(["enable", sourceA!, "--targets", "codex", "--json"]);
    expect(enableReal.status, enableReal.stderr).toBe(0);

    before = await snapshot();
    const disableDry = runCliRaw(["disable", sourceA!, "--dry-run", "--json"]);
    expect(disableDry.status, disableDry.stderr).toBe(0);
    const disableDryEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
      data: { disabledSourceIds: string[] };
    }>(disableDry.stdout);
    expect(disableDryEnvelope.ok).toBe(true);
    expect(disableDryEnvelope.meta.dryRun).toBe(true);
    expect(disableDryEnvelope.data.disabledSourceIds).toContain(sourceA);
    expect(await snapshot()).toEqual(before);

    const disableReal = runCliRaw(["disable", sourceA!, "--json"]);
    expect(disableReal.status, disableReal.stderr).toBe(0);

    for (const sourceId of [sourceA!, sourceB!]) {
      const enabled = runCliRaw(["enable", sourceId, "--targets", "claude-code", "--json"]);
      expect(enabled.status, enabled.stderr).toBe(0);
    }

    before = await snapshot();
    const onlyDry = runCliRaw(["only", sourceB!, "--targets", "claude-code", "--dry-run", "--json"]);
    expect(onlyDry.status, onlyDry.stderr).toBe(0);
    const onlyDryEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
      data: { enabledSourceIds: string[]; disabledSourceIds: string[] };
    }>(onlyDry.stdout);
    expect(onlyDryEnvelope.ok).toBe(true);
    expect(onlyDryEnvelope.meta.dryRun).toBe(true);
    expect(onlyDryEnvelope.data.enabledSourceIds).toEqual([sourceB]);
    expect(onlyDryEnvelope.data.disabledSourceIds).toContain(sourceA);
    expect(await snapshot()).toEqual(before);

    const onlyReal = runCliRaw(["only", sourceB!, "--targets", "claude-code", "--json"]);
    expect(onlyReal.status, onlyReal.stderr).toBe(0);
    const inspectA = parseJsonOutput<{
      data: { bindings: { enabledTargets: string[] } };
    }>(runCliRaw(["inspect", sourceA!, "--json"]).stdout);
    expect(inspectA.data.bindings.enabledTargets).toEqual([]);
    const inspectB = parseJsonOutput<{
      data: { bindings: { enabledTargets: string[] } };
    }>(runCliRaw(["inspect", sourceB!, "--json"]).stdout);
    expect(inspectB.data.bindings.enabledTargets).toContain("claude-code");
  });

  test("copy-agent-configuration --replace dry-run is read-only and real replacement requires --yes", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha skill."),
    });
    const added = runCliRaw(["add", repoPath, "--yes", "--agent", "claude-code", "--json"]);
    expect(added.status, added.stderr).toBe(0);
    const list = parseJsonOutput<{
      data: { items: Array<{ source: { id: string; locator: string } }> };
    }>(runCliRaw(["list", "--json"]).stdout);
    const sourceId = list.data.items.find((item) => item.source.locator === repoPath)?.source.id;
    expect(sourceId).toBeTruthy();

    const snapshot = async () => ({
      state: await snapshotTree(sandbox.stateRoot),
      targets: await snapshotTree(sandbox.targetsRoot),
    });
    let before = await snapshot();

    const dry = runCliRaw([
      "copy-agent-configuration",
      "claude-code",
      "codex",
      "--replace",
      "--dry-run",
      "--json",
    ]);
    expect(dry.status, dry.stderr).toBe(0);
    const dryEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
      data: { changedSourceIds: string[] };
    }>(dry.stdout);
    expect(dryEnvelope.ok).toBe(true);
    expect(dryEnvelope.meta.dryRun).toBe(true);
    expect(dryEnvelope.data.changedSourceIds).toContain(sourceId);
    expect(await snapshot()).toEqual(before);

    const blocked = runCliRaw([
      "copy-agent-configuration",
      "claude-code",
      "codex",
      "--replace",
      "--json",
    ]);
    expect(blocked.status).toBe(4);
    expect(parseJsonOutput<{ errors: Array<{ code: string }> }>(blocked.stdout).errors[0]?.code)
      .toBe("CONFIRMATION_REQUIRED");
    expect(await snapshot()).toEqual(before);

    const applied = runCliRaw([
      "copy-agent-configuration",
      "claude-code",
      "codex",
      "--replace",
      "--yes",
      "--json",
    ]);
    expect(applied.status, applied.stderr).toBe(0);
    const codexView = parseJsonOutput<{
      ok: boolean;
      data: { enabledGroupIds: string[] };
    }>(runCliRaw(["agent-effective-view", "codex", "--json"]).stdout);
    expect(codexView.ok).toBe(true);
    expect(codexView.data.enabledGroupIds).toContain(sourceId);
  });

  test("update/project sync dry-runs are read-only and cleanup requires --yes", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha skill."),
    });
    const added = runCliRaw(["add", repoPath, "--yes", "--agent", "claude-code", "--json"]);
    expect(added.status, added.stderr).toBe(0);
    const list = parseJsonOutput<{
      data: { items: Array<{ source: { id: string; locator: string } }> };
    }>(runCliRaw(["list", "--json"]).stdout);
    const sourceId = list.data.items.find((item) => item.source.locator === repoPath)?.source.id;
    expect(sourceId).toBeTruthy();

    const checkUpdates = runCliRaw(["check-updates", sourceId!, "--json"]);
    expect(checkUpdates.status, checkUpdates.stderr).toBe(0);
    expect(parseJsonOutput<{ ok: boolean }>(checkUpdates.stdout).ok).toBe(true);

    const projectPath = path.join(sandbox.sandboxRoot, "sync-project");
    await fs.mkdir(projectPath, { recursive: true });
    const projectAdd = runCliRaw(["project", "add", projectPath, "--json"]);
    expect(projectAdd.status, projectAdd.stderr).toBe(0);
    const projectId = parseJsonOutput<{ data: { project: { projectId: string } } }>(
      projectAdd.stdout,
    ).data.project.projectId;

    const snapshot = async () => ({
      state: await snapshotTree(sandbox.stateRoot),
      targets: await snapshotTree(sandbox.targetsRoot),
      project: await snapshotTree(projectPath),
    });
    const before = await snapshot();

    const updateDry = runCliRaw(["update", sourceId!, "--dry-run", "--json"]);
    expect(updateDry.status, updateDry.stderr).toBe(0);
    const updateEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
      data: { check: { items: Array<{ sourceId: string }> } };
    }>(updateDry.stdout);
    expect(updateEnvelope.ok).toBe(true);
    expect(updateEnvelope.meta.dryRun).toBe(true);
    expect(updateEnvelope.data.check.items[0]?.sourceId).toBe(sourceId);
    expect(await snapshot()).toEqual(before);

    const syncDry = runCliRaw(["project", "sync", projectId, "--dry-run", "--json"]);
    expect(syncDry.status, syncDry.stderr).toBe(0);
    const syncDryEnvelope = parseJsonOutput<{
      ok: boolean;
      meta: { dryRun: boolean };
    }>(syncDry.stdout);
    expect(syncDryEnvelope.ok).toBe(true);
    expect(syncDryEnvelope.meta.dryRun).toBe(true);
    expect(await snapshot()).toEqual(before);

    const cleanupBlocked = runCliRaw([
      "project",
      "sync",
      projectId,
      "--mode",
      "cleanup",
      "--json",
    ]);
    expect(cleanupBlocked.status).toBe(4);
    expect(parseJsonOutput<{ errors: Array<{ code: string }> }>(cleanupBlocked.stdout).errors[0]?.code)
      .toBe("CONFIRMATION_REQUIRED");
    expect(await snapshot()).toEqual(before);

    const cleanupApplied = runCliRaw([
      "project",
      "sync",
      projectId,
      "--mode",
      "cleanup",
      "--yes",
      "--json",
    ]);
    expect(cleanupApplied.status, cleanupApplied.stderr).toBe(0);
  });

  test("end-to-end agent workflow: add --json, list compact/fields/limit, inspect, apply --dry-run, project, usage, destructive --yes guardrail", async () => {
    const repoPath = await createRepo(sandbox.sandboxRoot, {
      "skills/alpha/SKILL.md": skillDoc("alpha", "Alpha skill."),
      "skills/beta/SKILL.md": skillDoc("beta", "Beta skill."),
    });

    // 1. add --yes --json keeps stdout pure JSON and routes progress to stderr
    const addRes = runCliRaw(["add", repoPath, "--yes", "--json"]);
    expect(addRes.status, addRes.stderr).toBe(0);
    const addEnv = JSON.parse(addRes.stdout) as { ok: boolean; command: string; data: { status: string } };
    expect(addEnv.ok).toBe(true);
    expect(addEnv.command).toBe("add");
    expect(addEnv.data.status).toBe("applied");
    expect(addRes.stderr).toContain("Preparing source");

    // 2. list --compact --fields --limit --json
    const listRes = runCliRaw(["list", "--compact", "--fields", "id,name,skillCount", "--limit", "1", "--json"]);
    expect(listRes.status, listRes.stderr).toBe(0);
    const listEnv = JSON.parse(listRes.stdout) as {
      ok: boolean;
      data: { items: Array<Record<string, unknown>> };
      meta: { total: number; truncated: boolean };
    };
    expect(listEnv.ok).toBe(true);
    expect(listEnv.data.items).toHaveLength(1);
    const sourceId = String(listEnv.data.items[0]?.id);
    expect(Object.keys(listEnv.data.items[0] ?? {}).sort()).toEqual(["id", "name", "skillCount"]);
    expect(listEnv.data.items[0]?.skillCount).toBe(2);

    const compactList = runCliRaw(["list", "--compact", "--limit", "5", "--json"]);
    expect(compactList.status, compactList.stderr).toBe(0);
    expect(compactList.stdout).not.toContain(sandbox.sandboxRoot);
    const compactListEnv = parseJsonOutput<{
      ok: boolean;
      data: { items: Array<Record<string, unknown>> };
      meta: { total: number; truncated: boolean };
    }>(compactList.stdout);
    expect(compactListEnv.ok).toBe(true);
    expect(compactListEnv.data.items[0]).not.toHaveProperty("locator");
    expect(compactListEnv.meta).toMatchObject({ total: 1, truncated: false });

    // Invalid --fields fails with exit code 2
    const badFieldsRes = runCliRaw(["list", "--fields", "not_a_real_field", "--json"]);
    expect(badFieldsRes.status).toBe(2);
    expect(JSON.parse(badFieldsRes.stdout).errors[0]?.code).toBe("INVALID_OPTION");

    // 3. inspect --limit 1 --json
    const inspectRes = runCliRaw(["inspect", sourceId, "--limit", "1", "--json"]);
    expect(inspectRes.status, inspectRes.stderr).toBe(0);
    const inspectEnv = JSON.parse(inspectRes.stdout) as {
      ok: boolean;
      data: {
        source: { id: string };
        skills: Array<{ id: string; absolutePath?: string }>;
      };
      meta: { total: number; truncated: boolean };
    };
    expect(inspectEnv.ok).toBe(true);
    expect(inspectEnv.data.source.id).toBe(sourceId);
    expect(inspectEnv.data.skills).toHaveLength(1);
    expect(inspectEnv.data.skills[0]?.absolutePath).toBeUndefined();
    expect(inspectEnv.meta.total).toBe(2);
    expect(inspectEnv.meta.truncated).toBe(true);

    const firstLeafId = inspectEnv.data.skills[0]!.id;

    // 4. apply --dry-run --json then real apply --json
    const dryApplyRes = runCliRaw(["apply", sourceId, "--skill", firstLeafId, "--target", "claude-code", "--dry-run", "--json"]);
    expect(dryApplyRes.status, dryApplyRes.stderr).toBe(0);
    const dryApplyEnv = JSON.parse(dryApplyRes.stdout) as { ok: boolean; meta: { dryRun: boolean } };
    expect(dryApplyEnv.ok).toBe(true);
    expect(dryApplyEnv.meta.dryRun).toBe(true);

    const applyRes = runCliRaw(["apply", sourceId, "--skill", firstLeafId, "--target", "claude-code", "--json"]);
    expect(applyRes.status, applyRes.stderr).toBe(0);
    expect(JSON.parse(applyRes.stdout).ok).toBe(true);

    // 5. router status --source <sourceId> --json (verifies sourceId filter fix)
    const routerRes = runCliRaw(["router", "status", "--source", sourceId, "--json"]);
    expect(routerRes.status, routerRes.stderr).toBe(0);
    const routerEnv = JSON.parse(routerRes.stdout) as {
      ok: boolean;
      data: { summaries: Array<{ target: string }> };
    };
    expect(routerEnv.ok).toBe(true);
    expect(routerEnv.data.summaries.every((s) => s.target === "claude-code")).toBe(true);

    // 6. project add/list/remove guardrail
    const projectDir = path.join(sandbox.sandboxRoot, "demo-project");
    await fs.mkdir(projectDir, { recursive: true });
    const projAddRes = runCliRaw(["project", "add", projectDir, "--json"]);
    expect(projAddRes.status, projAddRes.stderr).toBe(0);
    const projectId = JSON.parse(projAddRes.stdout).data.project.projectId as string;

    const projRemoveBlocked = runCliRaw(["project", "remove", projectId, "--json"]);
    expect(projRemoveBlocked.status).toBe(4);
    expect(JSON.parse(projRemoveBlocked.stdout).errors[0]?.code).toBe("CONFIRMATION_REQUIRED");

    const projRemoveOk = runCliRaw(["project", "remove", projectId, "--yes", "--json"]);
    expect(projRemoveOk.status, projRemoveOk.stderr).toBe(0);

    // 7. usage snapshot --json
    const usageRes = runCliRaw(["usage", "snapshot", "--range", "7d", "--limit", "5", "--json"]);
    expect(usageRes.status, usageRes.stderr).toBe(0);
    expect(JSON.parse(usageRes.stdout).ok).toBe(true);

    // 8. dry-run uninstall does not mutate state; real uninstall without --yes exits 4
    const manifestBefore = await fs.readFile(path.join(sandbox.stateRoot, "manifest.json"), "utf8");
    const dryUninstall = runCliRaw(["uninstall", sourceId, "--dry-run", "--json"]);
    expect(dryUninstall.status, dryUninstall.stderr).toBe(0);
    expect(JSON.parse(dryUninstall.stdout).data.removedSourceIds).toEqual([sourceId]);
    expect(await fs.readFile(path.join(sandbox.stateRoot, "manifest.json"), "utf8")).toBe(manifestBefore);

    const blockedUninstall = runCliRaw(["uninstall", sourceId, "--json"]);
    expect(blockedUninstall.status).toBe(4);
    expect(JSON.parse(blockedUninstall.stdout).errors[0]?.code).toBe("CONFIRMATION_REQUIRED");

    // 9. active recovery journal blocks --dry-run without modifying the journal
    const recoveryDir = path.join(sandbox.stateRoot, "recovery");
    await fs.mkdir(recoveryDir, { recursive: true });
    const journalPath = path.join(recoveryDir, "active.json");
    await fs.writeFile(journalPath, '{"simulated":true}', "utf8");
    const blockedByRecovery = runCliRaw(["uninstall", sourceId, "--dry-run", "--json"]);
    expect(blockedByRecovery.status).toBe(1);
    expect(JSON.parse(blockedByRecovery.stdout).errors[0]?.code).toBe("RECOVERY_REQUIRED");
    expect(await fs.readFile(journalPath, "utf8")).toBe('{"simulated":true}');
    await fs.rm(journalPath);

    // 10. uninstall --yes --json succeeds
    const uninstallOk = runCliRaw(["uninstall", sourceId, "--yes", "--json"]);
    expect(uninstallOk.status, uninstallOk.stderr).toBe(0);
    expect(JSON.parse(uninstallOk.stdout).ok).toBe(true);
  });
});

describe.sequential("local portable sync commands", () => {
  const sandbox = useSkillFlowSandbox();
  function invoke(...args: string[]) {
    const result = runCliRaw([...args, "--json"]);
    expect(result.status, result.stdout + result.stderr).toBe(0);
    return JSON.parse(result.stdout).data;
  }

  test("live add, relocate, export, read-only reconcile and apply use persisted state", async () => {
    const dir = path.join(sandbox.sandboxRoot, "live-source");
    const moved = dir + "-moved";
    const out = path.join(sandbox.sandboxRoot, "bundle");
    await fs.mkdir(dir);
    await fs.writeFile(path.join(dir, "SKILL.md"), skillDoc("demo", "Shared skill"));
    invoke("add", dir, "--yes", "--local-mode", "live");
    const manifest = JSON.parse(await fs.readFile(path.join(sandbox.stateRoot, "manifest.json"), "utf8"));
    expect(manifest.sources[0].localMode).toBe("live");
    await fs.rename(dir, moved);
    expect(invoke("relocate", manifest.sources[0].id, moved).localPath).toBe(await fs.realpath(moved));
    expect(invoke("sync", "status").enabled).toBe(false);
    const beforeUnsafeExport = await snapshotTree(sandbox.stateRoot);
    expect(runCliRaw(["sync", "export", "--out", sandbox.stateRoot, "--json"]).status).not.toBe(0);
    expect(await snapshotTree(sandbox.stateRoot)).toBe(beforeUnsafeExport);
    const exported = invoke("sync", "export", "--out", out);
    expect(await fs.readdir(path.join(out, "sources"))).toHaveLength(1);
    const before = await snapshotTree(sandbox.stateRoot);
    expect(invoke("sync", "reconcile", "--from", out, "--dry-run").plan).toBeDefined();
    expect(await snapshotTree(sandbox.stateRoot)).toBe(before);
    expect(invoke("sync", "reconcile", "--from", out).mergedContentDigest).toBe(exported.contentDigest);
    expect(invoke("sync", "status").lastSyncedContentDigest).toBe(exported.contentDigest);
  }, 30_000);

  test("import prepare and commit honor live mode and reject unknown values", async () => {
    const dir = path.join(sandbox.sandboxRoot, "import-workspace");
    await fs.mkdir(dir);
    await fs.writeFile(path.join(dir, "SKILL.md"), skillDoc("demo", "Imported skill"));
    expect(runCliRaw(["import", "prepare", dir, "--local-mode", "invalid"]).status).not.toBe(0);
    const preparation = invoke("import", "prepare", dir, "--local-mode", "live");
    const mismatch = runCliRaw(["import", "commit", preparation.preparationId, "--local-mode", "copy", "--json"]);
    expect(mismatch.status).not.toBe(0);
    expect(await fs.readFile(path.join(dir, "SKILL.md"), "utf8")).toContain("Imported skill");
    const imported = invoke("import", "commit", preparation.preparationId, "--local-mode", "live");
    const lock = JSON.parse(await fs.readFile(path.join(sandbox.stateRoot, "lock.json"), "utf8"));
    expect(lock.sources[imported.sourceId]).toMatchObject({ localMode: "live", localPath: await fs.realpath(dir) });
  }, 20_000);
});
