# RELEASE v1.10.3

## Summary

v1.10.3 eliminates data-loss risks when removing managed local skills, unifies remove confirmation across Home, Menu Bar, and Detail views with explicit file disposition choices, and fixes the `import.rec...` raw localization key leak on locally imported group tags.

## Highlights

- **Fail-Closed Local Removal Protection**: Removing any managed local skill now archives its latest edited checkout into `~/.skillflow/backups` with `reason: "pre-remove"`, `retentionClass: "pinned"`, and post-copy hash verification before touching any target projection or state; if backup fails, removal aborts cleanly.
- **Explicit Removal Dispositions & Unified Confirmation UI**: Introduced `SourceRemovalDisposition` (`backup`, `restore-original`, `trash`), `resolveSourceCapabilities`, and `planSourceMutation` `removalPlans`. Home, Menu Bar, and Detail views now share a single `AppTheme`-styled `SourceDeleteConfirmationDialog` showing the exact source path/repo and disposition options, paired with accurate post-uninstall toast feedback.
- **Projection & Git-Conversion Safety**: Pre-removal checks refuse deleting symlinks repointed outside managed checkouts, preserve locally edited copy targets or user-replaced directories, and restore original local sources and projections if a local-to-Git conversion fails during deployment.
- **Group Tag Localization & Provenance Hygiene**: Added `import.recommendation.tag.local-imported` localizations (`en`, `zh-Hans`, `ja`), added unknown-`tagId` fallback to `GroupTagController.displayTitle`, and stopped Local Scan from injecting `"local-imported"` into user `groupTags` by default.

## User-visible changes

- Removing a managed local skill in Home, Menu Bar, or Detail now opens a unified confirmation card displaying the source path and lets you choose between keeping a backup (recommended), restoring the original standalone folder, or moving files to Trash.
- Post-removal toasts clearly state whether local files were backed up, restored to their original folder, or moved to Trash.
- Locally imported groups (such as `gemini-app`) no longer display truncated raw keys like `import.rec...`, and newly imported local skills no longer occupy user tag slots with default system tags.

## Release Artifacts

- `Skill-Flow-arm64.dmg`
- `Skill-Flow-arm64.zip`
- `Skill-Flow-x86_64.dmg`
- `Skill-Flow-x86_64.zip`
- `Skill-Flow-universal.dmg`
- `Skill-Flow-universal.zip`
- `sha256.txt`

## Verification

- `npm run build`
- `npm run verify:invariants`
- `vitest` (`core-engine`, `query`, `cli` release-metadata)
- `swift test --package-path apps/desktop-mac -Xswiftc -warnings-as-errors`
- GitHub Actions Signed macOS Release (`v1.10.3`) & npm OIDC Trusted Publishing (`skill-flow@1.10.3`)
