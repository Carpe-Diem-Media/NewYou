# WELL-211 · FP-002 pricing disclosures v0.1.0

**Candidate only. No development or production eligibility.** This supplement requests one change to [S2 v0.2.0](FP002_S2_CHECKOUT_BROWSER_COPY_APPROVED_v0.2.0.json) for provider-disabled synthetic product selection and checkout. Replace the fixed fixture amounts and split in its proof scope with exact versioned ZAR terms. Preserve all other restrictions, including the exclusions for shared actions. The [policy decision](https://app.plane.so/symphony-development/browse/WELL-211#comment-65061628-5662-4ed9-914b-c0bc2f368e49) does not approve this use.

## Exact bilingual reuse

The table reproduces the affected templates verbatim. S2 SHA-256 `05bd083893e90ada04611ebcabb102ad61e00472a88c3becba430c0863c32bd9` pins the locale digests and the [product wording index](FP002_PRODUCT_AND_OFFER_PAGES_BROWSER_COPY_OWNER_APPROVED_v0.1.0.json) pins the [original strings](sources/FP002_PRODUCT_AND_OFFER_PAGES_EN_AF_COPY_CANDIDATE_v0.1.0.json). Unchanged product titles, order controls, eligibility, payment and refund messages retain their existing contexts and guards.

| Semantic key | English | Afrikaans |
| --- | --- | --- |
| `commerce.product.catalogue.price.value` | {{active_price}} | {{active_price}} |
| `commerce.product.catalogue.price.saving` | Save {{bundle_saving}} compared with buying both products separately. | Spaar {{bundle_saving}} teenoor die afsonderlike aankoop van albei produkte. |
| `commerce.product.bundle.allocation.title` | How the bundle price is divided | Hoe die bundelprys verdeel word |
| `commerce.product.bundle.allocation.intro` | Before you pay, we will show the amount assigned to the assessment and the amount assigned to the plan. These amounts will be recorded with your accepted order. | Voordat jy betaal, sal ons wys watter bedrag aan die assessering en watter bedrag aan die plan toegewys word. Hierdie bedrae sal saam met jou aanvaarde bestelling vasgelê word. |
| `commerce.product.bundle.allocation.assessment` | Assessment part: {{assessment_component_amount}} | Assesseringsdeel: {{assessment_component_amount}} |
| `commerce.product.bundle.allocation.plan` | Plan part: {{plan_component_amount}} | Plandeel: {{plan_component_amount}} |
| `commerce.checkout.review.total` | Total: {{active_price}} | Totaal: {{active_price}} |

## Rendering conditions

- Format integer minor units as ZAR with two fractional digits, decimal point in EN and comma in AF. Use only the listed tokens in each locale. No browser-supplied amounts, floating-point arithmetic or language fallback.
- `{{active_price}}` shows the effective Assessment, Plan or bundle total on selection and the exact quoted total at review. After acceptance use only the accepted snapshot.
- Show the allocation heading, introduction and both parts together before bundle acceptance. `{{assessment_component_amount}}` and `{{plan_component_amount}}` are the two net amounts from the same approved allocation after governed discounts. Their sum must equal the displayed bundle total.
- Show the saving sentence only for a verified positive `{{bundle_saving}}` equal to the comparable standalone Assessment and Plan totals less the bundle total in the same versioned price set. A promotion identifier or discount alone cannot substantiate that comparison. Omit an unsupported optional claim. If the offer requires it, withhold the offer.
- Bind each locale's exact template digest and approval to the product, offer version, currency, total, applicable promotion, allocation version, component terms and comparison sources. Revalidate the binding at activation and acceptance. Missing, withdrawn, stale or incompatible required evidence closes the affected action. Preserve the accepted language, disclosure identity and original terms for history. Never substitute a later template or current price.

## Decision requested

Record the SHA-256 of this complete file, applicable capacity, decision, scope and restrictions for each of the following. One accountable person may attest to capacities they hold. Keep each decision attributable.

1. English and Afrikaans language owners, separately, confirm the unchanged strings for these variable amounts and locale formats.
2. Content & Media approves this exact paired use, token conditions and version binding for synthetic development.
3. Commerce approves the variable ZAR, allocation, comparison and disclosure conditions for the three existing products.

These decisions concern template applicability. Each offer still needs its own exact Commerce and disclosure bindings. No change to entitlement claims, clinical or licensed content, legal terms, personal data, promotional policy or release scope is requested. Preserve the original evidence and record approvals separately. A change to this packet requires a new review identity.
