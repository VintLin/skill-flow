# RELEASE v1.10.0

## Summary

v1.10.0 introduces built-in OpenAI-compatible AI model provider management with AI note drafting, full-document translation (including `SKILL.md` frontmatter metadata), and opt-in group tag suggestions; adds By-Author grouping, tag-scoped batch Agent toggles, automatic Local-to-Git repository association with monorepo discovery, a revamped two-section Agent Scan workflow (`Overlaps` vs `New`), and visually refreshed full-color Agent icons.

## Highlights

- **AI Model Providers & Smart Workflows**: Configure OpenAI-compatible remote or local providers in Settings with local-only API key storage (never synced to iCloud), non-secret config sync via Portable Sync v2, default and per-step model selection, one-click AI note drafting for Skills and Groups, full-document translation on Detail pages with YAML frontmatter support and chunked long-document caching, and opt-in AI tag suggestions.
- **By-Author Grouping & Tag-Scoped Batch Agent Controls**: Switch Home between `By Repository` and `By Author` grouping, and batch-toggle any Agent across all Groups under a selected Tag without affecting individual Skill on/off states.
- **Local-to-Git Auto-Association & Monorepo Skill Discovery**: Automatically detect upstream Git repositories for unmanaged or local Skill Groups (including monorepo workspaces like `libs/*/skills` and `packages/*/skills`) and merge/convert them into standard Git Groups while preserving tags, private notes, pins, and target bindings.
- **Revamped Agent Scan ("Agent 已有")**: Clearly separates **Overlaps** with already-managed Groups (offering `Ignore`, `Clean Up` redundant external copies without enabling disabled agents, and `Take Over`) from **New** unmanaged skills (auto-grouped by Git repo or lightweight macOS `.app` source hint, with checkbox batch selection).
- **Full-Color Agent Icons & Visual Polish**: Replaced monochrome icons with visually normalized full-color Agent icons, desaturated inactive states, and an overlapping icon stack that expands smoothly on hover.

## User-visible changes

- Settings now places Agent Management first, followed by an inline AI Models section with provider management, default/per-step model dropdowns, and target translation language selection.
- Skill and Group detail views include AI note drafting, top-right document translation (translating both YAML frontmatter descriptions and full Markdown bodies), and optional AI tag recommendations.
- Home toolbar now includes a `By Repository / By Author` switcher next to Import, and selecting a Tag reveals a batch Agent toggle bar.
- Import → Local Scan now uses checkbox selection, splits results into concise `Overlaps` and `New` sections, auto-links Git repositories, and lets users safely clean up redundant external copies without changing existing Agent settings.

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
- GitHub Release `v1.10.0` and npm OIDC Trusted Publishing (`skill-flow@1.10.0`)
