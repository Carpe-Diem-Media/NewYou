# First private lesson draft in Learning Studio

## Phase 7A. Scope and gate manifest

WELL-573 proposes this FP-008 contract for WELL-474 (L05) under MG-474-01.
Routing grants no approval, eligibility, proof classification or execution.
The source baseline is main `6092e97bf548bfe5d3a238416feda15701b29738`,
including #537. Apply Product §§15.1A–B, 21J and 24, the Nuwe Jy amendment,
Architecture §§6.2–6.3, Domain Map §§6.1, 6.7–6.8, Roadmap v1.5.0 §3.2,
[UX-004-04](../experience/EXPERIENCE_DECISIONS_WORKING_v0.7.0.md#ux-004-04--extensible-governed-block--section--component-catalogue)
and the [Studio contract](STUDIO_PROGRAMME_AUTHORITY_v0.1.0.md).

Within the isolated synthetic three-lesson DEV/TEST demonstration, an
assigned creator starts from an existing empty unpublished Programme in
Operations. Save one private versioned outline with one lesson and one
reviewed text reference. Reopen it from a second independently assigned
account. Save another assigned Programme independently. Keep the existing
demo isolated for comparison and regression only (Q202).

| Learning decisions | Boundary for this first use |
| --- | --- |
| Stories 7–8, Q64, Q73–74 | Offer the direct blank start, focused edit and outline. Show module and topic as optional. A lesson works alone, without filler rows or mandatory grouping. Preserve one Programme model for later hierarchy. Defer guided setup, copies, templates, import, AI, bulk editing and ordering. |
| Story 11 | Show pending, confirmed, conflicted and uncertain saves with safe reload. Preserve the committed revision across interruption. Autosave, undo, checkpoints, comparison and restore remain later work. |
| Story 13, Product experience and integrations, Q83–85, Q95 | L05 precedes L16. Bind one fixed reading layout and one plain-text component. Search, presets, configurable insertion and other layouts remain with later catalogue work. WELL-485 supplies no prerequisite or permission here. |
| Q203–204 | Extend the owners below. Use the same save and resolve operations for B and a later eligible revision. Preserve existing records, grants and callers. Require evidence of a distinct fact before adding storage or a dependency. |

### Entry sequence

1. Verify current routers and sources, approved Architecture and complete
   Domain Map, all lightweight profiles, pack selection and dependencies.
   Obtain independent approval of this scoped pack and 7A manifest.
2. Resolve each affected 7B action independently, including security,
   privacy, source rights, language, accessibility and any applicable
   specialist gates. Explicitly exclude blocked capabilities or stop.
   Freeze exact 7C requirements and STOP conditions only after 7B.
3. After freeze obtain a separate independent proof classification under
   Roadmap §4 principle 6 and Atlas §18.1 and record the explicit Phase 8
   disposition separately. If new proof is required, first approve its
   design, admit a separate prerequisite and verify its successful result
   and applicable integration before dependent development.
4. Retain WELL-474's direct WELL-470 comparison, WELL-472 Studio and
   WELL-573 dependencies. Verify resulting main for each, including the
   WELL-471/557/558 chain, actual Studio interface, S1–S6 and applicable
   corrections. Reconcile changed inputs before relying on them. Concurrent
   interface work supplies no evidence until integrated.
5. Require separate clearance of the missing Content and component inputs
   below before their use. Independently admit any necessary enabling work
   under its own Product §24 gates. For every TB/VS/HH require current
   acceptance, STOP conditions and fresh dependency-cleared Plane Ready.
   This packet admits neither an enabling task nor WELL-474.

Preserve FP-005/006/007 dependencies, FP-007/008/014 integrated exits and
all edition, translation, safety, plan, live, community, operations, recovery,
pilot, hardening and §21L.19 activation gates. No integrated credit, real
people or health data, external calls, sales, participant delivery, live
cohort, production, activation or release. The wider demonstration still
owes its other lessons, interactions, ordering, preview, separately
authorised availability and learner proof.

## Phase 7B. Affected owner actions

### Identity and access

Retain Studio 7B issue, authority, decision, assurance and revoke rules.
At this baseline `lib/new_you/identity/studio_decision.ex` binds read and
rename. `identity/studio.ex` checks those operations at the final boundary.
Other operations fall through to management checks at lines 26–37.
Require an explicit author check for each structural operation, including
reopen after the first save. Neither the old decision nor a working name
grants structural access.

For each author independently approve and issue the exact private draft
read and save purposes on the target Programme through Identity. Bind
subject, role, Programme, allowed actions, environment, reason, validity,
relationship and current independent Programme Grant Approver evidence.
Check approver scope at decision and issue. Reject self-approval, duplicate
active authority and implicit upgrades. Preserve old decisions. Where
replacement is needed, narrow the old assignment and issue afresh. Allow
two distinct subjects on A and separate assignment on B. Management,
team, login, creation and possession of a reference confer no access.

`identity/studio.ex:46–147` routes provisioning, approval and issue through
`Programmes.with_programme`. The empty-only guard in `programmes.ex:73–105`
would prevent replacement after the first save. For both an empty
unpublished Programme and a valid populated private unpublished draft,
allow governed synthetic provisioning of independently scoped approve
and revoke managers on that exact Programme. A creator cannot provision
by virtue of authorship. Allow a current independent approver to make a
fresh structural decision and issue the matching grant on either state.
Retain all authority, assurance and evidence checks through commit.
Deny provisioning, approval and issue for unknown, inconsistent or
published targets. Preserve prior purposes and the narrowing exceptions.

Resolve the server actor from current Account, Token and staff Session.
Check inactivity, absolute lifetime, active MFA, fresh purpose-specific
step-up, grant, approval, relationship and exact operation on every list,
read, preview, save and retry. Repeat after waits and at commit. Expiry
denies immediately. Keep withdrawal, expiry and independently scoped
revocation possible even on a nonempty or unavailable Programme. Invalidate
subject assurance once, preserve unrelated grants and require fresh
elevation for surviving scope. Reissue never revives an old request.

### Programmes and Challenges

`lib/new_you/programmes.ex` gates its proof actions to TEST. Its
`establish_fixture`, `list_assigned`, `read_assigned`, `rename` and
`eligible?` cover empty unpublished work. `Programme` and `RenameReceipt`
hold no lesson map. Preserve the proof switch, empty-only rename and its
receipt semantics. Never turn fixture setup or a change of eligibility
into a creator action. Extend the integrated owner through scoped Ash
interfaces in the same PostgreSQL database.

- **List and open.** Filter before returning counts, targets or actions.
  Admit the assigned blank start or a valid private draft under its own
  operation. Return the authorised outline, revision and permitted actions.
  Preserve the private working name unchanged. Once populated, omit rename
  and reject stale empty-only commands. A nonempty flag alone proves no
  draft. Deny published, unknown and inconsistent states.
- **Save.** Accept target, expected starting revision, request identity
  and the bounded map only. Match the empty baseline on first save.
  Atomically establish a stable lesson identity, ordered placement, exact
  layout/component versions, slot and Content references, advance the
  revision and leave empty state on that same Programme. Keep unpublished.
  A later save against the current revision can explicitly replace the
  reference with another eligible revision on the same lesson. Retain
  prior revision evidence. Reject extra fields, cross-target identities,
  inline bodies, owner, access or publication changes. No second course
  ledger, participant version, edition, enrolment, attempt or outcome.
- **Order and retry.** Serialize on the Programme first, then protect
  current Identity and Content decisions in consistent owner order through
  commit. Check registration and all time limits again after blocking work.
  Reauthorise before comparing a request bound to actor, grant, Programme,
  operation, expected revision and exact input. An identical committed
  retry acknowledges the original effect once without restoring old data.
  Reject changed reuse. A different stale request conflicts without writing.
  Commit revision, retry evidence and required success evidence together.
  Roll back on any failed guard. On lost acknowledgement reopen through
  current authority and reconcile before resubmission. Never auto-overwrite.

### Content and Media and the reading layout

Content alone identifies and resolves the immutable body. Require a
synthetic source record, provenance, rights holder and permitted use,
attribution, risk disposition, exact Content type and version, source and
locale version identities and digests, linked translation provenance,
scoped independent review and approval evidence, validity and withdrawal
state. Bind these to private Studio use and the permitted component
contract. Programmes pins opaque exact references only. A locale switch
resolves the corresponding pinned variant. Require eligible EN and AF for
the bilingual example. No latest lookup, fallback or copied body.

Check current eligibility at selection, save, retry, reopen and preview.
Withhold on mismatch, missing rights, invalid review, expiry, correction
that invalidates use or withdrawal. Clear stale rendered text and prevent
reuse. Preserve historical references without exposing withdrawn bytes.
A replacement needs fresh review and an explicit authorised save. No
publication, author approval shortcut or general translation editor.

At main, `lib/new_you/content/candidate_review.ex:74` and
`assessment_publication.ex:78` target Temperament candidates. The discovery
and participation families in [COPY_REGISTRY.json](../../content-evidence/copy/COPY_REGISTRY.json)
are stubs. Neither pre-JIT pack supplies a lesson resolver or rights.
Require exact reviewed synthetic material and verify a Content-owned
resolution and withdrawal path. If missing, isolate that capability for
separate admission. Do not create another Content store.

`lib/new_you_web/components/design/section.ex` provides a titled split hero
with optional body, media and actions. `live/design_system_content.ex`
shows EN/AF prose and `live/frame_sets/programmes.ex` supplies presentation
examples. None establishes a registered lesson binding. Use the smallest
reviewed HEEx/LiveView reading layout with one required body slot at
position one. Accept only one versioned plain-text renderer there. Its
only content input is the authorised resolved text for the pinned locale,
escaped in a paragraph with correct language. No arbitrary markup, styles,
scripts, embeds, dynamic code, extra slots or creator-selected renderer.

Require independent review, passing tests and merged usable code for both
layout and component **before registration**. Then verify explicit
registration **before use** in the governed catalogue. Bind exact IDs and
versions, source paths and merged revision, review and test evidence,
allowed lesson type, slot, cardinality, order, configuration, locale,
responsive behaviour and active status. Require a working synthetic
example, phone and desktop preview, accessibility evidence and explicit
semantics that reading awards no completion, progress or credit. Reject
unknown, disabled or substituted bindings. No such complete evidence was
identified here. WELL-575 tracks this narrow prerequisite
under MG-573-01. Keep its separately authorised example isolated before
registration. Require independent source, frontend, eligibility and privacy
review, protected integration and verified main before the separate
registration decision. Verify the active registration before WELL-474.
Preserve WELL-186 consumers. Leave rich text to WELL-486.

### Presentation, Privacy and Audit

Keep the Operations shell and restricted return. Check destination, URL,
mount, reconnect and every event through the owners. No socket authority.
On denial remove private details and offer safe return or reauthentication
without disclosing existence. For an authorised conflict keep unsaved work
separate and offer reload before deliberate resubmission. Use eligible
versioned EN/AF controls, feedback and recovery under the copy registry,
glossary and style guide. Withhold missing sources. Preserve legal bodies,
consent and suppression. No access, payment or entitlement mutation.

The operation list in `lib/new_you/audit/studio_event.ex:48–64` lacks
structural actions. Extend it for distinct protected decisions.
Record actor, authority and target references, revision, purpose, outcome,
reason category, time and correlation under governed access and retention.
Keep E1 admission before elevation or activation and atomic E2 obligation
on narrowing with delayed central recovery. Preserve denial evidence
across rollback. Reconcile incomplete admissions once from durable facts
without replaying the write or guessing success. Exclude names, bodies,
credentials, tokens and raw payloads from logs, receipts and evidence.

Disable entry and writes first on rollback. Reject pending commands,
preserve maps, history, receipts and old constraints, and keep old readers
from treating populated records as blank. Use compatible additive changes
or forward recovery. Never erase a draft to restore rename eligibility.

## Phase 7C. Requirements submitted for ordered review

The [WELL-558 proof boundary](../../proof/fp-008/STUDIO_PROGRAMME_AUTHORITY_PROOF_v0.1.0.md)
and `test/new_you/programmes/studio_{authority,proof}_test.exs` cover the
default closure and disposable empty-only S2–S5 path. They do not establish
the following composition. Require fresh evidence on the integrated candidate.

| ID / WELL-474 | Exercise and required observation |
| --- | --- |
| D1 / AC1, AC3 | In LiveView and a browser, open assigned blank A through Studio. Show optional hierarchy, save one lesson without placeholders, reload in a fresh session and preview the exact text. Inspect durable state through Programmes. One identity, one ordered lesson, no copied body, unchanged name and no publication. Deny rename after save and retain blank rename on a separate eligible record. |
| D2 / AC2, AC3 | Two independently approved creators in separate sessions reopen the same A. After the first save, narrow one author grant and let manager scopes lapse. Deny creator provisioning. Re-establish independently scoped synthetic managers on populated A. Require a fresh independent decision and issue for that author’s exact structural purposes. With renewed assurance reopen the same revision under the new grant. Deny the prior grant and its retries. Deny provisioning, approval and issue on unknown, inconsistent or published targets. Deny an outsider, a read/rename-only holder and wrong-target or wrong-purpose requests through lists, direct URLs, forged events, reconnect and direct owner calls. No details, counts or writes leak. Save independently assigned blank B via the same interface during D3. Verify distinct revisions, receipts and grants. |
| D3 / AC1–2, AC4 | On isolated PostgreSQL TEST coordinate real owner transactions against the same empty baseline and again against a saved revision with distinct eligible replacements. Both creators read A at revision r. Hold creator 1 at the outcome boundary and observe creator 2 waiting on A. Before release, commit B through an independently assigned actor whose Account is free of the first transaction. Release creator 1. Exactly one A save wins each time. A stale save preserves the winner and history. Verify A and B by fresh reads. Show conflict and reload in the browser. Retry deliberately with a new request against the reread revision and fresh grant and exact Content checks. Verify the successor and earlier receipts. Retry after lost acknowledgement, restart and later edit. No duplicate or rewind. Reject changed request reuse. |
| D4 / AC2–4 | Order save against revocation and Content withdrawal both ways with controlled waits. Narrowing first prevents commit. Save first retains only that authorised revision and subsequent use fails closed for the affected authority or text. Cross grant, Session, MFA elevation and rights expiry during waits. Withdraw approval or disable registration. Verify denial on replay and reconnect, independent second-author scope and fresh elevation for surviving B. |
| D5 / AC1, AC3–4 | Verify merged registration and working example against exact sources. Substitute digest, locale, slot, order, component version, unreviewed text and inline markup separately. Deny invalid saves and withhold invalid previews without fallback. Verify escaped text, no completion effect and explicit adoption of an eligible successor. Reject extra configuration and unsupported locales. Prove a second compatible input, rollback and unchanged layout and registration consumers. Check both languages, heading order, zoom, narrow and desktop views, pointer, keyboard, logical visible focus, labelled controls, announced errors and success, contrast and reduced motion. |
| D6 / AC2–4 | Inject failure after map write and at required Audit recording. Fresh reads show no partial revision or receipt. Verify durable minimised denial, failed E1 and E2 boundaries, deferred materialisation and single recovery. Disable during a pending save, exercise compatible rollback and restart, inspect redaction and prove no external effect. |
| D7 / AC3–4 | Rerun integrated R1–R7 and S1–S6, including restricted return, ordinary navigation, Operations overview and scoped lookup. Preserve login, registration, recovery, assessment and rights consumers. Compare old records and action restrictions before and after the change. Recheck the next use on B without duplicate infrastructure. |

Trace D7 through `test/new_you_web/live/operations_live_test.exs`,
`test/new_you_web/design_section_test.exs:8–45`,
`test/new_you/temperament/candidates_test.exs`, the Identity suites named
in Studio S2–S6 and the actual resulting-main Studio tests. Keep
`docs/development/design_system_coverage.md:177–180` as presentation
evidence only. For a demonstrated defect start with a failing regression.
Record exact base, head, toolchain, commands, controlled order, independent
post-commit state and redacted evidence. Simulated writes or mocked owner
decisions cannot establish the cross-owner result.

### STOP conditions

Stop on missing authority, dependency, source, registration, proof or
expert evidence, changed assumptions, conflicting ownership, disclosure,
ambiguous ordering, stale acceptance, partial effects, lost history,
inaccessible recovery, consumer regression or any failed requirement.
Deny uncertain use. Record the affected obligation in WELL and return it
to its owner. Reconcile and repeat affected checks and independent review
before proceeding. Require applicable local and exact hosted gates,
independent Master Gate, authorised integration and resulting-main checks.
No proof choice, execution or feature admission follows from this text.
