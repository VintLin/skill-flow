import fs from "node:fs/promises";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { InventoryService, parseSkillFile } from "../services/inventory-service.js";
import {
  createRepo,
  skillDoc,
  useSkillFlowSandbox,
} from "./test-helpers.js";

describe.sequential("InventoryService local-workspace scan", () => {
  const sandbox = useSkillFlowSandbox();

  test("scans a 005_Skills-shaped workspace with numbered single skills, multi-skill subrepos, standard buckets, and 0 warnings", async () => {
    const workspacePath = await createRepo(sandbox.sandboxRoot, {
      // Single numbered skill with nested references/SKILL.md that must NOT be descended into
      "001_alpha-skill/SKILL.md": skillDoc("alpha-skill", "Alpha skill."),
      "001_alpha-skill/references/nested/SKILL.md": skillDoc("nested-should-ignore", "Ignored ref."),
      "002-beta-skill/SKILL.md": skillDoc("beta-skill", "Beta skill."),
      // Multi-skill git subrepo with standard skills/ bucket and a duplicate mirror under source/skills/
      "003_multi-repo/.git/HEAD": "ref: refs/heads/main\n",
      "003_multi-repo/skills/gamma/SKILL.md": skillDoc("gamma", "Gamma skill."),
      "003_multi-repo/skills/delta/SKILL.md": skillDoc("delta", "Delta skill."),
      "003_multi-repo/source/skills/gamma/SKILL.md": skillDoc("gamma", "Mirror gamma."),
      // Multi-skill subrepo with .agents/skills/ bucket
      "004_agent-repo/.agents/skills/epsilon/SKILL.md": skillDoc("epsilon", "Epsilon skill."),
      // Direct child multi-skill directory without skills/ wrapper
      "005_direct-pack/zeta/SKILL.md": skillDoc("zeta", "Zeta skill."),
      "005_direct-pack/eta/SKILL.md": skillDoc("eta", "Eta skill."),
      // Ignored directories must be skipped completely
      "node_modules/fake-pkg/SKILL.md": skillDoc("fake-pkg", "Ignored."),
      ".venv/fake-venv/SKILL.md": skillDoc("fake-venv", "Ignored."),
      "dist/fake-dist/SKILL.md": skillDoc("fake-dist", "Ignored."),
      ".build/fake-build/SKILL.md": skillDoc("fake-build", "Ignored."),
    });

    const inventory = new InventoryService();
    const scanned = await inventory.scanSource("skills-workspace", workspacePath, "005_Skills", {
      scanMode: "local-workspace",
    });

    expect(scanned.leafs.map((leaf) => leaf.linkName)).toEqual([
      "alpha-skill",
      "beta-skill",
      "delta",
      "gamma",
      "epsilon",
      "eta",
      "zeta",
    ]);
    // Standard bucket wins deduplication precedence over mirror
    expect(scanned.leafs.find((leaf) => leaf.linkName === "gamma")?.relativePath).toBe(
      "003_multi-repo/skills/gamma",
    );
    expect(scanned.duplicateLeafs).toEqual([
      {
        path: "003_multi-repo/source/skills/gamma",
        keptPath: "003_multi-repo/skills/gamma",
      },
    ]);
    // Numbered prefixes emit 0 diagnostics/warnings
    expect(scanned.leafs.flatMap((leaf) => leaf.diagnostics ?? [])).toEqual([]);
    expect(scanned.warnings ?? []).toEqual([]);
  });

  test("prefers valid frontmatter.name as linkName and emits info diagnostic only on non-prefix mismatch", async () => {
    const workspacePath = await createRepo(sandbox.sandboxRoot, {
      "010_numbered-match/SKILL.md": skillDoc("numbered-match", "Matches after prefix strip."),
      "custom-folder/SKILL.md": skillDoc("canonical-name", "Different folder name."),
    });

    const inventory = new InventoryService();
    const scanned = await inventory.scanSource("ws", workspacePath, "ws", {
      scanMode: "local-workspace",
    });

    const numbered = scanned.leafs.find((leaf) => leaf.relativePath === "010_numbered-match");
    const mismatched = scanned.leafs.find((leaf) => leaf.relativePath === "custom-folder");

    expect(numbered?.linkName).toBe("numbered-match");
    expect(numbered?.diagnostics).toEqual([]);

    expect(mismatched?.linkName).toBe("canonical-name");
    expect(mismatched?.diagnostics).toEqual([
      expect.objectContaining({
        severity: "info",
        message: "name should match parent directory name 'custom-folder'",
      }),
    ]);

    const parsed = parseSkillFile(skillDoc("canonical-name", "Different folder name."), "custom-folder");
    expect(parsed.valid).toBe(true);
    if (parsed.valid) {
      expect(parsed.metadataWarnings).toEqual([]);
      expect(parsed.metadataDiagnostics).toEqual([
        expect.objectContaining({ severity: "info" }),
      ]);
    }
  });

  test("stops descending when root itself contains SKILL.md", async () => {
    const rootSkillPath = await createRepo(sandbox.sandboxRoot, {
      "SKILL.md": skillDoc("root-only", "Root skill."),
      "references/example/SKILL.md": skillDoc("example", "Reference example."),
      "scripts/helper/SKILL.md": skillDoc("helper", "Script helper."),
    });

    const inventory = new InventoryService();
    const scanned = await inventory.scanSource("single", rootSkillPath, "001_root-only", {
      scanMode: "local-workspace",
    });

    expect(scanned.leafs).toHaveLength(1);
    expect(scanned.leafs[0]?.relativePath).toBe(".");
    expect(scanned.leafs[0]?.linkName).toBe("root-only");
    expect(scanned.leafs[0]?.diagnostics).toEqual([]);
  });

  test("rejects out-of-bounds symlinks and tolerates unreadable subdirectories", async () => {
    const outsideSkill = await createRepo(sandbox.sandboxRoot, {
      "SKILL.md": skillDoc("outside-secret", "Outside skill."),
    });
    const workspacePath = await createRepo(sandbox.sandboxRoot, {
      "good-skill/SKILL.md": skillDoc("good-skill", "Good skill."),
    });
    await fs.symlink(outsideSkill, path.join(workspacePath, "escaped-link"));
    const unreadableDir = path.join(workspacePath, "locked-dir");
    await fs.mkdir(unreadableDir, { recursive: true });
    await fs.chmod(unreadableDir, 0o000);

    try {
      const inventory = new InventoryService();
      const scanned = await inventory.scanSource("ws", workspacePath, "ws", {
        scanMode: "local-workspace",
      });

      expect(scanned.leafs.map((leaf) => leaf.linkName)).toEqual(["good-skill"]);
      expect(scanned.warnings).toEqual(
        expect.arrayContaining([
          expect.objectContaining({ code: "OUT_OF_BOUNDS_SYMLINK" }),
          expect.objectContaining({ code: "UNREADABLE_DIRECTORY" }),
        ]),
      );
    } finally {
      await fs.chmod(unreadableDir, 0o755);
    }
  });

  test("enforces maxDepth in local-workspace mode", async () => {
    const workspacePath = await createRepo(sandbox.sandboxRoot, {
      "a/b/c/d/ok-depth/SKILL.md": skillDoc("ok-depth", "Depth 5 exceeds default 4."),
      "a/b/c/within-depth/SKILL.md": skillDoc("within-depth", "Depth 4 fits default 4."),
    });

    const inventory = new InventoryService();
    const scanned = await inventory.scanSource("ws", workspacePath, "ws", {
      scanMode: "local-workspace",
      maxDepth: 4,
    });

    expect(scanned.leafs.map((leaf) => leaf.linkName)).toEqual(["within-depth"]);
    expect(scanned.warnings).toContainEqual(
      expect.objectContaining({ code: "LOCAL_SCAN_MAX_DEPTH_EXCEEDED" }),
    );
  });
});
