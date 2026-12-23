# Paid Assessment, intake and seven-day plan

[WELL-436](https://app.plane.so/symphony-development/browse/WELL-436) exercises a paid Bundle on the [#503 food catalogue](https://github.com/Carpe-Diem-Media/NewYou/pull/503) and [#454 safety LAB](https://github.com/Carpe-Diem-Media/NewYou/pull/454). One synthetic recipient uses the same purchase throughout. The payer has a separate identity.

## Run the combined suite

Start from a clean checkout with the pinned Mise toolchain, DevCore, rsync, prepared Mix dependencies and TEST build, and Node with Playwright and its Chromium executable. Set `NODE_PATH` to the operator's installed Node modules if needed. Run `devcore-project doctor` in the checkout first. Use a free loopback port and a new scratch directory.

[assemble.py](assemble.py) retains the 19 published FP-003 historical pins. The connected overlay uses the [published #467](https://github.com/Carpe-Diem-Media/NewYou/pull/467) correction `ac084b34cdfcd0d9d728d1b5ecccc0310ddc4b20` (source `48a0185f`) in place of historical `2ca587fb`, and still uses the exact #468 input `860427b3a74e86cd32b941c5d2d82ebfc7a4324a`. Newer moving PR heads are not selected automatically. In a full (non-shallow) clone, fetch the public PR histories below before assembly. The assembler itself works offline and stops on a missing pinned input. A new connected TEST run remains a separate integration gate. The script copies tracked files and local build dependencies into a separate directory, omits rendered environments and overlays application and test sources there. The draft stack repeats earlier files. #468 retains #450’s assessment journey and #456’s progress integration. Where #467 and #468 both change SubmissionInput, the combined module preserves #467’s score, neutral projection and nonblank-ID preparation, then adds #468’s saved-answer review. The shared question validator remains #468’s version. No application file in the checkout changes.

```bash
set -e
git fetch --no-tags origin refs/pull/{446,447,448,450,452,453,456,457,458,459,460,461,462,463,464,465,466,467,468}/head
scratch="$(mktemp -d)"
python3 test/fp345_lab/assemble.py "$scratch/app"
cd "$scratch/app"
FP345_JOINT=1 FP005_BROWSER=1 FP005_CASE=browser_routes \
  bash tools/disposable_test.sh 55756 -- mix test \
  test/fp345_lab test/fp003_lab test/labs/fp003_vs04_t01 test/lab/fp003_vs04_t02 \
  test/new_you/temperament test/new_you/audit/assessment_observation_test.exs \
  test/new_you_web/live/assessment*test.exs test/new_you_web/*assessment*test.exs \
  test/new_you_web/{saved_answer_review,retained_history_preview}_test.exs \
  test/new_you_web/controllers/methodology_controller_test.exs \
  test/fp004_lab test/fp005_lab --seed 0
```

For just the connected tests without a browser, run this in the assembled directory.

```bash
FP345_JOINT=1 bash tools/disposable_test.sh 55755 -- mix test test/fp345_lab --seed 0
```

Run the Bundle lock test separately in fresh disposable TEST. It uses three connections and checks the PostgreSQL blocking edge before the holder commits. The ordinary recipient test and the FP-004 Plan-only controls remain independent.

```bash
FP345_CONTENTION=1 bash tools/disposable_test.sh 55757 -- mix test test/fp345_lab/bundle_test.exs test/fp004_lab/held_right_test.exs --seed 0
```

Run the [separate FP-005 scenarios](../fp005_lab/README.md#verification) from the same assembled directory. Each invocation needs its own fresh disposable database. The food import and reviewer browser cases also need the local projections described in that guide. Ordinary CI does not assemble the drafts or opt into these journeys.

## What the tests establish

- [Bundle admission](bundle_test.exs) distinguishes the recipient from the payer. [Unit tests](inputs_test.exs) cover the catalogue default, incomplete intake and the four hard food restrictions.
- [Connected journeys](connected_test.exs) exercise start and save replay, ordered Afrikaans review, incomplete answers, assessment edits during generation, withdrawal, conditional follow-up, safety review, correction and receipt recovery. The harness passes the payer’s own session to `Workspace.request_bundle_refund/3`. Commerce checks the original purchase. The recipient keeps the assessment and Plan workspace and can choose retention. Only the payer can request the gift refund. The recipient therefore cannot acknowledge both choices or start the 336-hour clock. The self-purchase fixture still offers both choices. Separate proposer and reviewer fixtures process the original Plan allocation. Generation stays closed through settlement, while Assessment progress survives.
- The English case submits four signed-in forms through Phoenix LiveViewTest. The harness saves additional expanded intake fields through FP-004. Playwright then uses the same recipient’s loopback workspace through generation, activation and correction. These are two clients using one stored journey.
- The plan records the attempt ID, method pin and revision. Feedback-only edits also invalidate current use. A changed attempt can be reviewed again before delivery. Post-delivery reattachment is outside this fixture.

## Limits

Scoring uses a fictional four-question package. The bridge reads only the method pin and exact source revision from the neutral score. It does not derive a recipe, winner or stored participant preference from counts or ties. Initial menu order comes from the fictional reviewed catalogue, not from Assessment; existing corrective/regeneration selections remain distinct. An active hard restriction excludes the fixture food oats. These choices demonstrate data flow and do not define assessment interpretation, clinical eligibility or personal nutrition targets. Recipes use the reviewed LAB catalogue.

The exercise stops at neutral scoring for Assessment. It cannot certify official submission, freeze or reporting. The disposable fulfilment records Plan use while the native right remains held after generation. The unused Plan refund uses synthetic Commerce acknowledgement. There is no live payment, production route or release approval.
