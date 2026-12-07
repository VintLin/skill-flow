# RELEASE v1.7.0

## Summary

v1.7.0 is a major feature release introducing Skill Router context compression with unified token budgeting, zero-network static skill security scanning, project-level Git isolation and Claude Code overrides, protected update checks with backups, managed local skill editing and creation, By-Agent management with List Matrix and bulk operations, and external skill TakeOver with built-in agent strategy overrides.

## Highlights

- **Skill Router & Token Budget**: Compress skill descriptions into a single routed skill for Claude Code and Codex with deterministic `char-estimate-v1` token budgeting and automatic direct fallback for unsupported or shared-directory targets.
- **Local Static Security Scanning**: Inspect skill packages offline for dangerous shell patterns, exfiltration, and privilege escalation before import and inside Detail view.
- **Project Git Isolation & Overrides**: Automatically manage `.git/info/exclude` / `.gitignore` across standard repos and Git worktrees, plus per-project Claude Code `skillOverrides`.
- **Protected Update Checks & Backups**: Preview upstream added/removed skills without mutating state (`check-updates`), guard locally edited skills (`Changed here`), and snapshot to `~/.skillflow/backups/` before overwriting.
- **Inline Local Skill Editing, Creation & Private Notes**: Edit managed local `SKILL.md` inline, scaffold new local skills from the Desktop app, and attach private notes in `desktop.json`.
- **By-Agent Drawer, List Matrix & Bulk Operations**: Inspect effective groups/skills and token estimates per agent, copy configurations A→B (Merge or Replace), toggle between Card and compact List Matrix views, and run multi-select bulk target/tag/update/uninstall actions.
- **External Skill TakeOver & Built-in Strategy Overrides**: Surface newly discovered unmanaged skills in a Home banner with explicit migrate-to-managed, read-only adopt, observe, or hash-bound ignore actions; display `~/.agents/skills` shared-root inheritance notices; and override built-in agent Symlink/Copy strategies with drift protection.

## User-visible changes

- Settings adds Skill Router configuration (enable toggle, router name, token budget) and per-agent built-in Symlink/Copy strategy overrides with lock explanations for copy-only agents.
- Home adds an external skill TakeOver banner, a Card / List Matrix layout toggle, a By-Agent management drawer with A→B copy, a New Local Skill button, and multi-select bulk action controls.
- Detail adds security scan findings badges, inline editing for managed local skills, private notes persisted in `desktop.json`, and upstream update/local-edit indicators.
- CLI adds `router`, `agent-effective-view`, `copy-agent-configuration`, `scan-external-candidates`, `migrate-external-skill`, `check-updates`, and project-scope isolation commands while preserving v2 state schema compatibility.

## Release Artifacts

- `Skill-Flow-arm64.dmg`
- `Skill-Flow-arm64.zip`
- `Skill-Flow-x86_64.dmg`
- `Skill-Flow-x86_64.zip`
- `Skill-Flow-universal.dmg`
- `Skill-Flow-universal.zip`
- `sha256.txt`

These bundles use ad-hoc signing, not Developer ID signing or Apple notarization.

## Verification

- `npm run build && npm test`
- `cd apps/desktop-mac && swift build && swift test`
- `scripts/release/release-github.sh arm64` and `validate-mac-artifacts.sh`
