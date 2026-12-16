# RELEASE v1.8.2

## Summary

v1.8.2 adds explicit CLI support and JSON contract declarations for reading, previewing, setting, and clearing local source private notes shared with the macOS desktop app (`desktop.json`), addressing [#24](https://github.com/VintLin/skill-flow/issues/24).

## Highlights

- **Explicit `skill-flow note` CLI surface**: Added `note get <sourceId>`, `note set <sourceId> (--text <value> | --text-file <file|->)`, and `note clear <sourceId>` addressed strictly by stable `sourceId`.
- **JSON contract & self-discovery**: Declared all three `note` commands in `skill-flow contract --json` (`skill-flow contract --command note --json`) and `skill-flow skill`.
- **Safe preview & concurrent edit protection**: `note get` returns a deterministic `revision` token (`absent` or `sha256:<hex>`). `note set` and `note clear` support `--dry-run` (zero disk writes) and `--expected-revision <revision>` (atomic CAS under `.desktop-workspace.lock`, rejecting concurrent GUI/CLI edits with `NOTE_CONFLICT`).
- **Idempotent & privacy-preserving**: `note set` performs full replacement (never appends) and treats repeated identical text as `unchanged` without rewriting `updatedAt`. Ordinary `list` and `inspect` commands continue to omit private notes by default, and note operations never touch `manifest.json`, `lock.json`, `preferences.json`, or target deployments.
- **Desktop parity**: Shares `~/.skillflow/desktop.json` (schema v2) and `.desktop-workspace.lock` with the macOS desktop app, and reloads private notes during desktop workspace refreshes.

## User-visible changes

- Read a source's local private note and revision token with `skill-flow note get <sourceId> --json`.
- Preview and update notes (including multi-line stdin via `--text-file -`) with `skill-flow note set <sourceId> --text "..." --expected-revision <rev> [--dry-run] --json`.
- Clear notes with `skill-flow note clear <sourceId> --expected-revision <rev> [--dry-run] --json`.
- Notes written by the CLI appear in the macOS desktop app on relaunch or refresh, and edits saved in the GUI are immediately readable from the CLI.

## Release Artifacts

- `Skill-Flow-arm64.dmg`
- `Skill-Flow-arm64.zip`
- `Skill-Flow-x86_64.dmg`
- `Skill-Flow-x86_64.zip`
- `Skill-Flow-universal.dmg`
- `Skill-Flow-universal.zip`
- `sha256.txt`

These bundles use stable Bundle IDs and bundle-level ad-hoc signing, not Developer ID signing or Apple notarization.

## Verification

- `npm run build`
- `npm test`
- `npm run verify:invariants`
- `npm run test:desktop`
- `bash scripts/testing/smoke-desktop-updater.sh`
- GitHub Actions `ci.yml` green on the release commit
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, dmg, zip, sha256, and artifact validation)
- `codesign --verify --deep --strict --verbose=2 "dist/desktop-mac/universal/Skill Flow.app"`
- GitHub Release verification confirms `v1.8.2` and all seven release assets
