import fs from "node:fs/promises";
import path from "node:path";
import type { Command } from "commander";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { readPortableBundle, writePortableBundle } from "@skill-flow/storage/sync-state-store";
import { parsePortableBundle, serializePortableBundle } from "@skill-flow/storage/portable-bundle-files";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";

const localOnly = "Use a local directory. Desktop owns coordinated iCloud Drive access via NSFileCoordinator.";

async function localDirectory(input: string): Promise<string> {
  const directory = path.resolve(input);
  let parent = directory;
  while (true) {
    try {
      const real = await fs.realpath(parent);
      if (/(^|\/)Library\/Mobile Documents(\/|$)/.test(real)) throw new Error(localOnly);
      break;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT" || path.dirname(parent) === parent) throw error;
      parent = path.dirname(parent);
    }
  }
  for (const name of ["sources", "bindings"]) {
    const stats = await fs.lstat(path.join(directory, name)).catch(error => {
      if (error.code !== "ENOENT") throw error;
      return undefined;
    });
    if (stats?.isSymbolicLink()) throw new Error("Bundle directories cannot be symbolic links.");
  }
  return directory;
}

async function run(command: string, json: boolean | undefined, action: () => Promise<void>) {
  try {
    await action();
  } catch (error) {
    emitFailure({ command, json, exitCode: CLI_EXIT_CODE.RUNTIME_ERROR,
      errors: [{ code: command === "relocate" ? "RELOCATE_FAILED" : "PORTABLE_SYNC_FAILED", message: error instanceof Error ? error.message : String(error) }] });
  }
}

export function registerSyncCommands(program: Command, getApp: () => SkillFlowApp) {
  const sync = program.command("sync").description("Exchange portable intent. " + localOnly);
  sync.command("status").description("Show local portable sync status")
    .option("--json", "Print structured JSON envelope")
    .action(({ json }) => run("sync status", json, async () => {
      const data = await getApp().getPortableSyncStatus();
      if (json) emitJsonSuccess({ command: "sync status", data });
      else console.log(`${data.enabled ? "Enabled" : "Disabled"}  ${data.deviceId}  revision ${data.lastSyncedRevision}  ${data.lastSyncedAt ?? "Never synced"}`);
    }));

  sync.command("export").description("Write a split-file portable bundle. " + localOnly)
    .requiredOption("--out <dir>", "Destination bundle directory")
    .option("--json", "Print structured JSON envelope")
    .action(({ out, json }) => run("sync export", json, async () => {
      const directory = await localDirectory(out);
      // A bundle owns preferences.json and prunes stale entity files. Never overwrite an authority root.
      const existing: string[] = await fs.readdir(directory).catch(error => {
        if (error.code !== "ENOENT") throw error;
        return [];
      });
      if (existing.includes("manifest.json") || existing.includes("lock.json")
        || (existing.some(name => ["preferences.json", "tombstones.json", "sources", "bindings", "manifest-meta.json"].includes(name))
          && !(await readPortableBundle(directory)))) {
        throw new Error("Choose a dedicated export directory or an existing portable bundle.");
      }
      const { contentDigest, revision, files } = await getApp().exportPortableSyncBundle();
      await writePortableBundle(directory, parsePortableBundle(files));
      if (json) emitJsonSuccess({ command: "sync export", data: { directory, contentDigest, revision } });
      else console.log(`Exported revision ${revision} to ${directory} (${contentDigest})`);
    }));

  sync.command("reconcile").description("Apply portable intent, including explicit removals. " + localOnly)
    .requiredOption("--from <dir>", "Source bundle directory")
    .option("--dry-run", "Preview the merge without changing local state")
    .option("--json", "Print structured JSON envelope")
    .action(({ from, dryRun = false, json }) => run("sync reconcile", json, async () => {
      const envelope = await readPortableBundle(await localDirectory(from));
      if (!envelope) throw new Error("Missing manifest-meta.json.");
      const app = getApp();
      const data = await app.reconcilePortableSyncBundle(serializePortableBundle(envelope), { dryRun });
      if (!dryRun) await app.confirmPortableSyncCommit({ expectedDigest: data.mergedContentDigest, revision: data.revision });
      if (json) emitJsonSuccess({ command: "sync reconcile", data, warnings: data.warnings, meta: { dryRun } });
      else {
        console.log((dryRun ? "Preview  " : "") + data.summary);
        printTextWarnings(data.warnings);
      }
    }));

  program.command("relocate <sourceId> <newPath>").description("Relink a live local source on this Mac")
    .option("--json", "Print structured JSON envelope")
    .action((sourceId: string, newPath: string, { json }) => run("relocate", json, async () => {
      const result = await getApp().relocateLocalSource(sourceId, newPath);
      if (!result.ok) return emitFailure({ command: "relocate", json, warnings: result.warnings,
        errors: result.errors, exitCode: CLI_EXIT_CODE.RUNTIME_ERROR });
      if (json) emitJsonSuccess({ command: "relocate", data: result.data, warnings: result.warnings });
      else {
        console.log(`${sourceId} linked to ${result.data.localPath}`);
        printTextWarnings(result.warnings);
      }
    }));
}
