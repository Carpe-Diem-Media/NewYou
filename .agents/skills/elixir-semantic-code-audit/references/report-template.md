# Semantic Code Audit — Report template

Use this format; omit irrelevant detail only with an explicit reason. Keep the executive summary short; evidence belongs in findings. Do not fill unknowns with guesses. A complete bounded audit need not inspect every candidate; report discovery and review coverage separately.

## 1. Decision summary

- Audit status: COMPLETE | PARTIAL | BLOCKED (relative to agreed scope)
- Scope/profile/budget used and STOP reason:
- Highest-priority finding and recommended next decision:
- Counts of investigated distinct findings by disposition and priority:
- Discovery coverage / reviewed families / deferred families:
- Source changes: NONE | exact disclosed changes
- Runtime verification: NOT_RUN | PARTIAL | executed evidence (do not call unexecuted proof PASS)
- Tracker changes: NONE | exact authorized IDs and state

## 2. Reproducible baseline

| Item | Value |
|---|---|
| Repository / ref / full SHA | |
| Comparison base / cleanliness before and after | |
| Elixir / OTP / ExDNA / Credo / Ash / Phoenix | |
| Applicable authority (paths, sections, revision) | |
| Effective configuration, paths, exclusions, thresholds | |
| Runtime/test authorization and isolation | |
| Profile, elapsed time, scope limits | |

| Pass | Exact command or matching reused artifact | Exit/status | Files scanned | Findings / types | Artifact / limitations |
|---|---|---|---|---|---|
| P1 | | | | | |
| P2 | | | | | |
| P3 | | | | | |
| P4 | | | | | |
| C1 | | | | | |
| C2 | | | | | |

Mark skipped passes NOT_RUN with reasons. Never sum overlapping pass counts as unique findings. Record parser errors, skipped paths, generated/test scope, and unverified config parity.

## 3. Ranked action register

| ID / family | Priority | Disposition | Risk & reachability | Confidence | Evidence summary | Next decision |
|---|---|---|---|---|---|---|
| A-01 | P1–P4/P0 as justified | | | | | |

Use stable domain/responsibility/symbol keys. Put confirmed defects and urgent diagnosis first, not highest mass. Clearly mark KEEP/DEFER decisions. Confidence describes evidence, not severity. If no actionable findings, say so.

## 4. Deep finding (repeat once per investigated family)

### A-01 — Specific invariant or improvement

- **Primary disposition / priority / engineering risk:**
- **Confidence and evidence labels:**
- **Source locator(s):** exact SHA, path, module.function/arity or DSL action, lines, contributing pass IDs and raw report references.
- **Authority:** applicable rule and source path/section; distinguish explicit rule, accepted owner decision and inferred intent.
- **Observed behavior:** actual execution path; conditions necessary for reachability. Label static/source-confirmed/runtime-reproduced evidence precisely.
- **Expected behavior:** owning contract; if unresolved, ask a precise authority question.

| Material dimension | Occurrence A | Occurrence B (add others as needed) | Verdict / evidence |
|---|---|---|---|
| Owner / purpose / actor / tenant | | | |
| States, transitions, guards, terminal states | | | |
| Input / result / error contracts | | | |
| Security / privacy / authority generation | | | |
| Transactions / locks / cancellation / replay | | | |
| Side effects / async / external boundaries | | | |
| Performance / caches / indexes / TTL / PubSub | | | |
| Tests / positive and negative evidence | | | |

- **Counterargument and alternative:** why this may be intentional; why a proposed shared helper may be unsafe; evidence that resolves the question or remains missing.
- **Impact and blast radius:** what can fail, who/what is affected, environment limits, existing protections, consequence vs likelihood, operational or maintenance benefit. Do not invent production exposure or quantified speedup.
- **Recommended action:** smallest focused change, diagnostic, proof addition, or KEEP. Explicitly state which semantics must remain separate.
- **Cost / dependencies:** relative effort (small/medium/large with reason), prerequisites and owner approval needs.
- **Acceptance evidence:** numbered observations, exact expected outcomes, valid control, durable effects, prohibited effects, sensitivity to pre-fix behavior where applicable; use existing fixture ownership and safe cleanup.
- **Performance and scaling:** query/index/lock/cache/Redis/TTL/invalidation/PubSub/async impact; justified N/A where irrelevant. No claims of load capacity without load evidence.
- **STOP condition and next decision:** specific missing input or completion trigger.

## 5. Preserved duplication and deferred inventory

| Family / locations | Decision | Reason | Revisit trigger |
|---|---|---|---|

Include intentionally duplicated or tool-noise families inspected and all material deferred families from discovery. Group bulk deferred entries where reasonable, retain exact artifact references. Do not call deferred families safe unless inspected.

## 6. Draft work records (only actionable, not automatically authorized)

For each candidate selected for owner consideration, provide one table; use current tracker IDs if matching work already exists. Otherwise leave it as a draft, or record in Backlog/Planning only if explicitly authorized. No duplicate implementation tickets.

| Field | Content |
|---|---|
| Task | One scoped action: diagnose, fix, extract or prove. |
| Objective | Specific invariant/benefit and why it matters. |
| Output | Exact candidate paths, expected deliverables and evidence. |
| Note | Authority, dependencies, known risks, explicit exclusions, lifecycle/transaction/permission requirements, regression criteria, minimal tools, relevant indexes/cache/TTL/Redis/invalidation/PubSub or N/A, STOP condition. |

## 7. Evidence limitations and closeout

- Which tool outputs and tests were actually run versus reused, inspected or reported?
- Which findings remain suspected, unreviewed or blocked, and what narrow evidence would resolve them?
- Did the baseline change? Were any secrets or unsafe environments encountered? Record sanitized facts only.
- Were any tracker records created or changed? Exact IDs, authorization and states.
- What is the next owner decision? Do not begin implementation or invoke final gates automatically.
