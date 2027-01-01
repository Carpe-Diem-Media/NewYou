# NewYou Paystack Gap Register — Working v1.0.8

- **Status:** OPEN ITEMS AND SCOPED RESOLUTIONS / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-22)
- **Repository baseline:** `c20000e5885324d6a8847e689ae3173a726f02b3`
- **Predecessor:** `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.7.md` (preserved unchanged)
- **Routing authority for empirical execution:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.9.md`
- **Documentary research:** frozen; this is not a list of settled findings.
- **Owner column:** ticket identifiers are taken from the manifest's owner column or from the cited Plane comment. WELL-22 retains programme accountability for residuals without a specific executable assignment. No ticket is created by this register.

Status values: `RESOLVED` (within the stated scope), `OPEN` (no accepted stage evidence), `PARTIAL` (some stages accepted with a scope limit), `CHANGED` (v1.0.2 wording superseded at v1.0.3).

## Blocking now

| Gap | Class | Blocks | v1.0.8 status | Owner | Closure evidence |
|---|---|---|---|---|---|
| G-02 Initialize ambiguity and original-reference recovery | `PRE_JIT_PROVIDER_EMPIRICAL` | Provider mechanics | `PARTIAL` — EV-001A and EV-050 A/B passed. EV-001/009 remain applicable under PAY-INV-004. | WELL-176 / WELL-190 | Resolve original visibility and status progression within the enabled path below. |
| G-04 Applicable one-off programme | `PHASE8_EXECUTABLE_PROOF` | FP-002 / applicable OQ-004 | `OPEN` | WELL-22 | Close applicable stages with accepted evidence or explicit governed non-applicability. E1a-07 accepted for selected TEST, E1a-09 partial. |

## Evidence reconciliation (new at v1.0.3)

| Gap | Class | Blocks | v1.0.8 status | Owner | Closure evidence |
|---|---|---|---|---|---|
| G-11 Private evidence custody index not reconciled | `EVIDENCE_CUSTODY` | any claim that the run register is complete at byte level | `OPEN` — the custody manifest and private run artifacts were not opened during WELL-254. Run identifiers, digests and byte-level records are not reproduced in the index. | WELL-22 (programme, executable assignment pending) | Owner or MG reconciliation of the custody index against the run register, without copying payloads into the repository or Plane. |

## Scoped architecture/JIT resolution

| Gap | Class | Closure evidence | v1.0.8 status | Owner |
|---|---|---|---|---|
| G-10 Dispute evidence minimisation | `PRIVACY/AUDIT/LEGAL_JIT` | EV-054 [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-eefbc2f8-5c83-4db7-89f2-e776e429bbc9) and [evidence index §16](NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md#16-ev-054-internal-dispute-evidence-17-december-2026) | `RESOLVED` for enabled internal TEST only | WELL-22 |

## Open release actions and evidence

These items block paid release or readiness as specified. They do **not** become internal Phase-8 blockers merely because they sit in an earlier risk wave.

| Item | Class | Release impact | v1.0.8 status | Owner |
|---|---|---|---|---|
| G-15 Launch channel allowlist | `FEATURE_PACK / PROOF-SCOPE ACTION` | EV-020 TEST card accepted by composition. Confirm the live allowlist and keep unqualified application channels disabled. | `PARTIAL` | WELL-22 |
| G-16 South-African account dispute deadline and operating behaviour | `RELEASE_ONLY` | `EV-031` plus applicable controlled-live dispute evidence before paid release | `OPEN` | WELL-260 |
| G-17 Dispute detection backstop without webhook | `RELEASE_ONLY` | `EV-030` proves live operational detection, not internal Commerce correctness | `OPEN` | WELL-260 |
| G-18 Settlement and payout reconciliation | `RELEASE_ONLY / FINANCE` | `EV-038/039` confirm live settlement mapping and Finance exception handling | `OPEN` | WELL-22 (programme, executable assignment pending) |
| G-19 Insufficient Paystack balance on owed refund | `PHASE8 + RELEASE / FINANCE` | Phase 8: `EV-053` `PHASE8_FINANCE_CONTRACT` is `PASS` for the controlled refusal only. Release: `EV-053` `RELEASE_OPERATIONS_FINANCE` is `NOT_EXECUTED` with programme accountability through WELL-22. A top-up and escalation runbook is required before paid release. | `PARTIAL` | WELL-22 (programme, executable assignment pending) |
| G-20 Production webhook, secret rotation and recovery runbook | `RELEASE_ONLY` | exercise controlled production path (`EV-022` and related runbook evidence) | `OPEN` | WELL-22 (programme, executable assignment pending) |
| G-21 Hosted checkout security | `PHASE8_SECURITY + RELEASE` | EV-036 selected hosted security proof passed. Live security and compliance confirmation remains open. | `PARTIAL` | WELL-22 |
| G-22 Test and live evidence classification audit | `RELEASE_ONLY` | `EV-045` prevents sandbox evidence from being promoted into live claims | `OPEN` | WELL-22 (programme, executable assignment pending) |
| G-23 OQ-035 abuse thresholds | `SEPARATE RELEASE GATE` | blocks paid pilot or public release, not documentary Paystack design | `OPEN` | Outside this register |

## Open outside FP-002

These do not block the one-off FP-002 path but keep global OQ-004 open as applicable:

- `EV-016` recurring and subscription failed-payment behaviour (`FUTURE_RECURRING`, `NOT_EXECUTED`);
- `EV-017` reusable Charge Authorization retry ambiguity (`FUTURE_RECURRING`, `NOT_EXECUTED`);
- proration;
- future channels, markets and currencies.

## Execution rule

Wave number is **not** sufficient to decide whether a case may execute or what it blocks. Before running a case:

1. read its `Execution stage` in the v1.0.9 empirical manifest, and its `Gate effect` in v1.0.2 manifest §4, which v1.0.9 carries unchanged;
2. load its exact case definition from the deep v0.11.0 ledger unless the full definition is present in the manifest;
3. execute only in an environment capable of satisfying that stage;
4. never mark a multi-stage case fully PASS from an earlier harness-only stage;
5. do not repeat an accepted or inconclusive run to backfill evidence. A new run needs its own owner and Master Gate authorisation, and it is recorded as a new run.

## Stage-result recording rule

The empirical manifest records result state **per execution stage**, not once per case. For a multi-stage case, a completed earlier stage must be recorded without changing outstanding later stages. Gate evaluation consumes only the stage or stages applicable to that gate.

Do not use case-level `PASS`, `NOT_EXECUTED`, `INCONCLUSIVE` or a synthetic `PARTIALLY_EXECUTED` value as a substitute for the stage dispositions in the manifest. Record scope alongside the canonical disposition. Summary reporting must distinguish cases with any executed stage, fully satisfied cases and executed stage slots.

## Closed as documentary questions

**G-01 Product promotion is closed.** DEC-314, Product §21R.2, FP-002 v0.5.0 and the compact Paystack contract already govern financial correction independently of access. An unattributable partial correction stays visible for adjudication. Unknown consequential outcomes fail closed into reconciliation, and Entitlements cannot infer which component to revoke. EV-049 controlled attribution passed. Conditional release confirmation remains open.

**G-05 and G-12 evidence questions are reconciled.** The receiver-cut proof belongs to EV-051 Stage A. The separate residual proof supports EV-024/026. R100 and CAM-001/002 have documentary dispositions in the evidence index. Decision A below governs the surviving WELL-176 obligations.

Do **not** reopen without new evidence: Commerce/Entitlements/provider authority separation; browser non-authority; webhook signature and retry model; unique reference contract; amount/currency/reference integrity; refund/dispute lifecycle separation; settlement non-authority; reusable authorization containment; metadata and privacy direction; test/live boundary; recurring exclusion from FP-002.

## Historical changes from v1.0.2 to v1.0.3

- Repository baseline moved from `a9c9a8d1` to `5f8968fe`.
- G-01 is closed under integrated authority.
- Resolved G-05 and G-12 against accepted receipts. G-11 records the private custody limitation.
- Owner columns added. Each owner is taken from the manifest or from the cited comment. No ticket was created.

## G-08 internal architecture proof satisfied

[Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) and [Master Gate](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f) accept EV-055 for the approved three-feed case. [Outage and backlog disposition](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8) accepts EV-043/044. See evidence index §13 for the historical INCONCLUSIVE scope and remaining provider limits. WELL-196 remains in review for proof traceability. WELL-176 stays blocked. DEC-292 and Roadmap §3.2 still govern provider qualification. WELL-260 retains EV-030/031 and conditional EV-013/049.

## WELL-332 scope and residuals

The [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-bc2c7875-8116-4bb6-8023-93e7fb42b4a8) records the [WELL-332 stage decisions](NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.6.md). WELL-22 retains programme accountability.
No new provider operation or execution assignment follows. Reconcile retained evidence first.

### Original-reference recovery (G-02)

[Decision A](https://app.plane.so/symphony-development/browse/WELL-176#comment-ee27c2a0-003d-4ec9-a5f6-d2c08dc57554)
preserves the first authorized handoff and status-only recovery. The [Decision A and B applicability](https://app.plane.so/symphony-development/browse/WELL-22#comment-ba3b411a-e908-4cf2-8414-38929a281ac7) ruling excludes
only the dependencies below. No whole-stage `GOVERNED_NA` was added. WELL-190 remains In Review.

| Sandbox case | Excluded dependency | Retained requirement |
|---|---|---|
| EV-001 | None for original visibility | Original attempt remains quarantined and inconclusive. Verify visibility after ambiguity is unresolved. Separate EV-001A PASS stands. |
| EV-001B | Re-presenting a lost capability | Preserve the first handoff and check the original reference. |
| EV-001C | Creating a competing payable replacement | Preserve late collection on an old link and the excess remedy. |
| EV-002 | Deliberate duplicate Initialize for prohibited redispatch | Keep the dispatch fence. No provider idempotency assumption. |
| EV-009 | Expiry-based admission | Status progression and late success remain applicable. Time alone cannot establish nonpayability. |
| EV-009A | Reusing an abandoned capability or inferring finality | Preserve uncertainty. Deny rights on non-success and reconcile later evidence. |
| EV-009B | Timeout-based replacement | Preserve the binding to the original attempt. No session-setting change or replacement test. |

### EV-021 resolved by WELL-339

The [WELL-334 certification](https://app.plane.so/symphony-development/browse/WELL-334#comment-c6ff2113-e6e7-4dc2-9d63-7fb148c72ae3) accepts the actual HTTP-stack stage only. Evidence index §15 separates genuine TEST delivery, captured replay and controlled DEV listener proof. EV-022 release checks remain open.

### Remaining proof by stage

- **Provider sandbox, WELL-176 / WELL-22.** EV-003 natural callback-first ordering remains unobserved. For EV-004 recover the exact event identity, delivery history and trial count behind the two resends. EV-005 selected TEST non-acknowledgement/redelivery stage is PASS under the [20 December adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-db0f96c5-26b6-4b9d-af61-1b0d89edc052) and evidence index §17. The observed HTTP 503 is equivalent for the accepted failed-acknowledgement rule; no exact HTTP 500, successful unreachable-receiver recovery or universal retry interval is proved. Preserve RUN-25's distinct inconclusive observation; do not repeat solely to obtain HTTP 500. See [retained cases](NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md#14-well-332-retained-evidence-15-december-2026). EV-037 remains supporting only.
- **Refund chronology, WELL-22.** EV-011 needs same-source full and partial API, signed webhook and final Verify chronology. EV-028, if reproducible, needs pending/processing through failure, webhook order and subsequent transaction status. R3 failed and its remedy remains owed. T1 remains unresolved. Neither aggregate List counts nor a reversal alone authorize a rights change.
- **EV-033 provider sandbox, WELL-22.** Genuine historical charge-success resend after refund finality remains open. Only the unsupported dispute arm is excluded. Preserve the separate controlled PASS. See [WELL-259 handoff](https://app.plane.so/symphony-development/browse/WELL-259#comment-249deddf-4e18-4787-9fd1-b1698b6c42e2).
- **EV-054 release boundary.** Only the disabled outbound builder/submission arm remains excluded. FP-003 and FP-005 own actual Assessment and Plan delivery. WELL-260 retains provider matching, the practical operator drill and offline procedure, submission, retention and acknowledgement. Internal disclosure Audit cannot establish manual release readiness.
- **Release.** EV-029 needs-attention was observed. Confirm required South African operator actions for the affected paid path. Preserve conditional EV-028/029 live confirmation, WELL-257 prolonged refund escalation, WELL-260 EV-030/031 and conditional EV-013/049, EV-038/039 settlement and all other release rows. EV-016/017 remain future recurring work.

### Accepted internal scopes

G-03 is satisfied for EV-050/051 selected stacks. G-06 is satisfied by EV-052 controlled vocabulary handling.
G-07 retains EV-012/033/046/014/008 application proof independently of genuine EV-033.
G-09 retains EV-010/025 provider acceptance and EV-025/026/051 application or stack proof.
G-14 is satisfied by EV-042 within [bounded S3](https://app.plane.so/symphony-development/browse/WELL-199#comment-f1f6915e-04e4-4f8e-a006-ffad93af7aae).
No stage closes FP-002, OQ-004 or paid release by itself.
