import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import {
  AI_PROVIDER_PRESETS,
  assertSafeAiProviderEndpoint,
  findAiProviderPreset,
  formatAiModelRef,
  getAiPresetCandidateModels,
  parseAiModelRef,
  type AiConfigFile,
  type AiConnectionTestResult,
  type AiDocumentTranslationResult,
  type AiDraftNoteResult,
  type AiFeatureBindings,
  type AiFeatureKind,
  type AiFillMissingNotesResult,
  type AiModelCatalog,
  type AiModelProvider,
  type AiProviderKind,
  type AiProviderStatus,
  type AiProviderView,
  type AiSettings,
  type AiSnapshot,
  type AiTagSuggestion,
} from "@skill-flow/domain/ai";
import { slugify } from "@skill-flow/integration/utils/fs";
import {
  OpenAiClientError,
  OpenAiCompatibleClient,
  type OpenAiFetch,
} from "@skill-flow/integration/utils/openai-client";
import type { AiConfigStore } from "@skill-flow/storage/ai-config-store";
import {
  buildSkillPrivateNoteKey,
  buildSourcePrivateNoteKey,
  normalizePrivateNoteText,
  type DesktopWorkspaceStore,
} from "@skill-flow/storage/desktop-workspace-store";
import type { SecretStore } from "@skill-flow/storage/secret-store";
import {
  computeTranslationContentHash,
  type TranslationCacheStore,
} from "@skill-flow/storage/translation-cache-store";

export const TRANSLATION_CHUNK_MAX_CHARS = 4_500;
export const TRANSLATION_CHUNK_TIMEOUT_MS = 120_000;
const TRANSLATION_RETRYABLE_STATUS_CODES = new Set([429, 503, 529]);
const TRANSLATION_MAX_TRANSIENT_RETRIES = 2;

/** Matches SkillFlow macOS DesktopAccentColor raw values. */
export const TAG_ACCENT_PALETTE = [
  "blue",
  "green",
  "yellow",
  "pink",
  "orange",
  "purple",
] as const;

export type AiSourceLeafContext = {
  id: string;
  title: string;
  description: string;
  relativePath: string;
  skillFilePath: string;
};

export type AiSourceContext = {
  sourceId: string;
  displayName: string;
  checkoutPath?: string;
  leafs: AiSourceLeafContext[];
};

export type AiServiceDependencies = {
  aiConfigStore: AiConfigStore;
  secretStore: SecretStore;
  translationCacheStore: TranslationCacheStore;
  desktopWorkspaceStore: DesktopWorkspaceStore;
  client?: OpenAiCompatibleClient;
  fetch?: OpenAiFetch;
  readSourceContext: (sourceId: string) => Promise<AiSourceContext | undefined>;
};

export type UpsertAiProviderInput = {
  id?: string;
  presetId?: string;
  name?: string;
  kind?: AiProviderKind;
  regionId?: string;
  icon?: string;
  endpoint?: string;
  enabled?: boolean;
  noKey?: boolean;
  noList?: boolean;
  apiKey?: string;
  enabledModels?: string[];
};

export type UpdateAiSettingsInput = {
  defaultModelId?: string | null;
  summaryModelId?: string | null;
  translationModelId?: string | null;
  tagsModelId?: string | null;
  targetLanguage?: string | null;
  autoDraftNotesOnImport?: boolean;
  enableTagSuggestions?: boolean;
};

export type DraftSkillNoteInput = {
  sourceId: string;
  leafId: string;
  language?: string;
  force?: boolean;
  signal?: AbortSignal;
};

export type DraftGroupNoteInput = {
  sourceId: string;
  language?: string;
  force?: boolean;
  signal?: AbortSignal;
};

export type FillMissingGroupNotesInput = {
  sourceId: string;
  language?: string;
  signal?: AbortSignal;
};

export type TranslateDocumentInput = {
  sourceId: string;
  leafId?: string;
  relativePath?: string;
  content: string;
  targetLanguage?: string;
  forceRetranslate?: boolean;
  signal?: AbortSignal;
};

export type SuggestGroupTagsInput = {
  sourceId: string;
  signal?: AbortSignal;
};

export type SuggestGroupTagsResult = {
  sourceId: string;
  suggestions: AiTagSuggestion[];
  providerId: string;
  providerName: string;
  modelId: string;
};

export class AiServiceError extends Error {
  constructor(
    readonly code:
      | "AI_PROVIDER_NOT_FOUND"
      | "AI_PRESET_NOT_FOUND"
      | "AI_REGION_NOT_FOUND"
      | "AI_INVALID_INPUT"
      | "AI_NOT_CONFIGURED"
      | "AI_PROVIDER_NEEDS_API_KEY"
      | "AI_MODEL_NOT_SELECTED"
      | "SOURCE_NOT_FOUND"
      | "SKILL_NOT_FOUND"
      | "AI_REQUEST_FAILED"
      | "AI_ABORTED",
    message: string,
  ) {
    super(message);
    this.name = "AiServiceError";
  }
}

export class AiService {
  private readonly client: OpenAiCompatibleClient;

  constructor(private readonly deps: AiServiceDependencies) {
    this.client =
      deps.client
      ?? new OpenAiCompatibleClient(deps.fetch ? { fetch: deps.fetch } : {});
  }

  async getSnapshot(): Promise<AiSnapshot> {
    const [config, secretMeta] = await Promise.all([
      this.deps.aiConfigStore.readReadonly(),
      this.deps.secretStore.listSecretMetadata(),
    ]);
    return buildSnapshot(config, secretMeta);
  }

  async upsertProvider(
    input: UpsertAiProviderInput,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const preset = input.presetId ? findAiProviderPreset(input.presetId) : undefined;
    if (input.presetId && !preset) {
      throw new AiServiceError("AI_PRESET_NOT_FOUND", `Unknown model provider preset '${input.presetId}'.`);
    }

    const now = new Date().toISOString();
    let resolvedId = input.id?.trim() ?? "";

    const updatedConfig = await this.deps.aiConfigStore.update((current) => {
      const existing = resolvedId
        ? current.providers.find((item) => item.id === resolvedId)
        : undefined;

      if (!existing && !resolvedId) {
        resolvedId = allocateProviderId(
          preset?.id ?? (input.name?.trim() || "custom"),
          current.providers.map((item) => item.id),
        );
      }

      const activePreset = preset ?? (existing?.presetId ? findAiProviderPreset(existing.presetId) : undefined);
      const regionId =
        input.regionId !== undefined
          ? input.regionId.trim() || undefined
          : existing?.regionId ?? activePreset?.regions?.[0]?.id;
      const selectedRegion = regionId
        ? activePreset?.regions?.find((region) => region.id === regionId)
        : activePreset?.regions?.[0];

      const name = input.name?.trim() || existing?.name || activePreset?.name || "";
      if (!name) {
        throw new AiServiceError("AI_INVALID_INPUT", "Model Provider name is required.");
      }

      const rawEndpoint =
        input.endpoint?.trim()
        || existing?.endpoint
        || selectedRegion?.endpoint
        || activePreset?.endpoint
        || "";
      if (!rawEndpoint) {
        throw new AiServiceError("AI_INVALID_INPUT", "Model Provider endpoint is required.");
      }
      const endpoint = validateSafeEndpoint(rawEndpoint, "endpoint");

      const kind: AiProviderKind =
        input.kind
        ?? existing?.kind
        ?? activePreset?.sourceKind
        ?? "remote-api";
      const noKey = input.noKey ?? existing?.noKey ?? activePreset?.noKey ?? (kind === "local-service");
      const noList =
        input.noList
        ?? (selectedRegion?.lists === true ? false : undefined)
        ?? existing?.noList
        ?? activePreset?.noList;
      const icon = input.icon ?? existing?.icon ?? activePreset?.icon;
      const enabled = input.enabled ?? existing?.enabled ?? true;
      const presetId = input.presetId !== undefined ? activePreset?.id : existing?.presetId;

      const nextProvider: AiModelProvider = {
        id: resolvedId,
        name,
        kind,
        ...(presetId ? { presetId } : {}),
        ...(regionId ? { regionId } : {}),
        ...(icon ? { icon } : {}),
        endpoint,
        enabled,
        ...(noKey ? { noKey: true } : {}),
        ...(noList ? { noList: true } : {}),
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      };

      const providers = existing
        ? current.providers.map((item) => (item.id === resolvedId ? nextProvider : item))
        : [...current.providers, nextProvider];

      const existingCatalog = current.catalogs[resolvedId];
      const presetModels = getAiPresetCandidateModels(activePreset, regionId);
      const nextEnabledModels =
        input.enabledModels !== undefined
          ? dedupeNonEmptyStrings(input.enabledModels)
          : existingCatalog?.enabledModels ?? [];
      const availableModels = dedupeNonEmptyStrings([
        ...(existingCatalog?.availableModels ?? []),
        ...presetModels,
        ...(existingCatalog?.customModels ?? []),
        ...nextEnabledModels,
      ]);

      const nextCatalog: AiModelCatalog = {
        providerId: resolvedId,
        availableModels,
        enabledModels: nextEnabledModels,
        customModels: existingCatalog?.customModels ?? [],
        ...(existingCatalog?.lastFetchedAt ? { lastFetchedAt: existingCatalog.lastFetchedAt } : {}),
      };

      const nextSettings = autoAssignDefaultModelIfUnset(
        current.settings,
        resolvedId,
        nextEnabledModels,
      );

      return {
        ...current,
        providers,
        catalogs: {
          ...current.catalogs,
          [resolvedId]: nextCatalog,
        },
        settings: nextSettings,
        updatedAt: now,
      };
    });

    if (input.apiKey !== undefined) {
      if (input.apiKey.trim().length === 0) {
        await this.deps.secretStore.deleteSecret(resolvedId);
      } else {
        await this.deps.secretStore.setSecret(resolvedId, input.apiKey);
      }
    }

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updatedConfig, secretMeta);
    const provider = snapshot.providers.find((item) => item.id === resolvedId)!;
    return { provider, snapshot };
  }

  async deleteProvider(providerId: string): Promise<{ providerId: string; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const now = new Date().toISOString();
    const updated = await this.deps.aiConfigStore.update((current) => {
      if (!current.providers.some((item) => item.id === id)) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const providers = current.providers.filter((item) => item.id !== id);
      const catalogs = { ...current.catalogs };
      delete catalogs[id];
      const featureBindings = clearBindingsForProvider(current.settings.featureBindings, id);
      let nextSettings: AiSettings = {
        ...current.settings,
        featureBindings,
      };
      if (!nextSettings.featureBindings.defaultModelId) {
        const fallbackRef = findFirstEnabledModelRef(providers, catalogs);
        if (fallbackRef) {
          nextSettings = {
            ...nextSettings,
            featureBindings: {
              ...nextSettings.featureBindings,
              defaultModelId: fallbackRef,
            },
          };
        }
      }
      return {
        ...current,
        providers,
        catalogs,
        settings: nextSettings,
        updatedAt: now,
      };
    });

    await this.deps.secretStore.deleteSecret(id);
    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    return { providerId: id, snapshot: buildSnapshot(updated, secretMeta) };
  }

  async setProviderRegion(
    providerId: string,
    regionId: string,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const targetRegionId = regionId.trim();
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      const existing = current.providers.find((item) => item.id === id);
      if (!existing) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const preset = findAiProviderPreset(existing.presetId);
      if (!preset || !preset.regions?.length) {
        throw new AiServiceError(
          "AI_REGION_NOT_FOUND",
          `Model Provider '${id}' does not have configurable regions.`,
        );
      }
      const region = preset.regions.find((item) => item.id === targetRegionId);
      if (!region) {
        throw new AiServiceError(
          "AI_REGION_NOT_FOUND",
          `Unknown region '${targetRegionId}' for preset '${preset.id}'.`,
        );
      }

      const noList = region.lists === true ? false : preset.noList;
      const nextProvider: AiModelProvider = {
        ...existing,
        regionId: region.id,
        endpoint: validateSafeEndpoint(region.endpoint, "region.endpoint"),
        ...(noList ? { noList: true } : {}),
        updatedAt: now,
      };
      if (!noList) {
        delete nextProvider.noList;
      }

      const existingCatalog = current.catalogs[id] ?? emptyCatalog(id);
      const regionModels = getAiPresetCandidateModels(preset, region.id);
      const nextCatalog: AiModelCatalog = {
        ...existingCatalog,
        availableModels: dedupeNonEmptyStrings([
          ...regionModels,
          ...existingCatalog.customModels,
          ...existingCatalog.enabledModels,
        ]),
      };

      return {
        ...current,
        providers: current.providers.map((item) => (item.id === id ? nextProvider : item)),
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async toggleProvider(
    providerId: string,
    enabled: boolean,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      const existing = current.providers.find((item) => item.id === id);
      if (!existing) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      return {
        ...current,
        providers: current.providers.map((item) =>
          item.id === id ? { ...item, enabled, updatedAt: now } : item,
        ),
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async setApiKey(
    providerId: string,
    apiKey: string,
  ): Promise<{
    providerId: string;
    apiKeyConfigured: boolean;
    apiKeyHint?: string;
    snapshot: AiSnapshot;
  }> {
    const id = providerId.trim();
    const config = await this.deps.aiConfigStore.readReadonly();
    if (!config.providers.some((item) => item.id === id)) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    const trimmed = apiKey.trim();
    if (!trimmed) {
      await this.deps.secretStore.deleteSecret(id);
    } else {
      await this.deps.secretStore.setSecret(id, trimmed);
    }
    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(config, secretMeta);
    const meta = secretMeta[id];
    return {
      providerId: id,
      apiKeyConfigured: Boolean(meta?.configured),
      ...(meta?.hint ? { apiKeyHint: meta.hint } : {}),
      snapshot,
    };
  }

  async clearApiKey(
    providerId: string,
  ): Promise<{ providerId: string; apiKeyConfigured: false; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const config = await this.deps.aiConfigStore.readReadonly();
    if (!config.providers.some((item) => item.id === id)) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    await this.deps.secretStore.deleteSecret(id);
    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    return {
      providerId: id,
      apiKeyConfigured: false,
      snapshot: buildSnapshot(config, secretMeta),
    };
  }

  async revealApiKey(providerId: string): Promise<{ providerId: string; apiKey: string | null }> {
    const id = providerId.trim();
    const config = await this.deps.aiConfigStore.readReadonly();
    if (!config.providers.some((item) => item.id === id)) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    const secret = await this.deps.secretStore.getSecret(id);
    return { providerId: id, apiKey: secret ?? null };
  }

  async fetchProviderModels(
    providerId: string,
    options?: { signal?: AbortSignal },
  ): Promise<{
    providerId: string;
    models: string[];
    latencyMs: number;
    provider: AiProviderView;
    snapshot: AiSnapshot;
  }> {
    const id = providerId.trim();
    const config = await this.deps.aiConfigStore.readReadonly();
    const provider = config.providers.find((item) => item.id === id);
    if (!provider) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    const apiKey = await this.deps.secretStore.getSecret(id);
    if (!provider.noKey && provider.kind !== "local-service" && !apiKey) {
      throw new AiServiceError(
        "AI_PROVIDER_NEEDS_API_KEY",
        `Model Provider '${provider.name}' requires an API key before fetching models.`,
      );
    }

    let fetchedModels: string[] = [];
    let latencyMs = 0;
    try {
      const result = await this.client.listModels({
        endpoint: provider.endpoint,
        ...(apiKey !== undefined ? { apiKey } : {}),
        ...(options?.signal !== undefined ? { signal: options.signal } : {}),
      });
      fetchedModels = result.models;
      latencyMs = result.latencyMs;
    } catch (error) {
      throw mapClientError(error);
    }

    const now = new Date().toISOString();
    const preset = findAiProviderPreset(provider.presetId);
    const presetCandidates = getAiPresetCandidateModels(preset, provider.regionId);

    const updated = await this.deps.aiConfigStore.update((current) => {
      const existingCatalog = current.catalogs[id] ?? emptyCatalog(id);
      const mergedAvailable = dedupeNonEmptyStrings([
        ...fetchedModels,
        ...existingCatalog.customModels,
        ...(fetchedModels.length === 0 ? presetCandidates : []),
      ]);
      const nextCatalog: AiModelCatalog = {
        providerId: id,
        availableModels: mergedAvailable,
        enabledModels: existingCatalog.enabledModels,
        customModels: existingCatalog.customModels,
        lastFetchedAt: now,
      };
      return {
        ...current,
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      providerId: id,
      models: fetchedModels,
      latencyMs,
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async toggleProviderModel(
    providerId: string,
    modelId: string,
    enabled: boolean,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const targetModelId = modelId.trim();
    if (!targetModelId) {
      throw new AiServiceError("AI_INVALID_INPUT", "Model id cannot be empty.");
    }
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      if (!current.providers.some((item) => item.id === id)) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const catalog = current.catalogs[id] ?? emptyCatalog(id);
      const nextEnabled = enabled
        ? dedupeNonEmptyStrings([...catalog.enabledModels, targetModelId])
        : catalog.enabledModels.filter((item) => item !== targetModelId);
      const nextAvailable = enabled
        ? dedupeNonEmptyStrings([...catalog.availableModels, targetModelId])
        : catalog.availableModels;

      const nextCatalog: AiModelCatalog = {
        ...catalog,
        availableModels: nextAvailable,
        enabledModels: nextEnabled,
      };
      const nextSettings: AiSettings = enabled
        ? autoAssignDefaultModelIfUnset(current.settings, id, [targetModelId])
        : {
            ...current.settings,
            featureBindings: clearBindingsForModel(
              current.settings.featureBindings,
              id,
              targetModelId,
              current.providers,
              current.catalogs,
            ),
          };

      return {
        ...current,
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        settings: nextSettings,
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async addCustomModels(
    providerId: string,
    rawModels: string | string[],
  ): Promise<{
    providerId: string;
    addedModels: string[];
    provider: AiProviderView;
    snapshot: AiSnapshot;
  }> {
    const id = providerId.trim();
    const parsed = parseModelListInput(rawModels);
    if (parsed.length === 0) {
      throw new AiServiceError("AI_INVALID_INPUT", "Provide at least one non-empty model id.");
    }
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      if (!current.providers.some((item) => item.id === id)) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const catalog = current.catalogs[id] ?? emptyCatalog(id);
      const nextCatalog: AiModelCatalog = {
        ...catalog,
        customModels: dedupeNonEmptyStrings([...catalog.customModels, ...parsed]),
        availableModels: dedupeNonEmptyStrings([...catalog.availableModels, ...parsed]),
        enabledModels: dedupeNonEmptyStrings([...catalog.enabledModels, ...parsed]),
      };
      const nextSettings = autoAssignDefaultModelIfUnset(current.settings, id, parsed);
      return {
        ...current,
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        settings: nextSettings,
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      providerId: id,
      addedModels: parsed,
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async selectAllModels(
    providerId: string,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      if (!current.providers.some((item) => item.id === id)) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const catalog = current.catalogs[id] ?? emptyCatalog(id);
      const allModels = dedupeNonEmptyStrings([...catalog.availableModels, ...catalog.customModels]);
      const nextCatalog: AiModelCatalog = {
        ...catalog,
        availableModels: allModels,
        enabledModels: allModels,
      };
      const nextSettings = autoAssignDefaultModelIfUnset(current.settings, id, allModels);
      return {
        ...current,
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        settings: nextSettings,
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async clearAllModels(
    providerId: string,
  ): Promise<{ provider: AiProviderView; snapshot: AiSnapshot }> {
    const id = providerId.trim();
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      if (!current.providers.some((item) => item.id === id)) {
        throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
      }
      const catalog = current.catalogs[id] ?? emptyCatalog(id);
      const nextCatalog: AiModelCatalog = {
        ...catalog,
        enabledModels: [],
      };
      const featureBindings = clearBindingsForProvider(current.settings.featureBindings, id);
      return {
        ...current,
        catalogs: {
          ...current.catalogs,
          [id]: nextCatalog,
        },
        settings: {
          ...current.settings,
          featureBindings,
        },
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return {
      provider: snapshot.providers.find((item) => item.id === id)!,
      snapshot,
    };
  }

  async updateAiSettings(
    patch: UpdateAiSettingsInput,
  ): Promise<{ settings: AiSettings; snapshot: AiSnapshot }> {
    const now = new Date().toISOString();

    const updated = await this.deps.aiConfigStore.update((current) => {
      const featureBindings: AiFeatureBindings = { ...current.settings.featureBindings };
      const applyBinding = (
        key: keyof AiFeatureBindings,
        value: string | null | undefined,
      ) => {
        if (value === undefined) return;
        const trimmed = value === null ? "" : value.trim();
        if (!trimmed) {
          delete featureBindings[key];
        } else {
          featureBindings[key] = trimmed;
        }
      };

      applyBinding("defaultModelId", patch.defaultModelId);
      applyBinding("summaryModelId", patch.summaryModelId);
      applyBinding("translationModelId", patch.translationModelId);
      applyBinding("tagsModelId", patch.tagsModelId);

      const nextSettings: AiSettings = {
        featureBindings,
        autoDraftNotesOnImport:
          patch.autoDraftNotesOnImport ?? current.settings.autoDraftNotesOnImport,
        enableTagSuggestions:
          patch.enableTagSuggestions ?? current.settings.enableTagSuggestions,
      };

      if (patch.targetLanguage !== undefined) {
        const trimmedLang = patch.targetLanguage === null ? "" : patch.targetLanguage.trim();
        if (trimmedLang) {
          nextSettings.targetLanguage = trimmedLang;
        }
      } else if (current.settings.targetLanguage) {
        nextSettings.targetLanguage = current.settings.targetLanguage;
      }

      return {
        ...current,
        settings: nextSettings,
        updatedAt: now,
      };
    });

    const secretMeta = await this.deps.secretStore.listSecretMetadata();
    const snapshot = buildSnapshot(updated, secretMeta);
    return { settings: updated.settings, snapshot };
  }

  async testProviderConnection(
    providerId: string,
    options?: { signal?: AbortSignal },
  ): Promise<AiConnectionTestResult> {
    const id = providerId.trim();
    const config = await this.deps.aiConfigStore.readReadonly();
    const provider = config.providers.find((item) => item.id === id);
    if (!provider) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    const apiKey = await this.deps.secretStore.getSecret(id);
    if (!provider.noKey && provider.kind !== "local-service" && !apiKey) {
      return {
        ok: false,
        latencyMs: 0,
        message: `Model Provider '${provider.name}' requires an API key.`,
        status: "needs-config",
      };
    }

    const catalog = config.catalogs[id];
    const probeModel = provider.noList
      ? catalog?.enabledModels[0] ?? catalog?.availableModels[0]
      : undefined;

    const result = await this.client.testConnection({
      endpoint: provider.endpoint,
      ...(apiKey !== undefined ? { apiKey } : {}),
      ...(provider.noList !== undefined ? { noList: provider.noList } : {}),
      ...(probeModel ? { model: probeModel } : {}),
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    });
    return {
      ok: result.ok,
      latencyMs: result.latencyMs,
      message: result.message,
      status: result.ok ? "connected" : "error",
      ...(probeModel ? { modelId: probeModel } : {}),
    };
  }

  async testProviderModel(
    providerId: string,
    modelId: string,
    options?: { signal?: AbortSignal },
  ): Promise<AiConnectionTestResult> {
    const id = providerId.trim();
    const targetModel = modelId.trim();
    if (!targetModel) {
      throw new AiServiceError("AI_INVALID_INPUT", "Model id cannot be empty.");
    }
    const config = await this.deps.aiConfigStore.readReadonly();
    const provider = config.providers.find((item) => item.id === id);
    if (!provider) {
      throw new AiServiceError("AI_PROVIDER_NOT_FOUND", `Model Provider '${id}' not found.`);
    }
    const apiKey = await this.deps.secretStore.getSecret(id);
    if (!provider.noKey && provider.kind !== "local-service" && !apiKey) {
      return {
        ok: false,
        latencyMs: 0,
        message: `Model Provider '${provider.name}' requires an API key.`,
        status: "needs-config",
        modelId: targetModel,
      };
    }

    const result = await this.client.testConnection({
      endpoint: provider.endpoint,
      ...(apiKey !== undefined ? { apiKey } : {}),
      model: targetModel,
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    });
    return {
      ok: result.ok,
      latencyMs: result.latencyMs,
      message: result.message,
      status: result.ok ? "connected" : "error",
      modelId: targetModel,
    };
  }

  async draftSkillNote(input: DraftSkillNoteInput): Promise<AiDraftNoteResult> {
    const source = await this.deps.readSourceContext(input.sourceId);
    if (!source) {
      throw new AiServiceError("SOURCE_NOT_FOUND", `Skills group '${input.sourceId}' not found.`);
    }
    const leaf = source.leafs.find((item) => item.id === input.leafId);
    if (!leaf) {
      throw new AiServiceError(
        "SKILL_NOT_FOUND",
        `Skill '${input.leafId}' not found in group '${input.sourceId}'.`,
      );
    }

    const key = buildSkillPrivateNoteKey(source.sourceId, leaf.id);
    const existing = await this.deps.desktopWorkspaceStore.readNoteReadonly(key);
    if (existing.exists && normalizePrivateNoteText(existing.text).length > 0 && !input.force) {
      return {
        status: "needs-confirmation",
        key,
        existingText: existing.text,
        existingSource: existing.source,
        existingUpdatedAt: existing.updatedAt,
      };
    }

    // Critical invariant: read and pass the FULL, UNTRUNCATED SKILL.md content.
    const fullSkillMarkdown = await fs.readFile(leaf.skillFilePath, "utf8");
    const resolved = await this.resolveInvocation("summary");
    const targetLanguage = resolveTargetLanguage(input.language, resolved.settings.targetLanguage);

    let completion;
    try {
      completion = await this.client.chatCompletion({
        endpoint: resolved.provider.endpoint,
        ...(resolved.apiKey !== undefined ? { apiKey: resolved.apiKey } : {}),
        model: resolved.modelId,
        temperature: 0.2,
        messages: [
          {
            role: "system",
            content: buildSkillSummarySystemPrompt(targetLanguage),
          },
          {
            role: "user",
            content: [
              `Skill Title: ${leaf.title}`,
              `Installed Group: ${source.displayName}`,
              `Relative Path: ${leaf.relativePath}`,
              "",
              "Complete SKILL.md:",
              fullSkillMarkdown,
            ].join("\n"),
          },
        ],
        ...(input.signal !== undefined ? { signal: input.signal } : {}),
      });
    } catch (error) {
      throw mapClientError(error);
    }

    const draftedText = cleanDraftedNoteOutput(completion.content);
    const writeResult = await this.deps.desktopWorkspaceStore.writeAiNote(key, draftedText, {
      force: Boolean(input.force),
    });

    if (!writeResult.written) {
      return {
        status: "needs-confirmation",
        key,
        existingText: writeResult.existingText,
        existingSource: writeResult.existingSource,
        existingUpdatedAt: writeResult.existingUpdatedAt,
      };
    }

    return {
      status: "saved",
      key,
      text: writeResult.snapshot.text,
      source: "ai",
      updatedAt: writeResult.snapshot.updatedAt,
      revision: writeResult.snapshot.revision,
      providerId: resolved.provider.id,
      providerName: resolved.provider.name,
      modelId: resolved.modelId,
    };
  }

  async draftGroupNote(input: DraftGroupNoteInput): Promise<AiDraftNoteResult> {
    const source = await this.deps.readSourceContext(input.sourceId);
    if (!source) {
      throw new AiServiceError("SOURCE_NOT_FOUND", `Skills group '${input.sourceId}' not found.`);
    }

    const key = buildSourcePrivateNoteKey(source.sourceId);
    const existing = await this.deps.desktopWorkspaceStore.readNoteReadonly(key);
    if (existing.exists && normalizePrivateNoteText(existing.text).length > 0 && !input.force) {
      return {
        status: "needs-confirmation",
        key,
        existingText: existing.text,
        existingSource: existing.source,
        existingUpdatedAt: existing.updatedAt,
      };
    }

    const readme = await readGroupReadme(source.checkoutPath);
    const resolved = await this.resolveInvocation("summary");
    const targetLanguage = resolveTargetLanguage(input.language, resolved.settings.targetLanguage);

    const skillLines = source.leafs.map((leaf) =>
      leaf.description
        ? `- ${leaf.title}: ${leaf.description}`
        : `- ${leaf.title}`,
    );

    const userSections = [
      `Installed Group Name: ${source.displayName}`,
      `Member Skills (${source.leafs.length}):`,
      skillLines.length > 0 ? skillLines.join("\n") : "(no valid skills discovered)",
    ];
    if (readme) {
      userSections.push("", "Group README:", readme);
    }

    let completion;
    try {
      completion = await this.client.chatCompletion({
        endpoint: resolved.provider.endpoint,
        ...(resolved.apiKey !== undefined ? { apiKey: resolved.apiKey } : {}),
        model: resolved.modelId,
        temperature: 0.2,
        messages: [
          {
            role: "system",
            content: buildGroupSummarySystemPrompt(targetLanguage),
          },
          {
            role: "user",
            content: userSections.join("\n"),
          },
        ],
        ...(input.signal !== undefined ? { signal: input.signal } : {}),
      });
    } catch (error) {
      throw mapClientError(error);
    }

    const draftedText = cleanDraftedNoteOutput(completion.content);
    const writeResult = await this.deps.desktopWorkspaceStore.writeAiNote(key, draftedText, {
      force: Boolean(input.force),
    });

    if (!writeResult.written) {
      return {
        status: "needs-confirmation",
        key,
        existingText: writeResult.existingText,
        existingSource: writeResult.existingSource,
        existingUpdatedAt: writeResult.existingUpdatedAt,
      };
    }

    return {
      status: "saved",
      key,
      text: writeResult.snapshot.text,
      source: "ai",
      updatedAt: writeResult.snapshot.updatedAt,
      revision: writeResult.snapshot.revision,
      providerId: resolved.provider.id,
      providerName: resolved.provider.name,
      modelId: resolved.modelId,
    };
  }

  async fillMissingGroupNotes(
    input: FillMissingGroupNotesInput,
  ): Promise<AiFillMissingNotesResult> {
    const source = await this.deps.readSourceContext(input.sourceId);
    if (!source) {
      throw new AiServiceError("SOURCE_NOT_FOUND", `Skills group '${input.sourceId}' not found.`);
    }

    // Fail fast if no Model Provider is configured before iterating items.
    await this.resolveInvocation("summary");

    let savedCount = 0;
    let skippedCount = 0;
    let failedCount = 0;

    let groupNote: AiFillMissingNotesResult["groupNote"];
    const groupKey = buildSourcePrivateNoteKey(source.sourceId);
    const existingGroupNote = await this.deps.desktopWorkspaceStore.readNoteReadonly(groupKey);
    if (existingGroupNote.exists && normalizePrivateNoteText(existingGroupNote.text).length > 0) {
      groupNote = { status: "skipped-existing", text: existingGroupNote.text };
      skippedCount += 1;
    } else {
      try {
        const result = await this.draftGroupNote({
          sourceId: source.sourceId,
          ...(input.language !== undefined ? { language: input.language } : {}),
          force: false,
          ...(input.signal !== undefined ? { signal: input.signal } : {}),
        });
        if (result.status === "saved") {
          groupNote = { status: "saved", text: result.text };
          savedCount += 1;
        } else {
          groupNote = { status: "skipped-existing", text: result.existingText };
          skippedCount += 1;
        }
      } catch (error) {
        if (error instanceof AiServiceError && error.code === "AI_ABORTED") {
          throw error;
        }
        groupNote = {
          status: "failed",
          error: error instanceof Error ? error.message : String(error),
        };
        failedCount += 1;
      }
    }

    const skillNotes: AiFillMissingNotesResult["skillNotes"] = [];
    for (const leaf of source.leafs) {
      if (input.signal?.aborted) {
        throw new AiServiceError("AI_ABORTED", "Batch note drafting was cancelled.");
      }
      const skillKey = buildSkillPrivateNoteKey(source.sourceId, leaf.id);
      const existingSkillNote = await this.deps.desktopWorkspaceStore.readNoteReadonly(skillKey);
      if (existingSkillNote.exists && normalizePrivateNoteText(existingSkillNote.text).length > 0) {
        skillNotes.push({
          leafId: leaf.id,
          title: leaf.title,
          status: "skipped-existing",
          text: existingSkillNote.text,
        });
        skippedCount += 1;
        continue;
      }

      try {
        const drafted = await this.draftSkillNote({
          sourceId: source.sourceId,
          leafId: leaf.id,
          ...(input.language !== undefined ? { language: input.language } : {}),
          force: false,
          ...(input.signal !== undefined ? { signal: input.signal } : {}),
        });
        if (drafted.status === "saved") {
          skillNotes.push({
            leafId: leaf.id,
            title: leaf.title,
            status: "saved",
            text: drafted.text,
          });
          savedCount += 1;
        } else {
          skillNotes.push({
            leafId: leaf.id,
            title: leaf.title,
            status: "skipped-existing",
            text: drafted.existingText,
          });
          skippedCount += 1;
        }
      } catch (error) {
        if (error instanceof AiServiceError && error.code === "AI_ABORTED") {
          throw error;
        }
        skillNotes.push({
          leafId: leaf.id,
          title: leaf.title,
          status: "failed",
          error: error instanceof Error ? error.message : String(error),
        });
        failedCount += 1;
      }
    }

    return {
      sourceId: source.sourceId,
      groupNote,
      skillNotes,
      savedCount,
      skippedCount,
      failedCount,
    };
  }

  async translateDocument(input: TranslateDocumentInput): Promise<AiDocumentTranslationResult> {
    if (typeof input.content !== "string" || input.content.length === 0) {
      throw new AiServiceError("AI_INVALID_INPUT", "Document content cannot be empty.");
    }

    const config = await this.deps.aiConfigStore.readReadonly();
    const targetLanguage = resolveTargetLanguage(
      input.targetLanguage,
      config.settings.targetLanguage,
    );
    const contentHash = computeTranslationContentHash(input.content);

    if (!input.forceRetranslate) {
      const cached = await this.deps.translationCacheStore.get(contentHash, targetLanguage);
      if (cached) {
        return {
          translatedContent: cached.translatedContent,
          targetLanguage: cached.targetLanguage,
          contentHash: cached.contentHash,
          providerId: cached.providerId,
          providerName: cached.providerName,
          modelId: cached.modelId,
          translatedAt: cached.translatedAt,
          fromCache: true,
        };
      }
    }

    const resolved = await this.resolveInvocation("translation");
    const chunks = splitMarkdownIntoChunks(input.content, TRANSLATION_CHUNK_MAX_CHARS);
    const systemPrompt = buildTranslationSystemPrompt(targetLanguage);
    const translatedChunks: string[] = [];

    for (let index = 0; index < chunks.length; index += 1) {
      if (input.signal?.aborted) {
        throw new AiServiceError("AI_ABORTED", "Document translation was cancelled.");
      }

      const chunk = chunks[index]!;
      const userPrompt =
        chunks.length === 1
          ? chunk
          : [
              `[Part ${index + 1} of ${chunks.length} — maintain exact Markdown formatting and consistent terminology with prior parts. Return ONLY the translated Markdown for this part.]`,
              "",
              chunk,
            ].join("\n");

      let completion;
      for (let attempt = 0; ; attempt += 1) {
        try {
          completion = await this.client.chatCompletion({
            endpoint: resolved.provider.endpoint,
            ...(resolved.apiKey !== undefined ? { apiKey: resolved.apiKey } : {}),
            model: resolved.modelId,
            temperature: 0.2,
            timeoutMs: TRANSLATION_CHUNK_TIMEOUT_MS,
            messages: [
              { role: "system", content: systemPrompt },
              { role: "user", content: userPrompt },
            ],
            ...(input.signal !== undefined ? { signal: input.signal } : {}),
          });
          break;
        } catch (error) {
          const isRetryable =
            error instanceof OpenAiClientError
            && error.status !== undefined
            && TRANSLATION_RETRYABLE_STATUS_CODES.has(error.status)
            && attempt < TRANSLATION_MAX_TRANSIENT_RETRIES
            && !input.signal?.aborted;
          if (!isRetryable) {
            throw mapClientError(error);
          }
          await sleepAbortable(2_500 * (attempt + 1), input.signal);
        }
      }

      translatedChunks.push(stripOuterMarkdownFence(completion.content, chunk));
    }

    const translatedContent = translatedChunks.join("\n\n");
    const translatedAt = new Date().toISOString();
    await this.deps.translationCacheStore.set({
      contentHash,
      targetLanguage,
      translatedContent,
      providerId: resolved.provider.id,
      providerName: resolved.provider.name,
      modelId: resolved.modelId,
      translatedAt,
    });

    return {
      translatedContent,
      targetLanguage,
      contentHash,
      providerId: resolved.provider.id,
      providerName: resolved.provider.name,
      modelId: resolved.modelId,
      translatedAt,
      fromCache: false,
    };
  }

  async suggestGroupTags(input: SuggestGroupTagsInput): Promise<SuggestGroupTagsResult> {
    const source = await this.deps.readSourceContext(input.sourceId);
    if (!source) {
      throw new AiServiceError("SOURCE_NOT_FOUND", `Skills group '${input.sourceId}' not found.`);
    }

    const [resolved, readme, workspace] = await Promise.all([
      this.resolveInvocation("tags"),
      readGroupReadme(source.checkoutPath),
      this.deps.desktopWorkspaceStore.readReadonly(),
    ]);

    const groupNote = workspace?.privateNotesByKey[buildSourcePrivateNoteKey(source.sourceId)]?.text;
    const tagsByGroupKey = workspace?.groupTags.tagsByGroupKey ?? {};

    // Collect tags already applied to the target Installed Group so we neither prompt nor return them.
    const appliedTargetTags = [
      ...(tagsByGroupKey[`source:${source.sourceId}`] ?? []),
      ...(tagsByGroupKey[source.sourceId] ?? []),
    ];
    const appliedTitlesByLower = new Map<string, string>();
    for (const tag of appliedTargetTags) {
      const trimmed = tag.title.trim();
      if (!trimmed) continue;
      const lower = trimmed.toLowerCase();
      if (!appliedTitlesByLower.has(lower)) {
        appliedTitlesByLower.set(lower, trimmed);
      }
    }
    const appliedTagTitles = [...appliedTitlesByLower.values()];

    // Collect existing tags across all groups with usage counts (never mutates workspace).
    const existingTagsByLower = new Map<
      string,
      { title: string; count: number; accentRawValue: string; tagId?: string }
    >();
    for (const groupTags of Object.values(tagsByGroupKey)) {
      for (const tag of groupTags) {
        const trimmed = tag.title.trim();
        if (!trimmed) continue;
        const key = trimmed.toLowerCase();
        const current = existingTagsByLower.get(key);
        if (current) {
          current.count += 1;
        } else {
          existingTagsByLower.set(key, {
            title: trimmed,
            count: 1,
            accentRawValue: tag.accentRawValue || pickDeterministicTagAccent(trimmed),
            ...(tag.tagId ? { tagId: tag.tagId } : {}),
          });
        }
      }
    }

    const existingTagsSorted = [...existingTagsByLower.values()]
      .filter((tag) => !appliedTitlesByLower.has(tag.title.toLowerCase()))
      .sort((left, right) => right.count - left.count || left.title.localeCompare(right.title));

    const existingTagSummary =
      existingTagsSorted.length > 0
        ? existingTagsSorted.map((tag) => `- "${tag.title}" (used ${tag.count}x)`).join("\n")
        : "(none yet)";

    const skillSummary =
      source.leafs.length > 0
        ? source.leafs
            .map((leaf) =>
              leaf.description ? `- ${leaf.title}: ${leaf.description}` : `- ${leaf.title}`,
            )
            .join("\n")
        : "(no valid skills)";

    const userSections = [
      `Installed Group: ${source.displayName}`,
      ...(groupNote ? ["", `Group Private Note: ${groupNote}`] : []),
      ...(appliedTagTitles.length > 0
        ? [
            "",
            "Already Applied Tags on This Group (DO NOT repeat any of these):",
            appliedTagTitles.map((title) => `- "${title}"`).join("\n"),
          ]
        : []),
      "",
      "Member Skills:",
      skillSummary,
      ...(readme ? ["", "Group README (excerpt):", readme.slice(0, 4_000)] : []),
      "",
      "Existing Tag Library (prefer reusing exact titles when relevant):",
      existingTagSummary,
    ];

    let completion;
    try {
      completion = await this.client.chatCompletion({
        endpoint: resolved.provider.endpoint,
        ...(resolved.apiKey !== undefined ? { apiKey: resolved.apiKey } : {}),
        model: resolved.modelId,
        temperature: 0.2,
        messages: [
          {
            role: "system",
            content: buildTagSuggestionSystemPrompt(),
          },
          {
            role: "user",
            content: userSections.join("\n"),
          },
        ],
        ...(input.signal !== undefined ? { signal: input.signal } : {}),
      });
    } catch (error) {
      throw mapClientError(error);
    }

    const rawTitles = parseSuggestedTagTitles(completion.content);
    const suggestions: AiTagSuggestion[] = [];
    const seen = new Set<string>();

    for (const rawTitle of rawTitles) {
      const normalized = rawTitle.trim();
      if (!normalized) continue;
      const lower = normalized.toLowerCase();
      if (appliedTitlesByLower.has(lower)) continue;
      if (seen.has(lower)) continue;
      seen.add(lower);

      const matched = existingTagsByLower.get(lower);
      if (matched) {
        suggestions.push({
          title: matched.title,
          isExisting: true,
          accentRawValue: matched.accentRawValue,
          ...(matched.tagId ? { tagId: matched.tagId } : {}),
        });
      } else {
        suggestions.push({
          title: normalized,
          isExisting: false,
          accentRawValue: pickDeterministicTagAccent(normalized),
        });
      }
      if (suggestions.length >= 3) break;
    }

    return {
      sourceId: source.sourceId,
      suggestions,
      providerId: resolved.provider.id,
      providerName: resolved.provider.name,
      modelId: resolved.modelId,
    };
  }

  private async resolveInvocation(feature: AiFeatureKind): Promise<{
    provider: AiModelProvider;
    modelId: string;
    apiKey?: string;
    settings: AiSettings;
  }> {
    const config = await this.deps.aiConfigStore.readReadonly();
    const bindings = config.settings.featureBindings;
    const featureOverride =
      feature === "summary"
        ? bindings.summaryModelId
        : feature === "translation"
          ? bindings.translationModelId
          : bindings.tagsModelId;
    const requestedRef = featureOverride?.trim() || bindings.defaultModelId?.trim();

    let resolvedProvider: AiModelProvider | undefined;
    let resolvedModelId: string | undefined;

    if (requestedRef) {
      const parsed = parseAiModelRef(requestedRef);
      if (parsed.providerId) {
        const candidateProvider = config.providers.find(
          (item) => item.id === parsed.providerId && item.enabled,
        );
        if (candidateProvider) {
          const catalog = config.catalogs[candidateProvider.id];
          if (!parsed.modelId || !catalog?.enabledModels.includes(parsed.modelId)) {
            throw new AiServiceError(
              "AI_MODEL_NOT_SELECTED",
              `Model '${parsed.modelId || requestedRef}' is not enabled on Model Provider '${candidateProvider.name}'.`,
            );
          }
          resolvedProvider = candidateProvider;
          resolvedModelId = parsed.modelId;
        }
      } else {
        for (const provider of config.providers) {
          if (!provider.enabled) continue;
          const catalog = config.catalogs[provider.id];
          if (catalog?.enabledModels.includes(parsed.modelId)) {
            resolvedProvider = provider;
            resolvedModelId = parsed.modelId;
            break;
          }
        }
        if (!resolvedProvider && config.providers.some((item) => item.enabled)) {
          throw new AiServiceError(
            "AI_MODEL_NOT_SELECTED",
            `Model '${parsed.modelId}' is not enabled on any active Model Provider.`,
          );
        }
      }
    }

    if (!resolvedProvider || !resolvedModelId) {
      for (const provider of config.providers) {
        if (!provider.enabled) continue;
        const firstModel = config.catalogs[provider.id]?.enabledModels[0];
        if (firstModel) {
          resolvedProvider = provider;
          resolvedModelId = firstModel;
          break;
        }
      }
    }

    if (!resolvedProvider) {
      const anyEnabledProvider = config.providers.find((item) => item.enabled);
      if (anyEnabledProvider) {
        throw new AiServiceError(
          "AI_MODEL_NOT_SELECTED",
          `Model Provider '${anyEnabledProvider.name}' has no enabled models selected.`,
        );
      }
      throw new AiServiceError(
        "AI_NOT_CONFIGURED",
        "No enabled Model Provider is configured. Open Settings -> AI Models to add one.",
      );
    }
    if (!resolvedModelId) {
      throw new AiServiceError(
        "AI_MODEL_NOT_SELECTED",
        `Model Provider '${resolvedProvider.name}' has no enabled models selected.`,
      );
    }

    const resolvedCatalog = config.catalogs[resolvedProvider.id];
    if (!resolvedCatalog?.enabledModels.includes(resolvedModelId)) {
      throw new AiServiceError(
        "AI_MODEL_NOT_SELECTED",
        `Model '${resolvedModelId}' is not enabled on Model Provider '${resolvedProvider.name}'.`,
      );
    }

    const apiKey = await this.deps.secretStore.getSecret(resolvedProvider.id);
    if (!resolvedProvider.noKey && resolvedProvider.kind !== "local-service" && !apiKey) {
      throw new AiServiceError(
        "AI_PROVIDER_NEEDS_API_KEY",
        `Model Provider '${resolvedProvider.name}' needs an API key configured on this machine.`,
      );
    }

    return {
      provider: resolvedProvider,
      modelId: resolvedModelId,
      ...(apiKey !== undefined ? { apiKey } : {}),
      settings: config.settings,
    };
  }
}

/**
 * Splits long Markdown content into chunks <= maxChars along heading or paragraph boundaries
 * without ever splitting inside a fenced code block (``` or ~~~).
 */
export function splitMarkdownIntoChunks(
  content: string,
  maxChars = TRANSLATION_CHUNK_MAX_CHARS,
): string[] {
  const normalizedContent = content.startsWith("\uFEFF") ? content.slice(1) : content;
  if (normalizedContent.length <= maxChars) {
    return [normalizedContent];
  }

  // Group content into atomic blocks (fenced code blocks stay whole; prose splits on blank lines / headings).
  const lines = normalizedContent.split("\n");
  const blocks: Array<{ text: string; isCodeFence: boolean }> = [];
  let currentLines: string[] = [];
  let activeFence: { marker: string; length: number } | undefined;

  const flushBlock = (isCodeFence = false) => {
    if (currentLines.length > 0) {
      blocks.push({ text: currentLines.join("\n"), isCodeFence });
      currentLines = [];
    }
  };

  let startIndex = 0;
  if (lines[0]?.trim() === "---") {
    const closingIdx = lines.findIndex(
      (line, idx) => idx > 0 && (line.trim() === "---" || line.trim() === "..."),
    );
    const hasYamlMapping = closingIdx > 1
      && lines.slice(1, closingIdx).some((line) => /^[A-Za-z0-9_.-]+\s*:/.test(line.trim()));
    if (closingIdx > 0 && hasYamlMapping) {
      blocks.push({ text: lines.slice(0, closingIdx + 1).join("\n"), isCodeFence: false });
      startIndex = closingIdx + 1;
      while (startIndex < lines.length && lines[startIndex]?.trim() === "") {
        startIndex += 1;
      }
    }
  }

  for (let lineIdx = startIndex; lineIdx < lines.length; lineIdx += 1) {
    const line = lines[lineIdx]!;
    const trimmed = line.trimStart();
    const fenceMatch = trimmed.match(/^(`{3,}|~{3,})/);

    if (activeFence) {
      currentLines.push(line);
      if (
        fenceMatch
        && fenceMatch[1]![0] === activeFence.marker
        && fenceMatch[1]!.length >= activeFence.length
        && trimmed.slice(fenceMatch[1]!.length).trim().length === 0
      ) {
        activeFence = undefined;
        flushBlock(true);
      }
      continue;
    }

    if (fenceMatch) {
      const marker = fenceMatch[1]![0]!;
      const infoString = trimmed.slice(fenceMatch[1]!.length);
      // CommonMark: backtick fence info strings cannot contain backticks (prevents inline ```foo``` false positives).
      if (marker !== "`" || !infoString.includes("`")) {
        flushBlock(false);
        activeFence = { marker, length: fenceMatch[1]!.length };
        currentLines.push(line);
        continue;
      }
    }

    if (trimmed.length === 0) {
      flushBlock(false);
      continue;
    }

    if (/^#{1,6}\s+/.test(trimmed) && currentLines.length > 0) {
      flushBlock(false);
    }

    currentLines.push(line);
  }
  flushBlock(Boolean(activeFence));

  // Sub-split oversized non-code blocks (e.g., dense tables or long lists without blank lines) on line boundaries.
  const sizedBlocks: string[] = [];
  for (const block of blocks) {
    if (block.isCodeFence || block.text.length <= maxChars) {
      sizedBlocks.push(block.text);
      continue;
    }
    let slice = "";
    for (const line of block.text.split("\n")) {
      if (!slice) {
        slice = line;
      } else if (slice.length + 1 + line.length <= maxChars) {
        slice = `${slice}\n${line}`;
      } else {
        sizedBlocks.push(slice);
        slice = line;
      }
    }
    if (slice) sizedBlocks.push(slice);
  }

  const chunks: string[] = [];
  let currentChunk = "";

  for (const block of sizedBlocks) {
    if (!currentChunk) {
      currentChunk = block;
      continue;
    }

    if (currentChunk.length + 2 + block.length <= maxChars) {
      currentChunk = `${currentChunk}\n\n${block}`;
    } else {
      chunks.push(currentChunk);
      currentChunk = block;
    }
  }

  if (currentChunk) {
    chunks.push(currentChunk);
  }

  return chunks.length > 0 ? chunks : [content];
}

export function pickDeterministicTagAccent(title: string): string {
  const digest = crypto.createHash("sha256").update(title.trim().toLowerCase(), "utf8").digest();
  const index = digest[0]! % TAG_ACCENT_PALETTE.length;
  return TAG_ACCENT_PALETTE[index]!;
}

function buildSnapshot(
  config: AiConfigFile,
  secretMeta: Record<string, { configured: boolean; hint?: string }>,
): AiSnapshot {
  const providers: AiProviderView[] = config.providers.map((provider) => {
    const secret = secretMeta[provider.id];
    const apiKeyConfigured = Boolean(secret?.configured);
    const catalog = config.catalogs[provider.id] ?? emptyCatalog(provider.id);
    const status = computeProviderStatus(provider, apiKeyConfigured);
    return {
      ...provider,
      status,
      apiKeyConfigured,
      ...(secret?.hint ? { apiKeyHint: secret.hint } : {}),
      catalog,
    };
  });

  const hasWorkingProvider = providers.some(
    (provider) =>
      provider.enabled
      && (provider.noKey || provider.kind === "local-service" || provider.apiKeyConfigured)
      && provider.catalog.enabledModels.length > 0,
  );

  return {
    schemaVersion: config.schemaVersion,
    providers,
    settings: config.settings,
    presets: AI_PROVIDER_PRESETS,
    hasWorkingProvider,
    updatedAt: config.updatedAt,
  };
}

function computeProviderStatus(
  provider: AiModelProvider,
  apiKeyConfigured: boolean,
): AiProviderStatus {
  if (!provider.enabled) {
    return "unavailable";
  }
  if (provider.noKey || provider.kind === "local-service" || apiKeyConfigured) {
    return "available";
  }
  return "needs-config";
}

function emptyCatalog(providerId: string): AiModelCatalog {
  return {
    providerId,
    availableModels: [],
    enabledModels: [],
    customModels: [],
  };
}

function allocateProviderId(base: string, existingIds: string[]): string {
  const existing = new Set(existingIds);
  const slug = slugify(base) || "provider";
  if (!existing.has(slug)) {
    return slug;
  }
  let suffix = 2;
  while (existing.has(`${slug}-${suffix}`)) {
    suffix += 1;
  }
  return `${slug}-${suffix}`;
}

function autoAssignDefaultModelIfUnset(
  settings: AiSettings,
  providerId: string,
  candidateModels: string[],
): AiSettings {
  if (settings.featureBindings.defaultModelId || candidateModels.length === 0) {
    return settings;
  }
  return {
    ...settings,
    featureBindings: {
      ...settings.featureBindings,
      defaultModelId: formatAiModelRef(providerId, candidateModels[0]!),
    },
  };
}

function validateSafeEndpoint(endpoint: string, fieldPath = "endpoint"): string {
  try {
    return assertSafeAiProviderEndpoint(endpoint, fieldPath);
  } catch (error) {
    throw new AiServiceError(
      "AI_INVALID_INPUT",
      error instanceof Error ? error.message : String(error),
    );
  }
}

function clearBindingsForModel(
  bindings: AiFeatureBindings,
  providerId: string,
  modelId: string,
  providers: AiModelProvider[],
  catalogs: Record<string, AiModelCatalog>,
): AiFeatureBindings {
  const next: AiFeatureBindings = { ...bindings };
  const bareOwnerProviderId = findBareModelProviderId(providers, catalogs, modelId);
  for (const key of ["defaultModelId", "summaryModelId", "translationModelId", "tagsModelId"] as const) {
    const value = next[key];
    if (!value) continue;
    const parsed = parseAiModelRef(value);
    if (parsed.modelId !== modelId) continue;
    if (
      parsed.providerId === providerId
      || (!parsed.providerId && bareOwnerProviderId === providerId)
    ) {
      delete next[key];
    }
  }
  return next;
}

function findBareModelProviderId(
  providers: AiModelProvider[],
  catalogs: Record<string, AiModelCatalog>,
  modelId: string,
): string | undefined {
  for (const provider of providers) {
    if (!provider.enabled) continue;
    if (catalogs[provider.id]?.enabledModels.includes(modelId)) {
      return provider.id;
    }
  }
  for (const provider of providers) {
    if (catalogs[provider.id]?.enabledModels.includes(modelId)) {
      return provider.id;
    }
  }
  return undefined;
}

function clearBindingsForProvider(
  bindings: AiFeatureBindings,
  providerId: string,
): AiFeatureBindings {
  const next: AiFeatureBindings = { ...bindings };
  for (const key of ["defaultModelId", "summaryModelId", "translationModelId", "tagsModelId"] as const) {
    const value = next[key];
    if (!value) continue;
    const parsed = parseAiModelRef(value);
    if (parsed.providerId === providerId) {
      delete next[key];
    }
  }
  return next;
}

function findFirstEnabledModelRef(
  providers: AiModelProvider[],
  catalogs: Record<string, AiModelCatalog>,
): string | undefined {
  for (const provider of providers) {
    if (!provider.enabled) continue;
    const first = catalogs[provider.id]?.enabledModels[0];
    if (first) {
      return formatAiModelRef(provider.id, first);
    }
  }
  return undefined;
}

function parseModelListInput(raw: string | string[]): string[] {
  const items = Array.isArray(raw) ? raw : [raw];
  const models: string[] = [];
  for (const entry of items) {
    for (const part of entry.split(/[,\n]/)) {
      const trimmed = part.trim();
      if (trimmed) {
        models.push(trimmed);
      }
    }
  }
  return dedupeNonEmptyStrings(models);
}

function dedupeNonEmptyStrings(items: string[]): string[] {
  const seen = new Set<string>();
  const result: string[] = [];
  for (const item of items) {
    const trimmed = item.trim();
    if (!trimmed || seen.has(trimmed)) continue;
    seen.add(trimmed);
    result.push(trimmed);
  }
  return result;
}

function resolveTargetLanguage(explicitLanguage?: string, configuredLanguage?: string): string {
  return explicitLanguage?.trim() || configuredLanguage?.trim() || "en";
}

function buildSkillSummarySystemPrompt(targetLanguage: string): string {
  return [
    `You write concise, practical Private Notes for AI coding agent skills in target language '${targetLanguage}'.`,
    "Summarize the provided complete SKILL.md in 1-2 short, plain-text sentences:",
    "1. What the skill does (core purpose and capabilities).",
    "2. When to use it (trigger scenario or workflow).",
    "Rules: Output plain text only (no Markdown headings, bullet points, quotes, or preamble). Keep it accurate to the full document.",
  ].join("\n");
}

function buildGroupSummarySystemPrompt(targetLanguage: string): string {
  return [
    `You write concise, practical Private Notes for Installed Groups (collections of AI coding agent skills) in target language '${targetLanguage}'.`,
    "Summarize the repository/group in 1-2 short, plain-text sentences explaining what the group provides and when to use it.",
    "Rules: Output plain text only (no Markdown headings, bullet points, quotes, or preamble).",
  ].join("\n");
}

function buildTranslationSystemPrompt(targetLanguage: string): string {
  return [
    `You are a senior technical documentation translator translating Markdown/plain-text documentation into '${targetLanguage}'.`,
    "",
    "Translation quality principles (baoyu-translate):",
    "- Produce natural, idiomatic technical prose in the target language rather than stiff literal word-for-word translation.",
    "- Keep technical terminology consistent throughout the document.",
    "- For specialized technical terms where precision matters, annotate the original English term in parentheses on first occurrence when helpful (e.g., 渐进式披露 (Progressive Disclosure)).",
    "",
    "Markdown structural fidelity principles (mkdocs-translations):",
    "- Strictly preserve ALL Markdown structure: headings (#), lists, tables, blockquotes, links, image paths/alt URLs, admonitions, and HTML tags.",
    "- NEVER translate or alter fenced code blocks, inline code spans, CLI commands, flags, environment variable names, URLs, file paths, or YAML frontmatter keys.",
    "- If YAML frontmatter (--- ... ---) is present at the top, ALWAYS preserve the --- delimiters, all YAML keys (e.g., name, description, author), and technical identifiers/slugs (e.g., the name slug), and ALWAYS translate human-readable prose values such as description, title, or summary into '" + targetLanguage + "'. Double-quote any translated YAML value that contains colons or special characters so it remains valid YAML.",
    "- Return ONLY the translated document content directly. NEVER wrap the entire response in outer ```markdown ... ``` code fences.",
  ].join("\n");
}

function buildTagSuggestionSystemPrompt(): string {
  return [
    "You categorize Installed Groups of AI coding agent skills with 1-3 concise tags.",
    "Rules:",
    "1. Strongly prefer reusing exact tag titles from the provided Existing Tag Library whenever they fit.",
    "2. Only propose a new concise tag (1-3 words) when no existing tag fits.",
    "3. NEVER suggest or repeat any tag listed under Already Applied Tags on This Group.",
    "4. Return ONLY a valid JSON array of 1 to 3 tag title strings, e.g. [\"Coding\", \"Git\"]. No explanation, no prose.",
  ].join("\n");
}

function cleanDraftedNoteOutput(raw: string): string {
  let cleaned = raw.trim();
  // Strip wrapping code fences if the model added them.
  const fenceMatch = cleaned.match(/^```(?:\w+)?\n([\s\S]*?)\n```$/);
  if (fenceMatch) {
    cleaned = fenceMatch[1]!.trim();
  }
  // Strip wrapping quotes if entire note is quoted.
  if (
    cleaned.length >= 2
    && ((cleaned.startsWith("\"") && cleaned.endsWith("\""))
      || (cleaned.startsWith("'") && cleaned.endsWith("'")))
  ) {
    cleaned = cleaned.slice(1, -1).trim();
  }
  return cleaned;
}

function stripOuterMarkdownFence(output: string, originalChunk: string): string {
  const trimmed = output.trim();
  // Only strip outer ```markdown / ```md fence when the original chunk did NOT start with one.
  if (!originalChunk.trimStart().startsWith("```")) {
    const match = trimmed.match(/^```(?:markdown|md|text)?\r?\n([\s\S]*?)\r?\n```$/i);
    if (match) {
      return match[1]!;
    }
  }
  return trimmed;
}

function parseSuggestedTagTitles(raw: string): string[] {
  let text = raw.trim();
  const fenceMatch = text.match(/```(?:json)?\s*([\s\S]*?)\s*```/i);
  if (fenceMatch) {
    text = fenceMatch[1]!.trim();
  }

  const tryParse = (candidate: string): string[] | undefined => {
    try {
      const parsed = JSON.parse(candidate) as unknown;
      if (Array.isArray(parsed)) {
        return parsed
          .map((item) => {
            if (typeof item === "string") return item.trim();
            if (typeof item === "object" && item !== null && "title" in item && typeof (item as { title?: unknown }).title === "string") {
              return (item as { title: string }).title.trim();
            }
            return "";
          })
          .filter((item) => item.length > 0);
      }
      if (typeof parsed === "object" && parsed !== null && "tags" in parsed && Array.isArray((parsed as { tags?: unknown }).tags)) {
        return ((parsed as { tags: unknown[] }).tags)
          .map((item) => (typeof item === "string" ? item.trim() : ""))
          .filter((item) => item.length > 0);
      }
    } catch {
      return undefined;
    }
    return undefined;
  };

  const direct = tryParse(text);
  if (direct) return direct;

  const bracketMatch = text.match(/\[[\s\S]*\]/);
  if (bracketMatch) {
    const extracted = tryParse(bracketMatch[0]);
    if (extracted) return extracted;
  }

  return text
    .split(/[\n,]/)
    .map((line) => line.replace(/^[-*\d.)\s"]+/, "").replace(/["\s]+$/, "").trim())
    .filter((line) => line.length > 0 && line.length <= 40);
}

async function readGroupReadme(checkoutPath?: string): Promise<string | undefined> {
  if (!checkoutPath) return undefined;
  for (const filename of ["README.md", "readme.md", "Readme.md", "README.MD"]) {
    const candidate = path.join(checkoutPath, filename);
    try {
      const content = await fs.readFile(candidate, "utf8");
      if (content.trim().length > 0) {
        return content;
      }
    } catch {
      // continue checking case variants
    }
  }
  return undefined;
}

function sleepAbortable(ms: number, signal?: AbortSignal): Promise<void> {
  if (signal?.aborted) {
    return Promise.reject(new AiServiceError("AI_ABORTED", "Document translation was cancelled."));
  }
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(timer);
      reject(new AiServiceError("AI_ABORTED", "Document translation was cancelled."));
    };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

function mapClientError(error: unknown): AiServiceError {
  if (error instanceof AiServiceError) {
    return error;
  }
  if (error instanceof OpenAiClientError) {
    if (error.code === "AI_ABORTED") {
      return new AiServiceError("AI_ABORTED", error.message);
    }
    return new AiServiceError("AI_REQUEST_FAILED", error.message);
  }
  return new AiServiceError(
    "AI_REQUEST_FAILED",
    error instanceof Error ? error.message : String(error),
  );
}
