import { CACHE_GROUPS, type CachePlan } from "@skill-flow/domain/types";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { parseClearCache } from "@skill-flow/shared-types/protocol";
import { CLI_EXIT_CODE } from "../io/exit-codes.js";
import { emitFailure, emitJsonSuccess, printTextWarnings } from "../io/output.js";

export type DoctorOptions = {
  project?: string;
  readonly?: boolean;
  cache?: boolean;
  confirm: string[];
  only: string[];
  yes?: boolean;
  json?: boolean;
};

export async function runCacheDoctor(app: SkillFlowApp, options: DoctorOptions): Promise<void> {
  const output = { command: "doctor", json: options.json };
  const invalid = (message: string) => emitFailure({
    ...output, errors: [{ code: "INVALID_OPTION", message }], exitCode: CLI_EXIT_CODE.USAGE_ERROR,
  });
  if (!options.cache) return invalid("--confirm, --only and --yes require --cache.");
  if (options.project !== undefined) return invalid("--cache cannot be combined with --project.");
  if (options.confirm.length > 1 || options.only.length > 1) {
    return invalid("Provide at most one --confirm digest and one --only group.");
  }
  let clear: ReturnType<typeof parseClearCache> | undefined;
  if (options.yes || options.confirm.length) {
    if (options.readonly) return invalid("--readonly cannot be combined with cache cleanup.");
    if (!options.yes || !options.confirm.length) {
      return emitFailure({
        ...output, exitCode: CLI_EXIT_CODE.GUARDRAIL_BLOCKED,
        errors: [{
          code: "CONFIRMATION_REQUIRED",
          message: "Review 'skill-flow doctor --cache' first. Clearing requires both --confirm <digest> and --yes.",
        }],
      });
    }
    try {
      clear = parseClearCache({ digest: options.confirm[0], groups: options.only.length ? options.only : CACHE_GROUPS });
    } catch (error) {
      return invalid(error instanceof Error ? error.message : String(error));
    }
  } else if (options.only.length) {
    return invalid("--only limits confirmed cleanup. Preview the full plan with --cache.");
  }

  const result = clear ? await app.clearCache(clear.digest, clear.groups) : await app.previewCache();
  if (!result.ok) {
    return emitFailure({
      ...output, data: result.data, errors: result.errors, warnings: result.warnings,
      exitCode: result.errors.some(error => error.code === "PLAN_CHANGED")
        ? CLI_EXIT_CODE.GUARDRAIL_BLOCKED
        : CLI_EXIT_CODE.RUNTIME_ERROR,
    });
  }
  const data = result.data;
  const partial = "failed" in data && (data.skipped > 0 || data.failed > 0);
  if (partial) process.exitCode = CLI_EXIT_CODE.PARTIAL_SUCCESS;
  if (options.json) {
    return emitJsonSuccess({ command: "doctor", data, warnings: result.warnings, meta: partial ? { partial } : undefined });
  }
  if ("entries" in data) {
    printCachePlan(data);
  } else {
    console.log(`Removed ${data.removed} entries (${data.removedBytes} bytes). Skipped ${data.skipped}. Failed ${data.failed}.`);
  }
  printTextWarnings(result.warnings);
}

function terminalText(value: string): string {
  return value.replace(/[\p{Cc}\p{Cf}\u2028\u2029]/gu, c => `\\u{${c.codePointAt(0)!.toString(16)}}`);
}

function printCachePlan(plan: CachePlan): void {
  const reviewBytes = plan.entries.reduce((sum, entry) => sum + (entry.disposition === "review" ? entry.bytes : 0), 0);
  console.log(`Eligible for cleanup: ${plan.eligibleBytes} bytes. Manual review: ${reviewBytes} bytes.`);
  for (const entry of plan.entries) {
    const details = [entry.reason, entry.pid && `PID ${entry.pid}`, entry.modifiedAt, entry.remote, entry.commit, entry.changes];
    console.log(terminalText(`[${entry.disposition}] ${entry.group}  ${entry.bytes} bytes  ${entry.path}  ${details.filter(Boolean).join("  ")}`));
  }
  if (plan.entries.some(entry => entry.group === "legacy")) {
    console.log("Inspect legacy checkouts manually for local changes. Cache cleanup leaves them in place.");
  }
  if (!plan.complete) {
    console.log("The scan is incomplete. Cleanup is disabled until a full preview succeeds.");
  } else if (plan.entries.some(entry => entry.disposition === "eligible")) {
    console.log(`To clear eligible entries, run skill-flow doctor --cache --confirm ${plan.digest} --yes`);
  }
}
