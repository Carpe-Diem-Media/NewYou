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

The canonical handoff can opt into the reviewed DevCore 1.3.0 engine. From the clean, committed agent worktree, run:

```sh
python3 -m tools.local_verification check-install
python3 .agents/skills/code-change-verification/scripts/handoff.py local \
  --verification parallel --focused 'python3 -m unittest tests.test_devcore_verification'
```

Choose focused tests for the ticket. Parallel admission prefers four workers and adjusts to available capacity. Use `--workers 2` or `--workers 1` for controlled comparisons and `--seed` when pairing measurements. The same executable shares its four-worker budget across consenting worktrees. It owns disposable PostgreSQL, cache compatibility, scheduling, pressure guards and cleanup. The committed adapter owns independent ExUnit coverage, migrations, static checks and selected deep checks. The handoff alone writes the canonical receipt after validating coverage, cleanup and the exact candidate.

The reviewed DevCore release is 1.3.0 at `d5a2a34f3bacdc2a563fcb58d90ccc94c1d91b07`. The approved executable SHA-256 is `82b69a6199eea49a849c014877d70cf4b290b95e96b36091e9bb61f36a238e35`. A missing, incompatible or shadowed executable blocks parallel verification. Install the reviewed release through the centrally governed DevCore installer.

Explicit serial rollback uses the same command with `--verification serial`. Serial is the default until independent cutover approval. A parallel failure leaves diagnostics and no canonical receipt. The handoff does not switch backends automatically. Keep using the normal DevCore TEST profile for focused development. Hosted CI retains its independent evidence rules.
