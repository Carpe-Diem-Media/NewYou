# NewYou research brief — from payment to a personalised seven-day plan

**Assignment for the receiving agent**
Research and recommend how NewYou should turn a paid plan right into a safe, useful, explainable seven-day plan. Give us one preferred design, the evidence for it, and the trade-offs that would change the decision. Cover the participant journey, operational exceptions and the generation algorithm together. This is research only. Do not change application code, databases, tickets, provider settings or production data. Save the report alongside this brief as `plan-generation-research.md`.

**Product priority**
Nutrition, health, wellness and practical plans come first. Temperament can change the order, tone, detail and pacing of guidance. It must never decide eligibility, override an exclusion, change nutritional targets or substitute for evidence. Support the permitted experience without an assessment. Respect product-specific prerequisites.

## 1. Establish what is already true

Repository [Carpe-Diem-Media/NewYou](https://github.com/Carpe-Diem-Media/NewYou). Main checked on 12 December 2026 at `6d9df714f35fb623820801a8519dfd7d43954c46`. Inspect current main separately from the local layout branch. Read AGENTS.md and the repository reconnaissance and Ash skills. Start with docs/README.md and the current governance and delivery routers. Recheck Plane WELL-24 (FP-004) and WELL-25 (FP-005), previously Backlog, and their dependencies.

Read the routed versions of Product Law §§21D, 21R and 21T.4, DEC-109, DEC-299 and DEC-308, Architecture Law including ARC-326/327, Domain Map §§6.6–6.7 and the FP-004/005 roadmap. Read the working pre-JIT contract and delta register in `docs/delivery/jit/health_safety_plans/` for unresolved questions. Resolve discrepancies in favour of current law. Label findings as locked, observed in code, proposed or genuinely unresolved.

Trace the actual Commerce → Entitlements path using the capability maps in `docs/development/knowledge/` for hosted payment evidence, offer admission, synthetic plan payment, refunds and disputes. Verify against actions, migrations and tests. Distinguish fixture, test-provider and production support. At the checked revision, `lib/new_you/entitlements/plan_right.ex` identifies a right by purchase and component, exposes grant and end_component, and constrains state to held_unconsumed, suspended or ended. Locate any separate fulfilment evidence before proposing a change. Do not assume an existing consumed transition or equate ending a right with consuming it.

## 2. Research when generation may start

Test this hypothesis against alternatives. A verified commercial outcome establishes a component right. Whenever payment, intake or a required review changes, re-evaluate readiness through one idempotent owner operation. A browser redirect, provider callback or job alone cannot authorise delivery. Compare automatic generation after the last prerequisite with explicit participant confirmation. Explain where the participant can verify preferences and when inputs freeze.

Draw a sequence diagram and decision table. For each case give the authoritative owner, trigger, guard, durable state, participant message, operations action, retry behaviour and entitlement consequence.

- Payment first, intake first, delayed confirmation, duplicate/out-of-order notifications, bundled assessment and plan, and payer differing from recipient where supported. Establish how a verified payment reaches the correct recipient exactly once.
- Incomplete onboarding or pending professional review holds the right unconsumed and unavailable for reuse. Show how the same participant can resume after leaving the page.
- Current positive eligibility, valid right, consent, complete evidence and available approved dependencies permit evaluation. Separate safety permission from the catalogue's ability to satisfy constraints. Explain what happens when no valid menu exists.
- General wellness cannot fulfil a paid personalised plan. Preserve the DEC-308 retain/refund choice and single 14-day window from communication of the governed decision and choice. No response triggers the original allocated plan-component refund and closure. Preserve a separately valid assessment. Retention requires fresh eligibility before later personalised delivery.
- For a final non-fulfilling declined, restricted or external-referral outcome, trace the governed component refund from the original checkout allocation. Keep this separate from technical failure, which preserves the entitlement. Do not invent a remedy for an unresolved catalogue or preference-change case.
- Cover concurrent edits, consent withdrawal, new safety information, recipe withdrawal, payment reversal, duplicate requests and crashes before or after commit. Define successful delivery precisely, separately from generation, notification, activation and first view. Show how one logical request, potentially many attempts, one immutable delivered version and one final entitlement consequence reconcile. No partial delivery, silent fallback, double charge or duplicate consumption.

## 3. Compare ways to build the plan

Compare at least three approaches using the same representative workload. Include curated templates with deterministic slot filling, constraint optimisation such as mixed-integer or constraint programming, and a hybrid of approved templates, candidate filtering and bounded optimisation. Explain whether simpler Elixir search is sufficient and what evidence would justify a solver. Evaluate feasibility, nutritional accuracy, variety, preparation time, cost, explainability, repeatability, editorial workload and worst-case latency.

Return concrete pseudocode from inputs through meal selection, portions, substitutions, validation, shopping-list aggregation and immutable output. Address these questions.

1. Which inputs are required, optional, prohibited or stale? Separate clinician-governed constraints, allergies, intolerances, ethical/religious exclusions and food availability from dislikes, preferred cuisine, budget, cooking effort, household size, equipment and leftovers. Explain which preferences can become explicit hard requirements and who decides. Never silently relax a hard constraint.
2. How do approved, versioned protocols supply targets, ranges, allocation and rounding? Evaluate three- and four-meal structures over seven days, per-day versus weekly constraints, realistic serving increments and limits. Do not invent clinical thresholds or recommend fasting. Numerical examples must be synthetic and clearly labelled.
3. How should recipe versions capture edible ingredient weights, raw/cooked/drained state, batch yield, serving count, preparation, allergens and approved swaps? Show how to reuse a cooked batch without double-counting groceries. Explain what changes when swapping one ingredient versus one meal. Validate the entire affected plan again.
4. How should we rank feasible options and handle ties, repetition, limited time, no feasible plan and a timed-out search? Distinguish proven infeasibility from exhaustion of a bounded search. Preserve enough inputs, versions, ordering and seed information to reproduce the outcome. Explain why an item was selected or rejected without exposing sensitive details.
5. Separate a defect correction, safety pause, later preference change and progress-driven adjustment. Trace the right and version lineage for each. AI may help draft content under governance. It cannot independently decide nutritional targets, quantities, meals or clinical outcomes.

## 4. Use the data we have

Start with the [source inventory](food-source-inventory.md), [architecture proposal](food-data-architecture.md), [search measurements](food-search-results.md), [query plans](food-search-plans.txt), [admin decisions](admin-design-decisions-02.md) and interactive prototype (`NewYou-Operations.html`). The prototype is a workflow example. Its 36 starter foods and demo approvals are not a production-approved catalogue.

- The local USDA CSVs contain 395 Foundation IDs, 7,793 SR Legacy records and 5,432 FNDDS records. These are 13,620 source records before matching. The Foundation JSON omits 32 dedicated CSV IDs. FNDDS uses different nutrient codes. Compare generic foods, prepared dishes and branded formulations without merging different preparation states or counting a composite dish twice.
- Open Food Facts has 4,755,629 rows, 10,235 tagged South Africa and 61 repeated barcode occurrences beyond the first. Use it for discovery and label review. A country tag cannot establish availability. A barcode alone cannot identify a unique formulation. Do not load the entire export into a plan request.
- FAO/INFOODS AnFooD, Density DB v2, Western Africa 2019 and methodology documents are available locally. Distinguish volume-to-mass density, edible fraction, cooked yield and nutrient retention. SAFOODS/SAMRC tables were not located. Verify rights, attribution, local relevance and limitations from primary sources before recommending production inclusion. Do not upload local data to external services.
- Specify source precedence by use case, confidence, missing versus zero, method discrepancies, revision approval, withdrawal and recalculation. Use decimal arithmetic and one approved energy basis. South African display defaults to kJ with a kcal toggle that never regenerates a plan. Preserve reported source readings for audit.
- Work through a traceable arithmetic example using SR Legacy 171077 and 171705. For 150 g raw chicken breast and 50 g raw avocado the existing fixture totals 34.75 g protein, 4.265 g carbohydrate and 11.26 g fat before rounding. Demonstrate the consequences of changing state or portions. This is an arithmetic fixture, not a recommended meal.

## 5. Design for the existing stack and a 1,000-person burst

Prefer Elixir, Phoenix LiveView, Ash, AshPostgres, AshOban/Oban and the existing PostgreSQL Repo. Check mix.lock and use version-matched source and documentation. Show domain actions, actor and scope checks, identities, transaction boundaries, durable enqueue/recovery, retry limits, observability and staff exception handling. Business writes use owner interfaces. Keep editorial recipe publication in Content & Media, generation in Plans & Nutrition, health facts, Safety, Commerce and Entitlements in their respective owners. Revalidate current authorities before delivery. Treat PubSub as a notification channel. On reconnect, reload durable status.

Compare precomputed approved recipe nutrient profiles and candidate sets with per-request computation. Specify which values can be reused, invalidation on withdrawal and how to avoid holding a database connection during CPU-heavy work. Consider an isolated Oban queue with bounded concurrency and reserved capacity for checkout and normal browsing. Justify any extra service or dependency with a measured need.

The existing benchmark measured a four-column PostgreSQL projection. It does not measure plan generation. The default pool of 10 is configurable and does not prove worker capacity. Model 10, 100, 500, 1,000 and 5,000 simultaneous arrivals. A candidate target of 95% of 1,000 eligible plans delivered within 60 seconds requires at least 950 completions within that window, roughly 15.8 per second averaged over the minute. Separate acknowledgement, queue wait, compute, database time, finalisation and participant-visible readiness. Include capacity sensitivity, p50/p95/p99, foreground latency, CPU, memory, pool wait, worker failures and duplicate effects. Exclude professional waits from the automated cohort and report them separately. Propose a repeatable synthetic load test with realistic recipe counts and competing traffic. Do not run production load tests or present projections as measurements.

## 6. Return a decision-ready report

- Start with the recommended approach, strongest alternative, reasons and conditions that would reverse the recommendation.
- Include the lifecycle diagram, decision table, algorithm comparison and pseudocode, proposed Ash resources/actions and version boundaries, plus a source-to-shopping-list example.
- Walk through an eligible purchaser with preferences, a paid participant awaiting review, and a participant whose hard constraints cannot be met. Include one crash/retry and one safety change during generation. Show what the participant and staff see.
- Give a phased implementation order and performance proof plan. List the smallest set of unresolved decisions for the founder or qualified nutrition reviewer. Keep established rules out of the questions.
- Cite current primary research, official data documentation, version-matched framework sources and exact NewYou file/section references next to claims. Separate clinical evidence, engineering judgement, measured results and estimates. State what remains unverified.
