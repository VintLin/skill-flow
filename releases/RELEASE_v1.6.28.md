# RELEASE v1.6.28

## Summary

v1.6.28 fixes macOS application update download, restart, verification, and localization issues across the Settings and in-app updater flows.

## Highlights

- Fixed the Settings update download progress crash at 1% caused by passing an `Int` to a `%@` format specifier.
- Hardened `L10n` formatting against specifier and argument mismatches.
- Completed missing Japanese `configuration.status.*` strings and added full cross-locale key and specifier parity tests.
- Fixed the in-app updater restart hang by terminating the running app after spawning the detached relaunch helper.
- Isolated downloaded update archives by version to prevent cross-version Range resume corruption and prevented concurrent download re-entry.
- Offloaded SHA-256 verification and installation from `@MainActor`, handled ad-hoc `TeamIdentifier=not set` cleanly, and removed stale download archives during bootstrap.

## User-visible changes

- Settings update downloads no longer crash at the beginning of progress reporting.
- In-app updates can restart the application reliably after installation.
- Update downloads remain isolated across application versions and do not re-enter concurrently.
- Japanese configuration status messages are complete and localization formatting is validated across supported locales.

## Source fixes

- `10cb5d42` fixed Settings update progress formatting, hardened localization formatting, completed Japanese strings, and added cross-locale parity tests.
- `943b7542` fixed updater relaunch, versioned download isolation, concurrent download re-entry, verification and installation actor isolation, ad-hoc team identifier handling, and stale archive cleanup.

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
- arm64, x86_64, and universal desktop package validation
- Live GitHub release checksum, version, architecture, and code-sign verification
