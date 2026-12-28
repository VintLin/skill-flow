import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import { writeJsonFile } from "@skill-flow/integration/utils/fs";

const TRANSLATION_CACHE_SCHEMA_VERSION = 1 as const;

export type TranslationCacheEntry = {
  schemaVersion: typeof TRANSLATION_CACHE_SCHEMA_VERSION;
  contentHash: string;
  targetLanguage: string;
  translatedContent: string;
  providerId: string;
  providerName: string;
  modelId: string;
  translatedAt: string;
};

export function computeTranslationContentHash(content: string): string {
  return crypto.createHash("sha256").update(content, "utf8").digest("hex");
}

function normalizeCacheLanguage(targetLanguage: string): string {
  return targetLanguage.trim().toLowerCase();
}

export class TranslationCacheStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get cacheDir(): string {
    return path.join(this.stateRoot, "cache", "translations");
  }

  entryPath(contentHash: string, targetLanguage: string): string {
    const keyHash = crypto
      .createHash("sha256")
      .update(`${contentHash}\u0000${normalizeCacheLanguage(targetLanguage)}`, "utf8")
      .digest("hex");
    return path.join(this.cacheDir, `${keyHash}.json`);
  }

  async get(
    contentHash: string,
    targetLanguage: string,
  ): Promise<TranslationCacheEntry | undefined> {
    const filePath = this.entryPath(contentHash, targetLanguage);
    let raw: string;
    try {
      raw = await fs.readFile(filePath, "utf8");
    } catch {
      return undefined;
    }

    try {
      const parsed = JSON.parse(raw.replace(/^\uFEFF/, "")) as Record<string, unknown>;
      if (
        typeof parsed !== "object"
        || parsed === null
        || parsed.schemaVersion !== TRANSLATION_CACHE_SCHEMA_VERSION
        || parsed.contentHash !== contentHash
        || typeof parsed.targetLanguage !== "string"
        || normalizeCacheLanguage(parsed.targetLanguage) !== normalizeCacheLanguage(targetLanguage)
        || typeof parsed.translatedContent !== "string"
        || typeof parsed.providerId !== "string"
        || typeof parsed.providerName !== "string"
        || typeof parsed.modelId !== "string"
        || typeof parsed.translatedAt !== "string"
      ) {
        return undefined;
      }
      return parsed as unknown as TranslationCacheEntry;
    } catch {
      return undefined;
    }
  }

  async set(entry: Omit<TranslationCacheEntry, "schemaVersion">): Promise<TranslationCacheEntry> {
    const fullEntry: TranslationCacheEntry = {
      schemaVersion: TRANSLATION_CACHE_SCHEMA_VERSION,
      ...entry,
    };
    await writeJsonFile(this.entryPath(entry.contentHash, entry.targetLanguage), fullEntry);
    return fullEntry;
  }

  async delete(contentHash: string, targetLanguage: string): Promise<void> {
    await fs.rm(this.entryPath(contentHash, targetLanguage), { force: true }).catch(() => undefined);
  }

  async clear(): Promise<void> {
    await fs.rm(this.cacheDir, { recursive: true, force: true }).catch(() => undefined);
  }
}
