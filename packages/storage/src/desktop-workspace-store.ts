import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { withFileLock, writeJsonFile } from "@skill-flow/integration/utils/fs";

const DESKTOP_WORKSPACE_SCHEMA_VERSION = 2 as const;
const GROUP_TAG_SCHEMA_VERSION = 3 as const;

export const PRIVATE_NOTE_MAX_CODE_POINTS = 4_000;
export const PRIVATE_NOTE_ABSENT_REVISION = "absent" as const;

export type PrivateNoteSource = "user" | "ai";

export type PrivateNoteSnapshot =
  | {
      exists: true;
      text: string;
      updatedAt: string;
      source: PrivateNoteSource;
      revision: string;
    }
  | {
      exists: false;
      text: null;
      updatedAt: null;
      revision: typeof PRIVATE_NOTE_ABSENT_REVISION;
    };

export type WriteAiNoteResult =
  | {
      written: true;
      snapshot: Extract<PrivateNoteSnapshot, { exists: true }>;
    }
  | {
      written: false;
      existingText: string;
      existingSource: PrivateNoteSource;
      existingUpdatedAt: string;
    };

export type CompareAndSetNoteAction = "create" | "update" | "clear" | "unchanged";

export type CompareAndSetNoteResult = {
  action: CompareAndSetNoteAction;
  changed: boolean;
  previous: PrivateNoteSnapshot;
  next: PrivateNoteSnapshot;
};

export function buildSourcePrivateNoteKey(sourceId: string): string {
  const normalized = sourceId.trim();
  if (!normalized) {
    throw new Error("Source id cannot be empty.");
  }
  return `source:${normalized}`;
}

export function buildSkillPrivateNoteKey(sourceId: string, leafId: string): string {
  const normalizedSourceId = sourceId.trim();
  const normalizedLeafId = leafId.trim();
  if (!normalizedSourceId || !normalizedLeafId) {
    throw new Error("Source id and skill leaf id cannot be empty.");
  }
  return `skill:${normalizedSourceId}\u0000${normalizedLeafId}`;
}

export function normalizePrivateNoteText(text: string): string {
  return text.replace(/\r\n/g, "\n").trim();
}

export function countPrivateNoteCodePoints(text: string): number {
  return [...text].length;
}

export function computePrivateNoteRevision(note?: PrivateNote): string {
  if (!note) return PRIVATE_NOTE_ABSENT_REVISION;
  const digest = crypto
    .createHash("sha256")
    .update(`v1\u0000present\u0000${note.updatedAt}\u0000${note.text}`)
    .digest("hex");
  return `sha256:${digest}`;
}

export function toPrivateNoteSnapshot(note?: PrivateNote): PrivateNoteSnapshot {
  if (!note) {
    return {
      exists: false,
      text: null,
      updatedAt: null,
      revision: PRIVATE_NOTE_ABSENT_REVISION,
    };
  }
  return {
    exists: true,
    text: note.text,
    updatedAt: note.updatedAt,
    source: note.source ?? "user",
    revision: computePrivateNoteRevision(note),
  };
}

export type DesktopTagPreference = {
  title: string;
  accentRawValue: string;
  tagId?: string | null;
};

export type DesktopGroupTags = {
  schemaVersion: typeof GROUP_TAG_SCHEMA_VERSION;
  tagsByGroupKey: Record<string, DesktopTagPreference[]>;
  orderedTagKeys: string[];
  orderingMode: "legacy" | "defaultCount" | "custom";
};

export type PrivateNote = {
  text: string;
  updatedAt: string;
  source?: PrivateNoteSource;
};

export type ExternalCandidateDisposition = {
  candidateId: string;
  realPath: string;
  contentHash: string;
  disposition: "observing" | "ignored";
  updatedAt: string;
};

export type LocalScanIgnoredOccurrence = {
  entryPath: string;
  entryKind: "directory" | "symlink";
  linkText?: string;
  contentHash: string;
  fingerprint: string;
  updatedAt: string;
};

export type SharedRootPresentation = {
  path: string;
  acknowledgedAt?: string;
  showInheritanceHint: boolean;
};

export type DesktopViewPreferences = {
  homeLayout: "cards" | "listMatrix";
  homeGroupingMode?: "source" | "author";
  collapsedAuthorKeys?: string[];
  lastAgentViewId?: string;
  collapsedMatrixGroupIds: string[];
  isHomeBulkSelectionMode: boolean;
};

export type DesktopWorkspaceFile = {
  schemaVersion: typeof DESKTOP_WORKSPACE_SCHEMA_VERSION;
  migrationGeneration: string;
  agentDisplayVisibility: Record<string, boolean>;
  groupTags: DesktopGroupTags;
  privateNotesByKey: Record<string, PrivateNote>;
  externalCandidateDispositions?: Record<string, ExternalCandidateDisposition>;
  ignoredLocalScanOccurrences?: Record<string, LocalScanIgnoredOccurrence>;
  sharedRootPresentations?: Record<string, SharedRootPresentation>;
  viewPreferences?: DesktopViewPreferences;
};

export type DesktopWorkspaceLegacyAgentPreference = {
  targetId: string;
  isVisible: boolean;
  sortOrder: number;
};

export type DesktopWorkspaceLegacyCandidate = {
  source: "shared-suite" | "production" | "development";
  priority: number;
  agentDisplayPreferences?: DesktopWorkspaceLegacyAgentPreference[];
  groupTags?: DesktopGroupTags;
};

export class DesktopWorkspaceStoreError extends Error {
  constructor(
    readonly code: "DESKTOP_WORKSPACE_INVALID" | "DESKTOP_WORKSPACE_SCHEMA_UNSUPPORTED",
    message: string,
    readonly filePath: string,
  ) {
    super(message);
    this.name = "DesktopWorkspaceStoreError";
  }
}

export class DesktopWorkspaceNoteConflictError extends Error {
  readonly code = "NOTE_CONFLICT" as const;

  constructor(
    readonly key: string,
    readonly expectedRevision: string,
    readonly current: PrivateNoteSnapshot,
  ) {
    super(
      `Private note '${key}' was modified concurrently (expected revision '${expectedRevision}', current revision '${current.revision}').`,
    );
    this.name = "DesktopWorkspaceNoteConflictError";
  }

  get currentRevision(): string {
    return this.current.revision;
  }
}

export class DesktopWorkspaceStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get rootPath(): string {
    return this.stateRoot;
  }

  get filePath(): string {
    return path.join(this.stateRoot, "desktop.json");
  }

  get lockPath(): string {
    return path.join(this.stateRoot, ".desktop-workspace.lock");
  }

  async read(): Promise<DesktopWorkspaceFile | undefined> {
    return this.withLock(async () => this.readExisting());
  }

  /**
   * Lock-free, zero-write read for pure-read queries and dry-run previews.
   * Safe because desktop.json is always replaced atomically via rename.
   */
  async readReadonly(): Promise<DesktopWorkspaceFile | undefined> {
    return this.readExisting({ persistMigration: false, backupInvalid: false });
  }

  async readNoteReadonly(key: string): Promise<PrivateNoteSnapshot> {
    const normalizedKey = key.trim();
    if (!normalizedKey) {
      throw new Error("Private note key cannot be empty.");
    }
    const file = await this.readReadonly();
    return toPrivateNoteSnapshot(file?.privateNotesByKey[normalizedKey]);
  }

  async write(file: DesktopWorkspaceFile): Promise<void> {
    validateDesktopWorkspaceFile(file, this.filePath);
    await this.withLock(async () => {
      await writeJsonFile(this.filePath, file);
    });
  }

  async update(
    mutate: (current: DesktopWorkspaceFile) => DesktopWorkspaceFile,
  ): Promise<DesktopWorkspaceFile> {
    return this.withLock(async () => {
      const current = (await this.readExisting()) ?? createEmptyDesktopWorkspaceFile();
      const next = mutate(current);
      validateDesktopWorkspaceFile(next, this.filePath);
      await writeJsonFile(this.filePath, next);
      return next;
    });
  }

  async readNote(key: string): Promise<PrivateNote | undefined> {
    const file = await this.read();
    return file?.privateNotesByKey[key];
  }

  async updateNote(
    key: string,
    text: string,
    updatedAt = new Date().toISOString(),
    source: PrivateNoteSource = "user",
  ): Promise<DesktopWorkspaceFile> {
    const normalizedKey = key.trim();
    if (!normalizedKey) throw new Error("Private note key cannot be empty.");
    const normalizedText = normalizePrivateNoteText(text);
    if (countPrivateNoteCodePoints(normalizedText) > PRIVATE_NOTE_MAX_CODE_POINTS) {
      throw new Error("Private notes are limited to 4,000 characters.");
    }
    return this.update((current) => {
      const privateNotesByKey = { ...current.privateNotesByKey };
      if (normalizedText.length === 0) {
        delete privateNotesByKey[normalizedKey];
      } else {
        privateNotesByKey[normalizedKey] = { text: normalizedText, updatedAt, source };
      }
      return { ...current, privateNotesByKey };
    });
  }

  async writeAiNote(
    key: string,
    text: string,
    options?: { force?: boolean; updatedAt?: string },
  ): Promise<WriteAiNoteResult> {
    const normalizedKey = key.trim();
    if (!normalizedKey) throw new Error("Private note key cannot be empty.");
    const normalizedText = normalizePrivateNoteText(text);
    if (normalizedText.length === 0) {
      throw new Error("AI drafted note text cannot be empty.");
    }
    if (countPrivateNoteCodePoints(normalizedText) > PRIVATE_NOTE_MAX_CODE_POINTS) {
      throw new Error("Private notes are limited to 4,000 characters.");
    }

    return this.withLock(async () => {
      const existingFile = await this.readExisting();
      const existing = existingFile?.privateNotesByKey[normalizedKey];
      if (existing && normalizePrivateNoteText(existing.text).length > 0 && !options?.force) {
        return {
          written: false,
          existingText: existing.text,
          existingSource: existing.source ?? "user",
          existingUpdatedAt: existing.updatedAt,
        };
      }

      const current = existingFile ?? createEmptyDesktopWorkspaceFile();
      const nextNote: PrivateNote = {
        text: normalizedText,
        updatedAt: options?.updatedAt ?? new Date().toISOString(),
        source: "ai",
      };
      const nextFile: DesktopWorkspaceFile = {
        ...current,
        privateNotesByKey: {
          ...current.privateNotesByKey,
          [normalizedKey]: nextNote,
        },
      };
      validateDesktopWorkspaceFile(nextFile, this.filePath);
      await writeJsonFile(this.filePath, nextFile);
      return {
        written: true,
        snapshot: toPrivateNoteSnapshot(nextNote) as Extract<PrivateNoteSnapshot, { exists: true }>,
      };
    });
  }

  async compareAndSetNote(
    key: string,
    nextText: string | null,
    options?: { expectedRevision?: string; updatedAt?: string; source?: PrivateNoteSource },
  ): Promise<CompareAndSetNoteResult> {
    const normalizedKey = key.trim();
    if (!normalizedKey) throw new Error("Private note key cannot be empty.");
    const normalizedText = nextText === null ? "" : normalizePrivateNoteText(nextText);
    if (countPrivateNoteCodePoints(normalizedText) > PRIVATE_NOTE_MAX_CODE_POINTS) {
      throw new Error("Private notes are limited to 4,000 characters.");
    }

    return this.withLock(async () => {
      const existingFile = await this.readExisting();
      const previous = toPrivateNoteSnapshot(existingFile?.privateNotesByKey[normalizedKey]);

      if (options?.expectedRevision !== undefined && previous.revision !== options.expectedRevision) {
        throw new DesktopWorkspaceNoteConflictError(normalizedKey, options.expectedRevision, previous);
      }

      if (normalizedText.length === 0) {
        if (!previous.exists) {
          return {
            action: "unchanged",
            changed: false,
            previous,
            next: previous,
          };
        }
        const current = existingFile ?? createEmptyDesktopWorkspaceFile();
        const privateNotesByKey = { ...current.privateNotesByKey };
        delete privateNotesByKey[normalizedKey];
        const nextFile: DesktopWorkspaceFile = { ...current, privateNotesByKey };
        validateDesktopWorkspaceFile(nextFile, this.filePath);
        await writeJsonFile(this.filePath, nextFile);
        return {
          action: "clear",
          changed: true,
          previous,
          next: toPrivateNoteSnapshot(undefined),
        };
      }

      if (previous.exists && previous.text === normalizedText) {
        return {
          action: "unchanged",
          changed: false,
          previous,
          next: previous,
        };
      }

      const current = existingFile ?? createEmptyDesktopWorkspaceFile();
      const nextNote: PrivateNote = {
        text: normalizedText,
        updatedAt: options?.updatedAt ?? new Date().toISOString(),
        source: options?.source ?? "user",
      };
      const nextFile: DesktopWorkspaceFile = {
        ...current,
        privateNotesByKey: {
          ...current.privateNotesByKey,
          [normalizedKey]: nextNote,
        },
      };
      validateDesktopWorkspaceFile(nextFile, this.filePath);
      await writeJsonFile(this.filePath, nextFile);
      return {
        action: previous.exists ? "update" : "create",
        changed: true,
        previous,
        next: toPrivateNoteSnapshot(nextNote),
      };
    });
  }

  async deleteNote(key: string): Promise<DesktopWorkspaceFile> {
    return this.update((current) => {
      const privateNotesByKey = { ...current.privateNotesByKey };
      delete privateNotesByKey[key];
      return { ...current, privateNotesByKey };
    });
  }

  async setExternalCandidateDisposition(
    disposition: ExternalCandidateDisposition,
  ): Promise<DesktopWorkspaceFile> {
    return this.update((current) => ({
      ...current,
      externalCandidateDispositions: {
        ...(current.externalCandidateDispositions ?? {}),
        [disposition.candidateId]: disposition,
      },
    }));
  }

  async setSharedRootPresentation(
    presentation: SharedRootPresentation,
  ): Promise<DesktopWorkspaceFile> {
    return this.update((current) => ({
      ...current,
      sharedRootPresentations: {
        ...(current.sharedRootPresentations ?? {}),
        [presentation.path]: presentation,
      },
    }));
  }

  async updateViewPreferences(
    changes: Partial<DesktopViewPreferences>,
  ): Promise<DesktopWorkspaceFile> {
    return this.update((current) => {
      const preferences = normalizeViewPreferences(current.viewPreferences);
      return {
        ...current,
        viewPreferences: normalizeViewPreferences({
          ...preferences,
          ...changes,
          // Selection mode is transient and must never be restored as active on launch.
          isHomeBulkSelectionMode: changes.isHomeBulkSelectionMode ?? false,
        }),
      };
    });
  }

  /**
   * Creates the canonical file from read-only UserDefaults snapshots.
   * Existing valid desktop.json always wins and is returned unchanged.
   */
  async ensureMigrated(
    candidates: DesktopWorkspaceLegacyCandidate[],
  ): Promise<DesktopWorkspaceFile> {
    return this.withLock(async () => {
      const existing = await this.readExisting();
      if (existing) return existing;

      const migrated = migrateLegacyCandidates(candidates);
      validateDesktopWorkspaceFile(migrated, this.filePath);
      await writeJsonFile(this.filePath, migrated);
      return migrated;
    });
  }

  private async readExisting(
    options: { persistMigration?: boolean; backupInvalid?: boolean } = {},
  ): Promise<DesktopWorkspaceFile | undefined> {
    const persistMigration = options.persistMigration ?? true;
    const backupInvalid = options.backupInvalid ?? true;
    let raw: string;
    try {
      raw = await fs.readFile(this.filePath, "utf8");
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
      throw error;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(raw.replace(/^\uFEFF/, ""));
    } catch (error) {
      if (backupInvalid) {
        await this.backupInvalidFile();
      }
      throw new DesktopWorkspaceStoreError(
        "DESKTOP_WORKSPACE_INVALID",
        `Desktop workspace file is not valid JSON: ${error instanceof Error ? error.message : String(error)}`,
        this.filePath,
      );
    }

    try {
      if (isRecord(parsed) && parsed.schemaVersion === 1) {
        const migrated = migrateDesktopWorkspaceFile(parsed);
        validateDesktopWorkspaceFile(migrated, this.filePath);
        if (persistMigration) {
          await writeJsonFile(this.filePath, migrated);
        }
        return migrated;
      }
      validateDesktopWorkspaceFile(parsed, this.filePath);
    } catch (error) {
      if (backupInvalid) {
        await this.backupInvalidFile();
      }
      throw error;
    }
    return parsed;
  }

  private async backupInvalidFile(): Promise<void> {
    const backupPath = `${this.filePath}.invalid-${Date.now()}-${crypto.randomUUID()}.bak`;
    try {
      await fs.rename(this.filePath, backupPath);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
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

function createEmptyDesktopWorkspaceFile(): DesktopWorkspaceFile {
  return {
    schemaVersion: DESKTOP_WORKSPACE_SCHEMA_VERSION,
    migrationGeneration: `mg_${crypto.randomUUID()}`,
    agentDisplayVisibility: {},
    groupTags: {
      schemaVersion: GROUP_TAG_SCHEMA_VERSION,
      tagsByGroupKey: {},
      orderedTagKeys: [],
      orderingMode: "defaultCount",
    },
    privateNotesByKey: {},
    viewPreferences: {
      homeLayout: "cards",
      collapsedMatrixGroupIds: [],
      isHomeBulkSelectionMode: false,
    },
  };
}

function migrateDesktopWorkspaceFile(value: Record<string, any>): DesktopWorkspaceFile {
  return {
    ...value,
    schemaVersion: DESKTOP_WORKSPACE_SCHEMA_VERSION,
    privateNotesByKey: isRecord(value.privateNotesByKey) ? value.privateNotesByKey : {},
    viewPreferences: normalizeViewPreferences(value.viewPreferences),
  } as DesktopWorkspaceFile;
}

function migrateLegacyCandidates(
  candidates: DesktopWorkspaceLegacyCandidate[],
): DesktopWorkspaceFile {
  const sorted = [...candidates]
    .filter((candidate) => Number.isFinite(candidate.priority))
    .sort((left, right) => right.priority - left.priority);
  const agentDisplayVisibility: Record<string, boolean> = {};
  const tagsByGroupKey: Record<string, DesktopTagPreference[]> = {};
  let orderedTagKeys: string[] = [];
  let orderingMode: DesktopGroupTags["orderingMode"] = "defaultCount";

  for (const candidate of sorted) {
    for (const preference of candidate.agentDisplayPreferences ?? []) {
      if (!preference.targetId || agentDisplayVisibility[preference.targetId] !== undefined) continue;
      agentDisplayVisibility[preference.targetId] = preference.isVisible;
    }

    const groupTags = candidate.groupTags;
    if (!groupTags) continue;
    for (const [groupKey, tags] of Object.entries(groupTags.tagsByGroupKey)) {
      if (tags.length > 0 && tagsByGroupKey[groupKey] === undefined) {
        tagsByGroupKey[groupKey] = tags;
      }
    }
    if (orderedTagKeys.length === 0 && groupTags.orderedTagKeys.length > 0) {
      orderedTagKeys = groupTags.orderedTagKeys;
    }
    if (orderingMode === "defaultCount" && groupTags.orderingMode !== "defaultCount") {
      orderingMode = groupTags.orderingMode;
    }
  }

  return {
    ...createEmptyDesktopWorkspaceFile(),
    agentDisplayVisibility,
    groupTags: {
      schemaVersion: GROUP_TAG_SCHEMA_VERSION,
      tagsByGroupKey,
      orderedTagKeys,
      orderingMode,
    },
  };
}

function validateDesktopWorkspaceFile(
  value: unknown,
  filePath: string,
): asserts value is DesktopWorkspaceFile {
  if (!isRecord(value)) invalid(filePath, "root must be an object");
  if (value.schemaVersion !== DESKTOP_WORKSPACE_SCHEMA_VERSION) {
    throw new DesktopWorkspaceStoreError(
      "DESKTOP_WORKSPACE_SCHEMA_UNSUPPORTED",
      `Unsupported desktop workspace schemaVersion '${String(value.schemaVersion)}'.`,
      filePath,
    );
  }
  if (typeof value.migrationGeneration !== "string" || !value.migrationGeneration.startsWith("mg_")) {
    invalid(filePath, "migrationGeneration must start with 'mg_'");
  }
  if (!isRecord(value.agentDisplayVisibility)) invalid(filePath, "agentDisplayVisibility must be an object");
  for (const [targetId, visible] of Object.entries(value.agentDisplayVisibility)) {
    if (!targetId || typeof visible !== "boolean") invalid(filePath, "agentDisplayVisibility values must be booleans");
  }
  if (!isRecord(value.groupTags)) invalid(filePath, "groupTags must be an object");
  if (value.groupTags.schemaVersion !== GROUP_TAG_SCHEMA_VERSION) {
    invalid(filePath, "groupTags.schemaVersion is unsupported");
  }
  if (!isRecord(value.groupTags.tagsByGroupKey)) invalid(filePath, "groupTags.tagsByGroupKey must be an object");
  if (!Array.isArray(value.groupTags.orderedTagKeys)) invalid(filePath, "groupTags.orderedTagKeys must be an array");
  if (!value.groupTags.orderedTagKeys.every((key) => typeof key === "string")) invalid(filePath, "orderedTagKeys must contain strings");
  if (!(["legacy", "defaultCount", "custom"] as const).includes(value.groupTags.orderingMode as never)) {
    invalid(filePath, "groupTags.orderingMode is unsupported");
  }
  for (const [groupKey, groupTags] of Object.entries(value.groupTags.tagsByGroupKey)) {
    if (!groupKey || !Array.isArray(groupTags)) invalid(filePath, "group tags must be arrays");
    for (const tag of groupTags) {
      if (!isRecord(tag) || typeof tag.title !== "string" || typeof tag.accentRawValue !== "string") {
        invalid(filePath, "group tag entries are invalid");
      }
      if (tag.tagId !== undefined && tag.tagId !== null && typeof tag.tagId !== "string") {
        invalid(filePath, "group tag tagId must be a string or null");
      }
    }
  }
  if (!isRecord(value.privateNotesByKey)) invalid(filePath, "privateNotesByKey must be an object");
  for (const [key, note] of Object.entries(value.privateNotesByKey)) {
    if (!key || !isRecord(note) || typeof note.text !== "string" || typeof note.updatedAt !== "string") {
      invalid(filePath, "private note entries are invalid");
    }
    if (note.source !== undefined && note.source !== "user" && note.source !== "ai") {
      invalid(filePath, "private note source must be 'user' or 'ai'");
    }
    if ([...(note.text as string)].length > 4_000) {
      invalid(filePath, "private note text exceeds 4,000 characters");
    }
  }
  if (value.externalCandidateDispositions !== undefined) {
    if (!isRecord(value.externalCandidateDispositions)) invalid(filePath, "externalCandidateDispositions must be an object");
    for (const [candidateId, disposition] of Object.entries(value.externalCandidateDispositions)) {
      if (
        !candidateId ||
        !isRecord(disposition) ||
        typeof disposition.candidateId !== "string" ||
        typeof disposition.realPath !== "string" ||
        typeof disposition.contentHash !== "string" ||
        !(["observing", "ignored"] as const).includes(disposition.disposition as never) ||
        typeof disposition.updatedAt !== "string"
      ) invalid(filePath, "external candidate disposition is invalid");
    }
  }
  if (value.ignoredLocalScanOccurrences !== undefined) {
    if (!isRecord(value.ignoredLocalScanOccurrences)) invalid(filePath, "ignoredLocalScanOccurrences must be an object");
    for (const [fingerprint, entry] of Object.entries(value.ignoredLocalScanOccurrences)) {
      if (
        !fingerprint ||
        !isRecord(entry) ||
        typeof entry.entryPath !== "string" ||
        (entry.entryKind !== "directory" && entry.entryKind !== "symlink") ||
        (entry.linkText !== undefined && typeof entry.linkText !== "string") ||
        typeof entry.contentHash !== "string" ||
        typeof entry.fingerprint !== "string" ||
        typeof entry.updatedAt !== "string"
      ) invalid(filePath, "ignored local scan occurrence is invalid");
    }
  }
  if (value.sharedRootPresentations !== undefined) {
    if (!isRecord(value.sharedRootPresentations)) invalid(filePath, "sharedRootPresentations must be an object");
    for (const [rootPath, presentation] of Object.entries(value.sharedRootPresentations)) {
      if (!rootPath || !isRecord(presentation) || typeof presentation.path !== "string" || typeof presentation.showInheritanceHint !== "boolean") {
        invalid(filePath, "shared root presentation is invalid");
      }
      if (presentation.acknowledgedAt !== undefined && typeof presentation.acknowledgedAt !== "string") {
        invalid(filePath, "shared root acknowledgedAt must be a string");
      }
    }
  }
  if (value.viewPreferences !== undefined) {
    validateViewPreferences(value.viewPreferences, filePath);
  }
}

function normalizeViewPreferences(value: unknown): DesktopViewPreferences {
  if (!isRecord(value)) {
    return {
      homeLayout: "cards",
      collapsedMatrixGroupIds: [],
      isHomeBulkSelectionMode: false,
    };
  }
  return {
    homeLayout: value.homeLayout === "listMatrix" ? "listMatrix" : "cards",
    ...(value.homeGroupingMode === "source" || value.homeGroupingMode === "author"
      ? { homeGroupingMode: value.homeGroupingMode }
      : {}),
    ...(Array.isArray(value.collapsedAuthorKeys)
      ? { collapsedAuthorKeys: value.collapsedAuthorKeys.filter((id): id is string => typeof id === "string") }
      : {}),
    ...(typeof value.lastAgentViewId === "string" && value.lastAgentViewId.length > 0
      ? { lastAgentViewId: value.lastAgentViewId }
      : {}),
    collapsedMatrixGroupIds: Array.isArray(value.collapsedMatrixGroupIds)
      ? value.collapsedMatrixGroupIds.filter((id): id is string => typeof id === "string")
      : [],
    isHomeBulkSelectionMode: value.isHomeBulkSelectionMode === true,
  };
}

function validateViewPreferences(value: unknown, filePath: string): asserts value is DesktopViewPreferences {
  if (!isRecord(value)) invalid(filePath, "viewPreferences must be an object");
  if (value.homeLayout !== "cards" && value.homeLayout !== "listMatrix") {
    invalid(filePath, "viewPreferences.homeLayout is unsupported");
  }
  if (
    value.homeGroupingMode !== undefined
    && value.homeGroupingMode !== "source"
    && value.homeGroupingMode !== "author"
  ) {
    invalid(filePath, "viewPreferences.homeGroupingMode is unsupported");
  }
  if (
    value.collapsedAuthorKeys !== undefined
    && (!Array.isArray(value.collapsedAuthorKeys) || !value.collapsedAuthorKeys.every((id) => typeof id === "string"))
  ) {
    invalid(filePath, "viewPreferences.collapsedAuthorKeys must be an array of strings");
  }
  if (value.lastAgentViewId !== undefined && typeof value.lastAgentViewId !== "string") {
    invalid(filePath, "viewPreferences.lastAgentViewId must be a string");
  }
  if (!Array.isArray(value.collapsedMatrixGroupIds) || !value.collapsedMatrixGroupIds.every((id) => typeof id === "string")) {
    invalid(filePath, "viewPreferences.collapsedMatrixGroupIds must be an array of strings");
  }
  if (typeof value.isHomeBulkSelectionMode !== "boolean") {
    invalid(filePath, "viewPreferences.isHomeBulkSelectionMode must be a boolean");
  }
}

function isRecord(value: unknown): value is Record<string, any> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function invalid(filePath: string, detail: string): never {
  throw new DesktopWorkspaceStoreError(
    "DESKTOP_WORKSPACE_INVALID",
    `Invalid desktop workspace file: ${detail}`,
    filePath,
  );
}
