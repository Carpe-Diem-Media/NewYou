# FP-004 and FP-005 disposable workspace

Use a trusted single-user workstation. All six loopback consoles are available to the local operator. The synthetic roles demonstrate different operations and cannot establish independent human approval. Never enter personal data. Menus and energy values are fictional examples, unsuitable for dietary use.

Run from the repository root after DevCore doctor passes. Use a free disposable database port.

```bash
FP005_WORKSPACE=1 FP005_SERVE=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/workspace_test.exs
```

Open the six addresses printed by the test. The workspace closes after 30 minutes. The wrapper removes its own database on exit. Refresh a tab after using a different role. Old forms are rejected.

1. Save fictional titles in Editor. Open Review and approve both languages. Open Publish and publish the reviewed edition.
2. In Participant select A, optionally exclude an ingredient and generate. Expand a meal to see its preparation instructions. Start the plan, record daily and weekly check-ins, pause, resume and change language or units. Reload to restore the saved choices.
3. Select the sample reassessment and regenerate once. Expand the previous plan. Simulate a safety change, correct the changed observation, run the second fixture assessment and manually resume. Publish and withdraw a newer edition. The original purchase keeps its title and seven days while its own approvals and media rights remain valid. Revoke the shared illustration rights to hide the plan and image.
4. On a fresh purchase, save D with four meals and reload. Submit D to see missing information. Submit C and use Safety to request updated information. Return to Participant, reload, select A, submit, generate and activate. Report a sample safety change through the check-in. Correct the observation, reassess and manually resume.
5. For the alternative journey, restart with a fresh disposable database. Choose B, request a refund and open Commerce to apply the synthetic correction. Reload Participant to see the acknowledged outcome.

For two separate purchases, add `FP005_CASE=browser_pair` to the serve command. Use the first participant to generate and the second to request a refund. Settle it in the second Commerce console. Reload the first participant to continue the original plan. Each purchase uses a separate fictional publication and protocol scope.

## Verification

Run each row against a fresh database. The protocol scopes have single-use histories. Browser tests require Node, Playwright available to Node and its installed Chromium. Set NODE_PATH to the existing module directory when necessary.

```bash
bash tools/disposable_test.sh 55592 -- mix test test/fp004_lab test/fp005_lab --seed 0
FP005_JOINT=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/joint_journey_test.exs --seed 0
FP005_WORKSPACE=1 FP005_CASE=fulfilment bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/fulfilment_postcommit_recovery_test.exs --seed 0
FP005_PAID_BURST=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/paid_burst_test.exs --seed 0
FP005_DELETION=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/paid_deletion_test.exs --seed 0
for proof in worker browser first_failure revision; do
  FP005_GENERATION=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/generation_recovery_test.exs --only "generation:$proof" --seed 0 || exit 1
done
FP004_POPULATED_RECEIPT=1 bash tools/disposable_test.sh 55592 -- mix test test/fp004_lab/protocol_populated_migration_test.exs --seed 0
FP005_REASSESSMENT=1 bash tools/disposable_test.sh 55592 -- mix test test/fp004_lab/protocol_reassessment_test.exs --seed 0
for scenario in primary routes reassessments publication edition recovery scoped_recovery health refund fulfilment purchases purchase_delivery_refund interruption usage replacement_usage replacement_delivered replacement_paused expiry race refund_race browser browser_infeasible browser_repeat_concern browser_routes browser_refund browser_stale_copy browser_four_meals browser_pair; do
  browser=0
  case "$scenario" in browser*) browser=1;; esac
  FP005_WORKSPACE=1 FP005_CASE="$scenario" FP005_BROWSER="$browser" bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/workspace_test.exs --seed 0 || exit 1
done
```

The purchase, FP-004 observations, initial receipt, snapshots and synthetic correction use disposable PostgreSQL. The LAB records successful consumption through an Entitlements TEST resource keyed to the paid right in the same transaction as the locked workspace. Native Entitlements still reports the source held after generation. The refund path uses the existing TEST Commercial correction and entitlement closure. Approval, nutrition, reassessment, profile differences and protocol outcomes are controlled fixtures. This harness supplies no production route or approved clinical methodology.

The `reassessments` scenario revisits an earlier intake outcome and completes two consecutive concern/correction/manual-resume cycles. Each fresh assessment receives its own immutable Safety decision ID; an exact retry reuses the current receipt. The later episode stays on the existing second TEST protocol version.

Usage counts a new progress entry only when its current receipt matches the request's delivery and the locked workspace version proves it came later. Replays of the same receipt agree on one version. Conflicting versions leave usage unknown. Calendar dates do not establish order. Replacement entries without a receipt remain unknown. The report keeps earlier confirmed actions and marks both rate fields unknown while any observation is unresolved. These are synthetic counts only.

The burst test uses six workers and two purchases. Its timings describe this local run only. The deletion test exercises pending access refusal, cancellation, interrupted completion, replay and an owed refund. A completed deletion removes the private workspace snapshot. The disposable fixture retains a tombstone and separate receipt evidence. It does not define production retention periods or implement erasure across the full platform.


To exercise infeasibility, select A and exclude both oats and yogurt. Neither fictional set can satisfy the request. No plan appears. Revise the choices to start a separate request or use the unused-right refund. The generation test interrupts one worker after its claim commits. A later worker completes real disposable fulfilment but exits without returning its reply; a separate reader reconciles the original persisted plan, receipt and entitlement consequence. Missing acknowledgement does not trigger a retry or another delivery. Two failed attempts exhaust the fixture budget and record an alert in the workspace. After a reset, the test blocks receipt and fulfilment inserts in turn. Each failed delivery rolls back before the worker records the failure against the same running claim. A second exhaustion keeps one alert for the request. Only the TEST worker interface can reconcile or resume processing. The test does not provision an operational queue, notification channel or real-world retry budget.

Each TEST worker claim pins the shared content edition and both locale revisions. Publishing a different approved edition while a worker is away prevents that attempt from delivering it. This leaves the attempt unchanged for explicit reconciliation: the mismatch does not spend a retry, consume the held right, or create a delivery. A missing pin on a historical running claim cannot establish a match.
