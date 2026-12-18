# NewYou experience checkpoint · 12 December 2026

WELL-316 preserves the founder's prototype decisions and the research behind them. Start with health, meals, practical plans and wellness. Temperament can change how guidance is presented. It cannot change nutrition, eligibility or access.

## Design record

- [Operator discovery](admin-reconnaissance-2026-12-12.md) and [decisions 1–12](admin-design-decisions-01.md)
- [Health and plans, 13–20](admin-design-decisions-02.md)
- [Nutrition, recipes and plan generation, 21–85](admin-design-decisions-03.md)
- [Participant experience, 86–95](participant-discovery-round-01.md)
- [Backend proposal](backend-architecture-and-delivery.md) and [21 draft work items](backend-ticket-drafts.csv). Check current Plane dependencies before scheduling any of them.

## Research

Read the [food inventory](food-source-inventory.md), [data proposal](food-data-architecture.md), [search observations](food-search-results.md) and [query plans](food-search-plans.txt) together. The [research brief](plan-generation-research-handoff.md), [report](plan-generation-research.md) and [local review](plan-generation-local-review.md) distinguish estimates from observations. Search timings do not establish generation capacity. References to local tools and previous snapshots identify historical evidence.

These records grant no clinical, commercial or release approval. Check current governance before relying on the proposals, particularly the remedy for an infeasible catalogue and the effect of changed requirements on an unused right.

## Offline walkthrough

Run these commands from the checkpoint directory.

```sh
source_dir="$PWD"
cd "$(mktemp -d)"
cp "$source_dir/NewYou-Operations.html.txt" NewYou-Operations.html
patch -o NewYou-Participant.html NewYou-Operations.html < "$source_dir/participant.patch.txt"
```

Open either local HTML file in a fresh browser profile. Use fictional examples only. The prototypes store choices in the browser. They share the same interface, with the participant entry opening the plan journey. Neither file is served by Phoenix.

The review copy retains 88 USDA FoodData Central records, sample measures and a fictional product. Counts and search results differ from the full local originals. The patch holds the two differences between entry points. The original files remain on the design workstation with these SHA-256 digests.

| File | SHA-256 |
|---|---|
| NewYou-Operations.html | 28167ae77aae3285a3fc34b69b0ebcf53b639ea51a1199200331789dbbacef6a |
| NewYou-Participant.html | 491e9e0025d966ad13b96e6558fa41c9a99353c050f22702b6a814da95da1f66 |
