# Assigned Programme authority in Learning Studio

## Phase 7A. Scope and Gate Manifest

WELL-472 (L03, Story 6) lets a synthetic programme author enter Learning
Studio inside Operations, see only assigned courses and permitted actions,
and set the private working name of an assigned empty unpublished Programme.
The course is that Programme. WELL-474 extends the same record for the first
content-bearing draft, second creator, concurrent editing and reopen journey.

Apply Product v1.22.0 §§15.1A–B, 15.3, 15.5, 21J.4 and 24, Architecture
v1.1.1 §§6.2–6.3, Domain Map v1.2.0 §§6.1 and 6.8, Roadmap v1.4.0 §3.2
and Delivery Governance §§2–4. WELL-557 decision 3443bbd6 bounds this
proposal to the synthetic three-lesson exception. Q68, Q173 and Q175 place
role-aware navigation inside the existing shell. Only the assigned course
path opens here. Leave the other destinations and dashboards dormant.
Q203–204 require owner reuse and Q209 requires live changes of authority.

| Gate | Required evidence in order |
| --- | --- |
| Foundation and selection | Recheck current routers, approved Architecture, complete approved Domain Map, all lightweight profiles, FP-008 selection and applicable dependencies. Obtain independent approval of this scoped pack and manifest. |
| Owners and sources | Require implementation-grade disposition of each affected 7B action below and resolve its security, privacy, approval, source, language, accessibility and applicable expert gates. Exclude blocked capabilities explicitly or stop. |
| Requirements and proof | Approve and freeze exact 7C bytes and STOP conditions. Only then independently classify proof under Roadmap §4 principle 6 and Atlas §18.1. Record the decision and explicit Phase 8 disposition separately. Require approved design, separate task and successful predecessor evidence for any required new proof before dependent development. |
| Execution | Apply all Product §24 conditions to each TB/VS/HH task including acceptance, STOP and fresh dependency-cleared Plane Ready admission. Verify actual resulting-main integration of both WELL-471 and WELL-557 before WELL-472. Keep WELL-474 behind WELL-472 and its other dependencies. Held #525/#526 supply no base, evidence or dependency. |
| Integrated exit | Preserve FP-005/006/007 dependencies, FP-007/008/014 exits, FP-008 major gates, edition owners, source inventory, translation, safety, plans, live, community, operations, recovery, paid pilot, hardening and §21L.19 activation gates. No integrated credit, real people, health data, external delivery, sales, live cohort, production, release or launch. |

## Phase 7B. Scoped action dossiers

### Identity & Access

Extend the FP-001 Identity dossier §§D–J, N–O and R–V and its 7B
reconciliation only for the following purpose. Account, PMR, credentials,
Token, Session, staff assurance, scoped IdentityGrant and its history stay
with Identity. Use deterministic synthetic actors in isolated DEV/TEST.
Reject fixture authority outside that boundary. No real appointments.

- **Issue.** Resolve a stable existing Programme through Programmes. Bind
  subject, programme-author role, exact Programme, permitted purpose and
  validity to one explicit durable assignment. Distinguish simultaneous
  targets and prevent duplicate active assignments for the same scope.
  A relationship may narrow the grant. Team, login, creator status,
  bootstrap, administration and possession of another grant confer nothing.
  No personal permission, delegation by possession or copied grant ledger.
- **Authority.** Under Product §15.1A and DEC-317, this synthetic
  programme-author grant for assigned Studio reads and private working-name
  changes is Domain-sensitive because it controls another owner's write.
  Programmes & Challenges designates the Programme Grant Approver role.
  Establish synthetic role holders separately. Require explicit current
  scope for the exact Programme and operation, approve or revoke. One
  actor may hold both scopes but must differ from the author subject.
  Approval gives no authorship. No administrator or ordinary delegator
  qualifies by position. Preserve bootstrap and privileged recovery
  separation without changing general provisioning.
- **Decision.** Identity checks current approval authority at approval and
  again at issuance. Under §§15.1B and 21J.11 bind immutable evidence to
  approver and authority reference, subject, Programme, role, actions,
  environment, reason, decision and time, start, expiry or review date
  and applicable relationship. Require an active assignment and effective
  approval at every use. Deny missing, mismatched, withdrawn, superseded
  or expired authority. Expiry applies before cleanup. Preserve history
  and require a fresh independent decision and new grant for reissue.
- **Assurance.** Apply §§21J.4–5 and FP-001 Identity §§F.8 and K.4 to
  protected Studio use, approval, issuance, revocation and replay. Resolve
  the actor server-side. Verify current Account, Token and Session, staff
  inactivity and absolute expiry, active staff MFA and fresh Identity
  step-up for the applicable purpose. Separate authoring from grant
  management. Independently check exact action and target. Never borrow
  assessment, participant or device assurance. Repeat applicable checks
  after waits and through commit.
- **Revoke.** Any currently scoped revoker may act without the original
  approver. Require current revocation authority and exact target even on
  replay. Preserve `identity/identity_grant.ex:230` and
  `identity/changes/invalidate_grant_assurance.ex`. Revoke once, invalidate
  subject assurance and clear elevated Sessions. Other grants survive
  but require fresh applicable elevation. Replay leaves renewed assurance
  and replacement grants untouched.

### Programmes & Challenges

PROGRAMMES_LEARNING_JIT §§1–2 supplies discovery only. The missing owner
actions are to establish a synthetic empty unpublished Programme, resolve
its identity for assignment, list/read assigned records and set a private
working name. Establish each fixture once through the owner with stable
identity across retry. Fixture setup grants no author creation privilege.
Keep one durable Programme, its structural state and optional private name.
No shadow course, learner title, Content body, lesson, edition, enrolment,
publication, version release or entitlement. Never promote the name to copy.

Use purpose-specific owning Ash interfaces in the same application and
PostgreSQL database. Constrain queries and fields before returning any
record, count or action. Accept only the selected reference and validated
plain-text name as business inputs for rename. Reject blank or invalid
input and attempts to change state, owner or scope. Escape displayed data.
Return only authorised identifiers, working names and permitted actions.

Serialize the owning write with Identity changes through the owners in
one transaction. Resolve and hold the current authority and Programme
against conflicting changes in consistent order. Revalidate after waits
and at the final commit boundary, including time limits and empty,
unpublished state. Revocation first means denial and rollback. Write first
permits that commit only, then revocation bars the next use. A failed
check, conflict or required evidence failure leaves no partial mutation.
On uncertain outcome reload through current authority. A retry of the
same operation cannot duplicate effects or overwrite a later change.
Reauthorise even on replay. Internal keys and locking remain JIT.

### Presentation, Content, Privacy and Audit

Operations offers the link only under current scope. Check direct URL,
mount, reconnect, every read and event independently. On loss of access
clear restricted data and offer safe return or reauthentication without
revealing target existence. Never persist authority in socket or cache.
Preserve [restricted return](RESTRICTED_ACCOUNT_RETURN_v0.1.0.md) R1–R7,
FP-001 AC-15 and all exclusions. Its enabled allowlisted bilingual entry
cannot open Studio, reveal programme material or participant records,
grant rights or bypass destination checks. Preserve ordinary participant
navigation, permitted Operations overview and scoped support lookup.

Content & Media retains wording and rights. Use COPY_REGISTRY.json,
GLOSSARY.md and STYLE_GUIDE.md and existing eligible account and navigation
versions. The draft programmes.discovery.family and sample UI establish
no Studio approval. Before rendering, bind eligible EN and AF labels,
actions, errors and recovery to source, rights, version, locale, review
scope and withdrawal checks. No fallback or candidate substitution.
Preserve DEC-316 legal bodies and bilingual interactions, existing consent,
Communications and suppression. Require keyboard and pointer access,
visible logical focus, labelled controls, announced errors and success,
contrast, reduced motion and narrow/desktop usability. No clinical,
methodology, vendor or new legal decision is included. Route any such
change for applicable expert approval before use.

Apply routed Privacy & Consent and FP-001 Audit & Evidence §§4–6.
Minimise processing to the authorised purpose. Record approval, issue,
revocation and protected decisions with actor, scope, target reference,
time, outcome, reason category and correlation under governed access and
retention. Identity owns grants. Require E1 admission before privileged
activation or elevation and link the actual outcome. For revocation or
expiry, establish a durable E2 obligation in the same transaction as the
narrowing. Never wait for central materialisation. Roll back an incomplete
transition if its obligation fails. Expiry still denies use by time.
Bind required success evidence to commit and preserve required
denial/security evidence across rollback. No names, credentials, tokens,
MFA values or raw payloads in diagnostics or evidence. No new retention
authority. Require security and privacy review of these new event paths.

## Phase 7C. Requirements submitted for freeze

Assume one transactional store, owner-mediated access, isolated synthetic
fixtures and unchanged account-return boundaries. Baseline main
`1384ba27e806ddc1f2bd58294e4d28d673e50c6c`. Paths below are relative to
`lib/new_you/` and `test/new_you/` unless qualified. Existing tests identify
consumers to preserve. Each last column requires fresh evidence.

| ID / WELL-472 | Existing evidence and limit | Required test and observable outcome |
| --- | --- | --- |
| S1 / AC1–2 | `lib/new_you_web/live/operations_live.ex:25–48` filters samples by team. Preserve `test/new_you_web/live/operations_live_test.exs`. | LiveView and browser show ordinary learner navigation, permitted overview and only assigned courses/actions. Try direct reads, forged selection, reconnect and events before and after access loss. Deny without disclosure, including counts and stale details. |
| S2 / AC2–4 | `identity/identity_grant.ex:270–331,386–398`, `priv/repo/migrations/20261214185802_well330_assessment_publications.exs:147` bind assessment authors to their own Account. Preserve `identity/identity_grant_test.exs` and `temperament/candidates_test.exs`. | Verify independent approval, immutable bindings at issue and duplicate prevention. Deny self-approval, self-revocation, missing, mismatched, withdrawn, superseded or expired evidence. Try wrong Programme and wrong operation separately at approval, issue, revoke and replay. No grant change. Assessment alone and approval alone cannot author. Assign A, deny B, then assign B through the same interface. Both coexist independently. Deny another actor. |
| S3 / AC2–3 | `identity/privileged_access.ex:128–151` locks Account targets. Retain `identity/privileged_access_test.exs`, `identity/mfa_enrollment_test.exs` and `identity/grant_revocation_test.exs:51`. | At each staff operation deny missing MFA, stale or swapped step-up, expired grant and stale, expired or revoked Session. Withdraw approval and deny the next use, retry and reconnect. With both assignments active, revoke A mid-session through a different scoped revoker while the original approver is unavailable. Assert one assurance invalidation, unchanged B grant and denial of both until fresh Studio step-up. Then read and rename B, still deny A. Replay authorised revocation without clearing renewed assurance or repeating effects. Deny replay after loss of revoker scope. Fresh recovery restores only valid scope. Reassign only by fresh decision and reject the old grant. |
| S4 / AC2, AC4 | `temperament/candidates.ex:214–219` illustrates a second check. No Programme mutation is proved. | Deny a direct owner call without authority and reject invalid or extra fields. On PostgreSQL TEST commit and independently reload A and B through Programmes. Verify isolation, private name only, stable identity and no publication. Race revoke against rename in both orders with controlled waits. During waits remove approver scope before issue, remove revoker scope before revoke, withdraw approval before rename, expire grant or elevation and change Programme eligibility. Deny each affected operation without mutation. Assert exact state and evidence after each outcome. |
| S5 / AC4 | No existing cross-owner retry or rollback evidence. | Fail E1 admission and observe no activation or elevation. Fail E2 establishment and verify atomic rollback without permitting expired use. Delay central materialisation and prove narrowing commits with one durable obligation, then recovers once. Inject rollback after rename and required evidence failure. Check minimised denial evidence, unchanged state and safe restart after lost acknowledgement. Replay before and after revocation and later changes. Disable entry and writes, deny outstanding requests and preserve rows, history, old constraints and callers through compatible schema rollback or forward recovery. |
| S6 / AC1, AC3–4 | `identity.ex:291,297,538` and `identity/{password_session,registration_orchestration,recovery,support_lookup}_test.exs` cover shared callers. WELL-556 proof applies only to unchanged return. | Rerun these consumers, R1–R7 against integrated WELL-471 and assessment regressions. Check permitted and denied lookup. Exercise both locales, missing source denial, accessibility and recovery from 7B. Inspect redaction and verify no external effect or production fixture path. |

### Architectural obligation and conditional design

Prove that current Identity authority for one Programme controls the actual
Programmes commit even across contention, expiry and retry. TB-001 and
WELL-556 cover account continuity. Neither the Account-target lock nor the
sample filter establishes this claim. If separate proof is required, use
two real empty synthetic Programmes, an author, another actor and distinct
authorised approver. Drive S2–S5 through actual owner actions with two
coordinated TEST transactions, a controlled clock boundary and fresh
post-commit reads of state and evidence. Capture exact revision, transaction order, redacted decisions and durable
results. Any mismatch fails the proof. No mocked decision or simulated
write. Leave S1 and S6 browser journeys to feature acceptance. This design
selects no classification and grants no execution authority.

### STOP conditions

Stop on missing gate evidence, unresolved sensitivity, approver, assurance,
source or owner, changed assumptions, duplicate truth, disclosure, stale
authority, ambiguous commit order, missing evidence, regression or failed
proof. Deny uncertain access. Record the failed obligation in WELL and
return it to its owner. Reconcile changed inputs, repeat affected checks
and seek fresh disposition before widening frozen scope. Require exact
base/head local and hosted checks, independent Master Gate review,
authorised integration and resulting-main verification. No automatic entry.
