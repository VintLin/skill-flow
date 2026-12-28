export type OpenAiFetch = typeof globalThis.fetch;

export type OpenAiClientOptions = {
  fetch?: OpenAiFetch;
  defaultTimeoutMs?: number;
};

export type OpenAiRequestOptions = {
  endpoint: string;
  apiKey?: string;
  timeoutMs?: number;
  signal?: AbortSignal;
};

export type OpenAiChatMessage = {
  role: "system" | "user" | "assistant";
  content: string;
};

export type OpenAiChatCompletionOptions = OpenAiRequestOptions & {
  model: string;
  messages: OpenAiChatMessage[];
  temperature?: number;
  maxTokens?: number;
  responseFormat?: { type: "json_object" };
};

export type OpenAiChatCompletionResult = {
  content: string;
  model: string;
  latencyMs: number;
};

export type OpenAiListModelsResult = {
  models: string[];
  latencyMs: number;
};

export type OpenAiConnectionTestResult = {
  ok: boolean;
  latencyMs: number;
  message: string;
  models?: string[];
};

export type OpenAiClientErrorCode =
  | "AI_INVALID_ENDPOINT"
  | "AI_AUTH_ERROR"
  | "AI_HTTP_ERROR"
  | "AI_TIMEOUT"
  | "AI_ABORTED"
  | "AI_NETWORK_ERROR"
  | "AI_INVALID_RESPONSE";

export class OpenAiClientError extends Error {
  constructor(
    readonly code: OpenAiClientErrorCode,
    message: string,
    readonly status?: number,
    readonly endpoint?: string,
  ) {
    super(message);
    this.name = "OpenAiClientError";
  }
}

export function normalizeOpenAiBaseUrl(rawEndpoint: string): string {
  const trimmed = rawEndpoint.trim();
  if (!trimmed) {
    throw new OpenAiClientError("AI_INVALID_ENDPOINT", "Model Provider endpoint cannot be empty.");
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new OpenAiClientError(
      "AI_INVALID_ENDPOINT",
      `Invalid Model Provider endpoint URL '${trimmed}'.`,
    );
  }

  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new OpenAiClientError(
      "AI_INVALID_ENDPOINT",
      `Unsupported protocol '${parsed.protocol}' in endpoint '${trimmed}'.`,
    );
  }

  // Strip any accidental credentials embedded in URL before returning normalized base
  parsed.username = "";
  parsed.password = "";
  parsed.search = "";
  parsed.hash = "";

  let pathname = parsed.pathname.replace(/\/+$/, "");
  pathname = pathname.replace(/\/(?:chat\/completions|models)$/i, "");
  parsed.pathname = pathname || "";
  return parsed.toString().replace(/\/+$/, "");
}

export class OpenAiCompatibleClient {
  private readonly fetchFn: OpenAiFetch;
  private readonly defaultTimeoutMs: number;

  constructor(options: OpenAiClientOptions = {}) {
    this.fetchFn = options.fetch ?? globalThis.fetch.bind(globalThis);
    this.defaultTimeoutMs = options.defaultTimeoutMs ?? 60_000;
  }

  async listModels(options: OpenAiRequestOptions): Promise<OpenAiListModelsResult> {
    const baseUrl = normalizeOpenAiBaseUrl(options.endpoint);
    const url = `${baseUrl}/models`;
    const startedAt = Date.now();
    const { data } = await this.requestJson(url, {
      method: "GET",
      ...(options.apiKey !== undefined ? { apiKey: options.apiKey } : {}),
      timeoutMs: options.timeoutMs ?? 20_000,
      ...(options.signal !== undefined ? { signal: options.signal } : {}),
    });
    const latencyMs = Math.max(0, Date.now() - startedAt);
    const models = extractModelIds(data);
    return { models, latencyMs };
  }

  async chatCompletion(
    options: OpenAiChatCompletionOptions,
  ): Promise<OpenAiChatCompletionResult> {
    const baseUrl = normalizeOpenAiBaseUrl(options.endpoint);
    const url = `${baseUrl}/chat/completions`;
    const startedAt = Date.now();
    const body: Record<string, unknown> = {
      model: options.model,
      messages: options.messages,
      stream: false,
    };
    if (options.temperature !== undefined) {
      body.temperature = options.temperature;
    }
    if (options.maxTokens !== undefined) {
      body.max_tokens = options.maxTokens;
    }
    if (options.responseFormat !== undefined) {
      body.response_format = options.responseFormat;
    }

    const { data } = await this.requestJson(url, {
      method: "POST",
      ...(options.apiKey !== undefined ? { apiKey: options.apiKey } : {}),
      body,
      timeoutMs: options.timeoutMs ?? this.defaultTimeoutMs,
      ...(options.signal !== undefined ? { signal: options.signal } : {}),
    });
    const latencyMs = Math.max(0, Date.now() - startedAt);

    const content = extractChatCompletionContent(data);
    if (content === undefined) {
      throw new OpenAiClientError(
        "AI_INVALID_RESPONSE",
        "Model Provider returned a chat completion response without text content.",
        undefined,
        baseUrl,
      );
    }

    const returnedModel =
      isRecord(data) && typeof data.model === "string" && data.model.trim().length > 0
        ? data.model.trim()
        : options.model;

    return {
      content,
      model: returnedModel,
      latencyMs,
    };
  }

  async testConnection(
    options: OpenAiRequestOptions & { model?: string; noList?: boolean },
  ): Promise<OpenAiConnectionTestResult> {
    const startedAt = Date.now();
    try {
      if (options.model) {
        const result = await this.chatCompletion({
          endpoint: options.endpoint,
          ...(options.apiKey !== undefined ? { apiKey: options.apiKey } : {}),
          model: options.model,
          messages: [{ role: "user", content: "Reply with OK." }],
          maxTokens: 16,
          temperature: 0,
          timeoutMs: options.timeoutMs ?? 20_000,
          ...(options.signal !== undefined ? { signal: options.signal } : {}),
        });
        return {
          ok: true,
          latencyMs: result.latencyMs,
          message: `Model '${options.model}' responded in ${result.latencyMs}ms.`,
        };
      }

      if (!options.noList) {
        const listed = await this.listModels({
          endpoint: options.endpoint,
          ...(options.apiKey !== undefined ? { apiKey: options.apiKey } : {}),
          timeoutMs: options.timeoutMs ?? 15_000,
          ...(options.signal !== undefined ? { signal: options.signal } : {}),
        });
        return {
          ok: true,
          latencyMs: listed.latencyMs,
          message:
            listed.models.length > 0
              ? `Connected (${listed.models.length} models available).`
              : "Connected successfully.",
          models: listed.models,
        };
      }

      return {
        ok: false,
        latencyMs: Math.max(0, Date.now() - startedAt),
        message: "This provider does not support /models listing; specify a model to test.",
      };
    } catch (error) {
      const latencyMs = Math.max(0, Date.now() - startedAt);
      const message =
        error instanceof OpenAiClientError
          ? error.message
          : error instanceof Error
            ? error.message
            : String(error);
      return {
        ok: false,
        latencyMs,
        message: sanitizeErrorMessage(message, options.apiKey),
      };
    }
  }

  private async requestJson(
    url: string,
    options: {
      method: "GET" | "POST";
      apiKey?: string;
      body?: Record<string, unknown>;
      timeoutMs: number;
      signal?: AbortSignal;
    },
  ): Promise<{ status: number; data: unknown }> {
    const headers: Record<string, string> = {
      Accept: "application/json",
    };
    if (options.body !== undefined) {
      headers["Content-Type"] = "application/json";
    }
    const trimmedKey = options.apiKey?.trim();
    if (trimmedKey) {
      headers.Authorization = `Bearer ${trimmedKey}`;
    }

    const controller = new AbortController();
    let timedOut = false;
    const onExternalAbort = () => controller.abort();

    if (options.signal) {
      if (options.signal.aborted) {
        throw new OpenAiClientError("AI_ABORTED", "AI request was cancelled.", undefined, url);
      }
      options.signal.addEventListener("abort", onExternalAbort, { once: true });
    }

    const timer =
      options.timeoutMs > 0
        ? setTimeout(() => {
            timedOut = true;
            controller.abort();
          }, options.timeoutMs)
        : undefined;

    let response: Response;
    let rawText: string;
    try {
      response = await this.fetchFn(url, {
        method: options.method,
        headers,
        ...(options.body !== undefined ? { body: JSON.stringify(options.body) } : {}),
        signal: controller.signal,
      });
      rawText = await response.text();
    } catch (error) {
      if (timedOut) {
        throw new OpenAiClientError(
          "AI_TIMEOUT",
          `Model Provider request timed out after ${options.timeoutMs}ms.`,
          undefined,
          url,
        );
      }
      if (options.signal?.aborted || isAbortError(error)) {
        throw new OpenAiClientError("AI_ABORTED", "AI request was cancelled.", undefined, url);
      }
      const rawMessage = error instanceof Error ? error.message : String(error);
      throw new OpenAiClientError(
        "AI_NETWORK_ERROR",
        `Failed to reach Model Provider: ${sanitizeErrorMessage(rawMessage, trimmedKey)}`,
        undefined,
        url,
      );
    } finally {
      if (timer !== undefined) {
        clearTimeout(timer);
      }
      if (options.signal) {
        options.signal.removeEventListener("abort", onExternalAbort);
      }
    }

    let parsed: unknown;
    if (rawText.trim().length > 0) {
      try {
        parsed = JSON.parse(rawText);
      } catch {
        parsed = undefined;
      }
    }

    if (!response.ok) {
      const apiError = extractApiErrorMessage(parsed) ?? rawText.trim().slice(0, 300);
      const safeDetail = sanitizeErrorMessage(apiError || response.statusText || "Request failed", trimmedKey);
      const code: OpenAiClientErrorCode =
        response.status === 401 || response.status === 403 ? "AI_AUTH_ERROR" : "AI_HTTP_ERROR";
      throw new OpenAiClientError(
        code,
        `Model Provider returned HTTP ${response.status}: ${safeDetail}`,
        response.status,
        url,
      );
    }

    if (parsed === undefined) {
      throw new OpenAiClientError(
        "AI_INVALID_RESPONSE",
        "Model Provider returned non-JSON response body.",
        response.status,
        url,
      );
    }

    return { status: response.status, data: parsed };
  }
}

function extractModelIds(data: unknown): string[] {
  const rawList: unknown[] = Array.isArray(data)
    ? data
    : isRecord(data) && Array.isArray(data.data)
      ? data.data
      : isRecord(data) && Array.isArray(data.models)
        ? data.models
        : [];
  const ids: string[] = [];
  const seen = new Set<string>();
  for (const item of rawList) {
    const id =
      typeof item === "string"
        ? item.trim()
        : isRecord(item) && typeof item.id === "string"
          ? item.id.trim()
          : isRecord(item) && typeof item.name === "string"
            ? item.name.trim()
            : "";
    if (id && !seen.has(id)) {
      seen.add(id);
      ids.push(id);
    }
  }
  return ids;
}

function extractChatCompletionContent(data: unknown): string | undefined {
  if (!isRecord(data) || !Array.isArray(data.choices) || data.choices.length === 0) {
    return undefined;
  }
  const first = data.choices[0];
  if (!isRecord(first)) return undefined;
  const message = first.message;
  if (isRecord(message)) {
    if (typeof message.content === "string") {
      return message.content;
    }
    if (Array.isArray(message.content)) {
      const textParts = message.content
        .map((part) => {
          if (typeof part === "string") return part;
          if (isRecord(part) && typeof part.text === "string") return part.text;
          return "";
        })
        .filter((part) => part.length > 0);
      if (textParts.length > 0) {
        return textParts.join("");
      }
    }
  }
  if (typeof first.text === "string") {
    return first.text;
  }
  return undefined;
}

function extractApiErrorMessage(data: unknown): string | undefined {
  if (!isRecord(data)) return undefined;
  if (isRecord(data.error) && typeof data.error.message === "string") {
    return data.error.message;
  }
  if (typeof data.error === "string") {
    return data.error;
  }
  if (typeof data.message === "string") {
    return data.message;
  }
  return undefined;
}

function sanitizeErrorMessage(message: string, apiKey?: string): string {
  let sanitized = message;
  if (apiKey && apiKey.length >= 6) {
    sanitized = sanitized.split(apiKey).join("[REDACTED]");
  }
  return sanitized.replace(/Bearer\s+\S+/gi, "Bearer [REDACTED]");
}

function isAbortError(error: unknown): boolean {
  return (
    (error instanceof Error && error.name === "AbortError")
    || (isRecord(error) && error.name === "AbortError")
  );
}

function isRecord(value: unknown): value is Record<string, any> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
