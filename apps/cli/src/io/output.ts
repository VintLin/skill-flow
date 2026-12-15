import packageJson from "../../package.json" with { type: "json" };
import { CLI_EXIT_CODE, type CliExitCode } from "./exit-codes.js";

export type CliDiagnosticItem = {
  code: string;
  message: string;
  hint?: string;
};

export type CliEnvelopeMeta = {
  cliVersion: string;
  dryRun?: boolean;
  partial?: boolean;
  truncated?: boolean;
  total?: number;
};

export type CliEnvelopeV1<T = unknown> = {
  schemaVersion: 1;
  ok: boolean;
  command: string;
  data: T | null;
  warnings: CliDiagnosticItem[];
  errors: CliDiagnosticItem[];
  meta: CliEnvelopeMeta;
};

export function normalizeDiagnosticItems(
  items: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined,
  defaultCode: string,
): CliDiagnosticItem[] {
  if (!items || items.length === 0) return [];
  return items.map((item) => {
    if (typeof item === "string") {
      return { code: defaultCode, message: item };
    }
    return {
      code: item.code && item.code.trim().length > 0 ? item.code : defaultCode,
      message: item.message,
      ...(item.hint ? { hint: item.hint } : {}),
    };
  });
}

export function buildCliEnvelope<T>(params: {
  command: string;
  ok: boolean;
  data: T | null;
  warnings?: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined;
  errors?: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined;
  meta?: Omit<CliEnvelopeMeta, "cliVersion"> | undefined;
}): CliEnvelopeV1<T> {
  return {
    schemaVersion: 1,
    ok: params.ok,
    command: params.command,
    data: params.data,
    warnings: normalizeDiagnosticItems(params.warnings, "WARNING"),
    errors: normalizeDiagnosticItems(params.errors, "CLI_ERROR"),
    meta: {
      cliVersion: packageJson.version,
      ...(params.meta ?? {}),
    },
  };
}

export function emitJsonSuccess<T>(params: {
  command: string;
  data: T;
  warnings?: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined;
  meta?: Omit<CliEnvelopeMeta, "cliVersion"> | undefined;
  exitCode?: CliExitCode | undefined;
}): void {
  const envelope = buildCliEnvelope({
    command: params.command,
    ok: true,
    data: params.data,
    warnings: params.warnings,
    errors: [],
    meta: params.meta,
  });
  console.log(JSON.stringify(envelope, null, 2));
  if (params.exitCode !== undefined && params.exitCode !== CLI_EXIT_CODE.OK) {
    process.exitCode = params.exitCode;
  }
}

export function emitJsonFailure(params: {
  command: string;
  errors: ReadonlyArray<{ code?: string; message: string; hint?: string } | string>;
  warnings?: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined;
  data?: unknown;
  meta?: Omit<CliEnvelopeMeta, "cliVersion"> | undefined;
  exitCode?: CliExitCode | undefined;
}): void {
  const envelope = buildCliEnvelope({
    command: params.command,
    ok: false,
    data: params.data ?? null,
    warnings: params.warnings,
    errors: params.errors,
    meta: params.meta,
  });
  console.log(JSON.stringify(envelope, null, 2));
  process.exitCode = params.exitCode ?? CLI_EXIT_CODE.RUNTIME_ERROR;
}

export function emitFailure(params: {
  command: string;
  json?: boolean | undefined;
  errors: ReadonlyArray<{ code?: string; message: string; hint?: string } | string>;
  warnings?: ReadonlyArray<{ code?: string; message: string; hint?: string } | string> | undefined;
  data?: unknown;
  meta?: Omit<CliEnvelopeMeta, "cliVersion"> | undefined;
  exitCode?: CliExitCode | undefined;
}): void {
  if (params.json) {
    emitJsonFailure(params);
    return;
  }
  const normalizedErrors = normalizeDiagnosticItems(params.errors, "CLI_ERROR");
  for (const error of normalizedErrors) {
    console.error(error.message);
    if (error.hint) {
      console.error(`hint: ${error.hint}`);
    }
  }
  const normalizedWarnings = normalizeDiagnosticItems(params.warnings, "WARNING");
  for (const warning of normalizedWarnings) {
    console.warn(`warning: ${warning.message}`);
  }
  process.exitCode = params.exitCode ?? CLI_EXIT_CODE.RUNTIME_ERROR;
}

export function printTextWarnings(
  warnings: ReadonlyArray<{ message: string } | string> | undefined,
): void {
  if (!warnings) return;
  for (const warning of warnings) {
    const message = typeof warning === "string" ? warning : warning.message;
    console.warn(`warning: ${message}`);
  }
}
