# WELL-579 coordinated dual-four verification

Status: **released qualification pin only, not enabled or qualified for daily use**.
The independently verified opt-in DevCore [v1.5.0 prerelease](https://github.com/Carpe-Diem-Media/devcore-project/releases/tag/v1.5.0)
is release `505261397`, with signed annotated tag
`8419f2e35f00ca1cd2bb40a1cbb99f13b677f2b5` peeling to the reviewed merged
commit `38e58d9a2f029deafd9687c1fa834e72c0e2a970`. The downloaded
`devcore-project` asset `977600178` (259097 bytes) SHA-256 is
`759287487120e45d37d3466b8998b71b75d5b60076550af4c086e65c2be66fe6`;
checksum companion `977600175` (82 bytes) SHA-256 is
`ed771ab51007c2d5bdce0923a3e8ecd7d2779ffba19fca135a02f1a553710999`.
Both authenticated downloads and the checksum manifest agree. GitHub reports
this prerelease as mutable, so the consumer pins the exact signed peeled
commit and verified executable bytes, never the tag name alone. The earlier
`ENGINE_SOURCE` identity remains candidate provenance, not the release
commit. Stable latest and the legacy v1.3.1 consumer pin remain unchanged.
Do not bypass the old journal, replace the common lock inode, install or
run this profile before the reviewed pin lands and the separate current
owner-authorized cutover prerequisites are met.

The supported future local invocation is the existing canonical handoff,
with explicit opt-in parallel approval and `--four-or-two --dual-lane dot`
for Dot, or `--four-or-two --dual-lane shared` for T3 Code. An actual active
dual mode maps the existing ordinary T3 four-or-two invocation to the shared
lane by default. Explicit `--workers 2` permits the bounded two-worker
qualification lane. The existing serial/ordinary behavior is unchanged
before migration; it cannot silently fall back to shared TEST during dual
mode. The outer systemd user scope applies real memory/CPU/no-swap limits
and the inner handoff acquires its whole-operation reservation before work.

The original common `parallel.lock` inode is shared by two active owners,
exclusive during migration/rollback. Dot/shared exclusive lane locks and a
short global admission lock preserve independent custody. The deliberately
unsupported schema-2 record replaces only the original `full-lease.json`
under common EX + canonical installer/admission locks. Original legacy bytes
are preserved, and a failed migration is not an invitation to remove the
marker. The upgraded consumer holds the actual installer lock throughout
focused preparation, engine execution, and cleanup, including its inherited
child descriptors. The aggregate reservation covers the full requested
application budget and anticipated database budget before assets, scoped
focus or any heavy work. A fallback selected by DevCore never reduces the
already charged app envelope. An active/quarantined pre-engine lane is not
free capacity.

Dot disposable ports: 55800–55803. T3/shared disposable: 55810–55813.
Persistent Dot DEV/TEST 55820/55821 are separately governed WELL-581; never
use them for canonical verification. Existing stock and other protected
ports are unchanged. The local app refuses a reserved port without exact
lane+generation context and read-only actual supervisor/engine/FD/registry
proof before its existing PostgreSQL marker/role validation. No DEV,
campaign, provider, persistent, legacy HTTP/server fallback is admitted.
A marker alone does not authorize a connection.

Pure ticket-scoped checks run inside the same charged scope. Each exact
ticket-scoped Mix command uses its own freshly cloned focus workspace and
distinct DevCore-owned disposable database, on the first already-reserved
lane port. Each must prove complete physical cleanup before the next focus
or any canonical database is created. The canonical gates run no focused
Mix tests. Every phase acknowledges exact source, seed/deep, generation and
closed profile. Atomic whole-operation capacity rechecks include current
peer reservations (even pre-engine) before heavy transitions. Exact scoped
ExUnit declared/finished identity evidence permits exclusions only for user-
selected file:line targets; no failed/skipped/missing/duplicate identities
or raw summary substitution. The final handoff replays private exact
request, plan, discovery, gates, focus, shard and verdict artifacts, binds
their digests and controlled log paths/digests to the exact source. A live
inner scope can publish only pending evidence: the outer launcher keeps
the exact worktree lock through actual systemd scope and supervisor exit,
independent scope absence and source readback, then seals the terminal
local receipt. No current-port probe can invalidate a completed historical
receipt merely because a subsequent legitimate lane reuses a port.
A failed/deferred run cannot issue a canonical receipt or auto-retry.
The live owner may record proven non-submission only before attempting
the child process launch; the lane still requires complete scope and
descendant drain. Recovery targets one exact abandoned lane/lease,
requiring original durable process-drain proof or distinct boot and
actual scope absence. Unless the live owner durably proved
non-submission, it additionally requires recorded launch identity and
exact terminal engine resources absent. It never clears peer records,
claims a test passed, or guesses a missing generation. Unknown start or
kernel ownership requires separately governed exact recovery.

Remaining before rollout: independent review and exact current local/hosted
verification of this release-pin change under the unchanged legacy mode;
protected merge; separate owner-authorized old-mode drain, actual artifact
recheck at installation, activation and rollback proof; real scope/FD and
effective app proof; actual two independent overlapping 2+2, 4+2, and 4+4
candidates with separately bound canonical receipts, full cleanup and
resource telemetry under representative T3 Code activity. The pin itself
neither installs nor activates anything, and a successful legacy run on
this change is not dual qualification. An eight-shard single run or
simulation is not evidence of two simultaneous independent four-worker
operations.
