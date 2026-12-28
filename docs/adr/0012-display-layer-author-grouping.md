# Display-Layer Author Grouping Instead of Virtual Group Merging

## Context

SkillFlow installs each Git repository or local directory as an independent `Installed Group` (`Source`), and already supports user-curated `VirtualGroup` records in `manifest.json` that regroup arbitrary sources and skills. Users want an option to group their Home view by author (falling back to the original repository when no author is known) so multiple repositories from the same author appear together.

## Decision

- Implement **Author Grouping** purely as a **Home display view mode** (`groupBy: "source" | "author"`, persisted in `desktop.json` view preferences and portable UI preferences), without mutating `manifest.json`, `Source` boundaries, or `VirtualGroup` records.
- Resolve each source's author in priority order: platform/Git metadata owner (`ownerHandle` / `owner.slug` / parsed Git URL owner) → `SKILL.md` frontmatter `author` → fallback to displaying the source independently by its own repository/source identity.
- Render Author Grouping on Home using collapsible author section headers containing the existing per-source Group cards, while keeping pinned groups and user-created `VirtualGroup` entries independent.

## Considered Options

- **Auto-merge same-author repositories into `VirtualGroup` records in `manifest.json`**: Rejected because it conflates automatic author grouping with user-curated virtual groups, makes toggling back to repository grouping destructive or lossy, and complicates per-repository update/uninstall/tag ownership.
- **Collapse multiple repositories into a single merged card**: Rejected because each repository has independent update status, git metadata, tags, and detail navigation.

## Consequences

- Switching between "By Repository" and "By Author" is instantaneous, lossless, and never touches `manifest.json`, `lock.json`, or target projections.
- Every repository keeps its own card controls, tags, private notes, and update lifecycle inside its author section.
- Existing `VirtualGroup` workflows remain completely unaffected.
