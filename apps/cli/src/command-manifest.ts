import packageJson from "../package.json" with { type: "json" };
import { CLI_EXIT_CODE } from "./io/exit-codes.js";

export type CommandEffect = "pure-read" | "cache-read" | "state-write" | "destructive";

export type CliCommandSpec = {
  command: string;
  summary: string;
  effect: CommandEffect;
  supportsJson: boolean;
  supportsDryRun?: boolean;
  requiresYesInNonTty?: boolean;
  requiresTty?: boolean;
  options?: string[];
  notes?: string;
};

export const CLI_COMMAND_MANIFEST: readonly CliCommandSpec[] = [
  {
    command: "skill",
    summary: "Print concise authoritative Agent handbook (Markdown or JSON)",
    effect: "pure-read",
    supportsJson: true,
    options: ["--json"],
  },
  {
    command: "contract",
    summary: "Print machine-readable CLI contract, exit codes, and command metadata",
    effect: "pure-read",
    supportsJson: true,
    options: ["--json", "--command <name>"],
  },
  {
    command: "list",
    summary: "List managed and external skills groups (read-only snapshot in --json mode)",
    effect: "pure-read",
    supportsJson: true,
    options: ["--ids", "--warnings", "--compact", "--status <health>", "--target <id>", "--kind <kind>", "--fields <list>", "--limit <n>", "--json"],
  },
  {
    command: "virtual-group-catalog",
    summary: "List virtual groups, real sources and frozen collections",
    effect: "pure-read", supportsJson: true, options: ["--json"],
  },
  {
    command: "upsert-virtual-group",
    summary: "Create or replace group membership from a JSON payload",
    effect: "state-write", supportsJson: true, options: ["--input <file|->", "--json"],
  },
  {
    command: "assign-to-virtual-group",
    summary: "Move a source or skill to a group from a JSON payload",
    effect: "state-write", supportsJson: true, options: ["--input <file|->", "--json"],
  },
  {
    command: "dissolve-virtual-group",
    summary: "Return members to their original sources without changing deployments",
    effect: "state-write", supportsJson: true, options: ["--json"],
  },
  {
    command: "preview-legacy-collection-upgrade",
    summary: "Preview live references and required Local Copies",
    effect: "pure-read", supportsJson: true, options: ["--json"],
  },
  {
    command: "upgrade-legacy-collection",
    summary: "Upgrade a frozen collection and retire its verified snapshot",
    effect: "state-write", supportsJson: true, options: ["--json"],
  },
  {
    command: "inspect",
    summary: "Inspect one skills group, its skills, bindings, projections, and router status",
    effect: "pure-read",
    supportsJson: true,
    options: ["--project <projectId>", "--target <id>", "--include-paths", "--fields <list>", "--limit <n>", "--json"],
  },
  {
    command: "note get",
    summary: "Read the local private note and revision token for a registered skills group",
    effect: "pure-read",
    supportsJson: true,
    options: ["--json"],
    notes: "Explicit opt-in read of desktop.json private notes. Ordinary list/inspect commands omit private notes by default.",
  },
  {
    command: "note set",
    summary: "Set (replace) the local private note for a registered skills group",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--text <value>", "--text-file <file|->", "--expected-revision <revision>", "--dry-run", "--json"],
    notes: "Idempotent full replacement (never appends). Pass --expected-revision from 'note get' to detect concurrent edits (NOTE_CONFLICT). Never modifies manifest, lock, preferences, or deployments.",
  },
  {
    command: "note clear",
    summary: "Clear the local private note for a registered skills group",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--expected-revision <revision>", "--dry-run", "--json"],
    notes: "Idempotent clear. Pass --expected-revision from 'note get' to detect concurrent edits (NOTE_CONFLICT). Never modifies manifest, lock, preferences, or deployments.",
  },
  {
    command: "find",
    summary: "Search skills across local and remote catalogs (non-TTY requires --json)",
    effect: "cache-read",
    supportsJson: true,
    options: ["--limit <n>", "--installed-only", "--json"],
    notes: "Alias: search. Interactive TUI opens only when TTY and --json is omitted.",
  },
  {
    command: "relocate",
    summary: "Relink a live local source to a directory on this Mac",
    effect: "state-write", supportsJson: true, options: ["--json"],
  },
  {
    command: "sync status",
    summary: "Read sync settings and initialize a stable device ID on first use",
    effect: "state-write", supportsJson: true, options: ["--json"],
  },
  {
    command: "sync export",
    summary: "Export portable intent to a local directory",
    effect: "state-write", supportsJson: true, options: ["--out <dir>", "--json"],
  },
  {
    command: "sync reconcile",
    summary: "Merge a local portable bundle, including explicit uninstall tombstones",
    effect: "state-write", supportsJson: true, supportsDryRun: true,
    options: ["--from <dir>", "--dry-run", "--json"],
    notes: "Desktop coordinates iCloud Drive access with NSFileCoordinator.",
  },
  {
    command: "add",
    summary: "Import and optionally deploy a skill source (non-TTY requires --yes or --all)",
    effect: "state-write",
    supportsJson: true,
    options: ["--local-mode <live|copy>", "--path <subpath>", "--from <catalog>", "--skill <id>", "--agent <target>", "--yes", "--all", "--json"],
  },
  {
    command: "apply",
    summary: "Apply fine-grained skill leaf and target bindings for a skills group",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--draft <file|->", "--skill <leafId>", "--all-skills", "--target <id>", "--clear-targets", "--project <projectId>", "--dry-run", "--json"],
  },
  {
    command: "enable",
    summary: "Enable one or more skills groups on specified or detected targets",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--targets <ids>", "--all-skills", "--dry-run", "--json"],
  },
  {
    command: "disable",
    summary: "Disable one or more skills groups across all targets",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--dry-run", "--json"],
  },
  {
    command: "only",
    summary: "Keep only the listed skills groups enabled and disable all others",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--targets <ids>", "--all-skills", "--dry-run", "--json"],
  },
  {
    command: "import preview",
    summary: "Preview discovered skills from a locator without committing",
    effect: "cache-read",
    supportsJson: true,
    options: ["--security-scan", "--json"],
  },
  {
    command: "import prepare",
    summary: "Stage a source for two-phase import and return preparationId",
    effect: "state-write",
    supportsJson: true,
    options: ["--local-mode <live|copy>", "--json"],
  },
  {
    command: "import commit",
    summary: "Commit a prepared import with explicit skill/target draft (defaults to OFF)",
    effect: "state-write",
    supportsJson: true,
    options: ["--local-mode <live|copy>", "--draft <file|->", "--skill <selector>", "--target <id>", "--name <displayName>", "--project <projectId>", "--ack-security-warnings", "--json"],
  },
  {
    command: "check-updates",
    summary: "Check upstream updates and local edit conflicts without mutating state",
    effect: "cache-read",
    supportsJson: true,
    options: ["--include-external", "--json"],
  },
  {
    command: "update",
    summary: "Update one or all managed skills groups",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--all", "--mode apply-safe", "--archive <required|strict|best-effort>", "--resolutions <file|->", "--dry-run", "--json"],
  },
  {
    command: "doctor",
    summary: "Diagnose state and projections or review cache usage with --cache",
    effect: "state-write",
    supportsJson: true,
    options: ["--readonly", "--project <path>", "--cache", "--confirm <digest>", "--only <metadata|work|results>", "--yes", "--json"],
    notes: "Global doctor prunes missing checkouts. Use --readonly, --project <path>, or --cache for read-only inspection. Cache cleanup requires --cache --confirm <digest> --yes even in a TTY. Use --only to narrow cleanup to one group.",
  },
  {
    command: "security scan",
    summary: "Run local zero-network static security scan on a skill directory",
    effect: "pure-read",
    supportsJson: true,
    options: ["--json"],
  },
  {
    command: "project list",
    summary: "List registered projects and active project scope",
    effect: "pure-read",
    supportsJson: true,
    options: ["--json"],
  },
  {
    command: "project add",
    summary: "Register or update a project directory",
    effect: "state-write",
    supportsJson: true,
    options: ["--id <projectId>", "--title <title>", "--json"],
  },
  {
    command: "project remove",
    summary: "Forget a registered project and clean up its managed projections",
    effect: "destructive",
    supportsJson: true,
    requiresYesInNonTty: true,
    options: ["--yes", "--json"],
  },
  {
    command: "project select",
    summary: "Switch active scope to 'global' or a registered projectId",
    effect: "state-write",
    supportsJson: true,
    options: ["--json"],
  },
  {
    command: "project status",
    summary: "Inspect git isolation, worktrees, and Claude overrides for a project",
    effect: "pure-read",
    supportsJson: true,
    options: ["--project <path>", "--json"],
  },
  {
    command: "project sync",
    summary: "Check, apply, or cleanup project git-exclude isolation",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    requiresYesInNonTty: false,
    options: ["--mode <check|apply|cleanup>", "--dry-run", "--yes", "--json"],
    notes: "--mode cleanup is destructive and requires --yes in non-TTY mode.",
  },
  {
    command: "usage snapshot",
    summary: "Inspect local skill usage telemetry snapshot",
    effect: "pure-read",
    supportsJson: true,
    options: ["--range <7d|30d|90d|all>", "--from <isoDate>", "--to <isoDate>", "--agent <ids>", "--limit <n>", "--json"],
  },
  {
    command: "router status",
    summary: "Inspect Skill Router projection status and token budgets",
    effect: "pure-read",
    supportsJson: true,
    options: ["--target <id>", "--source <sourceId>", "--json"],
  },
  {
    command: "router enable",
    summary: "Enable Skill Router globally or for one target",
    effect: "state-write",
    supportsJson: false,
    options: ["--target <id>"],
  },
  {
    command: "router disable",
    summary: "Disable Skill Router globally or for one target",
    effect: "state-write",
    supportsJson: false,
    options: ["--target <id>"],
  },
  {
    command: "router name",
    summary: "Set Skill Router skill name",
    effect: "state-write",
    supportsJson: false,
  },
  {
    command: "router budget",
    summary: "Set Skill Router description token budget",
    effect: "state-write",
    supportsJson: false,
    options: ["--target <id>"],
  },
  {
    command: "router direct",
    summary: "Keep a specific skill direct at the target root",
    effect: "state-write",
    supportsJson: false,
    options: ["--target <id>"],
  },
  {
    command: "router routed",
    summary: "Route a specific skill through Skill Router",
    effect: "state-write",
    supportsJson: false,
    options: ["--target <id>"],
  },
  {
    command: "agent-effective-view",
    summary: "Inspect effective skills and estimated tokens for one agent",
    effect: "pure-read",
    supportsJson: true,
    options: ["--project <projectId>", "--source <sourceId>", "--json"],
  },
  {
    command: "copy-agent-configuration",
    summary: "Copy skill bindings from one deployment target to another",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--project <projectId>", "--source <sourceId>", "--replace", "--dry-run", "--yes", "--json"],
    notes: "--replace is destructive and requires --yes in non-TTY mode.",
  },
  {
    command: "adopt",
    summary: "Register externally owned skill paths as read-only observed sources",
    effect: "state-write",
    supportsJson: true,
    options: ["--name <displayName>", "--json"],
  },
  {
    command: "external status",
    summary: "Refresh and report status of externally managed skill sources",
    effect: "state-write",
    supportsJson: false,
  },
  {
    command: "external configure",
    summary: "Configure external updater or version probe for an adopted source",
    effect: "state-write",
    supportsJson: false,
  },
  {
    command: "external update",
    summary: "Run configured external updater (requires --confirm-external-update)",
    effect: "state-write",
    supportsJson: false,
    options: ["--confirm-external-update"],
  },
  {
    command: "repair-source",
    summary: "Repair managed source checkout metadata",
    effect: "state-write",
    supportsJson: true,
    options: ["--all", "--json"],
  },
  {
    command: "repair-state",
    summary: "Rebuild source-side state for one or all managed groups",
    effect: "destructive",
    supportsJson: true,
    requiresYesInNonTty: true,
    options: ["--all", "--yes", "--json"],
  },
  {
    command: "repair-targets",
    summary: "Re-project managed targets from manifest and lock state",
    effect: "state-write",
    supportsJson: true,
    options: ["--all", "--json"],
  },
  {
    command: "migrate-state",
    summary: "Inspect or migrate local state directory schema",
    effect: "state-write",
    supportsJson: false,
    supportsDryRun: true,
    options: ["--to <version>", "--dry-run", "--state-root <path>", "--no-backup", "--tolerate-orphans"],
  },
  {
    command: "import-manifest",
    summary: "Validate or apply a batch import manifest file",
    effect: "state-write",
    supportsJson: false,
    supportsDryRun: true,
    options: ["--dry-run", "--apply", "--continue-on-error", "--skip-existing", "--skip-local-missing", "--summary <path>"],
  },
  {
    command: "project-scope-status",
    summary: "Legacy alias for 'project status'",
    effect: "pure-read",
    supportsJson: true,
    options: ["--project <path>", "--json"],
  },
  {
    command: "sync-project-scope",
    summary: "Legacy alias for 'project sync'",
    effect: "state-write",
    supportsJson: true,
    supportsDryRun: true,
    options: ["--mode <check|apply|cleanup>", "--dry-run", "--yes", "--json"],
  },
  {
    command: "uninstall",
    summary: "Remove one or more skills groups and their managed projections",
    effect: "destructive",
    supportsJson: true,
    supportsDryRun: true,
    requiresYesInNonTty: true,
    options: ["--dry-run", "--yes", "--json"],
  },
  {
    command: "remove",
    summary: "Unregister one or more skills groups (alias for uninstall)",
    effect: "destructive",
    supportsJson: true,
    supportsDryRun: true,
    requiresYesInNonTty: true,
    options: ["--dry-run", "--yes", "--json"],
  },
  {
    command: "config",
    summary: "Open interactive Ink configuration TUI (TTY only)",
    effect: "state-write",
    supportsJson: false,
    requiresTty: true,
  },
  {
    command: "bridge",
    summary: "Execute desktop-mac Bridge Protocol 1.0 JSON RPC requests",
    effect: "state-write",
    supportsJson: true,
    options: ["--json", "--request <json>"],
    notes: "Desktop protocol surface. Emits raw BridgeResponse (protocolVersion 1.0), not CliEnvelopeV1.",
  },
];

export function buildCliContractDocument(commandFilter?: string) {
  const commands = commandFilter
    ? CLI_COMMAND_MANIFEST.filter(
        (entry) =>
          entry.command === commandFilter ||
          entry.command.startsWith(`${commandFilter} `),
      )
    : CLI_COMMAND_MANIFEST;

  return {
    schemaVersion: 1,
    cliVersion: packageJson.version,
    bridgeProtocolVersion: "1.0",
    envelope: {
      schemaVersion: 1,
      fields: ["schemaVersion", "ok", "command", "data", "warnings", "errors", "meta"],
      exemptCommands: ["bridge"],
    },
    exitCodes: {
      [CLI_EXIT_CODE.OK]: "Success",
      [CLI_EXIT_CODE.RUNTIME_ERROR]: "Runtime or domain failure (inspect errors[].code)",
      [CLI_EXIT_CODE.USAGE_ERROR]: "Invalid option, unknown field, or non-TTY interactive requirement",
      [CLI_EXIT_CODE.PARTIAL_SUCCESS]: "Partial batch success",
      [CLI_EXIT_CODE.GUARDRAIL_BLOCKED]: "Destructive confirmation (--yes) or safety guardrail required",
    },
    commands,
  };
}

export function buildAgentSkillMarkdown(): string {
  return `# SkillFlow CLI — Agent Handbook (v${packageJson.version})

Operate SkillFlow via first-class CLI commands with \`--json\`. Never edit \`~/.skillflow/\` or agent skill directories directly.

## Core Rules
- **Machine output**: Pass \`--json\` on CLI commands. stdout emits a single \`CliEnvelopeV1\` object (\`{ schemaVersion: 1, ok, command, data, warnings, errors, meta }\`); progress goes to stderr.
- **Non-TTY safety**: Interactive TUI commands (\`config\`, \`find\` without \`--json\`, \`add\` without \`--yes/--all\`) exit immediately with code \`2\` (\`NON_INTERACTIVE_REQUIRED\`).
- **Destructive guardrails**: \`uninstall\`, \`remove\`, \`project remove\`, \`repair-state\`, \`copy-agent-configuration --replace\`, and \`project sync --mode cleanup\` require \`--yes\` in non-TTY mode (otherwise exit code \`4\`, \`CONFIRMATION_REQUIRED\`).
- **True read-only**: Use \`list --compact --json\`, \`inspect <id> --json\`, \`doctor --readonly --json\`, or \`doctor --project <path> --json\`. Plain global \`doctor\` prunes missing checkouts.
- Review cache entries with \`doctor --cache --json\`. Only after approval, use \`doctor --cache --confirm <digest> --yes\` with the preview digest. Legacy checkouts require manual inspection.
- **Low token usage**: Prefer \`--compact\`, \`--limit <n>\`, \`--fields <a,b>\`, and \`--target <id>\` over dumping full lists.
- **Bridge RPC**: \`skill-flow bridge --json\` is reserved for \`desktop-mac\` (Bridge Protocol 1.0 raw \`BridgeResponse\`). Prefer first-class CLI commands below.

## Exit Codes
- \`0\`: Success
- \`1\`: Runtime or domain failure (check \`errors[].code\`)
- \`2\`: Usage error, invalid \`--fields\`, or non-TTY interactive requirement
- \`3\`: Partial success
- \`4\`: Guardrail blocked (missing confirmation or changed cache plan)

## Common Agent Workflows

### 1. Discover & Inspect (Read-only)
\`\`\`bash
skill-flow list --compact --limit 20 --json
skill-flow inspect <sourceId> --limit 30 --json
skill-flow doctor --readonly --json
skill-flow find "<query>" --limit 10 --json
\`\`\`

### 2. Safe Two-Stage Import (Default OFF)
\`\`\`bash
skill-flow import preview <locator> --security-scan --json
skill-flow import prepare <locator> --json
skill-flow import commit <preparationId> --json
\`\`\`
(Pass \`--target claude-code\` only when user asks to deploy immediately.)

### 3. Fine-Grained Skill & Target Binding
\`\`\`bash
skill-flow apply <sourceId> --skill <leafId> --target claude-code --dry-run --json
skill-flow apply <sourceId> --skill <leafId> --target claude-code --json
\`\`\`

### 4. Check & Apply Updates
\`\`\`bash
skill-flow check-updates --json
skill-flow update <sourceId> --dry-run --json
skill-flow update <sourceId> --mode apply-safe --json
\`\`\`

### 5. Project Scope & Isolation
\`\`\`bash
skill-flow project list --json
skill-flow project add /path/to/repo --json
skill-flow project status <projectId> --json
skill-flow project sync <projectId> --dry-run --json
\`\`\`

### 6. Local Private Notes (Opt-In, Local-Only)
\`\`\`bash
skill-flow note get <sourceId> --json
skill-flow note set <sourceId> --text "Upstream only" --expected-revision <rev> --dry-run --json
skill-flow note set <sourceId> --text-file - --expected-revision <rev> --json
skill-flow note clear <sourceId> --expected-revision <rev> --json
\`\`\`

### 7. Destructive Cleanup
\`\`\`bash
skill-flow uninstall <sourceId> --dry-run --json
skill-flow uninstall <sourceId> --yes --json
\`\`\`

### 8. Self-Discovery
\`\`\`bash
skill-flow contract --json
skill-flow contract --command apply --json
\`\`\`
`;
}
