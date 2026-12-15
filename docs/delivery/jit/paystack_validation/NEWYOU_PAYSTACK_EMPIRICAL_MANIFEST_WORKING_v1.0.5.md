# NewYou Paystack Empirical Manifest — Working v1.0.5

- **Status:** WORKING / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-196)
- **Repository baseline:** `791b241fdcf8b9bbfd414c1410acbf5e12e5e455` (`origin/main` when reconciled)
- **Previous disposition table:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.4.md` (preserved).
- **Original routing:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md` (preserved unchanged; its `0 / 59` and `0 / 85` statements describe v1.0.2 only)
- **Semantic contract:** `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` (unchanged)
- **Case definitions:** `deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` (59 `### PAYSTACK-EV-` headings, parity checked)
- **Routing:** Wave and Execution Stage are carried unchanged from v1.0.2 §4 and shown in the table below. Gate Effect is not repeated here; it remains as recorded in v1.0.2 §4.
- **Checker:** `tools/check_paystack_empirical_ledger.py` derives every count in this file from the stage table in §3.

## 0. Summary (derived)

| Measure | v1.0.5 value |
|---|---:|
| Cases with any executed stage | 26 / 59 |
| Fully satisfied cases | 12 / 59 |
| Executed stage slots | 31 / 85 |
| Stage dispositions: `PASS` | 23 |
| Stage dispositions: `FAIL` | 0 |
| Stage dispositions: `INCONCLUSIVE` | 8 |
| Stage dispositions: `GOVERNED_NA` | 4 |
| Stage dispositions: `NOT_EXECUTED` | 50 |

Scope annotations preserve partial evidence. Only the canonical disposition in each row affects its stage gate.

**Closure state:** `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`. No stage in this file supports a higher closure state.

## 1. Reconciliation rules

1. A stage disposition is taken from the most recent Master Gate (MG) disposition that names that exact case and stage. Later MG supersession replaces earlier dispositions; earlier runs remain historical evidence and are cited in the evidence index.
2. Author-reported results without an MG stage disposition stay `NOT_EXECUTED`. They are cited in the evidence column and listed in §5 for confirmation. They are not promoted.
3. Record the scope alongside the disposition. A named stage can pass within its declared contract. A limited observation that leaves part of that stage contract unproved does not satisfy it.
4. `INCONCLUSIVE` records an attempted stage whose evidence cannot establish PASS or FAIL. Upstream provider faults that occur before the fault point are not `FAIL`.
5. RUN-38 permits `GOVERNED_NA` only for unsupported positive dispute sandbox stages EV-013/032/046/049 and the dispute arm of EV-033. The EV-033 refund resend remains outstanding. No exemption extends to controlled proof or release.
6. Release-only stages are not evidence for internal Phase 8 proof, and the reverse holds.
7. Ownership follows live Plane and the accepted scope. Programme accountability does not imply a dedicated executable assignment.

## 2. Two-stage rule (EV-050 / EV-051)

- Stage A (`PRE_JIT_HARNESS_SANITY`) proves only that the temporary harness emits one mutation request under induced loss.
- Stage B (`PHASE8_ACTUAL_HTTP_STACK`) proves the selected Elixir HTTP client, middleware and proxy stack. A stage A PASS never satisfies stage B.
- EV-050 stage B remains `NOT_EXECUTED` (WELL-22 programme). EV-051 stage B passes for the selected refund stack with the recorded TEST and egress-closed limits.

## 3. Case × stage table

One row per stage slot. Columns: case, wave, execution stage, current disposition, owner, evidence receipt, and scope limit.

| Case | Wave | Execution stage | Disposition | Owner | Evidence reference | Scope limit |
|---|---|---|---|---|---|---|
| `PAYSTACK-EV-001` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-595716cc-f619-45c7-b9ba-6f3fa98baaf8) | Initialize upstream HTTP 400 before fault point; a Verify miss or abandoned status is not terminal nonpayability |
| `PAYSTACK-EV-001A` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f) | Distinct TEST run, one Initialize and two bound Verify reads. Original run remains quarantined and inconclusive. |
| `PAYSTACK-EV-001B` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-27 NO-GO exact-run readiness; MG 2026-11-28 | No accepted run; Popup V2 path not proven no-extra-POST |
| `PAYSTACK-EV-001C` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Retry-while-payable not executed |
| `PAYSTACK-EV-002` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Duplicate Initialize not executed |
| `PAYSTACK-EV-009` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Session expiry disabled; no run |
| `PAYSTACK-EV-009A` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Abandoned/expiry not executed |
| `PAYSTACK-EV-009B` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Session-timeout configuration not authorised; no run |
| `PAYSTACK-EV-041` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-176 (Blocked) | MG 2026-11-23 (provider-specific contracts unexecuted) | Reference compatibility not executed |
| `PAYSTACK-EV-050` | 1 | `PRE_JIT_HARNESS_SANITY` | `PASS` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f) | Temporary loopback harness emits one Initialize POST under induced loss; not the selected Elixir stack |
| `PAYSTACK-EV-050` | 1 | `PHASE8_ACTUAL_HTTP_STACK` | `NOT_EXECUTED` | WELL-22 (programme) | MG 2026-11-22 / 2026-11-23: Stage B not executed | Selected Elixir HTTP client/middleware/proxy Initialize proof not executed |
| `PAYSTACK-EV-003` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-cf1afb87-12a0-44c1-8445-7f034afc4522) | Natural callback-first wire ordering not observed; not FAIL |
| `PAYSTACK-EV-003` | 2 | `PHASE8_NEWYOU_PROOF` | `INCONCLUSIVE` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) | Application ordering accepted within E1b. No explicit acceptance of the complete EV stage. |
| `PAYSTACK-EV-004` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | [Bounded review](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) | Genuine Dashboard resend observed twice; stage not promoted |
| `PAYSTACK-EV-004` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-30 observed scope retained | One receipt/payment/right observed; no stage promotion |
| `PAYSTACK-EV-005` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 no provider-stage promotion | Genuine 503 and automatic retry observed; outage and window evidence not a stage PASS |
| `PAYSTACK-EV-005` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | [Bounded review](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) | Acknowledgement boundary observed; NewYou stage not promoted |
| `PAYSTACK-EV-006` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 controlled negatives and replay observed | Captured signed fixture completion not accepted |
| `PAYSTACK-EV-021` | 2 | `PHASE8_ACTUAL_HTTP_STACK` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-194 comment 2026-12-06 (signed delivery open) | Paystack-captured TEST body and signature not yet accepted |
| `PAYSTACK-EV-037` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) | Supporting evidence; not an independent blocker |
| `PAYSTACK-EV-007` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-9a602223-8191-41e7-9710-f54c4c003f72) | Known-reference TEST success with receiver offline and one Verify exchange. |
| `PAYSTACK-EV-007` | 2 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-9a602223-8191-41e7-9710-f54c4c003f72) | Fresh BEAM selector and worker recovered exactly one payment and right. Unattended cadence is outside the accepted stage proof. |
| `PAYSTACK-EV-014` | 2 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 crash-cut and two-restart matrix remains | Genuine pre-application recovery observed only |
| `PAYSTACK-EV-008` | 3 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 mismatch proof pending | Amount/currency/reference mismatch matrix not accepted |
| `PAYSTACK-EV-018` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-22 (programme) | [Field observation](https://app.plane.so/symphony-development/browse/WELL-191#comment-43a52cd7-258a-46c8-9ddf-883a09e35c03), [independent acceptance](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) | The specific authenticated event contained positive JSON integers `amount` and `requested_amount`, both 39900. Broader partial-debit behaviour, provider guarantees and account configuration remain unproved. |
| `PAYSTACK-EV-018` | 3 | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Amount integrity adapter proof not accepted |
| `PAYSTACK-EV-019` | 3 | `PHASE8_CONFIGURATION_PROOF` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Customer fee pass-through guard not accepted |
| `PAYSTACK-EV-019` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-020` | 3 | `PRE_JIT_PROVIDER_SANDBOX_PER_CHANNEL` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190 comment 2026-11-29 (card path positive; full per-channel matrix open) | Card channel observed; per-channel matrix not accepted |
| `PAYSTACK-EV-020` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release channel allowlist not confirmed |
| `PAYSTACK-EV-024` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Two genuine distinct TEST collections bound to one synthetic intent; no authoritative excess claim |
| `PAYSTACK-EV-024` | 3 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | MG 2026-12-05 13:47 did not enumerate EV-024 stage; E2b-01 author-reported internal | Pending MG stage disposition |
| `PAYSTACK-EV-010` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PHASE8_RECONCILIATION_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | WELL-194 E2b-06 author-reported internal verification; no MG stage disposition | Pending MG stage disposition |
| `PAYSTACK-EV-051` | 4 | `PRE_JIT_HARNESS_SANITY` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Receiver committed the request, cut TCP before headers, and fresh-process List/Fetch recovered it. One POST and two GETs. |
| `PAYSTACK-EV-051` | 4 | `PHASE8_ACTUAL_HTTP_STACK` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) | Counted Req/Finch loss and durable same-reference recovery on the selected refund stack. No genuine provider fault or release claim. |
| `PAYSTACK-EV-011` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-22 (programme) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Full pending and processed observed; failed chronology and signed event evidence absent |
| `PAYSTACK-EV-026` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Both uploads overlapped. Exact discovery found one pending object. Provider serialization and signed chronology remain unproved. |
| `PAYSTACK-EV-026` | 4 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-194 (Done) | No MG stage disposition located | Concurrent duplicate partial-refund NewYou proof pending |
| `PAYSTACK-EV-027` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-9eff452f-08b4-4afb-b7bf-6e28b34f48ff) | Two exact refunds at original principal; no remaining-capacity field inferred |
| `PAYSTACK-EV-027` | 4 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) | Exact components reserve and settle independently. Counted loopback proof includes rejection above the original principal. |
| `PAYSTACK-EV-028` | 4 | `PRE_JIT_PROVIDER_SANDBOX_IF_REPRODUCIBLE` | `INCONCLUSIVE` | WELL-22 (programme) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Timeout unknown, not failed; empty Lists cannot establish rejection |
| `PAYSTACK-EV-028` | 4 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | WELL-22 (programme) | Release stage untouched | Conditional controlled-live evidence |
| `PAYSTACK-EV-048` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Partial reversed observed; reversed does not invalidate the purchase |
| `PAYSTACK-EV-048` | 4 | `PHASE8_ADAPTER_CONTRACT` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) | Reversed maps to unknown and quarantines; no entitlement change |
| `PAYSTACK-EV-029` | 4 | `PRE_JIT_PROVIDER_SANDBOX_IF_AVAILABLE` | `INCONCLUSIVE` | WELL-22 (programme) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Needs-attention observed; operator workflow not independently verified |
| `PAYSTACK-EV-029` | 4 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | WELL-22 (programme) | Release stage untouched | Conditional controlled-live evidence |
| `PAYSTACK-EV-053` | 4 | `PHASE8_FINANCE_CONTRACT` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) | Controlled refusal preserves owed amount, Finance visibility and the original right through bounded restart and exhaustion. Release remains open. |
| `PAYSTACK-EV-053` | 4 | `RELEASE_OPERATIONS_FINANCE` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-257 covers prolonged refund recovery only | Release Operations/Finance not owned by any ticket |
| `PAYSTACK-EV-013` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `GOVERNED_NA` | WELL-259 | RUN-38 [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) | Positive dispute simulation unavailable in TEST. No provider observation. |
| `PAYSTACK-EV-013` | 5 | `RELEASE_CONTROLLED_LIVE_IF_REQUIRED` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (controlled LIVE if required) | Conditional controlled-live evidence |
| `PAYSTACK-EV-030` | 5 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (EV-030/031 RELEASE_ONLY) | Dispute detection backstop not executed |
| `PAYSTACK-EV-032` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `GOVERNED_NA` | WELL-259 | RUN-38 [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) | Positive dispute simulation unavailable in TEST. No provider observation. |
| `PAYSTACK-EV-032` | 5 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | Duplicate receipts, contradictory read, fresh recovery and stale create/remind/resolve converge on source-specific suspension, restoration or end. Requalification creates no independent right. |
| `PAYSTACK-EV-033` | 5 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-259 | RUN-38 [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) | Dispute arm GOVERNED_NA only. Refund-finality resend remains NOT_EXECUTED. |
| `PAYSTACK-EV-033` | 5 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | EV-012 plus Commerce-qualified same-integration success replay after dispute loss preserves original payment, consequence and right (WELL-262 receipt 27b7aae5-63b1-480d-9b4c-2b1723c6ec62). No genuine resend credit. |
| `PAYSTACK-EV-012` | 5 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | Alternate signed success after processed refund leaves payment, consequence, refund and ended right unchanged. No new POST. |
| `PAYSTACK-EV-046` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `GOVERNED_NA` | WELL-259 | RUN-38 [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) | Positive dispute simulation unavailable in TEST. No provider observation. |
| `PAYSTACK-EV-046` | 5 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | Both refund/dispute orderings and independent contention preserve one settled source through processed refund and restoration. No provider collision observed. |
| `PAYSTACK-EV-049` | 5 | `PRE_JIT_PROVIDER_SANDBOX_IF_SUPPORTED` | `GOVERNED_NA` | WELL-259 | RUN-38 [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) | Positive dispute simulation unavailable in TEST. No provider observation. |
| `PAYSTACK-EV-049` | 5 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | A pending partial amount equal to a standalone price identifies no component. Sibling and unrelated rights survive. A resolved partial receipt cannot qualify whole-payment finality. |
| `PAYSTACK-EV-049` | 5 | `RELEASE_CONFIRMATION_IF_REQUIRED` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (release confirmation if required) | Conditional release confirmation |
| `PAYSTACK-EV-054` | 5 | `PHASE8_PRIVACY_AUDIT_CONTRACT` | `NOT_EXECUTED` | WELL-259 | [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) | Partial acceptance only for inbound minimisation, scoped Privacy/Audit and disabled outbound submission. No whole-stage or evidence-builder credit. |
| `PAYSTACK-EV-043` | 6 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-196 | [Outage and backlog disposition](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8) | In-flight checkout recovered after 503 on the original reference with one payment and right |
| `PAYSTACK-EV-044` | 6 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-196 | [Outage and backlog disposition](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8) | Controlled 429, shared cooldown, restart and five-reference drain with deterministic backoff |
| `PAYSTACK-EV-042` | 6 | `PHASE8_NEWYOU_PROOF` | `NOT_EXECUTED` | WELL-199 / WELL-22 | S3 and programme operational proof | Manual Finance correction bypass proof not executed |
| `PAYSTACK-EV-055` | 6 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-196 | [Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) | Approved internal payment, refund and dispute scan only. See evidence index §13 and [WELL-196 proof and measurements](../../../development/well-196-residual-proof.md) |
| `PAYSTACK-EV-052` | 6 | `PHASE8_ADAPTER_CONTRACT` | `INCONCLUSIVE` | WELL-22 (programme) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) | Corrected direct TEST charge vocabulary accepted. Refund, dispute and remaining schema arms are open. |
| `PAYSTACK-EV-015` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-022` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-031` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (EV-030/031 RELEASE_ONLY) | South Africa deadline confirmation not executed |
| `PAYSTACK-EV-036` | 7 | `PHASE8_SECURITY_PROOF` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Hosted Checkout card-data boundary not accepted |
| `PAYSTACK-EV-036` | 7 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release security confirmation not executed |
| `PAYSTACK-EV-038` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-039` | 7 | `RELEASE_OPERATIONS_FINANCE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-045` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-047` | 7 | `RELEASE_SUPPORT_RUNBOOK` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-034` | X | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190/191 residual | Provider customer/email non-authority not accepted |
| `PAYSTACK-EV-035` | X | `PHASE8_PRIVACY_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Metadata minimisation not accepted |
| `PAYSTACK-EV-035` | X | `RELEASE_CONFIGURATION_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-040` | X | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-190/191 comments 2026-11-29 historical receipt; EV-040 retained by WELL-22 | Returned reusable authorisation inspected; containment not accepted as stage PASS |
| `PAYSTACK-EV-040` | X | `PHASE8_ADAPTER_CONTRACT` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Adapter containment proof not accepted |
| `PAYSTACK-EV-016` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |
| `PAYSTACK-EV-017` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |

## 4. Outstanding obligations

WELL-22 retains programme accountability. Its direct residuals include EV-050 Stage B and EV-018/019/020/035/036/040. WELL-196 owns EV-043/044/055 under E1c. WELL-199 and WELL-22 retain EV-042 and applicable operational proof under S3. These assignments identify accountable scope and do not confer execution permission.

WELL-176 retains provider-mechanics scope. WELL-190 intentionally retains E1a-07/09. WELL-191 remains Done for bounded ingress. WELL-194 retains the E2b proof and provenance for EV-024/025/026, with no promotion of their later stages. Master Gate still needs to assign executable follow-on scope for outstanding residuals where no existing ticket covers the exact stage. The programme also retains the internal EV-021/034 residuals and release proof for payments, settlement, operations and affected paths. WELL-260 covers only its dispute release scope. WELL-257 covers prolonged refund recovery; EV-053 release closure requires the full Finance operations proof.

## 5. Evidence limits and supersession

- EV-001A passes on the separate TEST run certified in [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f). The original run and EV-001 overall remain inconclusive.
- EV-051 Stage A is supported by [receiver-cut proof](https://app.plane.so/symphony-development/browse/WELL-194#comment-3ac06b18-1617-4163-a1fb-de2167627798) and [independent acceptance](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda). The earlier withholding-only rejection remains in run history. [Residual provider proof](https://app.plane.so/symphony-development/browse/WELL-194#comment-1da3125b-61de-495f-9613-012bd9b362b9) supports EV-024/026 separately.
- The EV-027 provider PASS supersedes the initial incomplete sequential result. The original record remains in the evidence index.
- The [WELL-254 readiness disposition](https://app.plane.so/symphony-development/browse/WELL-254#comment-459394bb-77b8-42d7-b705-25fff556ba1b) accepts R100 and CAM-001/002 as reported documentary observations. EV-001B remains unqualified. CAM proves neither full EV-041 nor expiry or replacement safety.
- EV-052 preserves the earlier failure and the accepted correction to the direct TEST payment arm. The full adapter stage is inconclusive.
- The bounded evidence accepted for WELL-191 remains tied to FP-002 v0.3.0. Current FP-002 v0.4.0 adds S3 obligations without invalidating those historical receipts.
- [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) at `5dc0078d965e2170cfc2a076e0d3d28d2889330e` supersedes earlier open descriptions in the v1.0.3 index and gap register for the five controlled NewYou stages above. No genuine dispute lifecycle or provider resend was observed. EV-054 remains partial.

## WELL-196 adjudication, 15 December 2026

[Master Gate](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f) accepted the controlled three-feed architecture case with scoped genuine compatibility evidence. [Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) replaces the [Historical INCONCLUSIVE](https://app.plane.so/symphony-development/browse/WELL-176#comment-cc52dc56-7bfd-40ce-9e29-35f5c71356f0) stage decision only. Evidence index §13 preserves the observations and limits. DEC-292, Roadmap §3.2, WELL-260 and applicable provider gates remain in force.
