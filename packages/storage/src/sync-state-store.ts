import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import {
  LOCAL_SYNC_STATE_SCHEMA_VERSION,
  PortableSyncValidationError,
  assertLocalSyncStateFile,
  assertPortableStateEnvelopeV1,
  assertPortableStateManifestMetaV1,
  isSafeSyncId,
  type LocalSyncStateFile,
  type PortableStateEnvelope,
  type PortableStateEnvelopeV2,
} from "@skill-flow/domain";
import { parsePortableBundle, serializePortableBundle } from "./portable-bundle-files.js";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { withFileLock } from "@skill-flow/integration/utils/fs";

const SYNC_STATE_FILE_NAME = "sync-state.json";
const SYNC_STATE_LOCK_NAME = ".sync-state.lock";

const BUNDLE_MANIFEST_META_FILE = "manifest-meta.json";
const BUNDLE_TOMBSTONES_FILE = "tombstones.json";
const BUNDLE_PREFERENCES_FILE = "preferences.json";
const BUNDLE_SOURCES_DIR = "sources";
const BUNDLE_BINDINGS_DIR = "bindings";

export type SyncStateStoreErrorCode =
  | "SYNC_STATE_INVALID"
  | "SYNC_STATE_SCHEMA_UNSUPPORTED"
  | "PORTABLE_BUNDLE_INVALID"
  | "PORTABLE_BUNDLE_PATH_UNSAFE";

export class SyncStateStoreError extends Error {
  constructor(
    readonly code: SyncStateStoreErrorCode,
    message: string,
    readonly filePath: string,
  ) {
    super(message);
    this.name = "SyncStateStoreError";
  }
}

export function createInitialLocalSyncState(options: {
  deviceId?: string;
  enabled?: boolean;
} = {}): LocalSyncStateFile {
  return {
    schemaVersion: LOCAL_SYNC_STATE_SCHEMA_VERSION,
    deviceId: options.deviceId?.trim() || `dev_${crypto.randomUUID()}`,
    enabled: options.enabled ?? false,
    lastSyncedRevision: 0,
    syncIdBySourceId: {},
    sourceIdBySyncId: {},
    localPathOverridesBySyncId: {},
  };
}

export class SyncStateStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get rootPath(): string {
    return this.stateRoot;
  }

  get filePath(): string {
    return path.join(this.stateRoot, SYNC_STATE_FILE_NAME);
  }

  get lockPath(): string {
    return path.join(this.stateRoot, SYNC_STATE_LOCK_NAME);
  }

  async read(): Promise<LocalSyncStateFile | undefined> {
    return this.withLock(async () => this.readExisting());
  }

  /**
   * Lock-free, zero-write read safe because sync-state.json is atomically replaced via rename.
   */
  async readReadonly(): Promise<LocalSyncStateFile | undefined> {
    return this.readExisting();
  }

  /**
   * Ensures sync-state.json exists with a stable generated deviceId.
   * Existing valid state is returned unchanged without regenerating deviceId or dropping mappings.
   */
  async ensureInitialized(options: {
    deviceId?: string;
    enabled?: boolean;
  } = {}): Promise<LocalSyncStateFile> {
    return this.withLock(async () => {
      const existing = await this.readExisting();
      if (existing) {
        return existing;
      }
      const initial = createInitialLocalSyncState(options);
      this.validateSyncState(initial);
      await writeJsonAtomic(this.filePath, initial);
      return initial;
    });
  }

  async write(state: LocalSyncStateFile): Promise<void> {
    this.validateSyncState(state);
    await this.withLock(async () => {
      await writeJsonAtomic(this.filePath, state);
    });
  }

  async update(
    mutate: (current: LocalSyncStateFile) => LocalSyncStateFile,
  ): Promise<LocalSyncStateFile> {
    return this.withLock(async () => {
      const current = (await this.readExisting()) ?? createInitialLocalSyncState();
      const next = mutate(current);
      this.validateSyncState(next);
      await writeJsonAtomic(this.filePath, next);
      return next;
    });
  }

  async setLocalPathOverride(
    syncId: string,
    localPath: string | null,
  ): Promise<LocalSyncStateFile> {
    assertSafeSyncIdOrThrowStoreError(syncId, this.filePath);
    return this.update((current) => {
      const localPathOverridesBySyncId = { ...current.localPathOverridesBySyncId };
      if (localPath === null || localPath.trim().length === 0) {
        delete localPathOverridesBySyncId[syncId];
      } else {
        localPathOverridesBySyncId[syncId] = localPath.trim();
      }
      return {
        ...current,
        localPathOverridesBySyncId,
      };
    });
  }

  async setSourceMapping(sourceId: string, syncId: string): Promise<LocalSyncStateFile> {
    const trimmedSourceId = sourceId.trim();
    if (!trimmedSourceId) {
      throw new SyncStateStoreError(
        "SYNC_STATE_INVALID",
        "sourceId must be a non-empty string.",
        this.filePath,
      );
    }
    assertSafeSyncIdOrThrowStoreError(syncId, this.filePath);

    return this.update((current) => {
      const syncIdBySourceId = { ...current.syncIdBySourceId };
      const sourceIdBySyncId = { ...current.sourceIdBySyncId };

      const previousSyncId = syncIdBySourceId[trimmedSourceId];
      if (previousSyncId && previousSyncId !== syncId) {
        delete sourceIdBySyncId[previousSyncId];
      }
      const previousSourceId = sourceIdBySyncId[syncId];
      if (previousSourceId && previousSourceId !== trimmedSourceId) {
        delete syncIdBySourceId[previousSourceId];
      }

      syncIdBySourceId[trimmedSourceId] = syncId;
      sourceIdBySyncId[syncId] = trimmedSourceId;

      return {
        ...current,
        syncIdBySourceId,
        sourceIdBySyncId,
      };
    });
  }

  private async readExisting(): Promise<LocalSyncStateFile | undefined> {
    let raw: string;
    try {
      raw = await fs.readFile(this.filePath, "utf8");
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") {
        return undefined;
      }
      throw error;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(stripUtf8Bom(raw)) as unknown;
    } catch (error) {
      throw new SyncStateStoreError(
        "SYNC_STATE_INVALID",
        `Local sync state file is not valid JSON: ${error instanceof Error ? error.message : String(error)}`,
        this.filePath,
      );
    }

    this.validateSyncState(parsed);
    return parsed;
  }

  private validateSyncState(value: unknown): asserts value is LocalSyncStateFile {
    try {
      assertLocalSyncStateFile(value, "syncState");
    } catch (error) {
      if (error instanceof PortableSyncValidationError) {
        throw new SyncStateStoreError(
          error.code === "PORTABLE_SYNC_SCHEMA_UNSUPPORTED"
            ? "SYNC_STATE_SCHEMA_UNSUPPORTED"
            : "SYNC_STATE_INVALID",
          error.message,
          this.filePath,
        );
      }
      throw error;
    }
  }

  private async withLock<T>(task: () => Promise<T>): Promise<T> {
    await fs.mkdir(this.stateRoot, { recursive: true });
    return withFileLock(this.lockPath, task, {
      metadata: {
        command: process.argv.join(" "),
        pid: process.pid,
        startedAt: new Date().toISOString(),
      },
    });
  }
}

/**
 * Writes a v2 portable envelope in the split-file bundle layout:
 * - manifest-meta.json
 * - sources/<syncId>.json
 * - bindings/<syncId>.json
 * - tombstones.json
 * - preferences.json
 * - virtual-groups.json
 *
 * Every syncId is strictly validated against path traversal before resolving file paths,
 * and every file is written atomically via temp-file + rename.
 */
export async function writePortableBundle(
  bundleDir: string,
  envelope: PortableStateEnvelope,
): Promise<void> {
  validateBundlePart(bundleDir, () => assertPortableStateEnvelopeV1(envelope));
  const resolvedBundleDir = path.resolve(bundleDir);
  const metaPath = path.join(resolvedBundleDir, BUNDLE_MANIFEST_META_FILE);
  const previous = await readBundleText(metaPath, { allowMissing: true });
  if (previous !== undefined) validateBundlePart(metaPath, () => assertPortableStateManifestMetaV1(JSON.parse(previous)));
  const files = serializePortableBundle(envelope);
  for (const directory of [BUNDLE_SOURCES_DIR, BUNDLE_BINDINGS_DIR]) {
    const dir = path.join(resolvedBundleDir, directory);
    await fs.mkdir(dir, { recursive: true });
    const written = new Set<string>();
    for (const [relativePath, data] of Object.entries(files)) {
      if (!relativePath.startsWith(directory + "/")) continue;
      const name = path.basename(relativePath);
      await writeTextAtomic(resolveContainedBundleEntityPath(dir, name.slice(0, -5)), data);
      written.add(name);
    }
    await removeStaleBundleEntityFiles(dir, written);
  }
  for (const name of [BUNDLE_TOMBSTONES_FILE, BUNDLE_PREFERENCES_FILE, "virtual-groups.json", BUNDLE_MANIFEST_META_FILE]) {
    await writeTextAtomic(path.join(resolvedBundleDir, name), files[name]!);
  }
}

/** A missing manifest means no committed bundle. Validate all files before upgrading v1. */
export async function readPortableBundle(bundleDir: string): Promise<PortableStateEnvelopeV2 | undefined> {
  const root = path.resolve(bundleDir);
  const metaPath = path.join(root, BUNDLE_MANIFEST_META_FILE);
  const meta = await readBundleText(metaPath, { allowMissing: true });
  if (meta === undefined) return undefined;
  validateBundlePart(metaPath, () => assertPortableStateManifestMetaV1(JSON.parse(meta)));
  const files: Record<string, string> = { [BUNDLE_MANIFEST_META_FILE]: meta };
  for (const directory of [BUNDLE_SOURCES_DIR, BUNDLE_BINDINGS_DIR]) {
    const dir = path.join(root, directory);
    let entries;
    try {
      entries = await fs.readdir(dir, { withFileTypes: true });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") continue;
      throw error;
    }
    for (const { name } of entries) {
      if (name.startsWith(".") || !name.endsWith(".json")) continue;
      const file = resolveContainedBundleEntityPath(dir, name.slice(0, -5));
      files[directory + "/" + name] = (await readBundleText(file, { allowMissing: false }))!;
    }
  }
  for (const name of [BUNDLE_TOMBSTONES_FILE, BUNDLE_PREFERENCES_FILE, "virtual-groups.json"]) {
    const value = await readBundleText(path.join(root, name), { allowMissing: name === "virtual-groups.json" });
    if (value !== undefined) files[name] = value;
  }
  try {
    return parsePortableBundle(files);
  } catch (error) {
    throw new SyncStateStoreError("PORTABLE_BUNDLE_INVALID", String(error), root);
  }
}

/**
 * Resolves `<subDir>/<syncId>.json` while strictly preventing path traversal.
 */
export function resolveContainedBundleEntityPath(subDir: string, syncId: string): string {
  if (!isSafeSyncId(syncId)) {
    throw new SyncStateStoreError(
      "PORTABLE_BUNDLE_PATH_UNSAFE",
      `Unsafe syncId '${syncId}' rejected for portable bundle path.`,
      subDir,
    );
  }
  const resolvedSubDir = path.resolve(subDir);
  const candidate = path.resolve(resolvedSubDir, `${syncId}.json`);
  if (!candidate.startsWith(`${resolvedSubDir}${path.sep}`)) {
    throw new SyncStateStoreError(
      "PORTABLE_BUNDLE_PATH_UNSAFE",
      `Resolved bundle path '${candidate}' escapes '${resolvedSubDir}'.`,
      candidate,
    );
  }
  return candidate;
}

async function removeStaleBundleEntityFiles(
  dirPath: string,
  keepFileNames: Set<string>,
): Promise<void> {
  let entries: Array<{ name: string; isFile: () => boolean }>;
  try {
    entries = await fs.readdir(dirPath, { withFileTypes: true });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") {
      return;
    }
    throw error;
  }

  for (const entry of entries) {
    if (entry.name.startsWith(".") || !entry.name.endsWith(".json")) {
      continue;
    }
    if (!keepFileNames.has(entry.name) && entry.isFile()) {
      const stem = entry.name.slice(0, -".json".length);
      if (isSafeSyncId(stem)) {
        const filePath = resolveContainedBundleEntityPath(dirPath, stem);
        await fs.rm(filePath, { force: true });
      }
    }
  }
}

async function readBundleText(
  filePath: string,
  options: { allowMissing: boolean },
): Promise<string | undefined> {
  let stats;
  try {
    stats = await fs.lstat(filePath);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT" && options.allowMissing) {
      return undefined;
    }
    if ((error as NodeJS.ErrnoException).code === "ENOENT") {
      throw new SyncStateStoreError(
        "PORTABLE_BUNDLE_INVALID",
        `Required portable bundle file is missing: ${path.basename(filePath)}`,
        filePath,
      );
    }
    throw error;
  }

  if (stats.isSymbolicLink()) {
    throw new SyncStateStoreError(
      "PORTABLE_BUNDLE_PATH_UNSAFE",
      `Symbolic link is not allowed in portable bundle: ${path.basename(filePath)}`,
      filePath,
    );
  }

  return stripUtf8Bom(await fs.readFile(filePath, "utf8"));
}

function validateBundlePart(filePath: string, fn: () => void): void {
  try {
    fn();
  } catch (error) {
    if (error instanceof SyntaxError) {
      throw new SyncStateStoreError("PORTABLE_BUNDLE_INVALID", error.message, filePath);
    }
    if (error instanceof PortableSyncValidationError) {
      throw new SyncStateStoreError(
        error.code === "PORTABLE_SYNC_UNSAFE_ID"
          ? "PORTABLE_BUNDLE_PATH_UNSAFE"
          : "PORTABLE_BUNDLE_INVALID",
        error.message,
        filePath,
      );
    }
    throw error;
  }
}

function assertSafeSyncIdOrThrowStoreError(syncId: string, filePath: string): void {
  if (!isSafeSyncId(syncId)) {
    throw new SyncStateStoreError(
      "PORTABLE_BUNDLE_PATH_UNSAFE",
      `Unsafe syncId '${syncId}'.`,
      filePath,
    );
  }
}

async function writeJsonAtomic(filePath: string, payload: unknown): Promise<void> {
  return writeTextAtomic(filePath, JSON.stringify(payload, null, 2) + "\n");
}

async function writeTextAtomic(filePath: string, data: string): Promise<void> {
  const dir = path.dirname(filePath);
  const baseName = path.basename(filePath);
  await fs.mkdir(dir, { recursive: true });
  const tempPath = path.join(dir, `.${baseName}.${process.pid}.${crypto.randomUUID()}.tmp`);
  try {
    await fs.writeFile(tempPath, data, "utf8");
    await fs.rename(tempPath, filePath);
  } finally {
    await fs.rm(tempPath, { force: true }).catch(() => {});
  }
}

function stripUtf8Bom(text: string): string {
  return text.charCodeAt(0) === 0xFEFF ? text.slice(1) : text;
}
