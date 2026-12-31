# WELL-579 coordinated dual-four verification

Status: source implementation under independent review, **not enabled**.
The candidate DevCore 1.5.0 SHA recorded in
`tools/dual_verification_lease.py` is a source identity, **not** an approved
released pin. `APPROVED_RELEASE` deliberately remains unset. Do not fill
it from a draft or local binary, bypass the old journal, replace the common
lock inode, or install or run this profile without the independently reviewed
release and current owner-authorized cutover.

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

Pure ticket-scoped checks are run inside the same charged scope. Exact
ticket-scoped Mix tests instead run within the engine-owned disposable
allocation in the gates phase, not the shared TEST database. Every phase
acknowledges the same source, seed/deep, engine generation and closed
profile. The handoff requires the exact focused inventory and actual
canonical coverage/result, actual recorded engine pin and cleanup, with
a terminal clean whole-scope journal before it can publish local evidence.
A failed/deferred run cannot issue a canonical receipt or auto-retry.
Recovery targets one exact abandoned lane/lease, requiring recorded
launch identity, original durable process-drain proof or distinct boot,
and exact terminal engine resources absent. It never clears peer records,
claims a test passed, or guesses a missing generation. Unknown start or
kernel ownership requires separately governed exact recovery.

Remaining before any activation: independent review of this source and
its hosted checks; verify the upstream release/artifact/pin after approved
publication; explicit old-mode drain and rollback proof; actual scope/FD
and effective app proof; actual two independent overlapping 2+2, 4+2, and
4+4 candidates with separately bound canonical receipts, full cleanup and
resource telemetry under representative T3 Code activity. An eight-shard
single run or simulation is not evidence of two simultaneous independent
four-worker operations.
