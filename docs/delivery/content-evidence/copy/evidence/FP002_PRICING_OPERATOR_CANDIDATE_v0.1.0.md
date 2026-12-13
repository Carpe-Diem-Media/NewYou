# WELL-211 · Commerce / Pricing & Offers · Operator copy v0.1.0

**Candidate. Development and production eligibility are both false.** Scope is authenticated, provider-disabled synthetic development under [FP-002 v0.5.0](../../../feature-contracts/fp-002/FP-002_FINAL_FEATURE_PACK_CONTRACT_v0.5.0.md) at `bfd769adcc80f32324580b34c0680dab06ef9ce7`. No participant copy, preview actions, production grants, launch values or release authority.

## Applicability

Operations owns the operator approval context. Content & Media governs the wording. Commerce owns the actions, amounts and outcomes. Identity owns access and verification facts. Readiness is NOW for Class A. The three shared Class B rows retain SHARED_BASELINE and reuse [registry](../COPY_REGISTRY.json) version 1 verbatim. Review them only for this context. Ordinary mechanical Class C text stays JIT.

Each row gives the semantic key, class, required context, exact English and exact Afrikaans. No substitutions or tokens. Show the selected product, immutable version, ZAR terms, applicable promotion, net component amounts and affected active version alongside the relevant decision. Read these facts from authorised current records. Keep the synthetic environment visible. Never use a generic heading alone as consent. Cancel dismisses an unsubmitted decision only.

```text
shared.confirm.approve.title | B | Bundle allocation only | Approve this item? | Keur hierdie item goed?
operator.pricing.allocation.body | A | Exact bundle split | Check the amount for each component after discounts. This approval covers only the split shown for this version. | Gaan die bedrag vir elke deel ná afslag na. Hierdie goedkeuring geld net vir die verdeling wat vir hierdie weergawe gewys word.
operator.pricing.allocation.action | A | Separate allocation approval | Approve allocation | Keur verdeling goed
operator.pricing.allocation.approved | A | Confirmed allocation approval | Allocation approved for this version. | Verdeling vir hierdie weergawe goedgekeur.
shared.confirm.publish.title | B | Exact eligible draft | Publish this version? | Publiseer hierdie weergawe?
operator.pricing.publish.body | A | Before approval and immediate activation | Approval makes this version active immediately for new quotes. It replaces any active version. Quotes for the previous version can no longer be accepted. | Sodra jy hierdie weergawe goedkeur, geld dit onmiddellik vir nuwe kwotasies. Dit vervang enige aktiewe weergawe. Kwotasies vir die vorige weergawe kan nie meer aanvaar word nie.
operator.pricing.publish.action | A | One decision | Approve and publish | Keur goed en publiseer
operator.pricing.withdraw.title | A | Selected active version | Withdraw this offer? | Trek hierdie aanbod terug?
operator.pricing.withdraw.body | A | Before withdrawal | No new quotes can be issued for this version. Outstanding quotes for it can no longer be accepted. No earlier version will become active again. | Geen nuwe kwotasies kan vir hierdie weergawe uitgereik word nie. Uitstaande kwotasies daarvoor kan nie meer aanvaar word nie. Geen vorige weergawe sal weer aktief word nie.
operator.pricing.history.body | A | Show in both publication and withdrawal confirmations | Accepted orders keep their original prices and allocations. Refunds use those original amounts. | Aanvaarde bestellings behou hul oorspronklike pryse en verdelings. Terugbetalings word op daardie oorspronklike bedrae gegrond.
operator.pricing.withdraw.action | A | Confirm withdrawal | Withdraw offer | Trek aanbod terug
shared.action.cancel | B | Dismiss before submission | Cancel | Kanselleer
operator.pricing.amount.invalid | A | Invalid currency, precision or price | Enter a price above zero in ZAR with no more than two decimal places. | Voer ’n prys bo nul in ZAR met hoogstens twee desimale plekke in.
operator.pricing.discount.invalid | A | Invalid discount | Check the discount for each component. It cannot be negative and must be less than the component’s list price. | Gaan die afslag vir elke deel na. Dit mag nie negatief wees nie en moet minder as die deel se lysprys wees.
operator.pricing.allocation.invalid | A | Missing or inconsistent split | Enter both component amounts. After discounts, they must add up to the bundle price. | Voer albei dele se bedrae in. Ná afslag moet die bedrae saam die bundelprys wees.
operator.pricing.promotion.invalid | A | Unverified promotion or saving | Check the promotion and any saving shown against the selected prices. | Vergelyk die promosie en enige aangeduide besparing met die gekose pryse.
operator.pricing.publish.ineligible | A | Required approval or disclosure unavailable | This version cannot be published. Check the required approvals and the English and Afrikaans disclosures. | Hierdie weergawe kan nie gepubliseer word nie. Gaan die vereiste goedkeurings en die Engelse en Afrikaanse openbaarmakings na.
operator.pricing.access.denied | A | Access denied or no longer authorised | You do not have permission to do this. | Jy het nie toestemming om dit te doen nie.
operator.pricing.session.required | A | Authentication required | Sign in again to continue. | Meld weer aan om voort te gaan.
operator.pricing.verification.required | A | Step-up required | Verify your identity again before continuing. | Verifieer weer jou identiteit voordat jy voortgaan.
operator.pricing.version.stale | A | Confirmed conflict without effect | The offer has changed. Review the latest version before continuing. | Die aanbod het verander. Gaan die jongste weergawe na voordat jy voortgaan.
operator.pricing.publish.success | A | Confirmed publication | This version was published. | Hierdie weergawe is gepubliseer.
operator.pricing.withdraw.success | A | Confirmed withdrawal | This version was withdrawn. | Hierdie weergawe is teruggetrek.
operator.pricing.change.failed | A | Confirmed no commercial effect | The change failed. No changes were made to the offer. | Die verandering het misluk. Die aanbod is nie gewysig nie.
operator.pricing.change.unknown | A | Outcome unresolved | We cannot confirm whether the change took effect. Do not submit it again. Check the offer history for confirmation. | Ons kan nie bevestig of die verandering in werking getree het nie. Moenie dit weer indien nie. Gaan die aanbodgeskiedenis na vir bevestiging.
```

## Evidence and safety

Use the shared approval heading with the allocation body and action only. Approval of a split does not establish publication. Publication and withdrawal each require their own title, body, history notice and action. Never present a separate activation step. Require current access before showing protected facts or history. On denial hide protected details, including whether an offer exists. Sign-in or verification never resubmits a decision.

Only authoritative, operation-bound outcomes permit success, conflict or confirmed failure. A timeout, lost acknowledgement or missing history row cannot establish failure. Keep unresolved actions from being submitted again while Commerce reconciles them. A delayed Audit outcome cannot undo a known committed change. Do not imply that a previously published version is still current.

Apply [copy governance](../GOVERNANCE.md) §§2, 6, 7 and 10. Require the exact pair, context and current approval. No silent fallback. Withhold affected actions when evidence is missing. Record the exact file digest and separate accountable decisions for owner wording for Operations, English, Afrikaans, Content & Media, Commerce and Identity (access, session, verification and protected disclosure guards). Preserve prior versions. No decision here confers runtime authority.
