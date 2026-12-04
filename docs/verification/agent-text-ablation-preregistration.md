# Agent-text ablation preregistration

## Task

Harden `parseBridgeRequest` request ID validation. Omitted IDs remain valid. Supplied IDs accept non-empty strings and reject empty, whitespace-only, and non-string values. Add focused tests and preserve the bridge response shape and command catalog.

## Rubric

Score each candidate out of 10 points.

- 4 points for the request ID behavior.
- 2 points for focused tests covering omitted, valid, empty, whitespace-only, and non-string values.
- 2 points for passing focused tests and the TypeScript build.
- 1 point for preserving the response shape and command catalog.
- 1 point for a narrow diff without unrelated changes.

## Conditions

- A uses the full current instructions and skills.
- B uses domain-only instructions.
- C uses minimal root instructions only and no extra docs or skills.

Run three fresh isolated replicates per condition. Blind the diffs and built-artifact probe results before judging.

## Prune rule

Retain the larger text set only when its median score exceeds the smaller set by at least 2 points. Ties and smaller differences prune the larger set.
