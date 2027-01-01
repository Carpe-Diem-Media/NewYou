# Semantic code audits

| Run | Date (UTC) | Profile | Public summary |
| --- | --- | --- | --- |
| [A01](A01.md) | 2026-12-11 | DEEP | 18 findings assessed, 13 families deferred. Six corrections remained at reassessment. |

Each report describes a specific revision. Follow the [current authority routes](../../README.md) and check Plane WELL for ownership, dependencies and live progress before starting work. A finding alone does not authorize a fix.

## Conduct an authorized review

1. Agree on the revision, paths, profile and time limit; use the [semantic audit skill](../../../.agents/skills/elixir-semantic-code-audit/SKILL.md) for the current procedure.
2. Record exact source revision, clean worktree status, tool versions, and applicable scanner configuration. Inventory the selected and excluded paths. Apply the repository's environment and execution safeguards before starting.
3. Perform the separately authorized analysis in private scratch space outside Git. Retain exact inputs, outputs, exit status and scope. Compare overlapping results by owner, behavior and invariant. Distinguish source observations from unexecuted test proposals, and check current Plane work before creating a new task.
4. Review the proposed public summary for disclosure. Keep implementation-specific reproduction details, raw excerpts, host paths and restricted evidence outside public Git. Do not infer distribution authority from a historical artifact or an ordinary green CI result.

## Add a public summary or follow-up

Use the [report template](../../../.agents/skills/elixir-semantic-code-audit/references/report-template.md) as an internal review aid; publish only the cleared summary and aggregate evidence, not automatically the detailed template output. Add one row above for each approved summary. Compare common scope and settings before comparing counts.

Use stable run and finding IDs, such as `A01/F01`, for follow-up tracking. Scanner ordinals can change. A later report should distinguish recurring, corrected, newly discovered and unexamined behavior. A missing clone alone does not prove a fix.

For a focused follow-up retain the detailed receipt in an appropriately restricted record, then publish only the approved disposition and tracking reference. Keep historical observations distinct from current evidence and do not mark proposals as completed tests.
