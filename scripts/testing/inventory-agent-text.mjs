#!/usr/bin/env node

import { readdir, readFile, stat } from "node:fs/promises";
import path from "node:path";

const root = process.cwd();
const ignoredDirectories = new Set([
  ".git",
  ".build",
  ".codegraph",
  "coverage",
  "dist",
  "node_modules",
]);

function isInScope(relativePath) {
  const basename = path.basename(relativePath);
  return basename.endsWith(".md") || basename === ".cursorrules" || relativePath.includes("/.cursor/");
}

function classify(relativePath) {
  const normalized = relativePath.replaceAll(path.sep, "/");
  if (
    normalized === "AGENTS.md" ||
    normalized === "CLAUDE.md" ||
    normalized.endsWith("/SKILL.md") ||
    normalized === ".cursorrules" ||
    normalized.includes("/.cursor/") ||
    normalized.startsWith("skills/")
  ) {
    return "agent-facing";
  }
  if (normalized.startsWith("docs/archives/") || normalized.startsWith("releases/")) {
    return "historical-reference";
  }
  if (normalized.startsWith("docs/")) {
    return "architecture-or-spec";
  }
  return "project-documentation";
}

async function collect(directory, relativeDirectory = "") {
  const entries = await readdir(directory, { withFileTypes: true });
  const files = [];
  for (const entry of entries) {
    if (entry.isDirectory() && ignoredDirectories.has(entry.name)) continue;
    const relativePath = path.join(relativeDirectory, entry.name);
    const absolutePath = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      files.push(...await collect(absolutePath, relativePath));
      continue;
    }
    if (!entry.isFile() || !isInScope(relativePath)) continue;
    const contents = await readFile(absolutePath);
    files.push({
      path: relativePath.replaceAll(path.sep, "/"),
      bytes: contents.byteLength,
      lines: contents.length === 0 ? 0 : contents.toString("utf8").split("\n").length,
      class: classify(relativePath),
    });
  }
  return files;
}

const files = (await collect(root)).sort((left, right) => left.path.localeCompare(right.path));
const result = {
  generatedAt: new Date().toISOString(),
  root,
  totalFiles: files.length,
  totalBytes: files.reduce((total, file) => total + file.bytes, 0),
  files,
};

if (process.argv.includes("--json")) {
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
} else {
  console.log(`Files: ${result.totalFiles}`);
  console.log(`Bytes: ${result.totalBytes}`);
  for (const file of files) {
    console.log(`${file.bytes}\t${file.class}\t${file.path}`);
  }
}
