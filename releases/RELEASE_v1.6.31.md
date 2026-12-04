# RELEASE v1.6.31

## Summary

v1.6.31 improves macOS updater progress feedback and makes verified updates easier to restart from Settings, with faster relaunches from modal sheets.

## User-visible changes

- The Settings update progress button stays compact and single-line, showing percentage-only progress during download and `attempt/max` during reconnect with monospaced digits and a one-line limit. Full byte details remain in the row description.
- Settings shows a direct `Restart and update` button on the Application Update row once a verified update is ready to install and no protected operations are active.
- Active modal sessions are aborted alongside ending attached sheets, and relaunch termination retry and fallback timing is tightened to `200ms + 400ms` for snappier restarts from modal sheets.

## Source fixes

- `24c50ac3` kept the Settings update progress control compact while preserving detailed byte progress in the row description.
- `24c50ac3` added the direct Settings restart action for verified updates when protected operations are idle.
- `24c50ac3` aborted active modal sessions during updater relaunch and tightened termination retry and fallback timing.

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
