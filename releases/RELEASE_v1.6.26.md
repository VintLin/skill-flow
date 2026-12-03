# RELEASE v1.6.26

## Summary

v1.6.26 isolates project-scope configuration projections and ships a unified macOS application updater with resumable, verified installation handling.

## Highlights

- Isolated project projections from global Skill and Agent selections when a project has no saved configuration.
- Added `expectedUpdatedAt` revision guards for project-scope writes and folded unavailable projects into the dedicated unavailable section.
- Added translucent accent highlighting for the active project scope.
- Rebuilt the macOS updater around `DesktopAppUpdater`, resumable streaming downloads, mandatory SHA-256, `TeamIdentifier`, and Rosetta `arm64` checks.
- Added `.app`-less staging, `osascript` administrator elevation, `setsid` relaunch, `waitingForIdle` coordination, and quit-time swapping.
- Shared `AppUpdateIndicatorButton` across desktop surfaces with 72-hour dismissal and Settings freshness and preference controls.

## User-visible changes

- A project without applied configuration starts with empty Skill and Agent selections.
- Unavailable projects remain discoverable in the folded unavailable-project section.
- The active project scope is marked with a translucent accent highlight.
- Application updates can resume interrupted downloads and validate release identity before installation.
- Update availability is surfaced through the shared indicator and Settings controls, with dismissal remembered for 72 hours.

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

- `npm run check`
- Project-scope bridge verification with an isolated `SKILL_FLOW_STATE_ROOT`
- `DesktopAppUpdaterTests`
- `scripts/testing/smoke-desktop-updater.sh`
- arm64, x86_64, and universal desktop package validation
- Live GitHub release checksum, version, architecture, and code-sign verification
