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

## Parallel verification

Serial is the canonical default. After independent Master Gate certification, obtain explicit owner approval for each opt-in invocation and select parallel at the canonical handoff:

```sh
python3 .agents/skills/code-change-verification/scripts/handoff.py local \
  --verification parallel --approve-parallel \
  --focused 'python3 -m unittest tests.test_devcore_verification'
```

Choose focused tests for the ticket. The approval flag confirms that the owner approved this invocation. The handoff holds a user-wide lock across NewYou worktrees and requests up to two workers. Use `--workers 1` to request one. Use the handoff as the NewYou opt-in entry point.

Before focused checks or DevCore preparation, the handoff samples host resources for 120 seconds. It requires at least 7 GiB effective available memory, a stable workload and pressure, and at most 16 MiB of host swap-out. Effective memory uses the smallest headroom reported by the host and the calling cgroup's memory limits and high thresholds, including its ancestors. Three consecutive intervals with swap-out also defer execution. The handoff rechecks conditions before launching DevCore and limits admission waiting to one second. After admission, the adapter verifies the launch binding, a sample at most five seconds old, and current pressure before cache preparation or database startup. A busy lock, expired preflight, or unsuitable conditions defer the invocation. Private preflight evidence is saved in the worktree's handoff directory. Diagnose any deferral or failure before explicitly selecting another invocation.

DevCore owns disposable PostgreSQL, cache compatibility, scheduling and cleanup. Its 1 GiB runtime swap-out guard, 2 GiB runtime memory floor and aggregate four-worker limit continue to apply. The NewYou adapter owns independent ExUnit coverage, migrations, static checks and applicable deep checks. The handoff verifies the candidate, evidence and cleanup before writing the canonical receipt.

The reviewed DevCore release is 1.3.1 at `41765e14e55a37fea8d4ed2d0c52034f698df84d`. The approved executable SHA-256 is `7ec4597f8f4ddbc1c82a17f8bea43c8c71d97fae86931ee3b8d51b50e2009406`. A missing, incompatible or shadowed executable blocks parallel verification. Install the reviewed release through the centrally governed DevCore installer.

For explicit serial rollback, select `--verification serial` and omit `--approve-parallel` and `--workers`. Keep using the normal DevCore TEST profile for focused development. Hosted CI retains its independent evidence rules.

Automatic or default parallel adoption requires three comparable passing pairs with at least 20% end-to-end improvement, real two-agent operational acceptance and independent cutover approval.
