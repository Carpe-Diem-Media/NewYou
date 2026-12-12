# NewYou — Personalised nutrition and seven-day plan generation

**Research and decision report | 12 December 2026 | Research only — no implementation or release authority**

## 1. Executive decision

**Recommendation:** build a first-party, deterministic, recipe-based hybrid planner inside the existing modular Elixir/Ash/Phoenix application. Use a small, professionally approved catalogue of versioned recipes and realistic portion variants, approved three- and four-meal templates, hard-constraint filtering, a bounded deterministic search across seven days, and an independent full-plan validator. Persist the completed plan and its provenance as an immutable delivered version. Treat commercial fulfilment, safety authority, generation execution and current plan use as distinct lifecycles.

Do not generate recipes with an LLM; do not optimise over millions of raw foods; do not sell a generic template as a personalised plan. Do not outsource the authoritative generation path to a third-party API. The preferred architecture has a replaceable pure calculation/search module, but no speculative service, rules-engine platform, second Repo, Redis, native solver or cache authority.

**Strongest alternative:** a recipe-and-portion mixed-integer programming (MILP) or constraint-programming (CP-SAT) engine, with the same curated catalogue and independent validator. It becomes preferable if a representative benchmark shows bounded Elixir search repeatedly misses feasible plans, cannot achieve meaningful cost/variety/leftover goals, or cannot meet the latency budget, and a solver materially improves those metrics without compromising repeatability, deployment isolation, licensing, or operational simplicity. A solver is an algorithmic implementation choice, not a new authority. A curated deterministic template-only system is a useful benchmark and may be sufficient for a very narrow pilot, but must not silently reject cases that modular generation could satisfy.

**Most important finding:** food-data volume is not the bottleneck. The scarce assets are correctly matched and licensed nutrition data, approved clinically appropriate recipe/portion variants, and sufficient coverage across combinations of hard constraints. The handoff reports 13,620 USDA source records before matching and 4.76 million OFF rows; neither is the number of usable meals. A 36-food prototype does not prove safe catalogue coverage. Buy or acquire suitable reference data where lawful; invest editorial effort in recipes and coverage, not in manually writing thousands of complete weeks.

**Journey recommendation:** durable readiness evaluation whenever the last prerequisite changes, followed by automatic generation once the recipient has explicitly confirmed her input basis. Place the confirmation at the end of intake/preferences (not as a second button after payment). If intake was confirmed first, verified entitlement arrival can trigger generation automatically. If payment was first, wait for confirmation and all other gates. Do not run simply because a provider webhook arrived. A single owner operation reevaluates readiness and creates at most one open initial obligation. Fresh safety, consent, entitlement and content authority must still pass when the result becomes accessible.

**Evidence qualification:** this report is a design recommendation, not a clinical approval, an implementation plan certified for dispatch, a repository merge recommendation or a measured capacity result. No repository, ticket, provider, database or application code was modified. Live repository and Plane evidence were read. The separate handoff file and local layout working tree, food downloads, prototype, query plans and benchmark files were not accessible in this session; the complete brief pasted into the request was used instead. The supplied local measurements/counts are treated as reported, not independently measured. This materially limits the data/prototype assessment and the ability to certify the exact local architecture proposal. The report is saved as a downloadable Markdown file, not written into the user's inaccessible local working tree.

### Evidence vocabulary

- **LOCKED:** current routed law; not reopened by this report.
- **OBSERVED:** directly inspected source or live Plane data at the stated baseline; reading tests does not equal executing them.
- **REPORTED:** supplied handoff or source map assertion not independently reproduced.
- **PROPOSED:** engineering/design judgement, subject to JIT and applicable authority.
- **UNRESOLVED:** material policy or approval still missing; distinguish from normal JIT details.
- **ESTIMATE:** synthetic arithmetic or capacity model, not production evidence.

## 2. Repository baseline and governing boundaries

### 2.1 Live reconnaissance

Canonical repository: [Carpe-Diem-Media/NewYou](https://github.com/Carpe-Diem-Media/NewYou). The live `main` lookup returned [`3e055ffaf90510a631525fe3d1eeed1a83001e61`](https://github.com/Carpe-Diem-Media/NewYou/commit/3e055ffaf90510a631525fe3d1eeed1a83001e61), not the handoff's `6d9df714f35fb623820801a8519dfd7d43954c46`. Material source reads below were pinned to the returned main SHA; code-search index results sometimes pointed at the earlier SHA and were used for navigation, not proof of current bytes. `docs/00_platform/README.md` returned 404; the current [docs/README.md](https://github.com/Carpe-Diem-Media/NewYou/blob/3e055ffaf90510a631525fe3d1eeed1a83001e61/docs/README.md) routes governance and delivery separately. Do not use the uploaded historical manifest as the router. Read AGENTS.md and `.agents/skills/repository-reconnaissance/SKILL.md`; also read `.agents/skills/ticket-implement/SKILL.md` and the correctly named `.agents/skills/ash-framework/SKILL.md` at the pinned revision. The latter is usage-rules managed, routes generated Ash/AshPostgres references, recommends package-specific documentation searches, and documents Igniter installation/codegen and migration tasks. Its individual generated reference files and local Mix introspection were not all inspected. Relevant remote branch names discovered include `well/frames-reusable-heex-layouts` and `well/reusable-liveview-layouts-and-sections`; these do not establish the user's local branch or uncommitted files. The root handoff path returned 404 on main and exact-title file search did not locate the requested local documents.

| Live Plane gate | State | Direct predecessor | Successor |
|---|---|---|---|
| WELL-24 (FP-004) | Backlog | WELL-23 (FP-003), Backlog state ID | WELL-25 |
| WELL-25 (FP-005) | Backlog | WELL-24, Backlog | WELL-26 (FP-006) |

OBSERVED via Plane retrieve-by-identifier and dependency list on 12 Dec 2026. `WELL-24` and WELL-25 are programme delivery gates, not executable Ready implementation tickets; their descriptions require governed Feature Pack preparation and acceptance. No tickets created or advanced. FP-004 excludes practitioner-review workflow; FP-005 precedes controlled pilot release FP-006. A product that does not require a digital assessment must not be blocked merely because FP-003 is a platform delivery dependency.

### 2.2 Authority sources and interpretation

All repository paths in this report refer to the pinned main unless explicitly stated. Primary routing: `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` and `docs/delivery/CURRENT_DELIVERY_ROUTER.json`. Current routed roots include `docs/governance/product/00_PLATFORM_v1.22.0.md`, `01_DECISIONS_v1.22.0.md`, North Star v1.4.0, `docs/governance/architecture/03_ARCHITECTURE_v1.1.1.md`, `docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md`, `docs/governance/roadmap/05_ROADMAP_v1.2.5.md`, operating model v1.4.0, engineering standards v1.1.0 and delivery governance standard v1.6.0. The named Product sections, decisions, Domain sections, roadmap sections and deep ARC-326/327 were inspected; not every supporting document was reread in full. Use [pinned tree](https://github.com/Carpe-Diem-Media/NewYou/tree/3e055ffaf90510a631525fe3d1eeed1a83001e61) to resolve paths.

| Reference (exact locator) | LOCKED consequence |
|---|---|
| Product §21D.1–5 (lines 2222–2279) | Deterministic versioned protocols; initial health_foundation, weight_reduction, weight_maintenance; three/four meals; no ordinary fasting; approved modular slots, portions and equivalence groups; kJ default, kcal toggle, one underlying energy value. No AI deciding targets, quantities, meals or safety. |
| §21D.6–8, .12–14 (2280–2395+) | Immutable input/result provenance, no partial/duplicate plans or double charging, defined retry exhaustion alert, activation and safety lifecycle, approved EN/AF content; shopping list from snapshot, correction and safety replacement without a new right. |
| §21R.1; DEC-299 | Held unconsumed while missing information/review; consume only after successful delivery. Final declined/restricted/external referral that cannot fulfil: component refund from original order, end component; separate assessment remains. DEC-328 clarifies synthetic prices are not launch prices. |
| §21R.2; DEC-300, DEC-314 | Commerce verifies commercial outcomes; Entitlements applies them idempotently; disputed access may suspend/restore; final reversal ends access, not history. Verified excess collections differ from duplicate evidence and from independently accepted purchases. |
| §21R.3 | Purpose withdrawal stops affected future processing, not automatic destruction of history or extinguishing a paid right. Health-storage withdrawal may restrict access absent lawful basis; full deletion has separate semantics. |
| §21T.4; DEC-308 | One 14-day choice window from communication of General Wellness decision AND choice. Retention remains held, fresh eligibility needed; no response refunds original allocation and closes component; separate assessment preserved. |
| DEC-036–038, §21D.9–11 | Conditional one complimentary regeneration within 90 days for materially different included assessment result; once-off corrections/safety replacements; later preference/progress changes need qualifying new purchase/membership/add-on, governed reviews; no change counts for later review. |
| Domain Map §6.4–6.7; §6.6 lines 698–795, §6.7 796+ | Health facts, Safety outcome, Plans decision/version and Content editorial masters are separate authorities. Plans cannot decide clinical or entitlement truth. |
| Roadmap FP-004 lines 499–544, FP-005 545–596 | FP-004 safety outcomes and no automatic entitlement effect from eligibility alone; FP-005 calculation OQ-010 and bilingual OQ-013 block outcome; publication OQ-016 release gate; monthly OQ-011/012 later; practitioner workflows later; basic feedback not Domain 19 Research. |
| Architecture reference `ARCHITECTURE_LAW_WORKING_v0.36.0.md` ARC-326/327 lines 6338–6384 | Versioned performance proof matrix; pre-implementation obligation classification not fabricated runtime evidence. |
| AGENTS.md | Owner interfaces for writes, no parallel ordinary Repo/raw SQL/Ecto.Multi business-write API; use one modular application/Repo; JIT details not governance by default. |

Temperament is presentation/behaviour support: order, tone, pacing, detail, choice framing and support. It does not select nutritional targets, exclusions or clinical eligibility; no inferred allergy, metabolism, dietary pattern or calorie goal from colour. If direct participant preference asks for variety, it can affect candidate ranking; do not smuggle nutritional changes through temperament. Missing assessment is a valid neutral presentation path where the product permits; a required product-specific prerequisite is not optional. Nutrition/health/wellness is the primary value.

### 2.3 Working HSP contract and genuine open issues

Read routed `docs/delivery/jit/health_safety_plans/NEWYOU_HSP_PREJIT_CONTRACT_WORKING_v0.1.2.md` especially §§3.5–13, and retrieved the delta register `NEWYOU_HSP_UPSTREAM_DELTA_REGISTER_WORKING_v0.1.2.md`. Both are non-authoritative; newer Product Law wins. Working contract separates logical Request, execution Attempt and immutable Plan Version; positive Safety admission is necessary but not sufficient for feasible catalogue fulfilment. It models open → fulfilled/cancelled/invalidated/unfulfillable, terminal states never reopen. Adopt that structure as proposed JIT, not newly enacted law.

HSP-UPD-005 (catalogue cannot meet hard constraints) remains a material commercial remedy issue: §21R.1 explicitly refunds specified final Safety outcomes, not every algorithm/catalogue failure. FP-005 roadmap shorthand “final unfulfillable outcomes” must be read through higher Product Law. Do not infer an automatic catalogue refund, expiry, credit or conversion. UPD-002 ordinary supersession and UPD-003 dependency withdrawal impact need dependency-class policy, not generic governance expansion. UPD-004 retention categories remain expert/JIT. UPD-001 time-scoped membership expiry, UPD-006 paid review capacity/timeout and UPD-007 pre-delivery generation/refund ambiguity are principally later product gates; UPD-008 is explicitly a blocker before the FP-005 final contract / affected semantics freeze: determine whether the original unconsumed right can be rebound or released to a replacement request, whether any point incurs a new right or fee, and how DEC-045 applies. UPD-007 identifies the unresolved generated-but-not-delivered refund boundary in review-gated pathways. Neither can be silently decided by the generation engine. Current DEC-299/308/313 and applicable newer laws must be rechecked against each working row before promoting anything.

## 3. Existing commerce path — what can actually be reused

### 3.1 Observed source and evidence boundaries

The capability maps under `docs/development/knowledge/` identify source and proof boundaries: `commerce.hosted_payment_evidence.json`, `commerce.versioned_offer_admission.json`, `commerce.synthetic_plan_payment.json`, `commerce.fixture_refunds.json`, `commerce.paystack_refund_dispatch.json`, `commerce.paystack_disputes.json`. Maps are descriptive, not law or present CI. Inspected these maps and selected current code/tests/migration excerpts; not every referenced module, migration, test or CI artifact was inspected or run.

| Step | Observed implementation / map evidence | Consequence for planner |
|---|---|---|
| Offer and accepted purchase | `lib/new_you/commerce/offer_admission.ex`: `accepted_terms/2` (210+), `bound_snapshot/1` (318+), DEV product list is Plan-only (23); TEST supports synthetic Assessment/Plan/bundle. Versioned-offer map locates OfferVersion, PurchaseQuote, Purchase, AssessmentAdmission and payment-consequence migrations. | Use immutable accepted allocation, currency, payer and recipient; do not read current price or infer recipient from return session. Respect current supported checkout scope. |
| Hosted confirmation | `lib/new_you/commerce/hosted_payment_evidence.ex`: DEV/TEST guard at 4, `verify_due/1` at 460, production-disabled branch at 1147; integration at 1108 and source-kind at 1138 distinguish DEV Voelgoedwinkel/Paystack TEST from local fixture. `lib/new_you/commerce.ex` `apply_payment_observation/1` 570 TEST; `apply_hosted_payment_evidence/1` 592 within bounded DEV/TEST. | Webhook/Verify is evidence, not authority. Existing DEV/test-provider support is not live production qualification. |
| Durable consequence | `commerce/payment_consequence.ex` trigger `:deliver_plan_payment` (29), identities purchase and payment (109–110). `entitlements.ex` `grant_paid_plan/1` (176) expressly rejects an already-open PlanRight transaction; its TEST branch delegates to synthetic rights (205); non-TEST owner path has separate `grant_current_plan`, `apply_current_plan`. | Reuse source-bound durable consequence pattern and reconciliation. Do not wrap existing grant in a foreign transaction or assume generic nested transaction support. |
| Right | `lib/new_you/entitlements/plan_right.ex`: grant upsert purchase_component with empty upsert fields; state constraint `held_unconsumed`, `suspended`, `ended`; component constraint assessment/plan; private actions and forbid-all policy; `end_component` atomic update. Migration `priv/repo/migrations/20261124054748_well189_plan_right.exs` line 33 unique `(purchase_id, component)`. TEST-only suspension/restoration and DEV/TEST Paystack dispute actions. | The current resource has **no consumed transition**. Ending a right is not consumption. Receipt or order identity does not prove delivery. An Entitlements-owned fulfilment representation is necessary to extend correctly. |
| Refunds | Fixture map documents exact accepted allocation, committed claim, qualified receipt, settlement plus open component consequence. `entitlements.ex` `apply_fixture_refund/1` is TEST-only. Refund dispatch map describes independent approval, durable claim, exact minor-unit amount, corroborated reads, competing-dispute fence, recovery and bounded TEST integration. Selected source inspection: `lib/new_you/commerce/paystack_refund_source.ex` has DEV/TEST scope, `bound_locked/2` requires a Purchase transaction, qualified receipt/transaction binding and row-lock reads. Customer component eligibility still depends on real Plan/Assessment facts. | Plans supplies truthful delivered/non-delivered/failed outcome; Commerce owns monetary remedy/claimant/amount and verified settlement. No blind retry of an ambiguous refund. |
| Disputes | Paystack dispute map reports controlled synthetic TEST evidence; genuine DEV dispute webhook admission closed, empirical EV stages open; selected `lib/new_you/commerce/paystack_dispute_evidence.ex` source shows DEV/TEST scope, owner Purchase transaction and Ash row-lock reads; DEV/TEST `PlanRight` dispute transitions and `entitlements.ex` owner effects at 79–154. | Build revalidation of suspension/reversal and historical preservation; do not imply production provider capability. |

Relevant observed test declarations (not executed): `test/new_you/commerce/plan_payment_test.exs` lines 17, 53, 98, 125, 164, 254–377, 419, 457, 541, 634, 683 — payer, duplicate genuine collection distinction, rollback, Privacy suppression, correction precedence, independent PostgreSQL race, separate commit recovery and exhausted-job rediscovery. `test/new_you/commerce/hosted_payment_evidence_test.exs` 273, 396, 431, 468, 532, 928, 1138, 1195–1238, 1324, 1720, 1807 — qualified components, deletion/refund races, bilingual TEST checkout, exact raw-body authentication, duplicate Verify/receipts, fresh BEAM recovery. Maps cite `hosted_refund_test.exs`, `paystack_refund_source_test.exs`, `paystack_dispute_case_test.exs`, `well221_refund_restart.exs`, migration roundtrip and exact provider stage exclusions; these latter source bodies remain to be checked. The separate Assessment delivery evidence (`lib/new_you/temperament/assessment_delivery_evidence.ex` and `entitlements/assessment_credit_evidence.ex`, located via offer map) is **assessment** proof, not Plan fulfilment. Targeted search found no separate plan fulfilment implementation; that is a negative search result, not a complete tree proof of absence.

**Exactly-once business consequence, not exactly-once transport:** accepted purchase fixes participant recipient/component; Commerce checks source/reference/amount/currency/collection identity, reconciles duplicates or ambiguity, commits verified payment plus consequence; Entitlements resolves that source and grants one right per purchase/component (unique identity); retries converge, including deletion/correction before a late grant. A second intentional purchase is distinct. A second genuine collection for one obligation is excess correction payable to the authoritative payer; duplicate webhook is not second money. The payer has no implicit health/plan visibility. Verify supported recipient-binding/gift redemption interfaces before offering gifting; synthetic separate payer evidence does not prove a complete production gifting journey.

## 4. Journey, readiness and delivery contract

### 4.1 Start policy

Compare (a) immediate automatic upon payment: fastest-looking but incorrect if prerequisites absent; (b) participant clicks Generate after every prerequisite: clear consent/choice but risks orphaned paid rights, avoidable friction and duplicate requests; (c) recommended hybrid: review and confirm preferences in durable intake, then trigger automatically once all current gates hold. An optional resume/continue control calls the same reevaluation, not a second generation mechanism. Display estimated status, not a made-up guarantee. Intake-first can only occur where product, privacy and account rules permit collection before purchase. Avoid collecting detailed health data just to browse a sales page.

The recipient confirms exclusions, required practical inputs and summary of flexible preferences before initial request admission. Confirmation records the revision and is not consent or safety permission. If material preferences change before admission, reconfirm; once admitted, freeze minimum necessary snapshot. Concurrent safety-relevant edits invalidate old authority immediately; cosmetic/locale edits do not change nutritional basis. Ordinary later in-flight preference changes have unresolved product/cancellation semantics (see §10). Do not promise free regeneration. Use an explicit supersession/reconfirmation path only when allowed; old requests never resurrect. Design a read-only preference review that warns when work already started.

```mermaid
sequenceDiagram
    participant U as Recipient / payer where permitted
    participant C as Commerce
    participant E as Entitlements
    participant H as Health Records / Privacy
    participant S as Safety & Eligibility
    participant P as Plans & Nutrition
    participant W as Oban worker
    participant M as Content & Media
    U->>C: Accept offer / allocation; pay
    Note over C: Signed callback or Verify is evidence only
    C->>C: Qualify payment + commit durable consequence
    C->>E: Apply qualified component consequence
    E->>E: One held right per purchase/component
    U->>H: Save intake and confirm preference revision
    H->>S: Current evidence / consent changed
    S->>S: Governed eligibility evaluation
    E-->>P: Right changed (durable reevaluation)
    S-->>P: Eligibility changed (durable reevaluation)
    H-->>P: Intake confirmation changed
    P->>P: Reevaluate current authority; deduplicate obligation
    alt Missing evidence / review pending
      P-->>U: Resume intake / await decision; no consumption
    else General Wellness or final non-fulfilling Safety outcome
      P->>C: Governed choice/refund evidence as applicable
      C->>E: End component only on governed refund consequence
    else All current prerequisites met
      P->>M: Resolve eligible published versions
      P->>P: Persist open request + frozen basis + due work
      P-->>U: Generating (durable status)
      P->>W: Prompt enqueue; scheduler rediscovers open due work
      W->>P: Claim attempt, load bounded inputs, release DB
      W->>W: Deterministic search + independent validation
      W->>P: Submit complete candidate / typed failure
      P->>E: Revalidate and finalise via owner contract
      P->>S: Revalidate current authority
      P->>M: Revalidate selected versions / withdrawal
      P->>P: Atomic publication + fulfilment or durable fenced handshake
      P-->>U: Durable purchased-library access; notify after commit
    end
```

Diagram is conceptual: arrows do not imply synchronous transactions across provider or arbitrary cross-Domain writes. The finalisation section below specifies the race fence rather than trusting a sequence of stale reads.

### 4.2 Decision table

Messages below are **illustrative semantic UI copy only**, not approved bilingual copy. Owners use their own actions; Operations is a projection, not a business domain. “Retry” always means re-read current authority and same obligation. R = held right; no right is created by payment redirect alone.

| Case / trigger | Owner and guard | Durable result | Participant sees | Staff / retry | Entitlement consequence |
|---|---|---|---|---|---|
| Payment first / verified grant | Commerce + Entitlements; qualified order recipient and component | Right R; intake missing | Continue onboarding | Recover grant/recheck missing prerequisites, no plan job yet | Held unconsumed, reserved |
| Intake first / confirmed revision | Health, Privacy, Plans; lawful purpose | Saved intake/confirmation, no purchase right | Ready to purchase / awaiting payment | No unnecessary collection, reevaluate on grant | None until qualified grant |
| Delayed redirect/confirmation | Commerce; provider evidence not enough | Pending/verifying | Payment being verified; do not pay again | Reconcile known original reference; no blind charge | No grant until verified |
| Duplicate/out-of-order provider notifications | Commerce; authoritative collection evidence | Same qualified consequence or unresolved case | Same status | Reconcile; replay exact consequence, no invented success | At most one grant per component |
| Bundle or differing payer/recipient | Commerce; accepted allocation + authorised recipient/redemption | Separate component rights | Recipient sees own product; payer sees allowed purchase status only | Scope check; missing binding holds, no inference | Preserve sibling assessment; one right per component |
| Incomplete intake | Health/Safety; current insufficient evidence | Saved resumable intake | Missing steps and why | No generation; reevaluate on correction | R held, no expiry merely incomplete |
| Pending review | Safety; Professional Care where supported | Review-required outcome, durable hold | Awaiting review, no plan | Route authorised case when capability exists; do not promise unsupported review SLA | R held, no expiry merely pending |
| Positive eligibility + consent + right + prerequisites | Plans; current content, protocol, recipient confirmation | Open request, snapshot, due work | Preparing plan | Idempotent scheduler; bounded attempt | R reserved, not spent |
| No feasible menu proved | Plans; exact basis exhaustively ruled out | Proposed terminal unfulfillable + work item | Cannot create a suitable plan with these requirements | Review coverage; no unchanged retry; remedy unresolved | No consume, no invented refund or expiry |
| Search limit hit / transient failure | Plans; unknown, not proven infeasible | Open request, typed attempt failure | Still preparing or needs attention | Bounded retry/alternative budget; alert on exhaustion | R preserved |
| General Wellness decision communicated | Safety outcome; Plans/Commerce operational choice; communication evidence | One choice record + deadline | Safe General Wellness option; retain/refund choice | Reminders within same window; replay cannot reset clock | Held, wellness not fulfilment |
| Explicit retain before deadline | Owner choice action guarded by current choice state | Retained terminal choice | Right retained; future eligibility not guaranteed | Reevaluate only with fresh eligibility; no forced expiry | Held unconsumed |
| Refund choice / no response by deadline | Commerce, Entitlements; one original allocation | Refund obligation pending/settled; end after qualified consequence | Refund requested/in progress/confirmed | Reconcile same refund; deadline/choice race guarded | Component ends on verified settlement, sibling unaffected |
| Final declined/restricted/external referral cannot fulfil | Safety decides final outcome; Commerce original allocation | Durable component refund obligation | Cannot deliver purchased plan; refund process and safe next action | No generic substitute, no support override | End component on refund; preserve assessment |
| Consent withdrawn before delivery | Privacy owns purpose; Plans blocks future work | Invalidate affected request; restrict access if needed | Personalisation paused/unavailable | Discard unauthorised staging; reconcile lawful records | Right unchanged by withdrawal alone |
| New safety fact / safety authority stale | Health records fact, Safety adjudicates | Invalidate in-flight basis; pause current use where required | Plan pending safety reassessment | Review only via scoped Safety; no stale retry | Unconsumed if not delivered; no second consume for safety replacement |
| Dependency withdrawn while computing | Content owner; withdrawal reason and current policy | Invalidate affected candidate/request | Preparing replacement / plan unavailable | Identify affected plans by version; escalate according to severity | Preserve right pre-delivery; corrections/safety replacements no new charge |
| Concurrent material edit | Health/Plans/Privacy as relevant; compare revision | Stale request fenced; lawful new basis only | Review changed requirements | Do not cancel/restart commercially by assumption | No automatic consumption/refund |
| Payment reversal/dispute | Commerce verified outcome; Entitlements current access | Suspend/restore/end distinct from fulfilment history | Access pending/restricted as appropriate | Reconcile provider; do not undo delivery evidence | No grant/consume while invalid; restoration not new right |
| Worker crashes before commit | Plans; lease/token stale | Open request + failed/abandoned attempt | Preparing | Recover same logical request; new fenced attempt | Held |
| Crash after commit before acknowledgement | Plans/Entitlements; durable success exists | Already fulfilled or pending exact reconciliation | Durable status on refresh | Read same version; complete missing acknowledgement only | One final consequence, no duplicate |
| Successful delivery | Plans + Entitlements owner gate, current authority, complete snapshot | Fulfilled request, final immutable version, access and consume evidence | Plan in purchased library | Notify asynchronously; retry notification only | Initial fulfilment consumed exactly once |

Choice-window mechanics: record a durable communication event proving the decision AND retain/refund choice were communicated via the governed channel, with timestamp, relevant version, fixed deadline and one logical choice identity. Proposed timer uses absolute timestamp and approved calendar/timezone semantics (clarify operational interpretation of 14 days and exact communication criterion; do not use job enqueue or eligibility time by default). Lock choice and deadline adjudication in one owner operation; equality boundary defined before implementation. Reminders never restart window. A valid timely choice wins against duplicate scheduled jobs; after deadline no response creates one monetary obligation. Unknown provider settlement remains pending; no blind duplicate refund. Do not use a support note to change eligibility. See DEC-308, Product §21T.4 and §21R.1.

### 4.3 Independent lifecycle dimensions

```mermaid
stateDiagram-v2
    state "Request (proposed HSP)" as R {
      [*] --> Open
      Open --> Fulfilled: final delivery + entitlement consequence
      Open --> Invalidated: authority lost
      Open --> Cancelled: authorised cancellation
      Open --> Unfulfillable: proof of no valid complete menu
      Fulfilled --> [*]
      Invalidated --> [*]
      Cancelled --> [*]
      Unfulfillable --> [*]
    }
    state "Attempt (proposed)" as A {
      [*] --> Running: fenced claim
      Running --> Candidate: complete valid search result
      Running --> Failed: transient/exhausted/invariant error
      Running --> Abandoned: lease lost/crash
      Running --> Stale: cancellation/authority change
      Candidate --> [*]
      Failed --> [*]
      Abandoned --> [*]
      Stale --> [*]
    }
```

Request OPEN can have queued/running/retrying/waiting work without turning each into a business state. Candidate attempt success is not delivery. Terminal requests never reopen; new lawful work has a new basis and logical lineage, not a new purchase unless required. A generation obligation for one initial right may survive multiple invalidated requests but cannot deliver twice. Plan use separately follows Product §21D.8: pending_generation → generated → awaiting_review (where required) → approved → scheduled or active; active → safety_paused/completed, approved lawful resume after revalidation, successor supersedes prior, withdrawal terminal for current use. Not every state is required for every pathway; keep artifact immutable, transition metadata separately. At most one ordinary active plan for the same goal/product scope; do not force review or scheduling for every automated plan. A participant may review delivered plan before activation. Exact pause/restart guards are governed by Safety and content impact class, never arbitrary participant override. Working HSP §§9–12: resume the exact paused version only if current Safety permits that exact plan, material dependencies remain usable and no material change requires different content. Successor requests bind their intended predecessor; two competing successors cannot both advance that predecessor. Material participant edits explicitly applying to the current request invalidate its basis; future-only or unrelated edits do not automatically invalidate it.

Entitlement access (`held_unconsumed`, `suspended`, `ended` in current code) and fulfilment evidence are separate dimensions. PROPOSED Entitlements-owned immutable consumption record keyed by initial right/logical fulfilment, with request and plan version references; access may remain available after consumption, and suspension/restoration does not remove consumption history. An explicit derived consumed status is fine if consistent, but do not simply add an `ended` transition for fulfilment or let the Plans domain write entitlement state. Alternative adding a consumed state would need careful preservation across disputes/restoration and later replacement rights. Record one final entitlement consequence for each authorised logical fulfilment; no-charge correction/replacement lineage is not a second consumption of the original purchase.

## 5. Nutrition data architecture

### 5.1 What we have versus what is verified

| Dataset or artifact | REPORTED local inventory | Decision / independent verification |
|---|---|---|
| USDA Foundation CSV | 395 IDs; Foundation JSON misses 32 dedicated CSV IDs | Prefer release-pinned complete CSV + manifest, reconcile ID set difference and schema. USDA [data types](https://fdc.nal.usda.gov/data-documentation/) and [downloads](https://fdc.nal.usda.gov/download-datasets/) distinguish Foundation analytical measurements and SR Legacy final 2018 release. Count not rechecked. |
| USDA SR Legacy | 7,793 records | Good baseline for exact generic/preparation match with historical provenance and nutrient completeness; not updated. |
| USDA FNDDS | 5,432 records; different nutrient codes | Survey food and prepared dish estimates; do not import as interchangeable analytical ingredients. Map definitions, not codes alone; separate composite dish use from component recipes. |
| USDA combined | 13,620 source records (395 + 7,793 + 5,432) | Not deduplicated food identities, not recipe count. Same food/state can have multiple candidate observations. |
| Open Food Facts | 4,755,629 rows; 10,235 tagged SA; 61 repeated barcode occurrences beyond first (scope to confirm) | Import to isolated staging/discovery only if rights permit. Country tag is not inventory, formulation or availability. [Official license](https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/tutorials/license-be-on-the-legal-side/) ODbL database; images CC BY-SA; verify derived database/share-alike obligations and individual content rights. |
| FAO AnFooD, Density v2, WAFCT 2019 | Files reported local | [Official INFOODS catalogue](https://www.fao.org/infoods/infoods/tables-and-databases/faoinfoods-databases/en/) describes analytical data, regional mixed dishes and density conversion. Western Africa is not South Africa. [FAO database terms](https://www.fao.org/contact-us/terms/db-terms-of-use/) include attribution and promotional-use restrictions; confirm release-specific license, underlying third-party rights and commercial product integration before inclusion. |
| SAFOODS/SAMRC | Not located locally | High-value local reference candidate, but [official FAQ](https://safoods.mrc.ac.za/faq.html) requires written reproduction permission and [app disclaimer](https://safoods-apps.mrc.ac.za/) prohibits commercial use absent permission. Obtain explicit license before ingestion/production; no scraping around restrictions. |
| `food-source-inventory.md`, `food-data-architecture.md`, `food-search-results.md`, `food-search-plans.txt`, `admin-design-decisions-02.md`, `NewYou-Operations.html` | Named in brief; 36 prototype foods; four-column DB projection | Not accessible here; no claim to have inspected SQL plan, actual timings, data types, layout or approval UI. Benchmark is not generation evidence. Demo approvals are not real approvals. |

USDA FoodData Central is publicly distributed under CC0 (see [USDA FAQ](https://fdc.nal.usda.gov/faq/) and [About](https://fdc.nal.usda.gov/about-us/)); retain attribution and release metadata even when not legally required. Check artifact-specific rights for images, third-party materials or derived exports rather than assuming all surrounding content is CC0. No local files were uploaded to external services. The appropriate first-pass coverage target is determined by actual supported exclusion combinations, not a fixed raw item count. Build a small local food dictionary with culturally familiar staples, e.g. maize meal/pap, beans, samp, hake, vegetables, oats and locally verified product formulations, where suitable and approved; do not treat these examples as nutritional prescription.

### 5.2 Recommended information model and source precedence

Separate **source observations**, **canonical food concepts**, **approved nutrient profiles**, **editorial recipe versions**, and **delivered plan snapshots**. This is a logical decomposition; not necessarily five tables or separate Domains. Source import and approved numerical use belong with Plans & Nutrition as proposed nutrition-reference ownership; editorial names/instructions/photos/translations and publication remain Content & Media. The Domain Map does not explicitly name a standalone food-reference catalogue owner; confirm routing in JIT consistent with Plans calculation authority and Content editorial ownership, not a shared-write resource.

- SourceRelease: source, date/version, file hash, license/attribution/permission, importer version; append raw records keyed by source + release + external ID; preserve original unit, denominator, measurement, nutrient definition, method and missing status. No participant data here.
- FoodConcept: curated meaning and aliases (EN/AF), state (raw, roasted, boiled, drained, reconstituted), edible part, variety/formulation, food group, region, brand and variant if needed. Do not merge based on fuzzy name or barcode. An alternate preparation or fortified formulation is not interchangeable.
- FoodMatch: source record to canonical concept with reviewed match grade, method, confidence and reason. Ambiguous matches remain candidates; no automated fuzzy promotion. Preserve sample variability and geography.
- ApprovedFoodProfile: immutable selected nutrient readings with per-nutrient provenance, basis/units, completeness and reviewer; versioned transformations and ingredient restrictions. Distinguish missing/not analysed, trace/below detection, true zero, estimated and measured. Missing protein, energy, required nutrients or unknown allergen status cannot become zero. A profile may contain carefully reviewed values from more than one source only if definitions/states compatible; no automatic averages or cherry-picked precision. Preserve source readings and approved derivations.
- RecipeVersion (Content owner): ingredient lines linked to exact FoodProfile versions, quantities and prep/yield conventions, serving count, bilingual method/instructions, allergens/uncertainty, dietary claims, rights and approval/publication. Plans derives approved calculation profile from exact version and protocol; it cannot publish editorial copy. Content cannot set clinical targets. Withdrawals flow from owner, not from cache.
- DerivedRecipeProfile: keyed by recipe version, input profile version set, retention/yield calculation version and portion-variant version. Nutrient vector, eligibility tags, portion bounds, cost/time/availability evidence and quality flags; precompute after approval, never a second source of nutrition authority. Derived candidates can be regenerated; historical snapshots preserve exact selected values.

Source precedence is **use-case-specific, not blanket Foundation > SR > FNDDS**:

| Use | Preferred evidence | Fallback / refusal |
|---|---|---|
| Generic ingredient, exact state | Licensed comparable local analytical data where best match; Foundation if same food, method/state, coverage | SR Legacy exact match; reviewed INFOODS analytical match. Reject materially mismatched state/geography/definitions. |
| South African staple/fortified product | Local licensed analytical data or actual verified formulation and label | Reviewed compatible reference with documented limitations. No assuming US fortification equals SA. |
| Composite dish | NewYou's approved ingredient-level recipe and yield | FNDDS/WAFCT exact prepared dish as indivisible profile if recipe is not decomposed; don't add same dish and its ingredients. |
| Branded packaged formulation | Current locally verified manufacturer label/formulation/pack, reviewed barcode/market/date | OFF for discovery, not clinical completeness or allergen guarantee; missing/uncertain restricts use. |
| Density / household unit | Food/state-specific measured portion or INFOODS density | Approved measured local portion; no generic cup→grams conversion. |
| Yield / retention | Method/ingredient-specific verified yield and retention reference | Reviewer-approved conservative method; don't apply cooked yield twice or claim unknown values. |

Foundation JSON-vs-CSV discrepancy: calculate set differences both directions, examine dedicated CSV table/ID semantics (food IDs vs sample IDs vs nutrients), pin release, require complete joins, detect orphan rows and duplicated primary keys, verify FNDDS nutrient-number mapping e.g. energy/protein/carbohydrate/fat based on official release dictionary, not guessed IDs. USDA nutrient ID 1008 and Atwater 2047/2048 are distinct reported energy definitions; legacy numbers and FNDDS survey nutrient codes must be mapped with version/definition, not string equality. Preserve fibre/total vs available carbohydrate differences, sodium vs salt, vitamin equivalents, units mg/µg, and method differences. Validate per-100g edible mass and per-serving label conversion, and reject conflicting readings requiring judgement. A missing nutrient doesn't prove absence; if required by protocol, no validated plan from that profile until resolved.

OFF dedup: retain record revision, normalized GTIN with original text/leading zeros, check digit where applicable, market, brand, name, package size, formulation and date; resolve repeated rows as separate source observations until reviewed. Do not collapse different labels sharing a barcode. Use country tag for discovery only. Current retailer/participant availability is a separate explicit input, not a database inference. Keep ODbL-derived data segregated and seek licensing assessment before mixing with proprietary catalogue; segregation alone does not guarantee compliance. No OFF bulk scan or external call during generation. Use streaming imports, versioned staging, indexes on exact source identity and approved canonical search; generate from approved projection only.

### 5.3 Calculation, yields, rounding and source-to-shopping example

Primary methods: [FAO food matching guidelines](https://www.fao.org/infoods/infoods/standards-guidelines/en/), [INFOODS data resources](https://www.fao.org/infoods/infoods/tables-and-databases/faoinfoods-databases/en/), [USDA nutrient retention factors](https://www.ars.usda.gov/ARSUserFiles/80400525/Data/retn/retn06.pdf) and [Foundation Foods documentation](https://fdc.nal.usda.gov/Foundation_Foods_Documentation/). These establish data/method references, not NewYou clinical protocol approval. Use density to convert volume to mass; edible fraction converts as-purchased to edible weight; yield relates edible raw inputs to final cooked batch mass; nutrient retention reflects cooking losses/gains by nutrient/method. They are different quantities.

For raw-food-based recipe calculation, for nutrient n:

`batch_n = Σ (edible_raw_g_i / 100 × profile_n_i × retention_i,n) + separately measured retained additions`

`cooked_n_per100g = batch_n / final_cooked_batch_g × 100`

`serving_n = batch_n × allocated_cooked_serving_g / final_cooked_batch_g`

Use measured final yield where possible, account for drained liquid, discarded parts, added water and absorbed oil. If an approved cooked/drained profile is the input, use edible cooked grams directly; do not apply raw-to-cooked yield or retention again. Added fat consumed vs discarded is explicit. A homogeneous allocation is inappropriate for nonhomogeneous meals (allocate component servings individually). A quantity of cooked meat is not a quantity of raw meat. Decimal arithmetic with explicit precision and rounding for comparison/display; retain unrounded or precisely quantised canonical values. For search, exact scaled integer representation or conservative outward rounding is acceptable only with independent Decimal validation and overflow bounds. Select one approved energy basis, propose canonical kJ (or canonical kcal if protocol chooses, not both independent authoritative values); preserve reported kJ/kcal and Atwater method separately. If canonical basis is kcal, 1 kcal = 4.184 kJ; convert once and round for display, never recompute from rounded displayed macros. Food-specific factors, fibre and rounding can differ from naive 4/4/9. Switching language or units cannot regenerate a plan.

**Synthetic arithmetic fixture, not a meal recommendation.** Handoff source IDs: USDA SR Legacy [171077](https://fdc.nal.usda.gov/food-details/171077/nutrients) raw skinless boneless chicken breast and [171705](https://fdc.nal.usda.gov/food-details/171705/nutrients) raw avocado, all commercial varieties. Direct FDC record pages were inaccessible to the web reader; the given fixture is consistent with USDA SR values as independently corroborated by public mirrors and the USDA data documentation. Local rows not independently read. Use fixture as a test, not evidence of exact release import.

| Ingredient | Edible raw g | P/100g | C/100g | F/100g | P g | C g | F g |
|---|---:|---:|---:|---:|---:|---:|---:|
| Chicken 171077 | 150 | 22.50 | 0 | 2.62 | 33.750 | 0 | 3.930 |
| Avocado 171705 | 50 | 2.00 | 8.53 | 14.66 | 1.000 | 4.265 | 7.330 |
| Total | 200 | | | | **34.750** | **4.265** | **11.260** |

Using illustrative source energy 120 and 160 kcal/100g respectively yields 260 kcal = 1087.840 kJ if canonical energy is source kcal converted. The simplistic 4/4/9 calculation gives 257.40 kcal (139 + 17.06 + 101.34); do not silently substitute it for approved energy basis. Increase chicken to 200 g raw, avocado unchanged: P = 46.00 g, C = 4.265 g, F = 12.57 g. Source energy = 320 kcal if same source energy used. Increase avocado instead to 100 g with chicken 150 g: P = 35.75 g, C = 8.53 g, F = 18.59 g. Revalidate all affected bounds. Replacing 150 g raw chicken with 150 g cooked using raw profile is incorrect. Synthetic 75% yield, 100% macro retention **for arithmetic only**, gives 112.5 g cooked from 150 g raw; same 33.75 g protein in that portion; 150 g cooked would correspond to 200 g raw and 45 g protein under that fictional yield. Real yield/retention must be sourced; this is not an actual cooking recommendation.

**Batch and grocery example:** one cook event uses 300 g edible raw chicken, yielding 225 g cooked in the synthetic model. Two meal occurrences allocate 112.5 g cooked each, e.g. Monday dinner and Tuesday lunch, each plus its own 50 g edible avocado. Shopping demand is **300 g raw edible chicken + 100 g edible avocado**, not 600 g chicken from counting both cook event and leftovers. If an illustrative avocado edible fraction is 0.70, as-purchased requirement is 100/0.70 = 142.857... g; package rounding separate, not consumed nutrition. Cook batch ID, allocation ledger and date/approved storage window ensure no negative inventory or unsafe reuse; alternative fresh cook events if no refrigeration/equipment. Grocery aggregation canonical purchase concept/state/units, then household quantity and packaging rounding; household multiplier affects grocery quantities, not individual targets. Pantry deduction is optional and explicit, not presumed. Shopping list derives from final immutable batch graph; extra household portions never silently enter participant nutrient totals. Approved storage, reheating, allergen cross-contact and safety instructions are recipe dependencies; no arbitrary days-of-leftovers rule.

## 6. Independent research and algorithm decision

### 6.1 Evidence and limitations

- **Clinical/behaviour evidence:** [WHO Healthy Diet, 26 Jan 2026](https://www.who.int/news-room/fact-sheets/detail/healthy-diet) describes adequacy, balance, moderation and diversity; [SA food-based dietary guideline collection](https://www.sajcn.co.za/index.php/SAJCN/issue/view/111) gives local population context; [Food4Me RCT, Celis-Morales et al., PMID 27524815](https://pubmed.ncbi.nlm.nih.gov/27524815/) found internet-delivered personalised advice improved dietary behaviours relative to conventional advice; it did not establish added benefit from more phenotype/genotype information in that analysis. This does not validate the Four-Colour model as nutritional science or prove NewYou outcomes. Avoid collecting biomarkers/genotypes unless justified by approved purpose and safety. [FDA food allergy guidance](https://www.fda.gov/food/nutrition-food-labeling-and-critical-foods/food-allergies) illustrates label/cross-contact limitations; it is not South African labelling law. A qualified local reviewer must approve NewYou allergy handling and local regulatory interpretation.
- **Algorithm evidence:** Leung, Wanitprapha & Quinn (1995), [recipe-based diet-planning model](https://pubmed.ncbi.nlm.nih.gov/7547833/), optimised over recipes instead of arbitrary purchased foods; demonstrated one-week nutritional/cost/time modelling. [Brazilian workers' menu MILP study, 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10026400/) demonstrates combining nutrient, portion, variety/repetition, cost and local dish constraints. Institutional contexts and objectives differ from participant-level home meal planning; neither reports NewYou performance. [Recent diet optimisation and ML study](https://www.sciencedirect.com/science/article/pii/S0377221725004874) describes compatibility-aware meal design; no evidence here that generative AI is necessary. [OR-Tools CP-SAT](https://developers.google.com/optimization/cp/cp_solver/) documents integer model and distinct feasible, infeasible and unknown outcomes.
- **Industry examples:** [Eat This Much planning](https://www.eatthismuch.com/meal-planner/), [weekly guide](https://www.eatthismuch.com/how-to/) and [partner API](https://www.eatthismuch.com/partner-api) demonstrate targets, preferences, leftovers and curated recipe selection; standard partner retention conditions can conflict with permanent immutable purchase history. [Edamam Meal Planner API](https://developer.edamam.com/edamam-docs-meal-planner-api) accepts daily structure and nutrition constraints; [Recipe API](https://developer.edamam.com/edamam-docs-recipe-api) supports shopping aggregation. These are public features, not knowledge of proprietary algorithms. Commercial API latency, external privacy, licensing/retention, local food relevance, outages and clinical provenance require specific contracts. Do not call them with participant health data during generation.

### 6.2 Representative common workload (proposed benchmark, NOT measured)

Use the same synthetic catalogue and protocol fixture for all implementations: 120 approved recipe versions initially, 30 compatible candidates per slot before filtering on average, five valid portion variants each, three/four meals × seven days (21/28 slots); scale catalogue to 500 and 1,500 for sensitivity. Candidate variants share recipe IDs and nutrient profiles. Test strata broad preferences, exact allergies/exclusions, strict equipment/availability, scarce feasible cases, intentionally impossible cases and contradictory/stale authority. Generate scenarios with known planted witnesses and exact small cases; no assumption that each stratum must be clinically eligible. Same hard-constraint validator, objectives and candidate universe across methods. For 30 × 5 variants per slot, 150^28 possible unconstrained assignments is combinatorial; do not enumerate all weeks. Template constraints, forward checking and grouping dramatically reduce search but do not guarantee polynomial worst-case.

| Criterion | A: curated templates + deterministic slot filling | B: MILP / CP-SAT | C: hybrid bounded search (preferred) |
|---|---|---|---|
| Feasibility | Greedy choice can block later slots; template coverage limits | Can reason globally, may prove infeasibility; time limits still unknown | Filter, construct, repair/backtrack with forward bounds; complete validator; unknown if bounded exhaustion |
| Nutrition accuracy | Accurate only with same approved profiles + whole-plan validation | Same input/validator; precise solver cannot fix bad data | Same; independent Decimal validator prevents approximate or stale outputs |
| Variety / leftovers / budget | Manual templates or local rules; weak global tradeoffs | Strong joint objective and explicit batch/inventory constraints; complex model | Explicit batch links, diversity and local penalties plus bounded cross-day repair; good MVP balance |
| Preparation | Easy fixed workflow | Global objective can account for cook events and total time | Template structural guarantees + actual cooking time and equipment filters |
| Explainability | Highest local simplicity; hidden greedy failure possible | Need translate variables, binding constraints and tradeoffs | Rule reason codes, stable rank and selected repairs; no claim globally optimal |
| Repeatability | Stable ordering and versions | Solver version, integer scaling, threads, seed, limits; optimal solutions may tie | Stable integer scoring/order, node budget, versioned PRNG only if needed; replay basis |
| Worst-case latency | Bounded, low; high false-negative risk | NP-hard search; time/memory limits; native runtime packaging | Bounded deterministic work, not exhaustive; resource budgets and exception path |
| Editorial workload | High if complete templates multiply | Recipe/portion quality still essential, complex constraint mapping | Reusable recipes and small templates; coverage analysis rather than manual weeks |
| Deployment/maintenance | Pure Elixir, simplest | External/native library, CVEs, scheduler isolation, model and solver expertise | Pure Elixir initially, replaceable pure search boundary, no new dependency |

**Decision reversal gate:** run all against same fixture and exact small oracle; compare verified feasible success among cases known feasible, unknown/exhaustion rate, diversity/repetition, grocery waste, preparation burden, cost proxy, full validation, p95/p99, reproducibility, staff work. Proposed research threshold (not Product requirement): any hard invariant failure disqualifies an approach; if hybrid misses >1% of known feasible launch-supported cases or repeatedly violates approved operational latency/quality budgets after targeted improvement and solver solves them within envelope, investigate solver integration. If template-only meets same coverage and quality with lower complexity, choose it for narrow launch. The 1% threshold is a proposed escalation trigger, not accepted tolerance for unsafe or undelivered paid cases. Never hide no-plan cases in a latency statistic. A solver may be used first as an offline synthetic reference/oracle without production dependency. No remote health uploads.

### 6.3 Inputs and hard/soft semantics

| Input | Classification and handling |
|---|---|
| Current recipient/actor, purchase scope, right, consent, confirmation, safety evaluation/revision, product prerequisites | Required admission and delivery guards. Missing/stale/conflicting fails closed. Not raw optimiser variables. |
| Approved goal/pathway, current minimum necessary facts or derived targets | Required per protocol. Safety owns restrictions; Health owns facts; Plans uses approved protocol, no clinical override. No invented thresholds. |
| Allergies/intolerances and clinical contraindications | Hard exclusions/restrictions where approved. Unknown clinically material evidence follows Safety rules; unknown recipe allergen status cannot pass a relevant hard exclusion. Distinguish intolerance from allergy, hidden ingredients and cross-contact. No claim allergy-free solely because metadata absent. |
| Ethical/religious exclusions; explicit unavailable food/equipment | Hard when participant explicitly declares non-negotiable and product supports it. No silent relaxation; do not infer religious diet from faith or identity. Ask only required practical scope. |
| Dislikes, cuisine, favourite foods, preferred budget/cook time, variety, leftovers | Soft by default when genuinely flexible; explicitly non-negotiable constraints supported by governed configuration can be hard. Participant confirms meaning; qualified protocol decides allowed hard bounds and clinical restrictions. |
| Strict budget/equipment/availability | Can be hard if explicit, measurable and supported by current reliable data. Missing price/availability cannot prove a strict cap. Estimate cost transparently; don't promise retailer stock. |
| Household size | Optional grocery scaling only, not group medical prescription. One participant's plan. |
| Temperament/locale/unit | Optional presentation, or required product-specific assessment prerequisite if applicable; absent neutral version where permitted. Not a nutritional score input. Language and display toggles do not change meal quantities. |
| Raw clinical notes, irrelevant lab history, payer health, behavioural analytics, LLM suggestions, inferred demographics | Prohibited unless independently necessary and specifically authorised; raw private details not sent to search/queue/logs. No phenotype/genotype extras just to appear personalised. |

Targets: approved immutable protocol version supplies formula/input definitions, pathway eligibility reference, minimum/maximum energy, macros, any micronutrients/food-group/fibre constraints, portion limits, measurement basis, exact rounding and escalation triggers. Clinical reviewer determines which ranges are daily, per meal, rolling/week, upper or lower; the optimiser must not average away a hard daily limit. Weekly variety/coverage and average targets are useful only when approved. Energy/protein/macros alone do not establish adequate diet; include quality and nutrient coverage appropriate to approved pathway, handle incomplete data. No universal daily or meal allocation invented. Three slots/day (breakfast/lunch/dinner) or four slots/day (approved fourth meal/snack) produce 21/28 required occurrences; both supported, not fasting. Example mathematical allocation only: three slots weights (3,3,4)/10 versus four slots (3,3,3,1)/10. These are fictional solver test weights, not nutrition guidance or clinical thresholds. Real serving increments use practical approved units (whole egg, weighed portion, measured spoon, slice); allow adjustable side components only within recipe's reviewed bounds, not arbitrary multiplier on every ingredient. Avoid impossible 0.27 egg or tiny protein/fat combinations. Use component-level scaling rules when a recipe permits them.

### 6.4 Search and validation algorithm

Model a candidate as `(recipe_version, portion_variant, nutrient_vector, hard_tags, cook/serve mode, ingredients, prep/time/cost evidence, approved substitution version)`. A finite set of variants precomputed from realistic bounds is preferable to continuous arbitrary portion optimisation. For batch recipes distinguish cook decision from consumption decision. Hard constraints include exactly one candidate per required slot, valid portion, no exclusion, daily/weekly bounds as defined, batch inventory and storage, availability/equipment if hard; plus current dependencies. For MILP binary x[d,s,r,p], `Σ x = 1` per slot; daily nutrient totals `L[d,n] <= Σ x * v[r,p,n] <= U[d,n]`, weekly analogues, batch cook integer y with inventory conservation and no reuse beyond approved time. Cost and prep count cook events not leftovers. CP-SAT uses integer scaling; approximate nutrients must be conservatively bounded and independently validated. Nonlinear clinical calculations happen before search; not in solver objectives.

PROPOSED hybrid: choose approved template by product and confirmed practical preference; filter all hard-invalid variants; stable rank by explicitly versioned lexicographic goals (distance to approved desirable ranges, preference fit, repeated meal penalty, cooking effort, estimated cost, ingredient reuse). Do not let a huge preference weight overwhelm a hard constraint. Rank candidate by static suitability and dynamic week score; maintain partial nutrient/batch state and min/max achievable remainder to prune. Construct day/slot combinations, then optimise across week with bounded beam/backtracking and repair. Use deterministic work-unit budget (nodes expanded) as primary termination, wall-time/memory cap as operational guard. Adaptive widening within fixed versioned bounds, not silent relaxation. Stable tie-break recipe/variant IDs, day/slot ordering; if using variety seed persist stable seed and PRNG version, never depend on map iteration or current timestamp. Prefer deterministic no-randomness launch. Record solver/rule version and catalogue manifest, not sensitive debug dumps. A hard time kill yields unknown/retry or safe validated incumbent only if quality acceptance and authority allow; do not claim full reproducibility of a wall-clock-interrupted search without recording termination and chosen result. A search found no candidate in truncated top-K is NOT proof of infeasibility.

```text
# OWNER OPERATION: re-evaluate readiness (not a provider callback)
reevaluate(right_id, causation):
  actor = current_scoped_recipient_or_service_actor(causation)
  current = owner_interfaces.read_minimum_current_authority(actor, right_id)
  if not lawful_or_current(current): return durable_hold_or_invalidate(current)
  if current.safety is not positively eligible_for_this_pathway:
      return route_governed_non_delivery(current)   # not a Plans clinical decision
  if not current.preference_confirmation_matches_revision: return awaiting_confirmation
  if not product_prerequisites_complete(current): return awaiting_prerequisite
  deps = approved_protocol_template_catalogue_manifest(current)
  if deps unavailable: return typed_dependency_hold   # no fake eligibility change
  basis = freeze_minimum_inputs(current, deps, algorithm_version, seed_or_no_seed)
  # owner atomic admission; existing logical obligation may already be open/fulfilled
  request = Plans.admit_or_get_existing(right_id, purpose, basis, actor)
  schedule_due_work_durably(request.id)
  return authorised_status(request.id)

# PURE WORKER CALCULATION: no DB checkout during search
run_attempt(request_id):
  claim = Plans.claim_due_attempt(request_id, fenced_token, service_scope)
  if already_fulfilled_or_terminal(claim): return reconcile_without_new_delivery
  input = Plans.load_bounded_approved_basis_and_profiles(claim)
  release_database_connection()
  targets = approved_protocol.calculate_decimal(input.authorised_minimum_facts)
  validate_protocol_output_or_fail_closed(targets)
  slots = expand_approved_template(input.template, seven_days)
  candidates = {}
  for slot in slots:
      candidates[slot] = stable_sort(filter_exact_hard_requirements(
         approved_variants(slot, input.catalogue), input.constraints, targets))
      if truly_empty_over_complete_approved_universe(candidates[slot]):
          return Plans.record_proven_unfulfillable(claim, reason_code)
  result = bounded_search(slots, candidates, targets,
      day_and_week_bounds, batch_conservation, prep_availability,
      stable_objective_version, node_budget, seed)
  if result.proven_infeasible: return Plans.record_proven_unfulfillable(claim)
  if result.no_valid_candidate: return Plans.record_unknown_or_retry(claim)
  plan = expand_candidate_to_exact_ingredient_lines_and_cook_events(result)
  # Approved swaps are alternative variants, never unrestricted new ingredients.
  # A selected swap changes nutrient, allergen, storage, cost and shopping facts.
  plan = apply_only_approved_equivalences(plan, input.substitution_version)
  validate_all_meals_days_week_batch_inventory_and_dependencies(plan, targets, input)
  list = aggregate_unique_cook_events_and_fresh_servings(plan)
  assert shopping_quantities_reconcile_with_plan_allocations(plan, list)
  artifact = canonical_snapshot(plan, list, input, exact_selected_versions, reason_codes)
  # owner transaction checks token, current rights, Safety, consent, and content fence
  return Plans.finalise_if_current_and_entitled(claim, artifact)

# Validation is independent of search and handles every hard constraint.
# Any unexpected invariant error => no delivery, durable failure, scoped alert.
# A whole-meal swap changes slot choice; an ingredient swap creates/reuses
# an approved variant; both revalidate all affected meal/day/week and batch totals.
```

A proven infeasible result requires a complete relevant candidate universe and exhaustive proof (or a solver's valid infeasible result under the same complete model). Empty complete slot is a simple proof. If a candidate list is truncated, data incomplete, compute budget reached or dependency absent, report that precise typed condition instead. A timeout with an independently valid feasible incumbent can deliver only under the predefined quality rule; otherwise hold. Use deterministic explanation codes such as `matched_confirmed_no_fish`, `fits_approved_preparation_limit`, `used_existing_batch`, `not_selected_variety_tradeoff`; participant sees relevant reasons, not private clinical details in logs/support. Do not claim global optimality for bounded search. Record input revision, protocol, selected/available manifest, scores, tie policy, algorithm/release, seed and node budget, stop reason, exact validated result and content version. Never make reproducibility depend on current recipe lookup.

## 7. Proposed implementation architecture (research only)

### 7.1 Existing stack and package evidence

OBSERVED `mix.lock` at main: Ash **3.40.1**, AshPostgres **2.16.0**, AshOban **0.10.3**, Oban **2.24.2**, Phoenix **1.8.18**, LiveView **1.2.16**, Decimal **3.2.1**, Ecto SQL **3.14.0**, Postgrex **0.23.0**. `config/runtime.exs:106` `POOL_SIZE` defaults to 10. This is not a worker capacity measurement. Official exact-version references retrieved: [AshPostgres 2.16.0](https://ash-postgres.hexdocs.pm/2.16.0/), [AshOban 0.10.3](https://ash-oban.hexdocs.pm/0.10.3/AshOban.html), [Trigger](https://ash-oban.hexdocs.pm/0.10.3/AshOban.Trigger.html), [signals](https://ash-oban.hexdocs.pm/0.10.3/signals.html), [Oban Worker 2.24.2](https://oban.hexdocs.pm/2.24.2/Oban.Worker.html), [unique jobs](https://oban.hexdocs.pm/2.24.2/unique_jobs.html), [LiveView 1.2.16](https://phoenix-live-view.hexdocs.pm/Phoenix.LiveView.html). Exact Ash 3.40.1 and Decimal 3.2.1 hexdocs URL reads failed; use version-matched package source/usage rules before implementing DSL or transaction claims. No new dependency proposed and no claim these versions are latest stable or upgrade-required. Oban uniqueness addresses insertion deduplication, not authoritative fulfilment. AshOban triggers derive work from record state and support scoped context; use current code patterns rather than assume a particular scheduler cron or API makes work durable. LiveView subscribes when connected, reloads protected durable status and revalidates on subsequent actions.

### 7.2 Candidate ownership/resources/actions (not a schema freeze)

| Owner | Proposed durable concepts / code interfaces | Critical guard / identity |
|---|---|---|
| Health Records | Intake revision, observations; `save`, `confirm`, `correct`, `minimum_plan_inputs` | Participant actor, purpose, optimistic revision/immutability of evidence; no Safety decision |
| Privacy & Consent | Current purpose grant/withdrawal, `check_current` | Current scoped authority; withdrawal epoch; no raw data in job args |
| Safety & Eligibility | EligibilityEvaluation, CurrentAuthority and SafetyCase; `evaluate`, `current_for_plan`, `apply_impact` | Positive current permission; exact evidence/protocol revision; only owning authority overrides |
| Content & Media | Recipe/content/locale version; `submit_review`, `approve`, `publish`, `withdraw` | Risk-based clinical and locale approval, current publication, immutable version, withdrawal scope |
| Plans & Nutrition | ApprovedProtocolVersion, nutrient reference/profile versions, derived recipe profile; `approve_protocol`, `refresh_profile`, `eligible_candidates` | Versioned clinical approval; source rights/completeness; derived projection cannot publish recipe |
| Plans & Nutrition | GenerationObligation (may be an identity/fence rather than table), GenerationRequest, immutable InputBasis, Attempt | `reevaluate`, `admit`, `claim_attempt`, `record_failure`, `invalidate`, `finalise`, `recover`; unique logical obligation, only one open admitted request per initial right/purpose; monotone attempt token |
| Plans & Nutrition | PlanVersion, FulfilmentEvidence, CurrentUse metadata; `deliver`, `activate`, `pause`, `replace`, `withdraw`, `library` | One fulfilled version per request and initial obligation; one active ordinary plan per goal/scope; revalidate safety/consent/content/entitlement |
| Entitlements | Existing PlanRight + proposed consumption evidence/fence; `authorise_initial`, `record_fulfilment`, `current_access`, `apply_commercial_effect` | Exact right/recipient/component, unique initial fulfilment; restoration preserves history; no arbitrary `authorize?: false` exposed |
| Commerce | Existing purchase/allocated component/refund obligation; `request_governed_component_refund`, `reconcile` | Verified original allocation/claimant; exact refund obligation identity; no Plans monetary writes |
| Professional Care (later scope) | ReviewCase, scoped approval evidence | Active consented relationship, approved clinical authority, capacity; review is not Plan publication |
| Communications | Governed message intent/attempt | Notification does not define delivery; no sensitive email detail; exact template version |

Names indicative; use actual Ash domain interfaces, not generic resource write APIs. Actor (participant, scoped staff, delegated system worker) and purpose/causation explicit. A service actor limited to one obligation cannot grant itself access to another participant or bypass current policy. Only owning action may create `fulfilled` or consume. Store immutable snapshots privately, sensitive fields policy protected, no raw health facts in job args or telemetry. Separate scope for staff support vs clinical review; no Super Admin bypass. Recipe/editorial lifecycle: draft → review → approved → published → superseded/withdrawn; required language variants and clinical nutrition profile independently approved, withdrawal terminal for use, historical versions retained subject to lawful retention. Food import staging → reviewed/matched → approved/admitted → superseded/withdrawn, rejection/quarantine not selectable. Approval guard includes rights, state match, required nutrient completeness, allergen evidence, provenance and correct units; every material edit creates new version. No shared write across Content and Plans.

### 7.3 Race-safe finalisation and recovery

**Preferred design to prove:** shared PostgreSQL Repo, short owner-mediated finalisation transaction spanning the minimum required owner actions, with explicit lock/version fences for right, obligation, current authority and selected dependency versions. No long-running CPU work within it, no provider calls. The exact Ash transaction API, ability of the proposed owning interfaces to join it and lock order must be proven against the pinned stack and existing boundaries. Existing `grant_paid_plan/1` deliberately rejects entry inside a PlanRight transaction, so reuse its *pattern*, not the function as a transactional consumption API. A fresh owner `record_fulfilment` seam may be necessary. A read of Safety before writing is insufficient without an ordering fence against a concurrent Safety invalidation. Document deterministic lock order and ensure competing edits/withdrawals/reversals participate in the same version/locking contract. For broad recipe withdrawal prefer per-version fence or short ordered checks; avoid one global hot catalogue lock for all jobs; prove conflict semantics.

If atomic cross-owner finalisation cannot be achieved lawfully via Ash owner interfaces, use the existing durable consequence pattern with **inaccessible staged candidate** and a fenced handshake: record delivery intent and exact immutable candidate; reserve same right in Entitlements; revalidate current authority; finalise the exact consequence and release access only when both sides agree under a mutually fenced contract. Do not claim success at an intermediate step. Invariant: an irreversible consumption must never commit without the durable complete authorised participant deliverable; if sequential handshake cannot guarantee that under crashes or invalidation, do not ship it—return to shared atomic owner contract or explicit lawful reconciliation design. A compensating grant is not presumed legitimate. Current library query must check right/current privacy/safety policy; no partially available result. A late stale candidate must fail a compare-and-swap token and cannot reopen terminal request.

Suggested commit cuts: (1) authorised request + due obligation commit; (2) worker claim + lease/token commit; (3) bounded read outside long transaction; (4) pure compute/validation; (5) final owner-mediated atomic commit of complete immutable version, fulfilled request and initial consumption/access evidence; (6) post-commit notify and job acknowledgement. If commit (5) fails, all authoritative consequences roll back; retry same obligation. Crash after (5) before (6) reconciles to same version. A request admitted on old basis cannot finish after relevant newer Safety or consent change commits. If delivery wins the serialisation order just before new safety evidence, it was delivered under the then-current authority; later safety action pauses/restricts and initiates lawful replacement, not retroactive erasure or extra consumption. Delivery means **complete approved bilingual artifact durably available to the authorised recipient and finalised entitlement consequence**; not generation, activation, PDF export, notification or first view. Historical delivery does not equal current permission to follow/display it.

Oban worker args `{request_id}` or opaque obligation ID only; service scope resolved server-side. Prompt enqueue after commit and a scheduler/repair query over due durable open records with missing/exhausted jobs; indexed due time/state, bounded batches, no full-table scans. Candidate initial retry policy (engineering proposal): at most three transient automatic compute attempts within a bounded deadline/backoff, configurable, then durable operator exception. Distinguish repeatable invariant defect (alert immediately, no automatic repeat), proven infeasible (terminal), stale/invalidation (no retry same request), lost lease (recover if current), transient DB/network fault (backoff), bounded search exhaustion (controlled widen once within approved limits or hold), provider monetary ambiguity (Commerce reconciliation only). Do not apply generation retry counts to refund obligations. Jobs are at-least-once; unique business identities and state/lease fences protect the actual consequence. Alert retained until resolution, not disappear after Oban discard. Reconciliation may re-enqueue the same outstanding obligation, never invent another right.

### 7.4 Precompute and operations UI

Precompute on approved source/recipe/protocol release: nutrient vectors, realistic portion variants, candidate eligibility tags, matching indices, food group tags, known allergens/uncertainty, cost/availability timestamp, approved equivalences and immutable manifest. Per request load only applicable bounded candidate set, evaluate participant constraints and targets, search, validate whole plan, aggregate shopping. Do not precompute millions of participant-specific plans or read entire OFF export. SQL indices: exact source/release ID, canonical approved food/state and recipe version, publication and selected dependency reference, request due state and right identity, current plan lookup. Use existing Repo; no additional service/cache until evidence. Do not put mutable approval flags or eligibility in cache as authority; cache immutable versioned vectors only if measured benefit. Withdrawal removes candidate eligibility immediately and invalidates affected in-flight finalisation; old derived vectors may exist for lawful historical explanation but not current selection. Reverse dependency index to identify delivered plans affected; distinguish ordinary supersession vs safety withdrawal. Precompute invalidation and final gate must not rely on async PubSub notification alone.

Participant LiveView: durable Home next action, progress saved/resumable; status pending/review/preparing/available/exception with privacy-safe explanation; reload on mount/reconnect and on authorised PubSub signal. No client-supplied target, approval or paid status trusted. Staff Command Centre: content queue for unmatched data/approval gaps and withdrawn dependency, Plans queue for infeasibility/timeout/invariant error, Safety queue for review, Finance queue for pending qualified refund, Support sees minimal status without clinical details. Each work item points at owning obligation and authorised action; no universal task resource, no staff “force deliver” button. Audit transition, reason, opaque causation, timestamps and version IDs; avoid raw profile/health/food-exclusion details in metrics, queue payloads or notification. Restrict reproducibility trace to scoped reviewers. No production role provisioning prerequisite for synthetic development; real release requires applicable approvals.

## 8. Capacity and performance proof for a 1,000-person burst

### 8.1 Workload and capacity model

The handoff reports a benchmark of a four-column PostgreSQL projection; it is not plan generation. No local timings or query plans were accessible. `POOL_SIZE=10` in runtime config is neither ten CPU workers nor ten dedicated generation connections. A queue limit is not an isolated CPU or database reservation. PostgreSQL, web traffic, Oban schedulers/acknowledgements and other business actions share resources. Oban's [scaling guide](https://oban.hexdocs.pm/scaling.html) describes connection usage and queue concurrency trade-offs. Prove actual current topology.

Define t0 as the instant the final prerequisite becomes durably true, not worker start, and t_ready as the time the authorised complete version is durably accessible with entitlement consequence. Decompose `T_ready = T_admission/ack + T_queue + T_fetch + T_compute + T_finalize + T_visibility` (some stages overlap; measure timestamps rather than double count). Report HTTP acknowledgement latency separately; response can acknowledge pending, never falsely ready. Participant-visible readiness includes reconnect/reload path; notification delivery is separate. Exclude professional waits from automated cohort but report professional and missing-intake populations, durations and outcomes separately. Track every eligible arrival in denominator, including infeasible, timeout, invalidated, failures and censored waits; do not report only successful jobs. If a new safety fact invalidates a case, report it separately and explicitly explain denominator, not mark as a fast delivery.

Candidate SLO proposed by brief: at least 950 of 1,000 eligible cases delivered by 60s, average throughput ≥15.833/s, ignoring initial dispatch and ramp. With 2s startup/admission and 3s visibility/headroom, effective 55s compute window requires 17.27/s. An acceptance result also needs safety correctness; 950 invalid plans is zero success. Set foreground (checkout, sign-in, browsing) latency/error and pool-wait budgets with owner based on measured baseline; never trade protected operations for generation throughput.

Analytic illustrative steady throughput bound:

`R <= min(C_jobs / S_wall, C_CPU / S_CPU, B_DB / S_DB, R_commit, R_enqueue, R_bandwidth)`

where C_jobs = queue concurrency; S_wall = mean worker active service time excluding queue, C_CPU = effective cores reserved/available to compute after foreground/GC, S_CPU = CPU seconds per plan; B_DB = effective simultaneous DB connections available to generation, S_DB = sum of checkout-held time per plan. Other terms are observed shared bottlenecks. This is an upper bound, not measured capacity; variance, lock wait, BEAM reductions/GC, job polling and pool queueing lower real throughput. Concurrency beyond CPU or pool can make latency worse.

**Synthetic sensitivity** (not measured, assumes work arrives in one burst, 2s overhead, all cases succeed, uniform processing, no retries; effective throughput already includes CPU/DB limits):

| Simultaneous arrivals | At 8/s p95 / completion | At 20/s p95 / completion | At 40/s p95 / completion |
|---:|---:|---:|---:|
| 10 | 3.25 / 3.25 s | 2.50 / 2.50 s | 2.25 / 2.25 s |
| 100 | 13.88 / 14.50 s | 6.75 / 7.00 s | 4.38 / 4.50 s |
| 500 | 61.38 / 64.50 s | 25.75 / 27.00 s | 13.88 / 14.50 s |
| 1,000 | 120.75 / 127.00 s | 49.50 / 52.00 s | 25.75 / 27.00 s |
| 5,000 | 595.75 / 627.00 s | 239.50 / 252.00 s | 120.75 / 127.00 s |

Calculation: `2 + ceil(0.95*N)/R`, `2+N/R`; continuous approximation, not exact batch scheduling. For the central 20/s scenario illustrative p50/p95/p99 are 2.25/2.50/2.50s for 10; 4.5/6.75/6.95s for 100; 14.5/25.75/26.75s for 500; 27/49.5/51.5s for 1,000; 127/239.5/249.5s for 5,000. These are queue-rank estimates, not empirical percentile distributions. At 8/s only ~464 can finish in 60s; at 20/s up to ~1,160 if overhead and variance assumptions hold. A 5,000 burst need not meet the same SLO unless explicitly required, but must stay correct, bounded and recoverable with honest queue status.

| Sensitivity scenario | C_jobs / wall | CPU budget / CPU per plan | DB budget / DB hold per plan | Theoretical minimum ceiling | Consequence |
|---|---|---|---|---:|---|
| Constrained | 4 / 0.5s | 2 / 0.25s | 2 / 0.06s | 8/s | Fails 1k target even before overhead |
| Candidate | 8 / 0.4s | 4 / 0.20s | 3 / 0.08s | 20/s | Could meet; requires actual measurements/headroom |
| Faster compute | 8 / 0.2s | 4 / 0.10s | 3 / 0.05s | 40/s | Additional DB/commit/enqueue bottleneck may dominate |
| Heavy search tail | 8 / 1.0s | 4 / 0.65s | 3 / 0.08s | 6.15/s | Need algorithm/coverage improvements or measured capacity |

All input times/core/connection allocations above are invented engineering sensitivities, not benchmark data. If each job holds 0.4s of DB while computing instead of 0.08s, three effective DB connections cap throughput at 7.5/s: avoid that design. A 4-core host cannot necessarily devote four cores to search while also serving checkout and DB; use measured available CPU or separate DB host profile. If the architecture cannot meet 60s with native optimisation and vertical capacity, consider same-release worker separation under evidence and authority before separate solver service. No infrastructure preselection.

### 8.2 Recommended execution configuration and protection

Start with one generation queue and a small measured concurrency; test 2, 4, 8, 12 workers as configurable experiment, not a committed default. Distinct queue limits for checkout/payment/recovery, notifications and plan work; reserve foreground capacity by capping total background demand, keeping transactions short, observing pool wait and scaling admission/worker limits. Queue separation alone does not reserve connections; prove no starvation with same Repo. For 10 pool connections, measure 2–3 effective generation DB connections versus competing demand, not hardcoded pool partition. Consider backpressure by reducing worker concurrency, controlled enqueue batches and scheduling due work; acknowledged paid obligations never silently dropped. Bound per-request candidate count, node expansions, memory, wall time and retries; index due work and use deterministic chunking/fair scheduling so rare expensive constraints do not monopolise workers. Keep CPU work in ordinary BEAM processes; no blocking native NIF. Monitor mailbox, scheduler run queues, reductions and GC; no speculative ETS or Redis. Precomputed profiles shrink DB fan-in; compare per-request recompute in benchmark and quantify profile build/publish latency separately.

### 8.3 Reproducible non-production proof matrix (ARC-326/327)

Use synthetic fixtures only; no production load tests or actual money/provider dispatch. Pin git SHA, lockfile, PostgreSQL/OTP/Elixir versions, catalogue manifest, algorithm/protocol/config/seed, topology (app/DB host, CPU/RAM/disk/network/schedulers), dataset distribution, queue/pool config and load-generator headroom. Version scenario generator and output evidence. Compare template-only, hybrid and optional offline solver on same scenarios. Test known witnesses and infeasible exact cases; stratify sparse cases rather than generating uniformly random unrealistic foods. Record available hardware and constrained/reference operating profiles. Do not manufacture runtime-only proof fields now.

| Proof class | Scenario / metric | Pass or investigation criterion |
|---|---|---|
| Pure arithmetic/property | Nutrient mapping, missing vs zero, decimal conversion, portion increments, yield and shopping conservation; generated cases with seeds/shrinks | Exact fixture and independent golden reference; no hard invariant violation; rounding/display cannot change authoritative result |
| Algorithm component | 120/500/1500 recipes, 21/28 slots, 5 variants, known-feasible and proven-infeasible sets, difficult allergies/availability | Validator accepts all delivered candidates; no false infeasible; separately quantify bounded unknown; no hard relaxation; deterministic replay with fixed budget |
| DB component | Approved profile lookup, plan library, due work, selected dependency lookup and finalisation, cold/warm caches, realistic cardinality and skew | EXPLAIN ANALYZE/BUFFERS in disposable environment; bounded rows and locks, no peak full-table scan; compare per-request joins vs precompute |
| Burst end-to-end | 10/100/500/1000/5000 arrivals with 0/10/30% duplicate transport retries as scenario; mixed three/four slots | Candidate 95% of 1k eligible complete in 60s; report throughput and all outcomes; one initial plan/consequence per right, no duplicate charge; at 5k safe backlog and recovery |
| Foreground interference | Concurrent synthetic checkout/verification/status/browse and scheduled communications at production-like mix (derive actual mix or document synthetic assumption) | Report p50/p95/p99, error and pool-wait vs baseline; no starvation; agreed foreground budget met; no weakened safety |
| Deterministic concurrency | Barriers for finalise vs consent withdrawal, safety edit, recipe withdrawal, refund/reversal, duplicate attempt, 14-day choice vs timer, stale lease | Lawful serialisation; at most one final effect; no stale access; historical evidence intact; no partial plan |
| Recovery | Kill worker/node before admission commit, after request commit before enqueue, after claim, during compute, during finalise, after commit before ack; exhaust jobs and restart | Durable request rediscovered, stale token rejected, success reconciled, alert remains on exhausted failure; no double consequence |
| Stress/spike/soak | Saturate to measured breakpoint; sustained mixed load, cold restart, backlog drain, repeated publication/withdrawal and duplicate storms | Bound memory/GC/pool waits/CPU, no corruption, honest pending UI; report safe envelope, degradation and recovery time |
| Security/privacy | Another user/payer, staff without scope, revoked session/consent, job actor spoof, exported/withdrawn plan, sensitive logs | Deny bypass; no health leakage; exact access checks on reconnect; historical retention/deletion separately verified |
| UI/operational | Browser refresh during pending, EN/AF and unit toggle, screen-reader/error recovery, staff exception and safe action | Same durable status/plan, no regen on toggle, approved language versions, no clinical/financial authority in UI |

Instrument admission latency, queue age, attempts, candidate counts before/after filter, node expansions, compute wall and CPU time, result reason, Decimal validation and shopping duration, fetch/finalisation/commit/pool-wait distributions, end-to-end ready timestamp, throughput per second, p50/p95/p99 incl censored counts, scheduler/run queue, memory high-water, process heap/GC, DB CPU/I/O/lock waits, error rate, worker failures/duplicate rates, foreground latency, alert age, backlog recovery. Use opaque IDs and aggregated labels, avoid high-cardinality personal or medical tags. Compare measurements under identical resource envelopes, run repeated seeds and trials with cold/warm state documented, report variability and load-generator utilisation. Separate diagnostic baseline, regression threshold and approved acceptance budget. Use ExUnit deterministic and property tests (StreamData if existing compatible dependency and justified), real PostgreSQL concurrency with independent connections, disposable migration proof; later load harness (e.g. k6 or native script) is a JIT tool choice, not new product dependency.

## 9. End-to-end participant and operations walkthroughs

These are synthetic narratives and illustrative UI semantics, not approved copy or clinical decisions.

### 9.1 Eligible purchaser with ordinary preferences

A participant purchases a standalone Plan. Commerce verifies the accepted purchase and source, Entitlements grants the exact Plan component. She chooses a supported health goal, confirms relevant intake and preferences: no fish as a non-negotiable preference, familiar cuisine and quick preparation as flexible preferences, access to stove and fridge, two-person household grocery scaling. Safety returns current positive eligibility under approved protocol; no assessment required for this product. Confirmed revision is persisted. Plans reevaluates current gates and creates one open initial request; she can close her browser. Worker loads approved recipe variants excluding fish, prioritises practical meals, allocates three or four slots per approved preference/structure, validates day/week, and aggregates cook events and groceries. The delivered artifact records exact target/rule/profile/content versions, selection reasons, and neutral presentation. One initial right consumption evidence and one plan version commit together. Home reconnect shows the same purchased plan; she can review or activate. Unit/language toggles change display only. Staff sees completed obligation and diagnostic metrics, not unrestricted health data.

### 9.2 Paid participant awaiting professional review

Verified Plan right is held, intake records evidence, Safety returns `professional_review_required`. No automated personalised plan, no candidate generation or false countdown. Participant sees review required and governed next steps, can leave and return; the same right is not reusable, consumed, expired or silently converted. Staff sees Safety-owned review exception; only an authorised review pathway may adjudicate. FP-004 does not itself enable a full paid practitioner service. If a review later permits a supported pathway, fresh Safety permission and other current gates reevaluate the same right. If final governed outcome cannot fulfil, Commerce creates original allocated refund, Entitlements ends that component once qualified, separate assessment persists. Technical reviewer/capacity delays are not automatically a final safety denial.

### 9.3 Positive eligibility but hard constraints cannot be met

She is clinically eligible but explicitly requires no ingredients in a particular group, a supported equipment restriction, and several other hard exclusions. The complete approved candidate set for one required slot is empty. Plans records `unfulfillable` proof (manifest, slot, exclusion reason class, not raw medical detail); no silent relaxation, no General Wellness substitution, no referral simply because the engine lacks recipes. Participant sees that no suitable complete plan could be prepared and that the issue requires attention. Staff Plans catalogue queue identifies the coverage gap and required review; Content may approve new recipes, but cannot override allergy or Safety. Right stays unconsumed. Exact customer remedy (refund, retention, timebound alternate or other lawful option) remains UPD-005; no automated promise invented. If a bounded search merely timed out, record unknown/open retry, not proven no-menu. If a later lawful new attempt is permitted, use fresh basis/new request, same valid unused right; terminal prior request remains historical.

### 9.4 Crash and safety change

Worker A validates candidate, then crashes before final transaction: durable open request and attempt lease remain. Scheduler rediscovers due work; worker B claims a new token and revalidates current right/consent/safety/dependencies. Worker A's late result cannot finalise. If crash instead occurs after successful commit and before acknowledgement, retry reads fulfilled request, exact delivered version and entitlement evidence, acknowledges without creating another plan. Participant sees durable preparing or available truth upon reconnect; staff sees the failed attempt and reconciled outcome, not two paid deliveries.

If new safety-relevant evidence commits while B calculates, Health records revision and Safety invalidates/reassesses current authority. Finalisation must lose the race if new authority committed first; discard inaccessible candidate, mark invalidated, do not consume. Staff Safety queue and participant safe pending guidance reflect current outcome. If delivery committed first under valid authority, later safety change pauses or withdraws affected plan and offers a safe replacement where permitted without a new right; original history remains subject to Privacy. The order must be proven with controlled real DB interleavings, not timing guesses.

## 10. Changes after delivery and unresolved decisions

| Trigger | Authority / lineage | Entitlement |
|---|---|---|
| Defect correction | Plans/Content diagnose incorrect delivered artifact; minor editorial correction recorded, material creates linked replacement; approved versions and provenance; notify as applicable | No new charge/consumption for promised correction (DEC-037, §21D.13) |
| Safety pause / withdrawal | Safety/Content reason determines affected plan current-use status; revalidate before resume, replace safely where possible; immutable original | No new entitlement consumption for safety replacement; access subject to current rules |
| Later preference change | Participant request is not defect; after delivery, new plan/personalisation only with new purchase or qualifying right; permitted substitutions already in existing plan can be followed under its approved rules without rewriting snapshot | DEC-038; do not promise free regenerations; approved alternatives not a new arbitrary plan |
| Progress-driven adjustment | Later FP-010 approved review window, check-in, sufficient trend/adherence and current Safety; outcome may be unchanged, adjusted or escalation; linked version | Qualifying review right; no-change counts, no indefinite accumulation; not MVP |
| Included digital assessment materially differs | DEC-036 conditional one complimentary regeneration within 90 days where plan included assessment credit; current clinical authority still wins; temperament changes behavioural presentation only | Track specific one-time complimentary right/lineage; no assumption of changed nutrition targets |
| In-flight preference change before delivery | Working HSP §12 / UPD-008; safety edits invalidate; cosmetic changes not nutritional; material non-safety change/cancellation remedy requires governing boundary | Preserve right while unresolved, no automatic consumption, new charge, refund or free restart invented |

**Smallest decision set to take to founder / qualified nutrition authority, at the appropriate gate:**

1. **Clinical protocol (OQ-010 / relevant FP-004 clinical gates).** Confirm allowed pathways, positive eligibility inputs/freshness, target formula/version, daily versus weekly nutrient limits, quality/adequacy checks, approved serving increments, equivalence tolerances, allergen/intolerance and cross-contact policy, preparation/storage constraints, when participant-facing numbers may be shown. These are reviewer decisions; no clinical numbers set by this report. Existing three/four meal and no ordinary fasting rules are not questions.
2. **Catalogue-unfulfillable remedy (UPD-005).** For otherwise eligible participant whose supported hard constraints cannot be met, what customer right and closure/remedy apply? Distinguish genuine inability from technical outage and a voluntary later edit. Do not re-ask settled DEC-299/308 Safety outcomes or single 14-day window. Record narrow Product/Commerce/Entitlements law only for missing customer promise. Also resolve relevant UPD-008 pre-delivery material edit/cancellation semantics if supported in first slice; do not invent a free restart policy.
3. **Launch coverage / source rights.** Agree which dietary exclusions, practical non-negotiables, local food types and cost/availability promises are actually supported; qualified reviewer approves source matching, numeric coverage and curated recipes. Secure SAMRC/FAO/OFF rights or omit affected sources. Decide approved energy basis and source precedence within protocol. No need to decide exact tables or number of recipes now.
4. **Operational acceptance.** Confirm confirmation/automatic start UX and candidate 60s automated SLO (not currently proven), foreground protection budget and supported waiting communication; exact semantics of communicating the General Wellness choice and deadline boundary to implement the locked 14-day rule. Approval/publication/translation and withdrawal workflows needed for pilot. These are operational/JIT choices unless they change durable promise. Do not prematurely resolve future paid professional SLA, membership in-flight expiry or later monthly thresholds unless the slice actually needs them.

Retention/deletion categories and scope-specific lawful processing require existing Privacy/expert gates (UPD-004); exact resource representation, indices, lock order, search scoring and retry strategy are JIT engineering choices, not founder questions by default. Ordinary dependency supersession can use class-specific policy: proposal pin valid predecessor for ordinary non-safety supersession if current-use policy permits; block withdrawn/restricted or stale safety dependencies, re-evaluate selected versions at finalisation. Do not encode a universal supersession policy without proving authority. The proposal to require a participant confirmation before auto-start is a research choice, not already mandated law.

## 11. Phased delivery and evidence order

No dispatch or implementation now. When governed dependencies clear:

| Phase | Scope | Evidence / exit |
|---|---|---|
| Research reconciliation | Obtain actual local handoff, source inventory, architecture proposal, benchmark SQL/plans, prototype and datasets; compare current main and exact local branch without modifying either | Hash/version/source manifest, rights matrix, reproduce counts and queries in disposable environment, inspect exact maps/tests/migrations and current Ash usage rules; resolve research gaps |
| FP-004 preparation | Positive eligibility, health facts, consent, current authority and Safety impact; respect WELL-23 dependency | Approved clinical gates or bounded synthetic protocol; deterministic safety cases and stale authority proof; current permission separate from commercial right |
| FP-005 preparation | Narrow governed clinical/catalogue-remedy and preference-edit decisions; recipe data/profile and bilingual content contracts; define readiness and fulfilment seam | Scope-appropriate Feature/JIT/proof classification, accepted requirements and Ready tickets only; no speculative full platform build |
| First proof | Synthetic deterministic source→recipe→portion→week→shopping validator, compare template and hybrid on common workload, exact small oracle | Golden fixture, known witness/infeasible/unknown distinctions, explainability, independent validation, measured performance in declared environment |
| Integrated slice | Existing Commerce→Entitlements qualified fixture, owner readiness, durable attempt, atomic delivery/consumption, safe purchased library | Duplicate/retry/race/crash/reversal/consent/withdrawal proof, migrations, no partial delivery; provider and production scope separately gated |
| Catalogue/operations | Versioned approved sources, bilingual recipes, coverage audit, correction/withdrawal, exception/choice/refund handling and observability | Clinical and rights approvals, accurate labels/state/yield, support scope, complete catalogue coverage evidence; no demo approval promotion |
| Capacity and pilot readiness | ARC-326 executable proof with burst/foreground and failure; FP-006 controlled operations, actual provider/legal/privacy/clinical release approvals | Versioned results, safe envelope, runbook and rollback/recovery, real paid pilot only after all applicable gates |
| Later | FP-010 adjustment, eligible practitioner workflows, expanded recipes and only measured solver/infra escalation | Reuse same authority/version contracts; resolve later product gates when needed |

**Proof priorities:** safety and entitlement invariants first (HIGH consequence); then nutrient correctness and coverage; then useful participant plan; then speed. A fast wrong plan is worse than a bounded refusal. The easiest scalable architecture is a correct small catalogue, bounded deterministic compute, short transactions, and reliable owner lifecycles. Improve catalogue and algorithm based on recorded failure modes before adding infrastructure.

## 12. Evidence completeness and next verification

### Directly verified in this session

- Live main SHA, current documentation routers, selected routed Product and Decision sections, Domain Map Plans/Content sections, FP-004/005 Roadmap, ARC-326/327 and working HSP contract excerpts including §§9–13 and material delta rows UPD-007/008; repository reconnaissance, ticket-implement and ash-framework skills.
- Plane WELL-24/25 state and dependency relationships (no changes).
- Selected current Commerce/Entitlements source declarations, PlanRight complete resource, unique-index migration locator, test declarations, lockfile versions and pool default; capability maps for hosted evidence, offers, synthetic payments, refunds and disputes.
- Public primary/official sources on FDC data types, INFOODS, SAFOODS restrictions, OFF licensing, recipe optimisation, industry APIs, nutrition guidance and selected version-matched framework documentation.
- Arithmetic and capacity model calculated from supplied/synthetic assumptions, not runtime tests.

### Not verified / material research limitations

- Original `/plan-generation-research-handoff.md` filesystem bytes and all six local linked artifacts (inventory, architecture proposal, measurements, query plans, admin decisions, HTML prototype), downloaded USDA/OFF/FAO files, their releases/hashes/actual counts/ID discrepancy/barcode scope, local layout branch HEAD/dirty diff and exact benchmark timings. The user-pasted handoff is complete as presented; cannot independently assert it equals the inaccessible file. Local data never uploaded. Request a local read-only bundle or attach files for a second evidence pass; do not substitute the old project uploads for them.
- Current repository complete tree scan for separate Plan fulfilment evidence, all payment/refund/dispute action bodies and migration/test proof, full current supporting authority reads, all generated repository Ash reference files and pinned Ash/Decimal package API source. No tests or CI executed, no production data/provider operations. Source search sometimes returned earlier indexed main; exact pinned source excerpts used when available.
- Clinical approval, final rights/attribution for downloaded artifacts and SAFOODS permission, availability/formulation of actual South African foods, approved protocol targets, real catalogue coverage and cost data, genuine provider-stage release scope, legal/privacy/retention decisions and actual performance. Clinical research and industry examples do not prove local treatment effectiveness or commercial readiness.

**Bottom line:** recommend the hybrid model as the preferred research direction, not a frozen design or release certification. The material uncertainty is not whether millions of foods can fit into PostgreSQL; it is whether a small approved local catalogue can reliably produce a useful, complete and safe plan under each supported case, and whether one paid obligation can be fulfilled exactly once across concurrent changes and failures. Prove that before expanding.
