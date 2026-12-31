import fs from "node:fs/promises";
import path from "node:path";
import { sanitizePortableLocator, type CacheEntry } from "@skill-flow/domain";

async function readSmallFile(directory: string, name: string) {
  const file = path.join(directory, name);
  const stat = await fs.lstat(file).catch(() => undefined);
  if (!stat?.isFile() || stat.nlink !== 1 || stat.size > 64 * 1024) return "";
  return fs.readFile(file, "utf8");
}

// An unowned checkout can configure Git helpers. Read hints directly, without invoking Git.
export async function legacyGitEvidence(directory: string): Promise<Pick<CacheEntry, "remote" | "commit">> {
  const git = path.join(directory, ".git");
  if (!(await fs.lstat(git).catch(() => undefined))?.isDirectory()) return {};
  const config = await readSmallFile(git, "config");
  let origin = false;
  let remote: string | undefined;
  for (const line of config.split(/\r?\n/)) {
    if (line.trimStart().startsWith("[")) origin = /^\s*\[remote\s+"origin"\]\s*$/i.test(line);
    const url = origin && /^\s*url\s*=\s*(\S+)\s*$/i.exec(line)?.[1];
    if (!url) continue;
    const safe = sanitizePortableLocator("git", url);
    if (safe.ok) remote = safe.canonicalLocator.replace(/^git@([^:]+):/, "ssh://$1/");
    break;
  }

  let head = (await readSmallFile(git, "HEAD")).trim();
  const branch = /^ref: refs\/heads\/([a-zA-Z0-9_-][a-zA-Z0-9._-]*)$/.exec(head)?.[1];
  if (branch && (await fs.lstat(path.join(git, "refs")).catch(() => undefined))?.isDirectory()) {
    const heads = path.join(git, "refs", "heads");
    if ((await fs.lstat(heads).catch(() => undefined))?.isDirectory()) head = (await readSmallFile(heads, branch)).trim();
  }
  return {
    ...(remote ? { remote } : {}),
    ...(/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/i.test(head) ? { commit: head } : {}),
  };
}
