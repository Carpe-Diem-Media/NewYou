# WELL-423 / #481: what a usage observation can prove

**Decision:** A participant action may qualify as evidence of Plan use only if the owning services record which delivered Plan version it relates to and establish that delivery happened first. A date alone does neither. This is a TEST-only source-evidence boundary, not a metric definition.

## What exists on this draft

- `FP005Lab.Journey.finish/5` returns the selected Plan digest and bilingual content pin. This is a value-only handoff; it does not commit or return a uniquely identified delivery occurrence. Its own joint test explicitly permits completing a copied open value again.
- `FP005Lab.Continuity.activate/3` changes the status of the current Plan in a value fixture. Re-reading an active status does not identify a new participant action or when one occurred. A library progress entry is not itself an activation receipt.
- `FP005Lab.Evidence.export/3` inventories observations within the caller's supplied permitted scope. Legacy actions without receipt ordering remain **unknown**, including when they arrive late or share a business date with a delivery. `dates` are observed dates, not qualifying usage days. An empty `actions` list does not prove zero real use. For the versioned, locked workspace fixture only, ordered delivery receipts and action versions support synthetic counts; unresolved observations or requests without ordered delivery leave both counts unknown. `definition: 1` identifies this LAB projection, not an FP-006 measurement rule.
- A fixture with two same-day requests observes one distinct delivery despite repeated attempts and duplicated delivery input; the payment-only request does not enter the delivery inventory. Reversing or rebuilding the supplied observations changes neither this attribution nor the unknown usage totals.
- The exporter does not retain input, substitute a previous view or reconstruct suppressed facts. The caller supplies the current view; `false` permission prevents export entirely. That fixture flag is not a production consent or suppression check.

## What the owners must supply before a production positive case can pass

| Source | Minimum evidence at its own successful operation |
| --- | --- |
| Plans delivery | Its existing request reference, immutable delivery receipt, and exact delivered version (including its content pin). A retry returns the same receipt. Generation or notification alone is insufficient. |
| Participant action owner | Its own committed action receipt and occurrence evidence, linked at the action to that exact delivery receipt and Plan version. Carry the owner-recorded occurrence/business-date provenance, not a reporting or retry timestamp. |
| Current permission and correction owners | The permitted current source view for rebuilding: omit superseded observations and do not read or reconstruct suppressed data. No raw answers, health details or journal content are needed. |

The source must prove the causal order, for example through the committed delivery receipt that the action owner actually used. Two independently numbered counters, equal dates, export order, wall-clock guesses, or a matching digest alone do not establish it. Missing, conflicting or unmappable provenance stays unknown.

**Follow-up, not implemented here:** add the owner receipts at their actual commit boundaries and verify a fresh and a repeated action, two Plan editions on the same day, reverse arrival, and an owner correction/suppression rebuild. Do not invent a request ID, clock or competing ledger in Analytics. AC-028/030/033/034 govern these distinctions; FP-006 owns any eventual qualifying window, numerator and denominator. No change to roles, clinical or financial rules, retention, or production.
