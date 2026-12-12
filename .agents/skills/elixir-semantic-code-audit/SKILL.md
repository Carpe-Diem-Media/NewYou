---
name: elixir-semantic-code-audit
description: Use for explicitly requested Elixir, Ash or Phoenix code-quality, duplication, semantic-drift and architecture audits using ExDNA and Credo. Correlate static findings with real lifecycle, authority, concurrency, security and regression evidence; produce prioritized, actionable findings without automatically changing code, suppressing checks or opening implementation scope.
---

# Elixir Semantic Code Audit

## Mission and authority

Find material defects and safe engineering improvements, not merely reduce clone counts or Credo warnings. Static analysis identifies candidates; source, owning contracts and discriminating proof establish meaning. Similar code is not necessarily the same responsibility. Different code is not necessarily a defect.

This is an advisory discovery skill, not a second implementation, runtime-test, verification or merge workflow. Do not invoke it automatically for every PR. Do not substitute it for required checks or independent review. Follow scoped repository instructions and current authority; if they conflict with this skill, stop the affected work and report the contradiction. Use the repository's installed/pinned Ash, Phoenix, ExDNA and Credo versions; never upgrade them as part of an audit.

Default: read-only tracked source, configuration, governance, tickets, branches and PRs. Allowed writes are bounded local analysis artifacts in a private scratch directory outside the worktree. Compilation may write ordinary build caches. Do not install dependencies, start services, access production, provision or clean shared TEST, run migrations, edit code/configuration, alter CI, create commits, suppress findings, or change ticket state. A recommendation is not authorization. Use the existing tracker workflow only when authorized; search for duplicates first. A confirmed unrelated issue does not authorize diversion from the current task.

## Inputs and bounded profiles

Record scope, requested profile, exact ref/SHA and whether runtime diagnosis or tracker writes were explicitly authorized. Default to STANDARD when unspecified. A focused path restricts scan discovery, not the necessary callers/authority inspection. It does not establish absence of cross-scope clones.

| Profile | Discovery | Semantic-review budget | Wall-clock budget |
|---|---|---|---|
| QUICK | Conservative ExDNA; relevant default Credo evidence | 5 distinct families | 15 min |
| STANDARD | Conservative + literal-abstract + near-miss application scans; relevant default Credo; optional configured parity scan | 12 distinct families | 45 min |
| DEEP | STANDARD plus separately scoped test audit and targeted cross-domain analysis | 20 distinct families | 90 min |

These are default ceilings, not quotas or performance promises. Use a lower explicit user budget. At most two bounded evidence attempts per unresolved finding, including any authorized diagnostic runs. Do not broaden scope or extend the budget without authority. Stop early once sufficient evidence exists. Never claim exhaustive review when only a shortlist was inspected.

## 1. Establish the exact baseline

Use the existing `repository-reconnaissance` skill where present. Read only applicable scoped `AGENTS.md`, authority routers, domain ownership, feature/JIT contracts, engineering rules, current ticket and relevant proof contracts. Record:

- Repository/root, branch/ref, exact Git SHA, comparison base if needed, and `git status --porcelain` (including untracked files).
- Resolved Elixir/OTP runtime, installed/locked ExDNA, Credo, Ash and Phoenix versions where applicable; inspect `mix.exs`, `mix.lock`, `.ex_dna.exs`, `.credo.exs`, scoped configs and actual check aliases.
- Scan paths, exclusions, generated code treatment, macro settings, normalization, thresholds and active Credo profile. Identify unknown/unsupported options before execution.
- Relevant accepted decisions, current capability maps, known issues and previous audit artifacts; distinguish current source from historical notes.

Minimal commands: `git rev-parse HEAD`, `git status --porcelain`, `git diff` only as relevant, `rg`, `git show`, the repository's pinned runtime command (NewYou: `mise current`, `mise exec -- elixir --version`). Read existing dependency source or version-matched primary documentation only where needed. Do not print environment secrets or dump database records. Dirty or drifting inputs must not be represented as a clean exact-SHA audit; use a clean authorized baseline or stop/report exact dirty inputs without resetting anyone's work.

Verify installed tasks using `mix help ex_dna`, `mix help ex_dna.explain` and `mix help credo` if flags are uncertain. Do not silently fall back to another scanner or fetch/upgrade dependencies. If missing tools prevent a required pass, report PARTIAL or BLOCKED.

## 2. Run the minimum useful static discovery passes

Use the pinned toolchain and authorized non-production environment. Static analysis should not require a database or application server. If a task tries to start services or needs unavailable dependencies, stop that pass; do not repair infrastructure. Reuse existing valid artifacts when SHA, scope, effective configuration, tool versions and environment match.

### Reference profile: ExDNA 1.5.4 / Credo 1.7.19

NewYou's current reference configuration uses `lib/`, mass 40, two occurrences, literal preservation, normalized pipes, similarity 1.0, no macro/path suppressions. Its opt-in `exdna-audit` Credo configuration explicitly registers `ExDNA.Credo` with equivalent parameters; it does not read `.ex_dna.exs`. The default Credo profile excludes the old duplication check. Verify live configuration rather than assuming this persists or exists in other projects.

The commands below are examples for this installed interface. Prefix with the repository's pinned runtime runner (e.g. `mise exec --`); select its authorized Mix environment. Replace each example path with the exact requested scope. Never omit paths when doing so would make ExDNA fall back to its broader configured/default discovery. Record the actual files and roots discovered for every pass.

Credo's configured `files.included` roots can be broader than a focused request. For scoped Credo discovery, use the pinned CLI's positional file arguments after an explicit project-root argument (`.`), for example `mix credo suggest . 'lib/new_you/content/**/*.ex' --strict --format=json`; pass every authorized path/glob explicitly. The leading `.` fixes Credo's working directory, while the following positional arguments constrain included files. Confirm the effective inclusion behavior against the installed Credo version when uncertain. Do not use an unscoped Credo command for a focused audit. A full configured Credo scan is permitted only when its effective included and excluded roots fit the authorized audit scope. If they do not, constrain the scan or report the pass as NOT_RUN. Capture each command, stdout, stderr and original exit status separately in private scratch artifacts. Do not chain a scan that may report findings with `&&` or mask failure using `|| true`. Use a bounded command timeout supported by the environment. Do not expose raw secret-bearing diagnostics.

```sh
# P1 — Conservative structural duplication (default baseline)
mix ex_dna lib/ --min-mass 40 --min-occurrences 2 --min-similarity 1.0 --literal-mode keep --normalize-pipes --format json

# P2 — Literal-abstract structural matching (STANDARD / DEEP)
mix ex_dna lib/ --min-mass 40 --min-occurrences 2 --min-similarity 1.0 --literal-mode abstract --normalize-pipes --format json

# P3 — Near-miss structural matching (STANDARD / DEEP)
mix ex_dna lib/ --min-mass 40 --min-occurrences 2 --min-similarity 0.85 --min-fuzzy-mass 80 --literal-mode abstract --normalize-pipes --format json

# P4 — Test duplication, separate from application findings (DEEP and explicitly authorized test scope only)
mix ex_dna test/ --min-mass 40 --min-occurrences 2 --min-similarity 1.0 --literal-mode abstract --normalize-pipes --format json

# C1 — Existing default Credo quality profile, constrained to the authorized paths
mix credo suggest . 'lib/new_you/content/**/*.ex' --strict --format=json

# C2 — Optional parity verification only when configured plugin paths and settings match the authorized ExDNA comparison
mix credo --config-name exdna-audit --strict --format=json
```

P4 is available only under the DEEP profile and only when the user-authorized scope explicitly includes the named test paths. DEEP alone does not authorize test discovery. Never infer permission to scan tests from an application-only scope; skip P4 and record NOT_RUN with the reason when test paths are outside scope.

Replace `test/` in P4 with the exact authorized test path or paths. If only a subset of tests is authorized, do not use the broader `test/` root. For every pass, report the authorized scope, actual discovered roots/files and exclusions; list skipped passes, including C2 parity, as NOT_RUN with the reason.

C1's example is focused to the named path; substitute only paths included in the authorization. The unfiltered configured Credo command is allowed only when all effective configured roots are within the authorized audit scope. Credo 1.7.19 treats the first positional path as its working directory and subsequent positional paths as file inclusions for `suggest`, so retain `.` first and quote globs to keep shell expansion from changing the requested set.

Run C2 only when the effective `ExDNA.Credo` plugin paths and every detection setting match the authorized ExDNA comparison. The plugin's configured paths are independent of `.ex_dna.exs` and may not honor the focused ExDNA arguments. Skip C2 for focused audits whenever those effective paths/settings differ or cannot be established; report the parity pass as NOT_RUN and state why. Do not broaden either scanner to force parity.

P1–P4: use JSON stdout, not `--output` for JSON. Optional HTML/SARIF output uses supported `--output`; do not run another whole-repository pass merely to generate a second format. ExDNA 1.5.4 normally returns 1 when clones exist; validate report contents and completion rather than treating this as a tooling crash or a CI failure. Credo may return nonzero for reported issues; interpret its actual output and version-specific exit semantics. Invalid/truncated JSON, parse errors, crashes, timeouts, or unsupported flags are incomplete evidence even if the exit status resembles a normal finding result. Preserve parse warnings, unreadable paths and coverage limitations.

P2/P3 are progressively broader hypotheses, not three independent populations. Preserve tool-reported clone types and similarity measures without inventing their meaning. Mass measures AST size, not runtime cost or severity. Credo issue counts are not defect counts. An ExDNA group can appear as multiple Credo occurrences; compare covered locations and effective configuration rather than expecting raw counts to equal. C2 is useful only when validating integration/parity or when requested and the effective configured ExDNA.Credo paths/settings match the requested comparison. Do not run it on every review if P1 and prior parity evidence suffice. Do not combine the old Credo duplication check and ExDNA as independent evidence.

Do not change thresholds, exclusions, macro settings or issue priorities to improve the reported score. If noise warrants a proposed configuration change, report the tradeoff and request separate authority; keep baseline evidence comparable. Never suppress all Ash DSL or Phoenix boilerplate before inspection.

### Focused explanation

Use `mix ex_dna.explain CLONE_ID` with the identical paths and all detection settings used to produce that ID, only for a selected family where the explanation materially helps. For example:

```sh
mix ex_dna.explain 3 lib/ --min-mass 40 --min-occurrences 2 --min-similarity 0.85 --min-fuzzy-mass 80 --literal-mode abstract --normalize-pipes
```

Replace 3 with the actual ID from that exact pass. IDs are run-local. Explain output and suggested extraction are hypotheses, never authority. For Credo, inspect the check's documented intent and exact location only when materially helpful. Do not execute every explanation or reread the whole repository.

## 3. Normalize and prioritize the investigation queue

Record per-pass files scanned, reported groups/issues, types, mass/similarity where present, and raw artifact path. Keep application, test and Credo metrics distinct. Group overlapping clone ranges and related Credo issues by domain responsibility, call path and invariant; retain contributing pass IDs, module/function/arity, all relevant occurrences and line ranges. Do not add overlapping line counts or claim unique duplicated LOC unless measured by interval union. Use a stable human-readable family key based on owning domain + responsibility + symbols, not the scanner ID.

Order families by potential consequence first: authentication/authorization, privacy, safety, financial integrity, state transitions, irreversible actions, cross-tenant access, concurrency, transaction ownership, then operational reliability, significant maintenance friction and style. Prefer cross-domain similarities and suspicious omissions/differences over largest mass alone. Include uninvestigated families in a deferred inventory with reason and priority signal. Do not manufacture a candidate because a profile has capacity remaining.

## 4. Semantic audit: inspect before recommending

For each shortlisted family, open full functions/clauses or relevant DSL blocks, callers, action/interface definitions, relevant policies/constraints, owning contracts, tests and failure paths. Trace the actual call graph through Ash actions/changes/hooks and Phoenix boundaries as needed. Check version-sensitive API/DSL semantics against installed dependencies or current version-matched documentation, not guessed framework behavior.

Produce a compact comparison matrix with rows for each relevant dimension and columns for each occurrence. For each difference label it `INTENTIONAL`, `EQUIVALENT`, `UNEXPLAINED`, or `DEFECT`; cite exact source/authority. Preserve meaningful differences.

| Dimension | Questions to resolve |
|---|---|
| Responsibility / authority | Same domain owner, action purpose, actor and trust boundary? Same business rule or merely similar structure? |
| Inputs / results | Types, normalization, nullable values, return and error shapes, eligibility, policy checks, field visibility? |
| Lifecycle | States, transitions, transition guards, side effects, terminal states, expiry, supersession, replay, recovery/compensation? |
| Security / privacy | Current authority, credential/security generation, tenant/actor scope, signing/key purpose, non-enumeration, redaction, sensitive data and fail-closed behavior? |
| Persistence / concurrency | Transaction ownership, lock order, atomicity, constraints, optimistic versions, race outcomes, commit versus cancellation, retries/idempotency and external I/O fencing? |
| Performance / operations | Query shape, indexes, N+1, allocation/batching, process ownership, pool limits, backpressure, timeouts, hot/warm/cold authority, cache/TTL/invalidation, PubSub/async work and failure recovery? |
| Tests / proof | Does each path exercise the real boundary with valid preconditions? Is the expected rejection distinguished from unrelated errors? Negative, race, replay, cleanup, failure and positive control evidence? |

State N/A with a specific reason only for material dimensions. Never infer a speedup, 100k-user capacity or exploitability from static complexity. Respect the repository's actual architecture; do not add speculative Redis, caches, GenServers, SQL, extra Repo, schema or infrastructure just to consolidate code. Where current state governs security, do not cache validity without separately approved consistency authority.

### Challenge each candidate

- What would make these fragments legitimately different? Would consolidation introduce a shared wrong assumption or couple separate state machines, permissions, transaction boundaries or resource pools?
- Are matching operations implemented through different but appropriate framework constructs? Prefer an existing owning Ash action/interface or existing reusable component when it fits; do not create pass-through abstractions or framework reimplementations.
- Could a missing guard, version, scope, cancellation, audit obligation, filter or error branch indicate semantic drift? Do not assume the longer implementation is authoritative.
- Could deliberate declarative repetition make an Ash Resource easier to inspect or preserve privacy/purpose boundaries? Keep it if the evidence favors clarity and isolation.
- Does the proposed change solve a concrete maintenance, security, correctness or operational problem? Describe the smallest safe extraction boundary or targeted correction; avoid speculative generalization and automatic anti-unification rewrites.

## 5. Evidence and classification

Assign each family one primary disposition; attach secondary observations only if independently useful. Split distinct defects into independently actionable findings, not a mixed mega-refactor.

| Disposition | Meaning / required action |
|---|---|
| CONFIRMED_DEFECT | Demonstrated contract violation or logically decisive source path with authority and reachable preconditions; distinguish source-confirmed from runtime-reproduced. Recommend focused fix. |
| SUSPECTED_DEFECT | Plausible risk with missing reachability, authority, lifecycle or runtime evidence. Recommend narrow diagnosis; do not claim exploitability. |
| SAFE_EXTRACTION_CANDIDATE | Equivalent mechanics with independently proven/preservable contracts, owner boundaries and clear payoff. Propose regression-first extraction, not implementation. |
| PROOF_GAP | Existing behavior may be correct but required negative, lifecycle, concurrency or side-effect evidence is absent or ambiguous. Propose discriminating proof. |
| MAINTAINABILITY_CANDIDATE | Concrete complexity or maintenance cost without established bug; prioritize proportionally. |
| INTENTIONAL_DUPLICATION | Separate policy/purpose/owner or clearer DSL/contract warrants keeping both. Explain why; no ticket by default. |
| TOOL_NOISE | Generated/structural/overlapping report or irrelevant check with evidence explaining why no action is useful. Do not automatically suppress. |
| NEEDS_AUTHORITY | Conflicting or absent owning rule prevents semantic decision. Identify precise question and stop affected recommendation. |

Evidence labels: `STATIC_SIGNAL`, `SOURCE_INSPECTED`, `SOURCE_CONFIRMED`, `EXISTING_TEST_INSPECTED`, `RUNTIME_REPRODUCED`, `RUNTIME_VERIFIED`, `REPORTED_NOT_INDEPENDENTLY_VERIFIED`. Record exactly which apply; distinguish inspected test source from executed test result. An inferred risk cannot be promoted by multiplying tool signals. Confidence HIGH/MEDIUM/LOW describes evidence strength, independent of impact or priority; explain remaining uncertainty. No arbitrary numerical precision.

Priority rubric (map to repository risk classes, not a replacement for them):

- P0: confirmed urgent, exposed severe security/safety/integrity impact; follow existing incident/escalation procedure. Do not claim production exposure without proof.
- P1: material confirmed defect or urgent investigation of a credible high-consequence risk (explicitly label suspected vs confirmed).
- P2: valuable correctness, reliability, proof or bounded refactoring work with meaningful impact.
- P3: lower-risk maintainability/style opportunity worth considering when nearby.
- P4: keep, defer, tool noise or no action; explain rationale.

Record impact, reachability/environment, evidence confidence, blast radius and cost separately. A DEV/TEST-confirmed security defect can warrant P1 without being a live production vulnerability. Scanner rank, mass, similarity and Credo priority never determine delivery priority alone.

## 6. Narrow diagnostic proof (only when authorized)

Static audit does not authorize runtime testing or corrective edits. If behavior remains uncertain, propose the smallest discriminating test and STOP the affected finding at its evidence limit. If runtime diagnosis was explicitly authorized, delegate to the repository's runtime-test/TDD workflow, use approved synthetic fixtures and isolated disposable TEST, and stay within this skill's budget. Do not modify tracked source during a read-only audit. Any temporary probe requiring edits must have separate authorization and isolated ownership; report exact inputs and cleanup. No shared database cleanup, production probes, secrets in output, new infrastructure or broad test/CI gates.

For a proposed regression test, include valid initial state/positive control, actual governing transition, expected exact result/error/terminal state, negative control (fails before fix), durable effects and prohibited effects. Distinguish generic failure from the intended guard, and committed state from in-flight I/O. For extraction, require tests on old behavior first, then compare new behavior under the same conditions; no lifecycle unification merely because ASTs match. Evidence of a race must distinguish cancellation before commit from commit winning cancellation.

## 7. Deliver structured report and bounded recommendations

Use `references/report-template.md`. Return a decision-ready ranked shortlist and deferred inventory, not a dump of scanner output. Include all executed commands/statuses and missing evidence, exact SHA/config, raw artifact locations and limitations. Each recommended action has a stable finding ID, concrete source/authority references, smallest scope, risks, testable acceptance criteria, exclusions, dependencies and STOP condition. Include a relevant performance/scaling note; list N/A instead of manufacturing Redis/cache changes. Do not write implementation code as part of the audit.

If authorized to create work records, search existing tracker by family, invariant, symbols and related work; reuse/update only with authority, avoid duplicate tickets. New proposals stay Backlog/Planning unless the owner and repository's explicit readiness process authorize implementation. Never automatically mark Ready or Done. If tracker access is unavailable, return draft ticket descriptions instead. Do not turn intentional duplication/tool noise into tickets. An active task's newly discovered unrelated issue is recorded and deferred unless it blocks the authorized scope.

### Historical calibration (NewYou; not current findings)

- WELL-270 / PR #371: shared request deadline/cancellation mechanics in MagicLogin and PasswordReset were safely extractable; issuance/consumption, purpose-specific transactions and separate pools were not. Preserve the first-statement monotonic timing origin, 250 ms work budget, 500 ms minimum response window (not constant time), worker lifetime and idempotent commit-winning retry. Regression-first parity and owned test-worker cleanup matter more than line savings.
- WELL-275 / PR #374: comparing bindings exposed missing Account credential/security generations in MagicLogin. Governed hold/release reproduced an old proof becoming valid again in DEV/TEST. Targeted v2 HMAC binding fixed the defect without unifying lifecycles or adding DB work. A generic rejection helper was insufficient to prove terminal queued delivery: the actual executor needed to distinguish permanent `source_invalid` from retryable unavailability. The corrected test checked closed intent, no provider invocation/attempt/envelope, and closed replay. This did not establish a live production exploit or retroactive cancellation of already-fenced I/O.

Treat these as reasoning examples, not open tickets or universal contracts for other repositories. Do not automatically repeat their diagnostic runs.

## STOP / completion

Stop the affected pass/finding on missing authority, tool/config mismatch, input drift, unreadable evidence, secret exposure, unsafe environment, required diagnostic authorization absent, or exhausted budget. For confirmed urgent risk, use the repository's escalation route; do not exploit it or expand investigation automatically. Do not retry broad scans blindly, run unrelated full suites, edit code, change checks or launch CI. Stop the entire audit when the agreed scope is sufficiently reviewed or the ceiling is reached. Report COMPLETE, PARTIAL or BLOCKED (relative to explicit scope); list unreviewed work and next decision. Recheck Git SHA and tracked/untracked worktree status against baseline and disclose any change. Success means a grounded report is ready for owner review, not zero findings or a merged PR.

## Version-matched references

- ExDNA 1.5.4 task options and exit behavior: https://ex-dna.hexdocs.pm/Mix.Tasks.ExDna.html
- ExDNA usage and explanation: https://ex-dna.hexdocs.pm/
- Credo 1.7.19 configuration: https://credo.hexdocs.pm/config_file.html
- Credo suggest/JSON output: https://credo.hexdocs.pm/suggest_command.html
- Prefer exact installed version docs/source if versions differ. NewYou reference baseline: `40e1cb11fe689fb9155b11c2f7fc57e415877cbc`; `.ex_dna.exs`, `.credo.exs`, `mix.exs`, `AGENTS.md`, `.agents/skills/repository-reconnaissance/SKILL.md`, `.agents/skills/code-change-verification/SKILL.md` and `.agents/skills/elixir-ash-code-transparency/SKILL.md` inspected when authoring this skill.
