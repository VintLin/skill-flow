import http from "node:http";
import type { AddressInfo } from "node:net";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { PROTOCOL_VERSION, type BridgeResponse } from "@skill-flow/shared-types/protocol";
import { SkillFlowApp } from "@skill-flow/query/runtime";
import { runBridgeCommand } from "../bridge-runner.js";
import { createRepo, useSkillFlowSandbox } from "./test-helpers.js";

async function invokeBridge(
  app: SkillFlowApp,
  command: string,
  payload?: Record<string, unknown>,
): Promise<{ code: number; response: BridgeResponse }> {
  let raw = "";
  const code = await runBridgeCommand(
    app,
    {
      json: true,
      request: JSON.stringify({
        protocolVersion: PROTOCOL_VERSION,
        requestId: `req-${command}`,
        command,
        ...(payload !== undefined ? { payload } : {}),
      }),
    },
    {
      stdout: (msg) => {
        raw += msg;
      },
      stderr: () => {},
    },
  );
  return { code, response: JSON.parse(raw) as BridgeResponse };
}

describe.sequential("CLI bridge --json AI commands & author exposure", () => {
  const sandbox = useSkillFlowSandbox();
  let server: http.Server;
  let baseUrl = "";

  beforeEach(async () => {
    server = http.createServer(async (req, res) => {
      const chunks: Buffer[] = [];
      for await (const chunk of req) {
        chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
      }
      const raw = Buffer.concat(chunks).toString("utf8");
      const body = raw.trim() ? (JSON.parse(raw) as Record<string, any>) : undefined;

      if (req.method === "GET" && req.url === "/v1/models") {
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ data: [{ id: "bridge-model-a" }, { id: "bridge-model-b" }] }));
        return;
      }

      if (req.method === "POST" && req.url === "/v1/chat/completions") {
        const system = String(body?.messages?.[0]?.content ?? "");
        const content = system.includes("JSON array")
          ? "[\"Coding\", \"Automation\"]"
          : system.includes("baoyu-translate")
            ? "# 翻译后的文档\n\n这是中文翻译结果。"
            : "Concise AI summary drafted via bridge.";
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(
          JSON.stringify({
            id: "cmpl-bridge",
            model: body?.model ?? "bridge-model-a",
            choices: [{ index: 0, message: { role: "assistant", content } }],
          }),
        );
        return;
      }

      res.writeHead(404);
      res.end();
    });
    await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", () => resolve()));
    baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}/v1`;
  });

  afterEach(async () => {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  });

  test("executes full AI provider lifecycle, workflows, and author exposure over bridge --json", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, {
      "README.md": "# Bridge Demo Skills\nDemo group for CLI bridge testing.",
      "skills/review/SKILL.md": [
        "---",
        "name: review",
        "description: Review pull requests.",
        "author: Linus Torvalds",
        "---",
        "# Review Skill",
        "Use this skill to review code diffs carefully.",
      ].join("\n"),
    });

    const app = new SkillFlowApp();
    await app.addSource(repo, { project: false, sourceIdOverride: "bridge-demo" });

    // list & inspect expose frontmatter author
    const listed = await invokeBridge(app, "list");
    expect(listed.code).toBe(0);
    expect(listed.response.ok).toBe(true);
    const summaries = (listed.response.data as any).summaries as Array<any>;
    const demoSummary = summaries.find((s) => s.source.id === "bridge-demo");
    expect(demoSummary.leafs[0].author).toBe("Linus Torvalds");

    const inspected = await invokeBridge(app, "inspect", { sourceId: "bridge-demo" });
    expect(inspected.code).toBe(0);
    const leafId = (inspected.response.data as any).leafs[0].id as string;
    expect((inspected.response.data as any).leafs[0].author).toBe("Linus Torvalds");

    // 1. ai-get-snapshot
    const snap0 = await invokeBridge(app, "ai-get-snapshot");
    expect(snap0.code).toBe(0);
    expect((snap0.response.data as any).presets.length).toBe(34);
    expect((snap0.response.data as any).hasWorkingProvider).toBe(false);

    // 2. ai-upsert-provider + ai-set-api-key + ai-reveal-api-key
    const upserted = await invokeBridge(app, "ai-upsert-provider", {
      id: "bridge-provider",
      name: "Bridge Provider",
      kind: "remote-api",
      endpoint: baseUrl,
    });
    expect(upserted.code).toBe(0);
    expect((upserted.response.data as any).provider.status).toBe("needs-config");

    const setKey = await invokeBridge(app, "ai-set-api-key", {
      providerId: "bridge-provider",
      apiKey: "sk-bridge-key-0001",
    });
    expect(setKey.code).toBe(0);
    expect((setKey.response.data as any).apiKeyConfigured).toBe(true);
    expect((setKey.response.data as any).apiKeyHint).toBe("sk-br…0001");

    const revealed = await invokeBridge(app, "ai-reveal-api-key", {
      providerId: "bridge-provider",
    });
    expect(revealed.code).toBe(0);
    expect((revealed.response.data as any).apiKey).toBe("sk-bridge-key-0001");

    // 3. ai-fetch-provider-models + ai-toggle-provider-model + ai-add-custom-models + ai-update-settings
    const fetched = await invokeBridge(app, "ai-fetch-provider-models", {
      providerId: "bridge-provider",
    });
    expect(fetched.code).toBe(0);
    expect((fetched.response.data as any).models).toEqual(["bridge-model-a", "bridge-model-b"]);

    const toggledModel = await invokeBridge(app, "ai-toggle-provider-model", {
      providerId: "bridge-provider",
      modelId: "bridge-model-a",
      enabled: true,
    });
    expect(toggledModel.code).toBe(0);
    expect((toggledModel.response.data as any).snapshot.settings.featureBindings.defaultModelId).toBe(
      "bridge-provider::bridge-model-a",
    );

    const addedCustom = await invokeBridge(app, "ai-add-custom-models", {
      providerId: "bridge-provider",
      models: "extra-1, extra-2",
    });
    expect(addedCustom.code).toBe(0);
    expect((addedCustom.response.data as any).addedModels).toEqual(["extra-1", "extra-2"]);

    const updatedSettings = await invokeBridge(app, "ai-update-settings", {
      targetLanguage: "zh-Hans",
      enableTagSuggestions: true,
      autoDraftNotesOnImport: false,
    });
    expect(updatedSettings.code).toBe(0);
    expect((updatedSettings.response.data as any).settings.targetLanguage).toBe("zh-Hans");
    expect((updatedSettings.response.data as any).settings.enableTagSuggestions).toBe(true);

    // 4. Diagnostics
    const testedConn = await invokeBridge(app, "ai-test-provider-connection", {
      providerId: "bridge-provider",
    });
    expect(testedConn.code).toBe(0);
    expect((testedConn.response.data as any).ok).toBe(true);

    const testedModel = await invokeBridge(app, "ai-test-provider-model", {
      providerId: "bridge-provider",
      modelId: "bridge-model-a",
    });
    expect(testedModel.code).toBe(0);
    expect((testedModel.response.data as any).ok).toBe(true);

    // 5. Private Note drafting + batch fill
    const skillNote = await invokeBridge(app, "ai-draft-skill-note", {
      sourceId: "bridge-demo",
      leafId,
    });
    expect(skillNote.code).toBe(0);
    expect((skillNote.response.data as any).status).toBe("saved");
    expect((skillNote.response.data as any).source).toBe("ai");

    const filled = await invokeBridge(app, "ai-fill-missing-group-notes", {
      sourceId: "bridge-demo",
    });
    expect(filled.code).toBe(0);
    expect((filled.response.data as any).groupNote.status).toBe("saved");
    expect((filled.response.data as any).skillNotes[0].status).toBe("skipped-existing");

    // 6. Document Translation (fresh + cache hit)
    const translated = await invokeBridge(app, "ai-translate-document", {
      sourceId: "bridge-demo",
      leafId,
      relativePath: "skills/review/SKILL.md",
      content: "# Review Skill\nUse this skill to review code.",
    });
    expect(translated.code).toBe(0);
    expect((translated.response.data as any).fromCache).toBe(false);
    expect((translated.response.data as any).translatedContent).toContain("中文翻译结果");

    const translatedCached = await invokeBridge(app, "ai-translate-document", {
      sourceId: "bridge-demo",
      leafId,
      relativePath: "skills/review/SKILL.md",
      content: "# Review Skill\nUse this skill to review code.",
    });
    expect(translatedCached.code).toBe(0);
    expect((translatedCached.response.data as any).fromCache).toBe(true);

    // 7. Tag Suggestion
    const tags = await invokeBridge(app, "ai-suggest-group-tags", {
      sourceId: "bridge-demo",
    });
    expect(tags.code).toBe(0);
    expect((tags.response.data as any).suggestions.map((s: any) => s.title)).toEqual([
      "Coding",
      "Automation",
    ]);

    // 8. Toggle, clear key, delete provider
    const toggledProvider = await invokeBridge(app, "ai-toggle-provider", {
      providerId: "bridge-provider",
      enabled: false,
    });
    expect(toggledProvider.code).toBe(0);
    expect((toggledProvider.response.data as any).provider.status).toBe("unavailable");

    const clearedKey = await invokeBridge(app, "ai-clear-api-key", {
      providerId: "bridge-provider",
    });
    expect(clearedKey.code).toBe(0);
    expect((clearedKey.response.data as any).apiKeyConfigured).toBe(false);

    const deleted = await invokeBridge(app, "ai-delete-provider", {
      providerId: "bridge-provider",
    });
    expect(deleted.code).toBe(0);
    expect((deleted.response.data as any).snapshot.providers).toEqual([]);
  });
});
