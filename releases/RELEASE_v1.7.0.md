# RELEASE v1.7.0

## Summary

v1.7.0 is a major feature and UX release introducing Skill Router context compression with unified token budgeting, high-precision zero-network static skill security scanning (`skillscan-ts-v3`), project-level Git isolation and Claude Code overrides, protected update checks with backups, managed local skill editing and creation, private group/skill notes surfaced on Home cards and Detail, unified Local Discovery in Import, streamlined A→B agent configuration sync, and a reorganized 5-section Settings experience with native macOS Login at Launch.

## Highlights

- **Skill Router & Token Budget**: Compress skill descriptions into a single routed skill for Claude Code and Codex with deterministic `char-estimate-v1` token budgeting and automatic direct fallback for unsupported or shared-directory targets.
- **High-Precision Local Static Security Scanning (`skillscan-ts-v3`)**: Inspect skill packages offline for hidden prompt injection, credential harvesting, environment dumps, remote pipe-to-shell execution, telemetry SDKs, and compiled binaries before import and inside Detail view, cleanly separating actionable `warning` badges from informational `note` findings.
- **Project Git Isolation & Overrides**: Automatically manage `.git/info/exclude` / `.gitignore` across standard repos and Git worktrees, add sidebar project management with per-project enabled counts, and support per-project Claude Code `skillOverrides`.
- **Protected Update Checks & Backups**: Preview upstream added/removed skills without mutating state (`check-updates`), guard locally edited skills (`Changed here`), and snapshot to `~/.skillflow/backups/` before overwriting.
- **Inline Local Skill Editing, Creation & Private Notes**: Edit managed local `SKILL.md` inline, scaffold new local skills from the Desktop app, and attach private group/skill notes persisted in `desktop.json`—with uniform Home Group Card preview slots, Detail resizable note editors, sidebar skill note indicators, and live Home search sync.
- **Unified Local Discovery & Streamlined Agent Sync**: Discover unmanaged local skills directly in Import with unified equal-height cards, relocated backup and duplicate filtering, and explicit adopt/link/ignore actions; inspect effective per-agent skills and copy configurations A→B (Merge or Replace) via a compact 3-layer sync dialog.
- **Reorganized Settings & Desktop Polish**: Consolidated Settings into 5 sections with global Symlink/Copy deployment strategy and real `SMAppService.mainApp` Login at Launch; upgraded Group Card status badges with semantic tinted capsules, hover popovers, and click-to-inspect; clamped Home layout to viewport; and hid vertical scroll indicators across main window screens.

## User-visible changes

- **Home**: Group Cards now show semantic status badges with hover popovers, display group private notes in a uniform slot below the stats row with full-text hover tooltips, surface skill note indicators on chips, clamp cleanly to viewport width, and hide vertical scrollbars across main window views.
- **Import**: Local Discovery uses unified equal-height cards with side-by-side Adopt / Link / Ignore actions, skips relocated `-external` backups and identical duplicate copies on rescan, and filters security review popovers/dialogs to actionable warnings.
- **Detail**: Adds a borderless resizable Group/Skill Note editor, collapsible Security Review section distinguishing warnings from informational notes, inline `SKILL.md` editing for managed local skills, and skill note indicators in the sidebar list.
- **Settings**: Reorganized into 5 sections (`Appearance & Display`, `Agent Management`, `Skill Sync & Updates`, `Context Saving`, `App & Maintenance`), adds global Symlink/Copy deployment mode and Skill Router token budget controls, and wires Login at Launch to `SMAppService`.
- **CLI**: Adds `router`, `agent-effective-view`, `copy-agent-configuration`, `scan-external-candidates`, `migrate-external-skill`, `check-updates`, `inspect-skill-security`, and project-scope isolation commands while preserving v2 state schema compatibility.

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
- `cd apps/desktop-mac && swift test`
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, zip, sha256, and artifact validation)
- `codesign --verify --deep --strict --verbose=2 "dist/desktop-mac/universal/Skill Flow.app"`
- Live GitHub release asset and checksum verification
