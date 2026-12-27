# Live Local Source Ownership

## Context

SkillFlow previously recognized two source ownership models:

- `managed`: SkillFlow owns the materialized directory under `~/.skillflow/source/<kind>/<id>` and may promote, replace, back up, roll back, or delete it.
- `external`: SkillFlow observes an externally installed path in read-only mode and never projects it to agent targets.

Users who maintain local skill repositories or workspaces (for example a personal Git-backed `Skills/` workspace) need SkillFlow to scan and project skills directly from their working directory without duplicating `.git` histories or creating stale copies, while guaranteeing that SkillFlow never mutates, moves, or deletes their source files.

## Decision

- Introduce a third local ownership mode represented as `kind: "local"` with `localMode: "live"` (`LocalSourceMode = "copy" | "live"`).
  - Existing `kind: "local"` records without `localMode` continue to mean `"copy"` for full backward compatibility.
  - Existing `managed` and `external` invariants remain unchanged.
- **Live Local Source Capability Matrix**:
  - **Allowed**: in-place read-only scanning (`scanMode: "local-workspace"`), projecting skills to configured agent targets (symlinks pointing directly at the user directory; copy-strategy agents copying leaf directories on demand), and independent path safety validation.
  - **Forbidden**: checkout promotion or `fs.rename` into `~/.skillflow/source/local/`, modifying or replacing the user directory, deleting the user directory on uninstall/removal, and capturing, backing up, deleting, or restoring the user directory in crash-recovery transactions.
  - **Path safety**: `validateLiveLocalPath` resolves `~` and `realpath` and rejects `/`, `$HOME`, any path equal to or inside SkillFlow's `stateRoot`, and any known agent target root.
  - **Detail editing policy**: Live local sources are read-only in Detail in v1 and expose an "Open in external editor" action so edits remain inside the user's own workspace/Git workflow.
- **Recovery Transaction Invariants**:
  - Recovery journals add optional `checkoutOwnership?: "managed" | "live-readonly"` (default `"managed"`).
  - For `"live-readonly"` transactions, the journal records only authority state, managed target projections, and managed project files; it never stores a `checkout` snapshot.
  - Recovery for `"live-readonly"` validates and restores authority state and managed targets only, and never fingerprints, copies, renames, deletes, or restores the user's live directory.
- **Local Availability State vs. Intentional Removal**:
  - Introduce explicit `SourceAvailabilityStatus = "available" | "missing" | "downloading" | "blocked"` on lock records.
  - Transient local unavailability (unmounted volume, path not yet created on another Mac, blocked path, or remote download in progress) updates `availability` without deleting manifest entries, bindings, or projections.
  - Updating or reconciling a live local source whose `localPath` is absent marks `availability: "missing"` cleanly and preserves all authority state.
  - Only explicit user Uninstall removes authority state or produces cross-device removal intent (tombstone).
- **Defensive Schema Validation**:
  - `StateStore` validates `localMode` in both `manifest.json` and `lock.json`:
    - Only `"copy"` or `"live"` are permitted when present.
    - `localMode` is forbidden on non-`local` kinds (`git`, `clawhub`, `collection`).
    - `ownership === "external"` combined with `localMode === "live"` is forbidden.
  - `StateStore` validates `availability` values when present on lock records.
  - Live local locators inside `$HOME` are stored using portable `~/...` notation while external volumes remain absolute paths; `lock.localPath` stores the resolved real path on the current machine.

## Consequences

- Uninstall, failed commit rollback, crash recovery, and update/reconcile on missing directories cannot damage user-owned live directories.
- Legacy `"local"` copy sources keep identical storage semantics when `localMode` is omitted.
- Older or corrupted state files carrying contradictory ownership combinations fail closed in `StateStore` before any filesystem mutation runs.
