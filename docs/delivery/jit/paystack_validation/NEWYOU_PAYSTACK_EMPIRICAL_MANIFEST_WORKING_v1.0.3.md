# NewYou Paystack Empirical Manifest — Working v1.0.3

- **Status:** WORKING / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-254)
- **Repository baseline:** `5f8968fe2882b4586c1f59a489646c0ed6f1dc96` (`origin/main` when reconciled)
- **Predecessor:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md` (preserved unchanged; its `0 / 59` and `0 / 85` statements describe v1.0.2 only)
- **Semantic contract:** `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` (unchanged)
- **Case definitions:** `deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` (59 `### PAYSTACK-EV-` headings, parity checked)
- **Routing:** Wave and Execution Stage are carried unchanged from v1.0.2 §4 and shown in the table below. Gate Effect is not repeated here; it remains as recorded in v1.0.2 §4.
- **Checker:** `tools/check_paystack_empirical_ledger.py` derives every count in this file from the stage table in §3.

## 0. Summary (derived)

| Measure | v1.0.3 value |
|---|---:|
| Cases with any executed stage (`PASS`, `PASS-SCOPED`, `FAIL`, `INCONCLUSIVE`) | **18 / 59** |
| Fully satisfied cases (every applicable stage `PASS` or `GOVERNED_NA`) | **0 / 59** |
| Executed stage slots | **22 / 85** |
| Stage dispositions: `PASS` | 0 |
| Stage dispositions: `PASS-SCOPED` | 15 |
| Stage dispositions: `FAIL` | 0 |
| Stage dispositions: `INCONCLUSIVE` | 7 |
| Stage dispositions: `GOVERNED_NA` | 0 |
| Stage dispositions: `NOT_EXECUTED` | 63 |

`PASS-SCOPED` is a working marker, not a v1.0.0 contract value. It records a Master Gate-accepted PASS limited to a stated scope. It counts as executed, never satisfies the stage, and must be confirmed by Master Gate before it is relied on for any gate. See §5.

**Closure state:** `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`. No stage in this file supports a higher closure state.

## 1. Reconciliation rules

1. A stage disposition is taken from the most recent Master Gate (MG) disposition that names that exact case and stage. Later MG supersession replaces earlier dispositions; earlier runs remain historical evidence and are cited in the evidence index.
2. Author-reported results without an MG stage disposition stay `NOT_EXECUTED`. They are cited in the evidence column and listed in §5 for confirmation. They are not promoted.
3. A scoped MG acceptance is recorded as `PASS-SCOPED` with its limit. A scoped acceptance never fills a stage it did not name.
4. `INCONCLUSIVE` records an attempted stage whose evidence cannot establish PASS or FAIL. Upstream provider faults that occur before the fault point are not `FAIL`.
5. No stage is marked `GOVERNED_NA`. No governance decision in the reviewed sources establishes N/A for any stage.
6. Release-only stages are not evidence for internal Phase 8 proof, and the reverse holds.
7. Ownership in the table is the owner named by the user brief or by the Plane comment cited. `Unassigned - MG disposition` means no ticket was found that owns the residual. No ticket is created in this file.

## 2. Two-stage rule (EV-050 / EV-051)

- Stage A (`PRE_JIT_HARNESS_SANITY`) proves only that the temporary harness emits one mutation request under induced loss.
- Stage B (`PHASE8_ACTUAL_HTTP_STACK`) proves the selected Elixir HTTP client, middleware and proxy stack. A stage A PASS never satisfies stage B.
- EV-050 stage B remains `NOT_EXECUTED` (WELL-22 programme). EV-051 stage B is `PASS-SCOPED` for the refund path only.

## 3. Case × stage table

One row per stage slot. Columns: case, wave, execution stage, current disposition, owner, evidence reference (Plane comment date and Master Gate or author attribution), and scope limit.

| Case | Wave | Execution stage | Disposition | Owner | Evidence reference | Scope limit |
|---|---|---|---|---|---|---|
| `PAYSTACK-EV-001` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | MG 2026-11-23 12:17 BLOCKED/STOP adjudication | Initialize upstream HTTP 400 before fault point; a Verify miss or abandoned status is not terminal nonpayability |
| `PAYSTACK-EV-001A` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | MG 2026-11-23 12:17 (quarantined; not superseded) | Author-reported preserved-reference observation is not accepted as stage PASS |
| `PAYSTACK-EV-001B` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-27 NO-GO exact-run readiness; MG 2026-11-28 | No accepted run; Popup V2 path not proven no-extra-POST |
| `PAYSTACK-EV-001C` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Retry-while-payable not executed |
| `PAYSTACK-EV-002` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Duplicate Initialize not executed |
| `PAYSTACK-EV-009` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Session expiry disabled; no run |
| `PAYSTACK-EV-009A` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Abandoned/expiry not executed |
| `PAYSTACK-EV-009B` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Session-timeout configuration not authorised; no run |
| `PAYSTACK-EV-041` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Reference compatibility not executed |
| `PAYSTACK-EV-050` | 1 | `PRE_JIT_HARNESS_SANITY` | `PASS-SCOPED` | WELL-176 (Blocked) | MG 2026-11-22 independent reproduction of temporary harness PASS | Temporary loopback harness emits one Initialize POST under induced loss; not the selected Elixir stack |
| `PAYSTACK-EV-050` | 1 | `PHASE8_ACTUAL_HTTP_STACK` | `NOT_EXECUTED` | WELL-22 (programme) | MG 2026-11-22 / 2026-11-23: Stage B not executed | Selected Elixir HTTP client/middleware/proxy Initialize proof not executed |
| `PAYSTACK-EV-003` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | MG 2026-11-30 provider-ordering residual | Natural callback-first wire ordering not observed; not FAIL |
| `PAYSTACK-EV-003` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS-SCOPED` | WELL-191 (Done, bounded) | MG 2026-11-30 ordering invariant supported by webhook-first/browser-loss and controlled reverse ingress | NewYou ordering only; natural provider order remains INCONCLUSIVE |
| `PAYSTACK-EV-004` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29/30 observed scope retained; no provider-stage promotion | Genuine Dashboard resend observed twice; stage not promoted |
| `PAYSTACK-EV-004` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-30 observed scope retained | One receipt/payment/right observed; no stage promotion |
| `PAYSTACK-EV-005` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 no provider-stage promotion | Genuine 503 and automatic retry observed; outage and window evidence not a stage PASS |
| `PAYSTACK-EV-005` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 observed scope retained | Acknowledgement boundary observed; NewYou stage not promoted |
| `PAYSTACK-EV-006` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 controlled negatives and replay observed | Captured signed fixture completion not accepted |
| `PAYSTACK-EV-021` | 2 | `PHASE8_ACTUAL_HTTP_STACK` | `NOT_EXECUTED` | Unassigned - MG disposition | WELL-194 comment 2026-12-06 (signed delivery open) | Paystack-captured TEST body and signature not yet accepted |
| `PAYSTACK-EV-037` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-191 (Done, bounded) | MG 2026-11-29 failed manual resend after tunnel outage remains inconclusive | Supporting evidence; not an independent blocker |
| `PAYSTACK-EV-007` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-191 (Done, bounded) | MG 2026-11-29 accepted observed known-reference/no-webhook success scope | Known-reference success scope only; no unattended cron claim |
| `PAYSTACK-EV-007` | 2 | `PHASE8_RECONCILIATION_PROOF` | `PASS-SCOPED` | WELL-191 (Done, bounded) | MG 2026-11-29 accepted observed known-reference/no-webhook success scope | Known-reference success scope only; no unattended cron claim |
| `PAYSTACK-EV-014` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 crash-cut and two-restart matrix remains | Genuine pre-application recovery observed only |
| `PAYSTACK-EV-008` | 3 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 mismatch proof pending | Amount/currency/reference mismatch matrix not accepted |
| `PAYSTACK-EV-018` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190 comment 2026-11-29 (requested_amount and partial-debit configuration not recorded) | Actual amount positive; requested_amount not recorded |
| `PAYSTACK-EV-018` | 3 | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Amount integrity adapter proof not accepted |
| `PAYSTACK-EV-019` | 3 | `PHASE8_CONFIGURATION_PROOF` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Customer fee pass-through guard not accepted |
| `PAYSTACK-EV-019` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-020` | 3 | `PRE_JIT_PROVIDER_SANDBOX_PER_CHANNEL` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190 comment 2026-11-29 (card path positive; full per-channel matrix open) | Card channel observed; per-channel matrix not accepted |
| `PAYSTACK-EV-020` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release channel allowlist not confirmed |
| `PAYSTACK-EV-024` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 19:03 PASS residual evidence | Two genuine distinct TEST collections bound to one synthetic intent; no authoritative excess claim |
| `PAYSTACK-EV-024` | 3 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | MG 2026-12-05 13:47 did not enumerate EV-024 stage; E2b-01 author-reported internal | Pending MG stage disposition |
| `PAYSTACK-EV-010` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 18:42 PASS (runner-level withholding and exact discovery) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 18:42 PASS (observed runner-level withholding and exact discovery) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PHASE8_RECONCILIATION_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | WELL-194 E2b-06 author-reported internal verification; no MG stage disposition | Pending MG stage disposition |
| `PAYSTACK-EV-051` | 4 | `PRE_JIT_HARNESS_SANITY` | `NOT_EXECUTED` | WELL-194 (Done) | MG 2026-12-03 18:42 not certified by runner withholding; candidate 3ac06b18 awaiting MG disposition | Author-reported stage A pending MG confirmation |
| `PAYSTACK-EV-051` | 4 | `PHASE8_ACTUAL_HTTP_STACK` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-05 13:47 retained prior scoped EV-051B acceptance | Refund path only; Req/Finch counted response-loss test |
| `PAYSTACK-EV-011` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | Unassigned - MG disposition | MG 2026-12-03 18:42; MG 2026-12-05 13:47 EV-011 open | Full pending and processed observed; failed chronology and signed event evidence absent |
| `PAYSTACK-EV-026` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 19:03 residual PASS; overlapping pair only | Identical body and reference overlap; sequential 409 is not concurrency proof |
| `PAYSTACK-EV-026` | 4 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | No MG stage disposition located | Concurrent duplicate partial-refund NewYou proof pending |
| `PAYSTACK-EV-027` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 supplemental disposition: sequential cumulative PASS (supersedes 18:42 INCONCLUSIVE) | Two exact refunds at original principal; no remaining-capacity field inferred |
| `PAYSTACK-EV-027` | 4 | `PHASE8_NEWYOU_PROOF` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-05 13:47 retained prior scoped EV-027 acceptance | Sequential cumulative NewYou reservation only |
| `PAYSTACK-EV-028` | 4 | `PRE_JIT_PROVIDER_SANDBOX_IF_REPRODUCIBLE` | `INCONCLUSIVE` | Unassigned - MG disposition | MG 2026-12-03 18:42 | Timeout unknown, not failed; empty Lists cannot establish rejection |
| `PAYSTACK-EV-028` | 4 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | Unassigned - MG disposition | Release stage untouched | Conditional controlled-live evidence |
| `PAYSTACK-EV-048` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-03 18:42 PASS | Partial reversed observed; reversed does not invalidate the purchase |
| `PAYSTACK-EV-048` | 4 | `PHASE8_ADAPTER_CONTRACT` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-05 13:47 retained prior scoped EV-048 acceptance | Reversed maps to unknown and quarantines; no entitlement change |
| `PAYSTACK-EV-029` | 4 | `PRE_JIT_PROVIDER_SANDBOX_IF_AVAILABLE` | `INCONCLUSIVE` | Unassigned - MG disposition | MG 2026-12-03 18:42 | Needs-attention observed; operator workflow not independently verified |
| `PAYSTACK-EV-029` | 4 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | Unassigned - MG disposition | Release stage untouched | Conditional controlled-live evidence |
| `PAYSTACK-EV-053` | 4 | `PHASE8_FINANCE_CONTRACT` | `PASS-SCOPED` | WELL-194 (Done) | MG 2026-12-05 13:47 retained prior scoped EV-053 acceptance | Controlled insufficient-balance refusal; not release operations |
| `PAYSTACK-EV-053` | 4 | `RELEASE_OPERATIONS_FINANCE` | `NOT_EXECUTED` | Unassigned - MG disposition | WELL-257 covers prolonged refund recovery only | Release Operations/Finance not owned by any ticket |
| `PAYSTACK-EV-013` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Dispute event/API lifecycle not executed |
| `PAYSTACK-EV-013` | 5 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (controlled LIVE if required) | Conditional controlled-live evidence |
| `PAYSTACK-EV-030` | 5 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (EV-030/031 RELEASE_ONLY) | Dispute detection backstop not executed |
| `PAYSTACK-EV-032` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Dispute duplicate/reorder not executed |
| `PAYSTACK-EV-032` | 5 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Dispute duplicate/reorder not executed |
| `PAYSTACK-EV-033` | 5 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope (sandbox) per WELL-194/259 MG dispositions 2026-12-06 | Old charge.success replay not executed |
| `PAYSTACK-EV-033` | 5 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Finality after refund/dispute not executed |
| `PAYSTACK-EV-012` | 5 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Reordered old success after refund/reversal not executed |
| `PAYSTACK-EV-046` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Refund/dispute collision not executed |
| `PAYSTACK-EV-046` | 5 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Refund/dispute collision not executed |
| `PAYSTACK-EV-049` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Partial final dispute not executed |
| `PAYSTACK-EV-049` | 5 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Component non-identity not executed |
| `PAYSTACK-EV-049` | 5 | `RELEASE_CONFIRMATION_IF_REQUIRED` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (release confirmation if required) | Conditional release confirmation |
| `PAYSTACK-EV-054` | 5 | `PHASE8_PRIVACY_AUDIT_CONTRACT` | `NOT_EXECUTED` | WELL-259 | WELL-259 scope | Dispute evidence minimisation not executed |
| `PAYSTACK-EV-043` | 6 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | Unassigned - MG disposition | No ticket assigns EV-043 | Provider outage in-flight checkout not executed |
| `PAYSTACK-EV-044` | 6 | `PHASE8_RECONCILIATION_PROOF` | `NOT_EXECUTED` | Unassigned - MG disposition | No ticket assigns EV-044 | Verification rate-limit backlog not executed |
| `PAYSTACK-EV-042` | 6 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | Unassigned - MG disposition | No ticket assigns EV-042 | Manual Finance correction bypass proof not executed |
| `PAYSTACK-EV-055` | 6 | `PHASE8_RECONCILIATION_PROOF` | `NOT_EXECUTED` | Unassigned - MG disposition | No ticket assigns EV-055 | Reconciliation scan completeness not executed |
| `PAYSTACK-EV-052` | 6 | `PHASE8_ADAPTER_CONTRACT` | `PASS-SCOPED` | Unassigned - MG disposition | MG 2026-11-30 hosted controlled direct TEST charge vocabulary proof accepted | TEST payment adapter portion only; refund and dispute cases excluded |
| `PAYSTACK-EV-015` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-022` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-031` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (EV-030/031 RELEASE_ONLY) | South Africa deadline confirmation not executed |
| `PAYSTACK-EV-036` | 7 | `PHASE8_SECURITY_PROOF` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Hosted Checkout card-data boundary not accepted |
| `PAYSTACK-EV-036` | 7 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release security confirmation not executed |
| `PAYSTACK-EV-038` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-039` | 7 | `RELEASE_OPERATIONS_FINANCE` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-045` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-047` | 7 | `RELEASE_SUPPORT_RUNBOOK` | `NOT_EXECUTED` | Unassigned - MG disposition | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-034` | X | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | Unassigned - MG disposition | WELL-190/191 residual | Provider customer/email non-authority not accepted |
| `PAYSTACK-EV-035` | X | `PHASE8_PRIVACY_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Metadata minimisation not accepted |
| `PAYSTACK-EV-035` | X | `RELEASE_CONFIGURATION_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-040` | X | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190/191 comments 2026-11-29 historical receipt; EV-040 retained by WELL-22 | Returned reusable authorisation inspected; containment not accepted as stage PASS |
| `PAYSTACK-EV-040` | X | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Adapter containment proof not accepted |
| `PAYSTACK-EV-016` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |
| `PAYSTACK-EV-017` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |

## 4. Open residuals without an assigned owner

Each entry is a residual for Master Gate disposition. No ticket is created by this file.

- Release-only and release-confirmation stages with no owning ticket: `EV-015` (`RELEASE_CONTROLLED_LIVE`), `EV-022` (`RELEASE_CONTROLLED_LIVE`), `EV-038` (`RELEASE_CONTROLLED_LIVE`), `EV-039` (`RELEASE_OPERATIONS_FINANCE`), `EV-045` (`RELEASE_ONLY`), `EV-047` (`RELEASE_SUPPORT_RUNBOOK`), `EV-053` (`RELEASE_OPERATIONS_FINANCE`), and `EV-028` / `EV-029` (`RELEASE_CONTROLLED_LIVE_IF_REQUIRED`).
- Internal Phase 8 stages with no open owning ticket: `EV-021` (signed Paystack TEST delivery), `EV-034`, `EV-042`, `EV-043`, `EV-044`, `EV-055`. `EV-008`, `EV-014`, `EV-006`, `EV-005` and `EV-004` (NewYou proof after observed scopes) are recorded only against WELL-191 (Done, bounded), which records them as not promoted.
- Provider and reconciliation stages that the reviewed comments leave open: `EV-011` (full lifecycle and failed chronology), `EV-024` / `EV-025` / `EV-026` (`PHASE8_*` stages pending MG disposition after the WELL-194 close), and `EV-020` (per-channel matrix).
- Owner-retained programme items: EV-050 stage B and EV-018 / EV-019 / EV-020 / EV-035 / EV-036 / EV-040 remain with WELL-22.

## 5. Dispositions flagged for Master Gate confirmation

These dispositions are recorded on the strength of the cited comment. Confirmation is requested before any gate relies on them.

1. **PASS-SCOPED vocabulary.** Whether the working marker is accepted, and whether it should be promoted to the contract, is a Master Gate decision. The compact contract v1.0.0 is not edited here.
2. **EV-001A.** The 2026-11-23 Master Gate adjudication says "remains separately INCONCLUSIVE and quarantined". An author-reported "limited PASS" for a distinct synthetic intent is cited but not accepted. Disposition is `INCONCLUSIVE`.
3. **EV-050 stage A.** Recorded as `PASS-SCOPED` on the 2026-11-22 independent reproduction. The wording is "limited temporary-harness PASS", so the scope is kept.
4. **EV-051 stage A.** Recorded as `NOT_EXECUTED`. The 2026-12-03 Master Gate says the runner withholding does not certify stage A. Candidate `3ac06b18` is awaiting disposition. Stage B is `PASS-SCOPED` on the 2026-12-05 retained acceptance.
5. **EV-024 / EV-026 stage A.** Recorded as `PASS-SCOPED` on the 2026-12-03 19:03 residual PASS. The Master Gate statement is read as covering these two cases. Their `PHASE8_NEWYOU_PROOF` stages remain `NOT_EXECUTED` because the 2026-12-05 retention names EV-027, EV-048, EV-053 and EV-051B only.
6. **EV-027 provider stage.** The 2026-12-03 supplemental Master Gate disposition supersedes the 18:42 `INCONCLUSIVE`. Confirmation of the supersession is requested.
7. **EV-003 `PHASE8_NEWYOU_PROOF`.** The 2026-11-30 statement is "supported", not an explicit PASS. It is recorded as `PASS-SCOPED` with the natural callback-first limit preserved.
8. **EV-007 both stages.** The 2026-11-29 acceptance wording is recorded. The ticket attribution in the table is taken from the comment context and should be verified.
9. **EV-052 `PHASE8_ADAPTER_CONTRACT`.** Accepted for the TEST payment adapter portion only. Refund and dispute cases remain separate.
10. **EV-053 `PHASE8_FINANCE_CONTRACT`.** Accepted as a controlled Phase 8 contract only. `RELEASE_OPERATIONS_FINANCE` is not accepted.
11. **EV-011.** Recorded as `INCONCLUSIVE` at the provider stage. The 2026-12-05 Master Gate keeps it open, so it is not counted as a closed residual.
12. **Shared proof identifier `3ac06b18`.** The EV-051 Stage A candidate proof is identified by comment `3ac06b18`, and the 2026-12-03 19:03 Master Gate residual acceptance cites "harness `3ac06b18`" when it accepts EV-024 `PRE_JIT_PROVIDER_SANDBOX`. The 18:42 Master Gate disposition says the runner withholding does not certify Stage A. Master Gate is asked to confirm which proof the EV-024 acceptance binds, and to confirm that EV-051 Stage A stays `NOT_EXECUTED` until a Stage A disposition is recorded.
