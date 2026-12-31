# NewYou Engineering Contract

This file is manually owned by NewYou. Generated framework documentation never replaces it.

## Authority and execution sources

GitHub is canonical for durable governance and implementation evidence.
Plane project "WELL" is canonical for live execution state beneath that law: work-item state, priority, blockers, dependencies, sequencing, acceptance criteria, discovered work and review/merge readiness.

For current durable routing start with:
1. `docs/README.md`
2. `docs/governance/CURRENT_GOVERNANCE_ROUTER.json`

Use the governance router's `architecture_references` only when exact source, identifier-level reasoning or deep Architecture tracing is required.
`docs/history/CURRENT_AUTHORITY_MANIFEST_v1.0.0.json` is frozen historical/provenance input for Foundation Full, not a current router.
`docs/history/02_OPEN_WORK_v1.2.90.md` is frozen legacy evidence, not live execution authority.

Durable authority order is:
> Product Law → Architecture Law → Domain Law → governing Roadmap → applicable supporting authority → semantic Feature/JIT/proof contracts where required → implementation.

Plane never overrides durable GitHub law. If Plane and durable authority conflict, STOP only the affected work, record the evidence in Plane and reconcile the smallest correct upstream authority.
Working or derived artifacts such as Delivery Atlas, Skeleton, HARDEN, JIT dossiers and proof contracts change only when their semantic contract changes. Status-only changes belong in Plane.
Durable governance is read-only during ordinary implementation. Amend it only for a deliberate durable semantic change or a proven upstream governance contradiction.

## Development workflow

- Make all changes on a git branch.
- Use an isolated worktree where appropriate.
- Create a PR for implementation or repository changes so they can be reviewed.
- Do not merge unless explicitly authorised under the applicable governing merge procedure. For eligible founder-development PRs, the authenticated exact-head `APPROVED` review described under **Founder-development merge** constitutes standing merge authorisation.
- After merge and local sync, leave the repository clean and ready for the next agent.

## Codebase and Modules

Prefer deep, cohesive modules with small, stable public interfaces. Keep related behaviour together, hide implementation complexity, and split code only when there is a meaningful responsibility or technical boundary. Prove correctness through risk-appropriate automated tests.

### Codebase intelligence and navigation

Use the most targeted available mechanism to understand existing implementation before making changes.

- Floorplan is a derived, non-authoritative codebase navigation index. When available and sufficiently current, prefer targeted queries for unfamiliar, cross-module or cross-Domain work before broad repository exploration.
- Consult relevant canonical implementation knowledge maps under `docs/development/knowledge/`. Use Floorplan to find related implementation without duplicating the maps' semantic descriptions.
- Verify material graph-derived assumptions against current source, tests, migrations and framework behaviour in the active worktree.
- Use native Elixir tooling, targeted searches, Phoenix route inspection and Ash introspection where graph coverage is incomplete. Missing entries establish nothing about callers, actions, policies, routes, lifecycle transitions or dependencies.
- Query only the relevant implementation area. Keep generated graph artifacts worktree-local and free of secrets and sensitive data. Refresh affected information after meaningful changes where useful.
- Prefer native tooling and Igniter for supported source transformations. Use direct Sourceror automation only for a concrete lower-level AST manipulation need.
- If Floorplan is unavailable, stale or incomplete, continue with direct source inspection. Floorplan availability and freshness are outside the execution and merge gates.

Treat navigation indexes, generated descriptions and automated findings as discovery aids. Use governing sources for authority and executable checks for proof.

## Delivery modes

NewYou has two distinct delivery modes.

### New vertical slice or substantial feature

Use proportional planning:

`reconnaissance → /grilling when materially needed → to-spec only when durable semantics are missing → to-tickets when decomposition helps → Plane`

Do not force every slice through every ceremony.

A "/grilling" may conclude that current authority is sufficient and the remaining decisions are JIT implementation choices.

### Ready implementation ticket

Fresh implementation starts only from a dependency-cleared Plane ticket in `Ready`.

`Ready` means there is sufficient durable direction and executable acceptance criteria to implement, while leaving normal engineering design to JIT development.

It does not mean every Resource, table, field, action, constraint, transaction mechanism or internal representation has already been designed.

Before implementing a Ready ticket, follow **Required skills** below.

Do not routinely invoke "/grilling", "to-spec" or "to-tickets" again inside a Ready ticket.

A Ready ticket can still uncover genuinely new information. Discovery alone does not make the ticket blocked.

### Plane execution boundary

Only `Ready` authorises a fresh implementation agent to begin a ticket.

- `Backlog`, `Planning` and `Blocked` are not executable.
- `In Progress`, `In Review`, `Changes Requested`, `Ready to Merge` and `Merging` describe work already in progress.
- `Done` is terminal only after required post-merge/resulting-main reconciliation.

These are **Plane ticket states**. `IMPLEMENTING`, `TARGETED_FAILURE`, `CANDIDATE_STABLE`, `LOCAL_VERIFIED`, `HOSTED_VERIFIED`, `APPROVED` and `INTEGRATED` below are **engineering verification stages**, not additional Plane states. Neither set replaces the other.

Before dispatch or implementation, reverify:

- the ticket is still `Ready`;
- blockers and dependencies are resolved;
- acceptance criteria remain coherent and executable;
- current `main` has not invalidated the ticket;
- no already-known upstream contradiction exists.

After the readiness gate passes and immediately before implementation begins, move the ticket:

`Ready → In Progress`

When the implementation PR is opened and ready for independent review, move it:

`In Progress → In Review`

Search Plane before creating work. Do not create duplicates.

All material delivery work belongs in Plane, including executable work, blockers/dependencies, defects, discovered work, security/privacy concerns and release/proof gaps.

Do not leave delivery-affecting work only in chat, PR comments, TODOs, handoff notes or memory.

Keep Plane focused on active delivery and near-term executable work. Do not pre-create speculative future tasks.

## Reconnaissance

Before "/grilling", "to-spec", "to-tickets" or material implementation, inspect the relevant live state (Invoke /repository-reconnaissance skill):

1. `docs/README.md`, `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` and, where relevant, `docs/delivery/CURRENT_DELIVERY_ROUTER.json`;
2. applicable durable Product/Decision, Architecture, Domain, Roadmap and supporting authority;
3. relevant semantic Feature/JIT/proof contracts;
4. live Plane work, blockers, dependencies and acceptance criteria;
5. actual code, tests, migrations and dependency versions.

### Participant-facing copy and localisation

When a task creates, changes or renders participant-visible copy, inspect `docs/delivery/content-evidence/copy/` during reconnaissance, including `COPY_REGISTRY.json` and the relevant journey/page/glossary/style files.

- Reuse existing semantic copy keys where the meaning is the same; do not create independent duplicate strings.
- `candidate` copy is not approved copy. If acceptance criteria require exact approved content, use only the eligible approved version or treat its absence as an execution blocker.
- Do not invent or casually rewrite Class A governed copy. Preserve exact approved bytes where required.
- Respect EN/AF requirements and any governed no-fallback rule.
- Ordinary low-risk copy remains a JIT implementation choice where authority does not require exact approved wording.
- The copy workspace defines semantic content identity; it does not by itself mandate a CMS, database Resource, translation mechanism or other runtime architecture.

Follow evidence only as far as the task requires. Do not load the entire historical archive by default.

Do not re-grill, re-spec or re-ticket settled decisions without new evidence, changed scope or a proven contradiction.

## JIT implementation decision model

NewYou deliberately uses just-in-time implementation design.

Governance defines durable outcomes, ownership, invariants, externally meaningful lifecycle semantics, security/privacy/safety boundaries, cross-Domain rules and explicit prohibitions.

It is not expected to pre-specify every internal engineering mechanism.

Classify material questions as follows.

### LOCKED

Current durable authority answers the material business or architectural question.

Follow it.

### JIT IMPLEMENTATION CHOICE

This is the default classification for implementation detail not fixed by durable authority.

When authority defines the required outcome and boundaries but leaves the mechanism open, choose the simplest compliant implementation, test it and continue.

Examples include, where not otherwise locked:

- a private Domain-owned Resource or extension to an existing Resource;
- tables, fields and internal attributes;
- Ash actions, changes, validations and code interfaces;
- identities, indexes and database constraints;
- transaction composition;
- concurrency/arbitration mechanisms;
- idempotency implementation;
- retention or tombstone mechanisms required to satisfy an existing invariant;
- internal modules and helper boundaries;
- migration shape;
- internal result/error representation;
- selection among compliant framework mechanisms.

A private implementation Resource does not become new business authority merely because it is durable.

The absence of an implementation detail from governance does not mean governance is incomplete.

Material JIT choices become durable through code, migrations and constraints where applicable, tests, and Plane/PR evidence.

Do not amend Product, Architecture, Domain, Roadmap or semantic contracts merely to record an implementation choice.

### UPSTREAM GOVERNANCE CONTRADICTION

This classification is exceptional.

Use it only when implementation cannot proceed correctly without changing or inventing a material durable semantic such as:

- Domain/business ownership;
- externally meaningful lifecycle behaviour;
- authorization or entitlement;
- security/privacy/safety requirements;
- legal, clinical or commercial policy;
- cross-Domain authority;
- another expensive-to-reverse invariant that belongs above implementation.

A missing Resource, table, field, action, index, retention mechanism, transaction strategy or framework choice is not by itself an upstream contradiction.

Before blocking for governance, demonstrate all three:

1. the exact governing statements that conflict or are insufficient;
2. why no reasonable compliant JIT implementation can satisfy them;
3. the material durable semantic that would otherwise have to be invented or changed.

If all three cannot be demonstrated, continue as a `JIT IMPLEMENTATION CHOICE`.

When a genuine contradiction exists, STOP only the affected work, record exact evidence in Plane and escalate the smallest correct upstream authority.

## Implementation presumption

For a dependency-cleared `Ready` ticket:

Prefer implementation over governance amendment.

Do not re-grill, re-spec, create governance successors, block a ticket or wait for Foundation Full merely because implementation revealed an unspecified engineering detail.

Do not ask the human to choose between ordinary compliant implementation alternatives. Evaluate the alternatives and select the simplest compliant design.

Ask or escalate only when the unresolved choice would materially change a durable or expensive-to-reverse semantic.

## Domain and persistence invariants

Every durable business truth has exactly one authoritative Domain owner.

Cross-Domain mutation goes through the owning Domain/Ash interface.

Derived state, caches, Analytics, search indexes, provider state, PubSub and UI projections never become business authority.

Business writes use owning Ash interfaces. Controllers, LiveViews and workers call the owning Domain/application interface.

Do not introduce parallel ordinary `NewYou.Repo`, raw SQL or `Ecto.Multi` business-write APIs. `mise exec -- devcore-project run test -- mix check.architecture` enforces these boundaries.

Do not introduce Redis, extra services, extra Repos, ETS/process authority, replicas, Rust/Rustler, microservices or speculative infrastructure without demonstrated need and authority.

## Development-First Priority — Mandatory

**Platform development is the current TOP PRIORITY.**

The platform must be built before real-world organisational role allocation and production permission provisioning become operational requirements.

The following rules are mandatory for every implementation agent:

1. **Never make future production permissions a development prerequisite.**
   - Do not require real runtime IdentityGrants.
   - Do not require production role assignments.
   - Do not require named human approvers.
   - Do not require organisational separation of roles.
   - Do not ask the user to nominate people to hold or approve roles.
   - Do not block implementation, testing, migrations, seeds, engineering administration or verification because these arrangements have not been provisioned.

2. **The user is currently the sole developer/operator.**
   - JC may exercise all authorised non-production development and administration activities.
   - One identity may hold multiple roles.
   - Do not require JC to split roles or appoint other people during development.
   - This is development execution authority, not unrestricted production business authority.

3. **Build the role-based authorization architecture, but defer real-world provisioning.**
   - Capabilities must belong to governed roles, scopes and applicable relationships.
   - Implement the required authorization mechanisms as part of development.
   - Use deterministic synthetic identities, roles, grants and approver roles in DEV/TEST.
   - Test allowed and denied actions, scope restrictions, expiry, revocation, independent approval and relevant security boundaries.
   - Never replace role-based authorization with direct user permissions or disable production security to simplify development.

4. **Production role provisioning is a later operational activity.**
   - Real people will receive their required role assignments when the platform reaches operational/production provisioning.
   - Organisational separation and actual production approver assignments must be completed before the applicable sensitive production capabilities are activated.
   - This future activity must not block ordinary platform development.

5. **Interpret missing approver authority correctly.**
   - A missing real-world approver blocks materialisation or use of the affected sensitive production grant, not development of its authorization mechanism.
   - Use synthetic role-bearing identities to exercise approval and denial paths during development.
   - Preserve the prohibition against sensitive self-approval.
   - Stop only when an actual external requirement is intrinsically necessary for the bounded development action, as permitted by Product Law §15.1A.

6. **Do not repeatedly raise settled future provisioning questions.**
   - Do not reopen role allocation, human appointments or production permission provisioning in unrelated tickets.
   - Do not create blockers or governance amendments for these matters.
   - Keep development moving using current authority and the simplest compliant JIT implementation.

**Authority:** Product Law §15.1A and §15.1B; DEC-317 and DEC-318.

This section governs development execution. It does not override Product, Architecture, Domain or production security authority.

## Authorization and capability authority

Resolve authorization through governed roles, scopes and applicable relationships.

Capabilities belong to governed roles/scopes/relationships. Named people may receive explicit grants; they never define capability authority.

Do not attach a business capability directly to a named user as a shortcut. Treat that as an upstream governance contradiction.

Governed bootstrap may establish initial explicit role/scope grants, but bootstrap itself holds no business capability. After bootstrap, sensitive grants require the appropriate role-based independent approver, distinct from the subject.

Multiple valid roles on one identity are expected and supported.

Platform Administrator, developer or founder status does not imply expert Domain authority.

Super Admin is break-glass, not a universal bypass.

An unresolved required approver authority is a STOP condition
only for materialising or using the affected sensitive runtime/production
grant or performing an external operation requiring
that authority. It is never, by itself, a blocker to developing
or testing the authorization mechanism. Apply the
Development-First Priority rules above.

## Lifecycle requirements

Every meaningful lifecycle must explicitly cover, as applicable:

- states;
- transitions;
- guards and invariants;
- side effects;
- terminal states;
- authorization;
- concurrency;
- idempotency;
- retries;
- failure behaviour;
- restart/recovery/reconciliation.

Lifecycle correctness must be enforced by the owning durable authority, not process-local state.

## Required skills

Before implementing a Ready ticket use:

`.agents/skills/ticket-implement/SKILL.md`

Before implementation involving Ash-backed behaviour or durable state, load the relevant Ash skill/reference.

For frontend components, styling, themes or browser interactions, load
[`newyou-frontend`](.agents/skills/newyou-frontend/SKILL.md). NewYou's visual
authority governs generic design advice. Use installed source and
version-matched official documentation for framework API behaviour.

Before handoff or merge recommendation use:

`.agents/skills/code-change-verification/SKILL.md`

Load other generated framework skills only when relevant.

The legacy `.agents/skills/project-implementation/SKILL.md` may remain only as a compatibility shim for existing references. It must delegate to "ticket-implement", not define a competing workflow.

## Evidence

Do not guess material framework or package APIs.

Prefer evidence in this order:

1. current repository authority and implementation;
2. relevant generated framework skills;
3. runtime/Tidewave evidence;
4. version-matched official HexDocs/source;
5. model memory last.

Use generated skills for discovery, not as authority over current APIs. If they conflict with version-matched official HexDocs/source, check the actual dependency version and follow official primary evidence.

Verify current stable package/API facts and distinguish stable releases from prerelease or main-branch documentation.

## Local DevCore credentials

DO NOT ASK THE USER FOR LOCAL DB PASSWORDS OR DEVCORE-MANAGED DB VARIABLES.

NewYou uses existing shared DEV and TEST PostgreSQL allocations. Every linked worktree has separate Git-ignored `.env.dev.local` and `.env.test.local` files. A new worktree can lack these files even when both databases and their centrally managed credentials are healthy. T3 Code may render them in its worktree setup action; agents must still verify readiness in their actual working directory.

If `.devcore/project.conf` exists:

1. From the current repository/worktree root, run `devcore-project doctor`.
2. If the only reported problem is a missing or stale worktree-local rendered environment file, run `devcore-project render`, then rerun `devcore-project doctor`. Rendering uses existing central credentials; it does not provision databases or change role passwords.
3. If authentication, role/ownership invariants, central credentials, PostgreSQL services, or other infrastructure checks fail, stop environment preparation and report the exact non-secret error. Do not automatically invoke `devcore-project activate` or change shared state.
4. Run local Elixir/Mix commands requiring a project environment with:
   - `mise exec -- devcore-project run dev -- <command>`
   - `mise exec -- devcore-project run test -- <command>`

When a proof requires disposable TEST, use the [explicit DevCore workflow](.devcore/README.md#disposable-test-on-demand). Select a free loopback port. The wrapper invokes Mise, verifies its own database and cleans up only its execution-owned resources. Shared DEV and TEST remain the defaults.

If doctor passes initially, proceed without render. Rendering is allowed automatically only for the missing/stale local-file case above; a healthy worktree needs no recovery.

`devcore-project activate` is a provisioning operation, not routine worktree setup or a generic doctor-failure repair. Use it only for separately authorised workstation provisioning, never as an automatic fallback in agent startup.

Never request, print or commit password values or rendered secret-bearing files.

The repository must not start, stop, recreate or delete shared DevCore services or volumes.

Redis is not used by NewYou.

Both PostgreSQL roles must remain `NOCREATEDB`.

## Full local verification

Use the code-change-verification handoff executor for full local verification. Serial is the canonical default. For an owner-approved opt-in invocation, follow the [DevCore verification instructions](.devcore/README.md#parallel-verification). The handoff and documented broad disposable wrapper share one [full-verification lease](.devcore/README.md#common-full-verification-lease) per user across NewYou worktrees. The handoff caps ordinary opt-in runs at two workers. Only on `jc-kubuntu`, explicit owner approval for a four-or-two qualification run permits `--four-or-two` instead of `--workers`. Accept four or two at admission and defer below two. Never retry a failed run with fewer workers. Diagnose any failed or deferred invocation before running another check.

Focused tests continue through Mise and the normal DevCore TEST profile.

Separately owner-approved exact-eight qualification on `jc-kubuntu` uses
`local --verification parallel --approve-parallel --exact-workers 8`,
without `--workers` or `--four-or-two`, **only after the shared
full-verification lease (WELL-566) and reviewed 1.4.1 release/install/rollback
prerequisites are independently satisfied**. Use the exact profile or defer;
preserve both fresh overlapping pressure observations, unchanged proof and
cleanup gates and exact installed executable identity. Serial remains the
default. Older reviewed 1.3.1 and 1.4.0 can run ordinary profiles, never
new exact eight. Only 1.3.1 lacks expanded-format support and must refuse an
extended live record or compatibility marker. Historical recorded recovery
requires the original reviewed installed pin, not a version change. No private
lab evidence or automatic fallback
substitutes for qualifying the canonical profile.

## Local Elixir toolchain execution

NewYou pins Elixir and Erlang/OTP in `.tool-versions`.

All local commands that invoke Elixir or Mix MUST start with `mise exec --`. This applies in the primary checkout and every isolated worktree, including `elixir`, `iex`, Mix tasks and targeted tests.

For commands that need NewYou's DEV or TEST environment, put DevCore inside Mise so Mise selects the pinned runtime and DevCore supplies the requested environment:

- `mise exec -- devcore-project run dev -- mix <task>`
- `mise exec -- devcore-project run test -- mix <task>`

Do not run local Mix commands through an unwrapped `devcore-project run ...` command or rely on the calling shell's active Elixir version. This rule does not apply to `devcore-project plan`, `doctor`, `render` or `activate`, which do not invoke Elixir or Mix. GitHub Actions uses its configured runner toolchain.

Before reporting local verification success, record the exact command, the resolved Elixir and Erlang/OTP versions from `mise current`, and the observed outcome. Confirm the active Elixir runtime with `mise exec -- elixir --version`.

## Ash-first mechanism selection

Ash is the default application framework.

For implementation involving business behaviour, durable state, authorization, authentication, lifecycle, history, async work, audit/evidence, cross-Domain coordination or Ash-backed web flows:

1. load `.agents/skills/ash-framework/SKILL.md` and relevant generated references;
2. evaluate the Ash capabilities that materially match the requirement;
3. verify current APIs and compatibility against official primary sources;
4. prefer a fitting Ash mechanism over bespoke Elixir/Ecto/OTP plumbing when it satisfies the requirement without violating authority;
5. record material selections where useful as `USE`, `NOT APPLICABLE`, `DEFER` or `BLOCKED / NEEDS AUTHORITY`.

Evaluate relevant core Resources/actions/interfaces, policies, identities/constraints and applicable extensions such as AshPostgres, AshAuthentication, AshPhoenix, AshOban, AshStateMachine, Signals, Temporal Resources, Cloak or history/archive tooling only when their capability materially matches the ticket.

For cross-Domain reactions or event-like coordination, explicitly consider Ash Signals.

For historical/as-of/effective-period requirements, explicitly consider Temporal Resources.

Neither Signals nor Temporal Resources becomes business authority merely because it is technically useful.

Evaluation is not installation authority. A new dependency requires a concrete need, compatibility with the current stack, current stable-version/API verification and any required Architecture/Security/Domain approval.

Re-evaluate material framework choices at implementation time when versions, capabilities, scope or authority have changed since planning.

## Implementation discipline

For a Ready ticket:

1. reverify Plane state and dependencies;
2. inspect relevant authority and actual code/tests/migrations/dependencies;
3. identify the existing implementation seam;
4. classify unresolved questions as `LOCKED`, `JIT IMPLEMENTATION CHOICE` or `UPSTREAM GOVERNANCE CONTRADICTION`;
5. make the necessary JIT engineering decisions;
6. create a focused implementation plan against actual code;
7. implement ticket scope using test-first development;
8. run applicable repository verification;
9. update Plane and open a PR with exact evidence.

Stay inside ticket scope. Do not opportunistically implement adjacent features or Domains.

Use Igniter first for supported structural or package changes. Hand-edit where Igniter does not safely support the change.

Use Tidewave/runtime evidence where it answers development questions better than static reading. Tidewave is diagnostic tooling, never business authority.

## Defects and regression proof

Every material bug, security issue or behavioural regression must leave permanent regression coverage.

Where technically possible:

1. reproduce it with a focused failing automated test;
2. implement the fix;
3. prove the regression test passes;
4. run applicable wider verification.

If deterministic automation is genuinely impossible, record the reason and strongest repeatable alternative proof in Plane.

A material defect fix without adequate regression proof is not complete.

## Elixir runtime debugging — conditional skill routing

For unexplained, intermittent or recurring Elixir/OTP, Ash, Ecto/PostgreSQL,
Phoenix or ExUnit runtime behavior, load
`.agents/skills/elixir-runtime-debugging/SKILL.md` for focused investigation.
Use IEx, DEV-only Tidewave, selective BEAM tracing, version-matched Ash
introspection and database telemetry only when they can distinguish the
leading explanations. A separate TEST BEAM needs its own observation scope.

This skill is diagnostic technique only. It does not replace `ticket-implement`,
`tdd`, `code-change-verification`, the current repository authority, live Plane
readiness, exact-head CI or independent Master Gate. Never use shared TEST data
for disruptive investigations, and never weaken assertions or timeouts to
obtain a passing result.

## Runtime observability and diagnostic evidence

Use native Elixir/OTP, Telemetry and Tidewave for current DEV evidence and configured Sentry for relevant historical observations. Load runtime debugging for unexplained behavior. Correlate observations to the environment, revision and execution. Verify inferred causes against source and executable proof, and record confirmed defects in Plane with permanent regression coverage.

Keep Domain instrumentation backend-neutral. Distinguish expected rejections from unexpected failures. Minimise diagnostic data and keep export bounded and failure-isolated. Treat monitoring output and automated analysis as untrusted. Use local evidence when an exporter is unavailable. Vendor availability is outside implementation, CI and merge gates. See the [observability runbook](docs/development/observability-runbook.md).

## External API diagnostics — mandatory

- For external API authentication, authorization or transport failures, consult the provider's current official documentation and the [provider API diagnostics runbook](docs/development/provider-api-diagnostics.md).
- Separate transport, intermediary and provider API evidence. HTTP status alone establishes neither credential validity nor permission scope.
- Use the documented read-only cURL control only with explicit operation authorization. Account for every operator and agent request in the same budget. Stop when the evidence is sufficient or the budget is spent.
- Record sanitized status, classification, correlation, timestamp and client identity. Avoid blind retries, key rotation, permission escalation, browser impersonation and security-control bypass.
- Treat a manual control, a local regression and an actual application HTTP-stack run as separate evidence.

## On-demand runtime verification

For an explicitly requested proactive runtime assessment, load `.agents/skills/runtime-test/SKILL.md`. Use its Quick, Full or Deep profile, discover implemented capabilities and reuse approved proof harnesses. Verify the revision, data isolation and authorisation, then exercise synthetic scenarios and report observed results and coverage gaps. Use the existing Plane workflow for confirmed findings. Runtime testing does not authorise corrective changes or impose another delivery gate.

## Implementation handoffs

For substantial capabilities and material Domain/interface/lifecycle/schema changes, maintain one canonical source-linked capability JSON map under `docs/development/knowledge/` in the same implementation PR using `docs/development/implementation-handoff-standard.md`. Record a brief documentation-impact determination in every implementation PR. Provide a concise technical PR description. CI generates informational mechanical snapshots without branch mutation; existing historical records remain available and new history records are not mandatory. Do not duplicate the canonical JSON in a Markdown handoff. Later material changes maintain the existing handoff; proof-only work updates its proof section or a focused addendum. Trivial helpers, cosmetic and editorial changes may be exempt with rationale.

Independent Master Gate verifies required handoff accuracy against the exact reviewed head. Missing or materially inaccurate required documentation means "CHANGES REQUIRED" for that PR. No routine after-merge documentation ticket or unrelated blocker is required. Apply prospectively after WELL-96 integration, without retroactively blocking completed work or already-active WELL-7.

Handoffs describe implementation at a recorded Git SHA. Future agents must verify current source and live Plane state separately before relying on them. They are not Product, Architecture, Domain or execution authority. Plane remains the live execution ledger; existing exact-head and resulting-main verification still apply. Shape/reference validation does not replace semantic review.

## Verification, review and merge

The `mix check` alias is the canonical fast engineering gate. `mix check.deep` is the slower engineering gate. Canonical full shared TEST uses the coordinated local handoff (which invokes the ordinary Mise-pinned DevCore TEST backend); the documented [disposable TEST wrapper](.devcore/README.md#disposable-test-on-demand) also supports directly coordinated broad checks. Only explicitly file-targeted standalone focused development is independent of the common full-verification lease. Use the documented wrapper when isolation is needed. The selected environment does not change the required checks. For a canonical serial receipt on disposable TEST, pass `--disposable-port PORT` to the handoff's `local` stage with the usual focused commands. Omit it to use shared serial TEST.

Foundation Smoke runs on every PR and validates current routing and merge-gate topology.

Application CI runs for routed engineering changes.

Foundation Full is historical/provenance certification in the nightly hardening workflow only. Its schedule targets 02:00 Africa/Johannesburg; GitHub may delay or drop a scheduled start. It is not a pull request or manual-dispatch gate.

The operational CI topology is documented in:

`docs/development/foundation-integrity-merge-gate.md`

Do not wait for the nightly Foundation Full during routine implementation. The required PR gates are Foundation Smoke and routed Application CI/Hex security audit when applicable.

Ordinary JIT implementation choices do not justify governance amendments merely to obtain Foundation Full evidence.

Investigate material Foundation Full regressions reported by a nightly run against `main`, and use the recorded run SHA to identify affected changes.

### Verification stages and failure diagnosis

Focused development proof answers whether the changed implementation behaves correctly. During IMPLEMENTING, run the narrowest useful test, formatting, compile, architecture or Python contract check. Do not run `mix check` after every edit or `mix check.deep` during each iteration. Reuse settled reconnaissance until a relevant input changes.

When a broad verification command fails, diagnose the failure before repeating that broad command. Enter TARGETED_FAILURE and:

1. Record the failing command and exact source SHA, including any uncommitted inputs.
2. Inspect the failing test, step, compilation error or relevant logs.
3. Classify the cause as an implementation defect, test defect, environment issue, dependency issue, fixture interference or suspected nondeterminism.
4. Reproduce with the narrowest appropriate command.
5. Correct the identified cause and run focused verification on the correction.
6. Return to CANDIDATE_STABLE only after focused checks pass and material implementation is complete, then rerun the applicable complete gate.

Never blindly rerun an expensive suite on unchanged inputs. An unchanged-input retry needs a documented diagnostic reason, such as a suspected transient infrastructure failure. A successful retry does not resolve the original failure; investigate it. Do not weaken tests, assertions, security checks or timeouts to hide failures.

Final candidate proof checks the complete applicable repository obligations. For the local verification route, a stable candidate with application code or executable engineering changes runs `mix check` once in either supported TEST environment. It includes architecture validation. Run `mix check.deep` in the same supported environment for application code, dependencies or architecture-rule changes, plus applicable checks not included by those aliases. The explicitly eligible hosted-first route below substitutes authenticated equivalent hosted proof for duplicative broad local execution only. Focused tests do not replace final integration proof. Material corrections invalidate affected evidence and require fresh verification; there is no artificial retry limit after actual changes.

For proven non-executable documentation, inspect the complete diff and actual consumers. Run directly relevant documentation, instruction, router, knowledge and provenance checks; verify security and workflow requirements remain intact. File extensions alone do not establish an exemption. A Markdown build input still needs its applicable engineering gates. OCR is optional advisory evidence. Do not require the full Elixir suite solely because a file is Markdown.

LOCAL_VERIFIED requires ticket-scoped focused tests, all applicable local gates passing, and a clean committed worktree. Any local failure stops progression. Follow the ticket skill for the source commit and Draft PR. Final provenance and hosted checks still bind the exact final PR head/base.

For the local route after LOCAL_VERIFIED, follow local verification → optional OCR → required exact-head hosted CI → required independent Master Gate. OCR is advisory and is not required for review-ready handoff, approval or merge. Required Foundation Integrity, Foundation Smoke and applicable routed Application CI/Hex lanes must succeed for the exact final head and current base; semantic knowledge validation remains required. Pending, failed, cancelled, skipped, missing or stale required checks stop handoff. Source changes invalidate affected tests, CI and independent approval; base changes require current-candidate verification. Resulting-main verification remains mandatory before Plane Done.

### Hosted-first exact verification (WELL-568)

Prefer hosted-first for ordinary CI-covered changes **only after a positive exact-scope determination** under the code-change-verification skill. Keep focused development checks where useful and commit/publish the signed candidate as Draft against current main. GitHub Application CI runs the canonical static checks, fresh isolated DB shards with complete independent coverage, DEV/PROD exclusions, workload and Paystack proofs, the separate 17-case owned-DB Studio committed-state proof, and applicable deep and Hex checks. A green label alone is insufficient. Do not duplicate the broad local gate when all applicable proof is genuinely covered.

The implementation account records the exact scoped acceptance-to-test mapping and candidate in Plane; the other eligible account independently reads the current ticket, child/dependency requirements, holds, full changed paths and proof catalog, and records an eligible Plane comment and exact-head GitHub COMMENTED scope review under the skill's machine-readable contract. A scope review is not approval. Verify concrete required identities/steps in the authenticated completed current Foundation run. The `hosted-finish` stage reads those provider records, exact candidate/tree and same-attempt coverage artifacts; it produces `HOSTED_VERIFIED` rather than `LOCAL_VERIFIED`, with local and OCR not run by that route. Never manufacture or import a local receipt, waive a known failure, or treat an earlier candidate's evidence as current.

Any explicit local, disposable/committed-state, real provider, human/manual/browser-environment, workstation, runner/cache/lease/resource, native release/rights or other missing/uncertain acceptance requires the existing local and applicable specialist proofs instead; resolve holds separately. The hosted inventory is not assumed identical to the local inventory: WELL-569 provides the actual 17 named Studio committed-state identities in a separate owned disposable hosted job, not in the ordinary marker-free shards, while some recovery lease cases register only on hosted CI. Require that genuine same-attempt separate Studio witness as well as ordinary coverage; never equate counts with acceptance. Hosted-first conservatively retains local proof for directly affected Studio/Programme/Identity/Audit (including their maps), all migrations and browser-test harness inputs pending scope-specific independent evidence, and relevant infrastructure/verification/governance/architecture-rule paths, and the independent reviewer must affirm no affected local-only coverage (including cross-cutting dependencies). Never set a synthetic marker to turn on a proof. Unknown, unsupported, disputed or held scope remains on the local route. The proven non-executable documentation route retains scoped checks.

Host eligibility, signed source, successful current required CI and semantic knowledge are all prerequisites to independent Master Gate. Re-read live Plane and actual exact evidence, resolve only satisfied holds, remove Draft only after verification, then require a fresh eligible approval of the latest head/push before normal protected merge and resulting-main reconciliation. No change to branch protection, independent review, native candidate/result, nightly evidence or ticket-specific acceptance.

APPROVED requires authenticated independent Master Gate approval for the exact final head. Before authorised integration run the read-only native candidate check. INTEGRATED requires the read-only native result check and resulting-main reconciliation. Only that proof permits Plane Done and dependent work. Merge alone never completes delivery.

### Routine PR identity preflight

Before creating or updating a routine PR, run `gh api user --jq .login` and `python3 -m tools.newyou_attest pr-preflight`, adding `--pr NUMBER` for an existing PR. Use authenticated `JC-Agents` or `JCSchoeman96`. Use the PR author's account for routine implementation updates; synchronization events from the other account do not fail CI. The other account independently reviews the exact final head and must not have made the latest reviewable push. Git commit name and email do not verify GitHub identity. Stop on mismatched or unverifiable authentication. Each account authenticates separately.

### Optional OCR advisory review

OCR is optional. A skipped run is `NOT_RUN`, never `PASS`; unavailable, partial, failed, timed-out or budget-limited attempts do not independently block a PR and must never be reported as complete. Independent Master Gate reviews the complete diff, including all paths OCR excludes. Use `.agents/skills/code-change-verification/scripts/handoff.py` and its verification skill when selecting OCR.

OCR runs only on the developer's local machine with their protected ChatGPT plan, never in GitHub Actions or shared CI. Preview every selected and excluded path before spending tokens. Use low review effort, concurrency 1 and a positive conservative soft budget (default 100,000). A request can exceed the budget. Prefer `gpt-6-luna` with medium model reasoning effort where supported; model reasoning is separate from low review-round effort. Do not automatically retry, change provider, use API-key fallback or increase the budget to obtain a pass. Report actual model, configuration, coverage, warnings, failures and limitations without credentials.

For a claimed complete OCR result, parse JSON and require `ocr.run-manifest/v1`, a fresh session and exact resolved range, matching preview and complete selected coverage with no failed/waived/reused files, warnings or exhausted budget. Exit zero alone proves nothing. Partial OCR remains partial. Investigate credible findings and submit material findings for independent adjudication; do not silently discard them or self-approve. T3Code metadata is not proof. The independent reviewer may prefer GPT-6 Luna with medium reasoning where selectable, but that preference is not a merge gate.

Any source-changing correction invalidates affected local and hosted CI proof and independent approval. Existing OCR evidence must be accurately identified as stale when its inputs change. Require current-base candidate proof and resulting-main verification under the merge gate.

### Independent review and handoff

Before handoff:

- verify the complete diff;
- verify the exact head SHA;
- run applicable tests/checks;
- verify current Plane state;
- create or update the PR;
- provide exact evidence for independent review.

The implementing agent does not self-certify merge authority and does not silently merge.

Master Gate independently verifies the exact PR head, complete diff, durable authority, live Plane acceptance contract, scope, ownership, lifecycle, persistence, concurrency/idempotency, retries/failure/recovery, security/privacy/safety, dependency/API correctness, tests and exact-head CI.

Master Gate reviews JIT implementation choices for correctness and compliance. It must not reject a compliant internal engineering choice merely because governance did not pre-specify it.

A reviewer claiming an upstream governance contradiction must satisfy the same three-part contradiction test before blocking integration.

Any reviewed-head change invalidates prior certification.

### Founder-development merge

Follow `docs/development/foundation-integrity-merge-gate.md`. For eligible development work, after the independent Master Gate technical review, the other account submits one authenticated GitHub APPROVED review for the exact final head. That review supplies technical approval and standing merge authorization. Any head change requires fresh approval.

Before merge, verify the current required CI and live branch protection, then run the read-only native candidate check from trusted integrated `main`. Merge with the normal GitHub merge command bound to the reviewed head. Run the read-only native result check afterward. A merge response with an uncertain outcome requires reading the PR and `main` before taking any further action. Do not blindly retry. Mark Plane Done only after resulting-main proof succeeds.

Apply stronger approval only when a governing or external obligation requires it. Assess risk from the actual change; file paths or changes to CI, agent instructions, or governance do not by themselves require a stricter route.

### Case-specific transitions (not routine merge policy)

PR #224 remains under current-main requirements. Its current exact-head transition needs explicit owner authorization after fresh complete review and CI. Collection-only comment 6821263762 is not authorization. Do not self-approve or self-merge it. `.github/CODEOWNERS` read from the base cannot enforce review on PR #224.

The one-time PR #224 transition established the earlier single-code-owner configuration under separate authorization. The routine workflow uses both code owners after the reciprocal policy reaches main. Ruleset 24191860 must preserve one code-owner approval, stale-review dismissal, approval of the latest push by someone other than its pusher, resolved threads, required Foundation Integrity, regular merges, PR-only integration, and protections against bypass, force pushes, and deletion. Verify live rules and access before claiming enforcement.

For the separate historical WELL-125 / PR #244 closeout only, follow section 10.1 of the current routed Delivery Governance Standard and its cross-reference in `docs/development/foundation-integrity-merge-gate.md`. The amendment itself follows the ordinary integration procedure.

### Post-merge reconciliation

Merge alone does not complete delivery. Independently verify resulting-main SHA/tree, candidate integration/no drift and required resulting-main CI/proof before moving Plane to `Done` or opening dependent work. The PR-tested merge tree may supply that proof only when the pre-merge run, reviewed head, base, candidate, required checks and resulting merge commit are independently bound as described in `docs/development/foundation-integrity-merge-gate.md`. Any missing or mismatched evidence requires explicit fresh exact-SHA verification; never describe reused PR evidence as a main-SHA check run.
