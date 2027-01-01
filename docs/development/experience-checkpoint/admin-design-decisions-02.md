# NewYou · Health, nutrition and plans

**Accepted design direction · Session 2 · 12 December 2026**

**Health, everyday wellness, nutrition and usable plans are NewYou’s primary experience.** Start with what the participant needs to do today. Use temperament to make the same safe guidance easier to understand, organise and follow. A person with no assessment still needs a coherent experience. Preserve any product-specific access, eligibility and assessment requirements.

## What that means in the interface

- Lead with health intake, meals, planning, readiness and progress. Give operators quick access to exceptions. Keep methodology and assessments in supporting navigation.
- Explain why an action is unavailable. Distinguish missing information, professional review, unavailable plan access, failed generation and delivery. Changing presentation cannot clear any of these conditions.
- Apply safety, nutrition and participant constraints first. Then use approved behavioural strategies, context and feedback to tailor structure, depth, pacing, choice and reminders. Respect expressed preferences. A colour combination alone does not prescribe an intervention.
- Preserve the source of a profile. Self-reported and book-derived profiles do not acquire digital scores. Preserve existing reports, effective protocols and delivered plan versions.
- Keep health and care details behind current, purpose-specific permissions. A technical administrator cannot grant themselves specialist authority by selecting a workspace.

## Accepted recommendations

| Decision | Direction |
|---|---|
| Q13 | Group Health, Nutrition, Plans, Safety & Eligibility, Progress, Professional Care and Temperament under Wellness. Put the participant’s health and meal planning work first. |
| Q14 | One participant workspace with scoped summaries, tabs, records and actions. Retain a smaller Support view of the same participant. |
| Q15 | Keep methodology, questionnaire versions, profile provenance, report presentation and assessment operations governable. Treat temperament as a supporting capability. |
| Q16 | Share a bilingual questionnaire builder across purposes. Governing Domains retain their answers, logic, clinical validation and scoring. |
| Q17 | Use a structured nutrition library with ingredients, recipes, meal slots, alternatives, shopping lists, impact inspection and versioned approvals. |
| Q18 | Keep template design separate from the immutable plan a participant received. Approved protocols and the owning engine govern generation. |
| Q19 | Compare synthetic experiences with shared constraints. Make presentation choices and their effects visible. |
| Q20 | Engineering defines permitted configuration. Authorised specialists validate, simulate, review and approve versions under the applicable workflow. Timing and activation follow the owner’s policy. |

## Walkthrough in the local prototype (`NewYou-Operations.html`)

1. From Command Centre, choose Participants. Inspect Amira’s plan, Lindiwe’s missing plan access and Ella’s paused plan. Try the Support role to compare the narrower record. Switch back to Operations.
2. Open Nutrition and inspect a recipe. Change its preparation draft, add a meal to the current day, then check the shopping list. Select an ingredient quantity to inspect the meals and days behind its total.
3. Open Plans. Change a day, request review and edit the draft again. Check the review snapshot and the separate delivered plan.
4. Open Simulator. Compare two presentations, then set one to no assessment. Change its preferred layout. Try Afrikaans, limited preparation time and a professional review hold. The sample profiles demonstrate individual preferences. They are not scoring rules or clinical recommendations.
5. In Health or Temperament, edit a bilingual sample questionnaire, preview and request review. Compare an earlier submission. Use the Care specialist demo role to claim a review without resuming a paused plan.

## Scope of this pass

The standalone prototype uses fictional records, six illustrative recipe entries and a simplified three-slot day. It demonstrates role-specific presentation, local draft editing, submission and comparison. Reloading clears working data. It does not implement production permissions, assessment scoring, medical evaluation, dietary calculations, publication, scheduling or live approvals. The questionnaire example covers text, number and choice, ordering and bilingual validation. Advanced branching, specialist workflows, full report design and nutritional protocols remain design requirements for later work.

The [first decisions](admin-design-decisions-01.md) and [reconnaissance](admin-reconnaissance-2026-12-12.md) remain relevant. Source baseline is NewYou main at 143fe6799514954ac91ee7bfec1344b476eef79a, Product Law §§21B and 21D, Domain Map §§6.3–6.6, and Health / Safety / Plans pre-JIT v0.1.2. This record captures user-approved design priorities and does not change business authority.

## Nutrition walkthrough · Prototype 4

Open the current prototype (`NewYou-Operations.html`) or compare the previous version (`NewYou-Operations-v3.html`).

- Under Plans → Weekly plan, select a meal. The comparison shows the proposed alternative and the difference in ingredients before applying a swap. Only the draft changes.
- Under Nutrition → Shopping list, select a range of days and change language. Each version has a separate checklist. The draft clears ticks for changed totals when meals change. Selecting a different range clears that version’s ticks.
- Open a recipe and scale the kitchen quantities. The serving selector only changes that preview. The shopping list uses a single example serving per meal.
- Submit a copy for review, then change a meal in the draft. Compare the quantities in Draft, Review and Delivered v1. The two snapshots retain their meals and quantities.

The six recipes use fixed illustrative gram values. Serving ranges, category names and sample substitutions are prototype choices. No nutritional equivalence, clinical assessment or production approval is implied. The local prototype clears working data on reload.

## Nutrition walkthrough · Prototype 5

Open the prototype (`NewYou-Operations.html`) or compare version 4 (`NewYou-Operations-v4.html`).

1. In Nutrition → Ingredients, open Yoghurt. Check the affected days before editing per-100 g values or the milk flag. New records start unverified.
2. In New recipe, name a breakfast in English and Afrikaans. Change grams to see a single serving recalculate. Save the method and add the recipe to the draft.
3. In Meal rules, exclude milk. Preview the affected recipes before applying. Try replacing a flagged breakfast. If there is no match, create another recipe. Faster preparation only affects ranking.
4. In Plans → Weekly plan, compare the shopping changes before replacing a meal. Review requests stay on hold while conflicts remain. Submitted nutrition summaries retain their original values when ingredients change.

These are session-only examples. Reloading resets edits. The flag set, illustrative nutrient values and sample portions are for exploring the workflow. They cannot establish dietary suitability, clinical safety or nutritional equivalence. Temperament only changes presentation.

## Food library · Prototype 6

Current prototype (`NewYou-Operations.html`) · Previous version (`NewYou-Operations-v5.html`)

Nutrition → Food library replaces the earlier Ingredients list. The 36 starter foods use the [USDA FoodData Central SR Legacy April 2018 dataset](https://fdc.nal.usda.gov/download-datasets/). Each original record links to its FDC ID. Earlier generic entries now use specific foods, including blueberries and drained red kidney beans. Local edits carry a separate label.

Select raw chicken breast (150 g) and avocado (50 g), then open New recipe. Check the totals, enter the names and method, and add the saved recipe to the draft. The day totals and shopping list use the same quantities. The daily total covers only the three scheduled meals.

Weights refer to edible portions in the recorded state. Raw and cooked records stay separate. No yield, waste, cooking loss or portion prescription is inferred. Energy uses the source kJ and kcal fields independently. The prototype sums unrounded nutrient contributions before rounding the display. Sample restriction labels are separate from the USDA data. They do not establish clinical suitability. Reloading clears local changes.

## Food data · Prototype 7

Open the prototype (`NewYou-Operations.html`) · Previous version (`NewYou-Operations-v6.html`) · [Local downloads](food-source-inventory.md)

Under Nutrition → Food data, search the 13,620 USDA records by name or FDC ID. These are source records, not 13,620 distinct approved foods. Foundation uses the 395 IDs in the dedicated CSV. SR Legacy contributes 7,793 and FNDDS contributes 5,432. FNDDS uses nutrient numbers rather than the other exports’ IDs. Energy uses reported values where present, general Atwater kcal when needed, and rounded kcal × 4.184 for missing kJ. New catalogue entries round to two decimal places.

- Search Foundation for 2710824. Compare Hass avocado with the library’s generic avocado. A missing value blocks addition. Link only if the match is appropriate. A link preserves the original food and its values.
- Stage a complete record, review the portion basis and state, and add it under a unique name. The food starts unverified. Check its restrictions in the library before planning. Rejected candidates can be reopened.
- Products searches a 20-record Open Food Facts sample, including 15 with the South Africa tag. Try 0075070350560. Shortlisting is separate from approval.
- Measures uses 500 numeric density rows, 440 numeric Western Africa yield rows and 72 USDA household measures. This calculator is independent of recipe weights. Check the food description and reference before reusing a result.

This standalone snapshot uses a subset of fields. It does not perform recurring imports, publish source data, establish rights for redistribution, or persist approvals. All review actions are demo decisions and reset on reload. AnFooD and the methodology documents remain reference material.

## Food search · Prototype 8

Current version (`NewYou-Operations.html`) · Baseline (`NewYou-Operations-v7.html`)

In Nutrition → Food library, search for “raw chicken breast”. Search sources carries those terms into all three USDA datasets. Search catalogue returns them to the library. The recipe builder’s Search foods picker accepts English and Afrikaans catalogue names, preparation states and FDC IDs. Enter opens the first match and Down focuses it. A selected ingredient starts at 100 g with the weight selected for editing. Raw and cooked records remain separate.

Search normalises case, accents, punctuation and spacing. The source search precomputes names, ID lookups, dataset membership and missing-value filters. Additional characters narrow the prior result set. Deleting characters and changing filters re-evaluate the relevant dataset. Source results render ten at a time. The food library displays eight and expands in batches of 24.

Local Chrome benchmark, version 7 → 8. Two runs per version in baseline, current, current, baseline order. Each run used one warm-up and ten measured passes over 15 queries across 13,620 records. Queries included partial words, multiple terms, an FDC ID and clearing the field. The median input-handler plus forced-layout times were 2.8 and 2.5 ms for version 7 and 1.6 and 1.8 ms for version 8. The respective 95th percentiles were 4.2 and 3.8 ms versus 2.6 and 2.7 ms. Counts agreed for every query. This does not measure initial page load, screen paint, network or production database performance. Open Food Facts remains a sample.
