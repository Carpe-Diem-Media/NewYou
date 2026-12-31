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

Use ordinary DevCore TEST unless a proof needs an independently owned database. For that case, choose a free loopback port other than the reserved PostgreSQL ports 5432, 55432, 55433, 55438 and the exact-eight worker pool 55680–55687. Port 55438 belongs to the owner-pinned campaign DEV allocation even when unbound; 55680–55687 are available only to the reviewed exact-eight engine, not an ordinary disposable wrapper. Run from the checkout:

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
recovery additionally requires a unique exact canonical reviewed DevCore
generation matching both the candidate and the durable recorded launch
identity and selected recorded profile/pin, plus verified terminal cleanup and physical absence in the reviewed stock 55434–55437 or exact-eight 55680–55687 pool. No other port/profile may be probed. A launch with unknown identity or a missing/ambiguous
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

### Explicit exact-eight qualification

WELL-562 adds a separately reviewed, owner-approved **exact eight or defer**
profile on `jc-kubuntu`. The protected, landed WELL-566 common lease and the approved upstream release contract are hard prerequisites for consumer publication. Before installing or executing the
new profile, review the protected consumer implementation and mixed-version
controls, establish rollback readiness and obtain separate owner installation
and qualification approval. Source preparation, upstream release publication
or private lab evidence does not authorize installation or activation.

```sh
python3 .agents/skills/code-change-verification/scripts/handoff.py local \
  --verification parallel --approve-parallel --exact-workers 8 \
  --focused 'python3 -m unittest tests.test_devcore_verification'
```

Do not combine this with `--workers`, `--four-or-two` or a disposable
serial port. It uses the same canonical handoff and lease (not another
runner), exactly eight two-scheduler workers and the ordered explicit
loopback pool 55680–55687. Every direct/canonical serial wrapper refuses that high pool before probing or Docker; the exact adapter accepts only the allocation belonging to its active durable common lease operation. No extension of the 55434–55437 pool is allowed;
55438, 5432, 55432, 55433 and managed ports stay protected even when unbound.
The runtime identity, database marker, cleanup and independent ExUnit
inventory requirements remain unchanged.

The consumer retains the pre-focus 120-second screen, planned aged refresh
and immediate recheck. Eight additionally requires at least 19 GiB
throughout the screen, zero swap-out within each fresh screen (including
the launch gap), and the existing cumulative budget and PSS/PSI bounds.
DevCore 1.4.1 takes its own 120-second effective-capacity observation
before adapter description. The handoff takes one real overlapping
consumer observation on the **same** lease while that engine screen
runs, not a second engine request. It binds the immutable witness to
the exact engine PID/birth, generation, profile, source, seed and deep
selection and durable common lease/operation identifiers. It verifies the actual engine's inherited OFD and live journal owner, recorded launcher, pinned profile and source before the adapter accepts a phase. The adapter before cache or database work acknowledges both
overlapping screens, checks the actual eight ordered unused allocations,
and checks a fresh consumer sample at most five seconds old, including
after durable acknowledgement and final live lease-owner readback.
The retained original/aged-refresh observations and prelaunch swap gap
are replayed; the expanded engine checkpoint metrics retain the admitted/rechecked
values and phase identity, not precise checkpoint timestamps. The pinned
engine enforces its freshness internally; no extra timestamps are inferred. A failed,
late, missing, stale or mismatched witness blocks preparation and does
not retry or fall back. This preserves both safety screens; account for
the additional engine-screen time when comparing end-to-end throughput.

The eight receipt revalidates all 8 real allocations, exact source/base,
seed, deep, independently discovered test identities, each executed shard,
request/response and resource-screen binding, and actual cleanup under
the same original lease. Physical readback binds the engine exit, live owning
handoff, observed exact descendants, generation tags, private work/admin
residue, unowned pending cache publication, and all eight container/port
identities. The pinned engine also independently drains adopted children;
unknown residue stays unresolved rather than being removed by the consumer.
Immutable evidence and observation hashes are
retained for exact preview/finish. The terminal clean common lease with its exact recorded launcher and authoritative descendant drain is additionally retained only after the lease has completed; unresolved cancellation or orphan recovery cannot produce a success receipt. This is not a separate native CI gate,
a cache of test results, or authority to claim a prior private lab run
as canonical. A missing or changed receipt defers the handoff.

The explicit profile is not a default change. Qualification compares
matched warm four and eight on identical application tree/base, runtime,
seed, scope and independently verified cache inputs; measure end-to-end
wall time including every screen, observed agent co-existence, unique
coverage, contention and cleanup before deciding daily usage.

Before focused checks or DevCore preparation, the handoff samples host resources for 120 seconds. It requires at least 7 GiB effective available memory, a stable workload and pressure, and at most 16 MiB of host swap-out. Effective memory uses the smallest headroom reported by the host and the calling cgroup's memory limits and high thresholds, including its ancestors. Three consecutive intervals with swap-out also defer execution. On `jc-kubuntu` only, the workload spread limit is 1 GiB each for aggregate agent and browser PSS; every other host retains 512 MiB for those groups. BEAM PSS remains limited to 512 MiB everywhere. The same host-specific limits apply during the preflight window and both point-to-point launch rechecks. Before the first DevCore request, if the last pre-focus window sample is more than 60 seconds old (half of the 120-second window), the handoff takes one fresh full window under the same lease. Focused commands are not re-executed. Both windows and the measured age remain in private evidence, and the cumulative hard swap-out budget still starts at the original first sample. Any swap-out or counter rollback across the unsampled focused gap defers the invocation. A long focused stage is the reason for this planned freshness refresh, not a failed pressure check: a failed first or refreshed window or final recheck defers without an engine request or another observation. The handoff records the actual aggregate sample when a final recheck rejects it. The handoff rechecks conditions before launching DevCore and limits admission waiting to one second. After admission, the adapter verifies the launch binding, a sample at most five seconds old, and current pressure before cache preparation or database startup. A busy lock, expired preflight, or unsuitable conditions defer the invocation. Private preflight evidence is saved in the worktree's handoff directory. Diagnose any deferral or failure before explicitly selecting another invocation.

DevCore owns disposable PostgreSQL, cache compatibility, scheduling and cleanup. Its ordinary-profile 1 GiB runtime swap-out guard, 2 GiB runtime memory floor and aggregate four-worker limit continue to apply; exact-eight has its separately stated tighter bounds and exclusive eight reservations. The NewYou adapter owns independent ExUnit coverage, migrations, static checks and applicable deep checks. The handoff verifies the candidate, evidence and cleanup before writing the canonical receipt.

The legacy reviewed DevCore release is 1.3.1 at `41765e14e55a37fea8d4ed2d0c52034f698df84d`, executable SHA-256 `7ec4597f8f4ddbc1c82a17f8bea43c8c71d97fae86931ee3b8d51b50e2009406`. The separately published [DevCore v1.4.0 release](https://github.com/Carpe-Diem-Media/devcore-project/releases/tag/v1.4.0) (release ID `503840668`, published 2026-12-30) binds the exact-eight contract to source commit `da319b73fb19bb43d2b70e63ff35fda7795f1a07`. The Git tag resolved directly to that commit and the [landed-source hosted checks](https://github.com/Carpe-Diem-Media/devcore-project/actions/runs/52732573404) passed.

| Released asset | Asset ID | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `devcore-project` | `971323185` | 200130 | `0b9c7971fa488032dfecaf9de2c3a63dc89f4d3b802019b5fadaa98a5e5dc3b8` |
| `devcore-project.sha256` | `971323187` | 82 | `2acd9dbd9130262b11e3891185890abfa92e6dfc4093a3308fbf77d6829546e2` |

Both published asset digests were checked against independently downloaded bytes; the manifest has the exact executable name and SHA-256 above. GitHub reports the release as **not immutable**, so the mutable tag, release label or latest URL alone never establishes trust. For an authorized later install, re-resolve the exact tag/source and compare both versioned asset digests and the manifest's executable binding against these pinned values. The official source and release provenance checks do not install anything and cannot replace consumer compatibility, rollback or separate owner approval.
The current exact-eight contract is WELL-570 [DevCore v1.4.1](https://github.com/Carpe-Diem-Media/devcore-project/releases/tag/v1.4.1) (release ID `504205267`, published 2026-12-30). Its tag resolves directly to landed source commit `2b2883049279d913c38e6e7d1bbfe0d138b80b54`, tree `13aa244c449198838fbe7dafe32e85f33f52fbbf`; the [resulting-main hosted checks](https://github.com/Carpe-Diem-Media/devcore-project/actions/runs/52791775479) passed. GitHub reports this release as **not immutable**. The independently downloaded named asset bytes and checksum manifest match the pinned identities, and the executable is byte-identical to the landed source.

| Released asset | Asset ID | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `devcore-project` | `972768873` | 202507 | `ec3f58c2653a1a43ec5f11ef9fa993510c4d67f03c06256e65ab3efd9b78ba4e` |
| `devcore-project.sha256` | `972768874` | 82 | `10fc6481577487530788de1cecacbc421a1083ede72b89df440112707beaabb5` |

Re-establish that exact tag/source, both named asset digests and the manifest's executable binding before a separately approved installation; publishing the release alone does not authorize upgrading or running the profile.

The consumer recognizes only reviewed version/byte/source identities. The 1.3.1 and historical expanded 1.4.0 releases remain eligible for ordinary profiles, but neither can start a *new* exact-eight request. The 1.4.1 exact profile retains the hard 8 GiB floor, three intervals below 10 GiB, cumulative swap-out below 64 MiB, disk floor, CPU binding and sustained full-PSI gates. Its adaptive exact-only runtime swap guard permits a positive streak at or beyond three consecutive periodic intervals only while every observed endpoint (including baseline and forced checks) has at least 19 GiB available and memory/I/O full avg10 remain within 1/5; an unsafe endpoint revokes that allowance until a real unchanged periodic interval, whose endpoint seeds the next interval. Any counter decrease, hard-limit or sustained pressure failure still stops without retry. Admission zero-swap screens and all other evidence remain unchanged. This is not a new default or assurance that a failed run would pass. Normal 1/2/4 receipts record whichever approved executable actually ran. A missing, incompatible, changed or shadowed executable blocks before coordinated verification; the approved executable is rooted in the effective UID’s passwd home, never an alternate HOME.

Before an authorized downgrade/upgrade, quiesce and confirm the existing common lease has a clean terminal disposition; obtain the coordinated maintenance exclusion, finish and preserve any live receipt consumers, and use the upstream reviewed `verify --archive-clean-profiles` procedure to recheck independently clean extended records, all owned resources, complete retained manifests and the shared compatibility marker. Keep the canonical registry; never move an active or quarantined row, edit its evidence or clear the marker manually. The 1.3.1 executable is refused while the marker or any extended live row remains. The reviewed installer/rollback refuses an existing compatibility marker for **any** executable change, including an expanded-format upgrade. Archive under the currently installed reviewed release with its own operation/admission locks and the common maintenance exclusion; preserve the original evidence and independently verify the complete archived manifests before changing the executable. A clean historical common operation remains readable with the recorded old expanded pin, but an unresolved operation must reconcile under that original installed pin; never recover from an archived or different generation. Then follow the separately authorized, digest-verified central installer/rollback; verify the resulting installed pin and the newly greatest sequenced backup. The reviewed rollback restores that greatest prior backup, not necessarily 1.3.1; an explicitly authorized earlier stock restoration must use the separately pinned reviewed installer and exact retained verified stock bytes, not reorder or delete backups. No implicit new default, install, fallback binary or alternate verification registry.

For explicit serial rollback, select `--verification serial` and omit `--approve-parallel`, `--four-or-two`, `--workers` and `--exact-workers`. Keep using the normal DevCore TEST profile for focused development. Hosted CI retains its independent evidence rules.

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
