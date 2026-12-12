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

## Owner-pinned campaign DEV binding

The owner supplies `NEWYOU_CAMPAIGN_RECORD` as an absolute path to a private
record and `NEWYOU_CAMPAIGN_RECORD_SHA256` as the lowercase SHA-256 of its exact
bytes, pinned independently. Both are required. The record and password file
must be regular files owned by the current user, mode `0600`, with one link.
Each must have an owner-owned mode `0700` parent directory. The record uses
these exact JSON keys:

```json
{"version":1,"allocation_id":"<32 lowercase hex>","generation":"<distinct 32 lowercase hex>","expires_at":0,"project_root":"<absolute checkout path>","project_source":"<40 lowercase hex commit>","project_tree":"<40 lowercase hex tree>","database":"new_you_campaign","runtime_role":"new_you_campaign_app","expected_owner":"devcore_campaign_admin","host":"127.0.0.1","port":55438,"marker":"newyou-campaign:<allocation_id>","password_file":"<absolute private file path>"}
```

The expiration is an epoch second in the future. The checkout must match the
recorded root, commit and tree and contain no tracked changes or non-ignored untracked
files. The runtime verifies tracked bytes directly without Git clean filters.
Legacy `DEVCORE_CAMPAIGN_*` inputs are rejected. A partial opt-in fails closed.

The runtime probes the exact PostgreSQL 18.6 identity before boot. Every Repo
connection, including temporary migration pools and reconnects, must pass the
same database, marker, owner and restricted-role checks. The BEAM stops at the
record deadline. Migrations use the committed migration path. Storage creation,
deletion, structure dump/load and Ash reset are unavailable in campaign mode.

The campaign BEAM is headless and has no automatic queues or periodic plugins.
The record grants no provider authority. Allocation, cleanup and any external
operation require their own authorization.

Before the authorized run, the owner prepares the mode `0700` ledger directory
`paystack-ledger-<allocation_id>` beside the record's pinned password file. Keep that directory
with the retained database across BEAM exits. Never reset it after an uncertain
outcome. Each approved request reserves its slot at the Req adapter before
Finch runs. A spent slot stays spent after process or response loss.

The three POST slots cover primary Initialize, secondary Initialize and the
excess Refund Create. The 16 GET slots cover the two collection Verifies, one
scheduled reconciliation and one optional manual reconciliation. Each round
allows three pages per exact Refund List filter and one numeric Fetch. The
application releases each hosted capability once. The operator controls the
actual browser completion and stops on an uncertain result.

Scheduled reads open only after the Refund Create attempt returns, including
a normal transport error. The manual round follows the scheduled round. If a
process dies before recording the end of either phase, retain the spent slots
and owning obligation. The bounded campaign stops there for an exact recovery
decision. A missing end marker cannot release the original mutation fence.
