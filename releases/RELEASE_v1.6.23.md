# RELEASE v1.6.23

## Summary

v1.6.23 centralizes Installed Group configuration across the macOS desktop and makes asynchronous configuration edits recoverable and visible.

## Highlights

- Added one shared configuration owner for Import, Home, Detail, and the menu bar.
- Added project-scope isolation and latest-edit queueing for Skill and Agent changes.
- Added retryable failure, conflict, and read-only states.
- Preserved in-flight saves through navigation and applied the existing quit recovery boundary.

## User-visible changes

- Skill and Agent changes appear immediately while saves are running.
- A quick sequence of changes keeps the latest selection instead of dropping later edits.
- Failed saves retain the latest choices and expose Retry.
- External sources are presented as read-only.
- Detail and Group Cards show saving, pending, saved, failed, conflicted, and read-only configuration states.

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

- `npm run build`
- `npm test`
- `swift test --package-path apps/desktop-mac`
- `GroupConfigurationTests`
- arm64, x86_64, and universal desktop package builds
- architecture validation, code-sign verification, and checksum generation
