# RELEASE v1.6.22

## Summary

v1.6.22 improves macOS desktop packaging reliability and removes warnings from the release build path.

## Highlights

- Made delayed desktop window activation explicitly main-actor isolated.
- Replaced the deprecated disk image creation command in the macOS packaging script.
- Rebuilt each architecture from a clean packaging scratch directory to prevent stale Swift module caches.

## User-visible changes

- Desktop release packages build with a cleaner, more deterministic packaging path.
- Existing import-page search, configuration, and current-scope behavior from v1.6.21 remains included.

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
- `swift build -c release`
- `swift test --filter ImportScreenContainerTests`
- arm64 desktop package build, disk image creation, code-sign verification, and checksum generation
