import fs from "node:fs/promises";
import http from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { splitMarkdownIntoChunks, TAG_ACCENT_PALETTE } from "@skill-flow/core-engine/services/ai-service";
import { AI_PROVIDER_PRESETS, formatAiModelRef } from "@skill-flow/domain/ai";
import { AiConfigStore, AiConfigStoreError } from "@skill-flow/storage/ai-config-store";
import { buildSkillPrivateNoteKey, buildSourcePrivateNoteKey } from "@skill-flow/storage/desktop-workspace-store";
import { parsePortableBundle } from "@skill-flow/storage/portable-bundle-files";
import { SecretStore, SecretStoreError } from "@skill-flow/storage/secret-store";
import { SkillFlowApp } from "../runtime.js";
import { createRepo, useSkillFlowSandbox } from "./test-helpers.js";

type CapturedRequest = {
  method: string;
  url: string;
  authorization?: string;
  body?: Record<string, any>;
};

type StubServerHandle = {
  baseUrl: string;
  requests: CapturedRequest[];
  setHandler: (
    handler: (req: CapturedRequest, res: http.ServerResponse) => void | Promise<void>,
  ) => void;
  close: () => Promise<void>;
};

async function startOpenAiStubServer(): Promise<StubServerHandle> {
  const requests: CapturedRequest[] = [];
  let customHandler:
    | ((req: CapturedRequest, res: http.ServerResponse) => void | Promise<void>)
    | undefined;

  const server = http.createServer(async (req, res) => {
    const chunks: Buffer[] = [];
    for await (const chunk of req) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    }
    const rawBody = Buffer.concat(chunks).toString("utf8");
    const parsedBody = rawBody.trim() ? (JSON.parse(rawBody) as Record<string, any>) : undefined;
    const captured: CapturedRequest = {
      method: req.method ?? "GET",
      url: req.url ?? "/",
      ...(typeof req.headers.authorization === "string"
        ? { authorization: req.headers.authorization }
        : {}),
      ...(parsedBody !== undefined ? { body: parsedBody } : {}),
    };
    requests.push(captured);

    if (customHandler) {
      await customHandler(captured, res);
      return;
    }

    if (captured.method === "GET" && captured.url === "/v1/models") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          object: "list",
          data: [
            { id: "gpt-4o-mini", object: "model" },
            { id: "gpt-4.1", object: "model" },
          ],
        }),
      );
      return;
    }

    if (captured.method === "POST" && captured.url === "/v1/chat/completions") {
      const model = String(captured.body?.model ?? "gpt-4o-mini");
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          id: "chatcmpl-stub",
          object: "chat.completion",
          model,
          choices: [
            {
              index: 0,
              message: { role: "assistant", content: "Stub completion response." },
              finish_reason: "stop",
            },
          ],
        }),
      );
      return;
    }

    res.writeHead(404, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ error: { message: `Unhandled stub route: ${captured.url}` } }));
  });

  await new Promise<void>((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve());
  });
  const address = server.address() as AddressInfo;
  return {
    baseUrl: `http://127.0.0.1:${address.port}/v1`,
    requests,
    setHandler(handler) {
      customHandler = handler;
    },
    close: () =>
      new Promise<void>((resolve, reject) => {
        server.close((error) => (error ? reject(error) : resolve()));
      }),
  };
}

describe.sequential("AI runtime, secret storage, workflows, and portable sync", () => {
  const sandbox = useSkillFlowSandbox();
  let stub: StubServerHandle;

  beforeEach(async () => {
    stub = await startOpenAiStubServer();
  });

  afterEach(async () => {
    await stub.close();
  });

  test("ships 34 OpenAI-compatible presets, persists ai.json & 0o600 secrets.json without key leaks", async () => {
    const app = new SkillFlowApp();

    const initial = await app.getAiSnapshot();
    expect(initial.ok).toBe(true);
    if (!initial.ok) return;
    expect(initial.data.presets.length).toBe(34);
    expect(AI_PROVIDER_PRESETS.map((p) => p.id)).toEqual(
      expect.arrayContaining([
        "openai",
        "google",
        "deepseek",
        "xai",
        "moonshot",
        "kimi-code",
        "zhipu",
        "zai",
        "minimax",
        "stepfun",
        "xiaomi",
        "longcat",
        "baidu-qianfan",
        "tencent-cloud",
        "huaweicloud",
        "volcengine",
        "qwen",
        "bailian-token-plan",
        "mistral",
        "groq",
        "ollama-cloud",
        "openrouter",
        "siliconflow",
        "modelscope",
        "together",
        "fireworks",
        "nvidia",
        "aihubmix",
        "302ai",
        "cherryin",
        "ollama",
        "lmstudio",
        "omlx",
        "magpie",
      ]),
    );
    const magpiePreset = initial.data.presets.find((p) => p.id === "magpie");
    expect(magpiePreset?.endpoint).toBe("http://127.0.0.1:3425/v1");
    expect(magpiePreset?.noKey).toBe(true);

    // Add remote preset + switch region + store API key
    const added = await app.upsertAiProvider({ presetId: "moonshot" });
    expect(added.ok).toBe(true);
    if (!added.ok) return;
    expect(added.data.provider.id).toBe("moonshot");
    expect(added.data.provider.status).toBe("needs-config");
    expect(added.data.provider.endpoint).toBe("https://api.moonshot.cn/v1");

    const switched = await app.setAiProviderRegion("moonshot", "global");
    expect(switched.ok).toBe(true);
    if (!switched.ok) return;
    expect(switched.data.provider.regionId).toBe("global");
    expect(switched.data.provider.endpoint).toBe("https://api.moonshot.ai/v1");

    const rawSecret = "sk-secret-moonshot-9876543210";
    const keyed = await app.setAiApiKey("moonshot", rawSecret);
    expect(keyed.ok).toBe(true);
    if (!keyed.ok) return;
    expect(keyed.data.apiKeyConfigured).toBe(true);
    expect(keyed.data.apiKeyHint).toBe("sk-se…3210");

    // Verify 0o600 permissions on secrets.json and zero raw secret in ai.json or snapshot
    const secretsStat = await fs.stat(app.secretStore.filePath);
    expect(secretsStat.mode & 0o777).toBe(0o600);
    const aiJsonRaw = await fs.readFile(app.aiConfigStore.filePath, "utf8");
    expect(aiJsonRaw).not.toContain(rawSecret);

    const snapshotAfterKey = await app.getAiSnapshot();
    expect(snapshotAfterKey.ok).toBe(true);
    if (!snapshotAfterKey.ok) return;
    expect(JSON.stringify(snapshotAfterKey.data)).not.toContain(rawSecret);
    expect(snapshotAfterKey.data.providers[0]?.status).toBe("available");
    expect(snapshotAfterKey.data.providers[0]?.apiKeyHint).toBe("sk-se…3210");

    // Explicit reveal returns raw key; clear removes it and reverts status to needs-config
    const revealed = await app.revealAiApiKey("moonshot");
    expect(revealed.ok).toBe(true);
    if (!revealed.ok) return;
    expect(revealed.data.apiKey).toBe(rawSecret);

    const cleared = await app.clearAiApiKey("moonshot");
    expect(cleared.ok).toBe(true);
    if (!cleared.ok) return;
    expect(cleared.data.apiKeyConfigured).toBe(false);
    expect(cleared.data.snapshot.providers[0]?.status).toBe("needs-config");

    // Local service preset works keyless
    const localAdded = await app.upsertAiProvider({ presetId: "magpie" });
    expect(localAdded.ok).toBe(true);
    if (!localAdded.ok) return;
    expect(localAdded.data.provider.status).toBe("available");
    expect(localAdded.data.provider.noKey).toBe(true);

    // Delete provider cleans up ai.json and secrets.json
    await app.setAiApiKey("moonshot", rawSecret);
    const deleted = await app.deleteAiProvider("moonshot");
    expect(deleted.ok).toBe(true);
    expect(await app.secretStore.hasSecret("moonshot")).toBe(false);
  });

  test("fetches models, auto-assigns global default, manages custom models, and runs diagnostics", async () => {
    const app = new SkillFlowApp();
    const secret = "sk-live-test-1234567890";

    const created = await app.upsertAiProvider({
      name: "Stub Remote",
      kind: "remote-api",
      endpoint: stub.baseUrl,
      apiKey: secret,
    });
    expect(created.ok).toBe(true);
    if (!created.ok) return;
    const providerId = created.data.provider.id;

    // Fetch models from stub server
    const fetched = await app.fetchAiProviderModels(providerId);
    expect(fetched.ok).toBe(true);
    if (!fetched.ok) return;
    expect(fetched.data.models).toEqual(["gpt-4o-mini", "gpt-4.1"]);
    expect(stub.requests[0]?.authorization).toBe(`Bearer ${secret}`);

    // Enabling first model auto-sets global defaultModelId
    const toggled = await app.toggleAiProviderModel(providerId, "gpt-4o-mini", true);
    expect(toggled.ok).toBe(true);
    if (!toggled.ok) return;
    expect(toggled.data.snapshot.settings.featureBindings.defaultModelId).toBe(
      formatAiModelRef(providerId, "gpt-4o-mini"),
    );
    expect(toggled.data.snapshot.hasWorkingProvider).toBe(true);

    // Comma/newline separated custom model add
    const custom = await app.addAiCustomModels(providerId, "custom-fast, custom-pro\ncustom-fast");
    expect(custom.ok).toBe(true);
    if (!custom.ok) return;
    expect(custom.data.addedModels).toEqual(["custom-fast", "custom-pro"]);
    expect(custom.data.provider.catalog.enabledModels).toEqual([
      "gpt-4o-mini",
      "custom-fast",
      "custom-pro",
    ]);

    // Connection test and model probe
    const conn = await app.testAiProviderConnection(providerId);
    expect(conn.ok).toBe(true);
    if (!conn.ok) return;
    expect(conn.data.ok).toBe(true);
    expect(conn.data.status).toBe("connected");
    expect(conn.data.latencyMs).toBeGreaterThanOrEqual(0);

    const probe = await app.testAiProviderModel(providerId, "custom-pro");
    expect(probe.ok).toBe(true);
    if (!probe.ok) return;
    expect(probe.data.ok).toBe(true);
    expect(probe.data.modelId).toBe("custom-pro");

    // 401 auth error must NOT leak raw secret in error message
    stub.setHandler((req, res) => {
      res.writeHead(401, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: { message: `Invalid key ${secret}` } }));
    });
    const failedConn = await app.testAiProviderConnection(providerId);
    expect(failedConn.ok).toBe(true);
    if (!failedConn.ok) return;
    expect(failedConn.data.ok).toBe(false);
    expect(failedConn.data.status).toBe("error");
    expect(failedConn.data.message).not.toContain(secret);
    expect(failedConn.data.message).toContain("[REDACTED]");

    // Select all & clear all
    const all = await app.selectAllAiModels(providerId);
    expect(all.ok).toBe(true);
    if (!all.ok) return;
    expect(all.data.provider.catalog.enabledModels).toContain("gpt-4.1");

    const cleared = await app.clearAllAiModels(providerId);
    expect(cleared.ok).toBe(true);
    if (!cleared.ok) return;
    expect(cleared.data.provider.catalog.enabledModels).toEqual([]);
  });

  test("extracts frontmatter author and drafts Private Notes with full untruncated SKILL.md & user-note protection", async () => {
    const endSentinel = "END_OF_SKILL_SENTINEL_9942";
    const fillerBody = Array.from(
      { length: 220 },
      (_, idx) => `Section ${idx + 1}: Detailed workflow instruction for step ${idx + 1} with realistic prose.`,
    ).join("\n");
    const longSkillContent = [
      "---",
      "name: deep-audit",
      "description: Performs deep repository audits.",
      "author: Ada Lovelace",
      "---",
      "",
      "# Deep Audit Skill",
      "",
      fillerBody,
      "",
      `Final Critical Caveat: Always verify ${endSentinel} before finalizing.`,
      "",
    ].join("\n");
    expect(longSkillContent.length).toBeGreaterThan(15_000);

    const secondSkillContent = [
      "---",
      "name: quick-lint",
      "description: Fast syntax check.",
      "author: Grace Hopper",
      "---",
      "",
      "# Quick Lint",
      "Run this before commits.",
    ].join("\n");

    const repo = await createRepo(sandbox.sandboxRoot, {
      "README.md": "# Engineering Skills Pack\nCurated skills for code auditing and linting.",
      "skills/deep-audit/SKILL.md": longSkillContent,
      "skills/quick-lint/SKILL.md": secondSkillContent,
    });

    const app = new SkillFlowApp();
    const added = await app.addSource(repo, { project: false, sourceIdOverride: "eng-pack" });
    expect(added.ok).toBe(true);

    // Frontmatter author surfaced on list and inspect
    const listed = await app.listWorkflows();
    expect(listed.ok).toBe(true);
    if (!listed.ok) return;
    const summary = listed.data.summaries.find((s) => s.source.id === "eng-pack");
    expect(summary?.leafs.find((l) => l.linkName === "deep-audit")?.author).toBe("Ada Lovelace");
    expect(summary?.leafs.find((l) => l.linkName === "quick-lint")?.author).toBe("Grace Hopper");

    const inspected = await app.inspectSource("eng-pack");
    expect(inspected.ok).toBe(true);
    if (!inspected.ok) return;
    const deepLeaf = inspected.data.leafs.find((l) => l.linkName === "deep-audit")!;
    const quickLeaf = inspected.data.leafs.find((l) => l.linkName === "quick-lint")!;
    expect(deepLeaf.author).toBe("Ada Lovelace");

    // Configure local stub provider
    await app.upsertAiProvider({
      id: "stub-local",
      name: "Stub Local",
      kind: "local-service",
      endpoint: stub.baseUrl,
      noKey: true,
      enabledModels: ["local-chat"],
    });
    await app.updateAiSettings({ targetLanguage: "zh-Hans" });

    stub.setHandler((req, res) => {
      const userPrompt = String(req.body?.messages?.[1]?.content ?? "");
      const content = userPrompt.includes(endSentinel)
        ? "用于执行深度代码库审计，并在最终提交前核查关键风险项。"
        : userPrompt.includes("Group README")
          ? "提供代码审计与快速语法检查能力的工程技能集合，适用于研发日常质检。"
          : "用于提交前的快速语法检查。";
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          id: "cmpl-note",
          model: req.body?.model,
          choices: [{ index: 0, message: { role: "assistant", content } }],
        }),
      );
    });

    // 1. Draft Skill Private Note — MUST pass full untruncated SKILL.md including end sentinel
    const draftedSkill = await app.draftSkillNote({
      sourceId: "eng-pack",
      leafId: deepLeaf.id,
    });
    expect(draftedSkill.ok).toBe(true);
    if (!draftedSkill.ok) return;
    expect(draftedSkill.data.status).toBe("saved");
    if (draftedSkill.data.status !== "saved") return;
    expect(draftedSkill.data.source).toBe("ai");
    expect(draftedSkill.data.text).toContain("深度代码库审计");

    const skillReq = stub.requests.at(-1)!;
    const sentUserMessage = String(skillReq.body?.messages?.[1]?.content ?? "");
    expect(sentUserMessage).toContain(endSentinel);
    expect(sentUserMessage).toContain(longSkillContent);

    // 2. Calling again without force returns needs-confirmation without extra HTTP call
    const reqCountBefore = stub.requests.length;
    const conflictAi = await app.draftSkillNote({ sourceId: "eng-pack", leafId: deepLeaf.id });
    expect(conflictAi.ok).toBe(true);
    if (!conflictAi.ok) return;
    expect(conflictAi.data).toMatchObject({
      status: "needs-confirmation",
      existingSource: "ai",
    });
    expect(stub.requests.length).toBe(reqCountBefore);

    // 3. Manual user edit sets source: "user"; non-forced draft refuses overwrite; forced overwrites
    const groupNoteRes = await app.setSourcePrivateNote({
      sourceId: "eng-pack",
      text: "My hand-written group note.",
    });
    expect(groupNoteRes.ok).toBe(true);

    const groupConflict = await app.draftGroupNote({ sourceId: "eng-pack" });
    expect(groupConflict.ok).toBe(true);
    if (!groupConflict.ok) return;
    expect(groupConflict.data).toMatchObject({
      status: "needs-confirmation",
      existingSource: "user",
      existingText: "My hand-written group note.",
    });

    // 4. fillMissingGroupNotes skips existing Group note and deep-audit note, only fills quick-lint
    const filled = await app.fillMissingGroupNotes({ sourceId: "eng-pack" });
    expect(filled.ok).toBe(true);
    if (!filled.ok) return;
    expect(filled.data.groupNote.status).toBe("skipped-existing");
    expect(filled.data.savedCount).toBe(1);
    expect(filled.data.skippedCount).toBe(2);
    expect(filled.data.failedCount).toBe(0);
    expect(filled.data.skillNotes.find((n) => n.leafId === deepLeaf.id)?.status).toBe("skipped-existing");
    expect(filled.data.skillNotes.find((n) => n.leafId === quickLeaf.id)?.status).toBe("saved");

    // 5. Force overwrite on group note succeeds and marks source: "ai"
    const forcedGroup = await app.draftGroupNote({ sourceId: "eng-pack", force: true });
    expect(forcedGroup.ok).toBe(true);
    if (!forcedGroup.ok) return;
    expect(forcedGroup.data.status).toBe("saved");
    const persistedGroupNote = await app.getSourcePrivateNote("eng-pack");
    expect(persistedGroupNote.ok).toBe(true);
    if (!persistedGroupNote.ok) return;
    expect(persistedGroupNote.data.text).toContain("工程技能集合");

    // Verify desktop.json stores source provenance on both notes
    const desktopRaw = JSON.parse(
      await fs.readFile(path.join(sandbox.stateRoot, "desktop.json"), "utf8"),
    ) as { privateNotesByKey: Record<string, { text: string; source?: string }> };
    expect(desktopRaw.privateNotesByKey[buildSourcePrivateNoteKey("eng-pack")]?.source).toBe("ai");
    expect(desktopRaw.privateNotesByKey[buildSkillPrivateNoteKey("eng-pack", quickLeaf.id)]?.source).toBe("ai");
  });

  test("translates long Markdown in fenced-safe chunks, caches by content hash, invalidates on edit, and supports cancellation", async () => {
    const app = new SkillFlowApp();
    await app.upsertAiProvider({
      id: "translator-local",
      name: "Local Translator",
      kind: "local-service",
      endpoint: stub.baseUrl,
      noKey: true,
      enabledModels: ["translate-model"],
    });

    const codeBlockLines = Array.from(
      { length: 40 },
      (_, idx) => `echo "running step ${idx} --flag=keep-me"`,
    ).join("\n");
    const longMarkdown = [
      "# Skill Documentation",
      "",
      "## Overview",
      "",
      "A".repeat(4_500),
      "",
      "```bash",
      codeBlockLines,
      "```",
      "",
      "## Advanced Usage",
      "",
      "B".repeat(4_500),
    ].join("\n");
    expect(longMarkdown.length).toBeGreaterThan(9_500);

    // Verify chunker splits into multiple chunks without splitting inside fenced code blocks
    const chunks = splitMarkdownIntoChunks(longMarkdown);
    expect(chunks.length).toBeGreaterThanOrEqual(2);
    for (const chunk of chunks) {
      const fenceCount = (chunk.match(/^```/gm) ?? []).length;
      expect(fenceCount % 2).toBe(0);
    }

    let callIndex = 0;
    stub.setHandler((req, res) => {
      callIndex += 1;
      const systemPrompt = String(req.body?.messages?.[0]?.content ?? "");
      expect(systemPrompt).toContain("baoyu-translate");
      expect(systemPrompt).toContain("mkdocs-translations");
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          id: `tr-${callIndex}`,
          model: req.body?.model,
          choices: [{ index: 0, message: { role: "assistant", content: `[ZH Part ${callIndex}]` } }],
        }),
      );
    });

    const first = await app.translateDocument({
      sourceId: "demo-source",
      relativePath: "SKILL.md",
      content: longMarkdown,
      targetLanguage: "zh-Hans",
    });
    expect(first.ok).toBe(true);
    if (!first.ok) return;
    expect(first.data.fromCache).toBe(false);
    expect(first.data.translatedContent).toContain("[ZH Part 1]");
    expect(first.data.translatedContent).toContain("[ZH Part 2]");
    const callsAfterFirst = stub.requests.length;
    expect(callsAfterFirst).toBe(chunks.length);

    // Second identical call hits content-hash cache with ZERO HTTP requests
    const cached = await app.translateDocument({
      sourceId: "demo-source",
      relativePath: "SKILL.md",
      content: longMarkdown,
      targetLanguage: "zh-Hans",
    });
    expect(cached.ok).toBe(true);
    if (!cached.ok) return;
    expect(cached.data.fromCache).toBe(true);
    expect(cached.data.translatedContent).toBe(first.data.translatedContent);
    expect(stub.requests.length).toBe(callsAfterFirst);

    // Editing content invalidates cache automatically
    const edited = await app.translateDocument({
      sourceId: "demo-source",
      relativePath: "SKILL.md",
      content: `${longMarkdown}\n\n## Changelog\nAdded new feature.`,
      targetLanguage: "zh-Hans",
    });
    expect(edited.ok).toBe(true);
    if (!edited.ok) return;
    expect(edited.data.fromCache).toBe(false);
    expect(edited.data.contentHash).not.toBe(first.data.contentHash);

    // forceRetranslate bypasses cache
    const callsBeforeForce = stub.requests.length;
    const forced = await app.translateDocument({
      sourceId: "demo-source",
      relativePath: "SKILL.md",
      content: longMarkdown,
      targetLanguage: "zh-Hans",
      forceRetranslate: true,
    });
    expect(forced.ok).toBe(true);
    if (!forced.ok) return;
    expect(forced.data.fromCache).toBe(false);
    expect(stub.requests.length).toBeGreaterThan(callsBeforeForce);

    // Cancellation via AbortSignal aborts cleanly
    const abortController = new AbortController();
    abortController.abort();
    const cancelled = await app.translateDocument({
      sourceId: "demo-source",
      content: "Uncached short document.",
      targetLanguage: "ja",
      signal: abortController.signal,
    });
    expect(cancelled.ok).toBe(false);
    if (!cancelled.ok) {
      expect(cancelled.errors[0]?.code).toBe("AI_ABORTED");
    }
  });

  test("suggests Group tags prioritizing existing tags without persisting them", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "README.md": "# Git Release Automation\nAutomates changelog and release tagging.",
      "skills/release/SKILL.md": [
        "---",
        "name: release",
        "description: Automate semantic release workflows.",
        "---",
        "# Release",
      ].join("\n"),
    });

    const app = new SkillFlowApp();
    await app.addSource(repo, { project: false, sourceIdOverride: "release-tools" });

    // Seed existing tags in desktop.json
    const desktopStore = new (await import("@skill-flow/storage/desktop-workspace-store")).DesktopWorkspaceStore(
      sandbox.stateRoot,
    );
    await desktopStore.update((current) => ({
      ...current,
      groupTags: {
        ...current.groupTags,
        tagsByGroupKey: {
          "source:other-a": [{ title: "Release", accentRawValue: "purple", tagId: "release-tag-id" }],
          "source:other-b": [
            { title: "Release", accentRawValue: "purple", tagId: "release-tag-id" },
            { title: "Git", accentRawValue: "green", tagId: "git-tag-id" },
          ],
        },
      },
    }));

    await app.upsertAiProvider({
      id: "tagger",
      name: "Local Tagger",
      kind: "local-service",
      endpoint: stub.baseUrl,
      noKey: true,
      enabledModels: ["tag-model"],
    });

    stub.setHandler((req, res) => {
      const userPrompt = String(req.body?.messages?.[1]?.content ?? "");
      expect(userPrompt).toContain("\"Release\" (used 2x)");
      expect(userPrompt).toContain("\"Git\" (used 1x)");
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          id: "tag-1",
          model: "tag-model",
          choices: [
            {
              index: 0,
              message: {
                role: "assistant",
                content: "```json\n[\"release\", \"Changelog\", \"Release\"]\n```",
              },
            },
          ],
        }),
      );
    });

    const suggested = await app.suggestGroupTags({ sourceId: "release-tools" });
    expect(suggested.ok).toBe(true);
    if (!suggested.ok) return;
    expect(suggested.data.suggestions).toHaveLength(2);
    expect(suggested.data.suggestions[0]).toEqual({
      title: "Release",
      isExisting: true,
      accentRawValue: "purple",
      tagId: "release-tag-id",
    });
    expect(suggested.data.suggestions[1]?.title).toBe("Changelog");
    expect(suggested.data.suggestions[1]?.isExisting).toBe(false);
    expect(TAG_ACCENT_PALETTE).toContain(suggested.data.suggestions[1]?.accentRawValue);

    // Must NOT persist anything to desktop.json
    const afterDesktop = await desktopStore.readReadonly();
    expect(afterDesktop?.groupTags.tagsByGroupKey["source:release-tools"]).toBeUndefined();
  });

  test("syncs non-secret AI config & homeGroupingMode via portable bundle while rejecting secrets fail-closed", async () => {
    const appA = new SkillFlowApp();
    const rawApiKey = "sk-never-leave-this-mac-99999";

    await appA.upsertAiProvider({
      presetId: "openai",
      apiKey: rawApiKey,
      enabledModels: ["gpt-4o-mini", "gpt-4.1"],
    });
    await appA.upsertAiProvider({
      presetId: "magpie",
      enabledModels: ["local-qwen"],
    });
    await appA.updateAiSettings({
      defaultModelId: "openai::gpt-4o-mini",
      translationModelId: "openai::gpt-4.1",
      targetLanguage: "zh-Hans",
      autoDraftNotesOnImport: true,
      enableTagSuggestions: true,
    });

    const desktopA = new (await import("@skill-flow/storage/desktop-workspace-store")).DesktopWorkspaceStore(
      sandbox.stateRoot,
    );
    await desktopA.updateViewPreferences({
      homeGroupingMode: "author",
      collapsedAuthorKeys: ["@ada"],
    });

    const exported = await appA.exportPortableSyncBundle();
    const prefsText = exported.files["preferences.json"]!;
    expect(prefsText).not.toContain(rawApiKey);
    expect(prefsText).not.toContain("apiKey");

    const parsedPrefs = JSON.parse(prefsText) as Record<string, any>;
    expect(parsedPrefs.homeGroupingMode).toBe("author");
    expect(parsedPrefs.aiConfig.targetLanguage).toBe("zh-Hans");
    expect(parsedPrefs.aiConfig.autoDraftNotesOnImport).toBe(true);
    expect(parsedPrefs.aiConfig.enableTagSuggestions).toBe(true);
    expect(parsedPrefs.aiConfig.providers).toHaveLength(2);

    // Fail-closed rejection if any secret field is injected into bundle
    for (const secretField of ["apiKey", "secret", "secrets", "token"]) {
      const poisonedProvider = {
        ...parsedPrefs,
        aiConfig: {
          ...parsedPrefs.aiConfig,
          providers: [
            { ...parsedPrefs.aiConfig.providers[0], [secretField]: "leaked" },
            parsedPrefs.aiConfig.providers[1],
          ],
        },
      };
      expect(() =>
        parsePortableBundle({
          ...exported.files,
          "preferences.json": JSON.stringify(poisonedProvider),
        }),
      ).toThrow();
    }

    // Reconcile on Mac B (separate clean state root with NO secrets.json)
    const macBRoot = await fs.mkdtemp(path.join(sandbox.sandboxRoot, "mac-b-state-"));
    const previousStateRoot = process.env.SKILL_FLOW_STATE_ROOT;
    process.env.SKILL_FLOW_STATE_ROOT = macBRoot;
    try {
      const appB = new SkillFlowApp();
      const reconciled = await appB.reconcilePortableSyncBundle(exported.files, { dryRun: false });
      expect(reconciled.changed).toBe(true);

      const snapshotB = await appB.getAiSnapshot();
      expect(snapshotB.ok).toBe(true);
      if (!snapshotB.ok) return;
      const openAiB = snapshotB.data.providers.find((p) => p.id === "openai");
      const magpieB = snapshotB.data.providers.find((p) => p.id === "magpie");
      expect(openAiB?.endpoint).toBe("https://api.openai.com/v1");
      expect(openAiB?.catalog.enabledModels).toEqual(["gpt-4o-mini", "gpt-4.1"]);
      expect(openAiB?.apiKeyConfigured).toBe(false);
      expect(openAiB?.status).toBe("needs-config");
      expect(magpieB?.status).toBe("available");
      expect(snapshotB.data.settings).toEqual({
        featureBindings: {
          defaultModelId: "openai::gpt-4o-mini",
          translationModelId: "openai::gpt-4.1",
        },
        targetLanguage: "zh-Hans",
        autoDraftNotesOnImport: true,
        enableTagSuggestions: true,
      });
      await expect(fs.stat(appB.secretStore.filePath)).rejects.toMatchObject({ code: "ENOENT" });

      const desktopB = new (await import("@skill-flow/storage/desktop-workspace-store")).DesktopWorkspaceStore(
        macBRoot,
      );
      const workspaceB = await desktopB.readReadonly();
      expect(workspaceB?.viewPreferences?.homeGroupingMode).toBe("author");
      // Machine-local collapsedAuthorKeys is NOT synced across Macs
      expect(workspaceB?.viewPreferences?.collapsedAuthorKeys).toBeUndefined();
    } finally {
      process.env.SKILL_FLOW_STATE_ROOT = previousStateRoot;
    }
  });

  test("rejects unsafe/credential-bearing provider endpoints in upsertProvider, AiConfigStore, and portable sync", async () => {
    const app = new SkillFlowApp();
    const unsafeEndpoints = [
      "https://user:secret@api.example.com/v1",
      "https://api.example.com/v1?api_key=sk-123",
      "https://api.example.com/v1?API_KEY=sk-123",
      "https://api.example.com/v1?Authorization=Bearer+abc",
      "file:///etc/passwd",
    ];

    // 1. upsertAiProvider rejects unsafe endpoints
    for (const endpoint of unsafeEndpoints) {
      const res = await app.upsertAiProvider({
        name: "Unsafe Provider",
        kind: "remote-api",
        endpoint,
      });
      expect(res.ok).toBe(false);
      if (!res.ok) {
        expect(res.errors[0]?.code).toBe("AI_INVALID_INPUT");
      }
    }

    // 2. AiConfigStore rejects unsafe endpoints fail-closed
    const store = new AiConfigStore(sandbox.stateRoot);
    for (const endpoint of unsafeEndpoints) {
      await expect(
        store.write({
          schemaVersion: 1,
          providers: [
            {
              id: "bad-ep",
              name: "Bad Endpoint",
              kind: "remote-api",
              endpoint,
              enabled: true,
              createdAt: "2026-01-01T00:00:00.000Z",
              updatedAt: "2026-01-01T00:00:00.000Z",
            },
          ],
          catalogs: {},
          settings: {
            featureBindings: {},
            autoDraftNotesOnImport: false,
            enableTagSuggestions: false,
          },
          updatedAt: "2026-01-01T00:00:00.000Z",
        }),
      ).rejects.toMatchObject({ code: "AI_CONFIG_INVALID" });
    }

    // 3. Portable sync bundle rejects unsafe endpoints fail-closed
    await app.upsertAiProvider({
      presetId: "openai",
      enabledModels: ["gpt-4o-mini"],
    });
    const exported = await app.exportPortableSyncBundle();
    const parsedPrefs = JSON.parse(exported.files["preferences.json"]!) as Record<string, any>;
    for (const endpoint of unsafeEndpoints) {
      const poisoned = {
        ...parsedPrefs,
        aiConfig: {
          ...parsedPrefs.aiConfig,
          providers: [{ ...parsedPrefs.aiConfig.providers[0], endpoint }],
        },
      };
      expect(() =>
        parsePortableBundle({
          ...exported.files,
          "preferences.json": JSON.stringify(poisoned),
        }),
      ).toThrow();
    }
  });

  test("AiConfigStore rejects case-insensitive secret keys and unknown allowlist fields fail-closed", async () => {
    const store = new AiConfigStore(sandbox.stateRoot);
    const baseConfig = {
      schemaVersion: 1 as const,
      providers: [
        {
          id: "openai",
          name: "OpenAI",
          kind: "remote-api" as const,
          endpoint: "https://api.openai.com/v1",
          enabled: true,
          createdAt: "2026-01-01T00:00:00.000Z",
          updatedAt: "2026-01-01T00:00:00.000Z",
        },
      ],
      catalogs: {
        openai: {
          providerId: "openai",
          availableModels: ["gpt-4o-mini"],
          enabledModels: ["gpt-4o-mini"],
          customModels: [],
        },
      },
      settings: {
        featureBindings: {},
        autoDraftNotesOnImport: false,
        enableTagSuggestions: false,
      },
      updatedAt: "2026-01-01T00:00:00.000Z",
    };

    for (const secretKey of ["api_key", "API_KEY", "Authorization", "auth_header", "Bearer"]) {
      const withSecret = {
        ...baseConfig,
        providers: [{ ...baseConfig.providers[0], [secretKey]: "sk-leak" }],
      };
      await expect(store.write(withSecret as any)).rejects.toThrow(AiConfigStoreError);
      await expect(store.write(withSecret as any)).rejects.toMatchObject({
        code: "AI_CONFIG_SECRET_FORBIDDEN",
      });
    }

    const withUnknownKey = {
      ...baseConfig,
      providers: [{ ...baseConfig.providers[0], arbitraryExtraField: "nope" }],
    };
    await expect(store.write(withUnknownKey as any)).rejects.toMatchObject({
      code: "AI_CONFIG_INVALID",
    });
  });

  test("SecretStore fails closed and backs up malformed secrets.json without wiping existing keys", async () => {
    const secretStore = new SecretStore(sandbox.stateRoot);
    await secretStore.setSecret("openai", "sk-existing-key-123456");
    expect(await secretStore.getSecret("openai")).toBe("sk-existing-key-123456");

    // Empty file returns undefined cleanly
    await fs.writeFile(secretStore.filePath, "   \n", { mode: 0o600 });
    expect(await secretStore.getSecret("openai")).toBeUndefined();

    // Malformed JSON fails closed, creates 0o600 .corrupt.<timestamp>.bak backup, and refuses to wipe
    const corruptPayload = "{\"schemaVersion\":1,\"secrets\":{\"openai\":\"sk-precious\"";
    await fs.writeFile(secretStore.filePath, corruptPayload, { mode: 0o600 });

    await expect(secretStore.getSecret("openai")).rejects.toThrow(SecretStoreError);
    await expect(secretStore.setSecret("deepseek", "sk-new-key")).rejects.toMatchObject({
      code: "SECRET_STORE_INVALID",
    });

    const entries = await fs.readdir(sandbox.stateRoot);
    const backupName = entries.find(
      (name) => name.startsWith("secrets.json.corrupt.") && name.endsWith(".bak"),
    );
    expect(backupName).toBeDefined();
    const backupPath = path.join(sandbox.stateRoot, backupName!);
    expect(await fs.readFile(backupPath, "utf8")).toBe(corruptPayload);
    const backupStat = await fs.stat(backupPath);
    expect(backupStat.mode & 0o777).toBe(0o600);
    // Original secrets.json was NOT overwritten with only the new key
    await expect(fs.access(secretStore.filePath)).rejects.toMatchObject({ code: "ENOENT" });
  });

  test("disabling a model clears stale featureBindings and prevents resolveInvocation from calling disabled models", async () => {
    const app = new SkillFlowApp();
    await app.upsertAiProvider({
      id: "local-stub",
      name: "Local Stub",
      kind: "local-service",
      endpoint: stub.baseUrl,
      noKey: true,
      enabledModels: ["model-a", "model-b"],
    });
    await app.updateAiSettings({
      defaultModelId: "local-stub::model-a",
      summaryModelId: "local-stub::model-a",
      translationModelId: "model-a",
      tagsModelId: "local-stub::model-b",
    });

    // Disabling model-a clears defaultModelId, summaryModelId, and bare translationModelId, preserving tagsModelId
    const toggled = await app.toggleAiProviderModel("local-stub", "model-a", false);
    expect(toggled.ok).toBe(true);
    if (!toggled.ok) return;
    expect(toggled.data.snapshot.settings.featureBindings).toEqual({
      tagsModelId: "local-stub::model-b",
    });

    // Even if a stale binding in ai.json points to a disabled model, invocation MUST fail with AI_MODEL_NOT_SELECTED
    await app.updateAiSettings({ translationModelId: "local-stub::model-a" });
    const reqCountBefore = stub.requests.length;
    const blocked = await app.translateDocument({
      sourceId: "demo",
      content: "Hello world",
      targetLanguage: "zh-Hans",
    });
    expect(blocked.ok).toBe(false);
    if (!blocked.ok) {
      expect(blocked.errors[0]?.code).toBe("AI_MODEL_NOT_SELECTED");
    }
    expect(stub.requests.length).toBe(reqCountBefore);

    // Disabling the last remaining model also blocks invocation with AI_MODEL_NOT_SELECTED
    await app.updateAiSettings({ translationModelId: null });
    await app.toggleAiProviderModel("local-stub", "model-b", false);
    const blockedAll = await app.translateDocument({
      sourceId: "demo",
      content: "Hello world",
      targetLanguage: "zh-Hans",
    });
    expect(blockedAll.ok).toBe(false);
    if (!blockedAll.ok) {
      expect(blockedAll.errors[0]?.code).toBe("AI_MODEL_NOT_SELECTED");
    }
    expect(stub.requests.length).toBe(reqCountBefore);
  });

  test("suggestGroupTags excludes tags already applied to the target Installed Group", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "README.md": "# Deployment Tools\nAutomates CI/CD and release pipelines.",
      "skills/deploy/SKILL.md": [
        "---",
        "name: deploy",
        "description: Runs release and deployment checks.",
        "---",
        "# Deploy",
      ].join("\n"),
    });

    const app = new SkillFlowApp();
    await app.addSource(repo, { project: false, sourceIdOverride: "deploy-pack" });

    const desktopStore = new (await import("@skill-flow/storage/desktop-workspace-store")).DesktopWorkspaceStore(
      sandbox.stateRoot,
    );
    await desktopStore.update((current) => ({
      ...current,
      groupTags: {
        ...current.groupTags,
        tagsByGroupKey: {
          "source:deploy-pack": [
            { title: "Release", accentRawValue: "purple", tagId: "release-tag-id" },
          ],
          "source:other-pack": [
            { title: "Release", accentRawValue: "purple", tagId: "release-tag-id" },
            { title: "DevOps", accentRawValue: "blue", tagId: "devops-tag-id" },
          ],
        },
      },
    }));

    await app.upsertAiProvider({
      id: "tagger-local",
      name: "Local Tagger",
      kind: "local-service",
      endpoint: stub.baseUrl,
      noKey: true,
      enabledModels: ["tag-model"],
    });

    stub.setHandler((req, res) => {
      const userPrompt = String(req.body?.messages?.[1]?.content ?? "");
      expect(userPrompt).toContain("Already Applied Tags on This Group");
      expect(userPrompt).toContain("\"Release\"");
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          id: "tag-dedup",
          model: "tag-model",
          choices: [
            {
              index: 0,
              message: {
                role: "assistant",
                // Even if the model repeats "release" with different case/whitespace, it MUST be filtered out
                content: JSON.stringify(["  release ", "DevOps", "CI/CD"]),
              },
            },
          ],
        }),
      );
    });

    const suggested = await app.suggestGroupTags({ sourceId: "deploy-pack" });
    expect(suggested.ok).toBe(true);
    if (!suggested.ok) return;
    expect(suggested.data.suggestions.map((s) => s.title)).toEqual(["DevOps", "CI/CD"]);
    expect(suggested.data.suggestions[0]).toEqual({
      title: "DevOps",
      isExisting: true,
      accentRawValue: "blue",
      tagId: "devops-tag-id",
    });
  });
});
