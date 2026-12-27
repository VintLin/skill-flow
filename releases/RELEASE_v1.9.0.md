# RELEASE v1.9.0

## Summary

v1.9.0 introduces zero-copy exclusive Virtual Skill Groups with a dedicated Organizer workbench and live auto-save, live local workspace (`LIVE`) import, cross-device Portable Sync v2 with iCloud Drive support, Developer ID signing and Apple notarization for macOS releases, and a major macOS desktop rendering and data-pipeline performance overhaul.

## Highlights

- **Zero-Copy Exclusive Virtual Skill Groups & Organizer**: Organize skills across repositories into exclusive virtual groups using whole-source rules or individual skill assignments without duplicating files. Create empty groups instantly like folders with live auto-save, upgrade legacy frozen collections, and assign sources directly from Home cards.
- **Live Local Workspace (`LIVE`) Import & Flattened Import Modes**: Import local skill folders as live-linked workspaces (never deleting user directories on uninstall) or managed copies, with three top-level Import modes (`Search`, `Local Scan`, `Local Folder`) and a persistent refresh button in the header.
- **Portable Sync v2 & iCloud Drive**: Synchronize managed sources, virtual groups, ownership rules, and tombstones across Macs via iCloud Drive.
- **Major macOS Desktop Performance Overhaul**: Eliminated Home grid scroll hitching by removing nested per-card `NSScrollView`s while preserving ADR 0006 exact overflow measurement, native button/keyboard/accessibility semantics, and full overflow popovers; added revision-gated caching across Home, Import, Detail, and `DesktopWorkspaceMemoryStore`; pre-rasterized SVG icons; and flattened Detail file-tree rendering with `LazyVStack`.
- **Developer ID Signed & Notarized macOS Bundles**: Production macOS bundles (`arm64`, `x86_64`, `universal`) now support full Developer ID Application signing, Hardened Runtime, Apple notarization, stapling, and Gatekeeper validation.

## User-visible changes

- Scrolling large Home Group Card grids, browsing Import scans, and navigating Detail views on macOS is dramatically smoother and more responsive.
- Users can create and manage Virtual Skill Groups in the new Organizer workbench with instant creation, live auto-save, safe retry on failures, and direct Home card assignment.
- Local skill folders can now be linked in `LIVE` mode without copying files, and SkillFlow state can sync across devices via iCloud Drive in Settings.
- macOS release artifacts are Developer ID signed and Apple notarized when built with signing credentials.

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
- `npm test`
- `npm run verify:invariants`
- `npm run test:desktop` (`swift test -Xswiftc -warnings-as-errors`, 833 tests passed)
- `bash scripts/testing/smoke-desktop-updater.sh`
- `scripts/release/release-github.sh all` (arm64, x86_64, universal Developer ID signed, notarized, stapled, validated)
- GitHub Release `v1.9.0` and npm OIDC Trusted Publishing (`skill-flow@1.9.0`)
