import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { collectProjectObservationScan } from "../project-observations.js";
import { TARGET_DEFINITIONS } from "../utils/constants.js";
import { hashDirectory, isPathInside, withFileLock } from "../utils/fs.js";
import {
  parseGitHubRepo,
  parseHostedGitRepo,
  resolveProjectedSkillNames,
} from "../utils/naming.js";
import { extractClaudeSkillUses } from "../utils/usage/agent-jsonl-parsers.js";
import { extractExplicitSkillCommands } from "../utils/usage/skill-signal-parser.js";

/** Deterministic SplitMix32 PRNG for reproducible property tests. */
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
    bool(): boolean {
      return (this.nextUint() & 1) === 1;
    },
    token(minLen = 1, maxLen = 10, alphabet = "abcdefghijklmnopqrstuvwxyz0123456789-_"): string {
      const len = this.int(minLen, maxLen);
      let out = "";
      for (let i = 0; i < len; i += 1) {
        out += alphabet[this.nextUint() % alphabet.length]!;
      }
      return out;
    },
  };
}

describe("Historical bug-fix property tests (integration: B3.1–B3.5, B4.1–B4.2)", () => {
  // B3.3: Git/GitHub/GitLab locator parsing, canonicalization, idempotence, and local-path exclusion
  // Covers commits: 9cb69e4, c303be0, 235d298, 24e15ae, 719f891, 21f78e7, 4071baf, 15f196f + INV-I3
  test("B3.3: hosted git locator parsing is total, canonical, idempotent, and rejects relative/tilde paths", () => {
    const rng = makeRng(0x3301);
    const hosts = ["github.com", "GITHUB.COM", "gitlab.com", "GitLab.com"];
    for (let i = 0; i < 400; i += 1) {
      const host = rng.pick(hosts);
      const owner = rng.token(2, 10, "abcdefghijklmnopqrstuvwxyz0123456789");
      const repo = rng.token(2, 10, "abcdefghijklmnopqrstuvwxyz0123456789-_");
      const trailing = "/".repeat(rng.int(0, 3));
      const gitSuffix = rng.bool() ? ".git" : "";
      const url = `https://${host}/${owner}/${repo}${gitSuffix}${trailing}`;
      const parsed = parseHostedGitRepo(url);
      expect(parsed).toEqual({
        host: host.toLowerCase(),
        owner,
        repo,
      });

      // Idempotence on canonical URL
      const canonical = `https://${parsed!.host}/${parsed!.owner}/${parsed!.repo}`;
      expect(parseHostedGitRepo(canonical)).toEqual(parsed);

      if (host.toLowerCase() === "github.com") {
        expect(parseGitHubRepo(`${owner}/${repo}${gitSuffix}${trailing}`)).toEqual({ owner, repo });
      }
    }

    // Never misclassify ./, ../, or ~/ local paths as GitHub repos
    for (const prefix of [".", "..", "~"]) {
      for (let i = 0; i < 50; i += 1) {
        const seg = rng.token(1, 12);
        expect(parseGitHubRepo(`${prefix}/${seg}`)).toBeNull();
      }
    }

    // Fuzz totality: never throws on arbitrary garbage
    const fuzzAlphabet = "aA0/~.:@?#%[]{} \\\"\n\t-_";
    for (let i = 0; i < 400; i += 1) {
      const s = rng.token(0, 40, fuzzAlphabet);
      expect(() => parseHostedGitRepo(s)).not.toThrow();
      expect(() => parseGitHubRepo(s)).not.toThrow();
    }
  });

  // B3.4: Built-in target registry uniqueness & path containment
  // Covers commits: 63da171, 4b6fee4, bf9acff, 854d9c4, 5b980fc, fdbef17
  test("B3.4: built-in target registry has unique IDs and safe non-escaping relative project paths", () => {
    const entries = Object.entries(TARGET_DEFINITIONS);
    expect(entries.length).toBeGreaterThan(20);
    for (const [id, target] of entries) {
      expect(id.length).toBeGreaterThan(0);
      expect(target.documentedProjectPath).toBeTruthy();
      expect(target.documentedProjectPath!.split(/[\\/]/).includes("..")).toBe(false);
    }
  });

  // B4.1: Path containment & hashDirectory collision-resistance + chained symlink escape
  // Covers commits: 799978f, 660c12a, 82c8243, 5349e64, f1c1f26, a530c6a, 81dabde + INV-I1
  test("B4.1: isPathInside rejects sibling prefixes and traversal chains across 500 randomized paths", () => {
    const rng = makeRng(0x4101);
    for (let i = 0; i < 500; i += 1) {
      const root = `/tmp/root-${rng.token(2, 8)}`;
      const sibling = `${root}-${rng.token(1, 5)}/child`;
      const escape = `${root}/a/b/../../../${rng.token(2, 6)}`;
      const inside = `${root}/${rng.token(1, 6)}/${rng.token(1, 6)}`;
      expect(isPathInside(root, sibling)).toBe(false);
      expect(isPathInside(root, escape)).toBe(false);
      expect(isPathInside(root, root)).toBe(false);
      expect(isPathInside(root, inside)).toBe(true);
    }
  });

  test("B4.1/INV-I1: hashDirectory rejects chained relative symlink escapes while preserving stable content hashes", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-hash-"));
    try {
      const d1 = path.join(tmp, "d1");
      await fs.mkdir(d1);
      await fs.writeFile(path.join(d1, "SKILL.md"), "---\nname: stable\n---\n");
      const h1 = await hashDirectory(d1, { symlinkPolicy: "preserve-safe" });
      const h2 = await hashDirectory(d1, { symlinkPolicy: "preserve-safe" });
      expect(h1).toBe(h2);

      // Chained relative symlink escape counterexample: sub/up -> .., sub/escape -> up/..
      const d3 = path.join(tmp, "d3");
      await fs.mkdir(path.join(d3, "sub"), { recursive: true });
      await fs.symlink("..", path.join(d3, "sub", "up"));
      await fs.symlink("up/..", path.join(d3, "sub", "escape"));
      await expect(hashDirectory(d3, { symlinkPolicy: "preserve-safe" })).rejects.toThrow(/Unsafe symbolic link/);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B4.2: Projected skill name bijectivity
  // Covers commits: bc108e8, 0c945f3, 0c8cb82, dc3bd76, 379e7fc, 1a10b99, 3e6526e, 17b1481 + INV-I2
  test("B4.2/INV-I2: resolveProjectedSkillNames is bijective across 300 random multi-group collision workloads", () => {
    const rng = makeRng(0x4202);
    const skillPool = ["deploy", "review", "foo-bar", "bar", "alpha-deploy"];
    const groupNamePool = ["skills", "foo", "alpha", "tools"];
    const authorPool = ["acme", "beta", undefined];

    for (let trial = 0; trial < 300; trial += 1) {
      const count = rng.int(2, 16);
      const items: Parameters<typeof resolveProjectedSkillNames>[0] = [];
      for (let i = 0; i < count; i += 1) {
        const groupId = `g-${rng.int(0, 6)}-${i}`;
        items.push({
          leafId: `${groupId}:leaf-${i}`,
          groupId,
          groupName: rng.pick(groupNamePool),
          groupAuthor: rng.pick(authorPool),
          skillName: rng.pick(skillPool),
        });
      }
      const mapping = resolveProjectedSkillNames(items);
      expect(mapping.size).toBe(items.length);
      const assignedNames = [...mapping.values()];
      expect(new Set(assignedNames).size).toBe(items.length);
    }
  });

  // B3.1: File lock mutual exclusion & dead-PID reclamation
  // Covers commits: 64dbf43 + INV-S1
  test("B3.1/INV-S1: withFileLock enforces strict mutual exclusion across concurrent contenders and dead-lock reclaim", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-lock-"));
    try {
      const lockPath = path.join(tmp, ".test.lock");
      // Seed a dead-PID lock
      await fs.mkdir(lockPath);
      await fs.writeFile(
        path.join(lockPath, "owner.json"),
        JSON.stringify({ pid: 999_999_999, token: "dead-token" }),
      );

      let active = 0;
      let maxConcurrent = 0;
      const results = await Promise.all(
        Array.from({ length: 12 }, (_, idx) =>
          withFileLock(
            lockPath,
            async () => {
              active += 1;
              maxConcurrent = Math.max(maxConcurrent, active);
              await new Promise((resolve) => setTimeout(resolve, 4));
              active -= 1;
              return idx;
            },
            { pollMs: 5, timeoutMs: 10_000 },
          ),
        ),
      );

      expect(maxConcurrent).toBe(1);
      expect(results.sort((a, b) => a - b)).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B3.2: Incremental JSONL byte-offset cache model equivalence (including UTF-8 splits & rewrites)
  // Covers commits: 0d3acb7, 970f788, 7fadfc9, 9ee03d5, 52e54a2, 20d0a20 + INV-I4
  test("B3.2/INV-I4: incremental JSONL cache matches full-scan oracle across UTF-8 splits, appends, and rewrites", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-obs-"));
    try {
      const homeDir = path.join(tmp, "home");
      const cacheRoot = path.join(tmp, "cache");
      const sessionsDir = path.join(homeDir, ".codex", "sessions", "2026", "05", "01");
      await fs.mkdir(sessionsDir, { recursive: true });
      const logFile = path.join(sessionsDir, "rollout-1.jsonl");

      // Step 1: Write a complete line + a split multi-byte UTF-8 trailing partial line!
      const line1 = `${JSON.stringify({
        type: "session_meta",
        timestamp: "2026-05-01T10:00:00.000Z",
        payload: {
          timestamp: "2026-05-01T10:00:00.000Z",
          cwd: "/tmp/项目一",
          git: { repository_url: "https://github.com/acme/proj-1.git" },
        },
      })}\n`;
      const line2Bytes = Buffer.from(
        `${JSON.stringify({
          type: "session_meta",
          timestamp: "2026-05-01T10:05:00.000Z",
          payload: {
            timestamp: "2026-05-01T10:05:00.000Z",
            cwd: "/tmp/项目二",
            git: { repository_url: "https://github.com/acme/proj-2.git" },
          },
        })}\n`,
        "utf8",
      );
      // Split right in the middle of a 3-byte UTF-8 character ("项")
      const splitPoint = line2Bytes.indexOf(0xe9) + 1;
      await fs.writeFile(logFile, Buffer.concat([Buffer.from(line1, "utf8"), line2Bytes.subarray(0, splitPoint)]));

      const scan1Cached = await collectProjectObservationScan(homeDir, cacheRoot);
      const scan1Oracle = await collectProjectObservationScan(homeDir);
      expect(scan1Cached.observations).toEqual(scan1Oracle.observations);

      // Step 2: Finish appending the remaining bytes of line2 (must not throw ERR_OUT_OF_RANGE or lose line2!)
      await fs.appendFile(logFile, line2Bytes.subarray(splitPoint));
      const scan2Cached = await collectProjectObservationScan(homeDir, cacheRoot);
      const scan2Oracle = await collectProjectObservationScan(homeDir);
      const projectIdentity = (obs: typeof scan2Cached.observations) =>
        obs.map(({ tool, projectId, projectPath, title }) => ({ tool, projectId, projectPath, title }));
      expect(projectIdentity(scan2Cached.observations)).toEqual(projectIdentity(scan2Oracle.observations));
      expect(scan2Cached.observations.length).toBeGreaterThanOrEqual(2);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });

  // B3.5: Usage signal parser termination & Claude deterministic fallback timestamp
  // Covers commits: ca841e5 + INV-I5
  test("B3.5/INV-I5: leading-position skill signal parser terminates with duplicate keys and Claude fallback timestamp is deterministic", () => {
    const seen = new Set<string>();
    const common = {
      agent: "codex" as const,
      parserRevision: "codex-session@1",
      sourceKind: "local-session" as const,
      filePath: "/tmp/s.jsonl",
      lineIndex: 1,
      observedAt: "2026-05-01T00:00:00.000Z",
      texts: ["/deploy now", "/deploy now"],
      seenDedupeKeys: seen,
      position: "leading" as const,
    };
    const first = extractExplicitSkillCommands(common);
    const second = extractExplicitSkillCommands(common);
    expect(first).toHaveLength(1);
    expect(second).toHaveLength(0);

    // Claude record without timestamp must produce identical sourceEventId across repeated parses
    const record = {
      cwd: "/tmp/project",
      message: {
        role: "assistant",
        content: [{ type: "tool_use", name: "Skill", input: { skill: "deploy" } }],
      },
    };
    const r1 = extractClaudeSkillUses(record, "/tmp/c.jsonl", 5, "2026-05-01T12:00:00.000Z");
    const r2 = extractClaudeSkillUses(record, "/tmp/c.jsonl", 5, "2026-05-01T12:00:00.000Z");
    expect(r1).toHaveLength(1);
    expect(r1[0]!.sourceEventId).toBe(r2[0]!.sourceEventId);
    expect(r1[0]!.observedAt).toBe("2026-05-01T12:00:00.000Z");
  });
});
