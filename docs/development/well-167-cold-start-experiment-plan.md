# WELL-167 cold-start matched experiment plan

This plan was committed before any hosted run of the experiment. It fixes the
arms, replicates, workload, metrics, decision rules and stopping conditions.
Master Gate authorized it as a diagnostic-only experiment (option 3). It changes
no Recovery behavior, budget, public timing floor or application startup. The
temporary job, the `P815_COLD_ARM` switch, `NewYou.Proof.RecoveryPreparation`
and this plan's reporting hooks are removed before final integration review.

## Question

Does first-use code loading inside a fresh interactive BEAM explain the
recurring Recovery checkout-deadline failure seen in PR #348 and PR #350? If it
does, does module loading before the Recovery operation remove the failure
without changing Recovery?

## Fixed conditions

- Runner: `blacksmith-4vcpu-ubuntu-2404`, the current `vars.CI_RUNNER`.
- Toolchain: Elixir 1.20.5, Erlang/OTP 29.1.2 from `.tool-versions`.
  PostgreSQL 18.6 from the existing isolated service definition.
- Provenance: the existing `application-test-setup` action provisions and
  verifies the disposable job database. `RecoveryLease.verify_fixture!` and the
  hosted runner gate are unchanged.
- Workload: `python3 -m tools.exunit_ci execute` with seed 308063 and the
  recovered ordered 16-file selection below. ExUnit max_cases is the runner
  default, 2 × schedulers. The validator reads it from the formatter's suite
  event and rejects any replicate where it is not 8.
- CI isolation: the job is temporary and lives in `application-ci.yml`, outside
  coverage. It uses job-level `continue-on-error`, so an ordinary job failure
  does not fail the workflow or the required Foundation Integrity aggregate.
  GitHub documents this for failures. Behavior on cancellation or a runner
  limit is not established and is checked from the hosted run's conclusions.
- Child BEAMs keep `MIX_ENV=test` and `ERL_FLAGS="+S 2:2"` from `P815Port`.
- `P815_CHARACTERIZE_BUDGET=account` is set in both arms. Each fresh child
  issues a cold request (ordinal 1) and then a warm request (ordinal 2), so
  every child yields one matched cold/warm pair.
- Both arms use identical instrumentation: `RecoveryBudget`, `RecoveryLease`,
  `characterize_budget` and the new fixed `P815_PREPARE` line.

Selected files, in order:

1. `test/new_you/commerce/assessment_recovery_test.exs`
2. `test/new_you/commerce/hosted_refund_test.exs`
3. `test/new_you/commerce/paystack_test_integration_test.exs`
4. `test/new_you/communications/concurrency_test.exs`
5. `test/new_you/communications/delivery_recovery_test.exs`
6. `test/new_you/communications/keyring_test.exs`
7. `test/new_you/content/product_authority_test.exs`
8. `test/new_you/identity/recovery_concurrency_test.exs`
9. `test/new_you/proof/controller_test.exs`
10. `test/new_you/proof/p8_18_test.exs`
11. `test/new_you/proof/recovery_budget_test.exs`
12. `test/new_you/security/password_revocation_test.exs`
13. `test/new_you_web/controllers/ordinary_password_reset_test.exs`
14. `test/new_you_web/controllers/page_controller_test.exs`
15. `test/new_you_web/entry_journey_test.exs`
16. `test/new_you_web/privacy_telemetry_test.exs`

## Arms

| Arm | `P815_COLD_ARM` | Child preparation before the Recovery operation |
| --- | --- | --- |
| Control A | `control` | None. Prints startup duration only. |
| Treatment B | `treatment` | A pre-load guard, then `Code.ensure_all_loaded/1` on the declared modules of 13 applications. Prints startup, guard and preload durations separately. |

The treatment applications are `ash`, `ash_authentication`, `ash_postgres`,
`ash_sql`, `ash_state_machine`, `db_connection`, `ecto`, `ecto_sql`, `elixir`,
`joken`, `jose`, `new_you` and `postgrex`. Local discovery found 2,939 declared
modules and no load failures. None of them has an `on_load` hook. The four NIF
hooks found in dependencies (`Argon2.Base`, `Bcrypt.Base`, `LazyHTML.NIF`,
`:picosat_nif`) are outside the set. Hex is outside the set. The earlier
blanket preload's 123 failures were all Hex modules returning `:nofile`,
because the Hex archive was not on the active code path.

The treatment runs no Recovery request, query, lock, business write, proof
issuance or message establishment. It adds no sleep or retry. Before loading,
the guard reads each selected BEAM file without loading it. The child aborts
with one fixed `P815_PREPARE_INVALID` category when an application is not
loaded or declares no modules, a module has no BEAM file, the abstract code is
unreadable, or a module declares an `on_load` hook. A load failure aborts the
child the same way. An aborted child cannot be counted as prepared. The test BEAM itself is never prepared, and the treatment
applies only inside P8.15 restart children.

Replicates: three per arm, six jobs in all, one run attempt. The arms run on
separate runners in the same workflow run.

## Metrics

Primary, per characterization child:

- `callback_to_result_us` from the `P815_LEASE` report for ordinal 1 (cold) and
  ordinal 2 (warm);
- the lease closure for each ordinal.

Secondary:

- the `RecoveryBudget` stage durations for both ordinals;
- `startup_us`, `guard_us` and `preload_us` from `P815_PREPARE`, kept separate
  from the transaction interval;
- a start record before each P8.15 restart child launches and a completion
  record after it returns, including the hosted fresh-child tests, written to a
  dedicated evidence file rather than the log;
- the budget sample for every characterization ordinal. Both ordinals of a
  child are judged and recorded before any failure is raised, so an unexpected
  Recovery effect on ordinal 1 stays on record as an outcome and does not drop
  ordinal 2;
- the workload exit status. Failing to preserve it fails the diagnostic step;
- for every child, the bounded `P815Port` failure class, phases and database
  failure categories, and whether it was a deliberate fault-injection child;
- ExUnit failures and any `P815_RESTART_FAILED` diagnostics.

## Decision rules

1. Control reproduction: Control A reproduces the problem if any replicate has a
   Recovery checkout deadline (`checkout_deadline` closure, or a P8.15 restart
   failure attributed to the Recovery transaction) outside the deliberate
   expiry, check-in and contended controls. The summary lists explicit
   deadline closures as `unexpected_deadlines` and every failed child as
   `restart_failures`, with fault-injection children marked `deliberate`. An
   empty deadline list is not evidence of no reproduction while
   `restart_failures` is non-empty: each listed failure is attributed from the
   preserved `P815_RESTART_FAILED` diagnostics and job log before rule 1 or
   rule 4 is decided, and any it cannot attribute is reported as unresolved.
2. If no control replicate reproduces it, the failure result is recorded as
   inconclusive. The experiment is not repeated to obtain a failure. The
   cold/warm timing comparison is still reported.
3. First-use attribution is supported when the median cold-minus-warm
   difference (ordinal 1 minus ordinal 2 `callback_to_result_us`, per child) is
   at least 50 ms larger in Control A than in Treatment B, and Treatment B's
   median ordinal 1 is within 50 ms of its own median ordinal 2.
4. If rule 3 holds and rule 1 shows a reproduction, causation is supported only
   if Treatment B has no such deadline in any replicate.
5. Any other result is reported as it is, with no claim of causation.

## Invariants that stay in force

The 350 ms transaction budget, the 500 ms public response floor, the hosted
cold-start, checkpoint, skip-cut, deliberate expiry, check-in, rollback,
continuation, durable-effect, idempotency, atomicity and non-enumeration
assertions are unchanged in both arms.

## Stopping conditions

- One workflow run for the exact diagnostic head. No unchanged-input reruns.
- `tests/well167_cold_start.py` validates each replicate. It is invalid if the
  suite did not complete, any declared test did not finish, the seed or
  `max_cases` differs, a start record has no matching completion record, any
  child lacks exactly one valid preparation report for its arm, a treatment
  guard or load failed, any child ended in a harness status (timeout, startup
  failure, harness failure or output overflow) or unconfirmed cleanup, the six
  characterization children are not all present, any of them lacks its ordinal
  1 and 2 lease and budget reports, either ordinal's `callback_to_result_us` is
  missing, not an integer or the `-1` missing-endpoint value, or the twelve
  budget samples are not each
  present exactly once. A harness timeout is never read as a Recovery deadline.
  Recovery deadlines, child exit statuses and unexpected durable effects in a
  complete replicate are outcomes, not invalidity. Invalid
  replicates are reported, not replaced.
- A source change to the diagnostic head invalidates earlier results for this
  plan.

## After the run

The decision boundary from the Master Gate authorization applies. The supported
release-representative path (Mix release, `RELEASE_MODE=embedded`, which
preloads modules from the boot script) is evaluated before any custom
application-wide loader is proposed. No permanent `NewYou.Application` change,
Recovery change, budget change, activation, or prewarming in ordinary tests is
made without a later independent Master Gate approval.
