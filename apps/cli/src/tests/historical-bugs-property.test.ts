import { describe, expect, test } from "vitest";
import { BRIDGE_COMMAND_NAMES, buildBridgeResponse, parseBridgeRequest } from "@skill-flow/shared-types/protocol";

function makeRng(seed: number) {
  let state = seed >>> 0;
  return {
    nextUint(): number {
      state = (state + 0x9e3779b9) >>> 0;
      let t = state ^ (state >>> 16);
      t = Math.imul(t, 0x21f0aaad);
      t = t ^ (t >>> 15);
      t = Math.imul(t, 0x735a2d97);
      return (t ^ (t >>> 15)) >>> 0;
    },
    int(min: number, max: number): number {
      return min + (this.nextUint() % (max - min + 1));
    },
    pick<T>(items: readonly T[]): T {
      return items[this.nextUint() % items.length]!;
    },
  };
}

describe("Historical bug-fix property tests (cli/bridge: B1.1, B5.3)", () => {
  // Covers commits: 46af400, f12370e, 294c10e, 6f80308, 088b643, 8eb7c08, 3478e0d
  test("B5.3: parseBridgeRequest rejects malformed inputs cleanly and round-trips every supported command", () => {
    const rng = makeRng(0x5302);
    const malformed: unknown[] = [
      null, undefined, 0, "str", [], {}, { protocolVersion: "2.0", command: "list" },
      { protocolVersion: "1.0", command: "unknown-cmd" },
      { protocolVersion: "1.0", command: "list", requestId: 123 },
      { protocolVersion: "1.0", command: "list", payload: () => "non-json" },
    ];
    for (const input of malformed) {
      expect(() => parseBridgeRequest(input)).toThrow(Error);
    }

    for (let i = 0; i < 200; i += 1) {
      const command = rng.pick(BRIDGE_COMMAND_NAMES);
      const req = parseBridgeRequest({
        protocolVersion: "1.0",
        requestId: `req-${i}`,
        command,
        payload: {
          ...(command === "preview-cache" ? {} : command === "clear-cache"
            ? { digest: "a".repeat(64), groups: ["work"] }
            : { count: i, nested: { ok: true, items: ["a", "b"] } }),
          ...(command === "relocate-local-source" ? { sourceId: "demo", newPath: "~/demo" } : {}),
          ...(command === "absorb-local-scan-skill" ? { candidateId: "demo", expectedContentHash: "hash", targetIds: ["codex"] } : {}),
          ...(command === "resolve-local-scan-group" ? {
            operationId: "op-1",
            groupId: "local:demo",
            action: "ignore",
            selections: [{
              skillId: "demo",
              variantId: "demo:hash",
              occurrenceIds: ["occ:1"],
              expectedContentHash: "hash",
              deployTargetIds: [],
            }],
          } : {}),
          ...(command === "confirm-portable-sync-commit" ? { expectedDigest: "digest", revision: i } : {}),
          ...(command === "set-portable-sync-enabled" ? { enabled: i % 2 === 0 } : {}),
          ...(command === "reconcile-portable-sync-bundle" ? { remoteFiles: {}, dryRun: true } : {}),
        },
      });
      expect(req.command).toBe(command);
      expect(req.requestId).toBe(`req-${i}`);
      const resp = buildBridgeResponse({ command, requestId: req.requestId, ok: true, data: { i } });
      expect(resp.protocolVersion).toBe("1.0");
      expect(resp.ok).toBe(true);
    }
  });
});
