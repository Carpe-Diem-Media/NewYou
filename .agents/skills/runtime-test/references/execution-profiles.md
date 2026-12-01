# Execution profiles

| Profile | Coverage |
| --- | --- |
| Quick | Startup, supervision, DEV database connectivity, queue health, one bounded smoke journey and available recent runtime signals. |
| Full | Quick plus applicable engineering proof, implemented Domain and browser journeys, authorization, lifecycle, async behavior and performance measurements at an ordinary workload. |
| Deep | Full plus explicitly selected concurrency, load, stress, spike, soak, fault injection, restart or recovery checks within approved isolation and limits. |

Run `git status --short`, `git rev-parse HEAD`, `mise current` and `mise exec -- elixir --version`. Read the DevCore contract and run `devcore-project doctor` before database work. Use `mise exec -- devcore-project run dev -- <command>` for DEV and the corresponding `run test` for tests. Keep tests on TEST and use the repository procedure for missing rendered worktree files. Identify any running app before connecting diagnostic tools.

Use synthetic users and provider simulators. Do not run against production, use real payment or messaging providers, reset shared databases, or restart shared infrastructure. Before a disruptive check, verify the disposable target, authorised workload and time limits, abort conditions and cleanup. If isolation or authority is absent, report the affected check as blocked and continue independent safe checks. Never derive permission from a discovered route or action.

## Shared TEST and independent execution

A separate Git worktree, `async: false`, process ownership and VM-local fixture guards do not isolate independent BEAM instances that use the same PostgreSQL allocation.

Inspect the harness's isolation and cleanup contract before it commits durable fixtures, uses unboxed connections, schedules or drains shared queues, creates database fault triggers, starts independent BEAM instances that access shared services, or exercises concurrency or recovery. Use an authorised disposable TEST environment when the harness cannot run safely alongside active worktrees. An existing harness still needs this check.

If isolation cannot be established, mark that check BLOCKED and continue independent safe work. Never reset shared databases, globally remove fixtures, terminate unrelated processes or change shared infrastructure to make a check pass.
