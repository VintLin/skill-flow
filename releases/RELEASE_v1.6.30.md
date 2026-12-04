# RELEASE v1.6.30

## Summary

v1.6.30 fixes the macOS updater restart hang from the Update Detail sheet and preserves the selected locale for that sheet across desktop entry points.

## User-visible changes

- Restarting from the Update Detail sheet now dismisses attached modal sheets before app termination, with a short fallback exit after the detached relaunch helper is spawned.
- The Update Detail sheet preserves the app's selected locale when opened from Settings, Home, and Menu Bar entry points.
- The Update Detail sheet displays the explicit localized `Open releases` button label.

## Source fixes

- `6d9feff7` dismissed attached modal sheets before updater relaunch termination and added the fallback exit to prevent the macOS "Restarting..." hang.
- `6d9feff7` passed the selected locale through Settings, Home, and Menu Bar update-sheet presentation paths.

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
