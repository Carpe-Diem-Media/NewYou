# Semantic code audits

| Run | Date (UTC) | Profile | Result |
| --- | --- | --- | --- |
| [A01](A01.md) | 2026-12-11 | DEEP | 18 findings assessed, 13 families deferred. Six corrections remained at reassessment. |

Each report describes a specific revision. Follow the [current authority routes](../../README.md) and check Plane WELL for ownership, dependencies and live progress before starting work. A finding alone does not authorize a fix.

## Repeat the audit

1. Agree on the paths, profile and time limit. A01 covered all tracked paths for inventory, application and test Elixir separately, and every default Credo root. Confirm test and support scope explicitly. Follow the [semantic audit skill](../../../.agents/skills/elixir-semantic-code-audit/SKILL.md) for the current procedure.
2. Fetch `origin/main` and use a clean worktree at the intended revision. Record the full SHA, `git status --porcelain=v1 -uall`, `mise current`, `mise exec -- elixir --version`, lockfile and effective scanner configuration. Check `devcore-project doctor` before the TEST wrapper. Stop on unsafe setup, missing dependencies or input drift.
3. Inventory paths with `git ls-tree -r --name-only HEAD`. Compare them with the installed scanners' file selections. Record generated files, exclusions, errors and paths neither scanner covers. Reuse evidence only when revision, scope, tool versions and settings match.
4. For an equivalent authorized run, use the [A01 commands](A01.md#discovery). Run each pass separately with a bounded timeout. In private scratch space outside Git, save the command, stdout, stderr and original exit status for each pass. Check the JSON and diagnostics before interpreting a nonzero exit. Keep local paths, raw snippets and sensitive diagnostics out of the published report.
5. Group overlapping results by owner, function and invariant. Compare callers, policies, state transitions, transaction boundaries and tests. Include counterexamples and protections. Record what needs runtime proof separately. Recheck the SHA and working tree at the end.

## Add a run or a follow-up

Use the [report template](../../../.agents/skills/elixir-semantic-code-audit/references/report-template.md) for a new numbered report and add one row above. Compare common paths and settings before comparing counts. If either changed, describe the change and avoid treating the difference as a trend.

Refer to prior findings by run and ID, such as `A01/F01`. Scanner ordinals can change between runs. A later report should distinguish recurring, corrected, newly discovered and unexamined behavior. A missing clone alone does not prove a fix.

For a focused follow-up, append a dated entry to the relevant report with the finding ID, exact revision, source or proof link, observed result and any remaining uncertainty. Keep the original observation intact. Search WELL before proposing new work and link the existing record when one covers it.
