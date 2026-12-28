# Model Provider Configuration in Core State with Local-Only Secret Storage

## Context

SkillFlow is adding language model capabilities (Private Note drafting, Document Translation, and Tag Suggestion) across a TypeScript core (`packages/*` + CLI/bridge) and a native macOS SwiftUI desktop shell. Users configure OpenAI-compatible remote vendors, relays, local gateways (Ollama, LM Studio, oMLX, Magpie), and custom endpoints as **Model Providers**, and expect non-secret configuration to travel across Macs via SkillFlow's iCloud portable sync while keeping API keys safe and frictionless on unsigned/dev desktop builds.

## Decision

- **Core-owned configuration (`~/.skillflow/ai.json`)**: Store non-secret **Model Provider** definitions (preset, region/plan, Base URL, enabled models, global and per-feature default model bindings, target language override, and feature flags) in `~/.skillflow/ai.json` managed by the TypeScript storage/core-engine packages and exposed to the desktop app via the CLI bridge protocol.
- **Local-only secret store (`~/.skillflow/secrets.json`, mode `0o600`)**: Store **Model Provider** API keys separately in `~/.skillflow/secrets.json` using atomic `0o600` file writes (matching Sourcely's pattern) instead of macOS Keychain, and expose only presence/masked hints (`apiKeyConfigured`, `apiKeyHint`) over non-secret state snapshots.
- **iCloud portable sync boundary**: Include non-secret `ai.json` configuration in the iCloud portable sync bundle under strict schema allowlist validation, and strictly exclude `secrets.json` (and any raw key fields) from portable bundles, exports, and logs. On another Mac, synced remote **Model Providers** appear with their endpoints and model lists intact and show a "needs API key" state until a local key is entered.

## Considered Options

- **Store API keys in macOS Keychain**: Rejected because ad-hoc signed, locally built, and frequently updated macOS apps trigger repeated Keychain authorization prompts and break CLI/headless access to the same state root.
- **Implement Model Provider config solely in SwiftUI `UserDefaults` / App Support**: Rejected because it would split authority away from `~/.skillflow/`, block future CLI/TUI reuse, and complicate iCloud portable bundle validation.
- **Exclude all Model Provider config from iCloud sync**: Rejected because users want Model Provider presets, endpoints, model selections, target language, and feature toggles to carry across their Macs automatically.

## Consequences

- CLI, TUI, and desktop share one authoritative **Model Provider** configuration and OpenAI-compatible invocation layer.
- API keys never leave the local machine or enter iCloud Drive; users only need to paste keys once per Mac.
- Portable sync bundle schema must explicitly allowlist non-secret Model Provider fields and reject any credential-bearing keys fail-closed.
