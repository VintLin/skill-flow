import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { BackupStore } from "../services/backup-store.js";

describe("BackupStore", () => {
  test("archives content with a durable manifest and can list it", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skillflow-backup-test-"));
    const source = path.join(root, "skill");
    const backupRoot = path.join(root, "backups");
    await fs.mkdir(source);
    await fs.writeFile(path.join(source, "SKILL.md"), "old content\n", "utf8");

    const store = new BackupStore({ rootPath: backupRoot });
    const manifest = await store.archive({
      sourceId: "source",
      leafId: "source:skill",
      scope: "global-target",
      originalPath: source,
      reason: "pre-update",
      transactionId: "transaction",
    });

    expect(manifest.schemaVersion).toBe(1);
    expect(manifest.records[0]?.originalContentHash).toMatch(/^[a-f0-9]{64}$/);
    expect(await fs.readFile(path.join(manifest.records[0]!.backupPath, "SKILL.md"), "utf8")).toBe("old content\n");
    expect((await store.list()).map((item) => item.backupId)).toEqual([manifest.backupId]);
    expect(await store.inspect(manifest.backupId)).toEqual(manifest);
  });

  test("rejects symlink roots before copying", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skillflow-backup-test-"));
    const target = path.join(root, "target");
    const link = path.join(root, "link");
    await fs.mkdir(target);
    await fs.symlink(target, link, "junction");

    const store = new BackupStore({ rootPath: path.join(root, "backups") });
    await expect(store.archive({
      sourceId: "source",
      scope: "source-checkout",
      originalPath: link,
      reason: "changed-here",
      transactionId: "transaction",
    })).rejects.toThrow("symbolic link");
  });
});
