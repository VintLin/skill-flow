# RELEASE v1.10.2

## Summary

v1.10.2 delivers an end-to-end reliability overhaul of Import → Local Scan ("Agent 已有"), eliminates post-takeover bounce-back and unsafe edge cases, polishes batch review and smart target defaults, and resolves remaining Home scroll/hover and enrichment race conditions.

## Highlights

- **Atomic Group-Level Local Scan Resolution (`resolve-local-scan-group`)**: Unified physical `LocalScanOccurrence` tracking across primary, compatibility, and shared Agent roots (including symlinks) with rollback-safe recovery journals, cross-process idempotency receipts (`local-scan-receipts.json`), and persistent fingerprint-based ignore rules.
- **Hardened Safety Gates**: Enforced non-empty skill/target validation, server-side matched-leaf validation across L1–L4.5 provenance tiers, UTF-8 byte-order security digest parity between TypeScript and Swift, immediate pre-deletion entry-kind and hash re-verification, per-leaf target isolation on partial selections, and a fix for the local-to-Git conversion lock deadlock.
- **Polished "Agent 已有" UX**: Aligned L1 overlap default enabled Agents with Home `manifest.bindings`, surfaced `exact` vs. `name-drift` counts on L1 cards, merged batch security + drift warnings into a single snapshot-bound confirmation dialog, standardized 28×28 rounded-square card status indicators, and gated Cleanup/Take Over buttons on actionable selections.
- **Home Scroll & Enrichment Stability**: Fixed wheel direction-lock sticking, restored hover interactions after vertical scroll settles, prevented 120ms enrichment batches from reverting fresher `groupPath` or resurrecting deleted sources, and keyed visibility prefetch to filtered Home cards.

## User-visible changes

- Taking over, importing, cleaning up, or ignoring groups in Import → Local Scan ("Agent 已有") now updates cards accurately without bouncing back after refresh.
- Already-managed overlap cards default to the exact Agents enabled on your Home screen rather than enabling unrelated shared-root Agents, clearly display whether local copies match or differ, and ask once in a single summary dialog for batch actions.
- The "Clean Up" button disables automatically with an explanation when selected overlap cards contain only drifted copies, preventing accidental no-op clicks.
- Home scrolling, horizontal skill-row expansion, hover tooltips, and filtered card metadata loading are smoother and more reliable.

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
- `npm run test:desktop` (`swift test -Xswiftc -warnings-as-errors`, 874 tests passed)
- `bash scripts/testing/smoke-desktop-updater.sh`
- `scripts/release/release-github.sh all` (arm64, x86_64, universal Developer ID signed, notarized, stapled, validated)
- GitHub Release `v1.10.2` and npm OIDC Trusted Publishing (`skill-flow@1.10.2`)
