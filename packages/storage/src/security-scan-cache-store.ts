import path from "node:path";
import type { SecurityScanReport } from "@skill-flow/domain/types";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { ensureDir, readJsonFile, writeJsonFile } from "@skill-flow/integration/utils/fs";

/** Rebuildable cache for local security reports. It is deliberately separate from authority state. */
export class SecurityScanCacheStore {
  private initPromise: Promise<void> | undefined;

  constructor(private readonly stateRoot = getStateRoot()) {}

  get cacheRoot(): string {
    return path.join(this.stateRoot, "catalog", "security-scans");
  }

  async read(
    rootContentHash: string,
    scannerRevision: string,
  ): Promise<SecurityScanReport | undefined> {
    await this.init();
    const cachePath = this.pathFor(rootContentHash, scannerRevision);
    const report = await readJsonFile<SecurityScanReport | null>(cachePath, null);
    return report && report.rootContentHash === rootContentHash
      && report.scannerRevision === scannerRevision
      ? report
      : undefined;
  }

  async write(report: SecurityScanReport): Promise<void> {
    await this.init();
    await writeJsonFile(this.pathFor(report.rootContentHash, report.scannerRevision), report);
  }

  private pathFor(rootContentHash: string, scannerRevision: string): string {
    const safeRevision = scannerRevision.replace(/[^a-zA-Z0-9._-]/g, "_");
    return path.join(this.cacheRoot, `${rootContentHash}-${safeRevision}.json`);
  }

  private async init(): Promise<void> {
    this.initPromise ??= ensureDir(this.cacheRoot);
    await this.initPromise;
  }
}
