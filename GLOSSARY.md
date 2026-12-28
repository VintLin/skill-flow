# Skill Flow Glossary

## Language

**Import Discovery**:
The set of skill groups found from a search query, recommendation list, or local scan before the user has completed an import.
_Avoid_: installed group, source configuration

**Import Draft**:
The user's temporary selection of Skills and Agents for a group that has not finished importing.
_Avoid_: saved group configuration

**Import Operation**:
The workflow that prepares and commits a group so it becomes available in Skill Flow.
_Avoid_: configuration save, source update

**Installed Group**:
A skill group that has been registered in Skill Flow and can receive configuration changes.
_Avoid_: downloaded card, import result

**Group Configuration**:
The selected Skills and enabled Agents for an Installed Group within a selected scope.
_Avoid_: Import Draft

**Project Scope**:
The context whose group configuration is being changed, either the global workspace or one selected project.
_Avoid_: source scope, download scope

**Partial Configuration**:
An Installed Group whose source is available but whose requested Agent configuration has not fully applied.
_Avoid_: import failure

**Update Candidate**:
A newer Stable release identified for the installed Skill Flow app before its update artifact has been downloaded and verified.
_Avoid_: available installer

**Downloaded Update**:
A release artifact downloaded for the current app and retained for verification or later installation.
_Avoid_: installed update

**Ready to Install**:
A Downloaded Update whose version, architecture, checksum, and app identity checks have passed and that awaits the user's confirmation to restart.
_Avoid_: installed update

**Install Attempt**:
The user-confirmed transition that replaces the current app with a Ready to Install update and starts the new version.
_Avoid_: silent update

**Rollback**:
Restoring the previously installed app after an Install Attempt fails before the new app is confirmed healthy.
_Avoid_: update retry

**Model Provider**:
A configured language model endpoint (remote OpenAI-compatible vendor, relay, local service, or custom endpoint) that supplies text models to Skill Flow.
_Avoid_: AI engine, LLM backend

**Private Note**:
A user-owned note or summary attached to an **Installed Group** or Skill; may be drafted by a **Model Provider** when empty, while user edits are never overwritten silently.
_Avoid_: separate AI summary, overwritten remark

**Document Translation**:
A cached target-language rendering of a Skill or Group Markdown document keyed by content hash and target language, toggleable alongside the original text.
_Avoid_: localized source file, mutated doc

**Tag Suggestion**:
A candidate Group tag proposed by a **Model Provider** on explicit user request, preferring existing tags and requiring user confirmation before saving.
_Avoid_: auto-tag, forced tag

**Author Grouping**:
A display-only Home view mode that organizes **Installed Groups** by resolved author handle, falling back to individual source grouping when no author is available, without changing underlying source boundaries.
_Avoid_: author virtual group, merged repository

## Relationships

- **Import Discovery** produces an **Import Draft**.
- An **Import Operation** turns an **Import Draft** into an **Installed Group**.
- An **Installed Group** owns **Group Configuration** within a **Project Scope**.
- **Partial Configuration** keeps the **Installed Group** available for retry.
- An **Update Candidate** becomes a **Downloaded Update**, then **Ready to Install** after verification.
- A **Ready to Install** update enters an **Install Attempt** only after explicit user confirmation.
- A failed **Install Attempt** may trigger a **Rollback** while preserving the previous app version.
- A **Model Provider** supplies text models for **Private Note** drafting, **Document Translation**, and **Tag Suggestion**.
- A **Tag Suggestion** becomes a saved Group tag only after explicit user confirmation.
- **Author Grouping** changes only how **Installed Groups** are visually organized on Home, preserving each source's independent identity and **Group Configuration**.
