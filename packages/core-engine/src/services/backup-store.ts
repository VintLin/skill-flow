import crypto from "node:crypto";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import type {
  BackupManifest,
  BackupRecord,
  DeploymentTargetId,
} from "@skill-flow/domain/types";
import {
  ensureDir,
  hashDirectory,
  readJsonFile,
  removePath,
  writeJsonFile,
} from "@skill-flow/integration/utils/fs";

export type BackupArchiveInput = {
  sourceId: string;
  leafId?: string;
  scope: BackupRecord["scope"];
  originalPath: string;
  target?: DeploymentTargetId;
  reason: BackupRecord["reason"];
  transactionId: string;
  originalContentHash?: string;
  retentionClass?: BackupManifest["retentionClass"];
};

export type BackupStoreOptions = {
  rootPath?: string;
};

/** Durable, user-visible archives. RecoveryJournal backups remain separate. */
export class BackupStore {
  readonly rootPath: string;

  constructor(options: BackupStoreOptions = {}) {
    this.rootPath = options.rootPath ?? path.join(os.homedir(), ".skillflow", "backups");
  }

  async archive(input: BackupArchiveInput): Promise<BackupManifest> {
    const stat = await fs.lstat(input.originalPath);
    if (stat.isSymbolicLink()) {
      throw new Error(`Refusing to archive symbolic link '${input.originalPath}'.`);
    }

    const currentHash = input.originalContentHash ?? await this.hashPath(input.originalPath, stat.isDirectory());
    if (input.transactionId) {
      const existingManifests = await this.list();
      const resolvedOriginal = path.resolve(input.originalPath);
      const existing = existingManifests.find((manifest) =>
        manifest.transactionId === input.transactionId
        && manifest.records.some((record) =>
          path.resolve(record.originalPath) === resolvedOriginal
          && (!currentHash || !record.originalContentHash || record.originalContentHash === currentHash),
        ),
      );
      if (existing) {
        return existing;
      }
    }

    const backupId = `backup_${Date.now()}_${crypto.randomUUID()}`;
    const backupPath = path.join(this.rootPath, backupId);
    const contentPath = path.join(
      backupPath,
      this.contentDirectory(input.scope),
      this.safeName(input.sourceId),
      this.safeName(input.leafId ?? "source"),
    );
    const manifestPath = path.join(backupPath, "manifest.json");
    const recordPath = contentPath;

    await ensureDir(path.dirname(contentPath));
    try {
      await fs.cp(input.originalPath, recordPath, { recursive: stat.isDirectory(), dereference: false });
      if (currentHash) {
        const archivedHash = await this.hashPath(recordPath, stat.isDirectory());
        if (archivedHash !== currentHash) {
          throw new Error(`Archive integrity check failed for '${input.originalPath}'.`);
        }
      }
    } catch (error) {
      await removePath(backupPath).catch(() => undefined);
      throw error;
    }
    const archivedAt = new Date().toISOString();
    const record: BackupRecord = {
      backupId,
      sourceId: input.sourceId,
      ...(input.leafId ? { leafId: input.leafId } : {}),
      scope: input.scope,
      originalPath: input.originalPath,
      backupPath: recordPath,
      ...(currentHash ? { originalContentHash: currentHash } : {}),
      archivedAt,
      reason: input.reason,
      transactionId: input.transactionId,
      manifestPath,
    };
    const manifest: BackupManifest = {
      schemaVersion: 1,
      backupId,
      transactionId: input.transactionId,
      sourceId: input.sourceId,
      createdAt: archivedAt,
      records: [record],
      retentionClass: input.retentionClass ?? "normal",
    };
    await writeJsonFile(manifestPath, manifest);
    return manifest;
  }

  async list(): Promise<BackupManifest[]> {
    const entries = await fs.readdir(this.rootPath, { withFileTypes: true }).catch(() => []);
    const manifests: BackupManifest[] = [];
    for (const entry of entries) {
      if (!entry.isDirectory()) continue;
      const manifest = await readJsonFile<BackupManifest | undefined>(
        path.join(this.rootPath, entry.name, "manifest.json"),
        undefined,
      );
      if (manifest?.schemaVersion === 1 && Array.isArray(manifest.records)) manifests.push(manifest);
    }
    return manifests.sort((left, right) => right.createdAt.localeCompare(left.createdAt));
  }

  async inspect(backupId: string): Promise<BackupManifest | undefined> {
    if (!/^backup_[A-Za-z0-9_-]+$/.test(backupId)) return undefined;
    return readJsonFile<BackupManifest | undefined>(
      path.join(this.rootPath, backupId, "manifest.json"),
      undefined,
    );
  }

  private contentDirectory(scope: BackupRecord["scope"]): string {
    switch (scope) {
      case "source-checkout": return "source";
      case "global-target": return "targets/global";
      case "project-target": return "targets/project";
    }
  }

  private safeName(value: string): string {
    const normalized = value.replace(/[^A-Za-z0-9._-]/g, "_");
    return normalized || "content";
  }

  private async hashPath(targetPath: string, isDirectory: boolean): Promise<string> {
    if (isDirectory) return hashDirectory(targetPath, { symlinkPolicy: "preserve-safe" });
    return crypto.createHash("sha256").update(await fs.readFile(targetPath)).digest("hex");
  }
}
