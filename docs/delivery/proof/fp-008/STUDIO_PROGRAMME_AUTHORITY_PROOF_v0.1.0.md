# Assigned Studio authority proof decision

## Requirements freeze

Independent Master Gate reviewed the [Studio Programme contract](../../feature-contracts/fp-008/STUDIO_PROGRAMME_AUTHORITY_v0.1.0.md)
at `d647fb1fbe2a8d40db6d18aca8626411ee0d105e` against main
`1384ba27e806ddc1f2bd58294e4d28d673e50c6c`. Both WELL-557 decisions
bind contract SHA-256
`abb7a765f2c8c4b73dc7c85e4cd2946015602c3c70745dcd81c9b28a369b7c9d`.

Decision 1 (`a57d1a9a-483c-4240-a471-51a1788d70fd`) retained 7A approval
(lines 3–25), resolved MG-557-01 and approved 7B for the listed actions
(lines 27–144). It approved and froze 7C including S1–S6 and every STOP
condition (lines 146–186, final newline included, SHA-256
`e75ac407207a660dea94db7792e177383b6b9cc875e49f9dfb15c59eab3f9356`).
Reassess any substantive change.

## Post-freeze classification and design

Decision 2 (`94535718-254b-4e6b-b648-6b6e2186883e`) selected
`NEW_TRACER_BULLET` under Roadmap §4 principle 6, Delivery Atlas §18.1
and Product §24. TB-001 and WELL-556 establish existing Identity behaviour.
The S1 navigation filter, S2 Account target and S3–S4 locking and recheck
patterns leave one claim unproved. Current independent Programme-scoped
authority must control the actual Programmes commit across waits, loss
of authority, retries and evidence failures. Reuse those mechanisms and
their regression coverage.

Master Gate approved lines 163–175 with all S2–S5 obligations for WELL-558
AC1–4 respectively. Exercise real Identity, Programmes and applicable
Audit actions on two durable empty unpublished synthetic Programmes A and B
in isolated DevCore PostgreSQL TEST. Use a programme author, a distinct
Programme Grant Approver scoped to approve, a different currently scoped
revoker and a caller without author rights. Allow role overlap only within
7B. Change only the private working name. No mocked decision or simulated
write.

Coordinate two transactions with controlled waits and time boundaries.
Prove independent issue and scope denials, withdrawal and expiry during
waits, both revoke/write orders, continued denial of A and renewed use of
B only after fresh elevation. Verify single-effect replay, E1 admission
before activation or elevation, atomic E2 obligations with delayed
materialisation, rollback and retry after uncertain outcomes. Record
exact revisions, ordered outcomes and minimised evidence from independent
fresh reads. Any mismatch or ambiguous order fails the proof.

## Phase 8 entry and feature acceptance

Phase 8 is required and awaits separate admission. WELL-558 depends on
verified WELL-557 integration. Before any trial reconcile current main,
both routers, sources and dependencies. Require applicable Product §24
gates, independent security and privacy disposition, acceptance and STOP
criteria and fresh dependency-cleared Plane Ready readback. No held branch
may supply a dependency.

WELL-472 retains direct dependencies on WELL-471 and WELL-557 alongside
WELL-558. Require a successful independently verified proof and, for
repository changes, verified integration and resulting-main reconciliation
before clearing that proof dependency. WELL-472 retains S1 and S6 browser
and integrated consumer journeys and all six feature requirements.
This decision grants no execution, feature entry, PR approval, scheduling
credit, broader FP-008 certification, integrated exit or release.
