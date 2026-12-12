# NewYou Admin & Operations

**Working brief for the first design session · 12 December 2026**

An operator needs to answer three questions quickly. Who needs help? What can I safely change? How will I know the change worked?

Start with one connected example. A participant says, “I paid for the bundle. I can see my report but I can’t open my plan.” The operator needs to distinguish a payment still being verified, a missing right, a plan awaiting inputs and a failed delivery. Each has a different owner. A single “Grant access” button would hide the cause and could give the wrong person access.

## What exists today

Checked [Carpe-Diem-Media/NewYou main](https://github.com/Carpe-Diem-Media/NewYou/tree/143fe6799514954ac91ee7bfec1344b476eef79a) at `143fe6799514954ac91ee7bfec1344b476eef79a` against the remote and reviewed the live WELL inventory. This is a read-only planning record. The proposed menus, fields and examples below are for discussion. They confer no permissions or release approval.

| Existing entry | What we can learn from it | Boundary to retain |
|---|---|---|
| Account-access lookup at `/dev/support/account-access` | How staff identify one account and get the minimum information needed to help | Private DEV/TEST, read only, current session and scoped grant. No open directory or routine impersonation. |
| Duplicate reconciliation at `/dev/support/reconciliation` | Detect a pair, resume a case, establish control, review, prepare and apply | Preserve the existing proof, confirmation and authorisation steps. A match alone cannot justify a merge. |
| Commercial case at `/dev/operator/commercial-case/en` and `/af` | Finance and Support see different facts and actions on the same case. Proposal, approval, application and reconciliation have distinct meanings. | TEST only. A human approval does not prove money moved. |
| Offer catalogue | Commerce already models versioned offers, approval, withdrawal and effective prices for plan, assessment and bundle. | The evidence path is bounded. The operator pricing editor remains planned in WELL-211. |

I found no common staff LiveView shell, shared work queue or general-purpose staff search in the inspected main tree. The three entries above are controller workflows. Retain their controls when designing a shared experience. The participant examples in [draft PR 303](https://github.com/Carpe-Diem-Media/NewYou/pull/303) are a separate design reference. Their editor, prices and sample actions do not establish production capabilities.

## Recommended navigation for the first prototype

Use one NewYou design system. Keep the existing type, colours, spacing, focus treatment, icons and motion preferences. Use tighter rows for repeated data and more room for complex forms. Keep full-width bands square. A table needs legible labels, stable columns, keyboard access and an obvious selected row.

| Persistent sidebar | Contextual row below the page title | Main task |
|---|---|---|
| Command Centre | Today · Upcoming · Exceptions | Decide what needs attention. Show urgent work first and operational metrics below. |
| Work | Mine · Unassigned · Reviews · Changes requested · Resolved | Find, claim or resume authorised work. Use filters for owner, type, age and due date where meaningful. |
| People | Account lookup · Access · Reconciliation | Resolve an access question without revealing unrelated health or financial records. |
| Commerce | Cases · Orders · Offers · Reconciliation | Explain a purchase, review an exception or prepare an offer change. |
| Content | Library · Calendar · Media · Translations | Edit approved page sections, preview both languages and manage publication. |
| Health & Plans | Delivery · Eligibility · Reviews | Route a stalled plan to the right specialist. Each tab needs its own access check. |
| Temperament | Assessments · Reports · Versions | Distinguish assessment source, delivery and methodology work. |

These are prototype candidates. Only show a destination when its workflow is available and the actor can use it. The first connected walkthrough needs only Command Centre, Work, People and the authorised parts of Commerce. Use Content as the second walkthrough to check the same shell supports editors. Programme, community, live events, communications, analytics, experiments and platform tools can enter as the applicable capabilities become available.

**Global bar.** Offer scoped search, notifications, account and an unmistakable environment indicator. No privileged role switcher in the production concept. In the prototype, label synthetic personas and keep their permissions distinct. Search must not leak restricted records through counts, suggestions, recent items or snippets.

**Record view.** Replace the area tabs with the current record’s tabs. Keep a breadcrumb back to the filtered list. Show the record name or safe reference, status, owner where applicable, last update and one primary action. Use a side panel for a quick read and a dedicated page for consequential work. Restore list position and focus on return. Keep sensitive search values out of URLs and browser history.

**Mobile.** Collapse the sidebar into a drawer. Keep urgent actions, review, communication and triage accessible. Summarise dense rows with the key status, reason and next action. Keep complex editing and analysis desktop-first. Never let a sticky action bar cover the last field or validation message.

## Capability map across all 20 Domains

Numbers correspond to Domain Map §6. “Existing” identifies source on main, sometimes only a narrow fixture. “Proposed” describes a workflow to explore. Where no staff path was located, the row is a design target. No row promises that the entire workflow is implemented.

### People, trust and access

| Domain | What staff need to see | What they might do and what must stay protected | Evidence today |
|---|---|---|---|
| 01 Identity & Access | Account reference, verification, access state, scoped grants, possible duplicate | Look up an account, resume a reconciliation, route recovery. Separate ordinary delegation from specialist approval. A member reference identifies an account and never proves control. | Existing Support and reconciliation controllers, Identity grants and recovery. |
| 02 Privacy & Consent | Purpose, applicable version, status, outstanding requests, holds and affected systems | Trace consent evidence, coordinate export or deletion, explain a hold. No generic consent checkbox or destructive shortcut. | Existing purpose authority and event records. Full request handling is a proposed workspace. |
| 11 Entitlements | Component, source purchase, validity, expiry, delivery or use, reason for restriction | Trace each right independently. Refer mismatches to the owner. No manual paid flag or blanket bundle unlock. | Existing plan rights and assessment credit evidence. |
| 18 Audit & Evidence | Authorised event, actor, time, action, result, reference and evidence link | Inspect evidence under separate access controls. Maintain a curated business timeline separately from immutable evidence and case notes. | Existing privileged evidence and obligation records. Staff viewer proposed. |

### Temperament, health and participant outcomes

| Domain | What staff need to see | What they might do and what must stay protected | Evidence today |
|---|---|---|---|
| 03 Temperament | Source, assessment version, attempt, report delivery, selected profile | Trace missing reports and route methodology changes for specialist approval. Preserve prior results. Self-reported and book-derived profiles do not acquire digital scores or a paid report. | Assessment delivery evidence exists. Full FP-003 assessment and report workflow remains separate. |
| 04 Health Records | Intake completion, missing information and provenance. Detailed answers only for authorised purposes. | Request completion and trace corrections through the owning workflow. Keep health details out of general support. | FP-004 local experiments are separate from main. |
| 05 Safety & Eligibility | Current outcome, restriction, age of decision, case owner and review state | Route insufficient information or professional review. Preserve the distinction between automated eligibility and general wellness. No ordinary administrator override. | Proposed FP-004 case view. |
| 06 Plans & Nutrition | Plan version, inputs used, generation and delivery state, last error | Explain a delay, route a failed generation, review an authorised adjustment as a new version. General wellness never fulfils a purchased personalised plan. | Proposed FP-005 delivery and later FP-010 review. A plan right alone is insufficient. |
| 09 Habits, Journals & Progress | Permitted progress summaries, adherence signals and check-in status | Review permitted trends and follow up. Keep private journal entries outside general operator views and avoid editing participant history. | Proposed lightweight feedback in FP-005 and later FP-014 work. |
| 14 Professional Care | Authorised practitioner relationship, assigned cases, capacity and review state | Schedule or route review where allowed. Professional decisions and records stay inside the care relationship. | Later FP-012 workflow. |

### Publishing, programmes and communication

| Domain | What staff need to see | What they might do and what must stay protected | Evidence today |
|---|---|---|---|
| 07 Content & Media | Language, risk, owner, version, approvals, media rights, usage, review and publication dates | Assemble approved sections, edit text and images, preview, request changes, schedule, correct or withdraw. Separate language and specialist approval. Check impact before replacing shared media. | Copy and product authority modules exist. Full editorial workspace proposed. |
| 08 Programmes & Challenges | Edition, structure, milestones, enrolment, release schedule and completion | Prepare an edition, arrange lessons and inspect release problems. Preserve published versions and participant progress. | Later flagship, challenge and foundation pathways in FP-008, 013 and 014. |
| 12 Community | Group, moderation report, context, sanction, appeal and owner | Review reports, apply permitted moderation, record reasons and handle appeals. Separate moderation authority from general support. | Later FP-013. |
| 13 Events & Live | Occurrences, presenters, timezone, capacity, registrations, attendance and replay | Schedule, monitor, check in, reschedule or route cancellations. Commerce owns monetary outcomes. | Later FP-007 and FP-015. |
| 15 Communications | Message purpose, recipient eligibility, language, template version, attempts and delivery evidence | Preview a message, diagnose failure and retry only through an authorised flow. Recheck preferences and permission. Contact changes cannot rewrite canonical identity. | Existing message intents, protected payloads and delivery attempts. Campaign console proposed. |

### Commercial operations, measurement and participation

| Domain | What staff need to see | What they might do and what must stay protected | Evidence today |
|---|---|---|---|
| 10 Commerce | Accepted quote, currency, component allocation, verified payment, disputes, refund balance and effective versions | Draft and validate an offer, compare versions, approve or withdraw under current policy. Preserve accepted terms. Separate financial proposals from verified outcomes. | Existing bounded checkout, offer catalogue and TEST case. WELL-211 covers admin pricing. |
| 16 Experimentation | Hypothesis, variants, exclusions, eligible audience, results and decision | Prepare and review a test, stop or close it when authorised. Keep protected rules outside experimentation. | Later FP-016. |
| 17 Analytics | Source, definition, period, comparison, quality and freshness | Filter, drill down, annotate and separately authorise exports. Treat zero, unavailable, restricted and stale as different states. | Limited privacy projection on main. Shared dashboards remain proposed. |
| 19 Research & Feedback | Campaign, instrument version, purpose, responses, annotations and withdrawal status | Prepare questions, review permitted responses and keep staff classification distinct. Never convert feedback into an authoritative health answer. | Proposed governed workflow. |
| 20 Voting & Balloting | Rules version, eligible population, integrity exceptions, accepted tally and finalisation | Review exceptions and record adjudication under the approved rules. Analytics totals cannot determine the official result. | Proposed governed workflow. |

## Three walkthroughs for design review

### 1. “I paid. Where is my plan?”

1. **Command Centre.** A synthetic case shows an unresolved delivery issue, age, owner and safe reference. Support sees no underlying clinical details.
2. **Work.** Open or claim the case if the owning workflow supports it. The queue is a view over that work. Closing a row cannot close a business issue by itself.
3. **People.** Confirm the target through the permitted lookup. Show only the minimum identity and access facts. Preserve the entry point back to Work.
4. **Purchase and access.** Compare verified payment and the two component rights. An unavailable check shows “Unable to verify” with a safe next step. A pending payment stays pending. A verified payment with no right goes to reconciliation.
5. **Delivery.** If the right exists, show the permitted next step, such as completing intake. Specialist review details stay restricted. A failed generation goes to its owner. Do not offer a second charge or an improvised unlock.
6. **Return.** Keep internal notes separate from the participant reply. Re-read the owner’s result before showing resolution. When access expires, stop the action and remove sensitive details.

Run the same synthetic case as Support, Finance and an authorised reviewer. Each should see a different explanation and a useful next step. A missing permission should never expose the restricted record behind it.

### 2. “Change the bundle price next month.”

Open Commerce → Offers → Bundle. Compare the current and proposed versions side by side. Show ZAR, component amounts, total, promotion, effective time and the customer-facing preview. Flag an invalid allocation before submission. Route review according to current policy. Recheck the acting grant and version when applying the change. If a colleague changed the offer, preserve the draft and show the conflict.

Check a purchase accepted before the change alongside a new quote. The existing allocation and refund basis must stay intact. WELL-211 owns the detailed administration scope. No launch amounts are selected here.

### 3. “Update an article and its homepage feature.”

Open Content → Library. Choose an approved article template, edit its copy, replace a photo and see every affected placement. Distinguish a local replacement from a proposed change to a shared asset. Compare EN and AF variants, check rights, inspect phone and desktop previews and request the reviews required by the content risk. Show which exact version each approval covers.

Schedule the eligible version with a visible timezone. If publication fails, keep the last valid state visible, explain the failure and surface work for the responsible editor. Preserve prior published versions when correcting or withdrawing. Reuse the existing HEEx sections as constrained templates. Keep unrestricted HTML, arbitrary scripts and direct publishing out of the example.

## Shared patterns worth prototyping first

- **Queue and detail.** Start with item, reason, owner, age or due time, status and next action. Support filtering and a reliable return path. Distinguish an empty queue from a failed or partial refresh.
- **Record summary.** Show a safe identifier, status, last verified time and source. Keep evidence, operator notes and participant messages visibly separate.
- **Change review.** Show current and proposed values, consequences, who can act, stale changes and the decision history. Save draft, request review, approve and apply are separate actions where the owner requires them.
- **Editor.** Show saved state, preview, validation, language, version history, pending review and protection against losing edits. Only autosave where safe.
- **Operational alerts.** Required action belongs in durable work. A notification informs someone. A toast acknowledges an interaction. Do not rely on temporary messages for unhandled failures.

Use the same realistic cases to compare templates later. Evaluate queue scanning, keyboard navigation, context on return, narrow screens, restricted information and long Afrikaans labels. No external template, CMS or additional UI library has been chosen.

## Status, sequencing and constraints

Plane inventory covered 313 WELL items returned on 12 December. These are tracker states at inspection time, separate from the observed source and from any release decision.

| Work | Observed state | Consequence |
|---|---|---|
| [WELL-21](https://app.plane.so/symphony-development/browse/WELL-21), [173](https://app.plane.so/symphony-development/browse/WELL-173), [174](https://app.plane.so/symphony-development/browse/WELL-174) | Done | Use the existing identity workflows as references. |
| [WELL-22](https://app.plane.so/symphony-development/browse/WELL-22), [176](https://app.plane.so/symphony-development/browse/WELL-176), [259](https://app.plane.so/symphony-development/browse/WELL-259) | FP-002 gate in Backlog. Provider proof items Blocked. | Payment and dispute examples must distinguish synthetic, pending and verified outcomes. No provider operations are needed for design. |
| [WELL-211](https://app.plane.so/symphony-development/browse/WELL-211) | Planning | Reuse this work for offer administration. Ordinary pricing changes must be possible without redeployment. |
| [WELL-23](https://app.plane.so/symphony-development/browse/WELL-23), [24](https://app.plane.so/symphony-development/browse/WELL-24), [25](https://app.plane.so/symphony-development/browse/WELL-25), [26](https://app.plane.so/symphony-development/browse/WELL-26) | Backlog | FP-003 through FP-006 depend in sequence on the prior pack. Local FP-004 experiments do not establish a deployed health workflow. FP-006 covers controlled operations and staged release. |
| [WELL-293](https://app.plane.so/symphony-development/browse/WELL-293), [294](https://app.plane.so/symphony-development/browse/WELL-294) | Planning | Reconcile existing CMS research before choosing an editorial implementation. |
| [WELL-314](https://app.plane.so/symphony-development/browse/WELL-314) | In Progress | Keep the participant layout work separate. Recheck the exact branch before consuming unmerged components. |

**Locked.** The default staff home is role-aware. One person may legitimately hold several roles. Access depends on current scope, relationship and purpose. Sensitive approvals retain separation of duties. Neither a menu entry nor a queue assignment grants authority. Each Domain owns its transitions. Search, reports and dashboards are derived views. No separate admin design system or universal task database.

**Open for design.** How a multi-role operator starts the day, how much navigation remains visible, how to move between a queue and a record, and which walkthrough should lead the prototype. Field permissions, export, bulk changes and approvals must be derived per operation before implementation.

**Conditional.** Synthetic roles and cases are sufficient for design. Real operational grants, retention, processor handling, deletion-safe restore, incident procedures and release evidence follow the applicable pack gates. No shared staff-shell implementation ticket was identified as Ready. Recheck Plane before opening any new work. No material conflict was found that prevents the design discussion.

**Technical direction.** Reuse the owning Ash actions and policies where available. Check permissions at execution as well as presentation. LiveView can hold filter, selection and draft interaction state. Durable edits, approvals and work stay with their owners. No new persistence or package decision is needed for the navigation discussion. Evaluate Ash Signals only when a concrete cross-Domain reaction is defined and Temporal Resources only for a demonstrated historical query beyond existing versions and evidence. Neither is selected here.

## Evidence and limits

This is a source and tracker review. No live account, payment, health data or production system was accessed. No runtime behaviour, visual prototype, third-party template or release readiness was tested. Refresh the relevant evidence before implementation.

Use the [governance router](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/governance/CURRENT_GOVERNANCE_ROUTER.json) and [delivery router](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/delivery/CURRENT_DELIVERY_ROUTER.json) at the inspected commit. The repository AGENTS.md and reconnaissance workflow govern the review.

- [Operating Model §§4–8, 10–14, 18–23](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/governance/supporting/PLATFORM_OPERATING_MODEL_v1.4.0.md) and [Frontend Experience System §§3–4](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/governance/supporting/FRONTEND_EXPERIENCE_SYSTEM_v1.0.1.md).
- [Experience decisions UX-001, UX-002 and UX-004](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/delivery/feature-contracts/experience/EXPERIENCE_DECISIONS_WORKING_v0.7.0.md), [Domain Map §§3–6](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md) and [Roadmap FP-001 through FP-017](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/docs/governance/roadmap/05_ROADMAP_v1.2.5.md).
- [Operator dispatch](https://github.com/Carpe-Diem-Media/NewYou/blob/143fe6799514954ac91ee7bfec1344b476eef79a/lib/new_you_web/registration_boundary.ex), [controllers](https://github.com/Carpe-Diem-Media/NewYou/tree/143fe6799514954ac91ee7bfec1344b476eef79a/lib/new_you_web/controllers), [Domain code](https://github.com/Carpe-Diem-Media/NewYou/tree/143fe6799514954ac91ee7bfec1344b476eef79a/lib/new_you) and [implementation maps](https://github.com/Carpe-Diem-Media/NewYou/tree/143fe6799514954ac91ee7bfec1344b476eef79a/docs/development/knowledge). Inspected stack includes Phoenix 1.8.18, LiveView 1.2.16 and Ash 3.40.1.
