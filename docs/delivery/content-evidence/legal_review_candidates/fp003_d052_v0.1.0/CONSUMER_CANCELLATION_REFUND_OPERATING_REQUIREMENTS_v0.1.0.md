# Consumer cancellation and refund operating requirements v0.1.0

**Status:** DRAFT / NOT PROFESSIONALLY APPROVED / REQUIREMENTS CANDIDATE. Not implementation and not a ticket.<br>
**Authority:** Product Law v1.22.0 §§21A.6, 21A.10, 21R.6; DEC-313, DEC-314, DEC-315, DEC-329, DEC-330, DEC-331

These requirements restate the revised authority as operating obligations for future FP-002 and FP-003 implementation planning. They add no new business rule. Where they appear to, the governing text wins.

## R1 — Ordinary Assessment refund boundary
- R1.1 The only ordinary cutoff event is the final valid, durably accepted questionnaire submission for that credit.
- R1.2 None of these are cutoff events: purchase, access, first answer, any saved answer, resume, 30-day expiry, release or reclaim of a credit, or pending, delayed or failed fulfilment.
- R1.3 Permitted refusal constraints are exhaustive:
  - unauthorised claimant (§21R.2, DEC-314);
  - allocation not immutable or already accepted (§21R.1, DEC-299);
  - prior refund, reversal or make-whole of the same collection;
  - a known unresolved correction, which is reconciled first and then decided.
- R1.4 Once the cutoff is established, it persists through fulfilment state. It never limits statutory, delay, defect, technical-failure, duplicate-collection or make-whole remedies.

## R2 — Credit lifecycle
- R2.1 The first answer claims and holds the credit. It does not set the cutoff.
- R2.2 30-day unfinished expiry releases the credit to available. It causes no cutoff, refund or forfeiture.
- R2.3 There is no automatic time-based expiry of ordinary paid credits. Closeout happens only through delivery consumption (DEC-313), a governed refund, another governed commercial path or another lawful closeout.

## R3 — Final submission vs refund commitment
- R3.1 At most one of these is durably effective for a credit: final submission acceptance, or an irrevocably committed ordinary refund.
- R3.2 A refund *request* is not a commitment.
- R3.3 Indeterminate outcome: restrict the credit and reconcile. Add no new terminal state and remove no remedy.

## R4 — Statutory cooling-off
- R4.1 Statutory cancellation is evaluated independently of R1 and takes precedence.
- R4.2 Classification is made per transaction by an authorised legal determination. The system must not hard-code an exclusion.
- R4.3 Participation does not extinguish the right. A valid cancellation is honoured after delivery where no exclusion applies.
- R4.4 Optional early-commencement authorization must be all of the following:
  - optional and separate;
  - in English and Afrikaans;
  - captured before the commencement event;
  - given by the legally authorised contracting party;
  - recorded with version, locale, party, transaction and time.

  It is never inferred or retrospective.

## R5 — Disclosures
- R5.1 The checkout disclosure is shown before order placement, alongside review, correction and withdrawal controls.
- R5.2 The pre-submission warning is shown before every final submission of a paid attempt.
- R5.3 No disclosure may claim an exclusion, waiver, delivery time or refund method that has not been approved.

## R6 — Data boundaries
- R6.1 Commerce receives minimum owner evidence only: Temperament attests final submission and delivery facts; Entitlements attests right state. It never receives answers, scores or reports.

## R7 — Preservation
- R7.1 Preserve DEC-329, DEC-330, DEC-313, DEC-315, DEC-316, DEC-299 and DEC-328, the original allocation and sibling rights.

## Out of scope for this candidate
- Lifecycle implementation.
- Refund rail and method.
- Plan and Membership cutoffs.
- Ticket creation.
