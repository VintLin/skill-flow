import { describe, expect, test } from "vitest";
import bridgeCommandCatalogFixture from "../fixtures/bridge-command-catalog.json" with { type: "json" };
import {
  BRIDGE_COMMAND_NAMES,
  buildBridgeResponse,
  isBridgeCommandName,
  isJsonObject,
  isJsonValue,
  parseBridgeRequest,
  PROTOCOL_VERSION,
} from "../protocol.js";

describe("bridge protocol", () => {
  test("matches the bridge command catalog fixture", () => {
    expect(bridgeCommandCatalogFixture).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      commands: BRIDGE_COMMAND_NAMES,
    });
  });

  test("derives supported bridge commands from one catalog", () => {
    expect(BRIDGE_COMMAND_NAMES).toEqual([
      "bootstrap",
      "scan-external-candidates",
      "list",
      "inspect-state-migration",
      "migrate-state",
      "inspect",
      "inspect-router",
      "inspect-skill-security",
      "inspect-enrichment",
      "search-import-groups",
      "scan-local-import-groups",
      "prepare-import-source",
      "preview-import-source",
      "commit-import-source",
      "import-source",
      "toggle-pin",
      "rename-source",
      "create-collection",
      "merge-groups",
      "restore-collection-sources",
      "virtual-group-catalog",
      "upsert-virtual-group",
      "assign-to-virtual-group",
      "dissolve-virtual-group",
      "preview-legacy-collection-upgrade",
      "upgrade-legacy-collection",
      "doctor",
      "preview-cache",
      "clear-cache",
      "adopt-external-source",
      "migrate-external-skill",
      "absorb-local-scan-skill",
      "resolve-local-scan-group",
      "configure-external-source",
      "external-status",
      "external-update",
      "refresh-usage",
      "usage-snapshot",
      "add",
      "apply",
      "check-updates",
      "update",
      "uninstall",
      "upsert-project",
      "forget-project",
      "select-project-scope",
      "project-scope-status",
      "sync-project-scope",
      "set-project-skill-override",
      "save-skill-document",
      "save-settings",
      "agent-effective-view",
      "copy-agent-configuration",
      "bulk-source-operation",
      "relocate-local-source",
      "portable-sync-status",
      "set-portable-sync-enabled",
      "export-portable-sync-bundle",
      "reconcile-portable-sync-bundle",
      "confirm-portable-sync-commit",
      "ai-get-snapshot",
      "ai-upsert-provider",
      "ai-delete-provider",
      "ai-set-provider-region",
      "ai-toggle-provider",
      "ai-set-api-key",
      "ai-clear-api-key",
      "ai-reveal-api-key",
      "ai-fetch-provider-models",
      "ai-toggle-provider-model",
      "ai-add-custom-models",
      "ai-select-all-models",
      "ai-clear-all-models",
      "ai-update-settings",
      "ai-test-provider-connection",
      "ai-test-provider-model",
      "ai-draft-skill-note",
      "ai-draft-group-note",
      "ai-fill-missing-group-notes",
      "ai-translate-document",
      "ai-suggest-group-tags",
      "detect-local-git-associations",
      "convert-local-sources-to-git",
    ]);

    for (const command of BRIDGE_COMMAND_NAMES) {
      expect(isBridgeCommandName(command)).toBe(true);
    }

    expect(() =>
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        command: "unknown",
      }),
    ).toThrow(`Bridge request 'command' must be one of: ${BRIDGE_COMMAND_NAMES.join(", ")}.`);
  });

  test("cache preview has no parameters and clearing requires a digest and unique groups", () => {
    const preview = { protocolVersion: PROTOCOL_VERSION, command: "preview-cache" };
    const clear = { ...preview, command: "clear-cache" };
    const digest = "a".repeat(64);
    const payload = { digest, groups: ["metadata", "results"] };
    expect(parseBridgeRequest(preview)).toEqual(preview);
    expect(parseBridgeRequest({ ...preview, payload: {} })).toEqual({ ...preview, payload: {} });
    expect(parseBridgeRequest({ ...clear, payload })).toEqual({ ...clear, payload });
    for (const bad of [null, [], { digest }, { path: "/tmp" }]) {
      expect(() => parseBridgeRequest({ ...preview, payload: bad })).toThrow();
    }
    for (const bad of [
      undefined, null, {}, { digest }, { groups: ["metadata"] },
      { ...payload, digest: " " }, { ...payload, digest: 123 }, { ...payload, path: "/tmp" },
      ...[[], "metadata", ["work", "work"], ["metadata", "legacy"], ["git-objects"], [1]]
        .map(groups => ({ digest, groups })),
    ]) {
      expect(() => parseBridgeRequest({ ...clear, payload: bad })).toThrow();
    }
  });

  test("parses a valid bridge request with nested JSON payload", () => {
    expect(
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        requestId: "req-1",
        command: "import-source",
        payload: {
          locator: "owner/repo",
          draft: {
            selectedSkills: [
              {
                uiId: "browse",
                selector: { kind: "repoPath", path: "browse" },
              },
            ],
            enabledTargets: [],
          },
          options: {
            dryRun: false,
          },
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      requestId: "req-1",
      command: "import-source",
      payload: {
        locator: "owner/repo",
        draft: {
          selectedSkills: [
            {
              uiId: "browse",
              selector: { kind: "repoPath", path: "browse" },
            },
          ],
          enabledTargets: [],
        },
        options: {
          dryRun: false,
        },
      },
    });
  });

  test("rejects protocol mismatches and invalid commands", () => {
    expect(() =>
      parseBridgeRequest({
        protocolVersion: "9.9",
        command: "list",
      }),
    ).toThrow(`Protocol version mismatch. Expected '${PROTOCOL_VERSION}', received '9.9'.`);

    expect(() =>
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        command: "unknown",
      }),
    ).toThrow("Bridge request 'command' must be one of:");
  });

  test("rejects non-json payloads and malformed request ids", () => {
    expect(() =>
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        command: "list",
        requestId: 123,
      }),
    ).toThrow("Bridge request 'requestId' must be a string when provided.");

    expect(() =>
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        command: "list",
        payload: {
          invalid: () => "nope",
        },
      }),
    ).toThrow("Bridge request 'payload' must be valid JSON.");
  });

  test("builds bridge responses with defaults and optional fields", () => {
    expect(
      buildBridgeResponse({
        command: "list",
        ok: true,
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      command: "list",
      ok: true,
      warnings: [],
      errors: [],
    });

    expect(
      buildBridgeResponse({
        command: "doctor",
        requestId: "req-2",
        ok: false,
        data: { status: "BLOCKED" },
        warnings: [{ code: "WARN", message: "warning" }],
        errors: [{ code: "ERR", message: "error" }],
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      command: "doctor",
      requestId: "req-2",
      ok: false,
      data: { status: "BLOCKED" },
      warnings: [{ code: "WARN", message: "warning" }],
      errors: [{ code: "ERR", message: "error" }],
    });
  });

  test("recognizes supported commands and valid json values", () => {
    expect(isBridgeCommandName("bootstrap")).toBe(true);
    expect(isBridgeCommandName("inspect-state-migration")).toBe(true);
    expect(isBridgeCommandName("migrate-state")).toBe(true);
    expect(isBridgeCommandName("inspect-enrichment")).toBe(true);
    expect(isBridgeCommandName("prepare-import-source")).toBe(true);
    expect(isBridgeCommandName("commit-import-source")).toBe(true);
    expect(isBridgeCommandName("refresh-usage")).toBe(true);
    expect(isBridgeCommandName("usage-snapshot")).toBe(true);
    expect(isBridgeCommandName("save-settings")).toBe(true);
    expect(isBridgeCommandName("not-real")).toBe(false);

    expect(isJsonObject({ ok: true })).toBe(true);
    expect(isJsonObject(["x"])).toBe(false);

    expect(
      isJsonValue({
        nested: ["x", 1, null, { enabled: true }],
      }),
    ).toBe(true);
    expect(isJsonValue({ bad: () => "nope" })).toBe(false);
  });

  test("builds and parses state migration bridge messages", () => {
    expect(
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        requestId: "req-migrate",
        command: "migrate-state",
        payload: {
          to: 2,
          backup: true,
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      requestId: "req-migrate",
      command: "migrate-state",
      payload: {
        to: 2,
        backup: true,
      },
    });

    expect(
      buildBridgeResponse({
        command: "inspect-state-migration",
        ok: true,
        data: { status: "current" },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      command: "inspect-state-migration",
      ok: true,
      data: { status: "current" },
      warnings: [],
      errors: [],
    });
  });

  test("builds and parses inspect-enrichment bridge messages", () => {
    expect(
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        requestId: "req-enrich",
        command: "inspect-enrichment",
        payload: {
          sourceId: "demo-source",
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      requestId: "req-enrich",
      command: "inspect-enrichment",
      payload: {
        sourceId: "demo-source",
      },
    });

    expect(
      buildBridgeResponse({
        command: "inspect-enrichment",
        ok: true,
        data: { sourceMetadata: { status: "ready" } },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      command: "inspect-enrichment",
      ok: true,
      data: { sourceMetadata: { status: "ready" } },
      warnings: [],
      errors: [],
    });
  });

  test("builds and parses rename-source bridge messages", () => {
    expect(
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        requestId: "req-rename",
        command: "rename-source",
        payload: {
          sourceId: "demo-source",
          displayName: "Writing Tools",
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      requestId: "req-rename",
      command: "rename-source",
      payload: {
        sourceId: "demo-source",
        displayName: "Writing Tools",
      },
    });

    expect(isBridgeCommandName("rename-source")).toBe(true);

    expect(
      buildBridgeResponse({
        command: "rename-source",
        ok: true,
        data: {
          sourceId: "demo-source",
          displayName: "Writing Tools",
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      command: "rename-source",
      ok: true,
      data: {
        sourceId: "demo-source",
        displayName: "Writing Tools",
      },
      warnings: [],
      errors: [],
    });
  });

  test("accepts scan-local-import-groups bridge command", () => {
    const request = parseBridgeRequest({
      protocolVersion: PROTOCOL_VERSION,
      command: "scan-local-import-groups",
      payload: { path: "/tmp/local-skill" },
    });

    expect(request.command).toBe("scan-local-import-groups");
    expect(request.payload).toEqual({ path: "/tmp/local-skill" });
  });

  test("recognizes collection bridge commands", () => {
    expect(isBridgeCommandName("create-collection")).toBe(true);
    expect(isBridgeCommandName("merge-groups")).toBe(true);
    expect(isBridgeCommandName("restore-collection-sources")).toBe(true);
  });

  test("parses create-collection bridge request", () => {
    expect(
      parseBridgeRequest({
        protocolVersion: PROTOCOL_VERSION,
        requestId: "req-collection",
        command: "create-collection",
        payload: {
          displayName: "Writing Stack",
          skills: [
            {
              sourceId: "writing-source",
              leafId: "writing-source:skills/drafting",
              skillPath: "skills/drafting",
            },
          ],
          enabledTargets: ["codex"],
        },
      }),
    ).toEqual({
      protocolVersion: PROTOCOL_VERSION,
      requestId: "req-collection",
      command: "create-collection",
      payload: {
        displayName: "Writing Stack",
        skills: [
          {
            sourceId: "writing-source",
            leafId: "writing-source:skills/drafting",
            skillPath: "skills/drafting",
          },
        ],
        enabledTargets: ["codex"],
      },
    });
  });
});

describe("portable sync and live source payloads", () => {
  const parse = (command: string, payload: unknown) => parseBridgeRequest({ command, payload, protocolVersion: "1.0" });
  test.each(["prepare-import-source", "preview-import-source", "commit-import-source", "import-source"])("%s validates localMode", command => {
    expect(parse(command, { localMode: "live" }).payload).toEqual({ localMode: "live" });
    expect(() => parse(command, { localMode: "auto" })).toThrow(/localMode/);
  });
  test("rejects malformed mutation inputs", () => {
    expect(() => parse("restore-collection-sources", { force: 1 })).toThrow(/force/);
    expect(() => parse("relocate-local-source", { sourceId: "a", newPath: "" })).toThrow(/newPath/);
    const candidate = { candidateId: "abc", expectedContentHash: "hash", targetIds: ["codex"] };
    expect(parse("absorb-local-scan-skill", candidate).payload).toEqual(candidate);
    for (const invalid of [{ targetIds: [42] }, { candidateId: "" }, { expectedContentHash: null },
      { matchKind: "other" }, { commitStrategy: "other" }, { commitStrategy: "attach-existing" }, { sourcePath: 1 }]) {
      expect(() => parse("absorb-local-scan-skill", { ...candidate, ...invalid })).toThrow();
    }
    expect(() => parse("confirm-portable-sync-commit", { revision: 1 })).toThrow(/expectedDigest/);
    expect(() => parse("confirm-portable-sync-commit", { expectedDigest: "a", revision: -1 })).toThrow(/revision/);
    expect(() => parse("set-portable-sync-enabled", { enabled: "yes" })).toThrow(/enabled/);
    expect(() => parse("reconcile-portable-sync-bundle", { remoteFiles: { a: 2 } })).toThrow(/remoteFiles/);
    expect(() => parse("reconcile-portable-sync-bundle", { remoteFiles: {}, dryRun: 1 })).toThrow(/dryRun/);
  });
});
