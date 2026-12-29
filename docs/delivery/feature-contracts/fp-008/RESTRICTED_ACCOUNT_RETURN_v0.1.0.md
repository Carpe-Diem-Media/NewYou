# Restricted account return v0.1.0

WELL-556 scopes only the first internal account journey in Roadmap v1.4.0
§3.2. The proposed requirements end at the Phase 7C STOP conditions.
Approval and the subsequent proof decision require separate evidence.
This contract grants no dispatch, execution, integrated exit or release.

## Phase 7A. Scope and preliminary Gate Manifest

Validate behaviour, privacy and architecture. A synthetic visitor opens a
configured brand in EN or AF, uses the existing NewYou account journey and
returns to the intended enabled internal entry page in the chosen language.
The page identifies the entry only. It exposes no programme material or
participant record. Exercise Nuwe Jy and a second accepted synthetic brand
through the same interface. Use only synthetic data in restricted DEV/TEST.

Read the current governance router in authority order. Apply Product and
Decisions v1.22.0 with the Nuwe Jy amendment v1.0.0 §21L.7, Product §§15.1A–B,
21E.18 and 24, Architecture v1.1.1, Domain Map v1.2.0 and Roadmap §3.2 and
FP-008. Delivery Governance v1.6.0 §§2–4 governs execution. Follow the
delivery router's Atlas v0.4.32 lifecycle and FP-001 final AC-15 throughout.
Learning L02 (WELL-471), stories 1, 2, 3 and 5 and Q61, 63, 71, 117, 198,
200, 201, 203 and 204 supply the narrower use case.

| Gate | Required disposition before executable entry |
| --- | --- |
| Foundation and selection | Verify approved Architecture, complete Domain Map and required lightweight profiles against current routing. WELL-464 (#532) admits only this separately gated first return within the three-lesson exception. WELL-470 is comparison evidence only. |
| Contract and owners | Obtain approval of this scope and manifest, confirm the affected implementation-grade dossiers below are complete for the actions used, then approve the exact Phase 7C requirements. Stop on an unresolved owner or action. |
| Source, language and expertise | Verify source rights for both configurations and every rendered asset, eligible bilingual versions and applicable Content, legal/privacy, security and accessibility decisions. Resolve any required expert gate before use. No new legal text, provider, clinical content or health decision is included. |
| Proof and task | After 7C approval record an independent classification against its frozen obligations. Require explicit Phase 8 entry disposition, applicable task acceptance and STOP criteria, and all Product §24 conditions. A new proof needs its own approved design and successful result before dependent work. Recheck current main, dependencies and separate Plane Ready admission for each task. |
| Integrated and release gates | Leave FP-005/006/007 dependencies, approved edition owners and source inventory, FP-008 major gates and §21L.19 open for integrated delivery. Preserve FP-007/008/014 exits, paid pilot and hardening sequence, translation, safety, plans, live, community, operations and recovery gates. No integrated credit. |

Exclude Studio, lessons, invitations, onboarding, enrolment, purchases,
entitlements, progress, awards, external messages, hosting and public APIs.
No real people or health data, sale, live cohort, activation, pilot, production
or launch. The synthetic selector and held demo work supply no credentials,
source approval or dependency base. Exact deployment URLs remain open.

## Phase 7B. Affected JIT reconciliation

- **Identity & Access** retains Account, canonical Platform Member Reference
  (PMR), verification, credentials, Token, Session, scoped grants and lookup.
  Apply FP-001 Identity dossier §§D–J, N–O and R–V and FP-001 Phase 7B
  reconciliation. Keep current policies, transactions, retry and revocation
  rules. Use the same Phoenix application and owning Ash interfaces on the
  same database across entry points. No account synchronisation, directory,
  new permission, implicit grant or change to the privileged lookup path.
- **Phoenix presentation** may carry only an approved brand/entry selection
  and deliberate supported language as navigation context. Resolve a logical
  selection against server configuration. A signed selector still proves
  neither identity nor permission. Require the restricted profile independently
  of client parameters. Omission or alteration cannot escape its restrictions.
  No new durable business fact, schema, service or external interface is
  needed. Roll back by disabling the configuration and rejecting outstanding
  returns. Preserve ordinary consumers, records and history.
- **Content & Media and Privacy & Consent** retain source eligibility,
  immutable legal versions and separate consent purposes. Apply the routed
  Content and Privacy boundaries, legal baseline and existing registration
  acceptance. Use the copy registry, glossary and style guide for identity
  and terminology. Require exact eligible EN/AF account, pending, verification,
  recovery and shared navigation evidence for the actual surface and stage.
  Check version, approval scope, provenance and withdrawal. No candidate,
  stale, missing, superseded or fallback copy. The draft
  `programmes.discovery.family` stub supplies no wording. Obtain eligible
  wording before rendering any uncovered surface. Preserve existing governed
  messages without adding return data to their approved bytes.
- **DEC-316** limits English-only treatment to the same governing Terms and
  Privacy bodies in both journeys. Keep notices and interaction bilingual.
  Record exact versions, acceptance time and interaction locale separately
  from document locale. Use a development baseline only where expressly
  eligible. Never translate legal bodies or substitute an unapproved version.
- **Communications and Audit & Evidence** retain FP-001 dossiers §§3–5 and
  §§4–6 respectively. Keep existing intent, suppression, delivery evidence,
  redaction and audit selection. Use synthetic adapters only. No new event,
  recipient or disclosure. **Programmes & Challenges** retains participation
  and completion. Its pre-JIT and the other supporting pre-JITs confer no
  new action. No programme, entitlement or staff operation is needed.
  Reconcile any newly required action with its owner before widening scope.

## Phase 7C. Frozen requirements for review

### Acceptance and proof matrix

Each row binds WELL-471 criteria to a baseline and a required fresh assertion.
Test references are relative to `test/new_you_web/controllers/` unless
qualified. Controllers are under `lib/new_you_web/controllers/`. The baseline
is main `6328263c75cff73d33d069d61fbcb1c7f42b17e3`. Recheck it at dispatch.

| ID / WELL-471 | Existing path and evidence | Required observable result |
| --- | --- | --- |
| R1 / AC1, AC4 | `test/proof/public_home_language.mjs` exercises deliberate language handoff. Ordinary entry has no branded destination contract. | Open both accepted configurations through one resolver in EN and AF. Preserve deliberate choice across entry, switching, authentication and return without silently overwriting preference. Each reaches only its configured internal page. Deny unsupported locales and mismatched, arbitrary, external, malformed or stale targets without redirecting to supplied input. |
| R2 / AC1, AC2 | FP-001 AC-15 and Identity §§H,T limit authority even after verification. Compare `password_session_controller_test.exs:89,145` and `test/new_you/identity/privileged_access_test.exs`. | In the restricted profile expose only enabled account steps and permitted entry. Hide disabled navigation and independently deny direct URLs, reads and submitted actions, including after disablement between selection and use. Recheck destination authorisation on each protected use including reconnect. No protected output or side effect on denial, including with a valid Session and wrong scope. |
| R3 / AC2–4 | `PasswordSessionController` calls `Identity.sign_in_with_password`. `MagicLoginController` uses `request_magic_login` and `authenticate_magic_link`. Both renew and clear browser state, set identity locale and redirect to `/session/protected`. See `password_session_controller_test.exs:89`, `magic_login_controller_test.exs:94,98` and `test/new_you_web/sign_in_journey_test.exs`. | Prove password and explicit magic confirmation return through renewal with a current authorised Session. Keep passive requests inert, reject consumed proof and prevent return replay from restoring authority or repeating effects. Preserve the ordinary landing, logout, reauthentication and eligible TEST account link without a branded request. |
| R4 / AC2–4 | `RegistrationController` uses `Identity.register` and `resend_verification_by_email`. `EmailVerificationController` calls `verify_email`. See `registration_controller_test.exs`, `email_verification_controller_test.exs:94` and `login_verification_pending_test.exs:44,100,144`. | Carry intent through age and legal checks, registration, explicit verification and authenticated return. Passive links cannot verify. Deny unverified entry. Preserve pending only for otherwise eligible correct-password attempts and neutral failures elsewhere. Retry registration and verification without duplicate Account, PMR or grant. Verify the same identity from ordinary entry. |
| R5 / AC2–4 | `RecoveryController` calls Identity request, proof, completion and cancellation actions. Completion renews and clears the session (line 76). See `recovery_controller_test.exs:64`. | Preserve safe destination and language through ordinary recovery and fresh sign-in. Recovery alone cannot enter. Deny cancelled, invalid, stale or replayed proof. Never restore cleared credentials. Revalidate the destination after authentication, including when disabled during recovery. |
| R6 / AC1–4 | `SessionManagementController` calls `revoke_other_session`. See `session_management_controller_test.exs:501`, `password_session_controller_test.exs:145` and `support_lookup_controller_test.exs`. `SupportLookupController` retains `authorize_session`, privileged step-up and `lookup_support_identity`. | Revoke from a second Session during use. Deny the old cookie, retry and next protected interaction after revocation or expiry. Preserve authorised scoped participant lookup and deny missing, expired, revoked or wrong grants. Neither brand nor lookup can assume the participant or open staff, content or programme access. |
| R7 / AC1–4 | FP-001 AC-04/11, `test/new_you/content/registration_test.exs`, `test/new_you/content/sign_in_copy_test.exs`, `test/new_you/content/recovery_browser_copy_test.exs` and the routed browser evidence constrain content. | Check Phase 7B source and legal bindings for both locales, including ineligible evidence denial. Exercise narrow and desktop layouts, keyboard, focus, accessible errors and safe recovery. Verify no sensitive proofs, personal data or credentials in return parameters, diagnostics or evidence. |

### Evidence boundary and architectural obligation

WELL-21 comment `18a1b049-3472-4cc6-b300-3fcbc65a51ee` certified bounded
FP-001 internal exit at `e25175fc012175b59a92477cff9074f1d800bf45`.
AC-05 covers canonical identity and retry (R4), AC-06 explicit verification
(R4), AC-07 current authority and revocation (R2, R3, R6), AC-08 recovery
and discovery (R5), AC-09 scoped lookup (R6) and AC-11 eligible internal
copy (R1, R7). Historical verification copy proves no live withdrawal gate.
TB-001 design status alone cannot establish integrated coverage.

Later changes refine the baseline. WELL-329 (`791b241f`) adds the guarded
pending response in R4. WELL-335 (`a12a0982`) preserves deliberate language
in R1. WELL-434 (`d663b8da`) adds the eligible localised TEST link from
`password_session_html/protected.html.heex` to `/account/profile` in R3.
None certifies a branded return, filtering at all three boundaries, continuity
through clearing, or denial and replay in this combined journey.

Proof is required that navigation can survive Identity transitions without
becoming authority. Reuse evidence only for matching owners, interfaces,
trust boundaries and lifecycle guarantees. The new composition still needs
R1–R7 feature proof regardless of classification. Start with focused failing
regressions for demonstrated gaps. Exercise Phoenix and applicable LiveView
events in Chromium with synthetic fixtures, and durable retry and concurrent
decisions through owner actions on isolated PostgreSQL TEST. Compare Account,
PMR, Session, grant and effect counts before and after. Retain sanitised
revision-bound results for existing and new consumers.

If an architectural gap remains, the proposed minimal tracer uses two
browser Sessions and one synthetic Account through Phoenix, Identity Ash
actions and isolated PostgreSQL TEST. Carry an allowlisted EN/AF selection
across recovery clearing and fresh authentication. Compare an enabled return
with disablement before return, replay the old request, then
revoke from the other Session and retry protected use. Require the intended
page only while authorised, one identity, unchanged grants and no protected
disclosure on denial. Record requests by outcome and durable observations
without secrets. This design supplies neither classification nor execution.

### STOP conditions

Stop on missing authority, required approval, source or language evidence,
unresolved dependencies, a new authority boundary, duplicate identity,
unexpected rights or effects, disclosure, bypass, external delivery or
failed proof. Fail closed on uncertain current authority. Preserve safe
ordinary account recovery. Record the failed assumption and evidence in
Plane, return it to the owning authority and reverify any corrected scope.
Require independent review, exact candidate checks, verified integration
and resulting-main reconciliation. No automatic feature entry.
