# NewYou · Nutrition and recipe design

Round 1 accepted by the founder on 12 December 2026. These are product design decisions for the prototype. Numerical limits, recipes, conversion factors and clinical protocols require their own approval.

| Decision | Accepted direction |
|---|---|
| Q21 · Classification | Keep food group, nutritional role, meal role, dietary suitability and preparation state independent. Store nutrient evidence and approved substitution groups separately. |
| Q22 · Composition | Combine individual foods, reusable prepared components, complete recipes and assembled meals through approved combinations. |
| Q23 · Scaling | Allow fixed, proportional or independently adjustable ingredient quantities. Define approved bounds and increments, preserving recipe integrity and practical portions. |
| Q24 · Household | Separate the participant’s individual portion from household cooking quantities, extra servings, allocated leftovers and consolidated shopping. Only the participant receives personalised guidance. No household profiles are required. |
| Q25 · Measures | Support precise quantities and practical household displays with verified food-specific conversions and an appropriate edible-weight basis. Respect presentation preferences where permitted. |
| Q26 · Preparation | Each approved preparation variant can specify equipment, instructions, time and nutritional implications. Examples include air fryer, oven, pan and braai. |
| Q27 · Local context | Prioritise South African foods, recipes, affordability and availability. Retain an extensible catalogue. Confirm local composition and suitability before use. |

Related [admin decisions](admin-design-decisions-02.md) and [research review](plan-generation-local-review.md). Product Law §21D.5 governs the initial three- or four-meal structures and excludes ordinary automated fasting.

## Round 2 · Meal structure and everyday life

Q28–Q38 accepted on 12 December 2026 as product design direction. Existing safety, evidence, consent and entitlement rules still apply.

| Decision | Accepted direction |
|---|---|
| Q28 · Meal structure | Offer approved three- or four-meal patterns suited to the pathway, including flexible slot names for shift workers. Protocols govern allocation. |
| Q29 · Timing | Offer scheduled times, flexible windows or routine anchors. Account for work, waking hours and usual meals. Explicit preferences take precedence over presentation defaults. |
| Q30 · Variety | Allow consistent, balanced or adventurous rotation separately for each meal type within approved constraints. |
| Q31 · Leftovers | Make planned reuse optional. Track cooked portions, later allocations, storage, reheating and refrigeration. Count ingredients once per cooking event. |
| Q32 · Cooking | Capture skill and available time by meal, weekday and weekend. Offer under 10, 10–20, 20–40 and over 40 minutes. Distinguish active time from elapsed time. |
| Q33 · Equipment | Record equipment and electricity limitations. Use approved alternative methods or recipes when equipment is unavailable. |
| Q34 · Budget | Offer economical, balanced and flexible choices. Defer rand estimates or reliable caps until suitable local price data exists. |
| Q35 · Preferences | Support love, enjoy, neutral, dislike and never eat by group, food and preparation. Never eat is mandatory. Model allergies and intolerances separately under governed rules. Explicit exceptions may refine flexible preferences only. |
| Q36 · Weekly routine | Support day-specific schedules, packed meals, family meals, eating out, braais and preparation days using approved alternatives. |
| Q37 · Grocery efficiency | Reuse ingredients, minimise waste and group the shopping list. Let participants mark pantry items and use reliable package sizes. Safety and nutrition take priority. |
| Q38 · Progressive profiling | Gather required health, safety, goals, exclusions, meal structure and essential limitations first. Offer quick practical preferences and optional detail later. Follow governed rules for changes to delivered plans. |

Product Law §21D and DEC-096–108 govern calculation, presentation, composition and versioning. No clinical values have been approved by these design decisions.

## Round 3 · Nutrition methodology

Q39–Q51 accepted as product design direction. Clinical values, formulas and thresholds remain subject to the applicable specialist review and approval.

| Decision | Accepted direction |
|---|---|
| Q39 · Protocols | Version the methodology for each supported pathway. Specialists configure and simulate parameters within engineering-defined capabilities. |
| Q40 · Energy inputs | Let each approved protocol specify the necessary inputs and expose a trace of calculations and adjustments to authorised reviewers. |
| Q41 · Macros | Support percentage, applicable weight, fixed, range, remainder and hybrid allocations with explicit precedence and conflict handling. |
| Q42 · Nutrients | Model core, extended and micronutrient information. Distinguish missing data from zero and specify the role of each nutrient per protocol. |
| Q43 · Periods | Support meal, day and week constraints and permitted variation. A weekly result cannot override a mandatory daily boundary. |
| Q44 · Distribution | Use approved meal distribution templates compatible with participant routines and the permitted meal structure. |
| Q45 · Exchanges | Calculate precise contributions internally and support approved food-specific exchange quantities. Food group membership alone does not establish equivalence. |
| Q46 · Portions | Select practical increments within bounds and validate the entire plan again after rounding. |
| Q47 · Tolerances | Separate mandatory, preferred and informational rules. Explain deviations and preserve evaluation periods. |
| Q48 · Composition | Evaluate approved food-group coverage, quality and rotation alongside nutrient totals. |
| Q49 · Simulator | Support synthetic individual and batch simulation, version comparison, rejection analysis, catalogue coverage and review before activation. |
| Q50 · Presentation | Offer simple, guided and detailed views where permitted. Explicit participant choice takes precedence over temperament defaults. Preserve the same nutritional plan. |
| Q51 · Navigation | Group Overview, Food library, Food data, Recipes, Components, Meal templates, Protocols, Exchanges, Rules, Simulator, Coverage and Reviews within Nutrition. Keep participant generation and delivery operations under Plans. |

See the [generation research](plan-generation-research.md) and [local review](plan-generation-local-review.md).

## Round 4 · Personalised plan generation

Q52–Q68 accepted as product design direction. Commercial remedies for confirmed catalogue infeasibility and material pre-delivery changes still require formal governance. No clinical values or capacity guarantees are established here.

| Decision | Accepted direction |
|---|---|
| Q52 · Readiness | Confirm the recipient’s input revision once. Re-evaluate on verified payment, completed intake, safety clearance and review changes. Start automatically only when all prerequisites remain current. |
| Q53 · Planning horizon | Optimise and validate the entire seven-day plan together. |
| Q54 · Priorities | Require safety, exclusions, nutritional boundaries and supported practical constraints together. Optimise preferences within those boundaries. Apply temperament to presentation only. |
| Q55 · Participant priorities | Let participants select up to three practical priorities to guide ranking. |
| Q56 · Selection | Filter approved versions, evaluate portion and nutrition fit, rank and reconsider across the week. Retain reasons and widen shortlists before concluding infeasibility. |
| Q57 · Adjustment | Use permitted ingredient adjustments, portion variants, accompanying components, approved equivalents or meal replacement. Preserve recipe integrity. |
| Q58 · Balancing | Revisit earlier portions, recipes or approved distribution templates when later slots cannot fit. Bound the search. |
| Q59 · Reproduction | Retain exact inputs, algorithm version and seed. Retry the same logical request reproducibly. Authorised new plans may vary with history and preferences. |
| Q60 · Alternatives | Aim for two or three approved alternatives per meal where available. Revalidate the current week, prior swaps, batches and groceries when selected. |
| Q61 · After delivery | Distinguish swaps, routine adjustments and new plans. Preserve original delivered versions and respect entitlement rules. |
| Q62 · Leftovers | Track cooking and consumption separately. Reconcile household servings, storage and leftovers without counting purchased ingredients twice. |
| Q63 · Validation | Independently validate complete plans, including current eligibility, rights, nutrition, practical constraints, approved content, portions and shopping. Reuse validation in simulations. |
| Q64 · Exceptions | Separate missing inputs, professional review, technical failure, exhausted search, proven infeasibility and changed safety authority. Show causes and permitted next steps to authorised staff. |
| Q65 · Performance | Precompute reusable approved recipe profiles and variants. Use Elixir, Ash, PostgreSQL and Oban for participant-specific generation. Measure before adding infrastructure. |
| Q66 · Progress | Show real durable progress, support leaving and returning, and notify on readiness. No fabricated percentages or delays. |
| Q67 · Inspector | Offer scoped inspection and isolated historical replay of inputs, versions, calculations, selection reasons, validation, timing and delivery outcomes. |
| Q68 · Coverage | Test synthetic cohorts on relevant changes and distinguish valid weeks, proven gaps, unresolved searches and validation failures. Use findings to prioritise recipes. |

## Round 5 · Recipe authoring and nutrition administration

Q69–Q85 accepted as product design direction. This record is independent of prototype coverage and production authorisation.

| Decision | Accepted direction |
|---|---|
| Q69 · Studio | Dedicated editor with contextual navigation, automatic drafts, completion status and live nutrition. |
| Q70 · Food picker | Search the approved catalogue first. Support favourites, recent items, aliases, barcode and source requests. Drafts may contain unresolved entries. Block automated use until verified. |
| Q71 · Ingredients | Inline quantities, conversions, ordering, grouping, duplication and advanced scaling. |
| Q72 · Analysis | Live batch, serving and 100 g summaries, nutrient contribution and change comparison with missing data flags. |
| Q73 · Components | Pin reusable component versions. Prevent cycles, expand underlying groceries and show impact before changes. |
| Q74 · Instructions | Reorderable steps with ingredient references, times, equipment, media and safety guidance. |
| Q75 · Media | Governed images, optional instructional video, attribution, focal point and alternative text. Requirements depend on intended use. |
| Q76 · Variations | Linked recipe families with individual nutrition, restrictions, methods and version comparisons. |
| Q77 · Classification | Record slot, cuisine, difficulty, affordability, season, equipment, practicality and verified dietary and storage attributes. |
| Q78 · Substitutions | Approved global equivalents with recipe-specific limits and impact review. |
| Q79 · Testing | Reuse plan validation for simulations across protocols, servings, restrictions, methods and equipment. |
| Q80 · Review | Risk-appropriate validation, nutrition and editorial review, feedback, approval, publication, supersession and withdrawal. |
| Q81 · Impact | Show affected dependencies and differences before activation. Protect issued versions and follow safety correction rules. |
| Q82 · Languages | Shared ingredient and calculation data, independently reviewed EN/AF content and translation status. |
| Q83 · Imports | Stage spreadsheet and pasted recipes as drafts. Check matches, duplicates and units before controlled review. |
| Q84 · Library | Gallery and management table with saved filters, assignments and bulk tools. |
| Q85 · Feedback | Optional scoped feedback and aggregated findings can inform ranking and content review. Preserve nutritional and safety authority. |


## Recipe Studio · prototype pass 1

Open Nutrition → Recipes. Search for “keker”, switch to Table, open Garden chickpea bowl and choose Create variation. Change the chickpea weight and compare the per-serving difference. Set three servings and a measured cooked batch weight to compare the batch and 100 g views. The sample assumes no nutrient loss during cooking.

Duplicate a food for a second preparation group. Each row stays editable while the planner receives the combined grams. Add English and Afrikaans steps, reorder them and choose a cover. Save the draft and inspect its link to the source recipe. Existing plan days retain the original until you explicitly place the draft.

The demo retains edits while navigating within the open page. Reloading clears recipe edits and local photos. Illustrative covers come from Unsplash. Scaling labels record intent only. Review, publication, approved component versions, import and automated suitability checks remain separate work. No participant data or production policies change.

## Nutrition Studio · prototype pass 2

Open Nutrition → Nutrition Studio → Simulator. Select All scenarios to compare the current draft rules with additional restrictions. Select a scenario and a day to inspect affected meals. Recipe coverage counts available candidates before nutritional checks, including drafts.

In Protocols, set the sample daily energy input and tolerance. Meal templates supports three meals or a fourth recipe repeated daily. Give each slot a distinct name and distribute 100% across the slots. Exchanges compares edible grams and applies a selected ratio to the simulation only. Constraints lets you set meal, day and week nutrient bounds, an excluded food and a preparation time cap. Apply each screen before navigating away. Save version keeps the settings in this tab. Both sides of a comparison use the current recipes, draft week and meal rules. Loading a previous method replaces the working settings.

These examples use a fixed energy input and the six sample values in the food library. The simulator checks energy in kJ, protein, carbohydrate, fat and fibre. Results describe the synthetic sample only. A clear day can coexist with a failed weekly limit. This pass does not prescribe targets, establish equivalent foods, calculate individual needs, approve content or issue plans. Reloading clears the simulated versions.

## Plan Studio · prototype pass 3

Open Plans → Plan Studio and choose Generate sample week. Change Monday’s breakfast, check the ingredient differences and choose a replacement. Open Shopping list to see the revised edible weights. Inspector → Run 1 → Replay original search compares the original meals, portions and nutrient values with a new calculation using the captured sample inputs. It leaves the edited week in place.

Try No milk or a 15-minute time cap with the original sample recipes to see gaps in breakfast or dinner coverage. Changing inputs makes the old result read-only. A professional review requirement or missing plan access pauses generation. These are synthetic examples and do not evaluate a real participant’s consent, payment or eligibility.

This browser prototype uses the Nutrition Studio checks and a bounded search. It tests 75%, 100% and 125% portions, keeping recipes with fixed or adjustable ingredients at their original size. The search checks up to 3,500 day combinations, then keeps up to 32 candidate weeks at each step. Failure to find a week is not proof that no solution exists. The settings are illustrative and have no clinical approval. Sample groceries cover one person without leftovers or pack rounding.

The prototype keeps runs in the open tab. It does not publish plans, consume entitlements, write to the application database or measure server capacity.

## Participant journey · prototype pass 4

Open NewYou-Participant.html directly, or go to Plans → Participant preview in NewYou-Operations.html and open the sample account. Use the admin entry to try settings changed in the same tab. The two standalone files do not share session state.

Choose a sample product, try payment confirmation and select a screening outcome. A pending payment, delayed access, missing information, a review requirement or an allergy concern keeps generation locked. No actual screening questions, personal data, payment or entitlement changes are involved. The assessment option illustrates the bundle at checkout only.

For a complete example, use Screening complete and None reported. Try a 15-minute cap to see the dinner coverage gap, then use Any duration. Confirm the choices and open the sample week. Change the language or guidance detail without changing meals. Log breakfast, tick ingredients and swap a meal. The replacement is checked against the seven-day plan. Changed grocery amounts and the replaced meal lose their check marks.

Save a check-in and a preference for the next eligible monthly review. The current week stays unchanged. The demo uses the working nutrition settings, existing meal rules and unedited original recipes. Simulated ingredient exchanges are excluded from this participant preview. All copy is for design review. The values and photos are illustrative. Reloading clears the journey.
