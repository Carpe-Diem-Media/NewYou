# Optional early-commencement authorization — EN/AF review candidate v0.2.0

**Status:** DRAFT / NOT PROFESSIONALLY APPROVED / HARD BLOCKED UNTIL PER-TRANSACTION LEGAL CLASSIFICATION<br>
**Candidate ID:** `NEWYOU-EARLY-COMMENCEMENT-AUTHORIZATION-EN-AF-RC-0.2.0`<br>
**Authority:** Proposed Product Law v1.22.0 §21A.6 "Statutory cooling-off and optional early commencement"; DEC-331. Adoption and professional review remain pending.<br>
**Relationship:** Successor candidate to [`EARLY_PERFORMANCE_INSTRUCTION_SHELL_BLOCKED_v0.1.0.md`](../../copy/commerce/checkout/EARLY_PERFORMANCE_INSTRUCTION_SHELL_BLOCKED_v0.1.0.md) (`LUX-ECTA-001`). That shell stays unchanged and blocked.

## Use condition

Offer this only after professional counsel has confirmed three things for the specific product and transaction type:

1. which statutory cooling-off right applies (ECTA s44, or CPA s16 for direct-marketing sales);
2. whether, and how far, commencement before the period ends lawfully affects that right (ECTA s42(2)); and
3. the exact consequence to state below.

Until then it is not displayed. Product Law selects no consequence of declining and no compulsory waiting period.

## Mandatory interaction rules (§21A.6)

- **Optional.** The control starts unticked. The participant can complete purchase without it unless counsel and Product approve a stated consequence.
- **Separate.** It is shown separately from Terms acceptance, Privacy presentation, payment confirmation and the pre-submission warning.
- **Before the event.** It is captured before the legally relevant commencement event. Counsel must identify that event, for example access to the questionnaire or delivery of results. It is never retrospective and never inferred from participation, a saved answer, final submission or delivery.
- **Right party.** It is given only by the legally authorized contracting party. Where a purchaser buys for someone else (gift or sponsored access), the participant cannot give it on the purchaser's behalf.
- **Recorded.** The record holds the exact disclosure version and locale, the authorizing party, the transaction and the time.
- **No waiver language.** The text must never say "I waive all cooling-off rights."

## English

> **Optional: start now**
>
> You may have a legal right to cancel this purchase within a cooling-off period of `{{cooling_off_period}}`.
>
> ☐ I ask `{{supplier_trading_name}}` to start providing `{{service_name}}` now, before that period ends. I understand that starting now `{{counsel_approved_consequence}}`. I understand this only applies to the extent South African law allows.
>
> This is optional and separate from accepting the Terms and from paying. It does not affect your other consumer rights, including remedies if the service is late, defective or not delivered.

## Afrikaans

> **Opsioneel: begin nou**
>
> Jy het moontlik ’n wetlike reg om hierdie aankoop binne ’n afkoeltydperk van `{{cooling_off_period}}` te kanselleer.
>
> ☐ Ek versoek `{{supplier_trading_name}}` om nou met die lewering van `{{service_name}}` te begin, voordat daardie tydperk verstryk. Ek verstaan dat as daar nou begin word, `{{counsel_approved_consequence}}`. Ek verstaan dit geld slegs in die mate wat die Suid-Afrikaanse reg toelaat.
>
> Dit is opsioneel en apart van die aanvaarding van die Bepalings en Voorwaardes en van betaling. Dit raak nie jou ander verbruikersregte nie, insluitend regsmiddele as die diens laat, gebrekkig of nie gelewer word nie.

## Unresolved parameters

- `{{cooling_off_period}}`: the applicable statutory period. ECTA s44 gives 7 days after receipt of goods, or after conclusion of the agreement for services. CPA s16 gives 5 business days for direct-marketing transactions. Counsel must confirm which applies.
- `{{counsel_approved_consequence}}`: must be drafted by counsel. It must not overstate the effect, and it must preserve remedies if no lawful exclusion applies.
- `{{supplier_trading_name}}`: depends on OQ-001.
