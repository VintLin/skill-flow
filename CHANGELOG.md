# Changelog

All notable changes to `skill-flow` will be documented in this file.

## Unreleased

## v1.10.3 - 2026-12-30

### Fixed

- **Safe Local Skill Removal & Data-Loss Prevention**:
  - Extended `BackupStore` with `"pre-remove"` reason, `"pinned"` protected retention class, and post-copy hash integrity verification.
  - Hardened `SourceAuthorityService.removeSource` and `SourceLifecycle.uninstall` so removing any managed local source (including legacy `localMode`-unset sources) preserves the latest edited checkout in a pinned backup before touching projections or state, aborting fail-closed if backup fails.
  - Added pre-removal projection safety checks to refuse deleting symlinks repointed outside managed checkouts and to back up locally edited copy targets or user-replaced directories before cleanup.
  - Restored original local sources, state records, and projections automatically if a local-to-Git conversion fails during Git deployment.
- **Explicit Removal Dispositions & Unified Desktop Confirmation UI**:
  - Added `LocalImportMethod`, `SourceCapabilities` (`resolveSourceCapabilities`), `SourceRemovalDisposition` (`"backup" | "restore-original" | "trash"`), and `removalPlans` in `planSourceMutation`.
  - Replaced unconfirmed deletes and native `.confirmationDialog` prompts across Home (`MainView`), Menu Bar (`MenuBarQuickConfigView`), and Detail (`DetailScreen`) with a unified `AppTheme`-styled `SourceDeleteConfirmationDialog` showing the exact source path/locator and offering Backup / Restore Original Folder / Move to Trash choices for managed local skills.
  - Updated post-uninstall toasts to accurately report whether files were backed up, restored to their original folder, or moved to Trash.
- **Fixed `import.rec...` Group Tag Leak & Stopped System Tag Pollution**:
  - Added `import.recommendation.tag.local-imported` localizations (`en`, `zh-Hans`, `ja`) and made `GroupTagController.displayTitle` fall back to `preference.title` for any unrecognized `tagId`.
  - Stopped Local Scan L5 buckets and local absorption from injecting `"local-imported"` into user `groupTags` by default.

## v1.10.2 - 2026-12-29

### Fixed

- **Complete "Agent 已有" (Local Agent Scan) Overhaul & Reliability Fixes**:
  - Replaced legacy per-candidate absorption with an atomic group-level `resolve-local-scan-group` command backed by unified `LocalScanOccurrence` tracking across primary, compatibility, and shared Agent directories (including symlinks).
  - Eliminated post-takeover "bounce-back" where managed groups reappeared in Local Scan by verifying physical occurrence cleanup, preserving recovery-journal ownership across compatibility/shared roots, persisting cross-process idempotency receipts (`local-scan-receipts.json`), and storing fingerprint-based ignores in `desktop.json`.
  - Closed destructive edge cases: blocked empty skill selections and empty deploy target sets, enforced server-side matched-leaf validation (L1–L4.5) and UTF-8 byte-order security digest parity across TS and Swift, re-verified entry kind and directory hash immediately prior to removal, fixed Git-conversion lock reentrancy deadlock, isolated per-leaf deploy targets on partial selections, and forced refresh on unverified post-scan states.
- **Improved "Agent 已有" UX & Smart Controls**:
  - Aligned L1 overlap cards' default enabled Agents with their existing Home `manifest.bindings` instead of auto-checking unrelated shared-root Agents.
  - Surfaced exact vs. local-drift status directly in L1 card subtitles (`内容一致` / `含 N 项差异`), consolidated batch security + drift prompts into a single snapshot-bound pre-flight confirmation dialog, replaced capsule status badges with 28×28 rounded-square indicators, and automatically gated Cleanup/Take Over buttons when no cleanable exact copies or enabled target Agents are selected.
- **Home Scroll, Hover Recovery & Enrichment Correctness**:
  - Fixed scroll-wheel axis lock sticking, added automatic hover recovery once vertical scrolling settles, kept 120ms enrichment batching from overwriting fresher `groupPath` or re-adding removed sources, keyed Home prefetch to the actual visible source IDs, synchronized horizontal skill-row expansion closures, and scoped wheel monitoring to the owning window.

## v1.10.1 - 2026-12-28

### Fixed

- **Major Home Screen Performance & Idle CPU Fix**:
  - Eliminated offscreen CoreAnimation `.shadow()` render passes across Home `SharedGroupCard`s and individual Agent icon chips (moving subtle card elevation to the analytical flat background `RoundedRectangle` and removing per-chip shadows).
  - Removed per-chip `.onHover` tracking areas, per-chip `.zIndex` forced backing layers, and `SharedHorizontalFadeScroll` / `onGeometryChange` wrappers from `GroupCardAgentHandRow`, capping visible Agent slots to the card's viewport and adding a 90ms hover-intent delay so vertical scrolling across large libraries triggers zero accidental fan-out animations.
  - Stopped `skillsCardRow` from eagerly materializing all skills (e.g., 185+ skills in large repos) on pointer hover, switching to progressive +16 expansion triggered only by genuine horizontal wheel/trackpad scrolling; cached `authorGroupedCards` and removed per-render ID-string joining in `MainView`.
- **30x Faster Local Agent Scan & Multi-Skill Repo Corroboration**:
  - Replaced full-directory hashing across all installed Git checkouts in `buildInstalledGitCheckoutLeafIndex` with parallel directory-name indexing (`InventoryService.findSkillFilePaths`) and lazy on-hit hashing, cutting `scanLocalImportGroups` latency from ~1.6s to ~60ms.
  - Added secondary repo corroboration in `buildLocalScanGroups` so sibling unmanaged skills from the same repository (matching prefix, owner container/image path, brand domain, or shared multi-root footprint + brand token) merge into the same discovered Git repo group instead of splitting into separate local cards.
  - Merged all byte-identical cross-root copies of a skill into `observedTargetPaths` during `absorbScannedCandidate` so importing, taking over, or cleaning up replaces/removes every duplicate copy across agent directories atomically.

## v1.10.0 - 2026-12-28

### Added

- **AI Model Providers & Smart Assistance**: Added OpenAI-compatible AI model provider configuration in Settings (30+ built-in provider presets, custom endpoints, local API key storage strictly excluded from iCloud sync, model discovery, default & per-task model routing), AI private note drafting for Skills and Skill Groups (single and batch fill-missing), full-document translation on Detail pages (preserving full `SKILL.md` YAML frontmatter metadata and chunking long documents cleanly with disk cache), and opt-in AI tag suggestions for Skill Groups.
- **Author Grouping Mode & Tag-Scoped Batch Agent Controls**: Added a `By Repository / By Author` grouping switcher in the Home toolbar that aggregates a creator's skills into one Author Group card (falling back to repository grouping when author metadata is unavailable), plus a Tag Context Bar with tri-state Agent pills to batch-enable or disable an Agent across all Groups under a Tag without disturbing individual Skill toggles.
- **Local-to-Git Auto-Association & Monorepo Discovery**: Added 4-tier provenance detection (`.agents/.skill-lock.json`, local `.git` remote, installed Git match, and `SKILL.md`/`README` repository URLs) with rollback-safe conversion from local sources into standard Git Groups (preserving tags, private notes, pins, and per-leaf targets), and expanded `InventoryService` to discover monorepo package skill directories (`libs/*/skills`, `packages/*/skills`, etc.) alongside top-level `skills/`.
- **Revamped Agent Scan ("Agent 已有")**: Split local agent discovery into two focused sections — **Overlaps** (with `Ignore`, `Clean Up` redundant external copies without enabling disabled agents, and `Take Over`) and **New** (auto-grouped by Git repo or lightweight macOS `.app` source hint, with checkbox batch selection).

### Changed

- **Full-Color Agent Icons & Overlapping Stack**: Replaced monochrome agent icons with visually normalized full-color brand icons, added desaturated inactive styling, and adopted an overlapping icon stack that expands smoothly on hover.
- **Streamlined Settings & Detail Ergonomics**: Reordered Agent Management above AI Models in Settings, unified dropdown controls and modal sheet close actions, and simplified copy across Settings and Import local scan headers.

### Fixed

- Hardened `convertLocalSourcesToGit` with pre-uninstall checkout backups, GitLab/Bitbucket clone locator handling, and multi-skill leaf matching; hardened `cleanup-only` overlap removal with canonical `physicalEntryKey` managed-projection protection and target-root validation.
- Fixed OpenAI response-body reading to stay under timeout/cancellation protection, prevented raw CLI arguments from being written to secret/config lock metadata, rejected duplicate/reserved `provider.id` in portable sync, and resolved Swift 6 strict-concurrency, sibling sheet presentation, wheel-monitor cleanup, and AI task cancellation race issues.

## v1.9.0 - 2026-12-28

### Added

- **Zero-Copy Exclusive Virtual Skill Groups & Organizer**: Added virtual skill groups with exclusive membership projection (whole-source rules, individual leaf assignments, and explicit origin exclusions), a dedicated Organizer workbench with folder-like instant empty group creation and live auto-save, legacy frozen-collection upgrade workflows, and Home "Add to Virtual Group..." integration.
- **Live Local Workspace Import & Discovery**: Added live-linked (`LIVE`) local workspace import alongside managed copies, flattened the Import header into three focused modes (`Search`, `Local Scan`, `Local Folder`) with a persistent header refresh button, and preserved original directories safely on uninstall.
- **Portable Sync v2 & iCloud Drive Sync**: Added cross-device portable sync v2 supporting virtual group ownership rules, empty group metadata, tombstones, and iCloud Drive synchronization in Settings.
- **Developer ID Signing & Apple Notarization Pipeline**: Added Developer ID Application signing, Hardened Runtime, Apple notarization, ticket stapling, Gatekeeper verification, and 3-architecture (`arm64`, `x86_64`, `universal`) release validation scripts.

### Changed

- **macOS Desktop Performance Overhaul**: Eliminated Home group card grid scroll hitching by removing nested per-card `NSScrollView`s and redundant layout passes (reducing grid `NSView` count by ~35×), added revision-gated caching across Home, Import, Detail, and `DesktopWorkspaceMemoryStore` (with `fstat`-bound signatures and lock-bypassed authoritative writes), pre-rasterized SVG icon caches, flattened Detail file-tree rendering with `LazyVStack`, and moved Import ignored-path I/O off `MainActor`.
- **Unified UI Controls & Settings Polish**: Simplified the Settings App Update row, scoped lightweight grid button styles to high-density cards while preserving native keyboard/accessibility semantics and hover feedback across non-grid controls, and aligned exact SwiftUI overflow detection on Group Card strips.

### Fixed

- Fixed virtual group auto-save error recovery so in-flight or queued renames and membership edits are preserved across failures and never lost during group/collection switches, pure renames never overwrite concurrent remote membership additions, confirmation-free deletion verifies confirmed ruleless empty state from a fresh catalog reload, and explicit origin (`null`) exclusions for temporarily missing skills survive unrelated whole-source edits.
- Fixed `GroupConfiguration.applySnapshots` falsely marking clean idle/saved groups as `.conflicted` when a member is moved out to another virtual group, and kept `blocked` sources visible alongside `missing` sources for recovery.
- Fixed Detail private notes staying fresh across external CLI/process edits, `DetailLogic` safely handling duplicate leaf IDs without crashing, `ImportRepositoryIdentity` preserving explicit HTTPS `:443` GitHub URLs, deleting the final tag exiting delete mode cleanly, and Swift 6 strict-concurrency test compilation on macOS CI.

## v1.8.3 - 2026-12-24

### Fixed

- Fixed manually renamed projects reverting to their directory name across workspace refreshes and restarts by preserving `isManual` and `customTitle` in `normalizeRecentProjects` ([#25](https://github.com/VintLin/skill-flow/pull/25)).
- Fixed clearing a project's custom display name so the folder basename fallback is no longer persisted into `customTitle` across both `ProjectScopeRegistry.upsertProject` and the macOS desktop project editor (`ProjectEditorDraft.validated()` and folder picker).
- Fixed v1-to-v2 state migration (`StateMigrationService`) dropping `isManual` and `customTitle` when normalizing `recentProjects`.

## v1.8.2 - 2026-12-16

### Added

- Added explicit CLI commands for local source private notes: `skill-flow note get <sourceId>`, `skill-flow note set <sourceId> (--text <value> | --text-file <file|->)`, and `skill-flow note clear <sourceId>`, with `--json`, `--dry-run`, and `--expected-revision <revision>` optimistic concurrency protection (`NOTE_CONFLICT`).
- Declared `note get`, `note set`, and `note clear` in `CLI_COMMAND_MANIFEST` (`skill-flow contract --json`) and the agent handbook (`skill-flow skill`), and documented the contract in `docs/contracts/README.md`, `README.md`, and `README.zh.md`.
- Added lock-free zero-write `readReadonly()` / `readNoteReadonly()` and atomic `compareAndSetNote()` to `DesktopWorkspaceStore`, preserving strict isolation from core authority files (`manifest.json`, `lock.json`, `preferences.json`) and target deployments.
- Added unit, CLI contract, and Swift/CLI cross-platform parity tests for source private notes.

### Changed

- Updated macOS desktop `MainViewModel` workspace refreshes (`refreshList` and `refreshFromExternalStateChangeIfNeeded`) to reload local private notes from `desktop.json`.

## v1.8.1 - 2026-12-15

### Added

- Added regression coverage for external authority-state synchronization and non-blocking Home update actions.

### Fixed

- Fixed Home update button and single-group update actions appearing unresponsive by removing blocking synchronous `checkUpdates` calls, queuing updates immediately, and showing `isUpdatingAnyGroup` progress feedback in the Home toolbar.
- Fixed CLI-added or modified skills requiring a desktop restart by watching `~/.skillflow` with `AuthorityStateWatcher` (DispatchSource events, a 2-second stat fallback, 350ms debounce, and fingerprint comparison) and incrementally refreshing when the window becomes active.

## v1.8.0 - 2026-12-15

### Added

- Added an Agent-First CLI surface: first-class `skill` handbook, `contract` self-description, `inspect`, `apply`, `enable`, `disable`, `only`, two-stage `import preview` / `import prepare` / `import commit`, `check-updates`, `update`, `doctor --readonly` / `--project`, `security scan`, `project list|add|remove|select|status|sync`, `usage snapshot`, and `router status` commands, plus compact/filterable `list` and `find --json` views.
- Added pure read-only planning and snapshots (`listWorkflowsReadonly`, `planSourceMutation`, `hasActiveRecoveryJournal`) so metadata inspection, `--dry-run` operations, and `doctor --readonly` never initialize or mutate state.
- Added explicit agent guardrails: non-TTY interactive commands fail fast with exit code `2` (`NON_INTERACTIVE_REQUIRED`), destructive commands require `--yes` in non-TTY mode with exit code `4` (`CONFIRMATION_REQUIRED`), and exit codes `0`/`1`/`2`/`3`/`4` are documented in `contract --json`.
- Added `npm run cli:install-local` to build, pack, install, and verify the local global `skill-flow` CLI.

### Changed

- **Clean Break**: All CLI `--json` commands now emit a single unified `CliEnvelopeV1` object (`{ schemaVersion: 1, ok, command, data, warnings, errors, meta }`) on stdout with progress on stderr, replacing previous raw `--json` payloads. `bridge --json` is explicitly exempt and continues to emit raw Bridge Protocol 1.0 `BridgeResponse` objects for `desktop-mac`.
- Rewrote `skills/edit-skill/SKILL.md` around first-class CLI commands, `--json` envelopes, token controls (`--compact`, `--limit`, `--fields`), and safety levels.
- Enabled esbuild code splitting for the published CLI bundle.

### Fixed

- Fixed `inspect-router` to support filtering by `sourceId` and to return `SOURCE_NOT_FOUND` for unknown sources.
- Fixed `check-updates` to support non-persisting read-only checks via `persistCache: false`, and kept Bridge `scan-external-candidates` refresh compatibility and `update` `checkToken` forwarding without weakening mutation-lock re-checks.
- Fixed the TUI add flow to forward `requestedSkills` and `requestedAgents` into preparation state, and aligned invalid `import-manifest` usage failures with exit code `2`.

## v1.7.1 - 2026-12-07

### Fixed

- Fixed single-agent enable/disable toggles failing with a false conflict state on installed skill groups (such as groups with only hidden or partial agent bindings) by validating `.setTarget` edits and stale-selection checks against workspace available agents instead of per-source enabled `bindings.targets` keys, and always permitting disabling already-enabled agents.
- Fixed `SourceManagement` workspace parsing order so `availableTargets` and source `enabledTargets` are merged into `detectedTargets` before snapshots are applied to `GroupConfiguration`.
- Fixed Import page edits on already-installed groups silently dropping hidden enabled agents during single-target or toggle-all edits, and resolved preview skill identifiers via `importLeafId` in `saveImportConfiguration` so toggling skills or agents no longer enters a false conflict state.
- Fixed `GroupConfiguration` save response parsing to honor backend-acknowledged `draft.selectedLeafIds` and `draft.enabledTargets` when `summary` uses the nested `WorkflowSummary` shape.
- Deflaked timing-sensitive macOS desktop CI tests for bridge execution, termination coordination, and detail document store.

## v1.7.0 - 2026-12-07

### Added

- Added Skill Router context-compression projection mode with unified deterministic token budget estimation (`char-estimate-v1`), supporting Claude Code and Codex with safe fallback to direct projection for unsupported or shared-directory targets, plus CLI `router` commands and Settings controls.
- Added local zero-network static security scanning (`skillscan-ts-v3`, `inspect-skill-security`) with high-precision rules, warning vs. informational note separation, collapsible Detail security inspection, and high-risk import confirmation across CLI, Bridge, and macOS Desktop.
- Added project-scope Git isolation via `.git/info/exclude` / `.gitignore` and Git worktree shared-metadata resolution, along with per-project Claude Code `skillOverrides` (`project-scope-status`, `sync-project-scope`, `set-project-skill-override`) and sidebar project management.
- Added check-only upstream update detection (`check-updates`) with added/removed skill diffs, `Changed here` local-edit protection, automatic `~/.skillflow/backups/` archives before destructive updates, and background auto-update preferences.
- Added inline `SKILL.md` editing for managed local skills (`save-skill-document`), a New Local Skill wizard (`create-local-skill`), and private per-group/per-skill notes stored in `desktop.json` with Home Group Card preview slots, Detail resizable note editors, and live sync.
- Added per-agent effective skill inspection (`agent-effective-view`) with unified token totals, scope-aware enable/disable all, streamlined A→B configuration sync dialog (`copy-agent-configuration`, Merge or Replace), and multi-select bulk operations (`bulk-source-operation`).
- Added unified Local Discovery in Import (`scan-external-candidates`) with explicit adopt-to-managed (`migrate-external-skill`), link-in-place, or hash-bound ignore actions, relocated backup/duplicate filtering, `~/.agents/skills` shared-root inheritance notices, and global Symlink/Copy deployment strategy with drift protection.

### Changed

- Reorganized Settings into 5 focused sections (`Appearance & Display`, `Agent Management`, `Skill Sync & Updates`, `Context Saving`, `App & Maintenance`), wired macOS Login at Launch to `SMAppService.mainApp`, and removed obsolete settings.
- Polished Group Card status badges with semantic tinted capsules, hover popovers, and click-to-inspect; aligned Home card heights with uniform note slots; clamped Home grid/header widths to viewport; and hid vertical scroll indicators across main window screens.
- Optimized apply reconciliation, state writes, and macOS Desktop UI hot paths while hardening updater termination handoff, relaunch retries, and historical bug property suites.

## v1.6.31 - 2026-12-04

### Changed

- Kept the Settings update progress button compact and single-line with percentage-only download progress, `attempt/max` reconnect progress, monospaced digits, and a one-line limit while retaining full byte details in the row description.
- Added a direct `Restart and update` button to the Settings Application Update row when a verified update is ready to install and no protected operations are active.
- Aborted active modal sessions alongside ending attached sheets and tightened relaunch termination retry and fallback timing to `200ms + 400ms` for faster restarts from modal sheets.

## v1.6.30 - 2026-12-04

### Fixed

- Fixed the macOS updater restart hang from the Update Detail sheet by dismissing attached modal sheets before termination and adding a short fallback exit after spawning the detached relaunch helper.
- Preserved the selected locale in the Update Detail sheet across Settings, Home, and Menu Bar entry points, including the explicit localized `Open releases` button label.

## v1.6.29 - 2026-12-04

### Changed

- Reordered the Settings Application Update section to show `Current version`, `Update mode`, `Check for updates`, and `Open releases` in that sequence.

## v1.6.28 - 2026-12-04

### Fixed

- Fixed a Settings update download progress crash at 1% caused by passing an `Int` to a `%@` format specifier.
- Hardened `L10n` formatting against format specifier and argument mismatches.
- Completed missing Japanese `configuration.status.*` strings and added cross-locale key and specifier parity tests.
- Fixed in-app updater restart hangs by terminating the running app after spawning the detached relaunch helper.
- Isolated downloaded update archives by version to prevent cross-version Range resume corruption and prevented concurrent download re-entry.
- Moved SHA-256 verification and installation off `@MainActor`, handled ad-hoc `TeamIdentifier=not set` cleanly, and removed stale download archives during bootstrap.

## v1.6.27 - 2026-12-04

### Changed

- Unified macOS application update automation toggles into a single Update Mode dropdown with Manual only, Check & notify, and Check & download modes.
- Added backward-compatible UserDefaults preference migration for the unified update mode.
- Localized up-to-date relative check timestamps and the "just now" state across English, Simplified Chinese, and Japanese.

## v1.6.26 - 2026-12-04

### Added

- Added project-scope projection isolation with revision-guarded `expectedUpdatedAt` writes and unavailable-project folding.
- Added a translucent accent highlight for the active project scope.
- Added the unified macOS application updater with resumable streaming downloads, mandatory SHA-256, `TeamIdentifier`, and Rosetta `arm64` validation.

### Changed

- Reworked application update staging and installation around `.app`-less staging, `osascript` administrator elevation, `setsid` relaunch, and quit-time swapping with `waitingForIdle` coordination.
- Shared `AppUpdateIndicatorButton` across desktop surfaces, with 72-hour dismissal and Settings freshness and preference controls.

## v1.6.25 - 2026-12-03

### Fixed

- Project scopes with no persisted configuration now start with empty Skill and Agent selections instead of inheriting the global configuration.
- Project Group Cards and project inspection no longer report Skills or Agents as enabled before they have been applied to the project.

## v1.6.24 - 2026-12-03

### Added

- Added complete recent-project listing with pagination metadata and desktop refresh coverage.
- Added Agent session project-path discovery improvements with source-specific parsing and parser-cache invalidation.
- Added project-scope Skill and Agent configuration coverage for desktop refresh and relaunch flows.

### Fixed

- Removed the ten-project limit from the desktop recent-project list.
- Preserved discovered projects through cache-backed refreshes and desktop restarts.

## v1.6.23 - 2026-12-01

### Added

- Added shared Installed Group configuration state across the Import, Home, Detail, and menu bar surfaces.
- Added queued configuration saves, retryable failures, conflict detection, read-only handling, and project-scope isolation.

### Changed

- Installed Group edits now preserve the latest user intent while a save is in flight.
- Desktop configuration saves now use the shared mutation coordinator and expose their state in the UI.

## v1.6.22 - 2026-12-01

### Fixed

- Removed Swift concurrency warnings from the desktop window activation path.
- Replaced the deprecated `hdiutil create` packaging command with `diskutil image create from`.
- Cleared the dedicated Swift packaging scratch directory before each desktop build to avoid stale module cache warnings.

## v1.6.21 - 2026-11-29

### Added

- Added the built-in `ask-skillflow` skill for finding and comparing local skills through the machine-readable `skill-flow find` command.
- Packaged `ask-skillflow` with its OpenAI agent metadata in the built-in Skill Flow source.

### Changed

- Refreshes an existing built-in Skill Flow source when packaged resources change during bootstrap.
- Preserves existing skill selections and agent targets while registering newly packaged built-in skills.

### Fixed

- Existing installations now discover and register new built-in skills after upgrading Skill Flow.

## v1.6.20 - 2026-11-25

### Changed

- Upgraded the interactive CLI TUI to Ink 8 with React 19.3 and raised the CLI runtime requirement to Node.js 22 or newer.
- Updated the TUI terminal output typing for Ink 8 while preserving terminal resize and width handling.

### Fixed

- Refreshed the lockfile so clean installs resolve Ink 8 instead of the blocked Ink 6.8 package.

## v1.6.19 - 2026-11-20

### Added

- Added desktop metadata, labels, short labels, paths, and identity colors for ten built-in icon-backed agents, including Antigravity, DeepSeek Harness, Junie, Mistral Vibe, OpenHands, Qoder, Qwen Code, Zencoder, Kilo Code, and Goose.

### Changed

- Added a separate Antigravity desktop configuration entry so its global skills mount at `~/.gemini/config/skills` and its project skills use `.agents/skills` alongside Gemini CLI.

### Fixed

- Detects Antigravity installations under both `~/.gemini/config` and `~/.gemini/antigravity` while preserving the existing write location.

## v1.6.18 - 2026-11-06

### Added

- Added shared Agent display ordering across Home, Group Cards, Import, Menu Bar, and Settings.
- Added measured overflow popovers for dense Agent and Skill rows in Group Cards.
- Added durable desktop workspace persistence for Agent visibility and group tags under the Skill Flow state root.
- Added CLI first-use guidance after `add`, including the registered group and the next `list --ids` step.

### Changed

- Sorted Home Source Type and default Tag filters by the number of associated Groups within the active Project Scope.
- Preserved hidden Agent preference slots and migrated historical tag ordering into explicit default or custom modes.

### Fixed

- Prevented desktop presentation state from being lost or overwritten by stale cross-process snapshots during upgrades and relaunches.
- Kept Group Card, sidebar, Import, and Settings Agent ordering synchronized after drag and restart.

## v1.6.17 - 2026-11-01

### Fixed

- Prevented project-scope persistence from overwriting Agent display preferences with stale state during app upgrades or overlapping launches.
- Reloaded the latest shared group-tag collection before initializing missing group entries, preventing stale snapshots from clearing saved tags.
- Added regression coverage for overlapping desktop package writes and kept release metadata aligned across the workspace.


## v1.6.16 - 2026-10-28

### Added

- Added `agent-qa`, Vercel Skills, and Matt Pocock's engineering skills to the desktop recommendation catalog.
- Added unified built-in source metadata shared by core source discovery and desktop recommendations.

### Changed

- Ordered recommendation Groups by their category sequence instead of appending newly added Groups at the end.
- Updated desktop status icons and import action states for queued, loading, success, timeout, and failure states.

### Fixed

- Preserved real mouse click behavior for Agent and Skill controls in Home Group cards.


## v1.6.15 - 2026-10-27

### Fixed

- Activated the macOS main window reliably after launch so real mouse events reach Skill Flow instead of the previously active application.
- Removed the inactive whole-card gesture from Home group cards so Agent and Skill controls receive direct mouse hit testing.
- Preserved the normal saving state and existing group configuration while fixing real mouse clicks.


## v1.6.14 - 2026-10-27

### Added

- Curated the built-in skill discovery catalog around 12 general, engineering, QA, browser, frontend, and Chinese content sources.
- Added scoped built-in catalog entries for agent-qa, Vercel Skills, agent-browser, Vercel Agent Skills, and Matt Pocock's engineering skills.

### Changed

- Limited checked-out built-in catalog search results to the same five results per source as remote catalog searches.
- Removed low-signal, duplicate, redirected, and narrowly focused sources from the default built-in recommendation list while keeping them available through explicit source addition.

## v1.6.13 - 2026-10-26

### Fixed

- Preserved the saved desktop skill list when workspace bootstrap is blocked by an interrupted-operation recovery error.
- Added a warning state and a persisted-list fallback instead of presenting an empty Home screen after restart.
- Split a Swift usage-ranking expression so the release build remains compatible with the current Swift compiler.

## v1.6.12 - 2026-10-18

### Fixed

- Ended each desktop group card's loading state as soon as that group finishes during Update All, including unchanged and failed groups, without waiting for the rest of the batch.
- Kept queued and updating states synchronized with per-source progress while preserving the existing UI and protected update ordering.
- Ignored stale or duplicate progress frames and cleared pending loading states after bridge failure or timeout.

## v1.6.11 - 2026-10-03

### Changed

- Included source locators alongside stable IDs in `skill-flow list --ids` and clarified first-use installation and configuration guidance.
- Consolidated protected-operation recovery and removed redundant desktop bridge and project-inspection forwarding layers.
- Centralized managed source lifecycle orchestration for add, import, update, repair, and uninstall flows.
- Kept CLI, TUI, desktop bridge, and persisted state contracts stable while reducing runtime composition-root responsibilities.

### Fixed

- Prevented duplicate warnings from being returned during failed source updates.

## v1.6.10 - 2026-09-18

### Changed

- Updated the CLI and all internal workspace packages from `1.6.9` to `1.6.10`.

### Fixed

- Isolated linked Group import and update recovery transactions to the Group being changed, so unrelated deployment drift can no longer surface as a `502` bridge failure.
- Preserved collision-safe deployment naming from the full enabled Group set without applying neighboring Groups inside the active transaction.

## v1.6.9 - 2026-09-15

### Added

- Added read-only Project Doctor diagnostics for explicit project paths through the CLI and shared runtime.

### Changed

- Kept the desktop surface focused on existing global maintenance behavior; Project Doctor reports are CLI-only.

### Fixed

- Preserved unavailable project-path attribution and uncertainty across deployment naming alternatives.

## v1.6.8 - 2026-09-12

### Added

- Added read-only `agents/*.yaml` / `*.yml` document tabs and file-tree entries in the macOS Skill detail view.
- Added supported `references/*.md` entries to the Skill file tree, with direct selection of every supported document.

### Fixed

- Rendered YAML files as syntax-highlighted code blocks without parsing metadata, including safe handling of embedded Markdown fences.

## v1.6.7 - 2026-09-01

### Changed

- Updated the CLI and all internal workspace packages from `1.6.6` to `1.6.7`.
- Kept active Group detail ownership scoped to the current route and project while source updates complete.

### Fixed

- Refreshed the currently open macOS Group detail immediately after a committed single or bulk Update, including Skill documents, statistics, and the file tree.
- Rejected stale inspect completions, preserved the last usable detail on refresh failure, retried failed refreshes on re-entry, and reconciled selection when an update removes the selected Skill.

## v1.6.6 - 2026-08-31

### Added

- Added documented, contrast-checked identity colors for built-in Agents and a dedicated WorkBuddy icon asset.

### Changed

- Updated the CLI and all internal workspace packages from `1.6.5` to `1.6.6`.
- Simplified Usage summary metrics by removing the redundant chat/call-record count.
- Applied Agent identity colors to Agent series in Daily Trend and to the top-Agent ranking dots while keeping Group Card icons neutral.
- Updated selected Skill and Agent ranking rows to use the active theme accent for clearer selection feedback.

### Fixed

- Extended the Settings scroll surface to the full window width so its vertical scroll indicator sits against the window edge.
- Restored distinct Agent colors in the Usage top-Agent ranking instead of rendering every indicator as muted gray.

## v1.6.5 - 2026-08-31

### Changed

- Updated the CLI and all internal workspace packages from `1.6.4` to `1.6.5`.

### Fixed

- Stabilized unsigned macOS updates with a bundle-level ad-hoc signature, a designated requirement tied to each architecture's existing Bundle ID, sealed resources, and release-time removal of inherited download metadata, so approved installations no longer require a repeated `sudo xattr` workaround after every same-architecture update.

## v1.6.4 - 2026-08-31

### Added

- Added 10 icon-backed Agent deployment targets, bringing the catalog to 32 targets while preserving all existing target IDs, ordering, paths, and deployment strategies.
- Added bundled icons for Antigravity, DeepSeek Harness, Goose, Junie, Kilo Code, Mistral Vibe, OpenHands, Pi, Qoder, Qwen Code, and Zencoder, and assigned OpenClaw its dedicated icon.

### Changed

- Updated the CLI and all internal workspace packages from `1.6.3` to `1.6.4`.
- Clarified desktop copy for local discovery, maintenance actions, Usage loading and recovery states, and custom date-range validation across English, Simplified Chinese, and Japanese.

### Fixed

- Limited every newly added Agent to its declared global scan root; documented project paths remain project-scope references and are not treated as extra user-level compatibility roots.

## v1.6.3 - 2026-08-30

### Added

- Added a responsive daily activity calendar with rolling 12-month and calendar-year views, localized month and weekday labels, and per-day Skill invocation tooltips.

### Changed

- Updated the CLI and all internal workspace packages from `1.6.2` to `1.6.3`.
- Localized the remaining desktop interface copy and fallback labels in English, Simplified Chinese, and Japanese.
- Moved Usage range controls into the Daily Trend heading so they only affect the trend chart.

### Fixed

- Centered the Usage dashboard at its maximum content width while keeping the vertical scroll indicator aligned to the window edge.
- Loaded long-range activity history independently from Daily Trend filters so switching trend ranges no longer changes the activity calendar.

## v1.6.2 - 2026-08-29

### Changed

- Updated the CLI and all internal workspace packages from `1.6.1` to `1.6.2`.
- Reduced desktop launch and home-screen work through cached workspace bootstrap, shared card projections, precomputed sorting, bounded geometry tracking, and cached visual metadata.
- Parallelized independent update checks and import preparation with bounded concurrency while preserving serial recovery-journal commits.
- Simplified import discovery, runtime mutation, desktop parsing, detail enrichment, and persisted cache boundaries by removing superseded compatibility paths and dead state.
- Reduced Detail, Usage, Settings, and Import rendering work through bounded revisions, indexed heatmap activity, localized hover state, and visible-card prefetching.
- Skill and target toggles now finish immediately after Apply completes instead of enforcing an artificial delay.

- Local Skill scan bridge responses now expose only `localScanGroups`, and the macOS app consumes their final import-choice shape directly.
- Local Skill scan now derives groups only from observed local paths and content hashes; legacy Agents lock origin inference is no longer part of scan behavior.
- Removed unused persisted local import-choice snapshots from preferences; migration and settings writes now discard those rebuildable legacy fields.
- Simplified disposable import preparation records to retain only checkout, lifecycle, retry, and recovery evidence.
- Replaced the unused multi-provider import repository cache envelope with direct Skills source snapshots.
- Recommendation loading now resolves all feeds and cached source cards from one cache read instead of serializing repeated full-file reads.
- Removed the superseded RuntimeManifestView mutation helper chain now that source authority and deployment reconciliation own final mutations.
- Exact GitHub import searches now use ImportDiscovery caching, stale fallback, and in-flight request sharing instead of bypassing the discovery boundary.
- Removed obsolete whole-cache and update-preflight entry points superseded by granular cache writes and structured update prechecks.
- Import Data cache entries now persist only expiry and consumed payloads; query/feed/repository keys no longer duplicate identity or unused timestamps inside each entry.
- Desktop import locator and detail document parsing now have dedicated owners instead of compatibility copies on the app-wide view model.
- Desktop detail titles now use the production title policy directly, including polluted shell-output rejection and normalized repository or ClawHub fallbacks.
- Desktop document Tab/Descriptor conversion now lives on the document models instead of duplicated app-wide view-model helpers.
- Desktop detail caching now uses one comprehensive revision policy, including nested stats, file-tree, document, target, and Skill presentation changes.
- Desktop file-tree documents now render directly from tree items without unused line models or placeholder conversion adapters.
- Desktop Home cards and Detail views now share one single-flight enrichment cache and recursive overlay policy, avoiding duplicate requests and stale appended leaf payloads.
- Removed superseded update parsing, file-tree, toast, uninstall-selection, and label helpers from the desktop app-wide view model.
- Removed unused Import/GitHub integration exports and a stale handwritten declaration that no longer matched the TypeScript implementation.

### Fixed

- Desktop detail links now reject sibling directories whose names merely share the managed repository path prefix.
- Detail views now publish completion when background warmup finishes, preventing stale loading state without refreshing Home.

## v1.6.1 - 2026-08-27

### Changed

- Updated the CLI and all internal workspace packages from `1.6.0` to `1.6.1`.
- Simplified macOS Usage navigation so the home toolbar is the single entry point.

### Fixed

- Removed the duplicate Usage Analytics card from the macOS home sidebar.

## v1.6.0 - 2026-08-24

### Added

- Added local Skill Usage collection across supported Agent session and trace formats, with modular collectors for Codex, Claude Code, ZCode, OpenCode, Pi, Kimi Code, and WorkBuddy evidence sources.
- Added a desktop Usage dashboard with time-range presets, hourly activity, daily trends, Skill and Agent filtering, usage totals, and top-Skill and top-Agent rankings.
- Added persisted Usage observations and a shared analytics snapshot contract for CLI bridge and desktop consumers.

### Changed

- Updated the CLI and all internal workspace packages from `1.5.10` to `1.6.0`.
- Skill runs now use explicit Agent-specific evidence rules and count every accepted invocation without de-duplicating the total run metric.
- Usage collection remains local and only extracts whitelisted metadata required for Skill, Agent, time, project, and session attribution.

### Fixed

- Fixed Codex Usage coverage so active and archived sessions are both scanned without treating generic tool calls as Skill invocations.
- Fixed ZCode, OpenCode, and WorkBuddy parsing so only completed, attributable Skill calls enter the primary count.
- Fixed Usage chart reconciliation, heatmap sizing, trend tooltip positioning, and Skill/Agent filter totals in the macOS dashboard.

## v1.5.10 - 2026-08-22

### Added

- Added macOS Quit recovery for protected update and final import operations.
- Added recovery journal validation for managed checkouts, authority snapshots, import preparation state, and owned target projections.

### Changed

- Updated the CLI and all internal workspace packages from `1.5.9` to `1.5.10`.
- Desktop final import now commits through the explicit prepare/commit boundary used by the recovery workflow.
- Desktop Quit now cancels active managed helpers and blocks new protected mutations until interrupted recovery is resolved.

### Fixed

- Fixed interrupted desktop updates and imports leaving the app unable to distinguish committed state from incomplete work.
- Fixed target recovery so externally changed target files produce `RECOVERY_TARGET_CONFLICT` instead of being overwritten.
- Fixed desktop helper timeout handling so ordinary command timeouts keep helper-only termination while Quit cancellation stops the full helper process group.

## v1.5.9 - 2026-08-21

### Changed

- Updated the CLI and all internal workspace packages from `1.5.8` to `1.5.9`.
- Unified managed checkout ownership, canonical path, symlink, and branch identity handling for Git source lifecycle operations.

### Fixed

- Fixed batch Git source updates so each successful source persists its checkout and lock state before later sources continue.
- Fixed rollback handling so checkout cleanup, lock restoration, and source authority write failures preserve enough context to recover safely.
- Fixed GitHub source import fallback by trying SSH, HTTPS, and archive download paths consistently.

## v1.5.8 - 2026-08-16

### Added

- Added externally managed skill sources with explicit adoption, observation, version checks, and confirmation-gated update delegation.
- Added CLI and bridge commands for adopting, inspecting, configuring, updating, and removing external sources.

### Changed

- External source paths are now kept outside Skill Flow ownership: they are never copied, linked, deployed, repaired, or deleted by managed lifecycle operations.
- Added collision blocking when a managed projection would overwrite an externally observed path.
- Updated the CLI and all internal workspace packages from `1.5.7` to `1.5.8`.

### Fixed

- Fixed externally installed skills being treated as Skill Flow-managed sources, which could create a divergent checkout and bypass the tool's official update path (#12).

## v1.5.7 - 2026-08-16

### Added

- Added a Git source fast path that skips refetching when the remote default HEAD is unchanged and the managed checkout still matches its locked leaf hashes.
- Added explicit repair results and audit details for missing or drifted managed checkouts, including CLI, TUI, and desktop feedback.

### Changed

- Git remote preflight now uses a single short timeout and falls back conservatively to a full update when verification is unavailable.
- Managed skill leaf hashing now accounts for safe relative symlinks and rejects absolute or escaping symlinks before deployment.
- Updated the CLI and all internal workspace packages from `1.5.6` to `1.5.7`.

### Fixed

- Fixed unchanged remote sources being skipped even when their local managed checkout was missing, incomplete, or locally modified.

## v1.5.6 - 2026-07-18

### Added

- Added a dedicated deployment reconciler in the shared query runtime, with focused coverage for deployment state coordination.
- Added centralized bridge payload decoding and tests for the supported desktop payload shapes.

### Changed

- Narrowed desktop query and command facades so runtime dependencies and bridge responsibilities are explicit.
- Reduced reverse dependencies in desktop detail, import, collection, and main view-model logic while preserving the existing user workflows.
- Updated the CLI and all internal workspace packages from `1.5.5` to `1.5.6`.

### Fixed

- Improved consistency of desktop deployment reconciliation and bridge-backed state transitions through the refactored runtime seams.

## v1.5.5 - 2026-07-13

### Changed

- Updated the CLI and all internal workspace packages from `1.5.4` to `1.5.5`.
- Extended desktop bridge network timeout for `update` and `add` (5 minutes) and raised provider/archive fetch budgets for unstable networks.
- Multi-source skill-group updates continue when individual groups fail and report typed partial results (`failed[]`, `status: partial`).
- Extracted desktop `GroupOperationCoordinator` as the sole owner of update/import queue drain and card phase publishing.

### Fixed

- Fixed online skill update/import failures caused by short default timeouts (#10).
- Fixed multi-group update paths that could leave checkout disk state and lock metadata inconsistent when a later group failed.
- Fixed bulk update toasts that could claim full success when some groups failed.
- Added git command timeouts and retries for transient clone/archive network errors.

## v1.5.4 - 2026-07-13

### Added

- Added built-in Grok Build deployment target (`grok-build`) with managed global path `~/.grok/skills/` and documented project path `.grok/skills/`.
- Added a session-scoped desktop Group Operation Queue so users can enqueue multiple skill-group updates and imports without waiting for the current job to finish.
- Added per-card Queued vs Running feedback for desktop update and import operations.
- Added Shared Desktop Suite storage for Desktop Workspace Memory (agent display visibility and group tags) so production and dev desktop packages share organization state on one Mac.

### Changed

- Updated the CLI and all internal workspace packages from `1.5.3` to `1.5.4`.
- Changed desktop bridge mutations to serialize instead of rejecting concurrent writes.
- Changed Home Update All to enqueue as one bulk update that absorbs matching single-group updates already in the queue.
- Changed desktop group-card detail open to the header region (title / byline / stats) instead of the whole card.

### Fixed

- Fixed multi-group update and import flows that blocked or failed after the first concurrent action.
- Fixed accidental detail navigation when interacting with agents, skills, or tags on a group card.

## v1.5.3 - 2026-07-01

### Added

- Added a shared bridge command catalog fixture that is checked by both TypeScript and Swift tests.

### Changed

- Updated the CLI and all internal workspace packages from `1.5.2` to `1.5.3`.
- Changed CLI bridge dispatch to use a handler table derived from the shared command catalog.
- Moved desktop bridge timeout metadata next to the Swift `BridgeCommand` model.

### Fixed

- Fixed bridge command drift risk by keeping TypeScript command parsing, CLI handlers, and Swift commands covered by the same catalog.

## v1.5.2 - 2026-06-29

### Added

- Added CLI migration and source-management commands for warning visibility, group enablement, all-skill target selection, and manifest imports.

### Changed

- Updated the CLI and all internal workspace packages from `1.5.1` to `1.5.2`.
- Changed desktop update checks to prefer GitHub Release data from the GitHub CLI when available.

### Fixed

- Fixed empty CLI selections after duplicate filtering so invalid target updates are rejected cleanly.
- Fixed detected agent refresh so desktop target lists stay aligned after local agent roots change.
- Fixed built-in agent detection so agents installed at root directories are discovered.

## v1.5.1 - 2026-06-25

### Changed

- Updated the CLI and all internal workspace packages from `1.5.0` to `1.5.1`.

### Fixed

- Fixed local scan import so skills imported from agent target directories are replaced by managed symlinks, while skills imported from manual local directories keep their original source directory unchanged.
- Fixed local scan import symlink replacement so the replacement decision stays local to the import cleanup path and does not change persisted observed-target metadata.

## v1.5.0 - 2026-06-24

### Added

- Added an in-app DMG update flow in the macOS desktop app: Settings now surfaces the latest release, lets users trigger an in-place DMG install, and re-launches the app when the new version is ready.
- Added localized install confirmation copy for the desktop update flow (English, Simplified Chinese, Japanese).
- Added a release process document describing the GitHub Release pipeline used to ship desktop artifacts.

### Changed

- Updated the CLI and all internal workspace packages from `1.4.9` to `1.5.0`.

### Fixed

- Fixed macOS import target projection so the visible agent list matches the targets recommended to users.
- Fixed macOS import target filtering so fallback targets are not silently dropped.
- Fixed macOS import page agent visibility so locally managed targets remain selectable.
- Fixed WorkBuddy and Kimi Code icon rendering in the macOS agent selector.
- Fixed the `doctor` service so missing managed target roots no longer fail the diagnosis.
- Fixed macOS update installer validation to reject unsupported payloads and keep DMG paths inside the expected staging directory.

## v1.4.9 - 2026-06-23

### Added

- Added Kimi Code, WorkBuddy, and CodeBuddy as built-in deployment targets.
- Added bundled macOS target icons for Kimi Code and CodeBuddy, with WorkBuddy sharing the CodeBuddy icon.

### Changed

- Updated the CLI and all internal workspace packages from `1.4.8` to `1.4.9`.
- Changed the default built-in target order across CLI, bridge, and macOS desktop surfaces.
- Changed built-in target detection so detection roots can differ from managed write roots.

### Fixed

- Fixed deployment to create missing managed target roots before writing skills.
- Fixed macOS import target lists so visible fallback targets are enforced while local source targets remain available.

## v1.4.8 - 2026-06-23

### Changed

- Updated the CLI and all internal workspace packages from `1.4.7` to `1.4.8`.
- Changed macOS target icons to use consistent cropped and padded rendering.

### Fixed

- Fixed macOS home and import search fields so users can clear active search text directly from the field.
- Fixed macOS home search results so matching skills inside a group are highlighted and sorted ahead of non-matching skills.
- Fixed macOS import success refresh so it keeps the user on the import page and preserves prepared recommendation card details.

## v1.4.7 - 2026-06-20

### Changed

- Updated the CLI and all internal workspace packages from `1.4.6` to `1.4.7`.
- Changed macOS import warning presentation so selector-drift warnings prefer the aggregate downloaded-group fallback message when both aggregate and per-selector warnings are present.

### Fixed

- Fixed macOS Skill group imports so stale or missing selected skill selectors no longer block a group that downloaded successfully.
- Fixed desktop import failure and warning messages so user-visible toasts and import-card summaries show numeric issue codes instead of internal bridge or selector code strings.
- Fixed structured bridge failure handling across import, collection, source operation, and project refresh paths so internal command codes are mapped through the shared issue presentation catalog.

## v1.4.6 - 2026-06-19

### Added

- Added ZCode as a desktop deployment target so Skill groups can be deployed into ZCode's local skill directory.

### Changed

- Updated the CLI and all internal workspace packages from `1.4.5` to `1.4.6`.
- Changed macOS desktop state management so home, import, detail, collection, and source operations share the split view-model state paths without parallel route or import state.

### Fixed

- Fixed macOS desktop group tags after app updates so saved tags migrate from legacy source, locator, and repository keys into the stable tag store instead of disappearing from installed Skill groups.
- Fixed combined Skill group cards so their visible tags are derived from member groups, merged in order, de-duplicated, and capped at the normal tag limit.
- Fixed macOS import installed-state refresh, collection display names, detail document caching, renamed group title stability, project-scoped deployment rows, and recently-updated indicators after source refreshes.

## v1.4.5 - 2026-06-15

### Changed

- Updated the CLI and all internal workspace packages from `1.4.4` to `1.4.5`.
- Changed app bootstrap so installed builds register the built-in `skill-flow` group from packaged resources instead of requiring a manual local import.
- Changed CLI publish staging and macOS desktop helper packaging so the built-in `skills/skill-flow` resource ships with release artifacts.

### Fixed

- Fixed fresh installs where the home page could not show the built-in `skill-flow` group because the packaged app had no runtime-managed local source yet.
- Fixed built-in group bootstrap after missing-checkout pruning so the `skill-flow` group can be re-registered automatically without enabling any skills or targets.

## v1.4.4 - 2026-06-14

### Changed

- Updated the CLI and all internal workspace packages from `1.4.3` to `1.4.4`.
- Changed macOS desktop import bridge requests to use a longer timeout for import search, preview, preparation, commit, and source import commands.

### Fixed

- Fixed first-run macOS group imports that could wait on slow provider or checkout work and then fail with a generic bridge timeout before the import runtime returned a structured result.
- Fixed recommended import cards so recommendation decoration preserves the need to load skill details before import.

## v1.4.3 - 2026-06-11

### Changed

- Updated the CLI and all internal workspace packages from `1.4.2` to `1.4.3`.
- Tightened the macOS import preview protocol so preview skills use explicit `providerSkillId`, `uiId`, `selector`, and `selectorAliases` fields.

### Fixed

- Fixed importing a single selected skill from GitHub skill groups when the preview selector path differs from the visible skill id.
- Fixed `VintLin/action-browser` search previews so root-level skills appear in the Group Card instead of rendering an empty skill list.
- Fixed legacy or incomplete preview skill payloads so the import page fails with a clear invalid-preview state instead of silently guessing selectors.

## v1.4.2 - 2026-06-10

### Changed

- Updated the CLI and all internal workspace packages from `1.4.1` to `1.4.2`.
- Changed macOS Skill group cards so the visible skill count is derived from rendered skills instead of cached snapshot statistics.
- Changed original-name hover popovers to keep a short dismiss grace period so tiny pointer movement does not replay the tooltip animation.

### Fixed

- Fixed stale Skill group counts after refreshing a group whose selected skills changed.
- Fixed renamed Skill groups losing author/source metadata rows after sparse enrichment responses.
- Fixed renamed Skill groups so the original-name info indicator still appears after relaunch.
- Fixed original-name tooltip sizing and clipping so long names fit and the popover can escape the group card bounds.

## v1.4.1 - 2026-06-08

### Changed

- Updated the CLI and all internal workspace packages from `1.4.0` to `1.4.1`.

### Fixed

- Fixed macOS Skill group tags so default recommendation tags are persisted as normal editable tags instead of being recalculated on refresh.
- Fixed group tag storage to use stable GitHub repository, locator, or source keys so refreshed group data no longer makes tags disappear or change unexpectedly.
- Fixed imported recommendation identity matching for GitHub HTTPS, SSH, shorthand, and trailing-slash locator forms.

## v1.4.0 - 2026-06-08

### Added

- Added built-in MiniMax Code target support for deploying selected skills to `~/.minimax/skills/`, displaying `.mavis/skills/` as its project path, and discovering `.mavis/skills` source layouts.
- Added the `migrate-state --to v2` CLI flow, migration status inspection, and state authority rebuild coverage so existing Skill Flow installs can move into the v2 state layout explicitly.
- Added a dedicated import-preparation cache and stale-preparation recovery flow across query runtime, CLI bridge, and desktop bridge paths.
- Added curated recommendation metadata, localized recommendation copy, and recommendation ordering tests for the macOS import screen.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.11` to `1.4.0`.
- Replaced the old `*-v2` state authority/service surface with the current `state-store`, `state-schema`, projection, and source-authority modules as the single runtime path.
- Changed desktop import behavior so group import always operates on the full group, while skill and agent choices only control post-import selection state.
- Changed the macOS import screen to use one grid layout for recommendations, search results, and local scan results, with clearer import button states and localized local-scan metadata.
- Changed recommended groups to expose only one preset tag by default, so import-page badges and imported local group tags stay aligned.

### Fixed

- Fixed import-page auto preview and local preview paths so entering the import screen no longer eagerly prepares downloads or creates `catalog/import-preparations` cache entries.
- Fixed stale import preparation handling so desktop import retries can recover from missing or expired prepared sources instead of failing silently.
- Fixed import cards that stayed stuck in `Loading skills...` when preview state was idle or when legacy `previewState` fields leaked through candidate payloads.
- Fixed local-scan import cards so source agents stay visible and locked appropriately, local-scan subtitles are localized, and empty header spacing no longer appears between summary lines and the divider.
- Fixed recommended-group import tagging so imported local groups no longer receive hidden secondary recommendation tags that the UI does not show.

## v1.3.11 - 2026-06-03

### Added

- Added a macOS Skill group editor entry in the home header for creating combined groups, merging existing groups, and restoring merged groups.
- Added virtual Skill group support across storage, query runtime, CLI bridge commands, desktop bridge payloads, and deployment planning.
- Added search inside the Skill group editor so users can filter by author, group, and skill names before selecting items.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.10` to `1.3.11`.
- Changed the group editor to open immediately with a loading state while the available group and skill data is prepared.
- Changed local and combined group author labels to use localized display names, including `本地` / `local` and `组合` / `combined`.
- Changed merged group selection copy and rows so group authors are visible when similarly named Skill groups are listed.

### Fixed

- Fixed virtual Skill group display names so combined groups keep the user-entered group name instead of showing storage identifiers such as `virtual:skills-2`.
- Fixed group editor tab switching so it reuses a prepared snapshot instead of recomputing group cards during each mode change.
- Fixed editor layout spacing so the skill list can stretch before the footer actions instead of leaving excess empty space.
- Fixed source and deployment synchronization for virtual groups so selected skills and targets are cleared and restored consistently.

## v1.3.10 - 2026-05-31

### Added

- Added persisted original Skill group names so renamed groups can still expose the import-time name in the macOS desktop UI.
- Added home-card and detail-header original-name indicators that appear only after a Skill group has been renamed.
- Added Skill group renaming from the macOS detail page, using the same bridge/runtime rename path as the home page.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.9` to `1.3.10`.
- Changed blank Skill group rename submissions to restore the original import-time name.
- Changed desktop Skill group titles to prefer the app-level source display name over `SKILL.md` metadata titles, so metadata edits do not rename groups inside Skill Flow.
- Moved the Skill Flow brand out of the sidebar and into the home header search row to avoid truncation near macOS window controls.

### Fixed

- Fixed legacy imported sources whose original group name could be backfilled from a `SKILL.md` metadata title instead of the import name.
- Fixed original-name hover behavior so the tooltip shows immediately and contains only the original name.
- Fixed the rename dialog so it no longer shows extra reset-hint text.
- Fixed macOS release packaging so the desktop bridge helper is bundled without unnecessary CLI dependencies, npm documentation, or an extra executable copy.

## v1.3.9 - 2026-05-30

### Added

- Added Skill group renaming in the macOS desktop app, with bridge/runtime support and cache handling so custom names persist across refreshed source data.
- Added home-page import handoff for supported source links, including GitHub and GitLab locator forms, so pasted import links can open the import preview directly.
- Added the macOS home sidebar for filtering Skill groups by status, source type, tags, agent applicability, and project scope.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.8` to `1.3.9`.
- Redesigned the macOS home sidebar with a white/surface background, collapsed-by-default filter rows, wrapping expanded chips, full sidebar collapse, and integrated header controls.
- Renamed the Chinese status filter label from `常用` to `置顶` while keeping the pinned concept aligned with existing English and Japanese copy.
- Expanded the macOS home grid when the sidebar is fully collapsed so wider windows can show more cards.

### Fixed

- Fixed sidebar chip prefixes so only tag chips use `#`; source, status, agent, and project options now use plain labels.
- Fixed macOS hidden-titlebar controls so app header buttons remain clickable, traffic-light buttons stay aligned after resize/full-screen transitions, and the app logo/title keep spacing from system buttons.
- Fixed GitLab subgroup locator parsing and archive fallback behavior across backend and import-preview handoff paths.
- Fixed duplicate detail enrichment fetches and stale source-rename responses that could overwrite newer desktop state.
- Improved macOS dev packaging by reusing a valid installed or cached bundled Node runtime before downloading again.

## v1.3.8 - 2026-05-27

### Changed

- Updated the CLI and all internal workspace packages from `1.3.7` to `1.3.8`.
- Local import previews now display skill card names from `SKILL.md` frontmatter `name` before falling back to folder names, OpenAI display metadata, or Markdown headings.

### Fixed

- Fixed local import paths wrapped in single or double quotes so paths copied from shells can be pasted into the desktop import page directly.
- Fixed local import preview selections so nested or similarly named skills resolve by stable relative paths instead of ambiguous display selectors.
- Fixed Hermes Agent icon rendering in desktop group cards and target controls.

## v1.3.7 - 2026-05-07

### Added

- Added built-in Hermes Agent target support for deploying selected skills to `~/.hermes/skills/`.
- Added Hermes Agent desktop labeling, ordering, and icon support alongside the existing built-in agent targets.
- Added `.hermes/skills` source discovery so repositories that already organize skills for Hermes are detected consistently.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.6` to `1.3.7`.
- Updated supported-target documentation to include Hermes Agent in the built-in target list.

### Fixed

- Avoided treating Hermes Agent as a custom-only target now that its writable skills directory is part of the built-in target catalog.

## v1.3.6 - 2026-04-30

### Added

- Added a bundled Node.js `v22.22.2` runtime to macOS desktop release packages so Finder launch no longer depends on shell-managed `node` paths.
- Added package validation that checks bundled Node runtimes for every expected app architecture.
- Added a compact project refresh action beside the macOS home scope switcher so users can rescan recently detected projects without leaving the home screen.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.5` to `1.3.6`.
- Changed Application Update checks to use the GitHub Releases latest redirect instead of the GitHub API.
- Application Update now distinguishes local builds that are newer than the latest published GitHub release.
- Project refresh now uses the same loading, success, and failure toast feedback pattern as skill group updates.

### Fixed

- Fixed the `asdf` / `nvm` desktop launch path where double-click startup could report missing Node.js even though terminal launch worked.
- Fixed Application Update copy that could report an older GitHub release as the current version when the local app build was ahead.
- Fixed silent startup update checks that could consume GitHub requests and leave Settings in a failed update state before the user pressed Check.

## v1.3.5 - 2026-04-12

### Added

- Added a staged CLI publish flow so the npm release now comes from a dedicated publish directory with a sanitized manifest.
- Added a publish guard that blocks direct npm publishing from the source workspace package when internal `@skill-flow/*` dependencies are still present.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.4` to `1.3.5`.
- Expanded npm release verification so it covers the staged publish manifest in addition to the packed tarball.

### Fixed

- Fixed the npm release path so registry metadata no longer advertises unpublished internal workspace packages for the public `skill-flow` package.
- Fixed the regression where `skill-flow@1.3.4` still failed on `npm install -g skill-flow` even though the tarball contents had already been corrected.

## v1.3.4 - 2026-04-09

### Added

- Added a publish-safe CLI packaging flow so the released npm package now carries the internal runtime code it needs instead of depending on unpublished workspace packages.
- Added release verification coverage for package output and workspace version alignment to make broken npm releases less likely.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.3` to `1.3.4`.
- Tightened the npm publish path so the packed `skill-flow` manifest only exposes public runtime dependencies.
- Updated release notes to explain the install repair from the perspective of users upgrading from `v1.3.3`.

### Fixed

- Fixed `npm install -g skill-flow` failing with `E404` when npm attempted to resolve internal `@skill-flow/*` packages from the public registry.
- Fixed the published CLI tarball so a fresh global install now completes and the installed `skill-flow` binary starts normally.

## v1.3.3 - 2026-04-08

### Added

- Added built-in `Trae` target support across CLI, shared runtime, desktop labels, and icon assets.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.2` to `1.3.3`.
- Unified built-in target metadata and custom target handling across bridge, runtime, TUI, storage, and desktop settings flows so agent lists, labels, ordering, and documented paths stay aligned.
- Expanded CLI, shared-types, storage, query, and desktop coverage around target definitions, custom target persistence, bridge payloads, and settings interactions.

### Fixed

- Fixed desktop editable tag cards so the add affordance remains available even when a group currently has no tags.

## v1.3.2 - 2026-04-03

### Added

- Added GitLab archive fallback support for Git-based source imports so GUI and shared runtime flows can still continue when direct clone handling is not available.

### Changed

- Updated the CLI and all internal workspace packages from `1.3.1` to `1.3.2`.
- Included `README.md`, `README.zh.md`, and `LICENSE` in the published CLI package and added release sync helpers to keep those files aligned during pack flows.
- Expanded query, integration, core-engine, and CLI coverage around source lifecycle, naming, preview, and package output behavior.

### Fixed

- Fixed GUI import flows so GitLab sources can complete through the same shared runtime path used by other source types.
- Fixed add preview handling to tolerate legacy lock files instead of failing before projection state is prepared.
- Fixed query source lifecycle tests so they stay isolated from network state during verification.

## v1.3.1 - 2026-04-02

### Changed

- Added a clearer project-scope entry point on the macOS home screen, including tighter menu bar icon coverage around scope state changes.
- Unified desktop group card presentation rules across Home, menu, and import contexts, so compact sizing, loading states, and supporting UI elements stay consistent.
- Polished desktop tag interactions and update-related coverage with cleaner tag presentation, hover-based add affordances, and synchronized release metadata checks.

## v1.3.0 - 2026-04-01

### Added

- The macOS desktop app now supports project-scoped skill views, so you can switch between a global setup and a specific project without mixing drafts and selections together.
- The desktop home screen now shows recent projects, including detected OpenCode workspaces, making it faster to jump back into work you opened recently.
- Local skill groups now show clearer source metadata and preview context, so it is easier to tell whether a group comes from a local install and where it lives.

### Changed

- Home controls on macOS are easier to use, with clearer project scope entry points, larger click targets, and smoother card selection.
- Detail pages on macOS feel more stable during navigation, with faster markdown loading and less jarring refresh behavior when switching between groups.
- The desktop interface now uses more motion and visual feedback across cards, tags, toolbars, settings, and detail navigation, making the app feel more responsive without changing the workflow.

### Fixed

- Fixed cases where global actions could accidentally clear project-specific state.
- Fixed recent-project tracking so the same project is recognized more reliably from normalized paths.
- Fixed markdown detail rendering so content updates refresh correctly and previous scroll position is preserved more consistently.
- Fixed import flows so groups that are already installed locally are shown more clearly and no longer invite redundant import actions.

## v1.2.0 - 2026-03-31

### Changed

- Bumped the CLI and all internal workspace packages from `1.1.0` to `1.2.0`.
- Expanded the macOS release helpers so one release flow can produce Apple Silicon, Intel, and universal installers.
- Reduced redundant packaging work by reusing a single workspace JS build across batch desktop packaging.

### Release Artifacts

- Built and validated macOS desktop release artifacts for `arm64`, `x86_64`, and `universal`.
- Generated release `.dmg`, `.zip`, and `sha256.txt` files for all three desktop targets under `dist/desktop-mac/`.

### Verification

- `npm run build`
- `scripts/release/release-github.sh all`

## v1.1.0 - 2026-03-29

### Added

- Added the monorepo package split around `apps/cli`, `packages/core-engine`, `packages/query`, `packages/shared-types`, `packages/tui`, and `apps/desktop-mac`.
- Added the versioned machine bridge protocol and the `skill-flow bridge --json` entrypoint used by the macOS desktop shell.
- Added the rebuilt macOS desktop surface with home, import, detail, settings, and menu bar quick config flows.

### Changed

- Moved root build and test execution to workspace-aware monorepo scripts.
- GitHub sources now fall back to downloaded ZIP archives when `git` is unavailable, while non-GitHub Git sources still require `git`.
- Desktop bridge failures now surface actionable dependency guidance for missing `node`, `git`, and `npx` and point to the README prerequisites section.
- Updated project documentation to match the current CLI, bridge, desktop, and packaging structure.

### Verification

- `npm run build`
- `npm test`
- `swift build` in `apps/desktop-mac`
- `swift test` in `apps/desktop-mac`

## v1.0.8 - 2026-03-25

### Changed

- `skill-flow add` now hides low-signal duplicate warnings when generated agent skill mirrors are skipped in favor of canonical `source/skills/*` entries.

### Fixed

- Fixed source import so failed `add` attempts no longer remove an existing checkout path.
- Fixed managed cleanup guards so uninstall, config bootstrap pruning, and deployment updates refuse to delete managed roots themselves or unmanaged paths outside the recorded target/source roots.
- Fixed cleanup flows so existing deployments can still be removed after a target root changes by preserving the original managed root in lock state.
- Fixed the file-URL compatibility test to use the sandbox state root, so the full test suite no longer depends on write access to `~/.skillflow`.

### Verification

- `npm run build`
- `npm test`

## v1.0.7 - 2026-03-24

### Added

- Added an interactive `skill-flow add` flow with searchable multi-select steps for skills and agent targets, visible loading phases, an installation summary, and rollback on cancel.
- Added `skill-flow add --skill <id>`, `--agent <target>`, `--yes`, and `--all` so scripted installs can preselect or skip prompts.

### Changed

- `find` now hands candidate installs to the same add flow used by `skill-flow add`, so install behavior, prompts, and completion output stay consistent.
- `config` now uses the same header and selection language as the add flow, refreshes layout on terminal resize, and shows local checkout paths in metadata.

### Fixed

- Fixed config draft restoration so selected skills are preserved even when a source currently has no enabled agent targets.
- Fixed add preparation to reject ambiguous skill selectors and unavailable agent targets before projection, while keeping prepared sources rollback-safe.
- Fixed rendered add installs to avoid duplicate completion output and reduced low-signal status noise in the config header.

### Verification

- `npm run build`
- `npm test`

## v1.0.6 - 2026-03-23

### Changed

- Normalized `add --path` handling so stored requested paths and preselection state stay predictable.
- Added an explicit preselection warning when `add` only scopes the default selection to a subpath.
- Cleaned up generated `find` follow-up commands so root-scoped skills do not emit `--path .`.
- Simplified the `config` top bar so stable-state action hints and low-signal status text are hidden by default.
- Kept the `Skill Flow` title visually stable by rendering it separately from transient status colors.

### Verification

- `npm run build`
- `npm test -- src/tests/add-selection-and-find-command.test.ts src/tests/find-and-naming-utils.test.ts src/tests/source-lifecycle.test.ts src/tests/skill-flow.test.ts`

## v1.0.5 - 2026-03-23

### Changed

- Added `skill-flow add <slug> --from clawhub` support.
- Aligned CLI `--version` output with `package.json`.
- Clarified import-path behavior in the workflow documentation.

### Fixed

- Fixed SSH GitHub locators like `git@github.com:owner/repo.git` being normalized into invalid HTTPS clone URLs.
- Fixed GitHub tree URL imports so `--path` is resolved relative to the tree location.
- Fixed `repair-state` reporting negative removed deployment counts when rebuilding state.

### Verification

- `npm run build`
- `npm test`
- Real CLI smoke tests for:
  - `npm run dev -- --version`
  - `npm run dev -- add find-skills-skill --from clawhub`
  - `npm run dev -- add https://github.com/JimLiu/baoyu-skills/tree/main/skills --path baoyu-translate`

## v1.0.4 - 2026-03-22

### Added

- Added first-class `local` source support under `~/.skillflow/source/local/<source-id>/`.
- Added `WorkspaceBootstrapService` to unify config startup checks, unmanaged skill discovery, import, reconciliation, and audit.
- Added render-first `config` bootstrap with visible boot log output.
- Added render-first `find` flow so search no longer blocks before the UI appears.
- Added persisted source selection mode (`all` vs `partial`) so update behavior for newly discovered skills is deterministic.
- Added bootstrap detection for symlinked skill directories inside known agent roots.

### Changed

- `add <source>` now supports local path, Git, and ClawHub through one ingestion model.
- `config` now performs startup bootstrap before entering the main UI:
  - detect available targets
  - scan agent `skills/` roots
  - import unmanaged external skills into local source storage
  - reconcile inventory
  - normalize bindings
  - audit current projections
- Group display labels now show explicit source context:
  - local: `<name>@local`
  - git: `<repo>@<owner>`
  - clawhub: `<slug>@clawhub`
- Workflow health now incorporates audit results in addition to inventory and metadata state.
- README and README.zh now document local sources, config bootstrap, and unmanaged-skill adoption behavior.

### Fixed

- Fixed `config` and `find` showing no visible progress during slow startup/search work.
- Fixed bootstrap missing agent-root skills that are exposed as symlinks to directories.
- Fixed unmanaged-skill detection to respect target path environment overrides.
- Fixed update replay behavior for newly added skills by preserving source selection intent.
- Fixed real-state bootstrap behavior so already-managed projections are skipped instead of being re-imported.

### Verification

- `npm run build`
- `npm test`
- Test suite passing: `57/57`
