# WELL-144: native form rollout inventory

Scope checkpoint: protected main `f4a8881ab04be791cc9d5e26c4f6e42a360886fd`
plus the registration-only source in this branch. The actual
[`Endpoint`](../../../../lib/new_you_web/endpoint.ex) and
[`RegistrationBoundary`](../../../../lib/new_you_web/registration_boundary.ex)
own dispatch; a declaration in [`Router`](../../../../lib/new_you_web/router.ex)
alone does not prove that a runtime path is mounted. The table records what
can be reached when the existing environment, configuration, and owner
conditions apply. It is neither a route change nor a runtime certification.

[DESIGN.md](../../../../DESIGN.md) and the
[floating-field guide](../../design_system.md#opt-in-floating-labels)
govern the shared visual system;
[Frontend Experience System v1.0.1](../../../governance/supporting/FRONTEND_EXPERIENCE_SYSTEM_v1.0.1.md)
governs surface rollout. Content owns the approved locale and legal copy;
domain owners keep all request validation, authorization and writes.

| Mounted route family and current boundary | Rendering and styling owner | Disposition and bounded next action |
| --- | --- | --- |
| `/` and `/register`, including the rejected registration POST; DEV/TEST under existing Content eligibility | `RegistrationController` / `RegistrationHTML.new`. Shared `Design.Field`, `Design.Card` and the registration/pilot composition in `design-pilot.css`, field visuals in `design-forms.css`. | Four text/email/password fields only: first name, surname, email, password. Verify both EN/AF entry URLs and actual server rejection. Retain age/legal checkboxes, language fieldset, exact copy, CSRF, attempt ID and CTA. |
| `/start/:entry` and `/entry/:entry`, restricted DEV/TEST account return; selected `nuwe-jy` or `demo-b` and exact locale under `RestrictedAccount` | `PasswordSessionController` owns entry/login and protected return; the admitted `/register` shares `RegistrationHTML.new` and its existing form. `Endpoint` / `RegistrationBoundary` enforce the restricted profile. | The shared four-field opt-in also renders here; no new route, branding, session, Identity write or authorization. Verify both entries and EN/AF registration GET plus invalid re-render, with no Account or Session creation. Retain WELL-471 pending/resend, exact-locale and authenticated return boundaries. |
| Registration pending, `/verification/resend`, `/verification/confirm`; existing pre-session verification guards | `RegistrationHTML.pending` and `EmailVerificationHTML`, with shared design card, status and explicit POST controls. | No adoption. Keep pending and final confirmation distinct. Preserve the landed pending/resend status, link target and CSRF tests. |
| `/en`, `/af`, `POST /language`; DEV/TEST public Home | `PublicHomeHTML`, `PublicShell`, `PublicHomeSections`; `public-shell.css` / `public-home.css`. | No registration-field migration here. Retain the language choice and governed get-started/legal links. |
| `/legal/terms`, `/legal/privacy`; existing eligible DEV/TEST baseline only | `RegistrationController` hands off exact Content-owned HTML artifacts. | Do not restyle or rewrite governed artifacts through this consumer. A new legal presentation requires its own approval. |
| `/login`, `/login/magic`, `/login/magic/confirm`; existing credential and verification gates | `PasswordSessionHTML` and `MagicLoginHTML` use shared Design fields, cards, actions and login layout/CSS. | Not migrated. Review existing labels, alerts, focus and autofill by journey before any separate scoped opt-in. |
| `/password/reset`, `/password/reset/confirm`, and `/recovery` request/confirm/complete/cancel | `PasswordResetHTML` (and the retained historical variants), `RecoveryHTML`, shared field/card/status primitives and feature-specific screen composition. | Not migrated. Inventory each actionable state and preserve eligibility, fail-closed and neutral copy before separately considering fields. |
| `/primary-email-change`, confirm, confirmation, advance and cancel | `OrdinaryPrimaryEmailChangeController` and `PrimaryEmailChangeController`; dedicated templates, Design fields/cards where used. | Not migrated. Keep ordinary and pinned confirmation ownership separate; inspect associations per form if approved later. |
| `/session/protected`, `/session/manage` and all/revoke/devices/logout actions | `PasswordSessionHTML` and `SessionManagementHTML`; shared cards/action/status controls. | No text-input adoption proposed. Preserve explicit Session actions and absence of new navigation/authorization. |
| `/account/profile` and `/account/security`; exact TEST direct reads only | `AccountWorkspaceHTML` uses the desk-shell/account workspace presentation and existing links. | Not migrated. These are reads, not profile/security forms; no new discovery or writes. |
| `/temperament/:locale` and pause/continue; TEST | `DeclaredProfileHTML` uses shared fieldsets with native radio controls and design-token utilities. | No native-label conversion for radio groups. Recheck ordinals and copy only in a separately approved change. |
| `/participant/:locale` and `/participant/:locale/assessment`; TEST, existing LiveView operations | `AssessmentJourneyTransport` / `AssessmentJourneyLive` with design-token layout utilities, native radio inputs and a page-owned notice. | No change. Keep participant Home/save/recovery proof separate; a form-label visual pass does not certify assessment acceptance. |
| `/checkout/:locale`, review, accept, status and handoff; TEST fixture | `CheckoutStatusHTML` has the current shared Design card/CTA presentation; checkout controllers own status, review and handoff. | No change. Keep purchase/status fixture scope, all submit actions and exact plan handoff separate. |
| `/operations/methodology/:locale`, `/operations/pricing`, and `/dev/operator/commercial-case/{en,af}`; TEST | Dedicated `MethodologyHTML`, `PricingLive` desk panels and `CommercialCaseHTML`. | No change. Their operator forms require a separately scoped workflow, not automatic reuse of participant styling. |
| `/dev/support/account-access`, `/dev/support/reconciliation`; DEV/TEST under existing request/operator gates | `SupportLookupHTML`, `ReconciliationHTML`, shared cards and native lookup/actions. | No change. Only inspect these operators' own forms under their documented constraints. |
| `/dev/dashboard`, `/dev/operations` and participants/health/food/recipes/nutrition/plans/safety/care; DEV/TEST reference | `DesignSystemBoundary` renders `DashboardLive` and `OperationsLive`; desk panels styled in `dashboard.css`. | Reference surfaces, not delivery of mounted participant features. Preserve the dedicated transport and workspace styling. |
| `/dev/design-system`, /preview, `/dev/frames`, /preview; DEV/TEST reference | `DesignSystemBoundary` / `DesignSystemLive`; shared `design-*.css` and frame-specific sheets. | Existing examples remain in place. Do not promote examples or specimens to product routes. |

The `/live` socket, `/dev/design-system/live`, development live-reload
socket, static assets, and TEST-only webhook transports are not separate
visual page families. No unseen or lab-only page is implied by this list.

## Verification boundaries

- Focused [controller coverage](../../../../test/new_you_web/controllers/registration_controller_test.exs)
  checks exact labels on both entry routes, actual localized invalid
  re-render, safe retention and associated native errors. The existing
  pending/resend scenarios are left intact.
  Current-main restricted entry also checks the four localized fields through
  both selected entries, invalid server re-render, unchanged selection/locale,
  no password repopulation, no Account and no authenticated Session.
- The [read-only registration browser witness](../../../../test/assets/design_registration_focus_browser.mjs)
  checks native Tab in both directions, actual label focus/filled/empty
  states, and 320/744/1440px layouts. The narrow 320px checks add long
  locale-specific labels, doubled root text and reduced motion. Both entry URLs
  and locales also check native typing with document scripts disabled. The native
  Chromium Autofill extension needs explicit isolated TEST and synthetic
  data; the ordinary run blocks POST.
- The separate [rejected form browser witness](../../../../test/assets/design_registration_invalid_browser.mjs)
  requires exact loopback disposable TEST. It permits one deliberately
  invalid form submit per entry route and locale and checks the real server
  response, never a valid submission. It does not assert browser-level
  durable cleanup, deliver mail or exercise an external provider.
- These are source-level coverage descriptions, not run receipts. Before
  promotion: focused baseline RED/candidate GREEN, CI-style assets, actual
  browser witnesses, applicable Hallmark (including existing WELL-112/OCR
  obligations), canonical focused/broad and routed deep gates, exact-head CI,
  and independent review. Earlier results do not transfer.
