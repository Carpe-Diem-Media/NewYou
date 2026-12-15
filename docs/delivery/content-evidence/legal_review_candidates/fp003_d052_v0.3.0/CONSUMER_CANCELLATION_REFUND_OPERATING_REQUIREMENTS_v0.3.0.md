# Consumer cancellation and refund operating requirements v0.3.0

**Status:** DRAFT / NOT PROFESSIONALLY APPROVED / REQUIREMENTS CANDIDATE. Not implementation and not a ticket.<br>
**Authority:** Proposed Product Law v1.22.0 §§21A.6, 21A.10, 21B.3, 21R.2, 21R.6; DEC-313, DEC-314, DEC-315, DEC-329, DEC-330, DEC-331. Adoption and professional review remain pending.

These requirements restate the revised authority as operating obligations for future FP-002 and FP-003 implementation planning. They add no new business rule. Where they appear to, the governing text wins. This v0.3.0 candidate supersedes the corresponding v0.2.0 requirements; v0.2.0 and v0.1.0 remain immutable history.

## R1 — Ordinary Assessment refund boundary
- R1.1 Ordinary refund eligibility for the original paid Assessment component continues until final valid submission is durably accepted.
- R1.2 The first valid saved answer claims and holds the same credit but does not end ordinary refund eligibility or establish its cutoff. A binding refund or applicable current commercial restriction may still prevent a conflicting claim or exercise.
- R1.3 None of these establishes or resets the ordinary cutoff: purchase, access, first answer, any earlier saved answer, resume, ordinary unfinished-attempt expiry, same-credit release or reclaim, pending fulfilment, or loss of an acknowledgement.
- R1.4 Determine the lawful refundable amount for the original Assessment component from the immutable accepted allocation and authoritative correction history (§21R.1–21R.2; DEC-299, DEC-300, DEC-314). A prior refund, reversal or make-whole reduces only the same amount or obligation already satisfied. It does not disqualify every later lawful refund against the same payment collection. Preserve the original valid Assessment after duplicate-collection make-whole; preserve a valid Assessment component after an independent sibling-component refund; preserve remaining lawful refundable value after a partial correction; and assess independent accepted purchases separately. Do not satisfy the same amount or obligation twice. Reconcile known unresolved competing corrections before a conflicting refund action; do not treat the entire collection as ineligible.
- R1.4a The request must come from or for the authorised holder of the original payer/payment right. A legally authorised representative may act within the scope of that authority (§21R.2, DEC-314). The purchaser, participant or recipient role alone does not establish authority to exercise another person's rights.
- R1.5 These are not new discretionary refusal grounds. An irrevocably committed refund or applicable commercial restriction is an authority fence against conflicting action, not an inferred refund or arbitrary refusal.
- R1.6 Once the cutoff is established, it persists through fulfilment state. It never limits statutory, delay, deficient-service, technical-failure, duplicate-collection or make-whole remedies.

## R2 — Credit lifecycle
- R2.1 A first valid saved answer claims and holds the original paid credit. It does not consume the credit or establish the refund cutoff. An ordinary refund can still be requested and validly committed while this credit is held, before final submission.
- R2.2 Ordinary 30-elapsed-day unfinished-attempt expiry does not establish a cutoff, refund or forfeiture. It releases only the same still-outstanding right to available use under DEC-313. A confirmed qualifying refund or other closeout prevents expiry, release or replay from restoring the closed right.
- R2.3 A timely final submission accepted before the unfinished-attempt deadline is not unfinished participant work. The deadline does not expire or automatically release its outstanding paid fulfilment obligation (§21B.3, §21R.6).
- R2.4 There is no automatic time-based expiry of ordinary paid credits. Successful complete delivery of the full governed paid Assessment output and guidance, with durable authorised-participant availability, alone consumes the credit under DEC-313; report generation by itself is not complete delivery. A qualifying refund or separately governed lawful closeout has its distinct consequence.

## R3 — Final submission vs refund commitment
- R3.1 A refund request alone is not a commitment and does not prevent a first-answer claim unless another applicable restriction binds.
- R3.2 A binding refund that precedes first save prevents a conflicting claim or exercise. If first save is accepted first, the credit remains ordinarily refundable until final submission.
- R3.3 Final valid submission acceptance and an irrevocably committed ordinary refund for the same component cannot establish conflicting obligations. Preserve proof of both causal orders at their owning boundaries: the claim/current-right fence remains in VS03; the ordinary cutoff and refund commitment race is joined to final submission in VS04; integrated commercial correction and right consequences remain in VS06.
- R3.4 A qualifying confirmed component refund closes only its affected component right through the owning Entitlements consequence under §21R.2. Preserve independently valid sibling rights subject to mandatory remedies.
- R3.5 Pending, failed or ambiguous monetary outcome requires appropriate restriction and owner reconciliation. Do not infer refund success, right mutation, a new credit, a conflicting fulfilment, or a new terminal state. Once reconciliation establishes the actual outcome, apply that governed consequence without replay resurrection.

## R4 — Statutory cooling-off
- R4.1 Statutory cancellation is evaluated independently of R1 and takes precedence; ordinary claim, cutoff, refund commitment and credit state do not extinguish a mandatory statutory right.
- R4.2 Classification is made per transaction by an authorised legal determination. The system must not hard-code an exclusion.
- R4.3 Participation does not extinguish the right. A valid cancellation is honoured after delivery where no exclusion applies.
- R4.4 Optional early-commencement authorization must be all of the following:
  - optional and separate;
  - in English and Afrikaans;
  - captured before the commencement event;
  - given by the legally authorised contracting party;
  - recorded with version, locale, party, transaction and time.

  It is never inferred or retrospective.
- R4.5 Once an applicable statutory cancellation is legally effective, later participant action or delayed monetary settlement does not defeat that established right. To the extent required by the applicable remedy, prevent conflicting subsequent exercise, submission or fulfilment of the affected component. Approved legal authority determines legal effectiveness, notice, scope, restrictions and remedy classification. Do not prescribe a universal receipt timestamp or system terminal state.

## R5 — Disclosures
- R5.1 The checkout disclosure is shown before order placement, alongside review, correction and withdrawal controls.
- R5.2 The pre-submission warning is shown before every final submission of a paid attempt.
- R5.3 No disclosure may claim an exclusion, waiver, delivery time or refund method that has not been approved.
- R5.4 The pre-submission warning states that ordinary Assessment refund eligibility for the affected component ends only after NewYou accepts and records a valid final submission. An unsuccessful or rejected submission attempt does not establish the cutoff. It does not represent that statutory or other mandatory remedies end.

## R6 — Data boundaries
- R6.1 Commerce receives minimum owner evidence only: Temperament attests final submission and delivery facts; Entitlements attests right state. It never receives answers, scores or reports.

## R7 — Preservation
- R7.1 Preserve DEC-329, DEC-330, DEC-313, DEC-315, DEC-316, DEC-299 and DEC-328, the original allocation and sibling rights.

## R8 — Required lifecycle and proof composition
- R8.1 Cover an ordinary refund request before first save, including the distinction between a nonbinding request and an actual binding commitment competing with first save.
- R8.2 Cover first save accepted before a later ordinary refund request and commitment while the credit remains held and before final submission.
- R8.3 Cover refund commitment competing with valid final submission, including both actual commit orders, rollback/lost acknowledgement, and pending, failed and ambiguous monetary outcomes.
- R8.4 Cover confirmed qualifying component refund and the owning Entitlements right consequence; stale answer, submission, expiry, release, reclaim or replay must not create a new credit, conflicting fulfilment or resurrection.
- R8.5 Cover preservation of independently valid sibling rights, lawful original allocation, separate statutory cancellation and separate technical-failure remedies.
- R8.6 Preserve relevant A, B-R, B-D, B-C and recovery proof where the underlying claim still concerns authorization, contender ordering, durable commit/recovery, capacity, or replay. Obsolete D-052 tags alone do not remove a proof class.
- R8.7 Do not prescribe shared writes, a provider protocol, an arbitrary terminal state or transaction mechanics.

## R9 — Statutory and electronic-commerce review coverage
- R9.1 Determine the per-SKU and per-channel effect of CPA s16 and ECTA ss42–44. Do not assume every Assessment transaction qualifies for an ECTA exclusion or that participation itself ends a statutory right.
- R9.2 Assess CPA s17 for any advance booking, reservation or order behavior; applicability to the actual digital offer remains a counsel determination.
- R9.3 Complete the required plain-language and notice review under CPA ss22 and 48–54, including whether any limitation, cancellation boundary, remedy or pre-submission warning is fair, properly brought to the consumer's attention and consistent with service-quality obligations. No mandatory right is waived by the ordinary refund boundary.
- R9.4 Determine ECTA s23 dispatch/receipt treatment for the actual checkout acceptance, cancellation and authorization messages. The actual designated message systems and legally relevant times/places must be confirmed; this document does not invent them.
- R9.5 Review the active ECTA ss46–49 requirements applicable to actual order performance, governing-law wording, non-exclusion and complaint procedure. ECTA s45 is repealed and must not be cited as an active unsolicited-communications obligation. Under s46, counsel must assess the 30-day performance default unless another period is agreed, the consumer's seven-day written-notice cancellation right following non-performance, and notice/refund consequences if the service is unavailable against real delivery capability. ECTA s49 identifies the National Consumer Commission for Chapter VII supplier non-compliance; counsel must confirm the applicable complaint procedure. No five-minute or 24-hour promise is made here.
- R9.6 Review CPA ss63–65 for gift-code validity, underlying unredeemed prepaid value, amounts that remain consumer property and applicable duties to hold and account. The existing gift model remains unchanged; the 12-month code validity must not be treated as an approved forfeiture of purchased value.
- R9.7 Separately determine whether the supplier is a direct marketer under the CPA Amendment Regulations 2026 (R.7380, Government Gazette 54521, published 15 April 2026). If applicable, confirm registration and annual renewal, pre-emptive-block suppression, sender identity and registry-cleansing duties before any direct marketing. Review this separately from POPIA s69 electronic direct-marketing consent and opt-out requirements; no actual channel or registration status is asserted.

## Out of scope for this candidate
- Lifecycle implementation.
- Refund rail and method.
- Plan and Membership cutoffs.
- Ticket creation.
