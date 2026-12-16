import fs from "node:fs/promises";
import { CLI_EXIT_CODE } from "./exit-codes.js";
import { emitFailure } from "./output.js";
import { isInteractiveTty } from "./tty.js";

export function requireConfirmation(params: {
  command: string;
  yes?: boolean | undefined;
  json?: boolean | undefined;
  actionSummary: string;
  dryRunHint?: string | undefined;
}): boolean {
  if (params.yes) {
    return true;
  }
  if (isInteractiveTty()) {
    return true;
  }
  const hint = params.dryRunHint
    ? `Run '${params.dryRunHint}' to preview changes, then re-run with --yes.`
    : `Re-run with --yes to confirm ${params.actionSummary}.`;
  emitFailure({
    command: params.command,
    json: params.json,
    errors: [
      {
        code: "CONFIRMATION_REQUIRED",
        message: `Refusing to run destructive command '${params.command}' without --yes in non-interactive mode.`,
        hint,
      },
    ],
    exitCode: CLI_EXIT_CODE.GUARDRAIL_BLOCKED,
  });
  return false;
}

export async function readTextInput(fileOrDash: string): Promise<string> {
  return fileOrDash === "-"
    ? await readStdinText()
    : await fs.readFile(fileOrDash, "utf8");
}

export async function readJsonInput(fileOrDash: string): Promise<unknown> {
  const raw = await readTextInput(fileOrDash);
  return JSON.parse(raw) as unknown;
}

async function readStdinText(): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const chunk of process.stdin) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }
  return Buffer.concat(chunks).toString("utf8");
}

export function collectOption(value: string, previous: string[]): string[] {
  return [...previous, value];
}

export function parseCsvOption(value: string | undefined): string[] | undefined {
  if (!value) return undefined;
  const items = value
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);
  return items.length > 0 ? items : undefined;
}
