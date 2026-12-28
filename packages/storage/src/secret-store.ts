import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { ensureDir, withFileLock } from "@skill-flow/integration/utils/fs";

const SECRET_FILE_SCHEMA_VERSION = 1 as const;
const SECRET_FILE_MODE = 0o600;

type SecretFilePayload = {
  schemaVersion: typeof SECRET_FILE_SCHEMA_VERSION;
  secrets: Record<string, string>;
  updatedAt: string;
};

export type SecretMetadata = {
  configured: boolean;
  hint?: string;
};

export class SecretStoreError extends Error {
  constructor(
    readonly code: "SECRET_STORE_INVALID" | "SECRET_STORE_SCHEMA_UNSUPPORTED",
    message: string,
    readonly filePath: string,
  ) {
    super(message);
    this.name = "SecretStoreError";
  }
}

export function maskApiKey(rawKey: string): string {
  const trimmed = rawKey.trim();
  if (trimmed.length === 0) {
    return "";
  }
  if (trimmed.length <= 4) {
    return "••••";
  }
  if (trimmed.length <= 8) {
    return `${trimmed.slice(0, 2)}…${trimmed.slice(-2)}`;
  }
  return `${trimmed.slice(0, 5)}…${trimmed.slice(-4)}`;
}

export class SecretStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get rootPath(): string {
    return this.stateRoot;
  }

  get filePath(): string {
    return path.join(this.stateRoot, "secrets.json");
  }

  get lockPath(): string {
    return path.join(this.stateRoot, ".secrets.lock");
  }

  async getSecret(providerId: string): Promise<string | undefined> {
    const id = providerId.trim();
    if (!id) return undefined;
    const file = await this.readExisting({ backupInvalid: false });
    const raw = file?.secrets[id];
    return typeof raw === "string" && raw.trim().length > 0 ? raw : undefined;
  }

  async hasSecret(providerId: string): Promise<boolean> {
    return (await this.getSecret(providerId)) !== undefined;
  }

  async getKeyHint(providerId: string): Promise<string | undefined> {
    const secret = await this.getSecret(providerId);
    return secret ? maskApiKey(secret) : undefined;
  }

  async listSecretMetadata(): Promise<Record<string, SecretMetadata>> {
    const file = await this.readExisting({ backupInvalid: false });
    const result: Record<string, SecretMetadata> = {};
    if (!file) return result;
    for (const [providerId, raw] of Object.entries(file.secrets)) {
      if (typeof raw === "string" && raw.trim().length > 0) {
        result[providerId] = {
          configured: true,
          hint: maskApiKey(raw),
        };
      }
    }
    return result;
  }

  async setSecret(providerId: string, apiKey: string): Promise<void> {
    const id = providerId.trim();
    if (!id) {
      throw new Error("Provider id cannot be empty.");
    }
    const trimmed = apiKey.trim();
    if (!trimmed) {
      await this.deleteSecret(id);
      return;
    }

    await this.withLock(async () => {
      const current = (await this.readExisting()) ?? createEmptySecretFile();
      const next: SecretFilePayload = {
        schemaVersion: SECRET_FILE_SCHEMA_VERSION,
        secrets: {
          ...current.secrets,
          [id]: trimmed,
        },
        updatedAt: new Date().toISOString(),
      };
      await this.writeAtomic0600(next);
    });
  }

  async deleteSecret(providerId: string): Promise<void> {
    const id = providerId.trim();
    if (!id) return;
    await this.withLock(async () => {
      const current = await this.readExisting();
      if (!current || !(id in current.secrets)) {
        return;
      }
      const nextSecrets = { ...current.secrets };
      delete nextSecrets[id];
      const next: SecretFilePayload = {
        schemaVersion: SECRET_FILE_SCHEMA_VERSION,
        secrets: nextSecrets,
        updatedAt: new Date().toISOString(),
      };
      await this.writeAtomic0600(next);
    });
  }

  private async readExisting(
    options: { backupInvalid?: boolean } = {},
  ): Promise<SecretFilePayload | undefined> {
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

    const stripped = raw.replace(/^\uFEFF/, "");
    if (stripped.trim().length === 0) {
      return undefined;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(stripped);
    } catch (error) {
      if (backupInvalid) {
        await this.backupCorruptFile();
      }
      throw new SecretStoreError(
        "SECRET_STORE_INVALID",
        `Secret store file is not valid JSON: ${error instanceof Error ? error.message : String(error)}`,
        this.filePath,
      );
    }

    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
      if (backupInvalid) {
        await this.backupCorruptFile();
      }
      throw new SecretStoreError(
        "SECRET_STORE_INVALID",
        "Secret store file root must be a JSON object.",
        this.filePath,
      );
    }

    const record = parsed as Record<string, unknown>;
    if (record.schemaVersion !== SECRET_FILE_SCHEMA_VERSION) {
      if (backupInvalid) {
        await this.backupCorruptFile();
      }
      throw new SecretStoreError(
        "SECRET_STORE_SCHEMA_UNSUPPORTED",
        `Unsupported secret store schemaVersion '${String(record.schemaVersion)}'.`,
        this.filePath,
      );
    }

    if (
      typeof record.secrets !== "object"
      || record.secrets === null
      || Array.isArray(record.secrets)
    ) {
      if (backupInvalid) {
        await this.backupCorruptFile();
      }
      throw new SecretStoreError(
        "SECRET_STORE_INVALID",
        "Secret store file 'secrets' field must be a JSON object.",
        this.filePath,
      );
    }

    const secrets: Record<string, string> = {};
    for (const [key, value] of Object.entries(record.secrets as Record<string, unknown>)) {
      if (typeof value !== "string") {
        if (backupInvalid) {
          await this.backupCorruptFile();
        }
        throw new SecretStoreError(
          "SECRET_STORE_INVALID",
          `Secret store entry '${key}' must be a string.`,
          this.filePath,
        );
      }
      if (key && value.trim().length > 0) {
        secrets[key] = value;
      }
    }

    return {
      schemaVersion: SECRET_FILE_SCHEMA_VERSION,
      secrets,
      updatedAt:
        typeof record.updatedAt === "string"
          ? record.updatedAt
          : new Date(0).toISOString(),
    };
  }

  private async backupCorruptFile(): Promise<void> {
    const backupPath = `${this.filePath}.corrupt.${Date.now()}.bak`;
    try {
      await fs.rename(this.filePath, backupPath);
      await fs.chmod(backupPath, SECRET_FILE_MODE).catch(() => undefined);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
        throw error;
      }
    }
  }

  private async writeAtomic0600(payload: SecretFilePayload): Promise<void> {
    await ensureDir(path.dirname(this.filePath));
    const tempPath = `${this.filePath}.${process.pid}.${crypto.randomUUID()}.tmp`;
    const handle = await fs.open(tempPath, "wx", SECRET_FILE_MODE);
    let closed = false;
    try {
      await handle.chmod(SECRET_FILE_MODE);
      await handle.writeFile(`${JSON.stringify(payload, null, 2)}\n`, "utf8");
      await handle.sync();
      await handle.close();
      closed = true;
      await fs.rename(tempPath, this.filePath);
      await fs.chmod(this.filePath, SECRET_FILE_MODE);
    } catch (error) {
      if (!closed) {
        await handle.close().catch(() => undefined);
      }
      await fs.unlink(tempPath).catch(() => undefined);
      throw error;
    }
  }

  private async withLock<T>(task: () => Promise<T>): Promise<T> {
    await ensureDir(this.stateRoot);
    return withFileLock(this.lockPath, task, {
      metadata: {
        command: "secret-store",
        pid: process.pid,
        startedAt: new Date().toISOString(),
      },
    });
  }
}

function createEmptySecretFile(): SecretFilePayload {
  return {
    schemaVersion: SECRET_FILE_SCHEMA_VERSION,
    secrets: {},
    updatedAt: new Date().toISOString(),
  };
}
