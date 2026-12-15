---
name: edit-skill
description: Use when the user asks an AI agent to inspect, import, enable, disable, deploy, update, repair, migrate, or uninstall Skill Flow skill groups through the skill-flow CLI.
---

# Skill Flow

## Overview

Operate Skill Flow through its first-class CLI with `--json`. Never edit `~/.skillflow`, target skill directories, manifests, locks, or source checkouts directly.

## Core Rules

- **Start with self-discovery**: Run `skill-flow skill` for the concise handbook or `skill-flow contract --json [--command <name>]` for exact commands, options, effect labels, and exit codes.
- **Prefer first-class CLI with `--json`**: All CLI commands emit a single `CliEnvelopeV1` JSON object (`{ schemaVersion: 1, ok, command, data, warnings, errors, meta }`) on stdout; progress goes to stderr. Reserve `skill-flow bridge --json` for `desktop-mac` Bridge Protocol 1.0 debugging.
- **Inspect before mutating**: Run `list --compact --json`, `inspect <sourceId> --json`, `doctor --readonly --json`, or `import preview <locator> --json` first.
- **Control token usage**: Always use `--compact`, `--limit <n>`, `--fields <a,b>`, or `--target <id>` when querying large lists.
- **Default imports to OFF**: `import commit` defaults `enabledTargets` to `[]` unless `--target <id>` is explicitly passed.
- **Preview & confirm destructive writes**: Run `--dry-run --json` before destructive operations; non-TTY destructive commands require `--yes` (otherwise exit code `4`, `CONFIRMATION_REQUIRED`).
- **Non-TTY safety**: Interactive TUI commands (`config`, `find` without `--json`, `add` without `--yes/--all`) exit immediately with code `2` (`NON_INTERACTIVE_REQUIRED`).

## Safety Levels

| Level | Operations | Rule |
| --- | --- | --- |
| Pure Read-only | `skill`, `contract`, `list --json`, `inspect`, `doctor --readonly`, `doctor --project <path>`, `security scan`, `project list`, `project status`, `usage snapshot`, `agent-effective-view`, `router status` | Execute directly without side effects. |
| Cache / Network Read | `find --json`, `check-updates`, `import preview` | Does not modify authority state or projections; may read/write rebuildable cache. |
| Normal Mutation | `add --yes`, `apply`, `enable`, `disable`, `only`, `import prepare`, `import commit`, `update`, `project add/select`, `project sync --mode apply`, `router ...`, plain global `doctor` | Summarize impact (prefer `--dry-run` first when available); proceed if requested. |
| Destructive / High-risk | `uninstall`, `remove`, `project remove`, `repair-state`, `copy-agent-configuration --replace`, `project sync --mode cleanup`, non-dry-run `migrate-state` | Run `--dry-run` first, confirm exact ids and scope with the user, then pass `--yes`. |

## Common Tasks

| User asks | Do |
| --- | --- |
| "What groups do I have?" | `skill-flow list --compact --limit 20 --json` |
| "Inspect one group's skills" | `skill-flow inspect <sourceId> --limit 30 --json` |
| "Search for a skill" | `skill-flow find "<query>" --limit 10 --json` |
| "Import this repo, keep skills off" | `skill-flow import preview <locator> --security-scan --json`, then `import prepare` + `import commit <preparationId> --json` |
| "Turn specific skills on for Codex" | `skill-flow apply <sourceId> --skill <leafId> --target codex --dry-run --json`, then without `--dry-run` |
| "Check & apply safe updates" | `skill-flow check-updates --json`, then `skill-flow update <sourceId> --mode apply-safe --json` |
| "Check health without touching disk" | `skill-flow doctor --readonly --json` (or `doctor --project <path> --json`) |
| "Remove this group" | `skill-flow uninstall <sourceId> --dry-run --json`, confirm with user, then `skill-flow uninstall <sourceId> --yes --json` |

## Exit Codes

- `0`: Success
- `1`: Runtime or domain failure (inspect `errors[].code`)
- `2`: Usage error, unknown `--fields`, or non-TTY interactive requirement
- `3`: Partial batch success
- `4`: Guardrail blocked (`--yes` required)
