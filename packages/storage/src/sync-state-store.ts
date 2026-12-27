import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import {
  LOCAL_SYNC_STATE_SCHEMA_VERSION,
  PortableSyncValidationError,
  assertLocalSyncStateFile,
  assertPortableStateEnvelopeV1,
  assertPortableStateManifestMetaV1,
  assertPortableSyncBindingV1,
  assertPortableSyncPreferencesV1,
  assertPortableSyncSourceV1,
  assertPortableSyncTombstoneV1,
  assertSafeSyncId,
  isSafeSyncId,
  type LocalSyncStateFile,
  type PortableStateEnvelopeV1,
  type PortableStateManifestMetaV1,
  type PortableSyncBindingV1,
  type PortableSyncSourceV1,
  type PortableSyncTombstoneV1,
} from "@skill-flow/domain";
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
 * Writes a PortableStateEnvelopeV1 in the split-file bundle layout:
 * - manifest-meta.json
 * - sources/<syncId>.json
 * - bindings/<syncId>.json
 * - tombstones.json
 * - preferences.json
 *
 * Every syncId is strictly validated against path traversal before resolving file paths,
 * and every file is written atomically via temp-file + rename.
 */
export async function writePortableBundle(
  bundleDir: string,
  envelope: PortableStateEnvelopeV1,
): Promise<void> {
  try {
    assertPortableStateEnvelopeV1(envelope, "envelope");
  } catch (error) {
    if (error instanceof PortableSyncValidationError) {
      throw new SyncStateStoreError(
        error.code === "PORTABLE_SYNC_UNSAFE_ID"
          ? "PORTABLE_BUNDLE_PATH_UNSAFE"
          : "PORTABLE_BUNDLE_INVALID",
        error.message,
        bundleDir,
      );
    }
    throw error;
  }

  const resolvedBundleDir = path.resolve(bundleDir);
  const sourcesDir = path.join(resolvedBundleDir, BUNDLE_SOURCES_DIR);
  const bindingsDir = path.join(resolvedBundleDir, BUNDLE_BINDINGS_DIR);

  await fs.mkdir(sourcesDir, { recursive: true });
  await fs.mkdir(bindingsDir, { recursive: true });

  const writtenSourceFiles = new Set<string>();
  for (const syncId of Object.keys(envelope.sources).sort()) {
    const filePath = resolveContainedBundleEntityPath(sourcesDir, syncId);
    await writeJsonAtomic(filePath, envelope.sources[syncId]);
    writtenSourceFiles.add(`${syncId}.json`);
  }

  const writtenBindingFiles = new Set<string>();
  for (const syncId of Object.keys(envelope.bindings).sort()) {
    const filePath = resolveContainedBundleEntityPath(bindingsDir, syncId);
    await writeJsonAtomic(filePath, envelope.bindings[syncId]);
    writtenBindingFiles.add(`${syncId}.json`);
  }

  await removeStaleBundleEntityFiles(sourcesDir, writtenSourceFiles);
  await removeStaleBundleEntityFiles(bindingsDir, writtenBindingFiles);

  await writeJsonAtomic(
    path.join(resolvedBundleDir, BUNDLE_TOMBSTONES_FILE),
    sortRecordByKeys(envelope.tombstones),
  );
  await writeJsonAtomic(
    path.join(resolvedBundleDir, BUNDLE_PREFERENCES_FILE),
    envelope.preferences,
  );

  const meta: PortableStateManifestMetaV1 = {
    schemaVersion: envelope.schemaVersion,
    deviceId: envelope.deviceId,
    revision: envelope.revision,
    exportedAt: envelope.exportedAt,
    contentDigest: envelope.contentDigest,
  };
  await writeJsonAtomic(path.join(resolvedBundleDir, BUNDLE_MANIFEST_META_FILE), meta);
}

/**
 * Reads and validates a split-file portable bundle from `bundleDir`.
 * Returns `undefined` when `manifest-meta.json` does not yet exist.
 */
export async function readPortableBundle(
  bundleDir: string,
): Promise<PortableStateEnvelopeV1 | undefined> {
  const resolvedBundleDir = path.resolve(bundleDir);
  const metaPath = path.join(resolvedBundleDir, BUNDLE_MANIFEST_META_FILE);

  const rawMeta = await readBundleJsonFile(metaPath, { allowMissing: true });
  if (rawMeta === undefined) {
    return undefined;
  }
  validateBundlePart(metaPath, () => assertPortableStateManifestMetaV1(rawMeta, "manifestMeta"));
  const meta = rawMeta as PortableStateManifestMetaV1;

  const sourcesDir = path.join(resolvedBundleDir, BUNDLE_SOURCES_DIR);
  const bindingsDir = path.join(resolvedBundleDir, BUNDLE_BINDINGS_DIR);
  const tombstonesPath = path.join(resolvedBundleDir, BUNDLE_TOMBSTONES_FILE);
  const preferencesPath = path.join(resolvedBundleDir, BUNDLE_PREFERENCES_FILE);

  const sources = await readBundleEntityDirectory<PortableSyncSourceV1>(
    sourcesDir,
    "source",
    (parsed, entityPath) => {
      validateBundlePart(entityPath, () => assertPortableSyncSourceV1(parsed, "source"));
      return parsed as PortableSyncSourceV1;
    },
  );

  const bindings = await readBundleEntityDirectory<PortableSyncBindingV1>(
    bindingsDir,
    "binding",
    (parsed, entityPath) => {
      validateBundlePart(entityPath, () => assertPortableSyncBindingV1(parsed, "binding"));
      return parsed as PortableSyncBindingV1;
    },
  );

  const rawTombstones = await readBundleJsonFile(tombstonesPath, { allowMissing: true });
  const tombstones: Record<string, PortableSyncTombstoneV1> = {};
  if (rawTombstones !== undefined) {
    if (!isRecord(rawTombstones)) {
      throw new SyncStateStoreError(
        "PORTABLE_BUNDLE_INVALID",
        "tombstones.json must contain a JSON object.",
        tombstonesPath,
      );
    }
    for (const [syncId, entry] of Object.entries(rawTombstones)) {
      validateBundlePart(tombstonesPath, () => {
        assertSafeSyncId(syncId, `tombstones.${syncId}`);
        assertPortableSyncTombstoneV1(entry, `tombstones.${syncId}`);
        if (entry.syncId !== syncId) {
          throw new PortableSyncValidationError(
            "PORTABLE_SYNC_INVALID",
            `tombstones.${syncId}.syncId must match map key '${syncId}'.`,
          );
        }
      });
      tombstones[syncId] = entry as PortableSyncTombstoneV1;
    }
  }

  const rawPreferences = await readBundleJsonFile(preferencesPath, { allowMissing: false });
  validateBundlePart(preferencesPath, () =>
    assertPortableSyncPreferencesV1(rawPreferences, "preferences"),
  );

  const envelope: PortableStateEnvelopeV1 = {
    schemaVersion: meta.schemaVersion,
    deviceId: meta.deviceId,
    revision: meta.revision,
    exportedAt: meta.exportedAt,
    contentDigest: meta.contentDigest,
    sources,
    bindings,
    tombstones,
    preferences: rawPreferences as PortableStateEnvelopeV1["preferences"],
  };

  validateBundlePart(resolvedBundleDir, () =>
    assertPortableStateEnvelopeV1(envelope, "envelope"),
  );
  return envelope;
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

async function readBundleEntityDirectory<T extends { syncId: string }>(
  dirPath: string,
  entityLabel: string,
  parseAndValidate: (value: unknown, filePath: string) => T,
): Promise<Record<string, T>> {
  const result: Record<string, T> = {};
  let entries: Array<{ name: string; isFile: () => boolean; isSymbolicLink: () => boolean }>;
  try {
    entries = await fs.readdir(dirPath, { withFileTypes: true });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") {
      return result;
    }
    throw error;
  }

  entries.sort((left, right) => left.name.localeCompare(right.name));
  for (const entry of entries) {
    // Ignore hidden files such as atomic temp files or .icloud placeholders.
    if (entry.name.startsWith(".")) {
      continue;
    }
    if (!entry.name.endsWith(".json")) {
      continue;
    }
    const stem = entry.name.slice(0, -".json".length);
    const entityPath = resolveContainedBundleEntityPath(dirPath, stem);
    if (entry.isSymbolicLink()) {
      throw new SyncStateStoreError(
        "PORTABLE_BUNDLE_PATH_UNSAFE",
        `Symbolic link is not allowed in portable bundle ${entityLabel} directory: ${entry.name}`,
        entityPath,
      );
    }
    if (!entry.isFile()) {
      continue;
    }
    const raw = await readBundleJsonFile(entityPath, { allowMissing: false });
    const validated = parseAndValidate(raw, entityPath);
    if (validated.syncId !== stem) {
      throw new SyncStateStoreError(
        "PORTABLE_BUNDLE_INVALID",
        `Portable bundle ${entityLabel} file '${entry.name}' has mismatched syncId '${validated.syncId}'.`,
        entityPath,
      );
    }
    result[stem] = validated;
  }

  return result;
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

async function readBundleJsonFile(
  filePath: string,
  options: { allowMissing: boolean },
): Promise<unknown> {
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

  const raw = await fs.readFile(filePath, "utf8");
  try {
    return JSON.parse(stripUtf8Bom(raw)) as unknown;
  } catch (error) {
    throw new SyncStateStoreError(
      "PORTABLE_BUNDLE_INVALID",
      `Portable bundle file '${path.basename(filePath)}' is not valid JSON: ${error instanceof Error ? error.message : String(error)}`,
      filePath,
    );
  }
}

function validateBundlePart(filePath: string, fn: () => void): void {
  try {
    fn();
  } catch (error) {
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
  const dir = path.dirname(filePath);
  const baseName = path.basename(filePath);
  await fs.mkdir(dir, { recursive: true });
  const tempPath = path.join(dir, `.${baseName}.${process.pid}.${crypto.randomUUID()}.tmp`);
  try {
    await fs.writeFile(tempPath, `${JSON.stringify(payload, null, 2)}\n`, "utf8");
    await fs.rename(tempPath, filePath);
  } finally {
    await fs.rm(tempPath, { force: true }).catch(() => {});
  }
}

function sortRecordByKeys<T>(record: Record<string, T>): Record<string, T> {
  const sorted: Record<string, T> = {};
  for (const key of Object.keys(record).sort()) {
    const value = record[key];
    if (value !== undefined) {
      sorted[key] = value;
    }
  }
  return sorted;
}

function stripUtf8Bom(text: string): string {
  return text.charCodeAt(0) === 0xFEFF ? text.slice(1) : text;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
