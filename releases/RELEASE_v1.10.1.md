# RELEASE v1.10.1

## Summary

v1.10.1 eliminates Home screen scrolling/hover lag and idle CPU usage on large Skill libraries, accelerates local Agent scanning by ~30x, and improves multi-skill repository grouping and cross-directory duplicate absorption in Import → Local Scan ("Agent 已有").

## Highlights

- **Smooth Home Scrolling & Zero Idle CPU Overhead**: Removed offscreen CoreAnimation shadows on cards and Agent icon chips, eliminated per-chip `.onHover` tracking areas and forced `.zIndex` backing layers in `GroupCardAgentHandRow`, added a 90ms hover-intent delay to prevent accidental fan-out animations while scrolling, replaced eager hover expansion on large Skill rows (100+ skills) with progressive horizontal-scroll reveal, and cached `authorGroupedCards`.
- **~30x Faster Local Agent Scan**: Replaced eager full-directory hashing across all installed Git checkouts with parallel directory-name indexing (`InventoryService.findSkillFilePaths`) and lazy on-hit hashing, cutting `scanLocalImportGroups` from ~1.6s to ~60ms.
- **Unified Multi-Skill Repo Grouping & Atomic Cross-Root Absorption**: Added secondary repository corroboration in `buildLocalScanGroups` so sibling unmanaged skills from the same repository merge into one Git repo card even before that repo is installed, and updated `absorbScannedCandidate` to replace or clean up all byte-identical copies of a skill across agent roots in one operation.

## User-visible changes

- Scrolling and interacting with Home libraries containing dozens of groups, hundreds of skills, and 20–30 visible Agents is dramatically smoother and drops idle CPU to ~0%.
- Opening Import → Local Scan ("Agent 已有") responds significantly faster, groups sibling skills from the same Git repository into a single card, and cleanly handles identical copies across multiple agent directories.

## Release Artifacts

- `Skill-Flow-arm64.dmg`
- `Skill-Flow-arm64.zip`
- `Skill-Flow-x86_64.dmg`
- `Skill-Flow-x86_64.zip`
- `Skill-Flow-universal.dmg`
- `Skill-Flow-universal.zip`
- `sha256.txt`

## Verification

- `npm run build`
- `npm test`
- `npm run verify:invariants`
- `npm run test:desktop` (`swift test -Xswiftc -warnings-as-errors`, 872 tests passed)
- `bash scripts/testing/smoke-desktop-updater.sh`
- `scripts/release/release-github.sh all` (arm64, x86_64, universal Developer ID signed, notarized, stapled, validated)
- GitHub Release `v1.10.1` and npm OIDC Trusted Publishing (`skill-flow@1.10.1`)
