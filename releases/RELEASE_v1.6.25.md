# RELEASE v1.6.25

## Summary

v1.6.25 fixes project-scope configuration isolation so a project without its own saved configuration starts empty and reflects only Skills and Agents applied to that project.

## Fixed

- Project scopes no longer fall back to global Skill selections when their project draft is missing.
- Project scopes no longer fall back to global Agent selections when their project draft is missing.
- Desktop Group Cards, deployment rows, and project inspection now agree that an unapplied project has no active configuration.
- Existing project-specific configurations remain available across scope switches and refreshes.

## User-visible changes

- Switching to a project with no saved configuration shows all Skills and Agents disabled until you configure them for that project.
- Global configuration changes no longer make project cards appear enabled before project-local deployment has been applied.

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
- Project-scope regression tests for query and desktop flows
- arm64, x86_64, and universal desktop package validation
