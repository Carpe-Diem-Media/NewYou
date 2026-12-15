# NewYou Paystack Gap Register — Working v1.0.4

- **Status:** OPEN ITEMS ONLY / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-196)
- **Repository baseline:** `791b241fdcf8b9bbfd414c1410acbf5e12e5e455`
- **Predecessor:** `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.3.md` (preserved unchanged)
- **Routing authority for empirical execution:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.5.md`
- **Documentary research:** frozen; this is not a list of settled findings.
- **Owner column:** ticket identifiers are taken from the manifest's owner column or from the cited Plane comment. WELL-22 retains programme accountability for residuals without a specific executable assignment. No ticket is created by this register.

Status values: `OPEN` (no accepted stage evidence), `PARTIAL` (some stages accepted with a scope limit), `CHANGED` (v1.0.2 wording superseded at v1.0.3).

## Blocking now

| Gap | Class | Blocks | v1.0.4 status | Owner | Closure evidence |
|---|---|---|---|---|---|
| G-02 Initialize ambiguity / safe attempt replacement | `PRE_JIT_PROVIDER_EMPIRICAL` | provider-mechanics freeze for the one-off checkout path | `PARTIAL` — EV-050 stage A and the distinct EV-001A run `PASS`; EV-001 overall and the original EV-001A run remain `INCONCLUSIVE`; EV-001B, EV-001C, EV-002, EV-009, EV-009A, EV-009B and EV-041 `NOT_EXECUTED`. The documented R100 Initialize did not execute the browser stage. | WELL-176 (Blocked) | Provider-only Wave-1 stages for EV-001/001A/001B/001C/002/009/009A/009B/041 accepted by MG. |
| G-03 Actual NewYou mutation transport cannot hide retries | `PHASE8_ACTUAL_STACK_PROOF` | actual integration proof | `PARTIAL` — EV-051 `PHASE8_ACTUAL_HTTP_STACK` `PASS` for the refund path only. EV-050 stage B `NOT_EXECUTED`. EV-051 stage A passed on the accepted receiver-cut harness. | EV-050 stage B: WELL-22 (programme). EV-051: WELL-194 (Done) | EV-050 stage B against the selected Elixir HTTP client, middleware and proxy stack. |
| G-04 Applicable one-off NewYou integration and reconciliation programme | `PHASE8_EXECUTABLE_PROOF` | FP-002 stated outcome / applicable OQ-004 scope | `OPEN` — closure state remains `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`. | WELL-22 (programme) and the owners in G-06 to G-14 | All manifest cases whose Gate Effect includes `BLOCKS_PHASE8_*` or `BLOCKS_FP002_OUTCOME` reach PASS or explicitly governed N/A. Release-only cases are excluded from this internal-proof closure. |

## Evidence reconciliation (new at v1.0.3)

| Gap | Class | Blocks | v1.0.4 status | Owner | Closure evidence |
|---|---|---|---|---|---|
| G-11 Private evidence custody index not reconciled | `EVIDENCE_CUSTODY` | any claim that the run register is complete at byte level | `OPEN` — the custody manifest and private run artifacts were not opened during WELL-254. Run identifiers, digests and byte-level records are not reproduced in the index. | WELL-22 (programme, executable assignment pending) | Owner or MG reconciliation of the custody index against the run register, without copying payloads into the repository or Plane. |

## Open architecture/JIT proof

| Gap | Class | Closure evidence | v1.0.4 status | Owner |
|---|---|---|---|---|
| G-06 Unknown provider status/event/schema handling | `ARCHITECTURAL_PROOF_REQUIRED` | `EV-052` Phase-8 synthetic adapter contract tests, with fail-closed observability. EV-052 remains `INCONCLUSIVE` overall. The corrected TEST payment arm is accepted. | `PARTIAL` | WELL-22 (programme, executable assignment pending) |
| G-07 Durable exactly-once business consequence under duplicate, reordered evidence and restart | `ARCHITECTURAL_PROOF_REQUIRED` | Commerce/Entitlements executable proof under the applicable Phase-8 cases (EV-012, EV-033, EV-046, EV-014, EV-008). | `OPEN` | WELL-259 (EV-012, EV-033, EV-046); WELL-191 (Done, bounded) for EV-014 and EV-008 |
| G-09 Refund mutation hidden retry and timeout dedupe | `EMPIRICAL + ARCHITECTURAL_PROOF` | provider mechanics `EV-010/025` (both `PASS`, `PRE_JIT_PROVIDER_SANDBOX`), `EV-026` concurrency proof (`PASS` overlapping pair only; concurrent duplicate partial-refund NewYou proof `NOT_EXECUTED`), and `EV-051` actual-stack stage | `PARTIAL` | WELL-194 (Done) for the provider stages and the EV-026 PHASE8 stage |
| G-10 Dispute evidence minimisation and sensitive-data escalation | `PRIVACY/AUDIT/LEGAL_JIT` | `EV-054` plus governed Privacy/Audit/Operations contract | `OPEN` | WELL-259 (EV-054) |
| G-14 Operator/Finance correction cannot bypass Commerce | `ARCHITECTURAL/OPERATIONS_PROOF` | `EV-042` plus scoped audit proof | `OPEN` | WELL-199 / WELL-22 |

## Open release actions and evidence

These items block paid release or readiness as specified. They do **not** become internal Phase-8 blockers merely because they sit in an earlier risk wave.

| Item | Class | Release impact | v1.0.4 status | Owner |
|---|---|---|---|---|
| G-15 Exact FP-002 launch Paystack channel allowlist | `FEATURE_PACK / PROOF-SCOPE ACTION` | each enabled channel must pass applicable `EV-020`. Recommended first candidate is card-only. EV-020 per-channel stages are `NOT_EXECUTED`. | `OPEN` | WELL-22 (programme) |
| G-16 South-African account dispute deadline and operating behaviour | `RELEASE_ONLY` | `EV-031` plus applicable controlled-live dispute evidence before paid release | `OPEN` | WELL-260 |
| G-17 Dispute detection backstop without webhook | `RELEASE_ONLY` | `EV-030` proves live operational detection, not internal Commerce correctness | `OPEN` | WELL-260 |
| G-18 Settlement and payout reconciliation | `RELEASE_ONLY / FINANCE` | `EV-038/039` confirm live settlement mapping and Finance exception handling | `OPEN` | WELL-22 (programme, executable assignment pending) |
| G-19 Insufficient Paystack balance on owed refund | `PHASE8 + RELEASE / FINANCE` | Phase 8: `EV-053` `PHASE8_FINANCE_CONTRACT` is `PASS` for the controlled refusal only. Release: `EV-053` `RELEASE_OPERATIONS_FINANCE` is `NOT_EXECUTED` with programme accountability through WELL-22. A top-up and escalation runbook is required before paid release. | `PARTIAL` | WELL-22 (programme, executable assignment pending) |
| G-20 Production webhook, secret rotation and recovery runbook | `RELEASE_ONLY` | exercise controlled production path (`EV-022` and related runbook evidence) | `OPEN` | WELL-22 (programme, executable assignment pending) |
| G-21 Hosted Checkout card-data boundary and applicable security confirmation | `PHASE8_SECURITY + RELEASE` | `EV-036` architecture and data-flow proof, plus applicable release or compliance confirmation | `OPEN` | WELL-22 (programme) |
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

1. read its `Execution stage` in the v1.0.5 empirical manifest, and its `Gate effect` in v1.0.2 manifest §4, which v1.0.3 carries unchanged;
2. load its exact case definition from the deep v0.11.0 ledger unless the full definition is present in the manifest;
3. execute only in an environment capable of satisfying that stage;
4. never mark a multi-stage case fully PASS from an earlier harness-only stage;
5. do not repeat an accepted or inconclusive run to backfill evidence. A new run needs its own owner and Master Gate authorisation, and it is recorded as a new run.

## Stage-result recording rule

The empirical manifest records result state **per execution stage**, not once per case. For a multi-stage case, a completed earlier stage must be recorded without changing outstanding later stages. Gate evaluation consumes only the stage or stages applicable to that gate.

Do not use case-level `PASS`, `NOT_EXECUTED`, `INCONCLUSIVE` or a synthetic `PARTIALLY_EXECUTED` value as a substitute for the stage dispositions in the manifest. Record scope alongside the canonical disposition. Summary reporting must distinguish cases with any executed stage, fully satisfied cases and executed stage slots.

## Closed as documentary questions

**G-01 Product promotion is closed.** DEC-314, Product §21R.2, FP-002 v0.4.0 and the compact Paystack contract already govern financial correction independently of access. An unattributable partial correction stays visible for adjudication. Unknown consequential outcomes fail closed into reconciliation, and Entitlements cannot infer which component to revoke. The outstanding EV-049 attribution proof remains open.

**G-05 and G-12 evidence questions are reconciled.** The receiver-cut proof belongs to EV-051 Stage A. The separate residual proof supports EV-024/026. R100 and CAM-001/002 have documentary dispositions in the evidence index. The outstanding browser, expiry and replacement proofs remain with WELL-176.

Do **not** reopen without new evidence: Commerce/Entitlements/provider authority separation; browser non-authority; webhook signature and retry model; unique reference contract; amount/currency/reference integrity; refund/dispute lifecycle separation; settlement non-authority; reusable authorization containment; metadata and privacy direction; test/live boundary; recurring exclusion from FP-002.

## Changes from v1.0.2

- Repository baseline moved from `a9c9a8d1` to `5f8968fe`.
- G-01 is closed under integrated authority. EV-049 empirical attribution proof remains open.
- Resolved G-05 and G-12 against accepted receipts. G-11 records the private custody limitation.
- Owner columns added. Each owner is taken from the manifest or from the cited comment. No ticket was created.

## G-08 internal architecture proof satisfied

[Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) and [Master Gate](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f) accept EV-055 for the approved three-feed case. [Outage and backlog disposition](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8) accepts EV-043/044. See evidence index §13 for the historical INCONCLUSIVE scope and remaining provider limits. WELL-196 remains in review for proof traceability. WELL-176 stays blocked. DEC-292 and Roadmap §3.2 still govern provider qualification. WELL-260 retains EV-030/031 and conditional EV-013/049.
