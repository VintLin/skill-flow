import { AsyncLocalStorage } from "node:async_hooks";
import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type {
  CollectionsFile,
  LockFile,
  ManifestFile,
  MigrationGeneration,
  PreferencesFile,
  ProjectionRecord,
} from "@skill-flow/domain/types";
import {
  stripUtf8Bom,
  writeCollections,
  writeLock,
  writeManifest,
  writePreferences,
} from "./state-schema.js";
import { withFileLock } from "@skill-flow/integration/utils/fs";

const MIGRATION_COMMAND = "skill-flow migrate-state --to v2";
const PROJECTION_STATUSES = new Set<ProjectionRecord["status"]>(["active", "removed", "blocked"]);
const LOCAL_SOURCE_MODES = new Set(["copy", "live"]);
const SOURCE_AVAILABILITY_STATUSES = new Set(["available", "missing", "downloading", "blocked"]);
const AUTHORITY_FILES = [
  "manifest.json",
  "lock.json",
  "preferences.json",
  "collections.json",
] as const;
const MIGRATION_GENERATION_PATTERN = /^mg_/;

type AuthorityFileName = typeof AUTHORITY_FILES[number];

export type StateStoreState = {
  manifest: ManifestFile;
  lockFile: LockFile;
  preferences: PreferencesFile;
  collections: CollectionsFile;
};

export type StateStoreErrorCode =
  | "STATE_MIGRATION_REQUIRED"
  | "STATE_MIGRATION_BLOCKED"
  | "STATE_SCHEMA_UNSUPPORTED"
  | "STATE_WRITE_ROLLBACK_FAILED";

export class StateStoreError extends Error {
  readonly reasonCode: StateStoreErrorCode;

  constructor(
    readonly code: StateStoreErrorCode,
    message: string,
    readonly path?: string,
    readonly details?: Record<string, unknown>,
  ) {
    super(message);
    this.name = "StateStoreError";
    this.reasonCode = code;
  }
}

export class StateStore {
  private initPromise: Promise<void> | undefined;
  private ioQueue: Promise<void> = Promise.resolve();
  private readonly mutationLockContext = new AsyncLocalStorage<boolean>();

  constructor(private readonly stateRoot: string) {}

  get rootPath(): string {
    return this.stateRoot;
  }

  get manifestPath(): string {
    return path.join(this.stateRoot, "manifest.json");
  }

  get lockPath(): string {
    return path.join(this.stateRoot, "lock.json");
  }

  get preferencesPath(): string {
    return path.join(this.stateRoot, "preferences.json");
  }

  get collectionsPath(): string {
    return path.join(this.stateRoot, "collections.json");
  }

  async init(): Promise<void> {
    if (!this.initPromise) {
      this.initPromise = this.initializeState().catch((error) => {
        this.initPromise = undefined;
        throw error;
      });
    }
    await this.initPromise;
  }

  async readState(): Promise<StateStoreState> {
    return this.withIoLock(async () => {
      await this.init();
      const [manifest, lockFile, preferences, collections] = await Promise.all([
        this.readManifestRaw(),
        this.readLockRaw(),
        this.readPreferencesRaw(),
        this.readCollectionsRaw(),
      ]);
      assertMigrationGenerationMatch(
        this.stateRoot,
        manifest,
        lockFile,
        preferences,
        collections,
      );
      assertCrossFileSourceInvariants(this.lockPath, manifest, lockFile);
      return { manifest, lockFile, preferences, collections };
    });
  }

  /** Inspect existing authority without initialization, migration, or filesystem locks. */
  async readStateReadonly(): Promise<StateStoreState | undefined> {
    return this.withIoLock(async () => {
      const present = await Promise.all(AUTHORITY_FILES.map(async (name) => {
        try {
          await fs.lstat(this.getAuthorityPath(name));
          return true;
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code === "ENOENT") return false;
          throw error;
        }
      }));
      if (present.every((exists) => !exists)) return undefined;
      const [manifest, lockFile, preferences, collections] = await Promise.all([
        this.readManifestRaw(), this.readLockRaw(), this.readPreferencesRaw(), this.readCollectionsRaw(),
      ]);
      assertMigrationGenerationMatch(this.stateRoot, manifest, lockFile, preferences, collections);
      assertCrossFileSourceInvariants(this.lockPath, manifest, lockFile);
      return { manifest, lockFile, preferences, collections };
    });
  }

  async readManifest(): Promise<ManifestFile> {
    return this.withIoLock(async () => {
      await this.init();
      return this.readManifestRaw();
    });
  }

  async writeManifest(manifest: ManifestFile): Promise<void> {
    await this.withIoLock(async () => {
      await this.init();
      assertManifestFile(manifest, this.manifestPath);
      await this.assertMigrationGenerationMatchesExistingAuthorityFiles({
        manifest,
      });
      await writeManifest(this.stateRoot, manifest);
    });
  }

  async readLock(): Promise<LockFile> {
    return this.withIoLock(async () => {
      await this.init();
      return this.readLockRaw();
    });
  }

  async writeLock(lockFile: LockFile): Promise<void> {
    await this.withIoLock(async () => {
      await this.init();
      const normalizedLock = normalizeLockFile(lockFile);
      assertLockFile(normalizedLock, this.lockPath);
      await this.assertMigrationGenerationMatchesExistingAuthorityFiles({
        lockFile: normalizedLock,
      });
      await writeLock(this.stateRoot, normalizedLock);
    });
  }

  async readPreferences(): Promise<PreferencesFile> {
    return this.withIoLock(async () => {
      await this.init();
      return this.readPreferencesRaw();
    });
  }

  async writePreferences(preferences: PreferencesFile): Promise<void> {
    await this.withIoLock(async () => {
      await this.init();
      assertPreferencesFile(preferences, this.preferencesPath);
      await this.assertMigrationGenerationMatchesExistingAuthorityFiles({
        preferences,
      });
      await writePreferences(this.stateRoot, preferences);
    });
  }

  async readCollections(): Promise<CollectionsFile> {
    return this.withIoLock(async () => {
      await this.init();
      return this.readCollectionsRaw();
    });
  }

  async writeCollections(collections: CollectionsFile): Promise<void> {
    await this.withIoLock(async () => {
      await this.init();
      assertCollectionsFile(collections, this.collectionsPath);
      await this.assertMigrationGenerationMatchesExistingAuthorityFiles({
        collections,
      });
      await writeCollections(this.stateRoot, collections);
    });
  }

  async writeState(state: StateStoreState): Promise<void> {
    await this.withIoLock(async () => {
      await this.init();
      await writeAuthorityStateTransaction(this.stateRoot, this.validateState(state));
    });
  }

  validateState(state: StateStoreState): StateStoreState {
    const normalizedLock = normalizeLockFile(state.lockFile);
    assertManifestFile(state.manifest, this.manifestPath);
    assertLockFile(normalizedLock, this.lockPath);
    assertPreferencesFile(state.preferences, this.preferencesPath);
    assertCollectionsFile(state.collections, this.collectionsPath);
    assertMigrationGenerationMatch(
      this.stateRoot,
      state.manifest,
      normalizedLock,
      state.preferences,
      state.collections,
    );
    assertCrossFileSourceInvariants(this.lockPath, state.manifest, normalizedLock);
    return { ...state, lockFile: normalizedLock };
  }

  async withMutationLock<T>(task: () => Promise<T>): Promise<T> {
    await this.init();
    if (this.mutationLockContext.getStore()) {
      return task();
    }
    return withFileLock(path.join(this.stateRoot, ".mutation.lock"), async () => {
      return this.mutationLockContext.run(true, task);
    }, {
      metadata: {
        command: process.argv.join(" "),
        pid: process.pid,
        startedAt: new Date().toISOString(),
      },
    });
  }

  private async initializeState(): Promise<void> {
    await fs.mkdir(this.stateRoot, { recursive: true });

    await withFileLock(path.join(this.stateRoot, ".init.lock"), async () => {
      const existingAuthorityFiles = await Promise.all(
        AUTHORITY_FILES.map(async (fileName) => pathExists(this.getAuthorityPath(fileName))),
      );
      if (existingAuthorityFiles.every((exists) => !exists)) {
        await this.createEmptyAuthorityFiles(createMigrationGeneration());
        return;
      }

      await this.readManifestRaw();
      await Promise.all([
        this.readLockRaw(),
        this.readPreferencesRaw(),
        this.readCollectionsRaw(),
      ]);
    });
  }

  private async createEmptyAuthorityFiles(migrationGeneration: MigrationGeneration): Promise<void> {
    await Promise.all([
      writeManifest(this.stateRoot, {
        schemaVersion: 2,
        migrationGeneration,
        sources: [],
        bindings: {},
      }),
      writeLock(this.stateRoot, {
        schemaVersion: 2,
        migrationGeneration,
        sources: {},
        leafInventory: [],
        projections: [],
      }),
      writePreferences(this.stateRoot, {
        schemaVersion: 2,
        migrationGeneration,
        pinnedSourceIds: [],
        selectedProjectScope: { kind: "global" },
        recentProjects: [],
        projectSourceDrafts: {},
        customTargets: [],
        agentDisplayOrder: [],
        projectScopePolicies: {},
      }),
      writeCollections(this.stateRoot, {
        schemaVersion: 2,
        migrationGeneration,
        collections: {},
      }),
    ]);
  }

  private readManifestRaw(): Promise<ManifestFile> {
    return readAuthorityFile(this.manifestPath, assertManifestFile).then(normalizeManifestFile);
  }

  private readLockRaw(): Promise<LockFile> {
    return readAuthorityFile(this.lockPath, assertLockFile).then(normalizeLockFile);
  }

  private readPreferencesRaw(): Promise<PreferencesFile> {
    return readAuthorityFile(this.preferencesPath, assertPreferencesFile).then((preferences) => ({
      ...preferences,
      projectScopePolicies: preferences.projectScopePolicies ?? {},
    }));
  }

  private readCollectionsRaw(): Promise<CollectionsFile> {
    return readAuthorityFile(this.collectionsPath, assertCollectionsFile);
  }

  private async assertMigrationGenerationMatchesExistingAuthorityFiles(
    nextState: Partial<StateStoreState>,
  ): Promise<void> {
    const [manifest, lockFile, preferences, collections] = await Promise.all([
      nextState.manifest ? Promise.resolve(nextState.manifest) : this.readManifestRaw(),
      nextState.lockFile ? Promise.resolve(nextState.lockFile) : this.readLockRaw(),
      nextState.preferences ? Promise.resolve(nextState.preferences) : this.readPreferencesRaw(),
      nextState.collections ? Promise.resolve(nextState.collections) : this.readCollectionsRaw(),
    ]);
    assertMigrationGenerationMatch(
      this.stateRoot,
      manifest,
      lockFile,
      preferences,
      collections,
    );
  }

  private getAuthorityPath(fileName: AuthorityFileName): string {
    return path.join(this.stateRoot, fileName);
  }

  private withIoLock<T>(operation: () => Promise<T>): Promise<T> {
    const run = this.ioQueue.then(operation, operation);
    this.ioQueue = run.then(
      () => undefined,
      () => undefined,
    );
    return run;
  }
}

type AuthorityTransactionFile = {
  targetPath: string;
  stagedPath: string;
  backupPath: string;
  payload: unknown;
};

async function writeAuthorityStateTransaction(
  stateRoot: string,
  state: StateStoreState,
): Promise<void> {
  await fs.mkdir(stateRoot, { recursive: true });
  const transactionId = `${process.pid}.${randomUUID()}`;
  const payloadByFile: Record<AuthorityFileName, unknown> = {
    "manifest.json": state.manifest,
    "lock.json": state.lockFile,
    "preferences.json": state.preferences,
    "collections.json": state.collections,
  };
  const files: AuthorityTransactionFile[] = AUTHORITY_FILES.map((fileName) => ({
    targetPath: path.join(stateRoot, fileName),
    stagedPath: path.join(stateRoot, `.${fileName}.${transactionId}.tmp`),
    backupPath: path.join(stateRoot, `.${fileName}.${transactionId}.bak`),
    payload: payloadByFile[fileName],
  }));

  try {
    await Promise.all(
      files.map((file) =>
        fs.writeFile(
          file.stagedPath,
          `${JSON.stringify(file.payload, null, 2)}\n`,
          "utf8",
        ),
      ),
    );
  } catch (error) {
    await cleanupAuthorityTransactionFiles(files);
    throw error;
  }

  try {
    await Promise.all(
      files.map((file) => fs.copyFile(file.targetPath, file.backupPath)),
    );
  } catch (error) {
    await cleanupAuthorityTransactionFiles(files);
    throw error;
  }

  const promoted: AuthorityTransactionFile[] = [];
  try {
    for (const file of files) {
      await fs.rename(file.stagedPath, file.targetPath);
      promoted.push(file);
    }
  } catch (error) {
    const rollbackErrors: string[] = [];
    let authorityMayContainNewState = false;
    for (const file of [...promoted].reverse()) {
      try {
        await fs.rm(file.targetPath, { force: true });
      } catch (rollbackError) {
        authorityMayContainNewState = true;
        rollbackErrors.push(
          `${path.basename(file.targetPath)} remove promoted file: ${String(rollbackError)}`,
        );
        continue;
      }
      try {
        await fs.rename(file.backupPath, file.targetPath);
      } catch (rollbackError) {
        rollbackErrors.push(
          `${path.basename(file.targetPath)} restore backup: ${String(rollbackError)}`,
        );
      }
    }
    if (rollbackErrors.length > 0) {
      await cleanupStagedAuthorityFiles(files);
      throw new StateStoreError(
        "STATE_WRITE_ROLLBACK_FAILED",
        "Authority state write failed, and the previous authority files could not be fully restored.",
        stateRoot,
        {
          writeError: String(error),
          rollbackErrors,
          authorityMayContainNewState,
        },
      );
    }
    await cleanupAuthorityTransactionFiles(files);
    throw error;
  }

  // All authority targets are committed at this point. Cleanup is best-effort:
  // surfacing a cleanup-only failure would invite callers to roll back data
  // that has already become authoritative.
  await cleanupAuthorityTransactionFiles(files);
}

async function cleanupAuthorityTransactionFiles(
  files: AuthorityTransactionFile[],
): Promise<void> {
  await Promise.all(files.flatMap((file) => [file.stagedPath, file.backupPath]).map(
    (filePath) => fs.rm(filePath, { force: true }).catch(() => {}),
  ));
}

async function cleanupStagedAuthorityFiles(
  files: AuthorityTransactionFile[],
): Promise<void> {
  await Promise.all(files.map((file) =>
    fs.rm(file.stagedPath, { force: true }).catch(() => {})
  ));
}

async function readAuthorityFile<T>(
  filePath: string,
  validate: (payload: unknown, filePath: string) => asserts payload is T,
): Promise<T> {
  let payload: unknown;
  let bomDetected = false;
  try {
    const raw = await fs.readFile(filePath, "utf8");
    bomDetected = raw.charCodeAt(0) === 0xFEFF;
    payload = JSON.parse(stripUtf8Bom(raw)) as unknown;
  } catch (error) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority file could not be read.",
      filePath,
      {
        cause: getFileErrorCode(error),
        ...(bomDetected ? { bomDetected } : {}),
      },
    );
  }

  validate(payload, filePath);
  return payload;
}

function assertManifestFile(payload: unknown, filePath: string): asserts payload is ManifestFile {
  assertAuthoritySchema(payload, filePath);
  assertArrayField(payload, filePath, "sources");
  assertRecordField(payload, filePath, "bindings");
  assertExternalManifestSources(payload.sources as unknown[], filePath);
  assertSparseTargets(payload.bindings, filePath);
  if (payload.virtualGroups !== undefined) {
    assertRecordField(payload, filePath, "virtualGroups");
    for (const [id, group] of Object.entries(payload.virtualGroups as Record<string, unknown>)) {
      if (!isRecord(group) || group.id !== id || !id.startsWith("vg_") ||
          [group.displayName, group.createdAt, group.updatedAt].some(value => typeof value !== "string" || !value.trim())) {
        throwInvalidAuthorityField(filePath, `virtualGroups.${id}`, "virtual group record");
      }
    }
  }
  if (payload.groupOwnershipBySourceId !== undefined) {
    assertRecordField(payload, filePath, "groupOwnershipBySourceId");
    for (const [id, rule] of Object.entries(payload.groupOwnershipBySourceId as Record<string, unknown>)) {
      if (!isRecord(rule) || (rule.defaultGroupId !== undefined && typeof rule.defaultGroupId !== "string") ||
          (rule.leafOwners !== undefined && (!isRecord(rule.leafOwners) ||
            Object.values(rule.leafOwners).some(owner => owner !== null && typeof owner !== "string")))) {
        throwInvalidAuthorityField(filePath, `groupOwnershipBySourceId.${id}`, "source ownership rule");
      }
    }
  }
}

function assertSparseTargets(bindings: unknown, filePath: string): void {
  if (!isRecord(bindings)) return;
  for (const [id, binding] of Object.entries(bindings)) {
    if (!isRecord(binding) || binding.enabledTargetsByLeafId === undefined) continue;
    const targets = binding.enabledTargetsByLeafId;
    if (!isRecord(targets) || Object.values(targets).some(list =>
      !Array.isArray(list) || list.some(value => typeof value !== "string" || !value.trim()))) {
      throwInvalidAuthorityField(filePath, `${id}.enabledTargetsByLeafId`, "map of target arrays");
    }
  }
}

function assertLockFile(payload: unknown, filePath: string): asserts payload is LockFile {
  assertAuthoritySchema(payload, filePath);
  assertRecordField(payload, filePath, "sources");
  assertArrayField(payload, filePath, "leafInventory");
  assertArrayField(payload, filePath, "projections");
  if (payload.routerProjections !== undefined) {
    assertArrayField(payload, filePath, "routerProjections");
  }
  assertLeafInventory(payload.leafInventory as unknown[], filePath);
  assertProjections(payload.projections as unknown[], filePath);
  assertExternalLockSources(payload.sources as Record<string, unknown>, filePath);
}

function assertExternalManifestSources(sources: unknown[], filePath: string): void {
  sources.forEach((source, index) => {
    if (!isRecord(source)) {
      throwInvalidAuthorityField(filePath, `sources[${index}]`, "object");
    }
    if (source.kind === "virtual-group") {
      throwInvalidAuthorityField(filePath, `sources[${index}].kind`, "persisted source kind");
    }
    if (source.localMode !== undefined) {
      if (typeof source.localMode !== "string" || !LOCAL_SOURCE_MODES.has(source.localMode)) {
        throwInvalidAuthorityField(filePath, `sources[${index}].localMode`, "'copy' or 'live'");
      }
      if (source.kind !== "local") {
        throwInvalidAuthorityField(filePath, `sources[${index}].localMode`, "absent for non-local source");
      }
      if (source.ownership === "external" && source.localMode === "live") {
        throwInvalidAuthorityField(filePath, `sources[${index}].localMode`, "not 'live' when ownership is 'external'");
      }
    }
    if (source.ownership === undefined || source.ownership === "managed") return;
    if (source.ownership !== "external") {
      throwInvalidAuthorityField(filePath, `sources[${index}].ownership`, "'managed' or 'external'");
    }
    if (source.kind !== "local") {
      throwInvalidAuthorityField(filePath, `sources[${index}].kind`, "'local' for external source");
    }
    assertObservedPaths(source.observedPaths, filePath, `sources[${index}].observedPaths`);
    if (source.updateSteps !== undefined) assertCommandSteps(source.updateSteps, filePath, `sources[${index}].updateSteps`);
    if (source.versionProbe !== undefined) assertCommandSteps([source.versionProbe], filePath, `sources[${index}].versionProbe`);
  });
}

function assertExternalLockSources(sources: Record<string, unknown>, filePath: string): void {
  Object.entries(sources).forEach(([sourceId, source]) => {
    if (!isRecord(source)) return;
    if (source.localMode !== undefined) {
      if (typeof source.localMode !== "string" || !LOCAL_SOURCE_MODES.has(source.localMode)) {
        throwInvalidAuthorityField(filePath, `sources.${sourceId}.localMode`, "'copy' or 'live'");
      }
      const provider = isRecord(source.revision) && typeof source.revision.provider === "string"
        ? source.revision.provider
        : undefined;
      if ((provider !== undefined && provider !== "local") || (typeof source.kind === "string" && source.kind !== "local")) {
        throwInvalidAuthorityField(filePath, `sources.${sourceId}.localMode`, "absent for non-local source");
      }
      if (source.ownership === "external" && source.localMode === "live") {
        throwInvalidAuthorityField(filePath, `sources.${sourceId}.localMode`, "not 'live' when ownership is 'external'");
      }
    }
    if (source.availability !== undefined) {
      if (typeof source.availability !== "string" || !SOURCE_AVAILABILITY_STATUSES.has(source.availability)) {
        throwInvalidAuthorityField(
          filePath,
          `sources.${sourceId}.availability`,
          "'available' | 'missing' | 'downloading' | 'blocked'",
        );
      }
    }
    if (source.ownership === undefined || source.ownership === "managed") return;
    if (source.ownership !== "external") {
      throwInvalidAuthorityField(filePath, `sources.${sourceId}.ownership`, "'managed' or 'external'");
    }
    assertObservedPaths(source.observedPaths, filePath, `sources.${sourceId}.observedPaths`);
  });
}

function assertCrossFileSourceInvariants(
  lockPath: string,
  manifest: ManifestFile,
  lockFile: LockFile,
): void {
  const manifestById = new Map(manifest.sources.map((source) => [source.id, source]));
  for (const [sourceId, lockSource] of Object.entries(lockFile.sources)) {
    const manifestSource = manifestById.get(sourceId);
    if (!manifestSource) continue;
    if (lockSource.localMode !== undefined && manifestSource.kind !== "local") {
      throwInvalidAuthorityField(lockPath, `sources.${sourceId}.localMode`, "absent for non-local source");
    }
    if (manifestSource.ownership === "external" && lockSource.localMode === "live") {
      throwInvalidAuthorityField(lockPath, `sources.${sourceId}.localMode`, "not 'live' when ownership is 'external'");
    }
  }
}

function assertObservedPaths(value: unknown, filePath: string, fieldPath: string): void {
  if (!Array.isArray(value) || value.length === 0) {
    throwInvalidAuthorityField(filePath, fieldPath, "non-empty array");
  }
  value.forEach((item, index) => {
    if (!isRecord(item) || typeof item.path !== "string" || typeof item.realPath !== "string" || typeof item.observedAt !== "string") {
      throwInvalidAuthorityField(filePath, `${fieldPath}[${index}]`, "{ path, realPath, observedAt }");
    }
  });
}

function assertCommandSteps(value: unknown, filePath: string, fieldPath: string): void {
  if (!Array.isArray(value) || value.length === 0) {
    throwInvalidAuthorityField(filePath, fieldPath, "non-empty command-step array");
  }
  value.forEach((item, index) => {
    if (!isRecord(item) || typeof item.executable !== "string" || !Array.isArray(item.args) || item.args.some((arg) => typeof arg !== "string")) {
      throwInvalidAuthorityField(filePath, `${fieldPath}[${index}]`, "{ executable, args: string[] }");
    }
    if (item.workingDirectory !== undefined && typeof item.workingDirectory !== "string") {
      throwInvalidAuthorityField(filePath, `${fieldPath}[${index}].workingDirectory`, "string");
    }
  });
}

function normalizeLockFile(lockFile: LockFile): LockFile {
  return {
    ...lockFile,
    sources: Object.fromEntries(
      Object.entries(lockFile.sources).map(([sourceId, source]) => {
        const {
          id: _discardId,
          locator: _discardLocator,
          kind: _discardKind,
          displayName: _discardDisplayName,
          originalDisplayName: _discardOriginalDisplayName,
          checkoutPath: _discardCheckoutPath,
          updatedAt: _discardUpdatedAt,
          invalidLeafs: _discardInvalidLeafs,
          invalidLeafPaths: _discardInvalidLeafPaths,
          commitSha: _discardCommitSha,
          ...currentSource
        } = source as typeof source & {
          id?: string;
          locator?: string;
          kind?: string;
          displayName?: string;
          originalDisplayName?: string;
          checkoutPath?: string;
          updatedAt?: string;
          invalidLeafs?: unknown[];
          invalidLeafPaths?: string[];
          commitSha?: string;
        };
        return [sourceId, currentSource];
      }),
    ),
    leafInventory: lockFile.leafInventory.map((leaf) => {
      const { displayName: _discardDisplayName, ...currentLeaf } = leaf as typeof leaf & {
        displayName?: string;
      };
      return currentLeaf;
    }),
  };
}

function normalizeManifestFile(manifest: ManifestFile): ManifestFile {
  return {
    ...manifest,
    bindings: Object.fromEntries(Object.entries(manifest.bindings).map(([sourceId, binding]) => [
      sourceId,
      {
        ...binding,
        ...(binding.directLeafIdsByTarget ? {
          directLeafIdsByTarget: Object.fromEntries(
            Object.entries(binding.directLeafIdsByTarget).map(([target, leafIds]) => [
              target,
              [...new Set(leafIds ?? [])],
            ]),
          ),
        } : {}),
      },
    ])),
  };
}

function assertPreferencesFile(
  payload: unknown,
  filePath: string,
): asserts payload is PreferencesFile {
  assertAuthoritySchema(payload, filePath);
  assertArrayField(payload, filePath, "pinnedSourceIds");
  assertRecordField(payload, filePath, "selectedProjectScope");
  assertArrayField(payload, filePath, "recentProjects");
  assertRecordField(payload, filePath, "projectSourceDrafts");
  for (const drafts of Object.values(payload.projectSourceDrafts as Record<string, unknown>)) {
    assertSparseTargets(drafts, filePath);
  }
  assertArrayField(payload, filePath, "customTargets");
  assertArrayField(payload, filePath, "agentDisplayOrder");
  if (payload.projectScopePolicies !== undefined) {
    assertRecordField(payload, filePath, "projectScopePolicies");
  }
  if (payload.skillRouter !== undefined) {
    assertRecordField(payload, filePath, "skillRouter");
  }
  if (payload.targetStrategyOverrides !== undefined) {
    assertRecordField(payload, filePath, "targetStrategyOverrides");
  }
}

function assertCollectionsFile(
  payload: unknown,
  filePath: string,
): asserts payload is CollectionsFile {
  assertAuthoritySchema(payload, filePath);
  assertRecordField(payload, filePath, "collections");
}

function assertAuthoritySchema(
  payload: unknown,
  filePath: string,
): asserts payload is { schemaVersion: 2; migrationGeneration: MigrationGeneration } & Record<string, unknown> {
  if (!isRecord(payload)) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority file is not a JSON object.",
      filePath,
    );
  }

  if (!("schemaVersion" in payload) || payload.schemaVersion === 1) {
    throw new StateStoreError(
      "STATE_MIGRATION_REQUIRED",
      `State authority file requires migration. Run ${MIGRATION_COMMAND}.`,
      filePath,
      { command: MIGRATION_COMMAND },
    );
  }

  if (payload.schemaVersion !== 2) {
    throw new StateStoreError(
      "STATE_SCHEMA_UNSUPPORTED",
      "State schema version is not supported.",
      filePath,
      { schemaVersion: payload.schemaVersion },
    );
  }

  if (
    typeof payload.migrationGeneration !== "string"
    || !MIGRATION_GENERATION_PATTERN.test(payload.migrationGeneration)
  ) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority file has an invalid migrationGeneration.",
      filePath,
      {
        reasonCode: "STATE_AUTHORITY_FIELD_INVALID",
        fieldPath: "migrationGeneration",
        expected: "string matching /^mg_/",
      },
    );
  }
}

function assertArrayField(
  payload: Record<string, unknown>,
  filePath: string,
  fieldPath: string,
): void {
  if (!Array.isArray(payload[fieldPath])) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority file has an invalid root field.",
      filePath,
      {
        reasonCode: "STATE_AUTHORITY_FIELD_INVALID",
        fieldPath,
        expected: "array",
      },
    );
  }
}

function assertRecordField(
  payload: Record<string, unknown>,
  filePath: string,
  fieldPath: string,
): void {
  if (!isRecord(payload[fieldPath])) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority file has an invalid root field.",
      filePath,
      {
        reasonCode: "STATE_AUTHORITY_FIELD_INVALID",
        fieldPath,
        expected: "object",
      },
    );
  }
}

function assertLeafInventory(
  leafInventory: unknown[],
  filePath: string,
): void {
  leafInventory.forEach((leaf, index) => {
    const itemPath = `leafInventory[${index}]`;
    if (!isRecord(leaf)) {
      throwInvalidAuthorityField(filePath, itemPath, "object");
    }

    for (const field of ["linkName", "title", "description", "absolutePath"]) {
      assertStringField(leaf, filePath, `${itemPath}.${field}`);
    }
    assertBooleanField(leaf, filePath, `${itemPath}.valid`);
  });
}

function assertProjections(
  projections: unknown[],
  filePath: string,
): void {
  projections.forEach((projection, index) => {
    const itemPath = `projections[${index}]`;
    if (!isRecord(projection)) {
      throwInvalidAuthorityField(filePath, itemPath, "object");
    }

    assertStringField(projection, filePath, `${itemPath}.strategy`);
    assertProjectionStatus(projection, filePath, `${itemPath}.status`);
    if ("projectId" in projection && typeof projection.projectId !== "string") {
      throwInvalidAuthorityField(filePath, `${itemPath}.projectId`, "string");
    }
    if ("targetRootPath" in projection && typeof projection.targetRootPath !== "string") {
      throwInvalidAuthorityField(filePath, `${itemPath}.targetRootPath`, "string");
    }
    if ("mode" in projection) {
      throwInvalidAuthorityField(filePath, `${itemPath}.mode`, "absent");
    }
  });
}

function assertStringField(
  payload: Record<string, unknown>,
  filePath: string,
  fieldPath: string,
): void {
  const fieldName = fieldPath.slice(fieldPath.lastIndexOf(".") + 1);
  if (typeof payload[fieldName] !== "string") {
    throwInvalidAuthorityField(filePath, fieldPath, "string");
  }
}

function assertBooleanField(
  payload: Record<string, unknown>,
  filePath: string,
  fieldPath: string,
): void {
  const fieldName = fieldPath.slice(fieldPath.lastIndexOf(".") + 1);
  if (typeof payload[fieldName] !== "boolean") {
    throwInvalidAuthorityField(filePath, fieldPath, "boolean");
  }
}

function assertProjectionStatus(
  payload: Record<string, unknown>,
  filePath: string,
  fieldPath: string,
): void {
  const fieldName = fieldPath.slice(fieldPath.lastIndexOf(".") + 1);
  if (!PROJECTION_STATUSES.has(payload[fieldName] as ProjectionRecord["status"])) {
    throwInvalidAuthorityField(filePath, fieldPath, "active | removed | blocked");
  }
}

function throwInvalidAuthorityField(
  filePath: string,
  fieldPath: string,
  expected: string,
): never {
  throw new StateStoreError(
    "STATE_MIGRATION_BLOCKED",
    "State authority file has an invalid field.",
    filePath,
    {
      reasonCode: "STATE_AUTHORITY_FIELD_INVALID",
      fieldPath,
      expected,
    },
  );
}

function assertMigrationGenerationMatch(
  stateRoot: string,
  manifest: ManifestFile,
  lockFile: LockFile,
  preferences: PreferencesFile,
  collections: CollectionsFile,
): void {
  const migrationGenerations = {
    manifest: manifest.migrationGeneration,
    lock: lockFile.migrationGeneration,
    preferences: preferences.migrationGeneration,
    collections: collections.migrationGeneration,
  };
  const uniqueGenerations = new Set(Object.values(migrationGenerations));

  if (uniqueGenerations.size > 1) {
    throw new StateStoreError(
      "STATE_MIGRATION_BLOCKED",
      "State authority files have different migrationGeneration values.",
      stateRoot,
      {
        reasonCode: "STATE_MIGRATION_GENERATION_MISMATCH",
        migrationGenerations,
      },
    );
  }
}

async function pathExists(filePath: string): Promise<boolean> {
  try {
    await fs.lstat(filePath);
    return true;
  } catch {
    return false;
  }
}

function createMigrationGeneration(): MigrationGeneration {
  return `mg_${randomUUID()}`;
}

function getFileErrorCode(error: unknown): string {
  if (error instanceof SyntaxError) {
    return "STATE_FILE_PARSE_FAILED";
  }
  if (isNodeError(error) && error.code === "ENOENT") {
    return "STATE_FILE_MISSING";
  }
  return "STATE_FILE_READ_FAILED";
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function isNodeError(error: unknown): error is NodeJS.ErrnoException {
  return error !== null && typeof error === "object" && "code" in error;
}
