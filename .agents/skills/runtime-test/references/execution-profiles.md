# Execution profiles

| Profile | Coverage |
| --- | --- |
| Quick | Startup, supervision, DEV database connectivity, queue health, one bounded smoke journey and available recent runtime signals. |
| Full | Quick plus applicable engineering proof, implemented Domain and browser journeys, authorization, lifecycle, async behavior and performance measurements at an ordinary workload. |
| Deep | Full plus explicitly selected concurrency, load, stress, spike, soak, fault injection, restart or recovery checks within approved isolation and limits. |

Run `git status --short`, `git rev-parse HEAD`, `mise current` and `mise exec -- elixir --version`. Read the DevCore contract and run `devcore-project doctor` before database work. Use `mise exec -- devcore-project run dev -- <command>` for DEV and the corresponding `run test` for tests. Keep tests on TEST and use the repository procedure for missing rendered worktree files. Identify any running app before connecting diagnostic tools.

Use synthetic users and provider simulators. Do not run against production, use real payment or messaging providers, reset shared databases, or restart shared infrastructure. Before a disruptive check, verify the disposable target, authorised workload and time limits, abort conditions and cleanup. If isolation or authority is absent, report the affected check as blocked and continue independent safe checks. Never derive permission from a discovered route or action.
