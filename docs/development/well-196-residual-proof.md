# WELL-196 residual proof map

This is a proof-only addendum to `knowledge/commerce.fixture_reconciliation.json` and `knowledge/commerce.hosted_checkout_dispatch.json`. The controlled cases use synthetic data and do not certify Paystack or a whole release stage. The approved E1c plan v0.2.0 scopes the internal case to payment, refund and dispute; it requires settlement inputs only where that approved case needs them. No additional settlement scanner is required for this case. PAY-INV-022 still separates settlement from participant payment truth, and EV-038/039 remain release evidence obligations.

- EV-043: `prove_checkout_outage` in `test/proof/well190_dev_checkout.exs` starts after retained checkout exposure, injects a 503, checks the hosted participant status projection and zero financial/right effects, reloads and retries the same accepted operation, checks its one source-bound dispatch and reference, then recovers one payment and one right. This is the DEV hosted projection; the separate TEST fixture route is not a DEV browser journey.
- EV-044: `prove_shared_verify_cooldown` holds a Verify while five references are due, checks the shared fence, retains the pending references across a fresh process and drains them with one payment/right each. The existing `temporary_verify_failures` case checks the stored 30, 60, 120, 240, 480 and 900 second reservations and records the configured zero per-reference jitter. The measured drain duration and cooldown are local fixture observations, not a Paystack throughput claim. The working deep procedure says "jitter/backoff"; the approved E1c plan calls for bounded backoff and backlog recovery. The existing Verify code uses deterministic backoff, whereas the separate scanner uses identity-derived jitter. No random Verify jitter is claimed.
- EV-055: `paystack_list_integration_test.exs` tests each feed's pagination, overlap, late pass and source identities, as well as 429 and checkpoint retention. A terminal intake with unresolved observations explicitly remains incomplete. `fixture_reconciliation_recovery_test.exs` tests both checkpoint cuts and fresh processes, and measures per-feed intake at 20 and 40 objects. `fixture_reconciliation_effect_test.exs` independently tests owner-qualified payment, refund and dispute effects on the original collection, replay and recovery. Intake identities and owner-effect identities are separate proof obligations; synthetic feed rows do not themselves prove qualified payment effects.

EV-043, EV-044 and EV-055 provider-stage qualification, genuine provider operations, settlement evidence and release authorization remain outside this internal proof. No whole-stage PASS or GOVERNED_NA follows from these cases.

## Final internal evidence, 15 December 2026

[Master Gate adjudication](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f)
at NewYou `791b241fdcf8b9bbfd414c1410acbf5e12e5e455`, tree `ba87afb179359ea29f21b4125d8ae19e7470bc78`,
accepts E1c-01–16 and E1c-18–19 for the internal payment, refund and dispute case.
The [named EV-043/044 decisions](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8)
and [superseding EV-055 PASS](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382)
depend on the combined evidence. See [evidence index §13](../delivery/jit/paystack_validation/NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.4.md#13-well-196-internal-proof-and-compatibility-observations)
for the two spent reservations, earlier INCONCLUSIVE finding and provider limits.

### E1c-17 retained measurements

Master Gate extracted these samples from [run 49359492624, attempt 1](https://github.com/Carpe-Diem-Media/NewYou/actions/runs/49359492624/attempts/1).
Each pair gives the 20-row then 40-row result. Durations are microseconds.

| [Intake job 151903737983](https://github.com/Carpe-Diem-Media/NewYou/actions/runs/49359492624/job/151903737983) | Reads | SQL calls | Elapsed µs |
|---|---|---|---|
| Payment | 2 / 3 | 68 / 95 | 76,514 / 90,801 |
| Refund | 2 / 3 | 68 / 95 | 44,212 / 68,264 |
| Dispute | 2 / 3 | 68 / 95 | 79,722 / 170,813 |
| WELL-235 local fixture | Separate local path | 24 / 48 | 15,949 / 29,341 |

[Job 151903738008](https://github.com/Carpe-Diem-Media/NewYou/actions/runs/49359492624/job/151903738008)
drained payment qualification backlogs of 20 and 40 to zero in 209,248 and 351,801 µs.
Checkout plus backend probe took 835–1,234 µs. Observers detected two blocked workers
after 24,124–25,791 µs. The observation ended while those workers were still blocked.
See [intake](../../test/new_you/commerce/fixture_reconciliation_recovery_test.exs#L339)
and [contention](../../test/new_you/commerce/fixture_reconciliation_effect_test.exs#L523).

### E1c-17 supplemental local sample

[Master Gate accepted all twenty E1c criteria](https://app.plane.so/symphony-development/browse/WELL-196#comment-32182634-0a52-4b9a-b3c7-028fa88087fe)
and independently verified the [original source and combined stdout/stderr](https://app.plane.so/symphony-development/browse/WELL-196#comment-c47d35ee-3a66-4a2d-860b-030443d709c0).
The [operator handback](https://app.plane.so/symphony-development/browse/WELL-196#comment-b3ea3da9-c98c-4dc4-9ed0-24e63f10beb1)
records the runtime binding and limits. These measurements describe only the original local run
before WELL-331. They do not qualify throughput on the updated dependency set.

| Retained artifact | Bytes | SHA-256 |
|---|---:|---|
| Temporary test source | 2,795 | `eee8e7309a5c12d1c046f04f87c22dcfe2fc1344b5570d719fe6e753f8433bd4` |
| Combined output | 5,884 | `802ef3a0a4d5cd20024e969e51d92b5eb41dae550edb91eda4b721a110838eeb` |

The temporary test ran against commit `791b241fdcf8b9bbfd414c1410acbf5e12e5e455`,
tree `ba87afb179359ea29f21b4125d8ae19e7470bc78`, with `mix.lock` Git blob
`e61bb9b3a1836b23934bd12e5587e5b6c2447074` (SHA-256
`ea8e8aca5d833c717853f3f0faa61b4a741ba70c3d17c4d9b480260dbe9f0b18`).
Mise selected Elixir 1.20.5-otp-29 and Erlang/OTP 29.1.2 (ERTS 17.1.1).
The lockfile pinned DBConnection 2.10.3. No signed runtime attestation was captured.

At 05:29:41 UTC on 15 December 2026, the operator ran
`HEX_OFFLINE=1 bash tools/disposable_test.sh 55596 -- mix test test/well196_sample_test.exs`.
ExUnit reported one pass with seed 900135. The wrapper's separate exit status and
container-specific cleanup receipt were unavailable. Cleanup was not independently verified.
The test used a local fixture reader, independent PostgreSQL sessions and a one-connection
Postgrex pool on loopback in disposable TEST. It invoked no provider transport or business
owner qualification. Mix ran on the host. `HEX_OFFLINE` restricts Hex operations only.
Neither that setting nor loopback database access establishes host-wide egress enforcement.

- **Oldest unresolved age, 8,356 µs.** Open one local payment window and read a terminal page with one fixture slot.
  [Status](../../lib/new_you/commerce/fixture_reconciliation.ex#L618) returned one unresolved observation.
  Subtract its minimum insertion timestamp 05:29:41.000414Z from the immediate UTC sample 05:29:41.008770Z.
- **Row-lock wait, 33,133–33,866 µs.** One transaction held the window row FOR UPDATE.
  A second backend waited for the same row. Verify the blocker with pg_blocking_pids and
  sample its waiter's ungranted pg_locks.waitstart at 05:29:41.016639Z. After an intentional
  30 ms hold, the last server clock sample before commit was 05:29:41.049772Z.
  The first separate clock query after acquisition returned 05:29:41.050505Z.
  These bound the actual wait. The upper bound includes commit and query overhead.
- **Pool wait, 30,923 µs.** Hold the only connection in a transaction for 30 ms while another task
  requests SELECT pg_backend_pid(). Convert DBConnection.LogEntry native time units to microseconds.
  The probe waited 30,923 µs for checkout (`pool_time`), used the checked-out connection
  for 204 µs (`connection_time`) and spent 1 µs decoding the result (`decode_time`).
  Connection establishment was not measured. The query returned one row. The log contains
  only the converted microsecond values. The original native integers were not retained.
  This measures deliberate local contention. No production threshold or provider rate follows.

### E1c-20 Store review cross-reference

The [independent review](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f)
pins [Carpe-Diem-Media/Store_Blueprint_Hardening at 949821ac589addb6e595f6333370ed65cf8d5ef7](https://github.com/Carpe-Diem-Media/Store_Blueprint_Hardening/tree/949821ac589addb6e595f6333370ed65cf8d5ef7).
Worker paths below are relative to `lib/store/workers/`.

| Reviewed source | Verdict and NewYou application |
|---|---|
| `lib/store/payments/domain.ex:671–688` | EXTEND bounded pending selection for due work only. Reject timed cancellation and direct Repo business writes. |
| `lib/store/subscriptions/access_effect.ex:172–295` | EXTEND bounded timestamp/ID selection and partial indexing for local recovery. Provider ordering remains independent. |
| `verify_subscription_access_worker.ex:31–128` | COMPOSE bounded verification with exact repair continuation. |
| `reconcile_subscription_access_effect_target_order_worker.ex:11–74` | COMPOSE fixed cutoff, cursor and bounded owner repair. |
| `inventory_subscription_access_authority_worker.ex:43–131` | COMPOSE fixed high-water reporting. Missing authority stays unresolved. |
| `run_subscription_access_effect_recovery_worker.ex:12–133` | COMPOSE independent recovery streams. Durable owner state controls progress. |

Store migrations reviewed were `20261023045334_f0_access_effect_effective_recovery_index.exs` and
`20261023135931_f0_5_access_effect_target_order_reconciliation.exs`.
Tests covered `access_effect_effective_execution_test.exs:515–645,2543–2741` and cursor denials,
`jc248_access_verification_indexes_test.exs` rollback/reapply,
`reconcile_subscription_access_effect_target_order_worker_test.exs:11–59` and
`run_subscription_access_effect_recovery_worker_test.exs:24–109`.

NewYou applies these decisions in [fixture_reconciliation.ex:99–164](../../lib/new_you/commerce/fixture_reconciliation.ex#L99),
[245–252](../../lib/new_you/commerce/fixture_reconciliation.ex#L245) and [618–644](../../lib/new_you/commerce/fixture_reconciliation.ex#L618),
and [reconciliation_observation.ex:29–34](../../lib/new_you/commerce/reconciliation_observation.ex#L29),
[65–83](../../lib/new_you/commerce/reconciliation_observation.ex#L65) and its `:evidence` identity.
INTRODUCE the mixed provider scan, overlap and 429 handling in NewYou.
Reject Store subscription and inventory semantics, Oban uniqueness as authority and direct Repo business writes.
No Store code was imported. [NewYou migrations and tests](https://github.com/Carpe-Diem-Media/NewYou/pull/381),
[owner effects](../../test/new_you/commerce/fixture_reconciliation_effect_test.exs#L611) and
[accepted composition](https://app.plane.so/symphony-development/browse/WELL-196#comment-49fe560b-0d9c-4616-a03c-b92b02475069)
supply the implementation evidence.
