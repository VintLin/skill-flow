export function isInteractiveTty(): boolean {
  return Boolean(process.stdin.isTTY && process.stdout.isTTY);
}

export type TtyGuardrailFailure = {
  code: "NON_INTERACTIVE_REQUIRED" | "TTY_REQUIRED";
  message: string;
  hint: string;
};

export function checkInteractiveTty(
  command: string,
  hint: string,
  kind: "NON_INTERACTIVE_REQUIRED" | "TTY_REQUIRED" = "NON_INTERACTIVE_REQUIRED",
): TtyGuardrailFailure | undefined {
  if (isInteractiveTty()) {
    return undefined;
  }
  return {
    code: kind,
    message:
      kind === "TTY_REQUIRED"
        ? `'skill-flow ${command}' requires an interactive TTY.`
        : `'skill-flow ${command}' cannot open an interactive UI without a TTY.`,
    hint,
  };
}
