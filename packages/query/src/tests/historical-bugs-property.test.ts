import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { StateStore } from "@skill-flow/storage/state-store";
import { checkProjectHealth } from "../project-doctor.js";

describe("Historical bug-fix property tests (query: B4.8, INV-Q4)", () => {
  // B4.8 / INV-Q4: Empty/whitespace project paths never touch process.cwd(),
  // findings are deduplicated, and symlinked skill roots escaping projectPath are rejected.
  // Covers commits: 4f5ad77, dcd7ecc, 1c249ef, e444d88, 2e344d8
  test("B4.8: whitespace-only project paths always report unavailable with empty projectPath and never inspect cwd", async () => {
    const stateRoot = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-doc-state-"));
    try {
      const store = new StateStore(stateRoot);
      for (const blank of ["", " ", "\t", "\n", "   \t\n  "]) {
        const report = await checkProjectHealth(blank, store);
        expect(report.projectPath).toBe("");
        expect(report.coverage.complete).toBe(false);
        expect(report.issues.some((i) => i.code === "PROJECT_PATH_UNAVAILABLE")).toBe(true);
      }
    } finally {
      await fs.rm(stateRoot, { recursive: true, force: true });
    }
  });

  test("INV-Q4: project-doctor rejects symlinked .claude/skills escaping project root and deduplicates findings", async () => {
    const tmp = await fs.mkdtemp(path.join(os.tmpdir(), "sf-prop-doc-escape-"));
    try {
      const stateRoot = path.join(tmp, "state");
      const store = new StateStore(stateRoot);
      const outside = path.join(tmp, "outside-secret");
      const project = path.join(tmp, "project");
      await fs.mkdir(path.join(outside, "secret-skill"), { recursive: true });
      await fs.writeFile(path.join(outside, "secret-skill", "SKILL.md"), "---\nname: secret\ndescription: x\n---\n");
      await fs.mkdir(path.join(project, ".claude"), { recursive: true });
      await fs.symlink(outside, path.join(project, ".claude", "skills"));

      const report = await checkProjectHealth(project, store);
      expect(report.coverage.complete).toBe(false);
      expect(report.externalSkillCount).toBe(0);
      expect(report.issues.some((i) => i.code === "PROJECT_CHECK_INCOMPLETE")).toBe(true);

      // Deduplication check: zero duplicate (code, path, message) tuples
      const keys = report.issues.map((i) => `${i.code}|${i.path ?? ""}|${i.message}`);
      expect(new Set(keys).size).toBe(keys.length);
    } finally {
      await fs.rm(tmp, { recursive: true, force: true });
    }
  });
});
