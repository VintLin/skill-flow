import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, test, vi } from "vitest";
import {
  IGNORED_LOCAL_SKILL_DIRECTORIES,
  copyDirectory,
  expandHomePath,
  hashDirectory,
  normalizePortableHomePath,
  withFileLock,
} from "../utils/fs.js";

describe("hashDirectory", () => {
  const roots: string[] = [];

  afterEach(async () => {
    await Promise.all(roots.splice(0).map((root) => fs.rm(root, { recursive: true, force: true })));
  });

  test("hashes safe relative symlinks without dereferencing them", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    await fs.writeFile(path.join(root, "target.md"), "one", "utf8");
    await fs.symlink("target.md", path.join(root, "alias.md"));

    const firstHash = await hashDirectory(root, { symlinkPolicy: "preserve-safe" });
    await fs.writeFile(path.join(root, "target.md"), "two", "utf8");

    await expect(hashDirectory(root, { symlinkPolicy: "preserve-safe" })).resolves.not.toBe(firstHash);
  });

  test("rejects absolute and escaping symlinks", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    await fs.symlink("../outside", path.join(root, "escape"));

    await expect(hashDirectory(root, { symlinkPolicy: "preserve-safe" })).rejects.toThrow("Unsafe symbolic link");
  });

  test("reclaims a recent lock owned by a dead process", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    const lockPath = path.join(root, ".mutation.lock");
    await fs.mkdir(lockPath);
    await fs.writeFile(
      path.join(lockPath, "owner.json"),
      `${JSON.stringify({ pid: 2_147_483_647, acquiredAt: new Date().toISOString() })}\n`,
      "utf8",
    );

    await expect(withFileLock(
      lockPath,
      async () => "acquired",
      { pollMs: 5, staleMs: 60_000, timeoutMs: 30 },
    )).resolves.toBe("acquired");
  });

  test("does not reclaim a recent lock owned by a live process", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    const lockPath = path.join(root, ".mutation.lock");
    await fs.mkdir(lockPath);
    await fs.writeFile(
      path.join(lockPath, "owner.json"),
      `${JSON.stringify({ pid: process.pid, acquiredAt: new Date().toISOString() })}\n`,
      "utf8",
    );

    await expect(withFileLock(
      lockPath,
      async () => "unexpected",
      { pollMs: 5, staleMs: 60_000, timeoutMs: 20 },
    )).rejects.toThrow("Timed out waiting for state lock");
  });

  test("does not reclaim a stale lock owned by a live process", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    const lockPath = path.join(root, ".mutation.lock");
    await fs.mkdir(lockPath);
    await fs.writeFile(
      path.join(lockPath, "owner.json"),
      `${JSON.stringify({ pid: process.pid, acquiredAt: new Date(0).toISOString() })}\n`,
      "utf8",
    );
    await fs.utimes(lockPath, new Date(0), new Date(0));

    await expect(withFileLock(
      lockPath,
      async () => "unexpected",
      { pollMs: 5, staleMs: 1, timeoutMs: 20 },
    )).rejects.toThrow("Timed out waiting for state lock");
  });

  test("treats a permission-denied owner probe as a live process", async () => {
    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-fs-"));
    roots.push(root);
    const lockPath = path.join(root, ".mutation.lock");
    await fs.mkdir(lockPath);
    await fs.writeFile(
      path.join(lockPath, "owner.json"),
      `${JSON.stringify({ pid: 42, acquiredAt: new Date(0).toISOString() })}\n`,
      "utf8",
    );
    await fs.utimes(lockPath, new Date(0), new Date(0));
    const kill = vi.spyOn(process, "kill").mockImplementation(() => {
      throw Object.assign(new Error("Operation not permitted"), { code: "EPERM" });
    });

    try {
      await expect(withFileLock(
        lockPath,
        async () => "unexpected",
        { pollMs: 5, staleMs: 1, timeoutMs: 20 },
      )).rejects.toThrow("Timed out waiting for state lock");
    } finally {
      kill.mockRestore();
    }
  });

  test("exports unified IGNORED_LOCAL_SKILL_DIRECTORIES and filters them when requested", async () => {
    expect([...IGNORED_LOCAL_SKILL_DIRECTORIES]).toEqual(
      expect.arrayContaining([".git", "node_modules", ".DS_Store", ".venv", "dist", ".build"]),
    );

    const root = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-copy-filter-"));
    roots.push(root);
    const src = path.join(root, "src");
    const dstFiltered = path.join(root, "dst-filtered");
    const dstDefault = path.join(root, "dst-default");
    await fs.mkdir(path.join(src, ".git"), { recursive: true });
    await fs.mkdir(path.join(src, "node_modules", "pkg"), { recursive: true });
    await fs.mkdir(path.join(src, ".venv"), { recursive: true });
    await fs.mkdir(path.join(src, "dist"), { recursive: true });
    await fs.mkdir(path.join(src, ".build"), { recursive: true });
    await fs.mkdir(path.join(src, "skills", "alpha"), { recursive: true });
    await fs.writeFile(path.join(src, ".DS_Store"), "junk", "utf8");
    await fs.writeFile(path.join(src, ".git", "HEAD"), "ref: refs/heads/main\n", "utf8");
    await fs.writeFile(path.join(src, "node_modules", "pkg", "index.js"), "", "utf8");
    await fs.writeFile(path.join(src, ".venv", "pyvenv.cfg"), "", "utf8");
    await fs.writeFile(path.join(src, "dist", "bundle.js"), "", "utf8");
    await fs.writeFile(path.join(src, ".build", "out"), "", "utf8");
    await fs.writeFile(path.join(src, "skills", "alpha", "SKILL.md"), "ok", "utf8");

    await copyDirectory(src, dstFiltered, { filterIgnored: true });
    await expect(fs.readFile(path.join(dstFiltered, "skills", "alpha", "SKILL.md"), "utf8")).resolves.toBe("ok");
    for (const ignored of [".git", "node_modules", ".DS_Store", ".venv", "dist", ".build"]) {
      await expect(fs.access(path.join(dstFiltered, ignored))).rejects.toThrow();
    }

    await copyDirectory(src, dstDefault);
    await expect(fs.readFile(path.join(dstDefault, ".DS_Store"), "utf8")).resolves.toBe("junk");
    await expect(fs.readFile(path.join(dstDefault, "dist", "bundle.js"), "utf8")).resolves.toBe("");
  });

  test("expands and normalizes portable home paths without mangling external volumes or sibling prefixes", () => {
    const homeDir = "/Users/alice";
    expect(expandHomePath("~", homeDir)).toBe("/Users/alice");
    expect(expandHomePath("~/Home/005_Skills", homeDir)).toBe(path.join("/Users/alice", "Home/005_Skills"));
    expect(expandHomePath("/Volumes/SSD/Skills", homeDir)).toBe("/Volumes/SSD/Skills");

    expect(normalizePortableHomePath("/Users/alice", homeDir)).toBe("~");
    expect(normalizePortableHomePath("/Users/alice/Home/005_Skills", homeDir)).toBe("~/Home/005_Skills");
    expect(normalizePortableHomePath("~/Home/005_Skills", homeDir)).toBe("~/Home/005_Skills");
    expect(normalizePortableHomePath("/Users/alice-other/Skills", homeDir)).toBe("/Users/alice-other/Skills");
    expect(normalizePortableHomePath("/Volumes/External/Skills", homeDir)).toBe("/Volumes/External/Skills");
  });
});
