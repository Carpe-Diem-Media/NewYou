# Local DevCore worktree environment

NewYou uses existing shared DEV and TEST PostgreSQL allocations. Each checkout/worktree has its own Git-ignored `.env.dev.local` and `.env.test.local` files. A new worktree may lack those files without any database or credential fault. The T3 Code worktree bootstrap may render them before an agent starts; verify in the actual worktree regardless.

The canonical startup policy is in [AGENTS.md](../AGENTS.md). If doctor passes initially, proceed without render.

From the current worktree root:

1. Run `devcore-project doctor`.
2. If the only failure is a missing or stale local rendered environment file, run `devcore-project render`, then rerun `devcore-project doctor`.
3. If database connectivity, authentication, role/ownership checks, central credentials or shared services fail, report the non-secret error and stop environment preparation. Do not automatically provision or repair shared state.

`devcore-project render` uses the existing central credentials to write ignored local files; it does not provision roles/databases or rotate credentials.

`devcore-project activate` can provision/alter PostgreSQL roles and databases and reapply credential state. It is **not** a routine worktree bootstrap command or a fallback for every `doctor` failure. Use it only for separately authorised workstation provisioning.

Run Elixir and Mix tasks with the pinned Mise runtime and the selected DevCore profile:

- DEV: `mise exec -- devcore-project run dev -- mix <task>`
- TEST: `mise exec -- devcore-project run test -- mix <task>`

Never print or commit credentials or rendered environment files. Do not start, stop, recreate, reset or delete shared DevCore services or databases. Redis is disabled; both PostgreSQL roles must remain `NOCREATEDB`.

## Disposable TEST on demand

Use ordinary DevCore TEST unless a proof needs an independently owned database. For that case, choose a free loopback port other than the reserved PostgreSQL ports and run from the checkout:

```sh
bash tools/disposable_test.sh 55434 -- mix test test/new_you/local_config_test.exs
bash tools/disposable_test.sh 55434 -- mix check
```

The wrapper requires the local Docker socket, Python 3, OpenSSL and Mise. It creates a fresh PostgreSQL 18.6 container and publishes only the selected port on `127.0.0.1`. Docker must claim that exact port. Use one invocation for related tasks that need the same database, such as `mix do check + check.deep`. Each invocation starts with an empty database.

Mix and its child BEAMs inherit the execution's TEST configuration. Runtime startup verifies the database marker, PostgreSQL version and restricted owner before migrations or tests. Existing CI-only harnesses retain their runner requirements. DEV and shared TEST continue to use the commands above.

The wrapper records the execution ID, intended container name and port in a private `allocation.log` before contacting Docker. After a successful create it appends the returned container ID. Automatic cleanup requires that exact ID and its matching execution label. Failed runs retain available Mix and PostgreSQL logs in the diagnostic directory. Review those logs before sharing them.

If create is interrupted and no ID is recorded, inspect the local Docker daemon for the exact name in the allocation record. Verify the container name and `io.newyou.disposable-test` label against that record, and use the inspected full container ID for any authorised cleanup. A matching port alone cannot establish ownership. If Docker cannot confirm both the name and label, leave the resource untouched.

## Opt-in parallel verification pilot

Use a clean committed worktree based on current `origin/main`. On Linux with Mise and the
local Docker socket, explicitly choose one, two, or four free ports from 55434 through 55437.
Use the same seed for comparisons. Run one consenting pilot at a time on this workstation.

```sh
python3 -m tools.exunit_local --ports 55434 --seed 20601
python3 -m tools.exunit_local --ports 55434 55435 --seed 20601
python3 -m tools.exunit_local --ports 55434 55435 55436 55437 --seed 20601
```

The pilot runs static checks and independent discovery once before assigning complete test
files. Each shard runs through the disposable TEST wrapper in a private checkout. Docker
claims the exact loopback port and the application verifies the database marker before
migrations. The pilot verifies the complete ExUnit identity set, cleanup, source tree, and
freshness of `origin/main` before writing `result.json`. It runs the deep check when the
candidate routes to it, or when explicitly requested with `--deep`.

By default, compatible compiled dependencies are reused under
`${XDG_CACHE_HOME:-~/.cache}/newyou/exunit-local-v1`. The cache validates its manifest and workers
receive private copies. The first run prepares inputs, and `--cold` measures fresh preparation
without deleting an existing compatible cache. Hex's normal download cache remains available.
Each worker compiles the application and builds assets inside its own checkout. Local
timing history uses complete successful results for the corresponding worker profile.
Cache contents and timing weights carry no verification authority.

The command prints the private run directory. See `plan.json` for assignments and the expected
inventory, `result.json` for coverage and metrics, and each worker's log and database records
for diagnostics. Run logs can contain test diagnostics and should stay private. Use Ctrl-C
to cancel, then wait for cleanup. If ownership or cleanup remains uncertain, follow the
allocation-record procedure above before reclaiming anything. Evict old cache and run
directories only when no pilot is using them.

For benchmarks, compare the same candidate and seed with cold and warm inputs and comparable
workstation load. Report full elapsed time, including discovery, the slowest shard, coverage
and cleanup. The one-worker option measures the pilot's serial control. The canonical
`mix check` and existing handoff still govern local verification. Use those commands for
the normal serial workflow and the existing DevCore command for focused tests.
