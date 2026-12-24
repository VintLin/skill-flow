# RELEASE v1.8.3

## Summary

v1.8.3 fixes manual project display names reverting to directory basenames after workspace refreshes or restarts ([#25](https://github.com/VintLin/skill-flow/pull/25)), aligns macOS desktop project title clearing with the registry, and preserves manual project metadata during v1-to-v2 state migration.

## Highlights

- **Preserve manual project titles across refreshes**: `normalizeRecentProjects` now retains `isManual` and trimmed non-empty `customTitle`, preventing rediscovery from overwriting user-defined project names.
- **Clean title clearing in registry and desktop UI**: Clearing a project title omits `customTitle` and falls back to the folder name dynamically instead of persisting the folder name as a custom title. The macOS project editor (`ProjectEditorDraft.validated()`) and folder picker no longer backfill the folder basename into the custom title field.
- **Migration parity**: `StateMigrationService` now preserves `isManual` and trimmed `customTitle` when migrating v1 `recentProjects`.
- **Regression coverage**: Added end-to-end bridge, registry, state migration, and macOS desktop project editor validation tests.

## User-visible changes

- Renaming a discovered project in SkillFlow now persists across refreshes, rediscovery, and app restarts.
- Clearing a project's display name in the macOS project editor restores the folder name as the default label while keeping the project manually registered.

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
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, dmg, zip, sha256, and artifact validation)
- GitHub Release `v1.8.3` and npm OIDC Trusted Publishing (`skill-flow@1.8.3`)
