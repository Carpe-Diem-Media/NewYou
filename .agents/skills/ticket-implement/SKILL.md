---
name: ticket-implement
description: Use when implementing a specific NewYou Plane ticket that is Ready for fresh implementation, or when explicitly resuming the same ticket after implementation has already begun.
---

# NewYou Ticket Implementation

## Purpose

Turn one authorised Plane ticket into a verified, review-ready PR.

This is an **implementation workflow**, not a second planning/governance cycle. `AGENTS.md` is the repository contract and takes precedence over this skill if they ever diverge.

For fresh work, start only from a dependency-cleared Plane ticket in `Ready`. Normal unresolved engineering detail is JIT work to decide and implement, not a reason to reopen `/grilling`, `to-spec`, or `to-tickets`.

## Entry modes

### Fresh implementation

A specific Plane ticket must be identified and live state must show `Ready`.

Do not choose unrelated work or infer authorisation from `Backlog`, `Planning`, `Blocked`, `In Progress`, `In Review`, `Changes Requested`, `Ready to Merge`, or `Merging`.

### Explicit continuation

When explicitly asked to continue the **same** ticket after implementation has begun, `In Progress` or `Changes Requested` may be valid. Confirm the existing branch/PR belongs to that ticket before changing code. Do not use an in-flight state to pull unrelated scope.

If the ticket cannot be identified or live Plane state cannot be verified, do not start fresh implementation.

## 1. Reverify execution authority

Before repository mutation:

1. Fetch the live Plane ticket, acceptance criteria, relations, blockers, and dependencies.
2. Confirm the ticket state is valid for the entry mode.
3. Confirm every required dependency is actually resolved.
4. Resolve current `main` and inspect whether newer code invalidates, supersedes, or already satisfies the ticket.
5. Confirm the acceptance criteria remain coherent and executable.
6. Check that no already-known upstream contradiction prevents the work.

For a fresh ticket, if the gate passes, move `Ready → In Progress` immediately before implementation begins.

If the gate fails, do not modify application code. Record the exact blocker/evidence in Plane and report it.

## 2. Perform focused reconnaissance

### Feature-level discovery

Before substantial-feature planning, inspect existing capabilities, Domain ownership, Resources, major interfaces, `mix.exs`, `mix.lock` and relevant Ash extensions. Identify reusable fit, important gaps and justified candidates for introduction. Use the proportional `/grilling`, `to-spec` and `to-tickets` routes in `AGENTS.md` only where needed.

### Ready-ticket discovery

When the live ticket explicitly cites applicable, reviewed scoped planning IDs, resolve those exact IDs through `docs/delivery/planning/INDEX.json`. Read only the selected records and necessary direct governing sources. Check exclusions, the current routers, live Plane and actual code. Map applicable IDs to assertions in the existing Behaviour and Proof Matrix. Use related IDs for navigation only. Report missing, stale or conflicting references and resolve the affected scope under current authority and the existing STOP rules. Missing references alone do not block Ready intake. Apply this guidance prospectively within the live ticket scope.

Do not restart feature planning for ordinary JIT implementation choices. Verify the approved outcome against current code: exact modules, functions, Ash actions and Resources, callers, consumers, tests, constraints, migrations, configuration and pinned dependency behaviour. Inspect framework return types and DSL compatibility against `mix.exs`, `mix.lock` and installed/version-matched sources before choosing a mechanism.

Inspect only what is needed to implement the ticket correctly:

- `AGENTS.md`, then the current documentation entrypoint and routers it names;
- routed Product/Decision, Architecture, Domain, Roadmap, and supporting authority relevant to this ticket;
- relevant semantic Feature/JIT/proof contracts;
- the actual implementation seam in code;
- relevant tests, migrations, configuration, and dependency versions;
- relevant generated framework skills.

Follow the live router's deep-reference field only for exact source or identifier tracing. Do not load the historical archive by default. Do not hardcode a prior documentation layout or router field in this skill.

When Ash-backed behaviour or durable state is involved, **REQUIRED SUB-SKILL:** use `ash-framework` and relevant generated references. Verify material package/API facts from current official primary sources.

For frontend components, styling, themes or browser interactions, load
[`newyou-frontend`](../newyou-frontend/SKILL.md) during scoped discovery.

Use Igniter first where it safely supports structural or package changes.

### Floorplan-assisted codebase discovery

For unfamiliar, substantial, cross-module or cross-Domain changes:

1. Confirm the repository, active worktree, branch and HEAD. Check whether the graph covers the relevant current source, including material uncommitted changes.
2. Query the relevant area with `overview`, `find`, `show` or `path` where the installed version supports them.
3. Identify the owning Domain, entry points, existing implementation, public interfaces, likely callers, downstream consumers, related tests and mapped business flows.
4. Consult the relevant canonical capability maps under `docs/development/knowledge/` for documented implementation semantics.
5. Verify material findings against source, tests, migrations and framework behaviour. Use targeted searches, Mix xref, Phoenix routes and Ash introspection where applicable. Missing graph edges do not establish the absence of dependencies or affected consumers.
6. Look for functionality to reuse, extend or compose before adding implementation.
7. Record material findings in the existing implementation plan and Behaviour and Proof Matrix.

Skip graph exploration for trivial, already-understood changes. If Floorplan is unavailable or stale, refresh it only when worthwhile and possible. Continue with direct source inspection otherwise.

Use the following examples selectively, where the scripts and targets exist. Follow the DevCore readiness procedure in `AGENTS.md` before running commands that need the project environment.

```sh
node floorplan/query.mjs overview
node floorplan/query.mjs find "payment"
node floorplan/query.mjs show lib/new_you/commerce.ex

mise exec -- devcore-project run dev -- mix xref callers NewYou.Commerce
mise exec -- devcore-project run dev -- mix xref graph --sink lib/new_you/commerce.ex
mise exec -- devcore-project run dev -- mix xref graph --source lib/new_you/commerce.ex
mise exec -- devcore-project run dev -- mix xref trace lib/new_you/commerce.ex
mise exec -- devcore-project run dev -- mix phx.routes
```

## 3. Establish the implementation contract

Before coding, state a concise working plan containing:

- the acceptance criteria being implemented;
- locked ownership/invariants/lifecycle requirements;
- the existing code seam;
- material JIT decisions that must be made;
- the test strategy, including failure/concurrency/idempotency cases where applicable;
- the likely files/resources/migrations to touch;
- documentation impact under `docs/development/implementation-handoff-standard.md`: canonical capability map update, proof update/addendum, or justified semantic-map exemption.

For material behaviour, derive the TDD skill's proportionate Behaviour and Proof Matrix inside this existing implementation plan, from acceptance criteria and invariants. Include valid fixture prerequisites, permitted and forbidden outcomes, observable and durable consequences, applicable proof obligations and focused test evidence. Respect `LOW` / `STANDARD` / `HIGH`; justify non-applicable HIGH proof-menu items under Engineering Standards.

Create or maintain the required canonical capability JSON in the same implementation PR. Do not author a duplicate Markdown handoff. Record the implementation SHA, link real source symbols and tests, and distinguish observed evidence from future obligations. Material follow-up changes maintain the existing map. Apply prospectively after WELL-96 integration; do not retroactively block completed work or already-active WELL-7. These maps are descriptive, never governing or live execution authority.

Do not wait for human approval of ordinary compliant implementation choices. Continue unless an unresolved choice meets the escalation threshold in `AGENTS.md`.

### Runtime evidence in the proof matrix

For material runtime changes, record how existing instrumentation diagnoses unexpected failures, correlates execution across requests, actions and jobs, and exposes important latency, retry growth or unresolved obligations. Check what the diagnostics could disclose. Extend instrumentation only for a demonstrated gap, using the [observability runbook](../../../docs/development/observability-runbook.md).

Use the applicable description in the same proof matrix: `NOT_APPLICABLE`, `EXISTING_COVERAGE`, `EXTENDED_COVERAGE`, `INVESTIGATION_REQUIRED`, or `UNAVAILABLE`. Use runtime debugging for material unexplained anomalies and record alternative proof and limits when diagnostics are unavailable. These descriptions do not change Plane state or verification gates.

### Change-impact assessment

For material changes, identify affected public interfaces, direct and indirect consumers, the owning Domain, persistence boundaries and relevant existing tests. Use Floorplan and canonical capability maps for discovery. Verify the boundaries through current source, native dependency analysis and framework introspection where applicable.

Consider Ash actions, policies, relationships, lifecycle behaviour, generated interfaces, workers, migrations and cross-Domain consequences even where graph coverage is incomplete. Keep the assessment proportional to consequence and record it in the existing implementation plan.

## 4. Classify discoveries correctly

Apply the `AGENTS.md` decision model exactly:

- `LOCKED` → follow authority.
- `JIT IMPLEMENTATION CHOICE` → choose the simplest compliant option, prove it, continue.
- `UPSTREAM GOVERNANCE CONTRADICTION` → STOP only when the three-part contradiction test is satisfied.

### JIT is the default for implementation representation

Do **not** block merely because governance does not name the exact Resource, table, field, action, index, constraint, transaction composition, retention mechanism, helper module, migration shape, or framework mechanism.

When multiple compliant JIT options exist, choose using this order:

1. preserve the authoritative Domain owner and existing interfaces;
2. preserve locked business/lifecycle/security semantics;
3. prefer existing project/Ash patterns;
4. prefer database-enforced invariants over process-local authority;
5. minimise new dependencies, authorities, and moving parts;
6. prefer the design with the clearest failure/recovery and concurrency behaviour;
7. prefer the design that is easiest to prove with focused tests.

Do not ask the human to choose among ordinary compliant alternatives.

Record material implementation choices and reasons in the existing plan or ticket/PR evidence as `REUSE`, `EXTEND`, `COMPOSE`, `INTRODUCE` or `REPLACE`. Reuse first, but fitness, single authoritative Domain ownership, compatibility and approved authority determine the choice. Justified new Resources, modules, dependencies and mechanisms remain allowed. Introduction requires an identified gap; replacement also addresses migration and compatibility consequences. Evaluate potential Ash extensions, not just installed packages, under `AGENTS.md` dependency authority.

Prefer cohesive implementations behind intentional owning Ash interfaces. Split modules when responsibilities or reasons to change differ. Avoid forwarding wrappers that add no contract or behaviour, and do not split cohesive code to meet arbitrary line limits.

### Distinguish execution blockers from governance contradictions

A newly discovered concrete prerequisite may be an **execution blocker** without being a governance contradiction: for example, a required upstream interface is absent despite its dependency being marked complete.

For an execution blocker, record the missing prerequisite, evidence, affected acceptance criteria, and required owner/action in Plane. Do not invent a governance problem to explain it.

For an upstream governance contradiction, record all three required proofs:

1. exact governing statements that conflict or are insufficient;
2. why no reasonable compliant JIT implementation can satisfy them;
3. the material durable semantic that would otherwise be invented or changed.

Without all three, continue as JIT.

## 5. Model meaningful lifecycle behaviour

When the ticket creates or changes a meaningful lifecycle, explicitly establish in code/tests as applicable:

- states and terminal states;
- transitions;
- guards and invariants;
- side effects;
- authorization;
- concurrency/arbitration;
- idempotency and immutable request binding;
- retries and replay behaviour;
- failure rollback;
- restart/recovery/reconciliation.

Durable lifecycle truth belongs to the owning Domain and durable store, never process-local memory, cache, provider state, PubSub, or UI projection.

Do not create a separate governance document merely to record these implementation mechanics.

## 6. Implement test-first

Follow `AGENTS.md` "Verification stages and failure diagnosis" throughout implementation. Use focused checks while developing. Diagnose a failed broad command before another broad run; record command/SHA, classify the cause, reproduce narrowly, correct and prove the correction before returning to the stable-candidate gate. Do not repeat expensive gates on unchanged inputs without a recorded diagnostic reason.

**REQUIRED SUB-SKILL:** load `.agents/skills/tdd/SKILL.md` and its `tests.md` and `mocking.md` references for material Elixir/Ash behaviour implementation and regression fixes. Use its RED → GREEN → REFACTOR loop and proof-quality techniques; do not copy or create a competing TDD workflow.

Ensure negative tests isolate the intended guard with every unrelated prerequisite valid. Prove material state, side-effect, authorization and lifecycle consequences, with risk-proportional concurrency, idempotency, retry, failure and recovery proof. For selected high-consequence guards, follow TDD's isolated test sensitivity verification, restore correct code and rerun focused proof before committing.

For proven non-executable documentation, use applicable instruction/document checks; do not force database-backed ExUnit or the Elixir TDD technique.

Map focused tests and their assertions to the live acceptance criteria. The handoff helper validates repository test commands and observed execution, not their semantic relevance to the ticket. Preserve that mapping for independent Master Gate; an unrelated passing test cannot satisfy focused proof.

For defects/regressions, reproduce the failure first where technically possible.

Use owning Ash interfaces for business writes. Do not create parallel ordinary Repo/raw SQL/`Ecto.Multi` business-write paths.

Do not add infrastructure or dependencies merely because they are convenient. Apply the authority and Ash-first rules in `AGENTS.md`.

### Public interface documentation and typespecs

For every new or materially changed public Domain or application interface:

- Use `@moduledoc` to explain a public module's responsibility, authoritative ownership, and primary integration boundary.
- Use `@doc` to describe externally meaningful functions, including authorization assumptions, side effects, failure results, and idempotency/retry semantics where relevant.
- Use `@spec` to describe public function inputs and success/error results. Prefer meaningful types over broad `term()` annotations where practical.
- Use `@type` or `@typep` when shared domain data, lifecycle states, or return contracts benefit from named types.
- Use `@impl true` for behaviour callbacks where applicable.

Internal implementation modules may use `@moduledoc false` and `@doc false`. Do not require documentation or typespecs for every private helper, trivial function, or Ash DSL declaration.
Cross-Domain interfaces must make the owning Domain and authorization boundary understandable without introducing competing business authority.
These annotations complement the existing source-linked capability maps; they do not replace them or require duplicate documentation.
Apply prospectively to code created or materially changed within the ticket. Do not perform unrelated documentation cleanups.


## 7. Control scope and discovered work

Implement the ticket acceptance contract only.

If you discover adjacent work that is material but not required to complete this ticket:

- record it in Plane;
- link dependencies where appropriate;
- do not silently absorb it into the current PR.

Do not mutate Product/Architecture/Domain/Roadmap or semantic contracts merely to memorialise JIT learning. Governance remains read-only unless a deliberate semantic change or proven upstream contradiction requires amendment.

## 8. Automatic knowledge capture before review

Update the canonical capability map when material capability semantics change, or record a justified exemption. Describe changed functionality, major code locations, reuse decisions, tests and limitations in the PR handoff. Make source stable and commit it before final verification. No local PR-history generation is required, and do not push a generated-history-only commit. CI generates informational mechanical snapshots without branch or PR mutation. Existing historical records remain available.

For the local route, preserve local verification → optional OCR → required exact-head hosted CI → required independent Master Gate. Prepare a clean committed candidate before the verification helper's applicable local stage. After that stage passes, OCR may be selected as optional advisory evidence; absence of OCR does not invalidate local or CI proof. For an eligible ordinary hosted-first candidate, follow the separate hosted-finish scope and evidence procedure below instead of repeating full local verification. Follow the authenticated Draft PR workflow. Require exact-head CI against the current base and current Plane evidence before independent review. Investigate findings and preserve unresolved risks for Master Gate.

## 9. Verify before handoff

**REQUIRED SUB-SKILL:** use `code-change-verification` before claiming the ticket is ready for review.

TDD owns focused test-first development. `ticket-implement` coordinates implementation, consumer discovery and stable-candidate preparation; it does not independently execute final broad gates. `code-change-verification` owns applicable final verification and handoff. The independent Master Gate separately inspects actual code, authority, tests, the exact PR diff and CI evidence.

For the local route, preserve local verification → optional OCR → required exact-head hosted CI → required independent Master Gate. The verification skill selects the authorised executor, including the existing WELL-125 helper where installed and applicable. Do not run broad checks here and then invoke that workflow to repeat them. Reuse proof only under its input-validity rules; focused development runs do not automatically satisfy final committed-candidate obligations. For the eligible hosted-first route, commit the signed current candidate, publish Draft, use actual hosted CI and the independently recorded exact-head Plane scope review as specified in the verification skill. Report HOSTED_VERIFIED separately, never LOCAL_VERIFIED for absent local execution. Unknown, held, local/manual, committed-state, runner/workstation or missing coverage remains on the existing verification route. No known failure is waived.

### Derived codebase intelligence maintenance

When a ticket materially changes module responsibilities, public interfaces, Domain interactions, routes, Resources or implemented business flows:

- Review the final Git diff for affected graph descriptions, relationships and flow annotations.
- Refresh the affected Floorplan index with the installed refresh mechanism where available and useful.
- Reuse source-verified canonical capability knowledge for business semantics.
- Verify that generated graph artifacts stay local to the active worktree and contain no secrets or sensitive payloads.

Maintain required canonical capability maps under the existing implementation handoff standard. Floorplan maintenance is best-effort developer tooling. Continue through required verification if Floorplan is absent or incomplete. Keep graph work within ticket scope and avoid rerunning unrelated verification for it.

### Stable-candidate verification

At minimum:

- run focused tests while iterating;
- delegate repository-required final engineering checks to the verification skill;
- inspect generated migrations/constraints and persistence semantics;
- run architecture/code-generation checks when applicable;
- run `git diff --check` or the repository equivalent;
- inspect the complete final diff;
- verify required handoff source links and material claims, including a cold-start walkthrough for a new substantial slice, against the exact head;
- resolve the exact base and head SHAs;
- verify no secrets/sensitive payloads leaked into code, logs, fixtures, jobs, or evidence;
- **after applicable local checks pass**, optionally preview and run local OCR using `.agents/skills/code-change-verification/scripts/handoff.py`. Report `NOT_RUN` if skipped and disclose partial or failed results accurately. Investigate credible findings and preserve material findings for independent adjudication. Required exact-head CI and independent Master Gate remain mandatory.

Before stable-candidate verification, identify affected existing contract tests, action allowlists, proof catalogs, security scans, consumer interfaces and capability knowledge maps. For browser/subprocess tests, verify prerequisites exist in hosted CI rather than depending on developer-local generated files. Keep this preflight focused; it is not another full-suite invocation.

For DB-dependent commands, use the DevCore workflow in `AGENTS.md` when configured.

Do not claim a check passed unless you observed it pass. Separate unrelated pre-existing failures from PR-caused failures with evidence; do not hide either.

Check new or materially changed public Domain/application interfaces for appropriate @moduledoc, @doc and @spec coverage. Correct meaningful omissions before handoff, or record a narrowly justified exemption. Do not block compliant Ash DSL or private implementation code merely for missing annotations.

## 10. Open the PR and hand off exact evidence

Before creating or updating a routine PR, run `gh api user --jq .login` and `python3 -m tools.newyou_attest pr-preflight`, adding `--pr NUMBER` for an existing PR. Without explicit transport and ref-transition arguments this is an API identity check for metadata-only operations, not push authority. For every routine source push, first use the same preflight with `--transport`, `--ref`, `--before`, and `--after`; execute only the same explicitly approved per-command Git transport; then verify actual latest GitHub repository Activity with `pr-push-proof --preflight-json` and the captured typed preflight (including expected actor ID and `checked_at`) before claiming publication, opening/readying the PR or requesting independent review. Follow the exact transport and Activity procedure in the Foundation Integrity merge gate. Use authenticated `JC-Agents` or `JCSchoeman96`. Use the PR author's account for routine implementation updates; synchronization events from the other account do not fail CI. The other account independently reviews the exact final head and must not have made the latest reviewable push. Git commit name, email, signature, and an API login alone do not prove who actually pushed. Mismatched, ambiguous or unverifiable authentication, transport or post-push actor evidence holds the work. Each account authenticates separately. Do not change protection or manufacture pushes to clear an identity mismatch.

Keep the PR Draft while its applicable local or explicitly eligible hosted verification, required exact-head hosted CI, or real hold is incomplete or blocked; OCR is optional. Ordinary PR discovery uses the actual worktree and HEAD, not T3Code attached metadata. Any source correction invalidates affected local, CI, OCR and review evidence and requires refreshed affected proof; OCR remains optional.

Only when the full sequence is review-ready:

1. update the existing Draft PR with the complete evidence, then mark it ready for independent review;
2. confirm the PR contains only authorised ticket scope;
3. include an `OCR Review Findings` section containing the scanned implementation SHA/range separately from final PR head, model, soft budget/usage, manifest/session, all findings and reviewed dispositions, exclusions and risks, or `NOT_RUN` if skipped. Report the actual evidence route and local commands/outcomes or NOT_RUN, exact required CI, Plane ticket, PR, base/head and "awaiting independent Master Gate". Do not auto-fix OCR findings;
4. move Plane `In Progress → In Review` (or return `Changes Requested → In Review` after corrections);
5. record material JIT choices and discovered work in Plane/PR evidence where useful;
6. hand off for independent Master Gate review, including adjudication of any material OCR findings, the documentation-impact determination and handoff audit. Missing or materially inaccurate required documentation means `CHANGES REQUIRED` for this PR. Do not create a routine after-merge documentation ticket or unrelated blocker.
7. Follow the ordinary merge-gate procedure. For eligible development work, after the independent Master Gate technical review, the other account submits one authenticated GitHub APPROVED review for the exact final head. That review supplies technical approval and standing merge authorization. Any head change requires fresh approval. Keep any stronger approval that an applicable governing or external obligation requires.

Report:

- Plane ticket and final state;
- branch and PR;
- base SHA and exact head SHA;
- concise diff/scope summary;
- material JIT decisions and why they are compliant;
- migrations/constraints/lifecycle implications where relevant;
- tests/checks actually run and observed results;
- OCR command, scanned implementation SHA, findings/coverage and Master Gate handoff (or `NOT_RUN`);
- discovered/deferred Plane work;
- remaining review risks or known non-PR failures.

Do not self-certify merge authority. For eligible work, use the read-only native-candidate check, normal exact-head merge, and read-only native-result check documented in the merge-gate procedure. Verify current branch protection and CI before merging. If the merge response is uncertain, inspect the PR and `main` before any further action. Move Plane to Done and take the next dependency-cleared Ready ticket only after resulting-main verification succeeds. Stronger governing approvals remain mandatory where required.

PR #224 remains under current-main requirements. It needs explicit owner authorization for the exact merge transition after fresh complete review and CI. Collection-only comment 6821263762 is not authorization. Do not self-approve or self-merge it. CODEOWNERS read from the base cannot enforce review on this PR.

Any head change after review begins invalidates prior exact-head certification.

## Stop outputs

### Execution blocker

Report:

- ticket/state and current `main` SHA;
- exact missing prerequisite or contradiction in live execution state;
- concrete code/Plane evidence;
- acceptance criteria that cannot currently be completed;
- required next owner/action.

Do not call it governance unless the governance contradiction test also passes.

### Upstream governance contradiction

Report:

- exact conflicting/insufficient governing statements;
- why every reasonable compliant JIT implementation fails;
- the durable semantic that would otherwise be invented or changed;
- smallest upstream authority that must be reconciled;
- affected ticket scope and Plane evidence.

## Non-negotiable anti-patterns

Do not:

- treat unspecified implementation detail as missing governance;
- ask the human to choose ordinary engineering representation;
- reopen `/grilling`, `to-spec`, or `to-tickets` by default;
- create governance successors to document implementation learning;
- broaden ticket scope because adjacent work looks convenient;
- use derived/process-local state as business authority;
- bypass owning Domain/Ash interfaces for business writes;
- wait for the nightly Foundation Full for ordinary implementation; PR delivery uses Foundation Smoke and applicable Application CI/Hex lanes;
- open a review-ready PR with known required verification left unrun or silently failing.
