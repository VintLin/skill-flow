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

## Relationships

- **Import Discovery** produces an **Import Draft**.
- An **Import Operation** turns an **Import Draft** into an **Installed Group**.
- An **Installed Group** owns **Group Configuration** within a **Project Scope**.
- **Partial Configuration** keeps the **Installed Group** available for retry.
