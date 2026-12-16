# NewYou Paystack Evidence Index — Working v1.0.6

- **Status:** WORKING / NON-AUTHORITATIVE / EVIDENCE INDEX (WELL-339)
- **Repository baseline:** `67aef3e719beba5b72c5bf1b2ed735ab72297844`
- **Predecessor:** `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.5.md` (preserved unchanged)
- **Stage dispositions:** `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.7.md` is the authority for stage dispositions in this pack. This index does not set them.
- **Supersession:** the v1.0.2 statement "EMPIRICALLY VERIFIED: None yet" is superseded by the scoped observations in §7. The manifest identifies which stages the independent receipts satisfy.

Sanitised aliases (`RUN-nn`) identify each observation. Each row links to its Plane run or review receipt. Private custody payloads, provider identifiers and credentials are not reproduced.

## 1. Current NewYou authority

Checked against `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` at `b9cafa5a`. Every path below was confirmed to exist on disk.

| Role | Current document | Replaces (v1.0.2 pointer) |
|---|---|---|
| Routing | `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` | `CURRENT_AUTHORITY_MANIFEST_v1.0.0.json` (historical provenance only; frozen) |
| North Star / MVP | `docs/governance/product/PROJECT_NORTH_STAR_AND_MVP_v1.4.0.md` | `v1.3.0` |
| Platform Product Law | `docs/governance/product/00_PLATFORM_v1.22.0.md` | `00_PLATFORM_v1.6.0.md` |
| Product Decisions | `docs/governance/product/01_DECISIONS_v1.22.0.md` | `01_DECISIONS_v1.6.0.md` |
| Architecture | `docs/governance/architecture/03_ARCHITECTURE_v1.1.1.md` | none (already current) |
| Domain | `docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md` | none (already current) |
| Roadmap | `docs/governance/roadmap/05_ROADMAP_v1.3.0.md` | `05_ROADMAP_v1.2.0.md` |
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
- **EMPIRICALLY VERIFIED** — observed in a controlled experiment with captured evidence. v1.0.2 recorded "None yet". At v1.0.3 the observations in §7 are scoped, and each is limited to the stage and scope its disposition names in the manifest. None is a whole-stage PASS unless the manifest records `PASS`.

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

`NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.7.md` is the current operational routing and result projection. It records the current disposition of each execution stage and does not collapse multi-stage cases into one status. `docs/delivery/jit/paystack_validation/deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` remains the case-definition source. A provider-only harness result cannot satisfy a `PHASE8_*` or `RELEASE_*` stage.

## 7. Run-level register (scoped observations)

Coverage: this register cites the Plane comments that were reviewed for WELL-254 and the Master Gate dispositions in the manifest. The WELL-254 private custody manifest, which lives outside this repository (its location is withheld from the repository), and private run artifacts were **not** opened. Exact times, revisions, digests, ceilings, and counts absent from the cited records are unavailable for this backfill. Dates labeled as receipt times are not execution timestamps. The reported 278/278 hash and size matches concern custody. Independent acceptance is limited to the stated review scope.

Acceptance: "Accepted" below means Master Gate accepted the stated scope in a Plane comment. "Author-reported" means the run is recorded by its author and has no Master Gate stage disposition in the reviewed comments. An author-reported run is not credited to any stage.

| Run | UTC / date | Scope and environment | Outcome as recorded | Stages affected | Authority / reference |
|---|---|---|---|---|---|
| RUN-01 | Before 2026-11-22 preflight | Original TEST Initialize | One POST. HTTP 400 before the fault point. Original payload unavailable. Cause unestablished. | EV-001 and original EV-001A inconclusive | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-595716cc-f619-45c7-b9ba-6f3fa98baaf8), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-fdbda334-e24f-4843-a136-0604f23712d2) |
| RUN-02 | 2026-11-22 08:30:14.800Z | Authorized account read after permission correction | One GET, HTTP 200, integer timeout zero. No settings mutation during the read. | Preflight only | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-bbe86ad4-29c8-4f89-b16b-9fe2f798ed06), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-0dccafaf-cd6b-446a-ae1d-e6f7ef9b38b1) |
| RUN-03 | 2026-11-22 08:31:41.411Z reported. Independent rerun time unavailable | Temporary Initialize fault receiver, isolated offline | Independent rerun counted one forwarded POST, EOF before headers and one local Verify. No provider calls. | EV-050 Stage A PASS | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f) |
| RUN-04 | 2026-11-22 about 09:07Z | Owner dashboard observation | Empty filtered view. Cropped mode header leaves mode continuity owner-attested. Zero API calls. | Context only | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-3080bccc-5bc0-45c4-bbb7-56b116f6002e) |
| RUN-05 | 2026-11-22 06:51:32Z receipt | Authorized first preflight at c11ce1ac1213f7fa4f0749b15fe0c676a4d9e137 | Stopped at admission and reported zero calls. No mutation allowance carried forward. | Readiness stop | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-db85a8bd-a33c-45cd-a7a1-f08d0ca01033) |
| RUN-06 | 2026-11-23 12:17:08Z adjudication | Quarantined original reference | Original attempt remained unresolved. Keep distinct from RUN-20. | Original EV-001/001A INCONCLUSIVE | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-595716cc-f619-45c7-b9ba-6f3fa98baaf8) |
| RUN-07 | 2026-11-29, exact start unavailable | Known-reference independent recovery under supervised TEST scope | One Verify connection with receiver offline and no callback. Fresh BEAM selector/worker and replay retained one payment, one consequence and one right. | EV-007 sandbox and reconciliation PASS, bounded scope | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-9a602223-8191-41e7-9710-f54c4c003f72), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-11d247b2-ed41-452b-82cb-865b4ac7511d) |
| RUN-08 | 2026-11-29 12:56:19Z receipt | Genuine TEST Dashboard redelivery at 6119a8f7a54ac8690ed58b80c02906c55844ea37 | Two resends, HTTP 200 twice. One receipt/payment/consequence/right. Automatic retry and failed outage probe have their own records. | EV-004 observed scope | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-7b68743b-104d-4cf9-8abb-5add452a6840), [Record 2](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) |
| RUN-09 | 2026-11-29–30, exact campaign start unavailable | Genuine webhook-first/browser loss and controlled reverse application ordering | Application ordering accepted. Natural callback-first wire arrival unavailable. | EV-003 scopes remain distinct | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-cf1afb87-12a0-44c1-8445-7f034afc4522), [Record 2](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) |
| RUN-10 | 2026-11-30 06:23:43Z final receipt | Controlled direct TEST charge correction at 81bb6de0f69f4469f72754eb10dc313e6dccd295, network closed | Unknown direct charge routed through durable minimal classification and quarantine. Replay stable, Verify schedule unchanged, zero business effects. Corrected local proof and hosted run 46363203324. | EV-052 payment arm accepted, broader adapter stage open | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-c9dd21a1-e994-4ad8-8323-2dcb20e0bc0f), [Record 2](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) |
| RUN-11 | 2026-12-03 starting 17:56:51Z | Approved four-fixture TEST campaign at b877bddf93886e7b536ade4bf4da8826b3144105, receiver offline | 10/10 POST, 32/32 GET, four hosted successes. Runner withheld response; exact refund discovery. Sequential 409 produced no second object. Partial processed amount and reversed source observed. Arm C response timeout remained unknown. | EV-010/025/048 sandbox PASS. EV-011/027/028/029 incomplete at this run. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-37acf3b2-0726-4286-aaf8-773b4185de7b), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-30add1ed-c8c1-40a8-bf2f-5e60155dc071), [Record 3](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a) |
| RUN-12 | 2026-12-03 18:45:06–18:45:09Z | Authorized read-only supplement at b877bddf93886e7b536ade4bf4da8826b3144105, same isolated receiver configuration | 8/16 GET, two observed per arm against four per-arm maximum, zero POST. A full processed, B two exact amounts to principal, C no rows remained unknown, D needs-attention. | EV-027 sandbox PASS supersedes earlier INCONCLUSIVE. EV-011/028/029 remain open. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-c7f95db4-2597-498e-b4ee-62c0739b7177), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-c57fdc01-aa07-4146-8edf-a8efd206b958), [Record 3](https://app.plane.so/symphony-development/browse/WELL-176#comment-9eff452f-08b4-4afb-b7bf-6e28b34f48ff) |
| RUN-13 | 2026-12-03, Initialize at 18:53:27Z and 18:53:28Z | Approved residual TEST campaign at b877bddf93886e7b536ade4bf4da8826b3144105 | 4/4 POST, 7/12 GET, 2/2 hosted. Two distinct successful collections prebound to one synthetic intent. Both identical refund uploads preceded responses, overlapped about 393 ms, returned HTTP 200 and 403 in progress. Complete source and merchant checks found one exact pending refund. 71 direct requests aggregate including historical overrun. | EV-024/026 sandbox PASS within stated scope. Signed chronology and NewYou proof separate. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-3ac06b18-1617-4163-a1fb-de2167627798), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-1da3125b-61de-495f-9613-012bd9b362b9), [Record 3](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) |
| RUN-14 | 2026-12-03 18:55:51Z receipt | EV-051 offline loopback-only receiver at b877bddf93886e7b536ade4bf4da8826b3144105 | Receiver durably accepted and cut TCP before headers. Sender exited with no response bytes. Fresh process List/Fetch recovered exact identity. One local POST and two local GETs, no egress. Earlier runner-only withholding was rejected for this stage. | EV-051 Stage A PASS | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-3ac06b18-1617-4163-a1fb-de2167627798), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a), [Record 3](https://app.plane.so/symphony-development/browse/WELL-194#comment-ff610579-d18a-48b6-bd17-9c4a16ad2cda) |
| RUN-15 | 2026-12-05 11:08Z | Genuine TEST refund ingress at f2251493013471bfe11d93fb36470b58c7e266e9 | One Dashboard resend, one qualified processed receipt, retained settlement and original held right. Prior DEV wiring adjustment reviewed separately. | Genuine E2b evidence with scoped review limits | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-39adf33f-4017-464e-830b-8c5e57588022), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-f30c3ce2-39ae-4d92-8996-5d7866c6f3ce), [Record 3](https://app.plane.so/symphony-development/browse/WELL-194#comment-58ac35b5-d4b7-44bf-9d81-920c0b313b83) |
| RUN-16 | 2026-12-05 13:30:11Z evidence receipt | Counted refund response-loss through selected Req/Finch path at 7162d6b2981305a5cff0fc329b3c433fcb0b4f07 | One refund POST, TLS receiver closes before headers. Fresh BEAM same-reference List/List/Fetch settles after recovery. Separate DEV path exercised in egress-closed rehearsal. | EV-051 Stage B PASS in accepted selected-stack scope | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-923e8fb2-c655-4303-9cc9-2be1086807dd), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) |
| RUN-17 | 2026-12-05 13:30:11Z evidence receipt | Controlled NewYou reservation and refusal proof at 7162d6b2981305a5cff0fc329b3c433fcb0b4f07 | Two Create and six List/Fetch exchanges for cumulative reservation. Independent repriced reversed-adapter proof preserves original payment. Separate refusal proof counted one Create and six empty Lists through fresh-BEAM recovery and exhaustion. Handoff digest d3c1cb3f4bdfee654daac85861d39d976f529389c033f6e25146dd53c9165d9b. | EV-027/048/053 Phase 8 PASS within exact controlled contracts | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-923e8fb2-c655-4303-9cc9-2be1086807dd), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-7b6a9597-3bd6-4013-8c7a-62ce0f61926c) |
| RUN-18 | 2026-11-29 06:41:19Z receipt | CAM-001, standing TEST authorization at c1c60baa2e64e2559e94f6f4095e14921a79f207 | One Verify GET each for two fresh fixtures that had returned browser 403. Both HTTP 200, bound TEST 39,900 minor-unit ZAR card, abandoned without paid timestamp. No redirect or retry. Sanitized digest f44fd20dbdbc4228758e90a1880ba86a9bc1ea6acc7f8e2e7d921bd0cc627e1c. | Accepted reported snapshots only. No full EV-041, expiry or nonpayability proof. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-11d247b2-ed41-452b-82cb-865b4ac7511d), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-b9cc3827-31f8-4af6-9639-dbb48b1f08fc), [Record 3](https://app.plane.so/symphony-development/browse/WELL-254#comment-459394bb-77b8-42d7-b705-25fff556ba1b) |
| RUN-19 | 2026-11-28 12:44:54Z receipt | R100 readiness stop | Exact relay clearance pending, earlier unresolved attempt excluded. No dispatch on this record. | Preflight only. Subsequent authorization and execution in RUN-22. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-85388f20-3634-4e2a-b8e7-379a927e6f1e) |
| RUN-20 | 2026-11-22 09:15:53.357Z upstream acceptance | Owner-authorized distinct-reference TEST Initialize and response loss | One Initialize POST, two Verify GETs, no payment or mutation retry. Caller lost headers at 09:15:53.360Z. Verify HTTP 200 after 329 ms and 371 ms, both abandoned. Certified archive SHA-256 71578673c11fd73f329df886d60b009ae49a22b907486c621d73eea8786c5b07. | EV-001A PASS. Original and EV-001 overall INCONCLUSIVE. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-00e8fd0b-fbe1-46da-a0b4-6c5d43ce6a6b), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-0a15c2ab-d1bf-46d3-b659-4ed534ee4b8d), [Record 3](https://app.plane.so/symphony-development/browse/WELL-176#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f) |
| RUN-21 | 2026-11-29 06:41:19Z receipt | CAM-002, separate fresh DEV TEST fixture at c1c60baa2e64e2559e94f6f4095e14921a79f207 | One Initialize, one hosted document GET over one connection. HTTP 200 roughly 27 seconds later. Stopped before assets and payment. Manifest dca5e0facb0a8fabcffa6cbc10e0003b0574c604d0cd178ce2593bdf9b22ec7c, receipt 8bdba227ac72757a442724df34c80075925df698fa47c7e092bbe6913e411f20. | Accepted reported first-document access. No EV-001B or causal inference. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-11d247b2-ed41-452b-82cb-865b4ac7511d), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-b9cc3827-31f8-4af6-9639-dbb48b1f08fc), [Record 3](https://app.plane.so/symphony-development/browse/WELL-254#comment-459394bb-77b8-42d7-b705-25fff556ba1b) |
| RUN-22 | 2026-11-28 between 12:46:38Z authorization and 12:48:54Z receipt | Authorized one-shot R100 TEST at f592a12e827f3cdec82d8a3dd3a345adc0d7adfa | 1/1 Initialize POST, one local send and HTTP 200. Reference matched and capability retained privately. Zero retry, redirect, Verify, browser or payment. Source manifest 04347715d1a38e14308671a2c3d12967cbce961b1b97bcc242a840913cd12605, policy 82f5e1b62e867df247dfbf50260d898b8b6e77c54fcf0e14bbd3a6b4f29b8fa2, receipt be01c735fa5a2d73a290f076d8d4e8d6e0103d90575cc493112ac11940a88727. | Acceptance as reported documentary evidence. Browser stage remains unexecuted by this run. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-32d1f692-9f26-40e1-8603-24d15c574905), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-8d932bb3-8cc9-490c-bb8e-31566c743d92), [Record 3](https://app.plane.so/symphony-development/browse/WELL-254#comment-459394bb-77b8-42d7-b705-25fff556ba1b) |
| RUN-23 | 2026-11-29 20:38:18Z review | Controlled adapter review at fa74fcdbb62b51e35bdac14eb3176c3abfe4800a | Changes required for proof completeness and for safe classification of unsupported signed events or malformed success. Required and optional field handling needed proof. No additional provider call reported. | EV-052 earlier failed acceptance, followed by RUN-10 corrected scoped acceptance | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) |
| RUN-24 | 2026-12-03 before 15:08Z read-only receipt | Original diagnostic overrun, separate from refund fixtures | Five attempts against a ceiling of four. Preserve as overrun. Later approved attempts do not retroactively authorize it. | No stage credit | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-1581595d-e247-4cd8-9efe-72a96b7c150a), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-e9431f43-2fb1-4eb6-a151-870bf0ff892e) |
| RUN-25 | 2026-11-29 14:17:16Z follow-up receipt | Authorized selected TEST event resend during planned outage at 6119a8f7a54ac8690ed58b80c02906c55844ea37 | Manual resend did not yield authenticated delivery in bounded observation. Later dashboard showed one attempt, HTTP 404 and Pending. | EV-005 outage attempt inconclusive | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-5e2955b9-8707-4c95-8e09-d51079ad9aa1), [Record 2](https://app.plane.so/symphony-development/browse/WELL-191#comment-b94f2ee1-4883-4886-96c9-3e87eb6f6b1a), [Record 3](https://app.plane.so/symphony-development/browse/WELL-191#comment-22a5472e-a0a7-461e-9f67-48bebfdad6dd) |
| RUN-26 | 2026-11-29 15:35:39Z initial receipt | Distinct genuine TEST postcommit failure and automatic retry at 6119a8f7a54ac8690ed58b80c02906c55844ea37 | First signed delivery committed receipt then returned HTTP 503. Automatic authenticated retry 257.801 seconds later. Exact replay and altered-byte controls separate from genuine delivery. | EV-005 observed retry and EV-021 observed signature scope. No universal cadence. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-191#comment-70f22c6f-0d22-4807-a5a0-d1b68beedc54), [Record 2](https://app.plane.so/symphony-development/browse/WELL-191#comment-37d8bb66-07e6-497e-b916-fb5b3046ff71), [Record 3](https://app.plane.so/symphony-development/browse/WELL-191#comment-61899b20-9033-4e73-af1e-229ea126e010) |
| RUN-27 | 2026-11-28 13:25:57Z receipt | Approved Hosted Redirect comparison on retained TEST fixture | Deny arm one document GET, HTTP 200. Allow arm one document and one script GET, both HTTP 200. Next script stopped each arm before send. Neither reached card form. Manifest 56e49693be64a050341245b137ef198469ed3fc4d1055d4e66c53798e90a6d72, receipt 12f3c0361d93b1523c6995ada3449e7a2ee8c0404bd7eda39a06ea4e68ce81a0. | Browser observation inconclusive for asset necessity or EV-001B | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-56ad022c-8f0c-44bf-8743-ac53275016c9) |
| RUN-28 | 2026-11-28 14:42:42Z | Approved retained R399 browser navigation at 8448015d6d38d3651e2346cfa85887145a8a6f0d | One document GET, HTTP 200. Next cross-origin script denied before dispatch. No form, Verify or payment. Receipt 530801682e5aff9b4a02d9b8f0e8e5aab71191bd1e79c55d89428061bd8433d0. | Separate browser attempt. No EV-001B promotion. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-ff7347db-f0e9-42d9-b20e-a3a52e7507b4) |
| RUN-29 | 2026-12-03 14:17:50Z | Authorized owner terminal route diagnostic, TEST | 1/1 GET, HTTP 403 intermediary response. No stage proof or authenticated provider outcome inferred. | Diagnostic only | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-6a352c3c-0e52-4429-ab20-dd4c0f5bf97e), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-2e6efb05-ba26-4c6f-bcaf-86b6428f5b82) |
| RUN-30 | 2026-12-03 15:07:37Z dispute read | Consolidated TEST read-only at b877bddf93886e7b536ade4bf4da8826b3144105 | Three GETs for reserved source Verify, source-filtered Refund List and Dispute List. No write or business effect. | Accepted within read-only scope. No empirical stage promotion. | [Record 1](https://app.plane.so/symphony-development/browse/WELL-194#comment-ee6e8572-c1b5-4965-97b2-97a4532ca50c), [Record 2](https://app.plane.so/symphony-development/browse/WELL-194#comment-132e7c8d-f93a-4837-8403-f3d0c4223293), [Record 3](https://app.plane.so/symphony-development/browse/WELL-194#comment-e9431f43-2fb1-4eb6-a151-870bf0ff892e) |
| RUN-31 | Before 2026-11-22 08:30:14.800Z | Earlier account read before permission correction | HTTP 403. Owner reported correcting Account Read. Later HTTP 200 in RUN-02 leaves the initial failure intact. | Preflight failure | [Record 1](https://app.plane.so/symphony-development/browse/WELL-176#comment-0dccafaf-cd6b-446a-ae1d-e6f7ef9b38b1), [Record 2](https://app.plane.so/symphony-development/browse/WELL-176#comment-bbe86ad4-29c8-4f89-b16b-9fe2f798ed06) |
| RUN-32 | 2026-11-28 14:38:24Z | Owner-approved separate R399 Initialize at 8448015d6d38d3651e2346cfa85887145a8a6f0d | One persistent admission and one TLS response, HTTP 200. Fresh BEAM recovered the same source-bound capability with egress closed. No retry, browser or Verify. | Reported application recovery observation | [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-53da5766-1e8e-403e-87ba-c486035ccccb) |
| RUN-33 | 2026-11-28 14:46:41Z | R399 Hosted Redirect dependency inventory | One top-level GET, HTTP 200. First foreign script matched its declaration. No cross-origin fetch or form observation. Receipt 8715f85b1acbef9b0efd6ca365f1139934dbe7abf56cb575391a86a6560dbffb. | No EV-001B promotion | [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-7a53c09f-f992-49f9-9281-3b78719bf72f) |
| RUN-34 | 2026-11-29, exact start unavailable | Fresh bounded browser comparison at c1c60baa2e64e2559e94f6f4095e14921a79f207 | First local launch stopped before permit use and egress. Later bounded browser sent one document GET, HTTP 403 about 27 seconds after Initialize, zero assets. No card form, Verify or payment. RUN-18 separately records the Verify snapshot. | Inconclusive browser evidence | [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-2ad5dfad-baa5-4499-814a-085b176eabe6) |
| RUN-35 | 2026-11-27 05:14:36Z receipt | EV-001B admission review | No-go for provider execution under the reviewed candidate. | Readiness stop only | [receipt](https://app.plane.so/symphony-development/browse/WELL-176#comment-b9f6defc-30dc-4e82-a970-aed2b1153a21) |
| RUN-36 | 2026-11-30 05:44:18Z rejection receipt | Controlled TEST payment adapter review at candidate `46fd67a3` | The controlled unknown payment event received HTTP 400 with no retained receipt. Master Gate rejected promotion because EV-052 requires minimal evidence retention and reconciliation without a business transition. | Exact EV-052 rejection after RUN-23 and before RUN-10 corrected scoped acceptance. Refund and dispute arms remain open. | [Independent rejection](https://app.plane.so/symphony-development/browse/WELL-191#comment-8277a88d-d3c1-4016-b3d0-51a95e8d89a2), [corrected scoped acceptance](https://app.plane.so/symphony-development/browse/WELL-191#comment-8573db92-01dc-4602-95bf-11dd687a85ca) |
| RUN-37 | 2026-12-06 16:24:56Z | WELL-259 authorized TEST dispute discovery | One of three authorized GETs executed. HTTP 200 returned an empty list and total zero, with no redirect, retry or mutation. The conditional detail reads were not executed and the permission was closed. | Accepted empty-list observation. No dispute lifecycle, terminal outcome or provider stage credit. | [Execution](https://app.plane.so/symphony-development/browse/WELL-259#comment-bf1292c5-aa31-4705-9d58-08355026f719), [independent acceptance](https://app.plane.so/symphony-development/browse/WELL-259#comment-d7c8497e-dc58-49e3-a545-71953f6a06b8) |
| RUN-38 | 2026-12-14 09:01:35Z | Support correspondence reviewed privately. No runner or fault injection applicable. | Zero provider operations. Paystack cannot simulate disputes in TEST. RUN-37 remains an empty list observation. | EV-013/032/046/049 positive sandbox only and EV-033 dispute arm only. No application, refund resend or release credit. | [Support confirmation](https://app.plane.so/symphony-development/browse/WELL-259#comment-f951fb53-4f83-46ab-bc1e-e63372b5c1f2), [Owner and Master Gate](https://app.plane.so/symphony-development/browse/WELL-259#comment-f3678a44-d87a-42f0-8f62-2ccc3c682e26) |

The controlled [WELL-259](https://app.plane.so/symphony-development/browse/WELL-259) and [WELL-262 proof](https://github.com/Carpe-Diem-Media/NewYou/pull/368) supplies internal evidence only. The WELL-259 discovery acceptance identifies the existing provider-shaped fixture and restart proof. The [dispute capability map](../../../development/knowledge/commerce.paystack_disputes.json) records the TEST source binding and limits. The empty-list discovery does not qualify any of those controlled outcomes against Paystack.

## 8. Owner-attested statements

These statements are recorded as attestations. They do not establish independent observation.

- **Account Read correction (2026-11-22).** The owner reported correcting the restricted TEST key's Account Read permission. This is an attributable owner report, not API verification. The earlier HTTP 403 remains a valid failure record and is not overwritten.
- **Dashboard view (RUN-04).** The owner's cleared-filter view is contextual attestation. The mode header is not visible in the cropped image.
- Dashboard mode is controlled by the API key prefix. A dashboard view does not establish the API environment.

## 9. Scope limits carried with the evidence

- No Paystack provider request was made during this reconciliation. WELL-332 publishes existing dispositions only.
- EV-001 visibility, EV-009 progression and natural callback-first ordering remain open at the provider stage.
- EV-011 lifecycle, EV-028 and EV-029 conditional stages remain open. Release stages are untouched.
- No new support request was submitted. RUN-38 retains the prior dispute TEST limitation.
- No run in this index changes the closure state. The applicable closure state remains `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`.

## 10. DEC-314 Product status

G-01 is closed. DEC-314 and Product §21R.2 govern exact make-whole correction for verified excess and preserve independent purchases. Under FP-002 v0.5.0 and the compact contract, Commerce records verified financial outcomes and retains unattributable partial corrections in visible adjudication. Unknown consequential outcomes fail closed into reconciliation. Entitlements cannot infer an affected component. EV-049 controlled attribution passed. Conditional release confirmation remains open.

## 11. Documentary-only and unchanged records

- Compact contract `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` is unchanged.
- The deep v0.11.0 ledger is unchanged. Its 59 `PAYSTACK-EV-` headings are checked by `tools/check_paystack_empirical_ledger.py`.
- The evidence index v1.0.2, gap register v1.0.2 and manifest v1.0.2 are preserved as history.

## 12. WELL-259 controlled evidence and operations

On 14 December 2026 we checked the [webhook contract](https://paystack.com/docs/payments/webhooks/), [signing methods](https://support.paystack.com/en/articles/11633026), [Dispute API](https://paystack.com/docs/api/dispute/), [response procedure](https://paystack.com/docs/payments/manage-disputes/) and [notifications](https://support.paystack.com/en/articles/2125442). These sources describe the contract. RUN-38 establishes the TEST limitation. Neither establishes the behaviour of a real dispute on this integration.

Finance uses the exact scoped record in `FixtureDisputeProjection.read_paystack/5` during controlled proof. Check the source and current case status separately from the newest 20 observations. Receipt time records arrival only. For an unresolved record, missing or invalid deadline, conflicting outcome or uncertain attribution, check the matching integration and dispute in the Paystack Dashboard immediately. Do not infer a deadline from reminder intervals or attribute a loss by amount. Only an authorized operator may respond manually through the Dashboard. Never attach participant health, safety, temperament, plan or support details. NewYou offers no submission or file builder. No response or real provider operation is authorized by this exercise.

The following controlled proofs remain separate from stage credit. Test names refer to `test/new_you/commerce/paystack_refund_source_test.exs` unless specified.

| Case | Controlled proof | Limit |
|---|---|---|
| EV-012 and EV-033 | `hosted_refund_test.exs` alternate signed charge success after a processed refund, plus stale signed charge success after dispute finality | Genuine refund resend remains open. |
| EV-032 | Signed TEST ingress, crash after commit, replay, contradiction and stale read, plus AshOban recovery after restart | No provider chronology inferred. |
| EV-046 | Both correction orderings and independent PostgreSQL contention between dispute receipt and refund claim | No provider balance observation. |
| EV-049 | Partial amount equal to a standalone component price remains unresolved | No component inferred. |
| EV-054 | Deadline attention, restricted exception projection and `fixture_dispute_projection_test.exs` denial, suppression and Audit rollback | Disclosure only. Outbound evidence remains disabled. |

WELL-260 retains EV-030/031, conditional EV-013/049, account-specific timing, monitored Dashboard and email coverage, first natural event review and residual release risk. Production reception stays disabled. No deliberate chargeback or live test is permitted. This record does not close EV-055 or OQ-004.

## 13. WELL-196 internal proof and compatibility observations

[Outage and backlog disposition](https://app.plane.so/symphony-development/browse/WELL-196#comment-cdea3001-e72f-4793-b1c3-c5871155d9b8) accepts EV-043 and EV-044. For EV-055, [Master Gate](https://app.plane.so/symphony-development/browse/WELL-196#comment-f80bb81b-61a4-47f3-9f35-4af4514ea05f) combines the [controlled matrix](https://app.plane.so/symphony-development/browse/WELL-196#comment-49fe560b-0d9c-4616-a03c-b92b02475069), [standalone boundary and tie observations](https://app.plane.so/symphony-development/browse/WELL-196#comment-cbdde3a6-9d64-46f5-8b80-e1447c3fe9e4), WELL-259 controlled dispute handling (§12) and the following genuine TEST observations through the restricted DEV interface. Both used page 1, perPage 20, on 3 December 2026 UTC windows. Each consumed one permanent reservation. The campaign is closed.

| Accepted subproof | Execution UTC | Request and window UTC | Operator-reported terminal result |
|---|---|---|---|
| [Payment compatibility](https://app.plane.so/symphony-development/browse/WELL-176#comment-11f36b1c-285b-4fd2-bb4e-a61fe5c1ead7) | 2026-12-13 18:33:39 | GET /transaction 18:00:32–18:00:34 | PASS, three expected and observed |
| [Refund execution](https://app.plane.so/symphony-development/browse/WELL-176#comment-9ab82de7-982e-4b28-83f1-4c7b457eccca), [Historical INCONCLUSIVE](https://app.plane.so/symphony-development/browse/WELL-176#comment-cc52dc56-7bfd-40ce-9e29-35f5c71356f0) | 2026-12-14 18:51:22 | GET /refund 18:02:40–18:15:33 | PASS, two processed and one failed, matching the [census](https://app.plane.so/symphony-development/browse/WELL-176#comment-e26cc1ce-c9aa-4caf-aba3-a3bd09a4d61a) |

[Previous E1c assessment](https://app.plane.so/symphony-development/browse/WELL-196#comment-22a4f750-b335-4a37-9847-5a293fbe0ecf) and [Historical INCONCLUSIVE](https://app.plane.so/symphony-development/browse/WELL-176#comment-cc52dc56-7bfd-40ce-9e29-35f5c71356f0) retain the initial INCONCLUSIVE finding. The 15 December [Superseding disposition](https://app.plane.so/symphony-development/browse/WELL-176#comment-f0aff819-95f9-4acc-8b07-37016bd97382) changes only the internal stage disposition to PASS. These two subproofs add no stage slots. Aggregate counts cannot establish returned identity-set equality. Genuine multipage order and completeness, provider late insertion and positive dispute List remain unproved. Controlled 40/41 identity sets show intake coverage. Separate owner tests establish qualified effects. See [WELL-196 proof and measurements](../../../development/well-196-residual-proof.md).

T1 remains unresolved and R3 failed with remedy outstanding. Preserve EV-033 refund resend, partial EV-054, EV-038/039 settlement, WELL-260 release work and separate DEC-292/Roadmap qualification. Neither FP-002 nor OQ-004 is cleared.

## 14. WELL-332 retained evidence, 15 December 2026

The [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-bc2c7875-8116-4bb6-8023-93e7fb42b4a8) accepted 22 stage decisions in [manifest v1.0.6](NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.6.md).
No new run occurred. Earlier observations, failures and custody limits remain in §7 and the frozen predecessors.
The [Consolidated disposition](https://app.plane.so/symphony-development/browse/WELL-22#comment-aa5f7944-1e14-454c-a07a-85ca7fa0c116) binds the six WELL-191 application decisions (EV-003/004/005/006/008/014),
WELL-194 EV-024/025 and WELL-199 EV-042. It retains EV-050 Stage B ([Master Gate](https://app.plane.so/symphony-development/browse/WELL-22#comment-c951c714-73c0-4959-86da-f14c6f914b51)).
That stack proof uses controlled receiver loss, a single POST, the retained claim and EV-007
original-reference recovery. EV-050 Stage A alone covers only the temporary harness.

### EV-020 selected TEST card channel

The [WELL-190 crosswalk](https://app.plane.so/symphony-development/browse/WELL-190#comment-580f88ff-d3f1-4d99-a187-88080fb476e7)
combines distinct source-qualified purchases. Preserve each purchase and its own evidence chain.

| Retained case | Accepted observation |
|---|---|
| [MANUAL-01](https://app.plane.so/symphony-development/browse/WELL-191#comment-c1cf3421-2d2a-43b0-a99a-c7987dae8a10) | Hosted success and Verify on the original reference, one payment and one right after replay |
| [SCHEDULED-01](https://app.plane.so/symphony-development/browse/WELL-191#comment-5af20768-024a-4c03-866d-767e9ae6df07) | Fresh scheduled Verify without receiver or callback |
| WEBHOOK-01 and [RESEND-01](https://app.plane.so/symphony-development/browse/WELL-191#comment-7b68743b-104d-4cf9-8abb-5add452a6840) | Signed success and two authenticated Dashboard resends for the same transaction, one business effect |
| [INITIAL-RETRY-01](https://app.plane.so/symphony-development/browse/WELL-191#comment-37d8bb66-07e6-497e-b916-fb5b3046ff71) | Separate purchase, automatic 200 after a post-commit 503, one applied receipt |
| [Excess collection](https://app.plane.so/symphony-development/browse/WELL-194#comment-77f89107-2c0e-4981-94ea-b4ce47c72419), [settlement](https://app.plane.so/symphony-development/browse/WELL-194#comment-1dd2c016-9067-4947-a39f-762bc2d5e57b) and [processed resend](https://app.plane.so/symphony-development/browse/WELL-194#comment-f30c3ce2-39ae-4d92-8996-5d7866c6f3ce) | Two collections, one payer-owned excess refund settled once, original right intact. This refund event differs from the old charge success required by EV-033. |

[Decision C](https://app.plane.so/symphony-development/browse/WELL-176#comment-7b585718-21cc-4555-ad7c-e204613ce5b8)
limited inspection to existing TEST evidence. [Selected account](https://app.plane.so/symphony-development/browse/WELL-176#comment-a2aab500-4890-4fa2-99fe-3b9597d4c878), [Amount and configuration](https://app.plane.so/symphony-development/browse/WELL-176#comment-cd35371b-dc11-4128-a38d-b0b927303466) and [Hosted checkout](https://app.plane.so/symphony-development/browse/WELL-176#comment-63aba554-4b0b-401b-895e-e943897bdb59) establish the selected
fee arrangement, amount integrity and hosted security boundary. The merchant account shows
wider options. [NewYou requests card only](https://github.com/Carpe-Diem-Media/NewYou/blob/b9cafa5ab6dc8d6f713917967e36fc8164b264fa/lib/new_you/commerce/hosted_checkout.ex#L658-L662).
This PASS covers neither other channels nor live admission, duplicate Initialize idempotency
or every refund variant. EV-011/028/033 retain independent obligations.

### Scope of prior decisions

- The [WELL-285 review](https://app.plane.so/symphony-development/browse/WELL-285#comment-2d1b5b10-5ef5-4e40-bf9a-05a721205625) supersedes the incomplete EV-052 payment-only assessment and retains EV-026 controlled acceptance. Genuine refund serialization and full provider vocabulary remain outside those tests.
- EV-034 and EV-041 rely on separate [identity and reference assertions](https://app.plane.so/symphony-development/browse/WELL-22#comment-9c8fe24b-2a38-448b-be2b-0c336d2bd3ac). Genuine reference acceptance, durable uniqueness and restart evidence complement one another. CAM alone did not establish the full stage.
- EV-035 relies on a sanitized same-transaction owner report. EV-036 uses operator-reported correlated observations. EV-040 provider acceptance covers selected Verify sinks only. These decisions confer no general credential, raw-custody or live compliance certification.
- See the [gap register](NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.6.md) for [Decision A and B applicability](https://app.plane.so/symphony-development/browse/WELL-22#comment-ba3b411a-e908-4cf2-8414-38929a281ac7), provider and operator residuals and release obligations.

## 15. EV-021 signed webhook handling, 16 December 2026

The [WELL-334 certification](https://app.plane.so/symphony-development/browse/WELL-334#comment-c6ff2113-e6e7-4dc2-9d63-7fb148c72ae3) accepts `PHASE8_ACTUAL_HTTP_STACK` for the combined evidence below. It supersedes the v1.0.6 manifest's `NOT_EXECUTED` entry and its earlier statement that captured TEST evidence was unavailable. WELL-339 records existing results without another provider operation.

- **Genuine TEST.** At `6119a8f7a54ac8690ed58b80c02906c55844ea37`, [WELL-191 initial delivery and automatic retry](https://app.plane.so/symphony-development/browse/WELL-191#comment-37d8bb66-07e6-497e-b916-fb5b3046ff71) (RUN-26) established signed delivery and recovery after a post-commit HTTP 503. [Dashboard redelivery](https://app.plane.so/symphony-development/browse/WELL-191#comment-7b68743b-104d-4cf9-8abb-5add452a6840) produced two authenticated HTTP 200 acknowledgements.
- **Captured TEST bytes.** [WELL-176 replay evidence](https://app.plane.so/symphony-development/browse/WELL-176#comment-4eeb03b2-1319-4849-8625-7c9962655c2f) covers byte-identical acceptance and altered-byte rejection through Plug.Test. This replay was local.
- **Controlled DEV.** [WELL-334 listener proof](https://github.com/Carpe-Diem-Media/NewYou/actions/runs/49731065656/job/153197133764) ran [the synthetic v1 scenario](https://github.com/Carpe-Diem-Media/NewYou/blob/3ff0188b0e46ae50e2d595c14ef3c0277b27153d/test/proof/well190_dev_checkout.exs) through Phoenix/Bandit loopback with external IPv4 and IPv6 routes denied. Whitespace, key order, transaction ID and invalid signature each returned HTTP 401 with unchanged durable receipt and owner state after each request. Exact signed delivery and replay left one pending receipt before processing. Reprocessing preserved one payment, one consequence, one held Plan right and zero Assessment credits. No captured signature was reused for these controls.

[PR #425](https://github.com/Carpe-Diem-Media/NewYou/pull/425) tested candidate `2af78b9248a4a3c06f34b857ce42565240bb2186` and integrated as `3ff0188b0e46ae50e2d595c14ef3c0277b27153d` with matching tree `ae0f83115d0d96c21a8796b2d8f6d3ca4d0f15cb`. The final synchronization changed the certified head. Independent re-certification occurred after merge. Neither unchanged patch identity nor reciprocal approval replaced the missing pre-merge review. Future head or base changes require renewed independent certification before approval and merge.
