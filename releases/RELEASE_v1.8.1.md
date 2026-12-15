# RELEASE v1.8.1

## Summary

v1.8.1 is a GitHub-only macOS desktop maintenance release that makes Home update actions responsive and keeps the desktop workspace synchronized with skills added or edited through the CLI. No new npm package is published for this release.

## Highlights

- **Responsive update actions**: Home bulk updates and single-group updates queue immediately instead of waiting on a redundant blocking update check.
- **Immediate loading feedback**: The Home update button shows an inline progress indicator and prevents repeated clicks while any group update is active.
- **Live CLI state synchronization**: The desktop app watches shared SkillFlow authority files and refreshes when external changes are detected or the window becomes active.
- **Regression coverage**: Added desktop tests for external-state detection, incremental list refresh, and non-blocking update action behavior.

## User-visible changes

- Clicking the Home update button or a single-group update now starts the update flow immediately and shows loading feedback while the update is in progress.
- Skills added or modified by CLI commands now appear in the desktop workspace without restarting the app.
- Returning to the desktop window triggers an incremental synchronization when `~/.skillflow` changed while the app was in the background.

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

- `npm run check` (`build`, `test`, `verify:invariants`, `test:desktop`)
- `bash scripts/testing/smoke-desktop-updater.sh`
- GitHub Actions `ci.yml` green on the release commit
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, zip, sha256, and artifact validation)
- `codesign --verify --deep --strict --verbose=2 "dist/desktop-mac/universal/Skill Flow.app"`
- GitHub Release verification confirms `v1.8.1` and all seven release assets
- npm package not published; this release is GitHub-only
