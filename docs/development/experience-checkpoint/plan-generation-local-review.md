# NewYou plan generation · Local review and decision brief

12 December 2026 · Companion to the [original research](plan-generation-research.md) and [handoff](plan-generation-research-handoff.md). These recommendations are for discussion. No new commercial or clinical rule has been adopted.

## What I would carry forward

Use the report’s hybrid model as the first design to test. Let the recipient confirm a compact summary of hard exclusions, equipment and flexible preferences once. Recheck readiness after verified payment, intake completion and review decisions. Start automatically once the same confirmed revision, valid right and current permissions are all present. If the payer differs from the recipient, keep health details with the recipient.

Select from approved meal and portion variants using bounded, repeatable Elixir search. Validate the entire week independently, then recheck current authority before recording delivery and the entitlement consequence together. A search timeout proves only that the search stopped. A narrow shortlist returning no matches cannot establish that the full catalogue is infeasible. A swap that changes a hard constraint, nutrition total or batch allocation requires revalidation.

## Local evidence and qualifications

- **Revision.** Remote main and origin/main matched the report at 3e055ffaf90510a631525fe3d1eeed1a83001e61. Comparing the earlier 6d9df714 baseline showed no changes under lib, config, priv/repo/migrations, docs/governance or docs/delivery, or to mix.exs or mix.lock. Verification tooling did change. Use current instructions when implementing. WELL-24 and WELL-25 were both Backlog when checked.
- **Delivery.** PlanRight still has held_unconsumed, suspended and ended states. A targeted search of application and migration names found no separate consumption mechanism. Treat this as a design gap to confirm at JIT. A concrete option is an Entitlements-owned receipt tied uniquely to the paid component right and delivery identity. Every subsequent admission must check the receipt under the same concurrency protection. A receipt that does not prevent reuse is insufficient. Separate future review entitlements and governed corrections from first delivery.
- **Food data.** Recounted 395 Foundation, 7,793 SR Legacy and 5,432 survey IDs. The three CSV archives and three FAO workbooks passed CRC checks. The [inventory](food-source-inventory.md) describes editions and limitations. The [food architecture](food-data-architecture.md) separates evidence from approved revisions. Presence on disk establishes neither rights to redistribute nor clinical approval.
- **Arithmetic.** SR Legacy 171077 and 171705 confirm the report’s 150 g chicken and 50 g avocado example. Protein is 34.75 g, carbohydrate 4.265 g and fat 11.26 g. Source kJ fields yield 501 × 1.5 + 670 × 0.5 = 1,086.5 kJ. Source kcal fields yield 260 kcal, or 1,087.84 kJ using the report’s conversion. Both are explainable. Preserve the original readings, then use one approved energy basis and one rounding policy for both displays. The prototype (`NewYou-Operations.html`) totals the fields independently and rounds early. Do not reuse that arithmetic as the production validator.
- **Capacity.** The [saved benchmark](food-search-results.md) and [query plans](food-search-plans.txt) document 4,755,629 projected rows and a 0.488 ms median for one warm ZA query. The downloaded gzip size still matches. I did not rerun the full scan or load test. The [admin notes](admin-design-decisions-02.md) describe a separate browser benchmark. Neither measures plan generation. Treat the report’s claim that food data is not the bottleneck as a hypothesis until the complete path is measured.
- **Scope.** This review reconciles selected decisions and local evidence. It does not independently audit all external citations, licences, clinical recommendations, payment code or deployed behaviour.

## Decisions before FP-005 contract freeze

1. **HSP-UPD-005 — genuinely infeasible catalogue.** I favour an automatic refund of the original allocated plan component after verified inability to meet supported mandatory constraints. Preserve independent assessment rights. This would be a new commercial rule. Decide whether the participant should instead have a choice to retain the right. Do not trigger this on a timeout, a transient outage or an incomplete search. The existing General Wellness 14-day rule is specific to that pathway.
2. **HSP-UPD-008 — material change before first delivery.** I favour allowing a replacement request against the same unconsumed component. Atomically invalidate the earlier attempt’s ability to deliver, retain its history, reconfirm the changed inputs and recheck readiness. Define the boundary when delivery and an edit race. A safety change must prevent unsafe delivery independently of the commercial decision. Reconcile DEC-045 before adopting the proposal.

The working delta register flags both questions. Product, Commerce and Entitlements must settle the remedy. A developer should not infer one from a queue status. Clinical protocols, source rights, supported coverage and approval remain separate decisions.

## Recommended next exercise

Run a catalogue coverage study before picking a solver or queue size. Use synthetic participants, a versioned fixture of reviewed meals and explicit expected outcomes. Include three and four daily slots, a hard exclusion, limited equipment, a flexible dislike, a batch with leftovers, an empty slot, a week that fails only in combination and a deliberately exhausted search budget. For small cases, use exhaustive enumeration as a reference to distinguish a missed solution from genuine infeasibility. Report valid weeks, unresolved searches, validator rejections and reasons by cohort. Never average excluded or unsupported cases into success.

Then compare a simple deterministic baseline and bounded search on the same inputs. Measure queue delay, compute, finalisation and visible readiness separately under the proposed bursts. Add a solver only if it solves demonstrated gaps at acceptable cost. The first gate is whether the catalogue can produce a valid week reliably.
