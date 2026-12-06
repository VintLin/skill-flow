import path from "node:path";
import type { UpdateCheckResult } from "@skill-flow/domain/types";
import {
  ensureDir,
  readJsonFile,
  writeJsonFile,
} from "@skill-flow/integration/utils/fs";

/** Rebuildable cache for check-only results. It never participates in authority state. */
export class UpdateCheckCacheStore {
  private readonly rootPath: string;

  constructor(stateRoot: string) {
    this.rootPath = path.join(stateRoot, "catalog", "update-checks");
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
