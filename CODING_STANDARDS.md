# Coding Standards

- Preserve CLI, bridge, state-file, and desktop packaging contracts when changing them. Add contract tests and update the owning user-facing documentation.
- Keep stateful lifecycles inside their owning module behind narrow value-typed interfaces. Replace superseded internal types directly after callers migrate.
- Use the canonical vocabulary in `CONTEXT.md` across code, tests, and docs.
- Preserve the security invariants in the governing ADRs. Reject invalid artifacts and clear failed temporary state so retries start clean.
- Quote dynamic shell and AppleScript arguments, keep shared mutable Swift state synchronized, and move filesystem, verification, network, and CLI work off `MainActor`.
