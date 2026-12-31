import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type { UpdateCheckResult } from "@skill-flow/domain/types";
import {
  ensureDir,
  readJsonFile,
  removePath,
  writeJsonFile,
} from "@skill-flow/integration/utils/fs";

const workName = /^check-([1-9]\d{0,9})-[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const orphanGraceMs = 60 * 60_000;

function ownerExited(pid: number): boolean {
  if (pid > 0x7fffffff) return false;
  try {
    process.kill(pid, 0);
    return false;
  } catch (error) {
    return (error as NodeJS.ErrnoException).code === "ESRCH";
  }
}

async function reclaimInterruptedChecks(root: string): Promise<void> {
  const cutoff = Date.now() - orphanGraceMs;
  for (const entry of await fs.readdir(root, { withFileTypes: true })) {
    const match = workName.exec(entry.name);
    if (!match || !entry.isDirectory()) continue;
    const directory = path.join(root, entry.name);
    const stat = await fs.lstat(directory).catch(() => undefined);
    if (!stat?.isDirectory() || stat.mtimeMs > cutoff || !ownerExited(Number(match[1]))) continue;
    await removePath(directory).catch(() => {});
  }
}

/** Rebuildable cache for check-only results. It never participates in authority state. */
export class UpdateCheckCacheStore {
  private readonly rootPath: string;

  constructor(private readonly stateRoot: string) {
    this.rootPath = path.join(stateRoot, "catalog", "update-checks");
  }

  async createWorkspace(): Promise<string> {
    let root = await fs.realpath(this.stateRoot);
    for (const part of ["catalog", "update-checks", "work"]) {
      root = path.join(root, part);
      await fs.mkdir(root, { mode: 0o700 }).catch((error: NodeJS.ErrnoException) => {
        if (error.code !== "EEXIST") throw error;
      });
      if (!(await fs.lstat(root)).isDirectory()) throw new Error("Unsafe update check workspace.");
    }
    await reclaimInterruptedChecks(root);
    const directory = path.join(root, `check-${process.pid}-${randomUUID()}`);
    await fs.mkdir(directory, { mode: 0o700 });
    return directory;
  }

  async write(sourceId: string, result: UpdateCheckResult): Promise<void> {
    await ensureDir(this.rootPath);
    await writeJsonFile(this.pathFor(sourceId), result);
  }

  async read(sourceId: string): Promise<UpdateCheckResult | undefined> {
    return readJsonFile<UpdateCheckResult | undefined>(this.pathFor(sourceId), undefined);
  }

  getPath(sourceId: string): string {
    return this.pathFor(sourceId);
  }

  private pathFor(sourceId: string): string {
    const safeId = encodeURIComponent(sourceId).replace(/%/g, "_");
    return path.join(this.rootPath, `${safeId}.json`);
  }
}
