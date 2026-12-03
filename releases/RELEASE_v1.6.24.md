# RELEASE v1.6.24

## Summary

v1.6.24 improves recent-project discovery and project-scoped SkillFlow configuration across the shared runtime and macOS desktop app.

## Highlights

- Removed the ten-project display limit and added complete recent-project pagination data.
- Preserved the complete project list across refreshes, restarts, and parser-cache hits.
- Expanded Agent session discovery with source-specific project-path parsing and cache invalidation by parser revision.
- Added project-scope Skill and Agent configuration flows with project-local deployment support.

## User-visible changes

- Recent Projects can display the full discovered project list in the desktop sidebar.
- Switching between global and project scopes reflects the selected project's configured Skills and Agents.
- Project configuration remains available after desktop refreshes and relaunches.
- Agent session discovery continues to update project activity without discarding prior state during partial filesystem reads.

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
- macOS app bundle validation for the host architecture
- universal app bundle validation and checksum generation
