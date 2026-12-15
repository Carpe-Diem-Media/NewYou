# WELL-198 checkout design prototype

[Plane WELL-198](https://app.plane.so/symphony-development/browse/WELL-198) · FP-002 S2 design reference. Download this directory and open the HTML file locally.

## Authenticated TEST implementation

The application checkout uses the LiveView prototype's canvas, masthead, offer rows and responsive review/status summary grid. In the real journey, Phoenix forms submit to the owning Commerce interfaces, and status reads come from Commerce and Entitlements. The integrated checkout approval packet supplies the participant wording. The prototype below remains an isolated record of the design and its draft copy. [Behaviour and proof matrix](../../proof/fp-002/WELL-198-behaviour-and-proof.md)

## Phoenix LiveView preview

From the repository root, run:

```sh
mise exec -- devcore-project run test -- mix run --no-start docs/delivery/design-prototypes/well-198/live/preview.exs
```

Open http://localhost:4198. Set `CHECKOUT_PREVIEW_PORT` if the port is occupied. The loopback preview starts its own endpoint, compiles the canonical NewYou tokens and form/component styles with Tailwind, and uses NewYou’s shared button, field and checkbox components. The first Tailwind build may install the pinned compiler. Stop the preview with Ctrl+C. The endpoint and fixture state are isolated from the application router and business services. A full browser reload starts a fresh fixture session. In-page status checks reread the current fixture. Persistence and reload recovery remain production integration work.

The implementation reference is `live/checkout.ex` and its `live/pages/` HEEx templates. They cover offer selection, cart, details, review, hosted handoff and status. `live/copy.json` carries the bilingual draft strings. The HTML prototype and its screenshots below capture the earlier offline design pass.

Run the LiveView event tests from the repository root:

```sh
mise exec -- devcore-project run test -- mix test test/new_you_web/checkout_design_prototype_test.exs
```

## Earlier offline prototype

Open `index.html` directly in Chrome. Choose an offer and use `alex@example.test` at checkout. Expand **Prototype controls** in the footer to withdraw a selected offer or select a purchase-status fixture. The Afrikaans switch is available on every screen. Switching languages or editing checkout details preserves the exact sample email and review checkbox for the current offer. Other typed input is discarded. Reload preserves the status fixture and entry path through the local URL fragment. Earlier screens restart at the empty cart.

## What to review

- **Empty cart and offers.** The empty cart links to synthetic Assessment (ZAR 249), Plan (ZAR 399) and bundle (ZAR 549) examples. The cart holds one offer at a time to illustrate one purchase intent.
- **Cart.** Remove the offer or mark it unavailable. A withdrawn offer loses its checkout action. The bundle shows the ZAR 99 saving, leaves both component allocations unspecified and blocks checkout.
- **Checkout.** Review the shared summary, separate sample payer and recipient, once-off payment information and disclosure placeholders. Submit the empty form to see field-specific feedback and focus. Use the sample email and tick the review checkbox to reach order review. Review the final amount and purchase details, or return to edit them before continuing to the local hosted handoff. The checkbox demonstrates form feedback for reviewing sample details.
- **Status.** Simulate a browser return or open the same status without a return. Each starts at verification. Closing the simulated payment page or selecting a timeout leads to an unresolved outcome for the same purchase. The footer selects unresolved payment, verified payment with access pending, or confirmed rights. Check status again to reread the fixture. Confirmation uses synthetic verified Commerce and matching Entitlements records. The Assessment credit is unused and the Plan right is held unconsumed. The prototype shows no delivered Plan.

## English and Afrikaans copy

The `copy` object in `prototype.js` is the bilingual inventory and supplies both variants to the prototype. All visible participant wording is draft. The local registry's `commerce.checkout.family` and `commerce.payment.family` are draft stubs with missing locale strings. The shared payment pending/verifying keys are candidates. The early-performance shell is blocked and SKU-specific. The exact owner-approved FP-002 offer-page packet still lacks separate language and specialist review and development or sale eligibility. It provides no eligible checkout or status text for this pass.

- Empty/cart/offers need approved eligibility, removal, withdrawal, offer naming, price and saving text, plus versioned bundle component disclosures.
- Checkout needs approved payer/recipient labels, field and error text, payment handoff, supplier identity, terms, consumer rights, privacy and any applicable SKU-specific performance instruction. The prototype shows where disclosures belong.
- Status needs approved pending, ambiguous, verified/access pending and confirmed-right variants, return and recovery guidance, status-check feedback and authorized next actions. Keep payment and access wording distinct.
- Commerce and the content approver need to resolve the checkout/payment keys. Obtain separate EN and AF reviews and the applicable Commerce, Entitlements, Legal/Privacy and specialist approvals. Verify both locale variants, token substitutions and context before use.

## Integration when Ready

The live WELL-198 ticket is in Planning and names WELL-197 and WELL-191 as direct blockers. This artifact covers presentation portions of S2-01–04, 08–13 and 15–17. The 22 live S2 criteria remain the implementation and proof checklist.

Connect authenticated Phoenix presentation to Identity's verified payer and authorized recipient, S1 Commerce offer admission and immutable quote/disclosure snapshots. Confirm eligible alternatives, component allocations and actor isolation. Create or replay the accepted intent and known attempt through owning interfaces before a qualified E1a redirect. Apply E1b verification and known-reference recovery when return and webhook are missing. Project Commerce payment separately from authorized Entitlements reads. Extend status for applicable corrections and temporary outages using owner facts. Complete Store reuse assessment, the AshPhoenix decision, security and privacy review, database race and recovery proof, accessibility checks, scoped provider approvals and exact-head CI. Paid release has its own gate.

Sources reviewed include NewYou AGENTS.md, the current repository governance and delivery routers at f592a12e827f3cdec82d8a3dd3a345adc0d7adfa, FP-002 Final Feature Pack Contract v0.3.0 and execution plan v0.2.0, Frontend Experience System v1.0.1, the copy registry and the live WELL-198 acceptance criteria. The LiveFrames archive informed the split layout, order summary and transitions. The prototype uses original HTML, CSS and JavaScript with NewYou token values as references.

## Verification

From this folder, `node --check prototype.js` passed. `node check.cjs` passed in headless Chrome at 1440 and 375px. It exercised keyboard entry to offers, focus after navigation and validation, editable order review, purchase fixtures, return/missing return, closed payment and timeout recovery, browser reload, Afrikaans, reduced-motion emulation and local-only requests. It requires Chrome and globally installed puppeteer-core. The browser test uses synthetic records throughout.

Hallmark prototype mode used the repository palette, a capped app layout and the shared purchase summary. `node ~/.agents/skills/hallmark/scripts/sloplint.mjs index.html prototype.css tokens.css --scope app --genre modern-minimal --render` yielded 0 FAIL, 0 REFLEX and 0 WARN. Hallmark captured the entry screen at five desktop/mobile sizes. Prototype mode skips the Finish tier. WCAG contrast calculations gave 5.31:1 for primary button text, 5.73:1 for muted text on canvas, 7.72:1 for errors, 11.39:1 for summary text, 4.17:1 for the input border on white and 12.18:1 for the focus indicator on canvas. Screen-reader and cross-browser testing remain open. Application and integration gates are outside this design-only pass.

Updated PNGs are under `screenshots/`, including the order review screen.

## LiveView verification

Two isolated LiveView tests passed with Elixir 1.20.5 and Erlang/OTP 29.1.2. The connected Chrome check passed at 1440px and 375px for Tailwind layout and canvas tokens, Enter activation, invalid submission focus, payment interruption and status fixtures. With the preview running, reproduce it using `node docs/delivery/design-prototypes/well-198/live/check.cjs http://localhost:4198/`.

Hallmark render command from `live/`: `node ~/.agents/skills/hallmark/scripts/sloplint.mjs preview.css --url http://localhost:4198 --scope app --render`. The preview returned 0 FAIL and 0 WARN. The imported token stylesheet retains its existing waiver for numerical font-weight tokens being counted as font families.
