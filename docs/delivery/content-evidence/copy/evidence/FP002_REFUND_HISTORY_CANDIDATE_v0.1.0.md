# FP-002 participant refund-history candidate v0.1.0

WELL-277 review artifact. Status: candidate. Development eligibility: false. Production eligibility: false. Baseline: integrated NewYou main `5759824c2b81cc5344a4458958d777314a4b6b61`. Authority: Product §§21R.1–21R.2 and DEC-328, FP-002 final v0.4.0 minimum disclosure and Audit rules, copy GOVERNANCE.md §§6 and 8, glossary and Frontend Experience System v1.0.1. Wording source: the [owner wording decision record](https://app.plane.so/symphony-development/browse/WELL-277#comment-6fc7abff-a2f9-4a32-a6fd-a58b0eb73c14), which follows [Master Gate disposition MG-277-01 to MG-277-03](https://app.plane.so/symphony-development/browse/WELL-277#comment-14f316cf-6b26-4fc2-b8b5-932f8ffd3a8e). That record is not a capacity receipt. Pin the complete artifact digest at review. Any text, token, applicability or version change requires a new review identity.

This is a separate packet. It does not edit `FP002_S2_CHECKOUT_BROWSER_COPY_APPROVED_v0.2.0.json` or its candidate. The S2 bytes, digests and accepted checkout disclosure identities stay unchanged. Registry family `commerce.refund.family` remains a `draft` stub until a separate approved packet exists.

## Scope

Payer refund history on the existing provider-disabled TEST bundle self-purchase checkout status page. Only the original verified primary payment and its non-dispatchable local Finance component refund obligations are in scope. The payer is the participant who accepted and paid for the bundle for themselves.

Financial lifecycle for one component refund: no applicable refund, owed, processed. A refund read that is unavailable is a presentation availability state, not a financial state. Owed never renders as processing or in progress.

## State applicability

| Owner fact | Render |
|---|---|
| Authorised read confirms no applicable component refund | No refund heading and no refund line |
| Component refund owed | `commerce.refund.history.title`, then `commerce.refund.{component}.owed` |
| Component refund processed. Acknowledgement has no effect on rendering | `commerce.refund.history.title`, then `commerce.refund.{component}.processed` |
| Authorised refund read unavailable, incomplete or failing required evidence | `commerce.refund.history.title`, then `commerce.refund.history.unavailable`, with no amount or component |
| Request not authorised for the payer view | No refund heading or line. Existing S2 `commerce.checkout.session.required` or `commerce.checkout.status.unavailable` applies. The response reveals neither existence nor amount |

`{component}` is `assessment` or `plan`. Render at most one line per refunded component, in Assessment then Plan order. The payment line, receipt amount and entitlement lines keep their existing S2 keys and stay separate from refund lines.

## Token

`{{refund_amount}}` is the locale-formatted ZAR amount from the Commerce-owned refund record's minor units and currency, using the same formatter as `{{active_price}}`. Both locales of every component key require exactly this one token. The title and unavailable keys take no token. Never derive the amount from current pricing, the entitlement state, aggregate purchase `correction_status` or the receipt total. An unknown component, currency, amount, state or locale fails closed to the unavailable line or to no refund section.

## Exact candidate strings

Each record gives semantic key, rendering condition, English and Afrikaans. The companion hash index records each locale digest. All six keys are Class A.

```text
commerce.refund.history.title | heading for an authorised refund section | Refunds | Terugbetalings
commerce.refund.assessment.owed | Assessment component refund owed, payer only | A refund of {{refund_amount}} for the assessment part of your order is due to you. | ’n Terugbetaling van {{refund_amount}} vir die assesseringsdeel van jou bestelling is aan jou verskuldig.
commerce.refund.plan.owed | Plan component refund owed, payer only | A refund of {{refund_amount}} for the plan part of your order is due to you. | ’n Terugbetaling van {{refund_amount}} vir die plandeel van jou bestelling is aan jou verskuldig.
commerce.refund.assessment.processed | Assessment component refund processed, payer only | A refund of {{refund_amount}} for the assessment part of your order has been processed. | ’n Terugbetaling van {{refund_amount}} vir die assesseringsdeel van jou bestelling is verwerk.
commerce.refund.plan.processed | Plan component refund processed, payer only | A refund of {{refund_amount}} for the plan part of your order has been processed. | ’n Terugbetaling van {{refund_amount}} vir die plandeel van jou bestelling is verwerk.
commerce.refund.history.unavailable | authorised refund read unavailable | Refund information is currently unavailable. | Inligting oor terugbetalings is tans nie beskikbaar nie.
```

## Source and disclosure restrictions

- Commerce owns the refund amount, component, currency and status. Entitlements alone decides current access. A refund line never states or implies access.
- The accepted allocation and the original verified payment stay immutable. Refund lines never replace the payment line or receipt amount.
- Preserve the current Identity session, payer relationship, Privacy, purpose and source checks, and the applicable protected disclosure Audit evidence. This packet does not authorise an audit-free read. A required evidence failure renders the unavailable line or denial, never refund facts.
- Repeated reads must not change payment, refund, right, decision or consequence records. Only governed Audit effects may occur.
- No silent locale fallback. A missing locale string, digest mismatch or token mismatch fails closed.

## Exclusions

Acknowledgement mechanics, settlement timing and bank-credit promises. Dispatchable or provider-backed refunds and any Paystack operation. `excess` refunds and any refund without a component. Gift, sponsorship and code purchases. Recipient-only views, which stay right-only. Support, Finance and staff internals, provider evidence and operational metadata. Notifications and email. Statutory refund-rights statements, real transactions and production use.

## Approval matrix

The owner wording decision record approves these six exact pairs and payer display of their own authoritative refund amount in this scope. The separate decisions below remain outstanding. Each receipt records capacity, decision, date, this artifact's version and SHA-256, exact keys and locales, token rules, use scope and exclusions.

- Owner capacity attestation for the capacities they personally hold.
- Content & Media: exact pairs, state applicability, separate-packet integrity and candidate promotion.
- Commerce: refund facts, owed and processed applicability, restricted amount disclosure, source boundary and fail-closed unavailable handling.
- Independent English review of every EN string and token rendering.
- Independent Afrikaans review of every AF string, terminology and token rendering.
- Legal and specialist applicability: a recorded decision whether Legal or Privacy review is required for this synthetic, provider-disabled scope. Production use requires applicable consumer, legal, Privacy and release decisions.
- Independent Ready assessment of WELL-277 after approval.

AI advisory reviews are evidence only and carry no decision authority.
