# Execution profiles

| Profile | Coverage |
| --- | --- |
| Quick | Startup, supervision, DEV database connectivity, queue health, one bounded smoke journey and available recent runtime signals. |
| Full | Quick plus applicable engineering proof, implemented Domain and browser journeys, authorization, lifecycle, async behavior and performance measurements at an ordinary workload. |
| Deep | Full plus explicitly selected concurrency, load, stress, spike, soak, fault injection, restart or recovery checks within approved isolation and limits. |

Run `git status --short`, `git rev-parse HEAD`, `mise current` and `mise exec -- elixir --version`. Read the DevCore contract and run `devcore-project doctor` before database work. Use `mise exec -- devcore-project run dev -- <command>` for DEV and the corresponding `run test` for tests. Keep tests on TEST and use the repository procedure for missing rendered worktree files. Before using Tidewave, confirm the live application is the expected DEV instance. Before reading Sentry, confirm approved read access and the intended NewYou project and DEV environment. Sentry export requires explicit DEV configuration and authorisation for any synthetic exporter probe.

Use synthetic users and provider simulators. Do not run against production, use real payment or messaging providers, reset shared databases, or restart shared infrastructure. Before a disruptive check, verify the disposable target, authorised workload and time limits, abort conditions and cleanup. If isolation or authority is absent, report the affected check as blocked and continue independent safe checks. Never derive permission from a discovered route or action.

## Shared TEST and independent execution

A separate Git worktree, `async: false`, process ownership and VM-local fixture guards do not isolate independent BEAM instances that use the same PostgreSQL allocation.

Inspect the harness's isolation and cleanup contract before it commits durable fixtures, uses unboxed connections, schedules or drains shared queues, creates database fault triggers, starts independent BEAM instances that access shared services, or exercises concurrency or recovery. Use the [DevCore disposable TEST workflow](../../../../.devcore/README.md#disposable-test-on-demand) when the harness cannot run safely alongside active worktrees. Select a free loopback port and use `bash tools/disposable_test.sh <port> -- <mix command>`. Verify the allocation before exercising the proof and keep child BEAMs within that allocation. An existing harness still needs this check.

If isolation cannot be established, mark that check BLOCKED and continue independent safe work. Never reset shared databases, globally remove fixtures, terminate unrelated processes or change shared infrastructure to make a check pass.
