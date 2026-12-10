# NewYou Paystack Evidence Index — Working v1.0.3

- **Status:** WORKING / NON-AUTHORITATIVE / EVIDENCE INDEX (WELL-254)
- **Repository baseline:** `5f8968fe2882b4586c1f59a489646c0ed6f1dc96`
- **Predecessor:** `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.2.md` (preserved unchanged)
- **Stage dispositions:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.3.md` is the authority for stage dispositions in this pack. This index does not set them.
- **Supersession:** the v1.0.2 statement "EMPIRICALLY VERIFIED: None yet" is superseded by the scoped observations in §7. No whole-stage PASS exists at this version.

Sanitised aliases (`RUN-nn`) identify each observation. Plane comments are cited by date, and by the first eight characters of the comment identifier where one was recorded. Private custody payloads, provider identifiers and credentials are not reproduced.

## 1. Current NewYou authority

Corrected against `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` at `5f8968fe`. Every path below was confirmed to exist on disk.

| Role | Current document | Replaces (v1.0.2 pointer) |
|---|---|---|
| Routing | `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` | `CURRENT_AUTHORITY_MANIFEST_v1.0.0.json` (historical provenance only; frozen) |
| North Star / MVP | `docs/governance/product/PROJECT_NORTH_STAR_AND_MVP_v1.4.0.md` | `v1.3.0` |
| Platform Product Law | `docs/governance/product/00_PLATFORM_v1.22.0.md` | `00_PLATFORM_v1.6.0.md` |
| Product Decisions | `docs/governance/product/01_DECISIONS_v1.22.0.md` | `01_DECISIONS_v1.6.0.md` |
| Architecture | `docs/governance/architecture/03_ARCHITECTURE_v1.1.1.md` | none (already current) |
| Domain | `docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md` | none (already current) |
| Roadmap | `docs/governance/roadmap/05_ROADMAP_v1.2.5.md` | `05_ROADMAP_v1.2.0.md` |
| Engineering standards | `docs/governance/supporting/ENGINEERING_STANDARDS_v1.1.0.md` | `ENGINEERING_STANDARDS_v1.0.1.md` |
| Delivery governance | `docs/governance/supporting/DELIVERY_GOVERNANCE_STANDARD_v1.6.0.md` | not cited in v1.0.2 |
| Platform operating model | `docs/governance/supporting/PLATFORM_OPERATING_MODEL_v1.4.0.md` | `PLATFORM_OPERATING_MODEL_v1.0.1.md` |
| Frontend experience | `docs/governance/supporting/FRONTEND_EXPERIENCE_SYSTEM_v1.0.1.md` | `FRONTEND_EXPERIENCE_SYSTEM_v1.0.1.md` (current) |
| Open work | Plane project WELL is the live execution ledger | `02_OPEN_WORK_v1.2.59.md` (not in the current router; frozen legacy evidence) |

Provenance: v1.0.2 cited `00_PLATFORM_v1.6.0`, `01_DECISIONS_v1.6.0`, `02_OPEN_WORK_v1.2.59`, `05_ROADMAP_v1.2.0` and `CURRENT_AUTHORITY_MANIFEST_v1.0.0`. Those files remain in history and are not current authority.

## 2. Paystack primary and first-party evidence (carried forward from v1.0.2)

All accessed 2026-10-08 unless noted. These are documentary sources. They establish what Paystack documents. They do not establish what NewYou observed.

| ID | Source | Supports |
|---|---|---|
| PS-001 | https://paystack.com/docs/api/transaction/ | Initialize/Verify, unique reference, amount/currency/status, channels, reusable authorization endpoints |
| PS-002 | https://paystack.com/docs/api/errors/transaction/ | duplicate reference, reference-not-found, payment-session timeout errors |
| PS-003 | https://paystack.com/docs/payments/verify-payments/ | server-side verification and payment status guidance |
| PS-004 | https://paystack.com/docs/payments/webhooks/ | HMAC-SHA512, 200 acknowledgement, live/test retry schedules, callback weakness |
| PS-005 | https://paystack.com/docs/api/webhook-events/ | event history, full payload/server response, cursor pagination, resend behavior |
| PS-006 | https://paystack.com/docs/api/refund/ | Create/List/Fetch/Retry refund, full/partial refund, list pagination |
| PS-007 | https://paystack.com/docs/payments/refunds/ | refund lifecycle and provider transaction/refund relationship |
| PS-008 | https://paystack.com/docs/api/errors/refund/ | insufficient-balance refund failure and other refund errors |
| PS-009 | https://paystack.com/docs/api/dispute/ | dispute listing/status/linkage; evidence fields; upload URL; partial `refund_amount` |
| PS-010 | https://paystack.com/docs/payments/manage-disputes/ | dispute workflow, background detection, receipt/evidence upload, resolution |
| PS-011 | https://paystack.com/docs/api/pagination/ | offset/cursor pagination and best practices; disputes cursor support |
| PS-012 | https://paystack.com/docs/api/rate-limits/ | 429 handling, reset headers, reconciliation batching advice |
| PS-013 | https://paystack.com/docs/api/authentication/ | test/live and secret-key boundary |
| PS-014 | https://paystack.com/docs/payments/metadata/ | metadata/provider visibility |
| PS-015 | https://paystack.com/docs/payments/payment-channels/ | channel capabilities / hosted path |
| PS-016 | https://paystack.com/docs/payments/charge-card/ | raw card API PCI boundary |
| PS-017 | https://paystack.com/docs/payments/test-payments/ | test-mode payment/refund scenarios |
| PS-018 | https://paystack.com/docs/payments/subscriptions/ | provider-managed subscriptions; future recurring only |
| PS-019 | https://paystack.com/docs/payments/recurring-charges/ | reusable authorization behavior; future recurring only |
| PS-020 | https://paystack.com/docs/changelog/api/ | provider API evolution; Sep-2026 Webhook Events addition |
| PS-021 | https://paystack.com/docs/api/settlement/ | settlement lifecycle and paginated settlement/transaction reads |
| PS-022 | https://paystack.com/za/pricing | South-African fee context; fees are not NewYou order truth |
| PS-023 | Paystack first-party SA support on duplicate webhook delivery | operational duplicate-delivery evidence |
| PS-024 | Paystack first-party SA dispute/chargeback support | release-only account/market operating evidence |

## 3. Evidence classification (carried forward from v1.0.2, with status updated)

- **DOCUMENTED FACT** — explicitly stated by current first-party Paystack material.
- **REASONABLE INTERPRETATION** — conservative NewYou integration consequence derived from authority + provider contract; not a provider guarantee.
- **ASSUMPTION** — unproven premise; cannot become implementation fact.
- **UNKNOWN** — current docs/evidence do not establish the behavior.
- **EMPIRICALLY VERIFIED** — observed in a controlled experiment with captured evidence. v1.0.2 recorded "None yet". At v1.0.3 the observations in §7 are scoped, and each is limited to the stage and scope its disposition names in the manifest. None is a whole-stage PASS unless the manifest records `PASS`, and none does.

## 4. Five documentary-delta findings (carried forward verbatim from v1.0.2 §4)

| Finding | Nature | Disposition |
|---|---|---|
| Hidden HTTP/SDK/proxy retry can invalidate mutation ambiguity handling | NewYou threat model; not a Paystack documented guarantee | PAY-INV-024; EV-050/051 |
| Unknown future provider values must fail closed | NewYou forward-compatibility requirement; provider API demonstrably evolves | PAY-INV-025; EV-052 |
| Paystack can reject refund for insufficient balance | DOCUMENTED FACT | PAY-INV-026; EV-053 |
| Dispute evidence API accepts customer contact/service details and uploaded receipt/evidence | DOCUMENTED FACT | PAY-INV-027; EV-054 minimisation contract |
| Paystack reads are paginated/rate-limited and disputes support cursor pagination | DOCUMENTED FACT | PAY-INV-028; EV-055 |

## 5. Critical documentary unknowns that remain empirical (carried forward verbatim from v1.0.2 §5)

- read-after-write visibility boundary after ambiguous Initialize;
- exact safe replacement rule when old checkout may remain payable;
- duplicate/ambiguous Create Refund behavior;
- refund/dispute cross-correction behavior;
- controlled-live South-African account/channel/dispute/settlement behavior.

These remain open. Generic reading does not resolve them.

## 6. Empirical routing provenance

The v1.0.2 stage-result recording patch adds no new Paystack documentary claim. It separates:

- **Wave** — risk/dependency execution order;
- **Execution Stage** — where the case can truthfully execute;
- **Gate Effect** — what the result can block.

`NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.3.md` is the current operational routing and result projection. It records the current disposition of each execution stage and does not collapse multi-stage cases into one status. `docs/delivery/jit/paystack_validation/deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` remains the case-definition source. A provider-only harness result cannot satisfy a `PHASE8_*` or `RELEASE_*` stage.

## 7. Run-level register (scoped observations)

Coverage: this register cites the Plane comments that were reviewed for WELL-254 and the Master Gate dispositions in the manifest. The WELL-254 private custody manifest, which lives outside this repository (its location is withheld from the repository), and the `well-194-refund-campaign` and `well-194-residual` roots were **not** opened. Run identifiers, digests and byte-level records held there are not reproduced here, and their reconciliation is residual G-11 in the gap register.

Acceptance: "Accepted" below means Master Gate accepted the stated scope in a Plane comment. "Author-reported" means the run is recorded by its author and has no Master Gate stage disposition in the reviewed comments. An author-reported run is not credited to any stage.

| Run | UTC / date | Scope and environment | Outcome as recorded | Stages affected | Authority / reference |
|---|---|---|---|---|---|
| RUN-01 | Original attempt before the 2026-11-22 preflight; exact time not recorded here | WELL-176 original Initialize, TEST, one request | Upstream HTTP 400 before any fault point; no safe original request body retained. Attribution of the 400 to a string `amount` field is not certified. | EV-001, EV-001A | MG 2026-11-23 12:17 adjudication (`595716cc`); MG 2026-11-22 (`bbe86ad4`) |
| RUN-02 | 2026-11-22 08:30:14.800 | One authorised account GET, reading the timeout setting | HTTP 200, integer timeout 0 seconds (disabled). The earlier HTTP 403 remains its own failure record. No settings changed. | None (preflight) | Author comment (`0dccafaf`); MG (`bbe86ad4`) |
| RUN-03 | 2026-11-22 08:31:41.411 | EV-050 Stage A temporary loopback relay, induced reply loss, one Initialize POST | Loopback receiver counted one Initialize POST. Independently reproduced by MG. | EV-050 PRE_JIT_HARNESS_SANITY (`PASS-SCOPED`) | MG 2026-11-22 (`bbe86ad4`) |
| RUN-04 | 2026-11-22; exact time not recorded in the reviewed comment | Owner dashboard screenshot after Clear all | Global empty state "No transactions yet". The account and mode header is not visible in the cropped image, so mode continuity is owner attestation. No provider call. | None | Owner observation comment (`OWNER DASHBOARD OBSERVATION`) |
| RUN-05 | 2026-11-22 preflight, current main `4e458449` | Authorised preflight; no provider calls | Preflight stopped before provider calls. MG accepted the correct STOP as a preflight result. The agent's zero-call and zero-retry statement is a runner report that MG did not independently observe. Empirical execution remained blocked. | None | MG 2026-11-22 (`db85a8bd`) |
| RUN-06 | 2026-11-23 | EV-001A preserved-reference response-loss observation | Author-reported observation. MG left it quarantined and `INCONCLUSIVE`, and did not accept it as a stage PASS. | EV-001A (`INCONCLUSIVE`) | MG 2026-11-23 12:17 |
| RUN-07 | 2026-11-29 | Known-reference, no-webhook success scope | MG accepted the observed known-reference, no-webhook success scope. No unattended cron claim. | EV-007 (both stages, `PASS-SCOPED`) | MG 2026-11-29 |
| RUN-08 | 2026-11-29 | Genuine TEST redelivery: two Dashboard resends of the original successful signed event returned HTTP 200. Initial delivery 503 followed by automatic retry. | NewYou retained one receipt and one payment-to-Plan consequence. Outage and retry window evidence is not a stage PASS. | EV-004, EV-005 (`NOT_EXECUTED` at provider stage) | Author comment 2026-11-29 12:56; MG 2026-11-29 and 2026-11-30 |
| RUN-09 | 2026-11-30 | Browser-first and webhook-first arrival; natural callback-first wire ordering not observed | Natural provider ordering `INCONCLUSIVE`. NewYou ordering supported and accepted as scoped. | EV-003 (`INCONCLUSIVE` provider; `PASS-SCOPED` NewYou) | MG 2026-11-30 (`cf1afb87`, `76a9d807`) |
| RUN-10 | 2026-11-30 | Hosted controlled direct TEST charge, vocabulary checked | Accepted for the TEST payment adapter portion only. Refund and dispute cases excluded. | EV-052 PHASE8_ADAPTER_CONTRACT (`PASS-SCOPED`) | MG 2026-11-30 |
| RUN-11 | 2026-12-03 initial campaign (MG 18:42 disposition) | Hosted TEST campaign on four fixtures; private request reservations record 10 POST and 32 GET | Provider stages per manifest: EV-010, EV-025, EV-048 `PASS-SCOPED`; EV-011, EV-028, EV-029 `INCONCLUSIVE`. The timed-out fixture is recorded as unknown, not failed. | EV-010, EV-011, EV-025, EV-028, EV-029, EV-048 | MG 2026-12-03 18:42 |
| RUN-12 | From 2026-12-03 18:45:06Z | Supplemental read-only GETs: 8 GET, 0 POST | Read-only supporting evidence. The later MG supplemental disposition for EV-027 (`PASS-SCOPED`, superseding the 18:42 `INCONCLUSIVE`) is recorded in manifest §5 item 6. | Supporting RUN-11; EV-027 PRE_JIT_PROVIDER_SANDBOX (`PASS-SCOPED`) | MG 2026-12-03 18:51; MG supplemental disposition 2026-12-03 |
| RUN-13 | 2026-12-03 18:56 onward (MG 19:03 disposition) | Residual overlapping pair (EV-026): one identical body and reference overlap, no third POST. Two genuinely successful distinct TEST collections bound before egress to one private synthetic intent (EV-024). | EV-024 and EV-026 provider stages `PASS-SCOPED`. EV-026 concurrency and signed-event chronology remain open. The sequential 409 is not concurrency proof. | EV-024, EV-026 (`PRE_JIT_PROVIDER_SANDBOX`) | MG 2026-12-03 19:03 |
| RUN-14 | 2026-12-03 (proof comment `3ac06b18`) | EV-051 Stage A candidate: isolated network namespace; receiver counted one POST and two GETs | Author-reported. MG 2026-12-03 18:42 said the runner withholding does not certify Stage A. The identifier `3ac06b18` is also cited in the 19:03 EV-024 acceptance. See manifest §5 item 12. | EV-051 PRE_JIT_HARNESS_SANITY (`NOT_EXECUTED`, flagged) | Author comment (`3ac06b18`); MG 2026-12-03 18:42 |
| RUN-15 | 2026-12-05 11:08 UTC at commit `f2251493` | Genuine TEST refund ingress. One Dashboard resend produced one qualified processed webhook receipt for the retained excess refund. | One R399 settlement stayed linked to its original reconciliation receipt. One original Plan right stayed held and unconsumed. No new provider API or financial operation. MG accepted the local residual gate on operator-attested receipt `1b420449`, and recorded an unresolved E2b-10 coverage and behaviour gap in the actual DEV ingress path. | EV-027 and EV-053 (Phase 8 scoped acceptance retained by MG 13:47; this run's own mapping is not separately dispositioned) | Author comment 2026-12-05 11:14; MG 2026-12-05 12:20 and 13:47 |
| RUN-16 | 2026-12-05 | Refund-path response loss through the Req/Finch stack with counted transport | MG 13:47 retained the scoped acceptance. Refund path only. | EV-051 PHASE8_ACTUAL_HTTP_STACK (`PASS-SCOPED`, EV-051B) | MG 2026-12-05 13:47 |
| RUN-17 | 2026-12-05 | Controlled NewYou Phase 8 proof for sequential cumulative reservation | Recorded by the author in WELL-194 comments. MG 13:47 retained the scoped acceptance. It covers sequential cumulative reservation only. | EV-027 and EV-048 PHASE8 (`PASS-SCOPED`) | Author comments 2026-12-05; MG 2026-12-05 13:47 |
| RUN-18 | 2026-11-29 06:41 UTC comment, executed on merged main `c1c60baa` under standing owner authorisation | CAM-001: Verify visibility and unpaid status for two fresh fixtures (bounded-relay and native-headless purchases), one GET each. CAM-002: desktop headed Chrome first-document comparison after one Initialize, requesting the hosted document once over one connection. | Author-reported. CAM-001 recorded HTTP 200 on both Verify GETs, domain TEST, matching reference. CAM-002 recorded HTTP 200 about 27 seconds after Initialize. No Master Gate acceptance was located in the reviewed comments. | None mapped in the manifest. Not credited to any stage. | Author comment 2026-11-29 06:41 (`CAM-001 and CAM-002`); preceding owner authorisation comment 2026-11-29 06:34 |
| RUN-19 | Comment of 2026-11-28 12:44 UTC | R100 Initialize relay. | The 2026-11-28 12:44 UTC comment records that an earlier attempt is unresolved and excluded, that no exact relay clearance was found, and that Master Gate still requires an Initialize-only entry point and policy, TEST key-scope evidence, webhook and worker exclusion evidence, and an independent wire count. No R100 Initialize outcome is accepted in the reviewed comments. | None mapped in the manifest. Not credited to any stage. | Author comment 2026-11-28 12:44 |

RUN-19 remains an open evidence gap. The reviewed comments do not establish an accepted R100 Initialize outcome, so it cannot close any manifest stage.

### 7.1 Coverage notes on RUN-18 and RUN-19

- CAM-001 and CAM-002 are recorded only in the author's comment. The manifest does not assign them a stage, and no stage disposition is derived from them here.
- The R100 record consists of the 2026-11-28 STOP-style comment and the references it lists. The historical owner-assisted archive it names is not opened here.

## 8. Owner-attested statements

These statements are recorded as attestations. They do not establish independent observation.

- **Account Read correction (2026-11-22).** The owner reported correcting the restricted TEST key's Account Read permission. This is an attributable owner report, not API verification. The earlier HTTP 403 remains a valid failure record and is not overwritten.
- **Dashboard view (RUN-04).** The owner's cleared-filter view is contextual attestation. The mode header is not visible in the cropped image.
- Dashboard mode is controlled by the API key prefix. A dashboard view does not establish the API environment.

## 9. Scope limits carried with the evidence

- No Paystack provider request was made during this reconciliation. WELL-254 is documentary and ledger work only.
- The Hosted Redirect, timeout behaviour and natural callback-first ordering remain open at the provider stage.
- EV-011 lifecycle, EV-028 and EV-029 conditional stages remain open. Release stages are untouched.
- No support request was submitted in this reconciliation. No support material is part of this evidence set.
- No run in this index changes the closure state. The applicable closure state remains `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`.

## 10. DEC-314 Product status

Verified against `docs/governance/product/01_DECISIONS_v1.22.0.md` (section `## DEC-314 — Duplicate collections, make-whole and component attribution`, line 1419). DEC-314 appends one narrow semantic: it establishes one make-whole result for verified excess, preserves distinct intended purchases, and requires immutable accepted-order allocation for component attribution.

| Working clarification (v1.0.2) | v1.22.0 status | Remaining question |
|---|---|---|
| Duplicate or excess genuine collection → exactly one valid right; excess customer amount remains owed until made whole | Promoted by DEC-314: duplicate provider evidence alone does not establish multiple collections; one make-whole obligation equals the verified excess | None for this semantic |
| Partial final reversal or chargeback without deterministic component attribution → "record financial loss" but do not invent which component or right to revoke | DEC-314 fail-closes unknown component attribution. The phrase "record financial loss" does not appear in v1.22.0. | Master Gate to confirm whether the fail-closed clause is sufficient, or whether a loss-recording sentence belongs in Product governance. No amendment is made here. |

The v1.0.2 statement "not yet governed Product Law" is corrected for the first semantic only.

## 11. Documentary-only and unchanged records

- Compact contract `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` is unchanged.
- The deep v0.11.0 ledger is unchanged. Its 59 `PAYSTACK-EV-` headings are checked by `tools/check_paystack_empirical_ledger.py`.
- The evidence index v1.0.2, gap register v1.0.2 and manifest v1.0.2 are preserved as history.
