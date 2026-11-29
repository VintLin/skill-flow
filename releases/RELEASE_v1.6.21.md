# RELEASE v1.6.21

## Summary

v1.6.21 adds a built-in skill discovery assistant and makes packaged built-in skills upgrade-safe for existing installations.

## Highlights

- Added `ask-skillflow` for finding and comparing local skills from a task description.
- Added `agents/openai.yaml` metadata for the built-in `ask-skillflow` skill.
- Refreshed existing built-in Skill Flow sources when their packaged resources change during bootstrap.
- Preserved existing selections and agent deployment targets while adding new built-in skills.

## User-visible changes

- Users can ask which local skill fits their current task and receive up to three recommendations with reasons and next steps.
- Existing installations discover `ask-skillflow` after upgrading to v1.6.21.
- Installations that previously selected all built-in skills automatically deploy newly added built-in skills to their existing targets.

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
- Built-in source bootstrap regression test for existing installations
- npm and desktop package checks for `ask-skillflow/SKILL.md` and `agents/openai.yaml`
- Three-architecture artifact build, architecture validation, code-sign verification, and checksum generation
