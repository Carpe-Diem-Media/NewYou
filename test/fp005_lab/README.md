# FP-004 and FP-005 disposable workspace

Use a trusted single-user workstation. All seven loopback consoles are available to the local operator. The synthetic roles demonstrate different operations and cannot establish independent human approval. Never enter personal data. The example menus use real USDA food observations. The selections, equivalence rules and portion sizes are fictional. Never use these menus as dietary guidance.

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

## Food catalogue

The Nutrition address opens a separate English operator console. It has no participant or purchase context. The default run seeds twelve SR Legacy foods from `usda_menu.json`. The two menus use ten, with raw chicken and avocado available for the calculation check. The operator can withdraw or reapprove an exact revision. A running TEST request binds the approval revisions captured at admission. Withdrawal of a selected food, even if followed by reapproval before the worker returns, invalidates that request without spending a retry or the paid right. A new request may use new approvals; an unavailable worker/read is retryable, and a withdrawal unrelated to the selected menu is not a blocker. An already fulfilled edition remains the original snapshot: withdrawal suppresses current access, and reapproval may restore that original access without a new fulfilment. Both purchases share the same catalogue.

For a larger search corpus, use the three original USDA CSV ZIPs in `~/Downloads/FAO` and the Open Food Facts JSONL gzip. Keep projections outside Git. Run in Bash from the checkout root.

```bash
set -eo pipefail
data="$HOME/Documents/NewYou/food-lab"
mkdir -p "$data"
python3 test/fp005_lab/extract_usda.py "$data/usda.jsonl"
archive="$HOME/Downloads/openfoodfacts-products.jsonl.gz"
release="$(sha256sum "$archive" | cut -d' ' -f1)"
pigz -dc "$archive" | python3 test/fp005_lab/extract_off.py "$release" > "$data/off-za.jsonl"
```

The extractor checks each USDA archive digest and uses release-specific nutrient codes. It retains reported energy and decimal gram values per 100 g, including zero. Missing or negative observations can be inspected but cannot become recipe inputs. Household factors are specific to the named preparation. Decimal calculations add edible quantities before rounding. The soup uses a two-serving cooked batch. Serving allocation does not infer cooking retention. The LAB uses reported kcal, converts by 4.184, rounds each meal half up and adds the displayed meals. Reloading or changing units uses the stored projections.

To use the prepared files, set the two paths for the command below. The ZA projection contains 10,235 rows with original line identities. Use `--global-scope` on the extractor for a separate worldwide file. Text search returns up to 20 matches. Barcode search preserves leading zeros and shows every match in the loaded corpus. A reviewer selects an individual product and a reviewed food. The link supplies no nutrient values. Raw product data, exports and observations outside the menu stay off Git.

```bash
data="$HOME/Documents/NewYou/food-lab"
FP005_USDA="$data/usda.jsonl" FP005_OFF="$data/off-za.jsonl" \
  FP005_WORKSPACE=1 FP005_SERVE=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/workspace_test.exs
```

The import proof checks the original release counts and performs 31 local lookups per query through Ash. Use `FP005_FULL_OFF=1` and point `FP005_OFF` at the worldwide projection to check all 4,755,629 products. Allow several minutes and enough memory for the disposable PostgreSQL filesystem. The timings describe this machine and query set only. The full import is opt-in.

```bash
python3 -B -m unittest discover -s test/fp005_lab -p 'test_extract*.py'
FP005_FOOD=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/food_source_test.exs --seed 0
data="$HOME/Documents/NewYou/food-lab"
FP005_USDA="$data/usda.jsonl" FP005_OFF="$data/off-za.jsonl" \
  FP005_IMPORT=1 bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/food_import_test.exs --seed 0
FP005_USDA="$data/usda.jsonl" FP005_OFF="$data/off-za.jsonl" \
  FP005_WORKSPACE=1 FP005_BROWSER=1 FP005_CASE=browser_food bash tools/disposable_test.sh 55592 -- mix test test/fp005_lab/workspace_test.exs --seed 0
```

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

The purchase, FP-004 observations, initial receipt, snapshots and synthetic correction use disposable PostgreSQL. The LAB records successful consumption through an Entitlements TEST resource keyed to the paid right in the same transaction as the locked workspace. Native Entitlements still reports the source held after generation. The refund path uses the existing TEST Commercial correction and entitlement closure. Approvals, recipe choices, reassessment, profile differences and protocol outcomes are controlled fixtures. This harness supplies no production route or approved clinical methodology.

The `reassessments` scenario revisits an earlier intake outcome and completes two consecutive concern/correction/manual-resume cycles. Each fresh assessment receives its own immutable Safety decision ID; an exact retry reuses the current receipt. The later episode stays on the existing second TEST protocol version.

Usage counts a new progress entry only when its current receipt matches the request's delivery and the locked workspace version proves it came later. Replays of the same receipt agree on one version. Conflicting versions leave usage unknown. Calendar dates do not establish order. Replacement entries without a receipt remain unknown. The report keeps earlier confirmed actions and marks both rate fields unknown while any observation is unresolved. These are synthetic counts only.

The burst test uses six workers and two purchases. Its timings describe this local run only. The deletion test exercises pending access refusal, cancellation, interrupted completion, replay and an owed refund. A completed deletion removes the private workspace snapshot. The disposable fixture retains a tombstone and separate receipt evidence. It does not define production retention periods or implement erasure across the full platform.


To exercise infeasibility, select A and exclude both oats and yogurt. Neither fictional set can satisfy the request. No plan appears. Revise the choices to start a separate request or use the unused-right refund. The generation test interrupts one worker after its claim commits. A later worker completes real disposable fulfilment but exits without returning its reply; a separate reader reconciles the original persisted plan, receipt and entitlement consequence. Missing acknowledgement does not trigger a retry or another delivery. Two failed attempts exhaust the fixture budget and record an alert in the workspace. After a reset, the test blocks receipt and fulfilment inserts in turn. Each failed delivery rolls back before the worker records the failure against the same running claim. A second exhaustion keeps one alert for the request. Only the TEST worker interface can reconcile or resume processing. The test does not provision an operational queue, notification channel or real-world retry budget.

Each TEST worker claim pins the shared content edition and both locale revisions. Publishing a different approved edition while a worker is away prevents that attempt from delivering it. This leaves the attempt unchanged for explicit reconciliation: the mismatch does not spend a retry, consume the held right, or create a delivery. A missing pin on a historical running claim cannot establish a match.
