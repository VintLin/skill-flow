# RELEASE v1.8.0

## Summary

v1.8.0 is the Agent-First CLI release. It adds a self-describing, read-only-safe command surface designed for AI agents alongside the interactive CLI, and introduces a **Clean Break** for machine-readable CLI output: every CLI `--json` command now emits a single unified `CliEnvelopeV1` object instead of ad-hoc raw payloads. `bridge --json` remains the desktop-only Bridge Protocol 1.0 surface and keeps its raw `BridgeResponse` format.

## Highlights

- **Agent-First CLI Commands**: New first-class commands `skill`, `contract`, `inspect`, `apply`, `enable`, `disable`, `only`, `import preview`, `import prepare`, `import commit`, `check-updates`, `update`, `doctor --readonly` / `--project`, `security scan`, `project list|add|remove|select|status|sync`, `usage snapshot`, and `router status`, plus compact/filterable `list` and `find --json` views.
- **Unified `CliEnvelopeV1` Clean Break**: All CLI `--json` commands now emit one JSON object with `schemaVersion: 1`, `ok`, `command`, `data`, `warnings`, `errors`, and `meta` on stdout; progress goes to stderr. Previous raw JSON shapes are no longer emitted. `bridge --json` is exempt and stays on Bridge Protocol 1.0.
- **Self-Discovery**: `skill-flow skill` prints a concise Agent handbook and `skill-flow contract --json` (optionally `--command <name>`) exposes command metadata, effect levels (`pure-read` / `cache-read` / `state-write` / `destructive`), dry-run support, TTY/confirmation requirements, and the exit-code table.
- **True Read-Only & Dry-Run Safety**: Metadata commands, `list --json`, `inspect`, `doctor --readonly`, and `--dry-run` paths avoid state initialization and writes; destructive commands require `--yes` in non-TTY mode (exit code `4`, `CONFIRMATION_REQUIRED`), and non-TTY interactive commands exit with code `2` (`NON_INTERACTIVE_REQUIRED`).
- **Local CLI Install Verification**: `npm run cli:install-local` builds, packs, installs, and verifies the local global `skill-flow` CLI version and contract output.

## User-visible changes

- **New CLI commands**: `skill-flow skill`, `contract`, `inspect`, `apply`, `enable`, `disable`, `only`, `import preview|prepare|commit`, `check-updates`, `update`, `doctor --readonly|--project`, `security scan`, `project list|add|remove|select|status|sync`, `usage snapshot`, `router status`, and `copy-agent-configuration`.
- **List / Find changes**: `list --json` now returns a `CliEnvelopeV1` envelope with `data.items` and supports `--ids`, `--warnings`, `--compact`, `--status`, `--target`, `--kind`, `--fields`, and `--limit`. `find` requires `--json` in non-TTY mode and returns the same envelope format.
- **Import workflow**: `import preview`, `import prepare`, and `import commit` support two-stage, default-OFF imports with explicit skill/target selection and security-scan acknowledgment.
- **Guardrails**: Interactive TUI commands (`config`, `find` without `--json`, `add` without `--yes/--all`) fail fast with exit code `2` in non-TTY environments. Destructive commands (`uninstall`, `remove`, `project remove`, `repair-state`, `copy-agent-configuration --replace`, `project sync --mode cleanup`) require `--yes` in non-TTY mode and return exit code `4` otherwise.
- **Router inspection**: `inspect-router` / `router status` now accept a `sourceId` filter and report `SOURCE_NOT_FOUND` for unknown groups.
- **Bridge compatibility**: `scan-external-candidates` keeps the `refresh` request field while scanning fresh, and `update` forwards `checkToken` while still re-checking under the mutation lock. Bridge Protocol 1.0 output remains unchanged.
- **Agent skill document**: `skills/edit-skill/SKILL.md` now guides agents to first-class CLI + `--json` workflows instead of Bridge JSON RPC.

## Release Artifacts

- `Skill-Flow-arm64.dmg`
- `Skill-Flow-arm64.zip`
- `Skill-Flow-x86_64.dmg`
- `Skill-Flow-x86_64.zip`
- `Skill-Flow-universal.dmg`
- `Skill-Flow-universal.zip`
- `sha256.txt`

These bundles use stable Bundle IDs and bundle-level ad-hoc signing, not Developer ID signing or Apple notarization.

## Verification

- `npm run check` (`build`, `test`, `verify:invariants`, `test:desktop`)
- `bash scripts/testing/smoke-desktop-updater.sh`
- GitHub Actions `ci.yml` green on the release commit
- `scripts/release/release-github.sh all` (arm64, x86_64, universal build, zip, sha256, and artifact validation)
- `codesign --verify --deep --strict --verbose=2 "dist/desktop-mac/universal/Skill Flow.app"`
- `npm run -w skill-flow publish:release -- --access public` and `npm view skill-flow@1.8.0 version`
- Live GitHub release asset and checksum verification
