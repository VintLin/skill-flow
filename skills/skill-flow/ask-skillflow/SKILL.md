---
name: ask-skillflow
description: Use when the user asks which local skill fits a task, wants to discover or compare installed skills, or describes a goal without naming the skill to use.
---

# Ask Skill Flow

Route a user's task description to the most suitable local skill. Keep discovery read-only and explain the recommendation before any Skill Flow state change.

## Workflow

### 1. Define the task

Turn the user's request into one concise search query that names the work they want done. Keep the user's important constraints, such as product design, debugging, browser automation, research, or document creation.

If the request contains several distinct jobs, split it into at most three search queries and search each one separately.

### 2. Search the local catalog

Run the machine-readable search command:

```bash
skill-flow find "<query>" --json
```

When working from this repository, use the workspace entrypoint if the installed command is unavailable:

```bash
npm run -w skill-flow dev -- find "<query>" --json
```

Parse the JSON array. Prefer candidates with `source: "local"` and `installed: true`. Treat `builtin-git` and `clawhub` candidates as fallback options and label them as such.

When a Chinese query returns no useful result, retry once with concise English equivalents for the main concepts. Use the returned candidate fields and command as evidence.

### 3. Compare candidates

Return at most three candidates. For each candidate, explain:

- the skill name and source
- what the skill does, using its `description`
- why it fits the user's task
- whether it is already installed
- the next command when the candidate can be added

Use this format:

```text
我理解你想完成：<task summary>

推荐 1：<skill name>
适合原因：<concrete reason>
状态：<installed or available from source>

推荐 2：<skill name>
适合原因：<concrete reason>
状态：<installed or available from source>

建议：<the clearest next choice or one follow-up question>
```

Use the user's language for the explanation. Preserve the original skill name and source label so the user can identify the selected skill.

### 4. Resolve ambiguity

Ask one focused question when the top candidates serve different purposes. Offer two or three concrete choices, such as planning a product, designing its interface, or implementing the page.

When one candidate clearly fits, recommend it directly and continue with that skill after the user selects it.

### 5. Handle state changes

Keep search and recommendation read-only. Perform import, enablement, deployment, update, repair, or uninstall only when the user explicitly requests that action.

If the user selects an installed candidate, use that skill. If the candidate is available but not installed, show its `nextCommand` and ask whether the user wants to add it before running a state-changing command.

## Completion criteria

The discovery step is complete when the user has a ranked shortlist of no more than three candidates, a concrete reason for each recommendation, and a clear next choice or one focused question.

Report the command error and stop the discovery step when the local search command fails. Keep the error message and the attempted query visible to the user.
