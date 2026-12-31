import { spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { describe, expect, test } from "vitest";
import { useSkillFlowSandbox, writeRepoFiles } from "./test-helpers.js";

describe.sequential("doctor CLI", () => {
  const sandbox = useSkillFlowSandbox();
  function run(args: string[], status = 0) {
    const result = spawnSync(process.execPath, ["--import", "tsx", "src/cli.tsx", "doctor", ...args], {
      cwd: path.resolve(import.meta.dirname, "../.."), env: process.env, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"],
    });
    expect(result.status, `${args.join(" ")}\n${result.stderr}\n${result.stdout}`).toBe(status);
    return result.stdout;
  }

  const confirm = ["--confirm", "a".repeat(64)];
  test.each([["--yes"], confirm])("requires both confirmation flags when given %s", async (...args) => {
    expect(JSON.parse(run(["--cache", ...args, "--json"], 4))).toMatchObject({
      ok: false, command: "doctor", errors: [{ code: "CONFIRMATION_REQUIRED" }],
    });
    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test.each([
    [...confirm, "--yes"], ["--only", "metadata"], ["--cache", "--project", "."],
    ["--cache", "--readonly", ...confirm, "--yes"], ["--cache", "--only", "work"],
    ["--cache", "--confirm", "bad", "--yes"], ["--cache", ...confirm, "--yes", "--only", "legacy"],
    ["--cache", ...confirm, "--yes", "--only", "work", "--only", "results"],
  ])("rejects %j (case %#) without running maintenance", async (...args) => {
    expect(JSON.parse(run([...args, "--json"], 2))).toMatchObject({
      ok: false, command: "doctor", errors: [{ code: "INVALID_OPTION" }],
    });
    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("cache preview does not initialize state or recover interrupted writes", async () => {
    expect(JSON.parse(run(["--cache", "--json"]))).toMatchObject({
      ok: true, data: { entries: [], complete: true, eligibleBytes: 0 },
    });
    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
    await writeRepoFiles(sandbox.stateRoot, { "recovery/active.json": "pending" });
    expect(JSON.parse(run(["--cache", "--json"], 1))).toMatchObject({
      ok: false, errors: [{ code: "RECOVERY_REQUIRED" }],
    });
    expect(await fs.readFile(path.join(sandbox.stateRoot, "recovery", "active.json"), "utf8")).toBe("pending");
  });

  const preview = () => JSON.parse(run(["--readonly", "--cache", "--json"]));
  const clear = (digest: string, status: number, ...args: string[]) =>
    JSON.parse(run(["--cache", "--confirm", digest, "--yes", "--json", ...args], status));

  test("refuses an old digest even if the selected group did not change", async () => {
    const metadata = path.join(sandbox.stateRoot, "catalog", "source-metadata.json");
    await writeRepoFiles(sandbox.stateRoot, { "catalog/source-metadata.json": "{}" });
    const first = preview();
    expect(first).toMatchObject({ ok: true, command: "doctor", data: { complete: true, eligibleBytes: 2 } });
    await writeRepoFiles(sandbox.stateRoot, { "catalog/update-checks/git-objects/pack": "new" });
    expect(clear(first.data.digest, 4, "--only", "metadata")).toMatchObject({
      ok: false, errors: [{ code: "PLAN_CHANGED" }],
    });
    expect(await fs.readFile(metadata, "utf8")).toBe("{}");
  });

  test("narrows confirmed cleanup to one eligible group or clears all eligible entries", async () => {
    await new StateStore(sandbox.stateRoot).init();
    const metadata = path.join(sandbox.stateRoot, "catalog", "source-metadata.json");
    await writeRepoFiles(sandbox.stateRoot, { "catalog/source-metadata.json": "{}" });
    const results = new UpdateCheckCacheStore(sandbox.stateRoot);
    const checkedAt = new Date().toISOString();
    await results.write("gone", {
      checkedAt, status: "up-to-date", warnings: [],
      items: [{ sourceId: "gone", status: "up-to-date", checkedAt, added: [], removed: [], changed: [],
        localChanges: [], affectedProjections: [], diagnostics: [] }],
    });
    expect(clear(preview().data.digest, 0, "--only", "metadata")).toMatchObject({
      ok: true, data: { removed: 1, removedBytes: 2, failed: 0 },
    });
    await expect(fs.stat(metadata)).rejects.toMatchObject({ code: "ENOENT" });
    expect(await results.read("gone")).toBeDefined();
    expect(clear(preview().data.digest, 0)).toMatchObject({ ok: true, data: { removed: 1, failed: 0 } });
    expect(await results.read("gone")).toBeUndefined();
  });

  test("human preview shows legacy paths for manual inspection without offering to delete them", async () => {
    await new StateStore(sandbox.stateRoot).init();
    const legacy = path.join(sandbox.stateRoot, "source", "git", `.check-2147483647-${randomUUID()}`);
    await writeRepoFiles(legacy, { "README.md": "local changes" });
    const old = new Date(Date.now() - 86_400_000);
    await fs.utimes(legacy, old, old);
    const output = run(["--cache"]);
    expect(output).toContain(path.basename(legacy));
    expect(output).toMatch(/inspect.*manually/i);
    expect(output).not.toContain("--confirm");
    expect(await fs.readFile(path.join(legacy, "README.md"), "utf8")).toBe("local changes");
  });

  test.skipIf(process.platform === "win32")("human preview escapes terminal controls in paths", async () => {
    const root = path.join(sandbox.sandboxRoot, "state\x1b[31m\n");
    process.env.SKILL_FLOW_STATE_ROOT = root;
    await writeRepoFiles(root, { "catalog/import-data.json": "{}" });
    const output = run(["--cache"]);
    expect(output).toContain("Eligible for cleanup: 2 bytes");
    expect(output).not.toContain("\x1b");
    expect(output).not.toContain("[31m\n");
    expect(output).toMatch(/skill-flow doctor --cache --confirm [a-f0-9]{64} --yes/);
  });

  test("checks unregistered explicit project path without initializing shared state", async () => {
    const projectPath = path.join(sandbox.sandboxRoot, "unregistered project");
    await fs.mkdir(projectPath);
    const output = run(["--project", projectPath]);
    expect(output).toContain("PARTIAL");
    expect(output).toContain(`Project: ${await fs.realpath(projectPath)}`);
    expect(output).toContain("Baseline: unavailable");
    expect(output).toContain("Coverage: complete");
    expect(output).toContain("External Skills:");
    expect(await fs.readdir(projectPath)).toEqual([]);
    await expect(fs.stat(sandbox.stateRoot)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("omitted project retains global doctor output", () => {
    const output = run([]);
    expect(output).toMatch(/HEALTHY|PARTIAL|BLOCKED/);
    expect(output).not.toContain("Project:");
    expect(output).not.toContain("Deployment baseline:");
  });
});
