import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import {
  AI_CONFIG_SCHEMA_VERSION,
  assertSafeAiProviderEndpoint,
  createEmptyAiConfigFile,
  type AiConfigFile,
  type AiModelCatalog,
  type AiModelProvider,
  type AiSettings,
} from "@skill-flow/domain/ai";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { withFileLock, writeJsonFile } from "@skill-flow/integration/utils/fs";

const FORBIDDEN_SECRET_KEYS_LOWER = new Set([
  "apikey",
  "api_key",
  "apikeys",
  "api_keys",
  "authheader",
  "auth_header",
  "authorization",
  "bearer",
  "accesstoken",
  "access_token",
  "refreshtoken",
  "refresh_token",
  "secret",
  "secrets",
  "token",
  "tokens",
  "password",
  "credentials",
]);

const ALLOWED_AI_CONFIG_KEYS = new Set([
  "schemaVersion",
  "providers",
  "catalogs",
  "settings",
  "updatedAt",
]);

const ALLOWED_AI_PROVIDER_KEYS = new Set([
  "id",
  "name",
  "kind",
  "presetId",
  "regionId",
  "icon",
  "endpoint",
  "enabled",
  "noKey",
  "noList",
  "createdAt",
  "updatedAt",
]);

const ALLOWED_AI_CATALOG_KEYS = new Set([
  "providerId",
  "availableModels",
  "enabledModels",
  "customModels",
  "lastFetchedAt",
]);

const ALLOWED_AI_SETTINGS_KEYS = new Set([
  "featureBindings",
  "targetLanguage",
  "autoDraftNotesOnImport",
  "enableTagSuggestions",
]);

const ALLOWED_AI_FEATURE_BINDINGS_KEYS = new Set([
  "defaultModelId",
  "summaryModelId",
  "translationModelId",
  "tagsModelId",
]);

export class AiConfigStoreError extends Error {
  constructor(
    readonly code: "AI_CONFIG_INVALID" | "AI_CONFIG_SCHEMA_UNSUPPORTED" | "AI_CONFIG_SECRET_FORBIDDEN",
    message: string,
    readonly filePath: string,
  ) {
    super(message);
    this.name = "AiConfigStoreError";
  }
}

export class AiConfigStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get rootPath(): string {
    return this.stateRoot;
  }

  get filePath(): string {
    return path.join(this.stateRoot, "ai.json");
  }

  get lockPath(): string {
    return path.join(this.stateRoot, ".ai-config.lock");
  }

  async read(): Promise<AiConfigFile> {
    return this.withLock(async () => (await this.readExisting()) ?? createEmptyAiConfigFile());
  }

  async readReadonly(): Promise<AiConfigFile> {
    return (await this.readExisting({ backupInvalid: false })) ?? createEmptyAiConfigFile();
  }

  async write(file: AiConfigFile): Promise<void> {
    validateAiConfigFile(file, this.filePath);
    await this.withLock(async () => {
      await writeJsonFile(this.filePath, file);
    });
  }

  async update(mutate: (current: AiConfigFile) => AiConfigFile): Promise<AiConfigFile> {
    return this.withLock(async () => {
      const current = (await this.readExisting()) ?? createEmptyAiConfigFile(new Date().toISOString());
      const next = mutate(current);
      validateAiConfigFile(next, this.filePath);
      await writeJsonFile(this.filePath, next);
      return next;
    });
  }

  private async readExisting(
    options: { backupInvalid?: boolean } = {},
  ): Promise<AiConfigFile | undefined> {
    const backupInvalid = options.backupInvalid ?? true;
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
      parsed = JSON.parse(raw.replace(/^\uFEFF/, ""));
    } catch (error) {
      if (backupInvalid) {
        await this.backupInvalidFile();
      }
      throw new AiConfigStoreError(
        "AI_CONFIG_INVALID",
        `AI config file is not valid JSON: ${error instanceof Error ? error.message : String(error)}`,
        this.filePath,
      );
    }

    try {
      validateAiConfigFile(parsed, this.filePath);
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
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
        throw error;
      }
    }
  }

  private async withLock<T>(task: () => Promise<T>): Promise<T> {
    await fs.mkdir(this.stateRoot, { recursive: true });
    return withFileLock(this.lockPath, task, {
      metadata: {
        command: "ai-config-store",
        pid: process.pid,
        startedAt: new Date().toISOString(),
      },
    });
  }
}

export function validateAiConfigFile(
  value: unknown,
  filePath: string,
): asserts value is AiConfigFile {
  if (!isRecord(value)) {
    invalid(filePath, "root must be an object");
  }
  assertNoSecretKeysRecursive(value, filePath, "aiConfig");
  assertAllowedKeys(value, ALLOWED_AI_CONFIG_KEYS, filePath, "aiConfig");
  if (value.schemaVersion !== AI_CONFIG_SCHEMA_VERSION) {
    throw new AiConfigStoreError(
      "AI_CONFIG_SCHEMA_UNSUPPORTED",
      `Unsupported AI config schemaVersion '${String(value.schemaVersion)}'.`,
      filePath,
    );
  }
  if (!Array.isArray(value.providers)) {
    invalid(filePath, "providers must be an array");
  }
  const seenProviderIds = new Set<string>();
  for (const [index, provider] of value.providers.entries()) {
    validateProvider(provider, filePath, `providers[${index}]`);
    if (seenProviderIds.has(provider.id)) {
      invalid(filePath, `duplicate provider id '${provider.id}'`);
    }
    seenProviderIds.add(provider.id);
  }
  if (!isRecord(value.catalogs)) {
    invalid(filePath, "catalogs must be an object");
  }
  for (const [providerId, catalog] of Object.entries(value.catalogs)) {
    validateCatalog(catalog, providerId, filePath);
  }
  validateSettings(value.settings, filePath);
  if (typeof value.updatedAt !== "string" || value.updatedAt.length === 0) {
    invalid(filePath, "updatedAt must be a non-empty string");
  }
}

function validateProvider(
  value: unknown,
  filePath: string,
  fieldPath: string,
): asserts value is AiModelProvider {
  if (!isRecord(value)) invalid(filePath, `${fieldPath} must be an object`);
  assertAllowedKeys(value, ALLOWED_AI_PROVIDER_KEYS, filePath, fieldPath);
  if (typeof value.id !== "string" || value.id.trim().length === 0) {
    invalid(filePath, `${fieldPath}.id must be a non-empty string`);
  }
  if (typeof value.name !== "string" || value.name.trim().length === 0) {
    invalid(filePath, `${fieldPath}.name must be a non-empty string`);
  }
  if (value.kind !== "remote-api" && value.kind !== "local-service") {
    invalid(filePath, `${fieldPath}.kind must be 'remote-api' or 'local-service'`);
  }
  if (typeof value.endpoint !== "string" || value.endpoint.trim().length === 0) {
    invalid(filePath, `${fieldPath}.endpoint must be a non-empty string`);
  }
  try {
    assertSafeAiProviderEndpoint(value.endpoint, `${fieldPath}.endpoint`);
  } catch (error) {
    invalid(filePath, error instanceof Error ? error.message : String(error));
  }
  if (typeof value.enabled !== "boolean") {
    invalid(filePath, `${fieldPath}.enabled must be a boolean`);
  }
  for (const key of ["presetId", "regionId", "icon"] as const) {
    if (value[key] !== undefined && typeof value[key] !== "string") {
      invalid(filePath, `${fieldPath}.${key} must be a string when present`);
    }
  }
  for (const key of ["noKey", "noList"] as const) {
    if (value[key] !== undefined && typeof value[key] !== "boolean") {
      invalid(filePath, `${fieldPath}.${key} must be a boolean when present`);
    }
  }
  if (typeof value.createdAt !== "string" || typeof value.updatedAt !== "string") {
    invalid(filePath, `${fieldPath} timestamps must be strings`);
  }
}

function validateCatalog(
  value: unknown,
  providerId: string,
  filePath: string,
): asserts value is AiModelCatalog {
  if (!isRecord(value)) invalid(filePath, `catalogs.${providerId} must be an object`);
  assertAllowedKeys(value, ALLOWED_AI_CATALOG_KEYS, filePath, `catalogs.${providerId}`);
  if (value.providerId !== providerId) {
    invalid(filePath, `catalogs.${providerId}.providerId must match map key '${providerId}'`);
  }
  for (const key of ["availableModels", "enabledModels", "customModels"] as const) {
    if (!Array.isArray(value[key]) || !value[key].every((item) => typeof item === "string")) {
      invalid(filePath, `catalogs.${providerId}.${key} must be an array of strings`);
    }
  }
  if (value.lastFetchedAt !== undefined && typeof value.lastFetchedAt !== "string") {
    invalid(filePath, `catalogs.${providerId}.lastFetchedAt must be a string when present`);
  }
}

function validateSettings(
  value: unknown,
  filePath: string,
): asserts value is AiSettings {
  if (!isRecord(value)) invalid(filePath, "settings must be an object");
  assertAllowedKeys(value, ALLOWED_AI_SETTINGS_KEYS, filePath, "settings");
  if (!isRecord(value.featureBindings)) invalid(filePath, "settings.featureBindings must be an object");
  assertAllowedKeys(value.featureBindings, ALLOWED_AI_FEATURE_BINDINGS_KEYS, filePath, "settings.featureBindings");
  for (const key of ["defaultModelId", "summaryModelId", "translationModelId", "tagsModelId"] as const) {
    const entry = value.featureBindings[key];
    if (entry !== undefined && typeof entry !== "string") {
      invalid(filePath, `settings.featureBindings.${key} must be a string when present`);
    }
  }
  if (value.targetLanguage !== undefined && typeof value.targetLanguage !== "string") {
    invalid(filePath, "settings.targetLanguage must be a string when present");
  }
  if (typeof value.autoDraftNotesOnImport !== "boolean") {
    invalid(filePath, "settings.autoDraftNotesOnImport must be a boolean");
  }
  if (typeof value.enableTagSuggestions !== "boolean") {
    invalid(filePath, "settings.enableTagSuggestions must be a boolean");
  }
}

function assertAllowedKeys(
  record: Record<string, unknown>,
  allowedKeys: ReadonlySet<string>,
  filePath: string,
  fieldPath: string,
): void {
  for (const key of Object.keys(record)) {
    if (!allowedKeys.has(key)) {
      invalid(filePath, `unexpected field '${key}' at ${fieldPath}.${key}`);
    }
  }
}

function assertNoSecretKeysRecursive(value: unknown, filePath: string, currentPath: string): void {
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i += 1) {
      assertNoSecretKeysRecursive(value[i], filePath, `${currentPath}[${i}]`);
    }
    return;
  }
  if (!isRecord(value)) {
    return;
  }
  for (const [key, nested] of Object.entries(value)) {
    const lowerKey = key.toLowerCase();
    if (
      FORBIDDEN_SECRET_KEYS_LOWER.has(lowerKey)
      || FORBIDDEN_SECRET_KEYS_LOWER.has(lowerKey.replace(/-/g, "_"))
    ) {
      throw new AiConfigStoreError(
        "AI_CONFIG_SECRET_FORBIDDEN",
        `Secret field '${key}' is forbidden in ai.json at ${currentPath}.${key}. Store credentials only in secrets.json.`,
        filePath,
      );
    }
    assertNoSecretKeysRecursive(nested, filePath, `${currentPath}.${key}`);
  }
}

function isRecord(value: unknown): value is Record<string, any> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function invalid(filePath: string, detail: string): never {
  throw new AiConfigStoreError(
    "AI_CONFIG_INVALID",
    `Invalid AI config file: ${detail}`,
    filePath,
  );
}
