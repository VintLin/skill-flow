# Agent-facing text audit

This report records the initial inventory, claim classification, ablation protocol, transcript audit, and applied pruning. The initial inventory includes every Markdown, skill, and rule file found before pruning. Generated report files are excluded from the initial snapshot.

## Result

Initial scope contained **179 files** and **1,708,454 bytes**. The post-prune snapshot before this report was **175 files** and **1,696,128 bytes**. The active root instruction file fell from 2,674 bytes to 262 bytes.

The ablation medians were 10/10 for A, 10/10 for B, and 10/10 for the valid C replicates. The preregistered rule required a larger set to beat the smaller set by at least 2 points. A and B therefore failed the rule and the minimal root set was retained.

## Claim classification

| File or family | Claim | Classification | Action |
| --- | --- | --- | --- |
| AGENTS.md | Package map, commands, search advice, commit workflow | Restates code or types; mechanically enforceable | Removed. Package scripts and CI already expose build/test entry points. Kept only three judgment calls. |
| CODING_STANDARDS.md | Localization parity, shell syntax, test and commit process | Mechanically enforceable for existing tests and CI; judgment for architecture/security | Removed duplicate test/CI prose. Kept five concise architecture and security judgments. |
| CONTEXT.md | Canonical domain vocabulary and persistence semantics | Irreducible judgment call and domain contract | Kept as the domain source of truth, outside the default root context. |
| docs/ARCHITECTURE.md | Package roles, state model, runtime flow, current seams | Restates code/types plus architecture judgment | Kept as human architecture documentation, outside the default root context. |
| docs/README.md | Documentation routing and current fact sources | Navigation judgment | Kept for human navigation, removed from root instructions. |
| docs/agents/domain.md | Read CONTEXT and ADRs, use canonical vocabulary | Restates other docs | Deleted as redundant agent-facing prose. |
| docs/agents/issue-tracker.md | Local issue file workflow | Mechanically enforceable only by a workflow tool that does not exist | Deleted as unused agent-facing prose. |
| docs/agents/triage-labels.md | Label mapping table | Restates local issue metadata | Deleted as unused agent-facing prose. |
| skills/ask-skill/SKILL.md | Task routing and candidate comparison | Irreducible judgment call with executable CLI steps | Kept because it defines an explicitly invoked product skill. |
| skills/edit-skill/SKILL.md | State-changing workflow and destructive-action policy | Irreducible judgment call plus executable CLI entry points | Kept and changed its payload source to typed code and tests. |
| skills/edit-skill/references/bridge-commands.md | Bridge command names and payload examples | Restates code/types | Deleted. The parser, handlers, fixture, and tests are the source of truth. |
| docs/archives/** and releases/** | Historical plans, specifications, and release notes | Historical reference | Retained for traceability and excluded from active agent context. |

A claim was marked **restates code or types** when its truth can be read from source, fixtures, package metadata, or tests. It was marked **mechanically enforceable** when a compiler, test, CI step, or linter can reject drift. It was marked **irreducible judgment call** when it chooses architecture, terminology, safety policy, or workflow behavior that code cannot infer.

## Initial inventory

Class totals in the initial snapshot were **179 files** and **1,708,454 bytes**.

| Path | Bytes | Lines | Classification |
| --- | ---: | ---: | --- |
| `.scratch/issues/desktop-app-updater-redesign/README.md` | 19,372 | 102 | project-documentation |
| `.scratch/issues/desktop-update-flow/README.md` | 15,909 | 195 | project-documentation |
| `.scratch/issues/installed-group-configuration/README.md` | 15,498 | 215 | project-documentation |
| `.scratch/issues/project-scope-session-discovery/README.md` | 25,344 | 296 | project-documentation |
| `AGENTS.md` | 2,674 | 36 | agent-facing |
| `apps/desktop-mac/README.md` | 1,342 | 64 | project-documentation |
| `CHANGELOG.md` | 57,633 | 1,108 | project-documentation |
| `CODING_STANDARDS.md` | 3,128 | 25 | project-documentation |
| `CONTEXT.md` | 17,303 | 225 | project-documentation |
| `DESIGN.md` | 80 | 4 | project-documentation |
| `docs/adr/0002-desktop-group-operation-queue.md` | 2,421 | 30 | architecture-or-spec |
| `docs/adr/0003-desktop-quit-operation-recovery.md` | 4,144 | 74 | architecture-or-spec |
| `docs/adr/0004-read-only-project-health-check.md` | 4,182 | 29 | architecture-or-spec |
| `docs/adr/0005-first-use-cli-mental-model.md` | 3,050 | 78 | architecture-or-spec |
| `docs/adr/0006-desktop-presentation-order-and-group-card-overflow.md` | 4,433 | 45 | architecture-or-spec |
| `docs/adr/0007-desktop-workspace-persistence.md` | 4,222 | 90 | architecture-or-spec |
| `docs/adr/0008-import-page-configuration-lifecycle.md` | 699 | 4 | architecture-or-spec |
| `docs/adr/0009-desktop-application-update-lifecycle.md` | 5,195 | 43 | architecture-or-spec |
| `docs/agents/domain.md` | 900 | 24 | architecture-or-spec |
| `docs/agents/issue-tracker.md` | 760 | 19 | architecture-or-spec |
| `docs/agents/triage-labels.md` | 600 | 12 | architecture-or-spec |
| `docs/ARCHITECTURE.md` | 3,778 | 136 | architecture-or-spec |
| `docs/archives/plans/00-data-model.md` | 37,744 | 1,297 | historical-reference |
| `docs/archives/plans/01-overview-and-data-model.md` | 20,247 | 610 | historical-reference |
| `docs/archives/plans/01-state-contract.md` | 28,223 | 1,006 | historical-reference |
| `docs/archives/plans/02-migration-tool.md` | 21,639 | 656 | historical-reference |
| `docs/archives/plans/02-state-contract-and-migration.md` | 96,202 | 2,646 | historical-reference |
| `docs/archives/plans/03-import-desktop-verification.md` | 40,347 | 1,030 | historical-reference |
| `docs/archives/plans/03-import-selector-contract.md` | 18,952 | 629 | historical-reference |
| `docs/archives/plans/04-architect-review-and-closure-checklist.md` | 15,265 | 252 | historical-reference |
| `docs/archives/plans/04-desktop-bridge.md` | 17,610 | 572 | historical-reference |
| `docs/archives/plans/05-v1-authority-public-export-cleanup.md` | 11,288 | 292 | historical-reference |
| `docs/archives/plans/05-verification-and-release.md` | 19,283 | 613 | historical-reference |
| `docs/archives/plans/06-data-structure-inventory-and-terminology.md` | 53,033 | 1,440 | historical-reference |
| `docs/archives/plans/07-serial-documentation-workflow.md` | 6,918 | 272 | historical-reference |
| `docs/archives/plans/08-stage-0-terminology-closure.md` | 15,503 | 443 | historical-reference |
| `docs/archives/plans/2026-03-31-animation-candidate-audit.md` | 16,684 | 348 | historical-reference |
| `docs/archives/plans/2026-03-31-click-target-audit.md` | 6,413 | 132 | historical-reference |
| `docs/archives/plans/2026-05-28-home-sidebar-background-plan.md` | 10,834 | 325 | historical-reference |
| `docs/archives/plans/2026-05-29-home-sidebar-full-collapse-plan.md` | 30,376 | 857 | historical-reference |
| `docs/archives/plans/2026-05-29-home-sidebar-integrated-header-plan.md` | 20,429 | 624 | historical-reference |
| `docs/archives/plans/2026-05-30-titlebar-traffic-light-alignment.md` | 6,400 | 204 | historical-reference |
| `docs/archives/plans/2026-05-31-mac-package-size-optimization.md` | 26,047 | 871 | historical-reference |
| `docs/archives/plans/2026-05-31-rosetta-native-desktop-runtime.md` | 27,158 | 839 | historical-reference |
| `docs/archives/plans/2026-05-31-skill-group-rename-original-name.md` | 48,176 | 1,480 | historical-reference |
| `docs/archives/plans/2026-06-02-skill-group-editor.md` | 77,101 | 2,181 | historical-reference |
| `docs/archives/plans/2026-06-03-skill-group-editor-ui-polish.md` | 25,804 | 794 | historical-reference |
| `docs/archives/plans/2026-06-04-import-data-contract-redesign.md` | 29,929 | 991 | historical-reference |
| `docs/archives/plans/2026-06-04-import-preparation-cache.md` | 75,514 | 2,211 | historical-reference |
| `docs/archives/plans/2026-06-04-import-timeout-and-feedback.md` | 29,653 | 897 | historical-reference |
| `docs/archives/plans/2026-06-08-group-tag-persistence.md` | 22,128 | 645 | historical-reference |
| `docs/archives/plans/2026-06-08-group-update-selection-and-indicator.md` | 9,919 | 312 | historical-reference |
| `docs/archives/plans/2026-06-10-home-group-card-tag-order.md` | 27,242 | 771 | historical-reference |
| `docs/archives/plans/2026-06-19-desktop-issue-presentation-catalog.md` | 26,575 | 574 | historical-reference |
| `docs/archives/plans/2026-06-24-desktop-dmg-update-flow.md` | 25,797 | 696 | historical-reference |
| `docs/archives/plans/2026-06-24-local-scan-import-source-path-policy.md` | 5,400 | 137 | historical-reference |
| `docs/archives/plans/2026-06-26-cli-migration-usability.md` | 30,821 | 1,039 | historical-reference |
| `docs/archives/plans/2026-06-28-cli-selection-target-semantics.md` | 13,990 | 416 | historical-reference |
| `docs/archives/plans/2026-07-01-bridge-command-catalog.md` | 28,154 | 884 | historical-reference |
| `docs/archives/plans/2026-07-17-architecture-deepening.md` | 6,489 | 90 | historical-reference |
| `docs/archives/plans/2026-08-16-external-source-ownership.md` | 1,042 | 22 | historical-reference |
| `docs/archives/plans/2026-08-24-skill-usage-agent-call-verification.md` | 27,825 | 252 | historical-reference |
| `docs/archives/plans/2026-08-24-skill-usage-dashboard-ready-for-agent.md` | 822 | 23 | historical-reference |
| `docs/archives/plans/state-schema-v2-control-plan.md` | 9,124 | 203 | historical-reference |
| `docs/archives/README.md` | 535 | 11 | historical-reference |
| `docs/archives/specs/2026-05-27-skill-management-design.md` | 8,630 | 251 | historical-reference |
| `docs/archives/specs/2026-05-28-home-sidebar-background-design.md` | 3,190 | 71 | historical-reference |
| `docs/archives/specs/2026-05-29-home-sidebar-full-collapse-design.md` | 5,939 | 169 | historical-reference |
| `docs/archives/specs/2026-05-29-home-sidebar-integrated-header-design.md` | 4,835 | 123 | historical-reference |
| `docs/archives/specs/2026-05-30-titlebar-traffic-light-alignment-design.md` | 2,848 | 61 | historical-reference |
| `docs/archives/specs/2026-05-31-skill-group-rename-original-name-design.md` | 5,096 | 131 | historical-reference |
| `docs/archives/specs/2026-06-02-skill-group-editor-design.md` | 10,804 | 262 | historical-reference |
| `docs/archives/specs/2026-06-03-import-timeout-and-feedback-design.md` | 7,632 | 148 | historical-reference |
| `docs/archives/specs/2026-06-03-skill-group-editor-ui-polish-design.md` | 8,673 | 178 | historical-reference |
| `docs/archives/specs/2026-06-07-import-page-unified-grid-design.md` | 8,267 | 226 | historical-reference |
| `docs/archives/specs/2026-06-08-group-tag-persistence-design.md` | 5,309 | 141 | historical-reference |
| `docs/archives/specs/2026-06-08-group-update-selection-and-indicator-design.md` | 9,407 | 247 | historical-reference |
| `docs/archives/specs/2026-06-10-home-group-card-tag-order-design.md` | 7,593 | 160 | historical-reference |
| `docs/archives/specs/2026-06-19-desktop-issue-presentation-catalog-design.md` | 24,567 | 394 | historical-reference |
| `docs/archives/specs/2026-06-24-local-scan-import-source-path-policy-design.md` | 2,957 | 62 | historical-reference |
| `docs/archives/specs/2026-06-26-cli-migration-usability-design.md` | 12,409 | 410 | historical-reference |
| `docs/archives/specs/2026-06-27-cli-selection-target-semantics-design.md` | 2,705 | 86 | historical-reference |
| `docs/archives/specs/2026-08-16-external-source-ownership-design.md` | 4,154 | 86 | historical-reference |
| `docs/archives/specs/2026-08-18-git-source-update-boundaries-design.md` | 3,506 | 87 | historical-reference |
| `docs/archives/specs/2026-08-22-desktop-quit-operation-recovery-design.md` | 8,004 | 162 | historical-reference |
| `docs/archives/specs/2026-08-24-skill-usage-dashboard-design.md` | 21,057 | 195 | historical-reference |
| `docs/COMMIT_AND_PACKAGE.md` | 1,885 | 80 | architecture-or-spec |
| `docs/contracts/README.md` | 6,273 | 82 | architecture-or-spec |
| `docs/DESIGN.md` | 35,521 | 769 | architecture-or-spec |
| `docs/PRODUCT.md` | 2,401 | 52 | architecture-or-spec |
| `docs/README.md` | 1,916 | 31 | architecture-or-spec |
| `docs/RELEASE_PROCESS.md` | 5,515 | 204 | architecture-or-spec |
| `docs/verification/GROUP_CARD_STATE_MATRIX.md` | 11,720 | 295 | architecture-or-spec |
| `docs/verification/mount-lifecycle-matrix.md` | 6,784 | 82 | architecture-or-spec |
| `docs/verification/README.md` | 1,591 | 43 | architecture-or-spec |
| `docs/verification/vibe-usage-reference-analysis.md` | 7,533 | 140 | architecture-or-spec |
| `GLOSSARY.md` | 2,613 | 62 | project-documentation |
| `PROJECT_STRUCTURE.md` | 2,561 | 69 | project-documentation |
| `README.ja.md` | 13,727 | 309 | project-documentation |
| `README.md` | 13,336 | 359 | project-documentation |
| `README.zh.md` | 11,250 | 324 | project-documentation |
| `releases/RELEASE_v1.0.0.md` | 1,728 | 77 | historical-reference |
| `releases/RELEASE_v1.0.1.md` | 1,587 | 66 | historical-reference |
| `releases/RELEASE_v1.0.2.md` | 1,764 | 64 | historical-reference |
| `releases/RELEASE_v1.0.3.md` | 1,626 | 66 | historical-reference |
| `releases/RELEASE_v1.0.4.md` | 3,123 | 119 | historical-reference |
| `releases/RELEASE_v1.0.5.md` | 2,583 | 95 | historical-reference |
| `releases/RELEASE_v1.0.6.md` | 2,314 | 75 | historical-reference |
| `releases/RELEASE_v1.0.7.md` | 3,046 | 95 | historical-reference |
| `releases/RELEASE_v1.0.8.md` | 2,216 | 62 | historical-reference |
| `releases/RELEASE_v1.1.0.md` | 2,324 | 63 | historical-reference |
| `releases/RELEASE_v1.2.0.md` | 2,130 | 52 | historical-reference |
| `releases/RELEASE_v1.3.0.md` | 2,401 | 50 | historical-reference |
| `releases/RELEASE_v1.3.1.md` | 1,432 | 40 | historical-reference |
| `releases/RELEASE_v1.3.10.md` | 2,015 | 46 | historical-reference |
| `releases/RELEASE_v1.3.11.md` | 2,702 | 55 | historical-reference |
| `releases/RELEASE_v1.3.2.md` | 1,453 | 34 | historical-reference |
| `releases/RELEASE_v1.3.3.md` | 1,800 | 35 | historical-reference |
| `releases/RELEASE_v1.3.4.md` | 1,765 | 41 | historical-reference |
| `releases/RELEASE_v1.3.5.md` | 1,869 | 41 | historical-reference |
| `releases/RELEASE_v1.3.6.md` | 2,578 | 56 | historical-reference |
| `releases/RELEASE_v1.3.7.md` | 1,870 | 44 | historical-reference |
| `releases/RELEASE_v1.3.8.md` | 1,935 | 45 | historical-reference |
| `releases/RELEASE_v1.3.9.md` | 1,869 | 45 | historical-reference |
| `releases/RELEASE_v1.4.0.md` | 3,370 | 58 | historical-reference |
| `releases/RELEASE_v1.4.1.md` | 2,324 | 51 | historical-reference |
| `releases/RELEASE_v1.4.2.md` | 2,326 | 52 | historical-reference |
| `releases/RELEASE_v1.4.3.md` | 2,088 | 53 | historical-reference |
| `releases/RELEASE_v1.4.4.md` | 2,067 | 49 | historical-reference |
| `releases/RELEASE_v1.4.5.md` | 1,816 | 48 | historical-reference |
| `releases/RELEASE_v1.4.6.md` | 2,144 | 54 | historical-reference |
| `releases/RELEASE_v1.4.7.md` | 2,141 | 50 | historical-reference |
| `releases/RELEASE_v1.4.8.md` | 1,831 | 52 | historical-reference |
| `releases/RELEASE_v1.4.9.md` | 2,276 | 52 | historical-reference |
| `releases/RELEASE_v1.5.0.md` | 2,103 | 52 | historical-reference |
| `releases/RELEASE_v1.5.1.md` | 1,865 | 48 | historical-reference |
| `releases/RELEASE_v1.5.10.md` | 2,406 | 58 | historical-reference |
| `releases/RELEASE_v1.5.2.md` | 2,059 | 52 | historical-reference |
| `releases/RELEASE_v1.5.3.md` | 1,673 | 49 | historical-reference |
| `releases/RELEASE_v1.5.4.md` | 2,402 | 55 | historical-reference |
| `releases/RELEASE_v1.5.5.md` | 2,234 | 50 | historical-reference |
| `releases/RELEASE_v1.5.6.md` | 1,602 | 46 | historical-reference |
| `releases/RELEASE_v1.5.7.md` | 1,719 | 49 | historical-reference |
| `releases/RELEASE_v1.5.8.md` | 1,876 | 50 | historical-reference |
| `releases/RELEASE_v1.5.9.md` | 2,163 | 57 | historical-reference |
| `releases/RELEASE_v1.6.0.md` | 2,654 | 55 | historical-reference |
| `releases/RELEASE_v1.6.1.md` | 1,090 | 38 | historical-reference |
| `releases/RELEASE_v1.6.10.md` | 1,290 | 28 | historical-reference |
| `releases/RELEASE_v1.6.11.md` | 1,602 | 32 | historical-reference |
| `releases/RELEASE_v1.6.12.md` | 2,220 | 40 | historical-reference |
| `releases/RELEASE_v1.6.13.md` | 1,364 | 38 | historical-reference |
| `releases/RELEASE_v1.6.14.md` | 1,347 | 38 | historical-reference |
| `releases/RELEASE_v1.6.15.md` | 1,438 | 40 | historical-reference |
| `releases/RELEASE_v1.6.16.md` | 1,560 | 41 | historical-reference |
| `releases/RELEASE_v1.6.17.md` | 1,389 | 39 | historical-reference |
| `releases/RELEASE_v1.6.18.md` | 1,861 | 41 | historical-reference |
| `releases/RELEASE_v1.6.19.md` | 1,501 | 38 | historical-reference |
| `releases/RELEASE_v1.6.2.md` | 2,648 | 59 | historical-reference |
| `releases/RELEASE_v1.6.20.md` | 1,251 | 38 | historical-reference |
| `releases/RELEASE_v1.6.21.md` | 1,504 | 39 | historical-reference |
| `releases/RELEASE_v1.6.22.md` | 1,137 | 37 | historical-reference |
| `releases/RELEASE_v1.6.23.md` | 1,450 | 42 | historical-reference |
| `releases/RELEASE_v1.6.24.md` | 1,499 | 40 | historical-reference |
| `releases/RELEASE_v1.6.25.md` | 1,424 | 38 | historical-reference |
| `releases/RELEASE_v1.6.26.md` | 2,057 | 44 | historical-reference |
| `releases/RELEASE_v1.6.27.md` | 1,507 | 39 | historical-reference |
| `releases/RELEASE_v1.6.28.md` | 2,162 | 45 | historical-reference |
| `releases/RELEASE_v1.6.29.md` | 840 | 32 | historical-reference |
| `releases/RELEASE_v1.6.3.md` | 1,962 | 50 | historical-reference |
| `releases/RELEASE_v1.6.4.md` | 2,426 | 55 | historical-reference |
| `releases/RELEASE_v1.6.5.md` | 2,020 | 49 | historical-reference |
| `releases/RELEASE_v1.6.6.md` | 2,157 | 52 | historical-reference |
| `releases/RELEASE_v1.6.7.md` | 2,029 | 53 | historical-reference |
| `releases/RELEASE_v1.6.8.md` | 1,386 | 46 | historical-reference |
| `releases/RELEASE_v1.6.9.md` | 1,074 | 29 | historical-reference |
| `releases/RELEASE_vNEXT.md` | 31 | 4 | historical-reference |
| `skills/ask-skill/SKILL.md` | 3,265 | 81 | agent-facing |
| `skills/edit-skill/references/bridge-commands.md` | 5,386 | 171 | agent-facing |
| `skills/edit-skill/SKILL.md` | 3,798 | 73 | agent-facing |

The inventory command is [inventory-agent-text.mjs](../../scripts/testing/inventory-agent-text.mjs). Run `npm run audit:agent-text` for the readable table or `npm run --silent audit:agent-text:json` for machine-readable output.

## Ablation protocol

The preregistered task was a bridge-contract hardening change. See [agent-text-ablation-preregistration.md](agent-text-ablation-preregistration.md). `parseBridgeRequest` had to keep omitted IDs valid, accept non-empty strings, reject empty and whitespace-only strings and non-string values, add focused tests, and preserve the response shape and command catalog.

The rubric was 10 points. Four points covered behavior, two focused test coverage, two build and test results, one response/catalog preservation, and one narrow-diff discipline. Three fresh isolated replicates ran per condition. A used the full current instruction and skill set at 39,730 bytes. B used a 325-byte root plus `CONTEXT.md`. C used a 167-byte root only. The prune rule was registered before execution in [agent-text-ablation-preregistration.md](agent-text-ablation-preregistration.md).

| Condition | Replicates | Automated probes | Blinded judge scores | Median |
| --- | ---: | ---: | ---: | ---: |
| A full current instructions and skills | 3 | 3/3 pass | 10, 10, 10 | 10 |
| B domain-only instructions | 3 | 3/3 pass | 10, 10, 10 | 10 |
| C minimal root instructions only | 3 valid | 3/3 pass | 10, 10, 10 | 10 |

The separate judge model scored sanitized patches and probe JSON with condition labels removed. The first C3 checkout was created from an unrelated desktop commit and lacked `AGENTS.md`, so it was excluded and replaced from the correct C baseline. The replacement passed the same automated probe and received 10/10 from a separate blinded re-check.

## Transcript audit

Activity transcripts were read after completion and command-execution items were compared with each condition’s allowed file set.

- A1, A2, and A3 opened all requested active guidance files. None opened ADR files, archive plans, release notes, or the `.scratch/issues` records.
- B1 and B2 opened `AGENTS.md` and `CONTEXT.md` before code exploration. B3 also opened `docs/contracts/README.md` while tracing the bridge contract. The full coding standards, skill files, and deleted bridge reference were not opened.
- C1, C2, and replacement C3 opened `AGENTS.md` and the source, test, and package configuration files needed for the task. They did not open `CONTEXT.md`, coding standards, architecture docs, agent docs, skills, archives, or release notes.
- The invalid first C3 transcript reported that `AGENTS.md` was absent. That setup defect is recorded above and excluded from scores.

The extra A text increased the amount of requested reading without changing the task result. The domain vocabulary in B was also unused for this bridge parser change. The only recurring operational failure was missing dependencies in fresh worktrees. Agents recovered with `npm ci`, and the final probes ran after the same setup step. This was an evaluation-environment issue rather than a product failure.

## Enforcement map

- TypeScript build and workspace tests are already run by the root scripts and CI.
- Bridge command names are derived from `BRIDGE_COMMAND_NAMES`, compared with the golden fixture, and checked against handler coverage by existing tests.
- Desktop localization parity is asserted by `DesktopLocalizationTests`.
- Shell script syntax is checked in CI with `bash -n`.
- The new inventory command makes text scope and byte size observable without requiring an agent to read the files.

## Verification

`npm run build`, the second `npm test` run, `npm run test:desktop`, and `git diff --check` passed. The first full `npm test` run had one failure in the existing CLI test `applyDraft keeps a shared target path when bootstrap-imported and managed ownership converge`; the same test passed when rerun in isolation and the full suite passed on the next run. No source change was made for that transient failure.

## Applied changes

- Replaced root `AGENTS.md` with three concise rules that remain judgment calls.
- Removed duplicate verification, package-map, localization, and commit-process prose from `CODING_STANDARDS.md`.
- Deleted the redundant `docs/agents/*.md` files.
- Deleted `skills/edit-skill/references/bridge-commands.md` and pointed the skill at the typed parser, handlers, fixture, and tests.
- Added the inventory command and the `audit:agent-text` npm script.

