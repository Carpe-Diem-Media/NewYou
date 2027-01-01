# NewYou food data architecture

12 December 2026 · Design proposal for FP-005 · [Local source inventory](food-source-inventory.md) · [Benchmark evidence](food-search-results.md)

## Recommendation

Keep one NewYou application, its existing Repo and PostgreSQL. Give recipe authors a small, bilingual catalogue of reviewed foods. Give authorised reviewers a separate search of source evidence. A person adding chicken to a recipe should see preparation, edible weight and approved nutrients. A person investigating a value should see the supplier, release, exact row, measurement method and review history. The two screens can share a LiveView search component while calling different Ash read actions.

The current prototype is a design reference. Its 36 initial ingredients, invented flags, demo role switch, independent kJ and kcal fields, permissive review buttons and browser state do not constitute production approvals or clinical rules. Keep the existing prototype available for comparison.

## Ownership and version boundaries

| Responsibility | Proposed placement |
|---|---|
| Source evidence, matching, nutrient basis and calculations | Private resources inside Plans & Nutrition for evidence used by calculation protocols. Confirm the catalogue boundary during FP-005 JIT. No separate food service. |
| Recipe master, bilingual names, instructions, translations and publication | Content & Media. Recipe versions reference exact nutrient-bearing revisions and ingredient quantities. Keep editorial publication separate from nutrition approval. |
| Eligibility, exclusions and current-use restrictions | Safety & Eligibility and Health Records through governed interfaces. The picker cannot establish participant eligibility. |
| Generation, portion selection, substitutions, review and immutable delivered versions | Plans & Nutrition. Capture authorised inputs separately from exact dependencies selected for the result. Recheck required current authority before delivery. |
| Personalisation | Temperament may change presentation and pacing. It cannot change energy, allergy constraints, food exclusions or safety outcomes. |

These are proposed internal resource boundaries. Product Law §21D and Domain Map §§6.6–6.7 govern the outcomes. The existing domains on main do not yet include Plans & Nutrition or Content & Media. Do not place records in Commerce, Identity or a web component for convenience.

## What should be stored

| Proposed record | Identity and minimum useful data |
|---|---|
| Source release | Provider, dataset, edition, artifact digest, acquired time, storage reference, provenance, permitted use, parser and nutrient-map versions. A changed file under the same edition is a separate artifact. |
| Import run | Release plus mapping version and run identity, status, checkpoint, accepted/quarantined counts, failure reason. Retrying the same run must not duplicate rows. |
| Source food | Release and native record ID. Retain source wording, state, measurement basis, raw evidence locator and row digest. Keep a barcode as text with leading zeros. Preserve duplicates for review. |
| Source observation | Source food, original nutrient identifier, method, original unit, denominator, amount or missing-value reason. Retain conflicting methods independently. |
| Food and food revision | Stable internal ID and immutable revision. Distinguish raw, cooked, drained, edible fraction, preparation and branded formulation. Store reviewed evidence links, explicit restrictions status and the effective calculation basis. |
| Measure | Food revision, unit, preparation, factor, applicable region, evidence and approval. Distinguish density, household portion, yield and nutrient retention. |
| Review decision | Candidate, selected revision, decision, reason, actor, time and expected revision. Links do not overwrite existing nutrient values. |

Use AshPostgres identities backed by unique indexes on actual identifiers. Treat spelling, translations, brand and barcode as matching evidence. Never deduplicate on a normalised label alone. A generic avocado and a specific cultivar may need different revisions or foods. Keep source disappearance distinct from a governed withdrawal.

### Calculation contract

1. Map each source using dataset-specific nutrient codes and method definitions. For example, the local FNDDS CSV uses 203 for protein while SR Legacy uses 1003. Preserve source precision. A missing or trace value is distinct from zero. Quarantine negative values, conflicting identities and unknown bases for review. Missing required facts exclude a candidate from the affected use.
2. Use decimal arithmetic in Elixir and numeric storage. Carry the original per-100-g, per-100-ml or per-serving basis. Convert only with an applicable approved factor. For a per-100-g edible food, contribution equals edible grams × value / 100. Sum before applying protocol rounding. Keep unrounded calculation evidence.
3. Select one authoritative energy basis per approved revision under a versioned protocol. Preserve both reported readings and flag discrepancies. Derive the alternate display deterministically. Default to kJ for South Africa. Switching units never regenerates a plan. The prototype's fallback conversion and rounding are examples only.
4. A density converts volume to mass. A cooked yield changes mass. Neither proves retained nutrients. Never apply a raw-to-cooked adjustment to a record already measured cooked. Where no factor is approved, request the weight in the named state.
5. A recipe version pins food revisions, quantities, preparation and yield assumptions. A generated plan pins recipe, protocol, substitution, safety basis and content versions. Replacing a source creates a candidate revision. Previously issued plans remain explainable. Current safety restrictions can still prevent use.
6. Example regression fixture from SR Legacy records 171077 and 171705. With 150 g raw boneless skinless chicken breast and 50 g raw avocado, protein is 34.75 g, carbohydrate is 4.265 g and fat is 11.26 g before presentation rounding. This checks arithmetic only.

## Ash, Elixir and Phoenix implementation

Use the pinned stack on main. Ash 3.40.1, AshPostgres 2.16.0, AshOban 0.10.3, Oban 2.24.2, Phoenix 1.8.18 and LiveView 1.2.16. Follow the existing Ash.Policy.Authorizer, domain interface and keyset examples. The names below describe proposed interfaces, not installed APIs.

- **Read** through actor-aware Ash actions such as search_catalogue, search_sources, lookup_barcode and list_review_candidates. Select only IDs, display labels, preparation, status and required summary fields. Fetch full observations only on inspection. Apply scope and visibility in the action before pagination.
- **Write** through owning domain actions such as register_release, stage_chunk, propose_match, approve_revision and withdraw_revision. Validate allowed transitions and expected revision atomically. Reject stale approvals and unauthorised direct calls. Recheck dependencies inside the final action. A browser ID conveys no permission.
- **Authorise** by governed role, scope and relevant relationship. Separate discovery, import, editorial and nutrition approval capabilities. Enforce independent approval where policy requires it. Use synthetic role-bearing identities in development. Platform administrator status cannot stand in for nutrition authority.
- **Run imports** through durable AshOban triggers or a bounded Oban worker calling the domain. Stream with Elixir File and Stream, incremental gzip decoding and a JSON decoder. Handle line fragments across chunks. Keep bounded batches and use Ash.bulk_create with explicit error handling where the resource supports it. Compare accepted, skipped and rejected totals before exposing a release. Postgrex COPY in the benchmark touches a temporary diagnostic table only.
- **Search in LiveView** using a shared HEEx input and result component, phx-change with a short debounce, start_async for expensive reads and a request identity to discard stale responses. Reset the cursor when scope, filter or query changes. Use a bounded LiveView stream, stable DOM IDs and keyset pagination. Preserve the recipe form in LiveView state during searches. Recheck the revision and its suitability at save. Keep participant data out of search logs, autocomplete and URLs.

### Release lifecycle

Register → stage → validate → review → activate. Mark failed batches resumable with deterministic row keys. Save the checkpoint only with committed work. For gzip, resume from a validated chunk boundary or replay and skip confirmed rows. Arbitrary compressed offsets are unsafe. A retry can repeat processing without creating new decisions. Keep invalid rows quarantined with source locations. A failed or incomplete release leaves the prior active release in use.

Activate a validated release by atomically switching its scoped reference. Candidate food revisions still require their own review. Compare changed digests and versioned mappings, including corrections under an existing provider ID. Never infer removals from a partial feed. A rollback selects a prior eligible release through an audited action. A withdrawal prevents new selection and follows governed impact review for existing users. Avoid copying entire participant histories into the import system.

Use the owner’s transaction for authoritative state. Consider Ash Signals only for genuinely independent downstream reactions such as refreshing discovery projections. Immutable revisions and explicit effective references currently cover the history requirement. No additional temporal framework, Redis, vector store or external search server is justified by this design.


## Search contract

| Entry point | Data and ranking | Operator behaviour |
|---|---|---|
| Recipe editor | Only selectable catalogue revisions, state and language included. Exact ID or approved alias first, then word matches, then stable label and revision ID. | Keep the draft, grams, notes and focus. Show unavailable items with actionable reasons only where authorised. |
| Food review | Source release, provider, native ID, flags and observed values. Filter by state, group and missing data. | Compare per the same denominator and method. Show missing, reported and calculated values separately. Explicitly choose a match. |
| Product lookup | Text barcode equality first. Brand and name token search with a visible South Africa filter. Preserve leading zeros. | No silent widening to other markets. Provide an explicit global option. Country tag indicates discovery context, not origin or retail availability. |
| Plan use | Fetch exact immutable dependencies and current restrictions through domain interfaces. | No fuzzy matching at generation time. Never substitute the next search hit for an unavailable food. |

Keep original strings intact. Normalise a separate search representation with Elixir Unicode normalisation, case folding, consistent punctuation handling and whitespace collapse. Index English and Afrikaans aliases explicitly. Map hoenderbors to a reviewed food ID instead of inventing translations. Treat diacritics as a discovery aid. Do not use normalised strings for durable identity. Distinguish raw from prepared records in both the query filters and the display.

Start with a B-tree on the barcode projection and a B-tree on provider, release and native ID. Use PostgreSQL full-text search with simple tokenisation for brand and product names. Build parameterised word queries, with a controlled final-token prefix for partial typing. Do not pass arbitrary user input to tsquery syntax. Use GIN on the matching vector expression. Query a bounded page with a stable unique tie-breaker. An exact barcode does not require text search. The local measurement uses simplified ordering by code, with no relevance ranking. [PostgreSQL 18 text search indexes](https://www.postgresql.org/docs/18/textsearch-indexes.html)

Keep indexed expressions and query expressions identical. A partial index for a frequently used South African subset is useful only if the query implies its predicate. Inspect actual AshPostgres queries for that property. A nullable market filter expressed as one generic OR can prevent selection of a partial index. Use distinct named actions or fixed scoped filters. Full-text token matching does not guarantee arbitrary substring or typo matching. Evaluate trigrams only against specific missed searches. DevCore reported pg_trgm and unaccent available but not installed.

### Delivery order when authorised

1. Establish the minimum approved nutrient definitions, unit mapping and role boundaries. Use the 36 linked foods and a small reviewed ZA fixture. Ensure replay, stale decisions, missing inputs and restricted access are covered.
2. Add release staging, candidate review, immutable revisions and the English/Afrikaans catalogue picker. Prove that linking preserves values, and that a withdrawn food cannot silently enter a new plan. Independently verify the production path against Ash-generated SQL and LiveView latency.
3. Add version-pinned recipes and measures, then deterministic three- or four-slot plans. Confirm one authoritative energy value, protocol rounding, approved substitution groups and immutable programme outcomes. Keep hard restrictions independent of preferences.
4. Bring in approved branded releases incrementally once source rights and quality checks are settled. If global lookup is unnecessary at launch, retain just the reviewed scope and a controlled discovery path. Keep imported evidence segregated from user records.

### Operational proof

Instrument release throughput, rejected counts by reason, replay counts, query duration, returned row count and DB queue time using the existing telemetry stack. Avoid raw search strings, health attributes or individual identifiers. Test realistic concurrency with the rest of NewYou before setting a latency commitment. A synthetic benchmark cannot set an SLA. For upgrades, compare the same data snapshot, query distribution, indexes, machine and plans.

### Authority checked

- Carpe-Diem-Media/NewYou main at 6d9df714f35fb623820801a8519dfd7d43954c46. Product Law v1.22.0 §§15.1A–B and 21D, Architecture v1.1.1 launch topology, Domain Map v1.2.0 §§6.6–6.7, Roadmap v1.2.5 FP-005. The health, safety and plans pre-JIT v0.1.2 is working guidance only.
- main config/config.exs lists the active domains. Reviewed lib/new_you/repo.ex, lib/new_you/commerce/fixture_refund.ex, the locked dependencies and installed Ash bulk action, AshOban trigger, LiveView stream and async implementations. Keyset pagination and policies already have examples in the repository.
- WELL-24 and WELL-25 were Backlog. FP-005 depends on FP-004. This is a local architecture proposal and performance investigation. It does not change governance, create a new domain, confer rights, or start an implementation ticket.


## Decision after the full export test

[Measured query plans and timings](food-search-results.md) support a non-unique barcode B-tree and a small partial GIN index for South African product searches. Use a separate global text search action with a full GIN index when global discovery is enabled. Default the product picker to ZA with a visible scope selector. Keep direct barcode lookup global. Show all candidate releases for an ambiguous code and require explicit review. The 61 repeated barcode occurrences are a concrete reason to keep source identity independent of product codes.
