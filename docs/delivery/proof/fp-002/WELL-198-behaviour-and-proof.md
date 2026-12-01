# WELL-198 behaviour and proof

This matrix records the provider-disabled TEST implementation. Plane owns current ticket state. Draft PR #339 is the single implementation PR and retains the design prototype. The author must reconcile the final candidate and required CI before independent Master Gate.

## Acceptance criteria

| Criterion | Observed proof | Remaining proof |
| --- | --- | --- |
| S2-01 | Commerce checks the current offer and eligibility. Chromium selected all three products. The copy gate admits only the approved ZAR terms and locale-specific disclosure identity. | The Phoenix endpoint rejects a superseded quote. Browser rejection of withdrawn and unsupported offers remains. |
| S2-02 | The Afrikaans Phoenix review showed ZAR 200,00 Assessment, ZAR 349,00 Plan and ZAR 549,00 total. Acceptance binds the quote, disclosed allocation and packet-derived disclosure identity. | The Phoenix endpoint renders the approved changed-offer message for a superseded quote. Browser replay of stale disclosure remains. |
| S2-03 | The endpoint journey blocked bundle purchase after an unused credit was granted and retained the Plan offer. Existing Assessment admission tests exercise prior delivery evidence. | The endpoint checks both Assessment-bearing denials and suppresses both alternatives after withdrawing Plan. Browser variants remain. |
| S2-04 | Current session checks guard quote, acceptance, handoff and status. The endpoint denied a foreign review token and foreign status. Recipient security hold left recovery pending. | The endpoint rejects a revoked session on status and acceptance. Browser cases and expiry proof remain. |
| S2-05 | The real endpoint calls Commerce and Entitlements. PostgreSQL contains one verified payment and one durable consequence for each original purchase. The owner worker commits the required components. | Final architecture and exact-candidate gate evidence. |
| S2-06 | An accepted purchase exists before handoff. The endpoint submits to the original attempt through the TEST-only hosted checkout fence. | Full lost acknowledgement browser proof. |
| S2-07 | Repeating the same signed review returns the same purchase URL and the same accepted source. Repeating handoff preserves the retained redirect and sends one Initialize. | Simultaneous endpoint submissions on separate PostgreSQL backends return the same accepted URL. Chromium also submitted the same review in simultaneous tabs and resumed the original redirect. Lost acknowledgement remains. |
| S2-08 | The authorized browser receives the exact retained synthetic redirect. Its capability is absent from the response body and stripped from returned Bandit metadata. | Browser assertions for denial of expired and foreign redirects plus broader telemetry review. |
| S2-09 | Forged browser return query is rejected. A wrong-amount receipt leaves payment unresolved. Qualification through Commerce makes verified payment visible. | Chromium also rejected the forged return after handoff and reread the original unresolved purchase. |
| S2-10 | Payer payment, verified with grants outstanding, recipient held rights, and unresolved guidance are derived from owner facts. Qualification and grant application stay separate. | The endpoint reports active verification from the original attempt’s pending Verify receipt. Browser correction states remain. |
| S2-11 | Chromium checked approved held Plan wording after reauthentication. The checkout routes provide no Plan delivery or Assessment report. | Full direct access-denial scenario inventory. |
| S2-12 | A fresh BEAM ran known-reference Verify and delivered both Assessment-bearing products with no return or webhook. Plan has existing fresh-BEAM recovery. Rejecting the bundle's second insert rolled back the first and retained the open consequence. | Disruptive Repo/Oban recovery on the final candidate remains. |
| S2-13 | Qualified insufficient-funds Verify is unresolved. Retained capability recovery uses the original attempt. Generic pending guidance does not offer a new charge. | Browser timeout, degraded and declined guidance end to end. |
| S2-14 | Independent PostgreSQL recovery workers converged on the same consequence. Existing evidence tests exercise signed replay, reordering and duplicate Verify. Completed deletion prevented a late bundle grant. | Concurrent bundle recovery and qualified Assessment refund preserved the Plan and did not restore the credit. Browser correction variants remain. |
| S2-15 | The loader verifies the approval packet, product-copy packet, source and all 102 locale digests. It rejects mismatched tokens, missing locale and the four excluded shared actions. | The endpoint suppresses the existing-credit body and Plan CTA when Plan is withdrawn. Full browser context inventory remains. |
| S2-16 | The browser proof used synthetic accounts, isolated localhost mode and a network-intercepted invalid provider host. No payment or health data entry is exposed. | Completed notice context and final privacy review. |
| S2-17 | Chromium exercised actual login, review form, acceptance, handoff and verified status in desktop EN and mobile AF. NewYou design lint passed on the token-based layout. Hallmark review captures showed zero introduced FAIL after reducing the narrow CTA padding. Shared generated stylesheet failures remain in the lint output. | Chromium verified the prototype layout at 1440px and 320px, tab focus and Enter on resume, reduced motion and the status region. Screen-reader proof remains. |
| S2-18 | The endpoint test rejected missing CSRF, foreign review token, foreign status and forged return. Status routes send no-store. Receipt transport is minimized. | Final security review, abuse/rate assessment and credential expiry proof. |
| S2-19 | Store reuse disposition below is bound to the requested Store SHA. | Independent verification of the disposition. |
| S2-20 | Phoenix native forms with existing CSRF protection and server-signed review binding handle the journey. The dependency graph is unchanged. | Independent verification of the JIT choice. |
| S2-21 | Chromium completed three synthetic product journeys. Separate exact-source tests proved 1/1/0, 1/0/1 and 1/1/1 payment/Assessment/Plan effects. Two PostgreSQL connections recovered one consequence. | All browser denial/recovery variants, query and workload bounds, final required CI and independent review. |
| S2-22 | Checkout presentation compiles only in TEST. Genuine DEV transport remains Plan-only. Browser network interception blocks all non-loopback traffic. | Exact-head author verification, required CI and independent gates. |

## Source and proof commands

- [Commerce](../../../../lib/new_you/commerce.ex) qualifies payment and records the consequence.
- [Entitlements](../../../../lib/new_you/entitlements.ex) owns recipient reads and current right application.
- [Phoenix checkout](../../../../lib/new_you_web/controllers/checkout_controller.ex) consumes approved copy and the Commerce quote.
- [Hosted payment tests](../../../../test/new_you/commerce/hosted_payment_evidence_test.exs) exercise durable effects, recovery, checkout and status.
- [Browser driver](../../../../test/proof/well198_checkout_browser.mjs) exercises authenticated Chromium journeys.

The Chromium test is enabled with `WELL198_BROWSER_PROOF=1`. Run it through `mise exec -- devcore-project run test -- mix test` with the hosted payment test location named “Chromium completes all three fixture checkouts through Phoenix”. The local driver uses Chrome and `puppeteer-core` via `NODE_PATH`; it sends only opaque fixture proof facts to the test process.

An earlier three-suite run passed 40/41. Its fresh-BEAM subprocess exited before reporting startup. The isolated test and subsequent 41-test run passed. Cause remains unconfirmed. Capture sanitized startup and supervision evidence if it recurs.

## Hallmark and design-system evidence

NewYou design lint passed after replacing default spacing, typography and breakpoints with repository tokens. Hallmark ran with `--scope app --render` on nine sanitized Phoenix captures for Assessment, Plan and bundle offers, review and status, with the compiled application CSS and the local font. The initial review-control wrap failures at 320px cleared after using the existing narrow spacing token and keeping the approved text. The final capture run reported 90 FAIL, 10 REFLEX and 32 WARN. FAIL and REFLEX findings point to shared compiled CSS, including vendor transition and palette rules and existing design tokens. They are outside the checkout change. The checkout preserves the existing design system and does not alter those declarations. No introduced FAIL or REFLEX remained in the captured screens. This records the render evidence, with screen-reader and broader accessibility verification tracked above.

## Local verification history

The initial full gate passed 1334/1340. The closed route inventory needed the five explicitly approved TEST routes. A checkout regression revealed that preparation could bind a nonpayable Assessment source. Preparation now checks the Assessment admission under the original purchase lock. The former local-fixture-only product denial case now proves that local preparation has no financial or rights effects and that genuine provider scope still rejects Assessment. Three browser-related failures passed in the narrowed rerun. The full-suite cause of those three failures remains unconfirmed.

After integrating the prototype and corrections, the six targeted files passed 45 tests. The opt-in Chromium test passed with exact price, tab replay, single Initialize, owner-scheduled Verify with no callback or webhook, authenticated revisit and exact original-source PostgreSQL effects for all three products. The draft candidate’s full local run reported 1,343 passes. Hosted Dialyzer found two opaque MapSet calls on the hosted grant path. The follow-up calls the shared grant action directly and adds active-verification proof. The follow-up’s focused run passed 70 tests. Credo then rejected the complexity of the Verify receipt projection. Splitting lookup from projection cleared the targeted Credo check and the focused verifying-status test. Final full author verification and exact-head hosted CI still require their own results.

## Store disposition

Store Blueprint Hardening was inspected at `949821ac589addb6e595f6333370ed65cf8d5ef7`.

- **REUSE** the actor-bound read pattern. Store resolves `get_checkout_for_user/2` and `get_payment_context_for_user/2` through the authenticated checkout context. NewYou uses current canonical sessions and explicit payer and recipient scope in the Commerce and Entitlements reads. [Store checkout context](https://github.com/Carpe-Diem-Media/Store_Blueprint_Hardening/blob/949821ac589addb6e595f6333370ed65cf8d5ef7/lib/store/checkout/domain.ex)
- **EXTEND** the immutable snapshot pattern. Store reuses persisted lines and adjustments when a snapshot has already been written. NewYou binds one language-specific disclosure and the exact component amounts to the accepted quote, then replays that purchase identity. [Store snapshot writer](https://github.com/Carpe-Diem-Media/Store_Blueprint_Hardening/blob/949821ac589addb6e595f6333370ed65cf8d5ef7/lib/store/orders/snapshot_writer.ex)
- **COMPOSE** idempotent payment application with NewYou's existing dispatch fence and durable consequence. Store has a unique application identity and skips updates on replay. NewYou qualifies the original receipt, commits payment with its consequence and applies component rights under the purchase lock. [Store payment application](https://github.com/Carpe-Diem-Media/Store_Blueprint_Hardening/blob/949821ac589addb6e595f6333370ed65cf8d5ef7/lib/store/orders/payment_application.ex)
- **INTRODUCE** the NewYou checkout and bilingual status UI behind the TEST boundary. It uses repo-native Phoenix forms and the owning Ash interfaces.
