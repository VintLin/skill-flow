import fs from "node:fs/promises";
import path from "node:path";
import type { DeploymentAction, DeploymentPlan, Result, Warning } from "@skill-flow/domain/types";
import type { StateStore, StateStoreState } from "@skill-flow/storage/state-store";
import type { DeploymentApplyInput, DeploymentReconciler } from "./deployment-reconciler.js";
import { hashDirectory, isPathInside } from "@skill-flow/integration/utils/fs";
import { fail, ok } from "@skill-flow/integration/utils/result";

export type GroupBatch = Omit<DeploymentApplyInput, "actions" | "lockFile"> & { plan: DeploymentPlan };

async function verifyAction(action: DeploymentAction) {
  if (action.kind === "remove") return;
  const valid = action.strategy === "symlink"
    ? await fs.realpath(action.targetPath) === await fs.realpath(action.sourcePath)
    : await hashDirectory(action.targetPath, { symlinkPolicy: "preserve-safe" }) === action.contentHash;
  if (!valid) throw new Error(`Failed to verify deployment at ${action.targetPath}.`);
}

// All scopes share one authority transaction. Back up only the filesystem entries
// that the applier can change, preserving symlinks without following their targets.
export async function commitGroupDeployment(
  store: StateStore, reconciler: DeploymentReconciler, state: StateStoreState,
  batches: GroupBatch[], finalize?: () => void,
): Promise<Result<DeploymentAction[]>> {
  const actions = batches.flatMap(batch => batch.plan.actions);
  const blocked = actions.find(action => action.kind === "blocked");
  if (blocked) return fail({ code: "DEPLOYMENT_BLOCKED", message: blocked.reason ?? blocked.targetPath });
  const paths = new Set<string>();
  for (const batch of batches) {
    const roots = new Map<string, string>();
    for (const action of batch.plan.actions) {
      if (action.kind === "noop") continue;
      const adapter = batch.adapters.find(item => item.target === action.target);
      if (!adapter) return fail({ code: "TARGET_NOT_FOUND", message: action.target });
      const root = roots.get(action.target) ?? batch.trustedTargetRoots?.[action.target] ?? (await adapter.detect()).rootPath;
      roots.set(action.target, root);
      // Validate before snapshotting. An invalid plan must never enter the rollback path.
      for (const file of [action.targetPath, action.previousTargetPath, action.relocateExternalToTargetPath]) {
        if (!file) continue;
        if (!isPathInside(root, file)) {
          return fail({ code: "INVALID_TARGET_PATH", message: `Path outside target root: ${file}` });
        }
        paths.add(file);
      }
    }
    if (!batch.routerPlan) continue;
    for (const projection of [...(state.lockFile.routerProjections ?? []), ...batch.routerPlan.projections]) {
      paths.add(projection.routerPath);
      for (const file of [...projection.stubPaths, ...projection.commandPaths]) paths.add(file);
      for (const rule of projection.readRules) paths.add(rule.filePath);
    }
  }
  const backup = await fs.mkdtemp(path.join(store.rootPath, ".group-backup-"));
  const saved = new Map<string, string | null>();
  const warnings: Warning[] = [];
  let applying = false;
  let retainBackup = false;
  try {
    for (const file of paths) {
      const exists = await fs.lstat(file).catch(error => {
        if (error.code !== "ENOENT") throw error;
        return null;
      });
      const copy = path.join(backup, String(saved.size));
      if (exists) await fs.cp(file, copy, { recursive: true, verbatimSymlinks: true });
      saved.set(file, exists ? copy : null);
    }
    applying = true;
    for (const { plan, ...input } of batches) {
      const result = await reconciler.apply({ ...input, lockFile: state.lockFile, actions: plan.actions });
      warnings.push(...plan.warnings, ...result.warnings);
      if (!result.ok) throw new Error(result.errors.map(error => error.message).join(", "));
      const routerFailure = result.warnings.find(warning => warning.code === "ROUTER_APPLY_FAILED");
      if (routerFailure) throw new Error(routerFailure.message);
      for (const action of plan.actions) await verifyAction(action);
      for (const router of input.routerPlan?.projections ?? []) {
        for (const skill of router.routedSkills) await fs.access(path.join(skill.projectedPath, "SKILL.md"));
      }
    }
    finalize?.();
    await store.writeState(state);
    return ok(actions, warnings);
  } catch (error) {
    if (applying) {
      for (const [file, copy] of [...saved].reverse()) {
        try {
          await fs.rm(file, { recursive: true, force: true });
          if (copy) await fs.cp(copy, file, { recursive: true, verbatimSymlinks: true });
        } catch (restoreError) {
          retainBackup = true;
          warnings.push({ code: "GROUP_RESTORE_FAILED", message: `${restoreError}. Backup retained at ${backup}` });
        }
      }
    }
    return fail({ code: "GROUP_DEPLOYMENT_FAILED", message: String(error) }, warnings);
  } finally {
    if (!retainBackup) await fs.rm(backup, { recursive: true, force: true }).catch(() => undefined);
  }
}
