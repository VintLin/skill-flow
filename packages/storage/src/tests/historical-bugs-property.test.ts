import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import type { UsageObservationV1 } from "@skill-flow/domain/types";
import { RecoveryJournalStore } from "../recovery-journal-store.js";
import { StateStore } from "../state-store.js";
import { UsageStore } from "../usage-store.js";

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

describe("Historical bug-fix property tests (storage: B1.1, B2.1, B2.2, INV-S2–S7)", () => {
  // B2.1 / INV-S2 / INV-S3: StateStore sibling mutation lock mutual exclusion & retryable init()
  // Covers commits: 1e04646, 681f100, 132b394, 80d5aa6, 2b34797, fc06b64, d1de0a5
  test("B2.1/INV-S2: StateStore.withMutationLock serializes sibling async callers while permitting same-chain reentrancy", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-state-"));
    try {
      const store = new StateStore(tmp);
      await store.init();

      let active = 0;
      let maxConcurrent = 0;
      await Promise.all(
        Array.from({ length: 8 }, () =>
          store.withMutationLock(async () => {
            active += 1;
            maxConcurrent = Math.max(maxConcurrent, active);
            // Re-entrant nested call inside the SAME async context must succeed without deadlock
            const inner = await store.withMutationLock(async () => "nested");
            expect(inner).toBe("nested");
            await new Promise((resolve) => setTimeout(resolve, 6));
            active -= 1;
          }),
        ),
      );
      expect(maxConcurrent).toBe(1);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  test("B2.1/INV-S3: StateStore.init() does not permanently cache rejection after remediation", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-init-retry-"));
    try {
      await fs.writeFile(path.join(tmp, "manifest.json"), "{ invalid json", "utf8");
      const store = new StateStore(tmp);
      await expect(store.init()).rejects.toThrow();

      // Remediate state root to clean empty directory; init() must now succeed
      await fs.rm(path.join(tmp, "manifest.json"));
      await expect(store.init()).resolves.toBeUndefined();
      const state = await store.readState();
      expect(state.manifest.schemaVersion).toBe(2);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B2.2: RecoveryJournalStore rejects malformed/path-escaping inputs safely
  // Covers commits: 5d98031, 1068993, f70675d
  test("B2.2: RecoveryJournalStore rejects malformed or path-escaping journals without throwing unhandled errors on cleanup", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-rjs-"));
    try {
      const store = new RecoveryJournalStore(tmp);
      const invalidTxIds = ["", "../escape", "recovery-0-abc", "recovery-1-not-a-uuid", "a/b/c"];
      for (const txId of invalidTxIds) {
        expect(() => store.backupPath(txId, "checkout")).toThrow();
      }
      const invalidBackupNames = ["", "../outside", "target-abc", "checkout/sub", ".."];
      const validTxId = "recovery-1-12345678-1234-4234-8234-1234567890ab";
      for (const name of invalidBackupNames) {
        expect(() => store.backupPath(validTxId, name)).toThrow();
      }
      expect(store.backupPath(validTxId, "checkout").startsWith(`${store.recoveryRoot}${path.sep}`)).toBe(true);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B3.5 / INV-S7: UsageStore conservation laws, 24h current-hour inclusion & path-traversal rejection
  test("INV-S7: UsageStore preserves run conservation laws, includes current-hour 24h runs, and blocks observedAt path traversal", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-usage-"));
    try {
      const store = new UsageStore(tmp);

      // Path traversal attempt via observedAt must be dropped as invalid
      const malicious: UsageObservationV1 = {
        schemaVersion: 1,
        observationId: "evil-1",
        observedAt: "../../pwned-file",
        agent: "claude-code",
        skillRef: "s1:a",
        evidenceKind: "tool_call",
        confidence: "observed",
        outcome: "unknown",
        sourceKind: "local-session",
        parserRevision: "test@1",
        projectRef: null,
        projectLabel: "Unknown",
      };
      const evilRes = await store.appendObservations([malicious]);
      expect(evilRes).toMatchObject({ accepted: 0, droppedInvalid: 1 });

      // Random valid observations including current hour (now - 1 minute)
      const rng = makeRng(0x5701);
      const agents = ["claude-code", "codex", "opencode", "zcode"] as const;
      const now = Date.now();
      const batch: UsageObservationV1[] = [];
      for (let i = 0; i < 150; i += 1) {
        const offsetMs = i === 0 ? 60_000 : rng.int(1, 20 * 3600) * 1000;
        batch.push({
          schemaVersion: 1,
          observationId: `obs-${i}`,
          observedAt: new Date(now - offsetMs).toISOString(),
          agent: rng.pick(agents),
          skillRef: `src:skill-${rng.int(1, 6)}`,
          skillLabel: `Skill ${rng.int(1, 6)}`,
          evidenceKind: "explicit_command",
          confidence: "observed",
          outcome: "unknown",
          sourceKind: "local-session",
          parserRevision: "test@1",
          projectRef: `proj-${rng.int(1, 3)}`,
          projectLabel: `Proj ${rng.int(1, 3)}`,
        });
      }
      await store.appendObservations(batch);

      const snap24h = await store.readSnapshot({ range: { preset: "24h" } });
      // Every observation within last 20h (including now - 1 minute!) must be included
      expect(snap24h.kpis.observedUses).toBe(150);
      // Conservation laws: sum(topAgents) == sum(timeBuckets) == sum(hourlyActivity) == sum(matrix) == observedUses
      expect(snap24h.topAgents.reduce((s, a) => s + a.observedUses, 0)).toBe(snap24h.kpis.observedUses);
      expect(snap24h.timeBuckets.reduce((s, b) => s + b.observedUses, 0)).toBe(snap24h.kpis.observedUses);
      expect(snap24h.hourlyActivity.reduce((s, h) => s + h.observedUses, 0)).toBe(snap24h.kpis.observedUses);
      expect(snap24h.skillAgentMatrix.reduce((s, m) => s + m.observedUses, 0)).toBe(snap24h.kpis.observedUses);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });
});
