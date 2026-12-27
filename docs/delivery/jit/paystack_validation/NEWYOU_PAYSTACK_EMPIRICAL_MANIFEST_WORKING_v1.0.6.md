# NewYou Paystack Empirical Manifest — Working v1.0.6

- **Status:** WORKING / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-332)
- **Repository baseline:** `b9cafa5ab6dc8d6f713917967e36fc8164b264fa` (`origin/main` when reconciled)
- **Previous disposition table:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.5.md` (preserved).
- **Original routing:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md` (preserved unchanged; its `0 / 59` and `0 / 85` statements describe v1.0.2 only)
- **Semantic contract:** `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` (unchanged)
- **Case definitions:** `deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` (59 `### PAYSTACK-EV-` headings, parity checked)
- **Routing:** Wave and Execution Stage are carried unchanged from v1.0.2 §4 and shown in the table below. Gate Effect is not repeated here; it remains as recorded in v1.0.2 §4.
- **Checker:** `tools/check_paystack_empirical_ledger.py` derives every count in this file from the stage table in §3.

## 0. Summary (derived)

| Measure | v1.0.6 value |
|---|---:|
| Cases with any executed stage | 40 / 59 |
| Fully satisfied cases | 25 / 59 |
| Executed stage slots | 51 / 85 |
| Stage dispositions: `PASS` | 45 |
| Stage dispositions: `FAIL` | 0 |
| Stage dispositions: `INCONCLUSIVE` | 6 |
| Stage dispositions: `GOVERNED_NA` | 4 |
| Stage dispositions: `NOT_EXECUTED` | 30 |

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
- EV-050 Stage B passed for the direct Initialize stack ([Master Gate](https://app.plane.so/symphony-development/browse/WELL-22#comment-c951c714-73c0-4959-86da-f14c6f914b51)). EV-051 Stage B retains its separate controlled refund acceptance.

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
| `PAYSTACK-EV-041` | 1 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-176 (Blocked) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-22#comment-9c8fe24b-2a38-448b-be2b-0c336d2bd3ac) | Genuine TEST reference acceptance and original-reference recovery with scoped uniqueness, race and restart proof. No universal format guarantee. |
| `PAYSTACK-EV-050` | 1 | `PRE_JIT_HARNESS_SANITY` | `PASS` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f) | Temporary loopback harness emits one Initialize POST under induced loss; not the selected Elixir stack |
| `PAYSTACK-EV-050` | 1 | `PHASE8_ACTUAL_HTTP_STACK` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-22#comment-c951c714-73c0-4959-86da-f14c6f914b51) | Direct HTTPS Req/Finch HTTP/1 and campaign middleware. Controlled loss after one Initialize POST, durable original claim, no resend and original-reference recovery. No forwarding proxy claim. |
| `PAYSTACK-EV-003` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-176 (Blocked) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-cf1afb87-12a0-44c1-8445-7f034afc4522) | Natural callback-first wire ordering not observed; not FAIL |
| `PAYSTACK-EV-003` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Application ordering invariant across controlled reverse order, webhook-first and browser loss. Natural callback-first remains unobserved. |
| `PAYSTACK-EV-004` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | [Bounded review](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) | Genuine Dashboard resend observed twice; stage not promoted |
| `PAYSTACK-EV-004` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Duplicate deliveries leave one receipt, payment, consequence and right. Provider event-history gate remains separate. |
| `PAYSTACK-EV-005` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `NOT_EXECUTED` | WELL-191 (Done, bounded) | MG 2026-11-29 no provider-stage promotion | Genuine 503 and automatic retry observed; outage and window evidence not a stage PASS |
| `PAYSTACK-EV-005` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Durable acknowledgement boundary, interruption and restart recovery. Genuine 503 does not establish exact 500 behaviour. |
| `PAYSTACK-EV-006` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Forged or missing signature rejected and replay produces no duplicate effect. EV-021 remains separate. |
| `PAYSTACK-EV-021` | 2 | `PHASE8_ACTUAL_HTTP_STACK` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-194 comment 2026-12-06 (signed delivery open) | Paystack-captured TEST body and signature not yet accepted |
| `PAYSTACK-EV-037` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) | Supporting evidence; not an independent blocker |
| `PAYSTACK-EV-007` | 2 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-9a602223-8191-41e7-9710-f54c4c003f72) | Known-reference TEST success with receiver offline and one Verify exchange. |
| `PAYSTACK-EV-007` | 2 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-191#comment-9a602223-8191-41e7-9710-f54c4c003f72) | Fresh BEAM selector and worker recovered exactly one payment and right. Unattended cadence is outside the accepted stage proof. |
| `PAYSTACK-EV-014` | 2 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Recovery after interruption rediscovers original success and applies one payment and right. |
| `PAYSTACK-EV-008` | 3 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-191 (Done, bounded) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-191#comment-efa3a65e-c4de-4bcc-a90b-02de3558b266) | Controlled amount, currency and reference mismatch denial without payment or entitlement. |
| `PAYSTACK-EV-018` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-22 (programme) | [Amount and configuration](https://app.plane.so/symphony-development/browse/WELL-176#comment-cd35371b-dc11-4128-a38d-b0b927303466) | Selected ordinary TEST card checkout. Actual and requested amounts match. Owner confirms Partial Debit inactive. |
| `PAYSTACK-EV-018` | 3 | `PHASE8_ADAPTER_CONTRACT` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-190#comment-fb6a44f5-23b7-44ae-a2b4-98e71394ca4d) | Controlled ZAR card proof rejects mismatched amounts and equal amounts that disagree with the accepted price. No right granted. |
| `PAYSTACK-EV-019` | 3 | `PHASE8_CONFIGURATION_PROOF` | `PASS` | WELL-22 (programme) | [Selected account](https://app.plane.so/symphony-development/browse/WELL-176#comment-a2aab500-4890-4fa2-99fe-3b9597d4c878) | Owner-attested merchant-paid fees and no customer uplift, corroborated by the TEST transaction. Release confirmation separate. |
| `PAYSTACK-EV-019` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-020` | 3 | `PRE_JIT_PROVIDER_SANDBOX_PER_CHANNEL` | `PASS` | WELL-22 (programme) | [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-bc2c7875-8116-4bb6-8023-93e7fb42b4a8) | Card only. Distinct TEST checkout, Verify, signed delivery, replay, retry and settled excess-refund cases composed in index §14. No other channel or live claim. |
| `PAYSTACK-EV-020` | 3 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release channel allowlist not confirmed |
| `PAYSTACK-EV-024` | 3 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Two genuine distinct TEST collections bound to one synthetic intent; no authoritative excess claim |
| `PAYSTACK-EV-024` | 3 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-194 (Done) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-194#comment-59855692-f446-4e96-b623-485b6f8b8676) | One valid right for two qualified collections on one intent. Excess belongs to the payer and follows the governed remedy. |
| `PAYSTACK-EV-010` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Not transport fault; not NewYou proof |
| `PAYSTACK-EV-025` | 4 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-194 (Done) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-194#comment-59855692-f446-4e96-b623-485b6f8b8676) | Reconcile the original refund before any further mutation. Controlled loss and retained discovery evidence do not establish genuine loss timing. |
| `PAYSTACK-EV-051` | 4 | `PRE_JIT_HARNESS_SANITY` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Receiver committed the request, cut TCP before headers, and fresh-process List/Fetch recovered it. One POST and two GETs. |
| `PAYSTACK-EV-051` | 4 | `PHASE8_ACTUAL_HTTP_STACK` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) | Counted Req/Finch loss and durable same-reference recovery on the selected refund stack. No genuine provider fault or release claim. |
| `PAYSTACK-EV-011` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `INCONCLUSIVE` | WELL-22 (programme) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) | Full pending and processed observed; failed chronology and signed event evidence absent |
| `PAYSTACK-EV-026` | 4 | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-194 (Done) | [Independent disposition](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) | Both uploads overlapped. Exact discovery found one pending object. Provider serialization and signed chronology remain unproved. |
| `PAYSTACK-EV-026` | 4 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-285 (Done) / WELL-22 | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-285#comment-8e8638ac-fc54-4799-aeaf-aeb2a475ed2b) | Controlled independent contenders for one partial-refund intent, one durable claim and one observed POST. Sibling right preserved. |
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
| `PAYSTACK-EV-042` | 6 | `PHASE8_NEWYOU_PROOF` | `PASS` | WELL-199 / WELL-22 | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-199#comment-a1fedbe0-b47b-451e-b21b-22beaf718736) | Controlled independently authorized Finance correction through Commerce. Support remains read-only. |
| `PAYSTACK-EV-055` | 6 | `PHASE8_RECONCILIATION_PROOF` | `PASS` | WELL-196 | [Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) | Approved internal payment, refund and dispute scan only. See evidence index §13 and [WELL-196 proof and measurements](../../../development/well-196-residual-proof.md) |
| `PAYSTACK-EV-052` | 6 | `PHASE8_ADAPTER_CONTRACT` | `PASS` | WELL-285 (Done) / WELL-22 | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-285#comment-2d1b5b10-5ef5-4e40-bf9a-05a721205625) | Controlled unknown payment, dispute and refund List/Fetch vocabulary fails closed. No genuine provider schema completeness claim. |
| `PAYSTACK-EV-015` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-022` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-031` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-260 | WELL-260 scope (EV-030/031 RELEASE_ONLY) | South Africa deadline confirmation not executed |
| `PAYSTACK-EV-036` | 7 | `PHASE8_SECURITY_PROOF` | `PASS` | WELL-22 (programme) | [Hosted checkout](https://app.plane.so/symphony-development/browse/WELL-176#comment-63aba554-4b0b-401b-895e-e943897bdb59) | Genuine selected hosted checkout and correlated card-data sink checks, operator-reported. No release or PCI certification. |
| `PAYSTACK-EV-036` | 7 | `RELEASE_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release security confirmation not executed |
| `PAYSTACK-EV-038` | 7 | `RELEASE_CONTROLLED_LIVE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-039` | 7 | `RELEASE_OPERATIONS_FINANCE` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-045` | 7 | `RELEASE_ONLY` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-047` | 7 | `RELEASE_SUPPORT_RUNBOOK` | `NOT_EXECUTED` | WELL-22 (programme) | No accepted evidence located | Default unexecuted stage |
| `PAYSTACK-EV-034` | X | `PHASE8_ADAPTER_CONTRACT` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-22#comment-9c8fe24b-2a38-448b-be2b-0c336d2bd3ac) | Controlled customer/email changes and collisions cannot select the recipient or transfer a right. |
| `PAYSTACK-EV-035` | X | `PHASE8_PRIVACY_ADAPTER_CONTRACT` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-176#comment-44257425-a8e3-4e82-8834-93c3f000289f) | Sanitized owner inventory for one TEST transaction across Initialize, Verify, Dashboard and webhook. Raw originals not independently inspected. |
| `PAYSTACK-EV-035` | X | `RELEASE_CONFIGURATION_CONFIRMATION` | `NOT_EXECUTED` | WELL-22 (programme) | WELL-22 retained programme residual | Release configuration confirmation not executed |
| `PAYSTACK-EV-040` | X | `PRE_JIT_PROVIDER_SANDBOX` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-176#comment-75c2bc8d-b4e7-4f03-a608-0d9201609a8d) | Selected genuine Verify returned reusable authorization. Same-flow database, log and telemetry containment accepted by composition. Original process diagnostics unavailable. |
| `PAYSTACK-EV-040` | X | `PHASE8_ADAPTER_CONTRACT` | `PASS` | WELL-22 (programme) | [Master Gate](https://app.plane.so/symphony-development/browse/WELL-190#comment-fb6a44f5-23b7-44ae-a2b4-98e71394ca4d) | Controlled one-off card adapter excludes reusable authorization from retained payment evidence. |
| `PAYSTACK-EV-016` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |
| `PAYSTACK-EV-017` | FUTURE | `FUTURE_RECURRING` | `NOT_EXECUTED` | Out of FP-002 | Global OQ-004 recurring scope | Does not block the one-off path |

## 4. Outstanding obligations

[WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-bc2c7875-8116-4bb6-8023-93e7fb42b4a8) accepts E1a-07 for selected TEST and the 22 stage decisions recorded here. WELL-190 remains In Review because E1a-09 still requires the enabled original-reference obligations in EV-001/009. WELL-176 remains blocked. See the [gap register](NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.5.md) for Decision A exclusions and remaining work. No additional whole-stage exemption applies.

WELL-22 retains programme accountability for provider ordering, redelivery and retries (EV-003/004/005), refund chronology (EV-011/028), genuine refund-finality resend (EV-033), and the remaining EV-021/054 proof. WELL-257 covers prolonged refund recovery and WELL-260 covers dispute release obligations. EV-029 remains open for the affected paid path. No execution or release permission follows.

## 5. Evidence limits and supersession

- EV-001A passes on the separate TEST run certified in [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f). The original run and EV-001 overall remain inconclusive.
- EV-051 Stage A is supported by [receiver-cut proof](https://app.plane.so/symphony-development/browse/WELL-194#comment-3ac06b18-1617-4163-a1fb-de2167627798) and [independent acceptance](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda). The earlier withholding-only rejection remains in run history. [Residual provider proof](https://app.plane.so/symphony-development/browse/WELL-194#comment-1da3125b-61de-495f-9613-012bd9b362b9) supports EV-024/026 separately.
- The EV-027 provider PASS supersedes the initial incomplete sequential result. The original record remains in the evidence index.
- The [WELL-254 readiness disposition](https://app.plane.so/symphony-development/browse/WELL-254#comment-459394bb-77b8-42d7-b705-25fff556ba1b) accepts R100 and CAM-001/002 as reported documentary observations. EV-001B remains unqualified. CAM proves neither full EV-041 nor expiry or replacement safety.
- EV-052 retains the earlier failure and incomplete payment-only assessment as history. WELL-285 completed the controlled adapter scope. See index §14.
- The bounded WELL-191 receipts retain their original scope. FP-002 v0.5.0 governs exit, including the separately accepted bounded S3 proof.
- [Phase 8 Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-d49212f4-8813-417e-bbaa-c1c602d60169) at `5dc0078d965e2170cfc2a076e0d3d28d2889330e` supersedes earlier open descriptions in the v1.0.3 index and gap register for the five controlled NewYou stages above. No genuine dispute lifecycle or provider resend was observed. EV-054 remains partial.

## WELL-196 adjudication, 15 December 2026

[Master Gate](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f) accepted the controlled three-feed architecture case with scoped genuine compatibility evidence. [Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) replaces the [Historical INCONCLUSIVE](https://app.plane.so/symphony-development/browse/WELL-176#comment-cc52dc56-7bfd-40ce-9e29-35f5c71356f0) stage decision only. Evidence index §13 preserves the observations and limits. DEC-292, Roadmap §3.2, WELL-260 and applicable provider gates remain in force.
