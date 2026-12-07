# RELEASE v1.7.1

## Summary

v1.7.1 is a macOS Desktop bugfix release resolving single-agent toggle conflicts on installed skill groups (including groups whose only previously enabled agent was hidden in Settings), fixing hidden-agent preservation and preview skill resolution when editing installed groups from the Import page, and aligning configuration save acknowledgment with the backend `apply-draft` payload.

## Highlights

- **Single-Agent Toggle Reliability**: `GroupConfiguration` now validates individual agent toggles and stale-selection checks against the workspace's available and custom agents instead of per-source enabled `bindings.targets` keys, fixing false conflicts when enabling or disabling individual agents on groups with partial or hidden target bindings.
- **Always-Safe Target Disabling**: Disabling an agent currently present in a group's desired configuration now succeeds even if snapshots have not refreshed or the target is no longer detected locally.
- **Import Page Installed-Group Edits**: Toggling a single agent or all agents on an already-installed card in Import preserves hidden enabled agents, and `saveImportConfiguration` resolves preview skill IDs via `importLeafId` without falsely conflicting on upstream-only skills.
- **Backend Draft Acknowledgment & Sync Ordering**: `SourceManagement` merges `availableTargets` before refreshing `GroupConfiguration` snapshots, and `GroupConfiguration` honors `draft.selectedLeafIds` / `draft.enabledTargets` returned by `apply-draft`.

## User-visible changes

- **Home / Detail / Menu Bar**: Clicking individual Agent toggles on any installed skill group (such as `ego-browser` or other groups with hidden/partial agent bindings) now turns each Agent on or off cleanly instead of entering a conflict state where only Select All / Deselect All worked.
- **Import**: Editing Agents or Skills on an already-installed group card no longer clears hidden Agents or triggers false conflicts on preview skill IDs.
- **Desktop Stability**: Includes CI test deflaking for bridge, termination, and document store tests.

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

- `npm run build && npm test`
- `cd apps/desktop-mac && swift test`
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, zip, sha256, and artifact validation)
- `codesign --verify --deep --strict --verbose=2 "dist/desktop-mac/universal/Skill Flow.app"`
- Live GitHub release asset and checksum verification
