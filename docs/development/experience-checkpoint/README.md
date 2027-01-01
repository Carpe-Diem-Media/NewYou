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
cp "$source_dir/media-omitted.svg" media-omitted.svg
patch -o NewYou-Participant.html NewYou-Operations.html < "$source_dir/participant.patch.txt"
```

Open either local HTML file in a fresh browser profile. Use fictional examples only. The prototypes store choices in the browser. They share the same interface, with the participant entry opening the plan journey. Neither file is served by Phoenix.

The sanitized review copy retains 88 USDA FoodData Central records, sample measures and a fictional product. Counts and search results differ from the full local originals. The patch holds the two differences between entry points.

**Media scope.** The twelve embedded JPEGs and one embedded font from the historical walkthrough are omitted, not licensed by this archive. Their twelve image slots use a single original, locally generated placeholder (`media-omitted.svg`), and the font uses the system fallback. Existing Heroicons MIT and historical Inter OFL attribution notices are retained. No embedded photo or font is shipped, and no original media rights, clinical method or release approval is asserted. Visual fidelity to the historical photos and font is deliberately not preserved. The dated design and walkthrough notes describe the historical originals; their references to Unsplash or NewYou photographs and earlier v1/v2/v3 files do not assert that any of those assets ship in this sanitized archive.

The following digests identify this sanitized review copy (including the reconstructed participant entry):

| File | SHA-256 |
|---|---|
| NewYou-Operations.html | 5f39522304a0cca072f99fc93099e3256a842f40a5038b4396cd616d017bf9e7 |
| NewYou-Participant.html | afc441c0a4c7abefcd8053710e339b07ee5b5e3c0744a29f54203ee6bb212f29 |
| media-omitted.svg | cee84a6aff46b1240a52a3eb5a66e07e72482fb8b152284cc6247de24980ec08 |

For historical provenance only, the original local files were recorded with the following SHA-256 digests. They are not digests of the sanitized copies, nor a claim that the original media can be republished.

| File | SHA-256 |
|---|---|
| NewYou-Operations.html | 28167ae77aae3285a3fc34b69b0ebcf53b639ea51a1199200331789dbbacef6a |
| NewYou-Participant.html | 491e9e0025d966ad13b96e6558fa41c9a99353c050f22702b6a814da95da1f66 |
