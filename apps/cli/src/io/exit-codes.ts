export const CLI_EXIT_CODE = {
  OK: 0,
  RUNTIME_ERROR: 1,
  USAGE_ERROR: 2,
  PARTIAL_SUCCESS: 3,
  GUARDRAIL_BLOCKED: 4,
} as const;

export type CliExitCode = (typeof CLI_EXIT_CODE)[keyof typeof CLI_EXIT_CODE];
