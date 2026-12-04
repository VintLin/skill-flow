# RELEASE v1.6.27

## Summary

v1.6.27 unifies macOS application update automation preferences and localizes update freshness timestamps across supported desktop languages.

## Highlights

- Replaced separate automatic update check and automatic download toggles with one Update Mode dropdown.
- Added Manual only, Check & notify, and Check & download modes.
- Migrated existing UserDefaults preferences for automatic checking and downloading into the unified mode without losing the prior behavior.
- Localized relative up-to-date check timestamps and the "just now" state in English, Simplified Chinese, and Japanese.

## User-visible changes

- Choose an application update mode from Settings using one control.
- Existing update preferences continue to work after the upgrade through backward-compatible migration.
- Up-to-date check results show localized relative times, including a localized "just now" state.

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
- Backward-compatible UserDefaults update preference migration
- Localized desktop update timestamp coverage for en, zh-Hans, and ja
- arm64, x86_64, and universal desktop package validation
- Live GitHub release checksum, version, architecture, and code-sign verification
