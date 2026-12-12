# NewYou · From verified intake to a delivered week

12 December 2026 · Architecture and planning handoff · [21 dependency-ordered ticket drafts](backend-ticket-drafts.csv)

**Start with a protected health fact and its correction.** First prove that the intended participant can resume one bilingual intake, that a conflicting revision cannot overwrite it, and that withdrawal prevents further use. Then prove one current eligibility outcome before allowing a paid right to enter generation. Keep nutrition central to the experience. A dependency on assessment provenance in the delivery roadmap does not make assessment purchase a universal prerequisite for participants.

## What can move now

The next planning task is to reconcile the existing FP-004 intake and eligibility evidence with the current owner interfaces. Ask the clinical, privacy and content authorities for the exact scoped decision matrix, approved notices, urgent EN/AF material and rules for freshness, conflicting evidence and impact. Use synthetic identities and fixtures for permitted development. Do not wait for production staff assignments or invent clinical thresholds.

The next official delivery step is upstream. On inspection [WELL-21](https://app.plane.so/symphony-development/browse/WELL-21) was Done. [WELL-22](https://app.plane.so/symphony-development/browse/WELL-22) was Backlog with linked predecessors 21 and 276 Done and [259](https://app.plane.so/symphony-development/browse/WELL-259) Blocked. The outstanding item concerns Paystack dispute qualification and integrated correction proof. Its explicit operation boundary remains in force. No provider operations were attempted. WELL-291 was Done.

| Plane gate | Observed constraint | Consequence |
|---|---|---|
| [WELL-23](https://app.plane.so/symphony-development/browse/WELL-23) · FP-003 | Backlog, blocked by 22 | Preserve the accepted declaration, synthetic assessment and governed paid activation sequence. The private Stillgarden review is research evidence only. |
| [WELL-24](https://app.plane.so/symphony-development/browse/WELL-24) · FP-004 | Backlog, blocked by 23 | Review H1–H8 against the formal decomposition. Obtain branch-specific authority before dispatch. |
| [WELL-25](https://app.plane.so/symphony-development/browse/WELL-25) · FP-005 | Backlog, blocked by 24 | N1–N4 and P1–P9 describe proposed work after the preceding gates. Resolving a draft dependency never closes a Plane gate. |
| [WELL-26](https://app.plane.so/symphony-development/browse/WELL-26) · FP-006 | Backlog, downstream of 25 | Controlled operations and pilot release remain separate. |

Both delivery gates require their feature-pack workflow before detailed implementation tickets are created. The CSV contains local planning IDs, proposed acceptance checks and evidence references. Do not bulk-import it. Match each row to the approved slice, recheck duplicates and dependencies in Plane, and file only the next eligible work. A fresh implementation requires Ready. The existing FP-004 experiment IDs are references, never proposed production ticket numbers.

## Existing code and the missing boundaries

Verified remote [main](https://github.com/Carpe-Diem-Media/NewYou/tree/3e055ffaf90510a631525fe3d1eeed1a83001e61) at `3e055ffaf90510a631525fe3d1eeed1a83001e61`. The layout checkout is `21a2c97ad76fb213a10a7adc05a492b7666411b7`. Governance and delivery documents matched. Commerce code differs, so use main for integration. The prototypes are interaction examples, with synthetic data and browser-only state.

| Responsibility | Reuse on main | Missing production behaviour or proposed resource |
|---|---|---|
| Identity & Access / Privacy & Consent | Canonical session checks and the protected mutation pattern in `lib/new_you/privacy.ex`. The P8-17 authority is a proof fixture. | Current subject, source, role, relationship and independent processing purposes. Do not repurpose fixture consent. |
| Health Records | No registered Health domain in `config/config.exs`. | Proposed Intake, FactRevision and Confirmation. Separate capture, correction, verification and purpose. Health can report completeness only. |
| Safety & Eligibility | The local lab demonstrates closed synthetic outcomes. | Proposed ProtocolVersion, EligibilityEvaluation, SafetyImpact and Case. Preserve current decision lineage and a guard against obsolete positive decisions. |
| Temperament | `NewYou.Temperament.AssessmentDeliveryEvidence` is a narrow existing seam. | Use the authorised profile reference where applicable. An explicit display choice takes precedence within safe limits. No profile still supports ordinary guidance. |
| Content & Media / Plans & Nutrition | Existing content helpers do not constitute a governed recipe library. Neither domain is registered on main. | Content owns editorial recipe versions, instructions, bilingual releases and withdrawal. Proposed Plans resources own nutrient-bearing food revisions, permitted portions, calculations, equivalence and the selected references. Confirm the food boundary in FP-005. |
| Commerce / Entitlements | `grant_paid_plan/1` takes a committed consequence ID, rejects an existing transaction and derives the paid source. `plan_rights/1` scopes a read to the recipient. | A grant and a participant read cannot consume a right. Add an owner-controlled first-fulfilment operation and check it during every new admission. |
| Plans & Nutrition | No durable generator or delivered plan in the registered domains. | Separate GenerationRequest, Attempt, PlanVersion and current-use state. A revision of a delivered plan is linked, never an overwrite. |
| Habits, Journals & Progress / Professional Care | Prototype only for these workflows. | Basic feedback belongs to FP-005. Protect the separate journal, care relationship and review lifecycle. No universal admin read. |
| Audit, Communications, Analytics | Existing Ash domains and `MessageIntent` trigger pattern. | Scope evidence, notifications and analytics separately. A delivery event cannot grant access. Storage consent cannot authorise analytics. |

## Health and safety contracts

1. **Collect progressively.** Keep registration minimal. For personalised onboarding use Product §21C.2, including full date of birth at that stage, measurements, desired outcome and weight-change history, safety screening, activity, meal pattern, hunger, energy and sleep. Introduce conditional fields only when applicable. Preserve distinct allergies, intolerances, religious and ethical exclusions, dislikes and explicit never-eat choices. Lab integration stays out of the first slice.
2. **Record and confirm.** Resolve the recipient from trusted identity and relationships. Bind each command to the approved purpose, revision and replay key. Store source, verification, units, effective time and recording time. A correction links to prior evidence. A stale editor must reload a conflict. Resume at the first outstanding requirement. A translation change cannot alter stored facts or count as a new confirmation.
Withdrawal stops processing for the affected purpose. It does not by itself cancel the right or delete past plans. After storage withdrawal, restrict access where no independent lawful basis permits use. Account deletion follows its own lifecycle (Product §21R.3).

3. **Decide against current inputs.** Bind subject, intake revision, purpose decisions, safety protocol and relevant versions. A relevant change invalidates old permission before asynchronous work resumes. A dependency outage is an unavailable decision, never a fabricated clinical result. Route urgent guidance independently of a routine form submission.
4. **Protect later use.** Recheck at admission, delivery and activation. A governed high-risk change pauses affected plans and blocks adjustments. Keep marked history visible where authorised. Re-evaluate before clearance, replacement or restriction. Professional Care controls its relationship and records. Safety controls the eligibility consequence.

| Current outcome | Permitted next action | Paid component |
|---|---|---|
| `insufficient_information` | Request the specific missing information and re-evaluate | Held. Incompleteness alone does not expire it. |
| `professional_review_required` | Route for governed review, without activating a paid service | Held while pending. Recheck the same right on authorisation. |
| `general_wellness_only` | Offer approved general guidance and communicate the retain-or-refund choice | One 14-day window from communication. Retain explicitly or refund the original component allocation on request or timeout. Preserve assessment rights. |
| `eligible_automated` | Check the other prerequisites and catalogue feasibility | Consume once on successful delivery. Technical failure preserves the right. |

OQ-005 and OQ-008 gate FP-004. OQ-009 and OQ-029 concern release retention. OQ-007 applies if laboratory scope enters. OQ-033 does not prevent routing a professional-review result. For FP-005 distinguish OQ-010 and OQ-013 from the publication operations release gate OQ-016.

## Evidence to reuse without promoting the lab

Inspected the local experiment checkout `fp004-lab/integration` at `5030b101816f88e9294333c8d130f42c510319cb`. All nine Plane items below were In Review. The 12 December WELL-24 note explicitly excludes official delivery receipts. No experimental tests were rerun for this planning handoff.

| Prior work | Carry forward | Still needed |
|---|---|---|
| WELL-296, 297 | Assertion replay, conditional intake, conflict and resume tests | Real scoped subject and approved bilingual notices. The lab’s birth marker is not a date. |
| WELL-298, 299, 300, 302 | Withdrawal, recovery, disposition, suppression and one-use release races | Real purpose grants, retention classes, lawful holds and domain-specific release checks. |
| WELL-301, 304 | Protocol withdrawal races and recovery of audit obligations | A subject-bound decision, current-basis comparison and approved freshness and impact rules. Fixed labels a–d prove no clinical result. |
| WELL-305 | Read-only observation of a synthetic right and retry after dropping conflicting locks | Current recipient and original purchase binding, protected fulfilment, financial correction and real lifecycle authority. |

Preserve the specific gaps on WELL-24. VS-01-T03 and VS-02-T02/T03 need approved content and safety inputs. VS-03-T01 requires the subject-bound basis and freshness oracle. VS-06-T04 requires separate Analytics authority and suppression. Reuse test ideas from `test/support/fp004_lab/{intake,protocol,held_right}.ex` and `test/fp004_lab/`. Do not merge the experimental checkout into production.

## Generation and delivery

**Admit once.** Verified payment, established recipient binding, intake confirmation and review changes can arrive in any order. Each can ask Plans to reconsider readiness. Check the exact unconsumed component, identity, processing permissions, current eligibility, required profile evidence where applicable, confirmed input revision, supported constraints and available approved versions. Return precise waiting or blocked reasons. Do not transfer a payer’s access to the participant record.

**Compute outside locks.** Commit an open request, its immutable input basis and recoverable work together. Uniqueness must protect the logical request across duplicate events. A new job is an attempt with a fenced claim. Do not include raw health data in job arguments. Read a bounded catalogue of approved nutrient profiles, filter hard constraints, rank practical preferences, test permitted increments, search across all seven days and retain the algorithm version, ordering and seed if used. A worker that loses its claim cannot commit. Separate cancellation, invalidated basis, proven lack of support, budget exhaustion and technical failure.

**Validate independently.** Recalculate from exact food and recipe revisions, edible quantities, preparation and yield. Retain original source readings and approved conversion rules. Round at the governed stage. Use a single underlying energy value for the default kJ and optional kcal views. Enforce each mandatory meal, day and week rule separately. Validate shopping, cooking events, leftovers, alternatives and language completeness. The prototype shares a checker and uses illustrative portions. Its values and search limits are not approved inputs.

**Publish once.** In a short transaction re-read the current subject, grant, purpose, safety, content, confirmed revision and winning attempt. Define delivery evidence as the governed moment when the complete purchased version becomes available to its authorised recipient. Verify that definition against the final contract before coding. Record the snapshot, library availability, fulfilment evidence and request outcome together. Keep delivery distinct from subsequent activation and notification. Protect a single ordinary active plan for the same goal and product scope. A crash after commit must resolve to the existing version. Later safety correction must not charge again.

**Preferred fulfilment design.** Use an Entitlements-owned first-fulfilment receipt with a unique original component right and unique delivery identity. The existing `PlanRight` state constraint admits `held_unconsumed`, `suspended` and `ended`. A receipt works only if new admission, scoped rights reads, correction and replay all derive effective availability under the same owner protection. Otherwise prefer an explicit consumed transition with corresponding constraint migration. Do not equate `ended` with successful use. Reconcile refunds and disputes with the current commercial owner. Preserve the independent assessment component.

**Protect against races.** Agree one cross-owner locking order with existing grant, refund and dispute paths. Recheck after any wait. The lab’s held-right observer demonstrates why an Identity lock cannot be kept across a conflicting purchase wait. Accept only one concurrent terminal result and reject a stale finaliser. Run controlled two-session tests around the real owner interfaces, including withdrawal during generation and concurrent first delivery versus refund.

## Framework choices

| Choice | Application |
|---|---|
| Use existing Ash 3.40.1 and AshPostgres 2.16.0 | Resource actions, scoped policies and owner interfaces for reads and writes. Use identities backed by database constraints and short `Ash.transact/3` boundaries in the shared Repo. Keep search in pure Elixir. Controllers and workers never write business tables directly. |
| Prefer installed AshOban 0.10.3 | Evaluate a request trigger plus recovery scan from durable state. Compare with the existing Communications intent pattern. Confirm commit coupling, claim expiry and retry behaviour in focused proof. Job uniqueness cannot enforce one delivered plan. |
| Use selectively | AshStateMachine 0.3.1 for meaningful transitions with explicit guards. AshCloak 0.5.0 where the approved protection model requires it. Neither handles purpose permissions or retention by itself. |
| Defer Signals and Temporal Resources | A signal may wake a consumer, but delivery correctness needs durable owner checks and recovery. Explicit fact revisions and pinned plan versions cover the present historical need. Revisit an extension only for a demonstrated gap. |
| Defer additional infrastructure | No new Repo, cache authority, external solver, AI generator or microservice. Only introduce a solver if benchmarked coverage or latency warrants it. |

Sources inspected include `mix.lock`, installed Ash source at `deps/ash/lib/ash.ex:4760`, `lib/new_you/communications/message_intent.ex:72`, `lib/new_you/entitlements.ex:176` and `:489`, `lib/new_you/entitlements/plan_right.ex`, the WELL-189 plan-right migration, `test/new_you/privacy/purpose_authority_test.exs` and the privacy and synthetic commerce knowledge maps. Version-specific HexDocs were inaccessible in this session. No new package or unverified API is required by this proposal.

## What the prototype maps to

| Experience | First governed home | Important difference |
|---|---|---|
| Q1–20 operator workspaces | Existing identity, owner read models and FP-006 operations | Roles filter navigation. Every protected action independently checks current rights and scope. |
| Q21–51 and Q69–85 food, recipes and protocol tools | FP-005 governed content and nutrition inputs | Separate scientific evidence from editorial publication and calculation approval. Advanced imports, bulk work, simulations and ranking are not all entry criteria. |
| Q52–68 plan operations | FP-005 generation, immutable library and recovery | Admin inspection uses scoped, minimised data. Replay must be isolated from delivery. |
| Q86–89 Today and profile | FP-004 facts and safety, FP-005 meal projection, FP-008 programme context | Today composes authorised reads. Health data remains with its owner. |
| Q90–92 tracking and review | FP-005 basic feedback, FP-010 adjustments, FP-014 habits | A submitted check-in never initiates an automatic new week. Trend review needs qualifying rights. |
| Q93 temperament | FP-003 provenance plus FP-005 presentation | Maintain the same nutritional result when style or language changes. |
| Q94 My Care | FP-004 safety referral, FP-012 practitioner pilot | A safety hold cannot sell a service or grant record access. |
| Q95 journal | FP-014 journal, FP-012 care relationship where applicable | Private by default. Authorise sharing per entry, purpose, recipient and expiry. Revocation ends prospective access subject to professional record obligations. |

## Questions reserved for authority

- **HSP-UPD-005.** If complete evidence proves that an eligible participant’s mandatory requirements cannot be met, should NewYou refund the original plan allocation automatically or allow a retention choice? Recommend a component refund after verified infeasibility. Do not apply the General Wellness timer by analogy. A timeout proves no such thing.
- **HSP-UPD-008.** If a material edit wins before first delivery, may the same right fund a replacement? Recommend fencing the old request, retaining its immutable basis and requiring reconfirmation on the same outstanding component. If delivery wins, use post-delivery rules. Reconcile DEC-045, DEC-315 and the current component rules before freezing either branch. DEC-331 clarifies assessment only.

These are proposals, not adopted remedies. Neither question prevents planning protected intake. Clinical matrix, numerical methodology, urgent wording, translation, source rights and commercial approval remain separate from interface acceptance.

## Performance proof before sizing

Build the N4 reference set before tuning concurrency. Include known valid weeks, true empty coverage, weekly-only conflicts and searches deliberately stopped early. Keep catalogue version and hardware fixed. At 10, 100, 500 and 1,000 synthetic arrivals measure queue wait, compute, independent validation, finalisation, visibility, end-to-end p50/p95/p99, sustained deliveries per second, database pool wait, memory and CPU. Count invalid, unresolved, timed out, replayed and duplicate results separately. Repeat with worker loss and conflicting safety events. Stop at saturation rather than adding an unmeasured service. The existing search benchmark does not measure plan capacity.

## Reference index

- [Product §§21C, 21D, 21F, 21L and 21R](https://github.com/Carpe-Diem-Media/NewYou/blob/3e055ffaf90510a631525fe3d1eeed1a83001e61/docs/governance/product/00_PLATFORM_v1.22.0.md), [Domain Map](https://github.com/Carpe-Diem-Media/NewYou/blob/3e055ffaf90510a631525fe3d1eeed1a83001e61/docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md), [Roadmap](https://github.com/Carpe-Diem-Media/NewYou/blob/3e055ffaf90510a631525fe3d1eeed1a83001e61/docs/governance/roadmap/05_ROADMAP_v1.2.5.md).
- [Working health, safety and plans pack](https://github.com/Carpe-Diem-Media/NewYou/tree/3e055ffaf90510a631525fe3d1eeed1a83001e61/docs/delivery/jit/health_safety_plans) is explicitly non-authoritative. Its delta register informs the questions above.
- [Local nutrition decisions](admin-design-decisions-03.md), [participant decisions](participant-discovery-round-01.md), [food evidence architecture](food-data-architecture.md) and [research reconciliation](plan-generation-local-review.md).
