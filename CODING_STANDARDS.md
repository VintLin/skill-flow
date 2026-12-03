# Coding Standards

Review-time engineering standards for `skill-flow`. Read during code review alongside `CONTEXT.md` and relevant `docs/adr/` entries.

## Architecture & Internal Evolution

- **Direct internal evolution**: Replace superseded internal types, state machines, and wrappers directly in the same change. Remove dead compatibility `typealias` layers, forwarding adapters, and unused shims once callers migrate.
- **Single authority & locality**: Keep stateful lifecycles (deployment, bridge queries, desktop updater, group operation queue) inside one owning module behind a narrow value-typed interface. Keep platform-specific validation inside the platform adapter rather than downcasting adapters from the coordinator.
- **Extract on real reuse**: Introduce shared components or helpers when two or more live call sites share the same contract; inline speculative abstractions.
- **Domain terminology**: Use the canonical terms from `CONTEXT.md` (`Group Operation`, `Group Operation Queue`, `Quit Shutdown`, `Desktop Workspace Memory`, etc.) across code, tests, and docs. Keep bundle-scoped desktop chrome/update state in `UserDefaults`, isolated from `SKILL_FLOW_STATE_ROOT` and `~/.skillflow/desktop.json`.

## Security, Concurrency & Reliability

- **Enforce ADR security invariants**: Mandatory checks specified in `docs/adr/` (such as SHA-256 checksum verification, URL allowlists, bundle/team code-signature checks, and protected-operation restart gates in ADR 0009) must fail closed. Delete corrupted or rejected artifacts on failure so retries start clean.
- **Quote every shell and AppleScript interpolation**: Escape all dynamic paths and arguments with single-quote shell quoting (`shellQuote`) without wrapping the quoted output in outer double quotes. Capture subprocess stderr on non-zero exit so callers can classify user cancellations (e.g., `osascript` `-128`) reliably.
- **Lock discipline in Swift `@unchecked Sendable` types**: Guard every read and write of mutable state (`FileHandle`, byte counters, `URLSessionTask`, continuations) under the same lock, and steal resources under the lock before closing/canceling outside it.
- **Non-blocking main thread**: Run filesystem/signature verification and network/CLI work off `@MainActor`.

## External Contracts, Localization & Tests

- **External changes carry tests and docs**: Changes to CLI commands, config formats, bridge protocol (`packages/shared-types`), or macOS packaging must include contract tests and synchronized docs (`README.md`, `README.zh.md`, `docs/ARCHITECTURE.md`, `releases/`).
- **Preserve ADR-required E2E coverage**: Refactoring an ADR-governed workflow replaces superseded unit tests while keeping end-to-end coverage across every user-facing entry point (e.g., Home, menu bar, Settings, and detail sheets).
- **Complete localization parity**: Every user-visible desktop string belongs in all three `Localizable.strings` files (`en`, `zh-Hans`, `ja`) and is asserted in `DesktopLocalizationTests`.
- **Focused commits**: Keep refactors, behavior changes, and formatting/docs separated into clean, independent commits.
