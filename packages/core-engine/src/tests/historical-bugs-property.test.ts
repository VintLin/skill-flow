import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import type { DeploymentAction, LockFile } from "@skill-flow/domain/types";
import type { ProjectObservation } from "@skill-flow/integration";
import { DeploymentApplier } from "../services/deployment-applier.js";
import { aggregateRecentProjects, paginateRecentProjects } from "../services/recent-project-service.js";
import { parseSkillFrontmatter, parseSkillFrontmatterScalar } from "../services/skill-frontmatter.js";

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
    shuffle<T>(items: readonly T[]): T[] {
      const arr = [...items];
      for (let i = arr.length - 1; i > 0; i -= 1) {
        const j = this.nextUint() % (i + 1);
        [arr[i], arr[j]] = [arr[j]!, arr[i]!];
      }
      return arr;
    },
  };
}

describe("Historical bug-fix property tests (core-engine: B4.1–B4.7, INV-C1–C8)", () => {
  // B4.2 / INV-C1: DeploymentApplier projectId scope isolation
  // Covers commits: 0c8cb82, bc108e8, 0c945f3, dc3bd76, 379e7fc
  test("B4.2/INV-C1: DeploymentApplier global actions NEVER delete or overwrite project-scoped projections", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-applier-"));
    try {
      const skillDir = path.join(tmp, "src", "s1");
      const globalRoot = path.join(tmp, "global-codex");
      const proj1Root = path.join(tmp, "proj1-codex");
      const proj2Root = path.join(tmp, "proj2-codex");
      await Promise.all([
        fs.mkdir(skillDir, { recursive: true }),
        fs.mkdir(globalRoot, { recursive: true }),
        fs.mkdir(proj1Root, { recursive: true }),
        fs.mkdir(proj2Root, { recursive: true }),
      ]);

      const lockFile: LockFile = {
        schemaVersion: 2,
        migrationGeneration: "mg_prop",
        sources: {},
        leafInventory: [],
        projections: [
          {
            sourceId: "s1",
            leafId: "s1:a",
            target: "codex",
            targetPath: path.join(globalRoot, "a"),
            targetRootPath: globalRoot,
            strategy: "symlink",
            contentHash: "h1",
            status: "active",
            updatedAt: "2026-05-01T00:00:00.000Z",
          },
          {
            projectId: "proj-1",
            sourceId: "s1",
            leafId: "s1:a",
            target: "codex",
            targetPath: path.join(proj1Root, "a"),
            targetRootPath: proj1Root,
            strategy: "symlink",
            contentHash: "h1",
            status: "active",
            updatedAt: "2026-05-01T00:00:00.000Z",
          },
          {
            projectId: "proj-2",
            sourceId: "s1",
            leafId: "s1:a",
            target: "codex",
            targetPath: path.join(proj2Root, "a"),
            targetRootPath: proj2Root,
            strategy: "symlink",
            contentHash: "h1",
            status: "active",
            updatedAt: "2026-05-01T00:00:00.000Z",
          },
        ],
      };

      const applier = new DeploymentApplier({
        trustedTargetRoots: { codex: globalRoot },
      });
      const globalUpdate: DeploymentAction = {
        kind: "update",
        sourceId: "s1",
        leafId: "s1:a",
        target: "codex",
        strategy: "symlink",
        sourcePath: skillDir,
        targetPath: path.join(globalRoot, "a"),
        targetRootPath: globalRoot,
        contentHash: "h2",
      };
      const res = await applier.applyPlan(lockFile, [globalUpdate]);
      expect(res.ok).toBe(true);
      // Both project projections MUST remain intact and active!
      expect(lockFile.projections.filter((p) => p.projectId === "proj-1" && p.status === "active")).toHaveLength(1);
      expect(lockFile.projections.filter((p) => p.projectId === "proj-2" && p.status === "active")).toHaveLength(1);
      expect(lockFile.projections.filter((p) => !p.projectId && p.contentHash === "h2")).toHaveLength(1);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B4.4 / INV-C5: Frontmatter scalar unescaping & parser totality
  // Covers commits: 5ca9b46, 4e48c95, d079457
  test("B4.4/INV-C5: parseSkillFrontmatterScalar handles escaped backslashes accurately and parser never throws", () => {
    // Exact pre-fix counterexample: "\\n" must unescape to literal "\n", NOT "\\<newline>"
    expect(parseSkillFrontmatterScalar("\"foo\\\\nbar\"")).toBe("foo\\nbar");
    expect(parseSkillFrontmatterScalar("\"foo\\nbar\"")).toBe("foo\nbar");
    expect(parseSkillFrontmatterScalar("\"a\\\\\\\"b\"")).toBe("a\\\"b");

    const rng = makeRng(0x4401);
    const alphabet = "---\r\n: '\"\\nt|>#abc123\u{1F600}中文";
    for (let i = 0; i < 400; i += 1) {
      const len = rng.int(0, 120);
      let doc = "";
      for (let j = 0; j < len; j += 1) doc += alphabet[rng.nextUint() % alphabet.length]!;
      expect(() => parseSkillFrontmatter(doc)).not.toThrow();
    }
  });

  // B4.6 / INV-C6: aggregateRecentProjects permutation invariance (commutativity) & pagination bounds
  // Covers commits: d32ee5e, e7227fd, a89b7b6, 6968208, 438837d
  test("B4.6/INV-C6: aggregateRecentProjects is 100% permutation-invariant (commutative) across 200 random observation multisets", () => {
    // Exact pre-fix counterexample: [O1, O2, O3] vs [O1, O3, O2]
    const counterexample: ProjectObservation[] = [
      { tool: "codex", projectId: "org/A", title: "A", projectPath: "/p", observedAt: "2026-05-01T01:00:00.000Z" },
      { tool: "claude-code", projectId: "/p", title: "p", projectPath: "/p", observedAt: "2026-05-01T02:00:00.000Z" },
      { tool: "opencode", projectId: "org/B", title: "B", projectPath: "/p", observedAt: "2026-05-01T03:00:00.000Z" },
    ];
    const r1 = aggregateRecentProjects(counterexample);
    const r2 = aggregateRecentProjects([counterexample[0]!, counterexample[2]!, counterexample[1]!]);
    expect(r1).toEqual(r2);

    const rng = makeRng(0x4601);
    const stableIds = ["org/alpha", "org/beta", "org/gamma"];
    const paths = ["/work/a", "/work/a/", "/work/b", undefined];
    const tools = ["codex", "claude-code", "opencode", "gemini-cli"];
    for (let trial = 0; trial < 200; trial += 1) {
      const n = rng.int(1, 15);
      const obs: ProjectObservation[] = [];
      for (let i = 0; i < n; i += 1) {
        const p = rng.pick(paths);
        const usePathId = p && rng.int(0, 2) === 0;
        obs.push({
          tool: rng.pick(tools),
          projectId: usePathId ? p : rng.pick(stableIds),
          title: `T${rng.int(1, 4)}`,
          ...(p ? { projectPath: p } : {}),
          observedAt: new Date(Date.UTC(2026, 4, 1, rng.int(0, 23), rng.int(0, 59))).toISOString(),
        });
      }
      const baseline = aggregateRecentProjects(obs);
      for (let perm = 0; perm < 3; perm += 1) {
        expect(aggregateRecentProjects(rng.shuffle(obs))).toEqual(baseline);
      }
      // Unique projectIds in output
      expect(new Set(baseline.map((p) => p.projectId)).size).toBe(baseline.length);
    }

    // Non-finite pagination inputs must never produce NaN
    for (const bad of [Number.NaN, Number.POSITIVE_INFINITY, Number.NEGATIVE_INFINITY, -5, 0]) {
      const page = paginateRecentProjects(r1, bad, bad);
      expect(Number.isSafeInteger(page.page)).toBe(true);
      expect(Number.isSafeInteger(page.pageSize)).toBe(true);
      expect(page.page).toBeGreaterThanOrEqual(1);
      expect(page.pageSize).toBeGreaterThanOrEqual(1);
    }
  });
});
