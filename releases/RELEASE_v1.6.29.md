# RELEASE v1.6.29

## Summary

v1.6.29 adjusts the Settings Application Update section layout so update controls follow a clearer sequence.

## User-visible changes

- The Settings Application Update section now presents `Current version`, `Update mode`, `Check for updates`, and `Open releases` in that order.

## Source fixes

- `7183a65f` placed the Update mode selector row above the Check for updates row.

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
- Live GitHub release asset and checksum verification
