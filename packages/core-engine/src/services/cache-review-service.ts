import { createHash, type Hash } from "node:crypto";
import type { BigIntStats } from "node:fs";
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { CACHE_GROUPS, type CacheEntry, type CacheGroup, type CachePlan, type CacheReceipt, type Result } from "@skill-flow/domain/types";
import { expandHomePath, withFileLock } from "@skill-flow/integration/utils/fs";
import { fail, ok } from "@skill-flow/integration/utils/result";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { legacyGitEvidence } from "./cache-git-evidence.js";

const checkName = /^check-([1-9]\d{0,9})-[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
const graceMs = 60 * 60_000;
const planChanged = { code: "PLAN_CHANGED", message: "Cache contents changed. Preview the cache again." };
type CacheNode = { file: string; stat: BigIntStats };
type Removal = { entry: CacheEntry; group: CacheGroup; nodes: CacheNode[] };
type Scan = { plan: CachePlan; removals: Removal[]; realRoot: string };

async function existing(file: string) {
  try {
    return await fs.lstat(file, { bigint: true });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
    throw error;
  }
}

function ownerReason(pid: number) {
  if (pid > 0x7fffffff) return "OWNER_UNKNOWN";
  try {
    process.kill(pid, 0);
    return "OWNER_ACTIVE";
  } catch (error) {
    return (error as NodeJS.ErrnoException).code === "ESRCH" ? undefined : "OWNER_UNKNOWN";
  }
}

function stamp(stat: BigIntStats) {
  return [stat.dev, stat.ino, stat.mode, stat.nlink, stat.size, stat.ctimeNs, stat.mtimeNs].join("/");
}

function pathKey(file: string) {
  return path.resolve(file).normalize().toLowerCase();
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

async function references(state: StateStoreState | undefined, imports: unknown, root: string) {
  const cache = new UpdateCheckCacheStore(root);
  const ids = new Set([...Object.keys(state?.lockFile.sources ?? {}), ...Object.keys(state?.manifest.bindings ?? {})]);
  const paths = new Set<string>();
  for (const source of state?.manifest.sources ?? []) {
    ids.add(source.id);
    paths.add(path.join(root, "source", source.kind, source.id));
  }

  function collect(value: unknown, key: string) {
    if (Array.isArray(value)) {
      for (const item of value) collect(item, key);
    } else if (value && typeof value === "object") {
      for (const [name, item] of Object.entries(value)) collect(item, name);
    } else if (typeof value === "string") {
      if (/sourceIds?$/i.test(key)) ids.add(value);
      if (!/(paths?|locator|canonicalRepo|root|physicalRootKey|cwd|workingDirectory|executable)$/i.test(key)) return;
      const file = value.startsWith("file:") ? fileURLToPath(value) : expandHomePath(value);
      if (path.isAbsolute(file)) paths.add(file);
    }
  }
  collect([state, imports], "");
  const locations = new Set<string>();
  for (const file of paths) {
    locations.add(pathKey(file));
    let parent = file;
    while (true) {
      try {
        const resolved = await fs.realpath(parent);
        locations.add(pathKey(path.join(resolved, path.relative(parent, file))));
        break;
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "ENOENT" || parent === path.dirname(parent)) throw error;
        parent = path.dirname(parent);
      }
    }
  }
  for (const id of ids) locations.add(pathKey(path.join(root, "source", "git", id)));
  const current = new Set([...ids].map(id => pathKey(cache.getPath(id))));
  return {
    overlaps(file: string) {
      const key = pathKey(file);
      for (const ref of locations) {
        if (ref === key || ref.startsWith(key + path.sep) || key.startsWith(ref + path.sep)) return true;
      }
      return false;
    },
    async resultReason(file: string) {
      if (current.has(pathKey(file))) return "CURRENT_RESULT";
      if (!state) return "UNKNOWN_RESULT";
      const raw = await fs.readFile(file, "utf8");
      let result: unknown;
      try {
        result = JSON.parse(raw);
      } catch {
        return "UNKNOWN_RESULT";
      }
      if (!isRecord(result) || !Array.isArray(result.items) || result.items.length !== 1) return "UNKNOWN_RESULT";
      const item: unknown = result.items[0];
      const valid = isRecord(item) && Array.isArray(result.warnings) && typeof result.status === "string"
        && ["up-to-date", "updates-available", "partial", "failed"].includes(result.status)
        && typeof result.checkedAt === "string" && Number.isFinite(Date.parse(result.checkedAt))
        && item.checkedAt === result.checkedAt && typeof item.sourceId === "string" && item.sourceId.trim()
        && typeof item.status === "string"
        && ["up-to-date", "update-available", "changed-here", "upstream-removed", "check-failed", "unsupported"].includes(item.status)
        && [item.added, item.removed, item.changed, item.localChanges, item.affectedProjections, item.diagnostics].every(Array.isArray)
        && cache.getPath(item.sourceId) === file;
      return valid ? "OBSOLETE_RESULT" : "UNKNOWN_RESULT";
    },
  };
}

async function snapshotTree(entry: CacheEntry, stat: BigIntStats, device: bigint | undefined, hash: Hash) {
  const nodes: CacheNode[] = [];
  let unsafe = false;
  async function visit(child: string, info: BigIntStats) {
    hash.update(JSON.stringify([child, stamp(info)]));
    if (info.dev !== device || (!info.isDirectory() && (!info.isFile() || info.nlink !== 1n))) {
      unsafe = true;
      return;
    }
    if (info.isDirectory()) {
      const names = (await fs.readdir(child)).sort();
      const gitDir = path.basename(child).toLowerCase() === ".git";
      if ((gitDir && (names.includes("worktrees") || names.includes("commondir")))
          || (!gitDir && names.includes("HEAD") && names.includes("objects") && names.includes("refs"))) {
        entry.reason = "REFERENCED";
      }
      for (const name of names) {
        const nested = path.join(child, name);
        await visit(nested, await fs.lstat(nested, { bigint: true }));
      }
      if (stamp(await fs.lstat(child, { bigint: true })) !== stamp(info)) throw new Error("Directory changed");
    } else {
      if (path.basename(child).toLowerCase() === ".git") entry.reason = "REFERENCED";
      entry.bytes += Number(info.size);
    }
    if (entry.group !== "legacy" && entry.group !== "git-objects") nodes.push({ file: child, stat: info });
  }
  await visit(entry.path, stat);
  return unsafe ? undefined : nodes;
}

async function scan(store: StateStore): Promise<Result<Scan>> {
  const root = store.rootPath;
  const entries: CacheEntry[] = [];
  const removals: Removal[] = [];
  const hash = createHash("sha256").update(root);
  let realRoot = root;
  try {
    const base = await existing(root);
    if (base && !base.isDirectory()) throw new Error("Invalid state root");
    if (base) {
      realRoot = await fs.realpath(root);
      hash.update(JSON.stringify([realRoot, String(base.dev), String(base.ino)]));
    }
    async function directory(parent: string, name: string) {
      const file = path.join(parent, name);
      const stat = await existing(file);
      if (stat && (!stat.isDirectory() || stat.dev !== base?.dev)) throw new Error("Redirected cache path");
      if (stat) hash.update(JSON.stringify([file, String(stat.dev), String(stat.ino)]));
      return file;
    }
    const recovery = await directory(root, "recovery");
    if (await existing(path.join(recovery, "active.json"))) {
      return fail({ code: "RECOVERY_REQUIRED", message: "Complete recovery before reviewing the cache." });
    }
    const catalog = await directory(root, "catalog");
    const checks = await directory(catalog, "update-checks");
    const work = await directory(checks, "work");
    const git = await directory(await directory(root, "source"), "git");
    const importsFile = path.join(catalog, "import-preparations.json");
    for (const file of [store.manifestPath, store.lockPath, store.collectionsPath, store.preferencesPath, importsFile]) {
      const stat = await existing(file);
      if (stat && (!stat.isFile() || stat.nlink !== 1n || stat.dev !== base?.dev)) throw new Error("Invalid state file");
      if (stat) hash.update(JSON.stringify([file, stamp(stat)]));
    }
    const state = await store.readStateReadonly();
    const imports = await existing(importsFile) ? JSON.parse(await fs.readFile(importsFile, "utf8")) : undefined;
    if (imports !== undefined && (!isRecord(imports) || !isRecord(imports.records))) throw new Error("Invalid imports");
    const refs = await references(state, imports, root);
    hash.update(JSON.stringify([state, imports]));

    async function inspect(file: string, group: CacheEntry["group"], pid?: number) {
      const stat = await existing(file);
      if (!stat) return;
      const folder = group !== "metadata" && group !== "results";
      const entry: CacheEntry = {
        group, path: file, bytes: 0, disposition: "protected", reason: "UNSAFE_PATH",
        modifiedAt: stat.mtime.toISOString(), ...(pid === undefined ? {} : { pid }),
      };
      entries.push(entry);
      if (folder ? !stat.isDirectory() : !stat.isFile()) return;
      const nodes = await snapshotTree(entry, stat, base?.dev, hash);
      if (!nodes || entry.reason === "REFERENCED") return;
      if (group === "git-objects") {
        entry.reason = "GIT_OBJECTS";
        return;
      }
      if (refs.overlaps(file) || refs.overlaps(path.join(realRoot, path.relative(root, file)))) {
        entry.reason = "REFERENCED";
        return;
      }
      if (pid !== undefined) {
        const reason = ownerReason(pid) ?? (Number(stat.mtimeMs) > Date.now() - graceMs ? "RECENT_WORK" : undefined);
        if (reason) {
          entry.reason = reason;
          return;
        }
      }
      if (group === "legacy") {
        Object.assign(entry, await legacyGitEvidence(file));
        entry.disposition = "review";
        entry.reason = "LEGACY_CHECK";
        return;
      }
      entry.reason = group === "results" ? await refs.resultReason(file) : group === "work" ? "EXPIRED_WORK" : "METADATA";
      if (group === "results" && entry.reason !== "OBSOLETE_RESULT") return;
      entry.disposition = "eligible";
      removals.push({ entry, group, nodes });
    }

    for (const name of ["source-metadata.json", "import-data.json"]) await inspect(path.join(catalog, name), "metadata");
    await inspect(path.join(checks, "git-objects"), "git-objects");
    if (await existing(checks)) {
      for (const name of (await fs.readdir(checks)).sort()) {
        if (name.endsWith(".json")) await inspect(path.join(checks, name), "results");
      }
    }
    for (const [dir, group] of [[work, "work"], [git, "legacy"]] as const) {
      if (!await existing(dir)) continue;
      for (const name of (await fs.readdir(dir)).sort()) {
        if (group === "legacy" && !name.startsWith(".")) continue;
        const match = checkName.exec(group === "legacy" ? name.slice(1) : name);
        if (match) await inspect(path.join(dir, name), group, Number(match[1]));
      }
    }
    const digest = hash.update(JSON.stringify(entries)).digest("hex");
    const eligibleBytes = removals.reduce((total, item) => total + item.entry.bytes, 0);
    return ok({ plan: { entries, digest, complete: true, eligibleBytes }, removals, realRoot });
  } catch {
    for (const entry of entries) {
      entry.disposition = "protected";
      entry.reason = "INCOMPLETE_SCAN";
    }
    return ok({ plan: { entries, digest: "", complete: false, eligibleBytes: 0 }, removals: [], realRoot });
  }
}

export async function previewCache(store: StateStore): Promise<Result<CachePlan>> {
  const result = await scan(store);
  return result.ok ? ok(result.data.plan) : fail(result.errors);
}

async function removeEntry({ entry, nodes }: Removal, root: string, realRoot: string) {
  for (let index = nodes.length - 1; index >= 0; index--) {
    const { file, stat } = nodes[index]!;
    const current = await existing(file);
    if (!current || stamp(current) !== stamp(stat)) return false;
  }
  if (entry.pid !== undefined && ownerReason(entry.pid)) return false;

  for (const { file, stat } of nodes) {
    const parent = path.dirname(file);
    if (await fs.realpath(parent) !== path.join(realRoot, path.relative(root, parent))) throw new Error("Redirected parent");
    const current = await fs.lstat(file, { bigint: true });
    if (stat.isDirectory()) {
      if (current.dev !== stat.dev || current.ino !== stat.ino || !current.isDirectory()) throw new Error("Changed directory");
      await fs.rmdir(file);
    } else {
      if (stamp(current) !== stamp(stat)) throw new Error("Changed file");
      await fs.unlink(file);
    }
  }
  return true;
}

export async function clearCache(store: StateStore, digest: string, groups: CacheGroup[]): Promise<Result<CacheReceipt>> {
  if (!Array.isArray(groups) || !groups.length || groups.some(group => !CACHE_GROUPS.includes(group))) {
    return fail({ code: "INVALID_ARGUMENT", message: "Select cache groups to clear." });
  }
  const root = store.rootPath;
  const lock = path.join(root, ".mutation.lock");
  try {
    if (!digest || !(await existing(root))?.isDirectory()) return fail(planChanged);
    if (await existing(lock)) return fail({ code: "CACHE_BUSY", message: "Another operation holds the state lock." });
    return await withFileLock<Result<CacheReceipt>>(lock, async () => {
      const result = await scan(store);
      if (!result.ok) return fail(result.errors);
      const { plan, removals, realRoot } = result.data;
      if (!plan.complete || plan.digest !== digest) return fail(planChanged);
      const receipt: CacheReceipt = { removed: 0, removedBytes: 0, skipped: 0, failed: 0 };
      for (const item of removals) {
        if (!groups.includes(item.group)) continue;
        try {
          if (await removeEntry(item, root, realRoot)) {
            receipt.removed++;
            receipt.removedBytes += item.entry.bytes;
          } else {
            receipt.skipped++;
          }
        } catch {
          receipt.failed++;
        }
      }
      return ok(receipt);
    });
  } catch {
    return fail({ code: "CACHE_CLEAR_FAILED", message: "Could not acquire or release the cache cleanup lock." });
  }
}
