import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { DesktopWorkspaceStore } from "@skill-flow/storage/desktop-workspace-store";
import { createRepo, skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

const cliCwd = path.resolve(import.meta.dirname, "../..");

function runCliRaw(args: string[], input?: string) {
  return spawnSync(process.execPath, ["--import", "tsx", "src/cli.tsx", ...args], {
    cwd: cliCwd,
    env: process.env,
    encoding: "utf8",
    input,
    stdio: ["pipe", "pipe", "pipe"],
  });
}

function parseJsonOutput<T = Record<string, any>>(output: string): T {
  return JSON.parse(output) as T;
}

async function snapshotFiles(filePaths: string[]): Promise<string> {
  const hash = createHash("sha256");
  for (const filePath of [...filePaths].sort()) {
    try {
      const stat = await fs.lstat(filePath);
      if (stat.isDirectory()) {
        hash.update(`dir:${filePath}\n`);
        const entries = (await fs.readdir(filePath)).sort();
        const nested = await snapshotFiles(entries.map((entry) => path.join(filePath, entry)));
        hash.update(nested);
      } else if (stat.isSymbolicLink()) {
        hash.update(`link:${filePath}:${await fs.readlink(filePath)}\n`);
      } else {
        hash.update(`file:${filePath}:`);
        hash.update(await fs.readFile(filePath));
        hash.update("\n");
      }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") {
        hash.update(`missing:${filePath}\n`);
      } else {
        throw error;
      }
    }
  }
  return hash.digest("hex");
}

describe.sequential("CLI source private notes (skill-flow note)", () => {
  const sandbox = useSkillFlowSandbox();

  test("contract --command note --json declares note get, set, and clear", () => {
    const res = runCliRaw(["contract", "--command", "note", "--json"]);
    expect(res.status, res.stderr).toBe(0);
    const env = parseJsonOutput(res.stdout);
    expect(env.ok).toBe(true);
    const commands = env.data.commands as Array<{ command: string; effect: string; supportsDryRun?: boolean; options?: string[] }>;
    expect(commands.map((entry) => entry.command)).toEqual(["note get", "note set", "note clear"]);
    expect(commands[0].effect).toBe("pure-read");
    expect(commands[1].supportsDryRun).toBe(true);
    expect(commands[1].options).toContain("--expected-revision <revision>");
    expect(commands[2].supportsDryRun).toBe(true);
    expect(commands[2].options).toContain("--expected-revision <revision>");
  });

  test("pure read-only note get does not initialize state root when uninitialized", async () => {
    const res = runCliRaw(["note", "get", "nonexistent-source", "--json"]);
    expect(res.status).toBe(1);
    const env = parseJsonOutput(res.stdout);
    expect(env.ok).toBe(false);
    expect(env.errors[0].code).toBe("SOURCE_NOT_FOUND");
    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("isolates same-name sources by sourceId, stays idempotent, detects concurrent edits, and preserves core state & privacy", async () => {
    const upstreamRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/shared/SKILL.md": skillDoc("shared-skill", "Upstream skill"),
    });
    const localForkRepo = await createRepo(sandbox.sandboxRoot, {
      "skills/shared/SKILL.md": skillDoc("shared-skill", "Local fork skill"),
    });

    // Import two sources with the exact same display name but different source IDs
    const prepA = parseJsonOutput(runCliRaw(["import", "prepare", upstreamRepo, "--json"]).stdout);
    expect(prepA.ok).toBe(true);
    const commitA = parseJsonOutput(
      runCliRaw(["import", "commit", prepA.data.preparationId, "--name", "Shared Skill", "--target", "claude-code", "--json"]).stdout,
    );
    expect(commitA.ok).toBe(true);
    const sourceIdA = commitA.data.sourceId as string;

    const prepB = parseJsonOutput(runCliRaw(["import", "prepare", localForkRepo, "--json"]).stdout);
    expect(prepB.ok).toBe(true);
    const commitB = parseJsonOutput(
      runCliRaw(["import", "commit", prepB.data.preparationId, "--name", "Shared Skill", "--json"]).stdout,
    );
    expect(commitB.ok).toBe(true);
    const sourceIdB = commitB.data.sourceId as string;
    expect(sourceIdA).not.toBe(sourceIdB);

    // Ensure both sources literally share the exact same displayName ("Shared Skill")
    const manifestPath = path.join(sandbox.stateRoot, "manifest.json");
    const manifest = JSON.parse(await fs.readFile(manifestPath, "utf8")) as {
      sources: Array<{ id: string; displayName: string }>;
    };
    for (const source of manifest.sources) {
      if (source.id === sourceIdA || source.id === sourceIdB) {
        source.displayName = "Shared Skill";
      }
    }
    await fs.writeFile(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`, "utf8");

    // Snapshot core state files & target deployments before any note operations
    const corePaths = [
      path.join(sandbox.stateRoot, "manifest.json"),
      path.join(sandbox.stateRoot, "lock.json"),
      path.join(sandbox.stateRoot, "preferences.json"),
      sandbox.targetsRoot,
    ];
    const coreBefore = await snapshotFiles(corePaths);

    // 1. Read initial absent note
    const getInitialA = parseJsonOutput(runCliRaw(["note", "get", sourceIdA, "--json"]).stdout);
    expect(getInitialA.ok).toBe(true);
    expect(getInitialA.data).toMatchObject({
      sourceId: sourceIdA,
      sourceName: "Shared Skill",
      exists: false,
      text: null,
      updatedAt: null,
      revision: "absent",
    });

    // 2. Dry-run preview does not create desktop.json
    const desktopJsonPath = path.join(sandbox.stateRoot, "desktop.json");
    const dryRunCreate = runCliRaw([
      "note", "set", sourceIdA,
      "--text", "Upstream direct subscription",
      "--expected-revision", "absent",
      "--dry-run",
      "--json",
    ]);
    expect(dryRunCreate.status, dryRunCreate.stderr).toBe(0);
    const dryRunEnv = parseJsonOutput(dryRunCreate.stdout);
    expect(dryRunEnv.meta.dryRun).toBe(true);
    expect(dryRunEnv.data.action).toBe("create");
    expect(dryRunEnv.data.changed).toBe(true);
    expect(dryRunEnv.data.previous.exists).toBe(false);
    expect(dryRunEnv.data.next.text).toBe("Upstream direct subscription");
    await expect(fs.stat(desktopJsonPath)).rejects.toMatchObject({ code: "ENOENT" });

    // 3. Commit note on sourceIdA only; sourceIdB must remain untouched
    const setA = parseJsonOutput(
      runCliRaw([
        "note", "set", sourceIdA,
        "--text", "Upstream direct subscription",
        "--expected-revision", "absent",
        "--json",
      ]).stdout,
    );
    expect(setA.ok).toBe(true);
    expect(setA.data.action).toBe("create");
    expect(setA.data.changed).toBe(true);
    const revA1 = setA.data.next.revision as string;
    const updatedAtA1 = setA.data.next.updatedAt as string;
    expect(revA1).toMatch(/^sha256:[0-9a-f]{64}$/);

    const getB = parseJsonOutput(runCliRaw(["note", "get", sourceIdB, "--json"]).stdout);
    expect(getB.ok).toBe(true);
    expect(getB.data.exists).toBe(false);

    // 4. Repeated identical submission is idempotent (no duplicate paragraphs, preserves updatedAt)
    const repeatA = parseJsonOutput(
      runCliRaw([
        "note", "set", sourceIdA,
        "--text", "  Upstream direct subscription  ",
        "--expected-revision", revA1,
        "--json",
      ]).stdout,
    );
    expect(repeatA.ok).toBe(true);
    expect(repeatA.data.action).toBe("unchanged");
    expect(repeatA.data.changed).toBe(false);
    expect(repeatA.data.next.text).toBe("Upstream direct subscription");
    expect(repeatA.data.next.updatedAt).toBe(updatedAtA1);
    expect(repeatA.data.next.revision).toBe(revA1);

    // 5. Simulate concurrent GUI edit directly in desktop.json via DesktopWorkspaceStore
    const desktopStore = new DesktopWorkspaceStore(sandbox.stateRoot);
    await desktopStore.updateNote(`source:${sourceIdA}`, "Edited in GUI", "2026-12-16T15:00:00.000Z");

    // Stale expected-revision write must fail with NOTE_CONFLICT and leave GUI edit intact
    const conflictRes = runCliRaw([
      "note", "set", sourceIdA,
      "--text", "Stale CLI overwrite",
      "--expected-revision", revA1,
      "--json",
    ]);
    expect(conflictRes.status).toBe(1);
    const conflictEnv = parseJsonOutput(conflictRes.stdout);
    expect(conflictEnv.ok).toBe(false);
    expect(conflictEnv.errors[0].code).toBe("NOTE_CONFLICT");

    // CLI reads GUI's edit cleanly
    const afterGuiRead = parseJsonOutput(runCliRaw(["note", "get", sourceIdA, "--json"]).stdout);
    expect(afterGuiRead.data.text).toBe("Edited in GUI");
    expect(afterGuiRead.data.updatedAt).toBe("2026-12-16T15:00:00.000Z");
    const revGui = afterGuiRead.data.revision as string;
    expect(revGui).not.toBe(revA1);

    // 6. Restore old value via stdin (--text-file -) with latest revision
    const restoreRes = runCliRaw(
      ["note", "set", sourceIdA, "--text-file", "-", "--expected-revision", revGui, "--json"],
      "Upstream direct subscription\r\nSecond line\n",
    );
    expect(restoreRes.status, restoreRes.stderr).toBe(0);
    const restoreEnv = parseJsonOutput(restoreRes.stdout);
    expect(restoreEnv.data.action).toBe("update");
    expect(restoreEnv.data.next.text).toBe("Upstream direct subscription\nSecond line");
    const revRestored = restoreEnv.data.next.revision as string;

    // 7. Ordinary list and inspect must NOT output private note content
    const listRes = runCliRaw(["list", "--json"]);
    expect(listRes.status).toBe(0);
    expect(listRes.stdout).not.toContain("Upstream direct subscription");
    const inspectRes = runCliRaw(["inspect", sourceIdA, "--json"]);
    expect(inspectRes.status).toBe(0);
    expect(inspectRes.stdout).not.toContain("Upstream direct subscription");

    // 8. Clear with expected-revision and verify consistency in desktop.json
    const clearRes = runCliRaw([
      "note", "clear", sourceIdA,
      "--expected-revision", revRestored,
      "--json",
    ]);
    expect(clearRes.status, clearRes.stderr).toBe(0);
    const clearEnv = parseJsonOutput(clearRes.stdout);
    expect(clearEnv.data.action).toBe("clear");
    expect(clearEnv.data.next.exists).toBe(false);
    expect(clearEnv.data.next.revision).toBe("absent");
    expect(await desktopStore.readNote(`source:${sourceIdA}`)).toBeUndefined();

    // 9. Core authority files and target deployments must be byte-for-byte unchanged
    const coreAfter = await snapshotFiles(corePaths);
    expect(coreAfter).toBe(coreBefore);
  });

  test("validates usage errors on empty text, oversized text, and conflicting options", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "skills/a/SKILL.md": skillDoc("a", "Skill A"),
    });
    const prep = parseJsonOutput(runCliRaw(["import", "prepare", repo, "--json"]).stdout);
    const commit = parseJsonOutput(runCliRaw(["import", "commit", prep.data.preparationId, "--json"]).stdout);
    const sourceId = commit.data.sourceId as string;

    // Neither --text nor --text-file
    const missingFlag = runCliRaw(["note", "set", sourceId, "--json"]);
    expect(missingFlag.status).toBe(2);
    expect(parseJsonOutput(missingFlag.stdout).errors[0].code).toBe("INVALID_OPTION");

    // Empty text rejected (guides to note clear)
    const emptyText = runCliRaw(["note", "set", sourceId, "--text", "   ", "--json"]);
    expect(emptyText.status).toBe(2);
    expect(parseJsonOutput(emptyText.stdout).errors[0].code).toBe("NOTE_TEXT_EMPTY");

    // Exceeds 4,000 Unicode code points
    const tooLong = runCliRaw(["note", "set", sourceId, "--text", "a".repeat(4001), "--json"]);
    expect(tooLong.status).toBe(2);
    expect(parseJsonOutput(tooLong.stdout).errors[0].code).toBe("NOTE_TOO_LONG");
  });
});
