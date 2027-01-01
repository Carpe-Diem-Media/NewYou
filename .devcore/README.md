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

Use ordinary DevCore TEST unless a proof needs an independently owned database. For that case, choose a free loopback port other than the reserved PostgreSQL ports 5432, 55432, 55433 and 55438. Port 55438 belongs to the owner-pinned campaign DEV allocation even when unbound. Run from the checkout:

```sh
bash tools/disposable_test.sh 55434 -- mix test test/new_you/local_config_test.exs
bash tools/disposable_test.sh 55434 -- mix check
```

For a canonical serial receipt on a clean committed candidate, select a free port explicitly. For example, from the repository root:

```sh
python3 .agents/skills/code-change-verification/scripts/handoff.py local \
  --verification serial --disposable-port 55434 \
  --focused 'mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs'
```

Use the normal focused command syntax. The executor validates the test paths and sends each focused Mix command, `mix check` and any required `mix check.deep` through the wrapper in sequence. Each gets a fresh database on the same port. Python tests stay local. The executor records each actual command, execution ID, port and container ID and checks cleanup before issuing its candidate-bound receipt. Standalone wrapper output cannot be imported. On failure or cancellation inspect the private diagnostics before any new invocation. There is no automatic retry or fallback.

Omit `--disposable-port` for shared serial TEST. The flag is incompatible with parallel verification and needs no parallel approval.

The wrapper requires the local Docker socket, Python 3, OpenSSL and Mise. It creates a fresh PostgreSQL 18.6 container and publishes only the selected port on `127.0.0.1`. Docker must claim that exact port. Use one invocation for related tasks that need the same database, such as `mix do check + check.deep`. Each invocation starts with an empty database.

Mix and its child BEAMs inherit the execution's TEST configuration. Runtime startup verifies the database marker, PostgreSQL version and restricted owner before migrations or tests. Existing CI-only harnesses retain their runner requirements. DEV and shared TEST continue to use the commands above.

The wrapper records the execution ID, intended container name and port in a private `allocation.log` before contacting Docker. After a successful create it appends the returned container ID. Automatic cleanup requires that exact ID and its matching execution label. Failed runs retain available Mix and PostgreSQL logs in the diagnostic directory. Review those logs before sharing them.

If create is interrupted and no ID is recorded, inspect the local Docker daemon for the exact name in the allocation record. Verify the container name and `io.newyou.disposable-test` label against that record, and use the inspected full container ID for any authorised cleanup. A matching port alone cannot establish ownership. If Docker cannot confirm both the name and label, leave the resource untouched.

## Common full-verification lease

Canonical `handoff.py local` serial (shared or disposable TEST) and all
explicit parallel profiles take the same owner-private, user-wide
`parallel.lock` before focused commands, assets, admission or broad execution.
Serial remains the default and does not run parallel pressure admission.
The documented direct disposable wrapper coordinates the `mix check` and `mix check.deep` aliases.
It also coordinates compound and unscoped or
ambiguous test invocations before port probing, database creation or
commands, including every invocation of the Mix do task. A nested canonical
disposable wrapper keeps the actual inherited lock descriptor and matching
operation/candidate binding; it never reacquires or unlocks its parent's lease.
Ordinary standalone focused development with explicitly targeted relative test
files and known options, through the documented wrapper or normal Mise-pinned
TEST profile, remains independent.
The raw underlying shared `mise exec -- devcore-project run test -- mix check`
and `check.deep` commands are backends of canonical handoff, not independent
full-proof entrypoints. Canonical shared verification and ordinary Mix focus
inside a handoff require the reviewed tracked legacy TEST configuration.
Managed/nested slot mode or an alternate project configuration has a different
authoritative cleanup contract and is not accepted as a full backend. The
backend guard also checks the actual environment inside Mise immediately before
DevCore execution and uses the existing pinned user-local DevCore release,
digest and capability checks. It executes that approved absolute executable,
not a second PATH lookup; choose disposable TEST or the ordinary configuration.
Standalone focused managed development is unaffected. Hosted CI and arbitrary nonconsenting shell commands
are outside this cooperative local lease; no guarantee is made for old
checkout executors or raw commands that do not participate.

An owner-private, atomically persisted full-lease journal records an intent
before each launch, recording the actual ordinary child boot/PID/birth when
observable. Disposable operations record execution/name/port before Docker
creation and the returned full ID when known. A child inherits the
same open-file-description lock so closing the parent descriptor cannot
release a running child. Dedicated Linux child supervision also checks
for descendants that drop inherited markers or descriptors. Unreadable
known operation processes are unresolved; a tag scan alone is never proof
of no descendants. If the child or owner disappears and the journal
cannot prove clean, the next full verification defers even after the lock is
free. A failure after verified physical cleanup remains failed evidence,
not a successful handoff receipt. Nonzero or interrupted ordinary/asset
commands retain unresolved intent unless reconciled; a normal return alone
never creates a success receipt before final terminal-clean disposition. An unresolved Docker create is never
cleared from an empty inventory snapshot alone.

Recover only after independent operator reconciliation. Let the exact owned
process finish or establish that it has exited; resolve any uncertain Docker
create, verify the exact recorded ID/name/label and loopback port, and
separately reconcile canonical DevCore records with its supported recovery
when applicable. Shared TEST remains untouched. The absence-only recovery
command checks the recorded lease and its resources; it never removes a
container, signals a process, or reconstructs a receipt:

```sh
python3 -m tools.full_verification_lease recover LEASE_ID --reviewed-drained LEASE_ID --evidence 'reviewed evidence reference'
```

The repeated exact ID and reference attest to independently reviewed drain
and absence, not a way to waive them. For every interrupted launch (ordinary,
asset, disposable or parallel), same-boot recovery additionally requires a
durable descendant-drain record from the original live supervisor. If the
supervisor died before it could prove drain, require a distinct boot; an empty
marker scan, a clean recovered engine row, Docker inventory or free-form
reference cannot disprove unknown markerless descendants. Disposable recovery
also retains exact resource-absence and unknown-create reconciliation; parallel
recovery additionally requires a unique exact canonical stock DevCore
generation matching both the candidate and the durable recorded launch
identity, plus verified terminal cleanup and physical absence in the stock
55434–55437 pool. A launch with unknown identity or a missing/ambiguous
generation remains quarantined even after reboot; an old clean run of the
same candidate supplies no provenance for the current operation. This is conservative
by design, and independently reviewed backend drain is still required. Keep
the journal quarantined if owner,
allocation, Docker request outcome or resource absence is uncertain. Do not
remove the lock or journal manually. The receipt remains separate from
recovery, and no parallel default or profile activation follows from this
lease change.

## Parallel verification

Serial is the canonical default. After independent Master Gate certification, obtain explicit owner approval for each opt-in invocation and select parallel at the canonical handoff:

```sh
python3 .agents/skills/code-change-verification/scripts/handoff.py local \
  --verification parallel --approve-parallel \
  --focused 'python3 -m unittest tests.test_devcore_verification'
```

Choose focused tests for the ticket. The approval flag confirms that the owner approved this invocation. The handoff holds a user-wide lock across NewYou worktrees and requests up to two workers. Use `--workers 1` to request one. Use the handoff as the NewYou opt-in entry point.

For a separately owner-approved qualification run on `jc-kubuntu`, add `--four-or-two` to the parallel command above and omit `--workers`. The handoff requests four once. DevCore may reserve two under load. The adapter checks the reservation before build preparation or database creation. A one-worker reservation or admission timeout defers the run without a success receipt. Invalid allocations, test failures, cancellation and incomplete cleanup stop verification. No automatic retry or serial fallback occurs.

For rollout evidence record the actual worker count from the receipt. Compare three passing serial and parallel pairs with matching head, base, tree, seed, toolchain, cache and workstation conditions. Demonstrate both allocations, deferral and safe contention with another agent before independent cutover review.

Before focused checks or DevCore preparation, the handoff samples host resources for 120 seconds. It requires at least 7 GiB effective available memory, a stable workload and pressure, and at most 16 MiB of host swap-out. Effective memory uses the smallest headroom reported by the host and the calling cgroup's memory limits and high thresholds, including its ancestors. Three consecutive intervals with swap-out also defer execution. On `jc-kubuntu` only, the workload spread limit is 1 GiB each for aggregate agent and browser PSS; every other host retains 512 MiB for those groups. BEAM PSS remains limited to 512 MiB everywhere. The same host-specific limits apply during the preflight window and both point-to-point launch rechecks. Before the first DevCore request, if the last pre-focus window sample is more than 60 seconds old (half of the 120-second window), the handoff takes one fresh full window under the same lease. Focused commands are not re-executed. Both windows and the measured age remain in private evidence, and the cumulative hard swap-out budget still starts at the original first sample. Any swap-out or counter rollback across the unsampled focused gap defers the invocation. A long focused stage is the reason for this planned freshness refresh, not a failed pressure check: a failed refreshed window or final recheck always defers without an engine request or another observation. The original ordinary initial-window rule is unchanged; explicit guarded four-or-two has only the bounded pre-focus exception below. The handoff records the actual aggregate sample when a final recheck rejects it. The handoff rechecks conditions before launching DevCore and limits admission waiting to one second. After admission, the adapter verifies the launch binding, a sample at most five seconds old, and current pressure before cache preparation or database startup. A busy lock, expired preflight, or unsuitable conditions defer the invocation. Private preflight evidence is saved in the worktree's handoff directory. Diagnose any deferral or failure before explicitly selecting another invocation.

For the explicit Kubuntu four-or-two profile only, the ordinary accepted window and both launch rechecks require memory full avg10 at most 0.10% and I/O full avg10 at most 3%, rather than treating steady high absolute pressure as stable. A positively qualified high-headroom complete window may accept cooling I/O full pressure beyond the ordinary 0.50 percentage-point stability spread when every effective sample is at least 15 GiB, both measured I/O half-window rates are at most 3%, and those rates are decreasing. The historical early half may have a bounded I/O full avg10 peak at most 5% only with a complete high-headroom cooling witness: each measured half must last at least 55 seconds (one scheduled sample tolerance), and the first sample and every sample from midpoint through the last must retain I/O full avg10 at most 3%, memory full avg10 remains at most 0.10% throughout, actual early-to-late I/O half-window rates are strictly decreasing and at most 3%, total swap-out is within the existing 16 MiB cumulative budget and no three consecutive intervals have positive swap-out, and the swap counter is unchanged from midpoint through the last. This permits a measured cooling transient, not sustained or renewed pressure.

A complete guarded 120-second window may exceed the ordinary 1.5 GiB available-memory spread up to 2 GiB only if it is an all-low high-headroom zero-incremental-swap window as before, or it meets that same complete bounded cooling witness. All other resource, workload, pressure and observation guards remain. Whenever either widened window condition is used, the exact handoff binds that high-headroom witness through both launch points; the actual immediate and adapter rechecks retain at least 15 GiB effective headroom and absolute I/O full avg10 at most 3%, memory full avg10 at most 0.10%, unchanged 1 GiB point-to-point available-memory swing and zero additional swap. Existing cooling-only point directions, original cumulative and observation-age checks remain. Rising, late or sustained high pressure, excess swap, missing/invalid counters, low effective headroom or a failed recheck do not qualify. The original quiet-settlement and rejected historical burst spread, and the strict recovered-window policy after a large burst (including any aged refresh), remain unchanged.

A real host swap-out breach never qualifies. Before any focused command, one classified high-headroom transient (above 16 MiB but below the stock runtime 1 GiB guard, no three consecutive positive swap intervals, no rollback or memory/workload spread breach, bounded late pressure and low final pressure) may cause one bounded **no-launch settling** stage under the same lease. The failed observation is retained, not accepted. Collect a complete 30-second zero-additional-swap, stable low-pressure observation at at least 15 GiB effective headroom, followed by a complete fresh 120-second observation under the original 16 MiB/sustained-swap limits and sustained high-headroom/low-pressure guard. Any new swap in either stage boundary, stale observation gap, renewed pressure or invalid/failed fresh window defers; there is no second settling attempt. The accepted fresh first sample starts the normal cumulative budget through any later aged refresh. Focus and the engine can run only after qualification, never twice. No post-focus, engine, application or cleanup failure recovery is introduced. The exact failed, quiet and accepted observations are saved in the same private handoff evidence.

DevCore owns disposable PostgreSQL, cache compatibility, scheduling and cleanup. Its 1 GiB runtime swap-out guard, 2 GiB runtime memory floor and aggregate four-worker limit continue to apply. The NewYou adapter owns independent ExUnit coverage, migrations, static checks and applicable deep checks. The handoff verifies the candidate, evidence and cleanup before writing the canonical receipt.

The reviewed DevCore release is 1.3.1 at `41765e14e55a37fea8d4ed2d0c52034f698df84d`. The approved executable SHA-256 is `7ec4597f8f4ddbc1c82a17f8bea43c8c71d97fae86931ee3b8d51b50e2009406`. A missing, incompatible or shadowed executable blocks parallel verification. Install the reviewed release through the centrally governed DevCore installer.

For explicit serial rollback, select `--verification serial` and omit `--approve-parallel`, `--four-or-two` and `--workers`. Keep using the normal DevCore TEST profile for focused development. Hosted CI retains its independent evidence rules.

Automatic or default parallel adoption requires three comparable passing pairs with at least 20% end-to-end improvement, real two-agent operational acceptance and independent cutover approval.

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
