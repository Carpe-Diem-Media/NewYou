# FP-003-VS-01-T02 | EN and AF wording for decision · v0.1.1

**CANDIDATE ONLY · No approval recorded · Ineligible for development or production.**

Proposed use is isolated synthetic TEST for the four self-reported or book-derived × Plan-only or bundle paths. This is a review aid. Only the EN and AF columns are participant text. Keys are provisional except for exact shared keys. The two matching JSON files pin the UTF-8 wording for a decision.

| Use | Key | English (South Africa) | Afrikaans |
|---|---|---|---|
| Language | `shared.language.change` | Change language | Verander taal |
| Language | `shared.language.english` | English | Engels |
| Language | `shared.language.afrikaans` | Afrikaans | Afrikaans |
| Entry | `temperament.declaration.title` | Your temperament profile | Jou temperamentprofiel |
| Entry | `temperament.declaration.intro` | Already know your temperament? Save what you know, then choose which profile to use. Saving a profile won’t change your current choice. | Ken jy reeds jou temperament? Stoor wat jy weet en kies dan watter profiel jy wil gebruik. As jy ’n profiel stoor, bly jou huidige keuse dieselfde. |
| Entry | `temperament.declaration.difference` | This profile is based on what you tell us. It gives you no digital scores or report and uses no assessment credit. | Hierdie profiel is gegrond op wat jy vir ons sê. Jy kry geen digitale tellings of verslag nie en jy gebruik geen assesseringskrediet nie. |
| Plan only | `temperament.declaration.plan_only` | This Plan purchase doesn’t include a digital assessment. | Hierdie Plan-aankoop sluit nie ’n digitale assessering in nie. |
| Bundle | `temperament.declaration.bundle` | Saving or choosing a profile does not use the assessment credit included in your bundle. If that credit is still available, you can use it later when you’re eligible. | As jy ’n profiel stoor of kies, gebruik jy nie die assesseringskrediet wat by jou pakket ingesluit is nie. As dié krediet nog beskikbaar is, kan jy dit later gebruik wanneer jy daarvoor kwalifiseer. |
| Both offers | `temperament.declaration.later` | Once you’ve chosen a profile, you can continue without taking a digital assessment now. If you’re eligible later, you can complete a digital assessment for your scores and report. | Sodra jy ’n profiel gekies het, kan jy voortgaan sonder om nou ’n digitale assessering te doen. As jy later kwalifiseer, kan jy ’n digitale assessering doen om jou tellings en verslag te kry. |
| Source | `temperament.declaration.origin` | How do you know your temperament? | Hoe weet jy wat jou temperament is? |
| Source and label | `temperament.declaration.self_reported` | My own description | My eie beskrywing |
| Source and label | `temperament.declaration.book_derived` | My result from the printed book | My uitslag uit die gedrukte boek |
| Colour | `temperament.declaration.primary` | Primary colour | Primêre kleur |
| Colour | `temperament.declaration.secondary` | Secondary colour (optional) | Sekondêre kleur (opsioneel) |
| Colour | `temperament.declaration.none` | No secondary colour | Geen sekondêre kleur nie |
| Colour | `temperament.declaration.red` | Red | Rooi |
| Colour | `temperament.declaration.yellow` | Yellow | Geel |
| Colour | `temperament.declaration.green` | Green | Groen |
| Colour | `temperament.declaration.blue` | Blue | Blou |
| Validation | `temperament.declaration.origin_required` | Choose where your profile comes from. | Kies waar jou profiel vandaan kom. |
| Validation | `temperament.declaration.primary_required` | Choose your primary colour. | Kies jou primêre kleur. |
| Validation | `temperament.declaration.secondary_invalid` | Choose a different secondary colour or leave it out. | Kies ’n ander sekondêre kleur of laat dit uit. |
| Declaration | `temperament.declaration.save` | Save profile | Stoor profiel |
| Pending | `shared.form.saving` | Saving… | Besig om te stoor… |
| Review | `temperament.declaration.saved` | Saved profile | Gestoorde profiel |
| Review | `temperament.declaration.choose` | Make this my current profile | Maak dit my huidige profiel |
| Leave | `shared.action.cancel` | Cancel | Kanselleer |
| Return | `shared.action.resume` | Resume | Hervat |
| Owner read | `temperament.declaration.current` | Your current profile | Jou huidige profiel |
| Current only | `temperament.declaration.guidance` | A tip to help you remember | ’n Wenk om jou te help onthou |
| Current only | `temperament.declaration.tip` | Try writing a reminder in your own words. Would a short sentence or a list of steps suit you better? | Probeer ’n herinnering in jou eie woorde skryf. Sal ’n kort sin of ’n lys stappe jou beter pas? |
| Handoff | `shared.action.continue` | Continue | Gaan voort |
| Unconfirmed | `temperament.declaration.unconfirmed` | We couldn’t confirm the change. Check your saved and current profiles before trying again. | Ons kon die verandering nie bevestig nie. Gaan jou gestoorde en huidige profiele na voordat jy weer probeer. |
| Recovery | `shared.action.retry` | Try again | Probeer weer |
| Withheld | `temperament.declaration.unavailable` | We can’t show this step right now. | Ons kan nie nou hierdie stap wys nie. |
| Language gap | `shared.language.required_unavailable` | Required content is unavailable in your selected language. Please try again later. | Vereiste inhoud is nie in jou gekose taal beskikbaar nie. Probeer asseblief later weer. |

## Scope of the decision

- Review the new Class A keys together under the Temperament-owned `assessment.family` inventory. Content & Media governs the copy. The Class B shared rows retain their existing candidate keys and wording. This packet changes no registry or approval state.
- Show the common explanation and only the offer sentence supported by current source facts. A Plan-only purchase says nothing about other credits. The bundle line describes the non-effect of saving or choosing and conditional later use; it never asserts a current balance, eligibility or expiry. The common later sentence does not imply an additional purchase. No purchase or assessment action is offered.
- Ask for a source and primary colour without preselection. A secondary colour is optional and distinct. Repeat the appropriate source label and text colour names on each confirmed profile, including beside the tip. Omit an absent secondary in the summary. Never use a swatch alone.
- Saving and choosing are separate. Show “Saved profile” only on confirmed owner evidence. Show the choice button only for a confirmed eligible profile that is not current. Cancel leaves the selection alone and does not erase an accepted declaration. Resume requires a fresh protected read. Never infer a winner from a submission or replay.
- Show the current heading, neutral reminder suggestion and continuation only after confirming the selected owner fact and permission for that step. The suggestion invites a preference and is not a colour-specific interpretation. It assigns no meaning to a colour and makes no clinical or personalised efficacy claim. Continue leads only to the permitted next step.
- Use the uncertain response only while still authorised and able to check saved and selected facts. Reconcile before retry. Otherwise clear protected content and use the same withheld message for unavailable, foreign, stale and restricted cases. Use the language-gap line only from a separately available approved shell in the selected language. Withhold the surface if even that line lacks approval. No fallback.

## Revision v0.1.1 — proposed corrections

Three string pairs revised after Master Gate review: bundle, later opportunity and reminder heading. All other 33 pairs unchanged. No approval recorded. The shared language-gap message still requires an independently eligible shell; no protected content may be shown in its absence.

## Decision requested

Record approval or corrections for this version, both locale file hashes, scope, source labels, colour terms, guidance and commercial meaning. Record content approval, methodology review, EN and AF language review and shared content-owner review. Confirm rights and any applicable specialist review. Review “assessment / assessering” and “assessment credit / assesseringskrediet” explicitly. Any wording change needs a new pinned decision. This packet confers no publication, lawful processing, proprietary source or release authority.
