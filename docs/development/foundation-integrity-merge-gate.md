# Foundation Integrity merge gate

This is the current operational CI and merge contract. The workflows define the executable lanes; this document explains their boundaries, review authorization and resulting-main proof.

## Required gate

The public repository protects `main` with active ruleset `24191860`, which requires a pull request and a successful **Foundation Integrity** status check. Eligible development follows the review and merge procedure below. Apply stronger approval only when a governing or external obligation requires it. Foundation Integrity comes from hosted pull request CI. Every pull request runs Foundation Smoke. Application CI and the Hex security audit run when changed paths select them. Foundation Full runs only in the scheduled nightly hardening workflow and is not part of PR checks or the required aggregate. The application cache warmer is separate. It may save dependency caches from dependency-relevant trusted `main` pushes or a main-only manual recovery run; PR runs may restore those caches but do not save them. Cache entries contain dependency source and compiled dependencies, never application test results.

The aggregate requires successful routing and Smoke, plus successful Application CI and Hex security audit when selected. It does not wait for Foundation Full.

## Semantic path ownership

The repository path communicates the normal CI route:

| Paths | Route |
| --- | --- |
| `docs/governance/**` | Smoke |
| `docs/history/**` | Smoke |
| Foundation Full/provenance machinery | Smoke |
| `docs/delivery/**` | Smoke + applicable Application CI |
| `docs/development/**` | Smoke + applicable engineering CI |
| application source, migrations and tests | Smoke + Application CI |
| `.agents/**`, `AGENTS.md` and normal engineering files | Smoke + applicable engineering CI |
| unknown, empty or unclassifiable diffs | route job fails; Smoke still runs |

Exact allowlisted non-executable instruction/operating documentation and the current event's legacy PR-history record use Smoke without Application CI. The allowlist and unsafe-mode/deletion guards live in the single router. Smoke checks instruction contracts and current routing; arbitrary JSON and capability maps are not exempt. See [CI routing details](foundation-integrity-ci.md#ci-routing).

Classification is explicit. Python regression tests retain Application CI unless explicitly classified as Foundation machinery. Foundation Full tests and tooling are named directly in the classifier so governance-owned changes can skip Application CI. No PR path selects Foundation Full. Unknown paths and unreadable ranges fail the required route job.

Delivery state such as Ready, blockers, dependencies, PR review and Done remains in Plane project `WELL`; it is not mirrored into repository documents.

## Foundation Smoke

Smoke validates both current routers:

- `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` routes current durable law and genuine supporting authority only.
- `docs/delivery/CURRENT_DELIVERY_ROUTER.json` routes current Feature, JIT, proof, execution and content-evidence contracts beneath governance.

Smoke runs the path-classification regression tests and checks router identity, route containment, target existence, hashes, required authority inventories, the `docs/README.md` entrypoint, required historical files and merge-gate topology. Governance cannot route into delivery or history; delivery cannot route into governance or history. No current route may resolve into an archive.

## Automatic implementation knowledge

Foundation Smoke validates capability-map source hashes and runs extraction regressions when the parser is needed. Its mandatory parser-test selection uses the immutable integration checkout. It separately generates an informational snapshot from the event-reported base and head, with failures nonblocking. The job has read-only contents permission, no Plane credentials and no branch mutation. Existing committed history remains available, but new records are not required. See [knowledge](knowledge/README.md) for snapshots, current index queries and extraction limits. Independent review verifies semantic claims separately.

## Foundation Full

Full runs only through the scheduled Nightly hardening workflow against `main`. Its nominal schedule is 02:00 Africa/Johannesburg. It validates the frozen `docs/history/CURRENT_AUTHORITY_MANIFEST_v1.0.0.json` and historical certification suite. The frozen `docs/history/02_OPEN_WORK_v1.2.90.md` remains evidence only; it is not live execution authority.

Foundation Full has no PR or manual-dispatch trigger. A regression is detected after merge by a later nightly run and must be triaged against that run's recorded main SHA. GitHub may delay or drop scheduled starts, so 02:00 SAST is the configured target, not a guaranteed runner start.

## Application CI

Application CI runs the canonical `mix check` gate for routed application and engineering changes. The slower `mix check.deep` Dialyzer lane runs when application source, migrations or the dependency/toolchain definition changes. Documentation-only delivery/development changes, agent guidance and test-only changes skip the deep lane. The classifier never selects Full solely because a change is under `docs/delivery/**`, `docs/development/**`, `.agents/**` or `tests/**`.

The historical pre-migration suite and audit use temporary compatibility views inside Foundation Full. They rebuild pinned baseline files at frozen paths, then overlay `docs/history/` evidence so provenance mutations remain visible. The temporary views do not add a legacy documentation root to the repository or either current router. Foundation Smoke validates current governance and delivery routing directly.

See [Foundation Integrity CI](foundation-integrity-ci.md) for certification history and command details.

## Eligible development merge

Before creating or updating a routine PR, run `gh api user --jq .login` and `python3 -m tools.newyou_attest pr-preflight`, adding `--pr NUMBER` for an existing PR. Without explicit transport and ref-transition arguments this is an API identity check for metadata-only operations, not push authority. For every routine source push, first use the same preflight with `--transport`, `--ref`, `--before`, and `--after`; execute only the same explicitly approved per-command Git transport; then verify actual latest GitHub repository Activity with `pr-push-proof --preflight-json` and the captured typed preflight (including expected actor ID and `checked_at`) before claiming publication, opening/readying the PR or requesting independent review. Follow the exact transport and Activity procedure in the Foundation Integrity merge gate. Use authenticated `JC-Agents` or `JCSchoeman96`. Use the PR author's account for routine implementation updates; synchronization events from the other account do not fail CI. The other account independently reviews the exact final head and must not have made the latest reviewable push. Git commit name, email, signature, and an API login alone do not prove who actually pushed. Mismatched, ambiguous or unverifiable authentication, transport or post-push actor evidence holds the work. Each account authenticates separately. Do not change protection or manufacture pushes to clear an identity mismatch.

The routine source-push guard is read-only and does not perform a Git mutation or authorize a push. Establish the separate existing account context and use only the canonical repository, explicit source ref and exact old/new commit IDs; the existing PR author, local HEAD and live remote branch must match. For a new branch use the all-zero before SHA. For an existing branch use the exact live old head and `--pr NUMBER` where a PR exists; the guard checks for an existing source PR even if that argument is omitted. The helper rejects ambiguous Git configuration, URL rewrites or a canonical URL configured as a remote name, ambient token/interactive authentication overrides, dirty/changed local source, replacement refs or non-fast-forward intent (original-object ancestry), and ambient trace/debug configuration. Git filters every relevant generic and URL-scoped authentication setting by value without returning credential/header contents. Nonempty extra headers, cookie files, client certificate/key, proxy or address overrides, conflicting helpers/users, insecure TLS verification and configured server push options are refused even if a later value would appear to clear them. Never print credential values or private authentication configuration. Work in a process-local shell context, not global Git/SSH/settings changes; remove unexpected authentication overrides from that context only.

For both transports use only the documented literal URL and single exact refspec. Explicitly clear inherited server push options and disable implicit all-branch, mirror, tag/follow-tag and submodule pushes and force-if-includes. These per-command options preserve normal pre-push hooks and native non-force fast-forward behavior. For HTTPS use the **same** verified `gh` account context and exact explicit credential helper/header reset/URL for the actual authorized push. The following uses an existing separate authenticated account context, explicit values already independently checked, and a local source branch with an actual signed head. Do not execute the push merely to test credentials.

```bash
set -euo pipefail
# Set REF=refs/heads/<exact-source>, BEFORE=<exact live old SHA or all zeros>,
# AFTER=<exact signed local HEAD>, PR_NUMBER=<existing PR when applicable>.
# Add --pr "$PR_NUMBER" to preflight for an existing PR (captured JSON binds it).
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
unset GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_SSH GIT_SSH_VARIANT GIT_SSH_COMMAND
unset GIT_ASKPASS SSH_ASKPASS GIT_SSL_NO_VERIFY GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
unset GIT_REPLACE_REF_BASE GIT_REPLACE_REF GIT_NO_REPLACE_OBJECTS GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
for var in "${!GIT_TRACE@}"; do unset "$var"; done
unset GIT_CURL_VERBOSE GH_DEBUG
export GIT_TERMINAL_PROMPT=0
PREFLIGHT="$(python3 -m tools.newyou_attest pr-preflight \
  --transport https --ref "$REF" --before "$BEFORE" --after "$AFTER")"
git -c push.pushOption= -c credential.helper= -c 'credential.helper=!gh auth git-credential' -c http.extraHeader= \
  push --no-all --no-mirror --no-tags --no-follow-tags --recurse-submodules=no --no-force-if-includes \
  https://github.com/Carpe-Diem-Media/NewYou.git "$AFTER:$REF"
python3 -m tools.newyou_attest pr-push-proof --preflight-json "$PREFLIGHT"
```

For SSH use an existing explicitly selected public-key file that selects the authorized identity in the existing active SSH agent. Do not export private keys or change authentication configuration. Set the exact `GIT_SSH_COMMAND` from the same options used for the greeting probe; the helper runs a non-interactive strict-host-key greeting with those options and requires the actual expected GitHub account (GitHub's successful no-shell greeting exits 1). The public selector and socket paths below are operator-provided existing paths, not newly provisioned credentials.

```bash
set -euo pipefail
# Reuse the same actor context, REF, BEFORE, AFTER and scoped environment above.
# Set PUBLIC_KEY=<absolute existing .pub selector> and SSH_AUTH_SOCK=<existing authorized socket>.
export GIT_SSH_COMMAND="$(python3 -c 'import shlex,sys; print(shlex.join(["ssh","-F","/dev/null","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","UpdateHostKeys=no","-o","IdentitiesOnly=yes","-o","IdentityAgent="+sys.argv[1],"-i",sys.argv[2]]))' "$SSH_AUTH_SOCK" "$PUBLIC_KEY")"
PREFLIGHT="$(python3 -m tools.newyou_attest pr-preflight \
  --transport ssh --ssh-public-key "$PUBLIC_KEY" --ref "$REF" --before "$BEFORE" --after "$AFTER")"
git -c push.pushOption= push --no-all --no-mirror --no-tags --no-follow-tags --recurse-submodules=no --no-force-if-includes \
  git@github.com:Carpe-Diem-Media/NewYou.git "$AFTER:$REF"
python3 -m tools.newyou_attest pr-push-proof --preflight-json "$PREFLIGHT"
```

Fresh after-push proof matches provider Repository Activity's **latest** exact ref transition (push or branch creation), actor login and numeric ID, chronology, live named ref and existing PR head; this is distinct from signed source, API login and commit author. Obtain the proof promptly with the exact captured, typed preflight JSON (including expected actor and numeric ID, transport, ref, before/after, PR binding and `checked_at`; ten-minute bounded observation window). A fresh authentication lookup cannot substitute for the actor actually witnessed before push. A provider delay may justify bounded **read-only** metadata rechecks, never another push. If evidence stays missing, late, contradictory or ambiguous, keep the work held and resolve authorization/native last-pusher state independently; do not add a dummy commit or manufacture transport evidence. The command is not a substitute for current exact CI, independent counterpart approval or native candidate/result attestation. This routine author safeguard does not add a candidate CI sender-equals-author gate, invalidate legitimate separately authorized synchronization, or change the native latest-push rule.


For eligible development work, after the independent Master Gate technical review, the other account submits one authenticated GitHub APPROVED review for the exact final head. That review supplies technical approval and standing merge authorization. Any head change requires fresh approval. Foundation Integrity checks the GitHub PR author's login and account ID without requiring the event sender to equal the author. Native GitHub protection independently requires approval of the latest reviewable push by someone other than its pusher. The read-only attestation checks the opposite account's latest decisive review against the exact PR head. Both accounts must have effective GitHub write access or higher. GitHub uses the base branch’s CODEOWNERS. The rollout PR must use the rules already on main, and the reciprocal workflow takes effect after the change reaches main.

Apply stronger approval only when a governing or external obligation requires it. Assess the actual consequence and obligations of the change. Paths or edits to CI, agent instructions, approval tooling or governance do not by themselves require a stricter route. If the governing approval requirement is unclear, stop the affected merge and resolve that specific requirement.

Before merge, verify the PR still targets the expected base, the exact final head has the authenticated APPROVED review, the current required CI is successful, and live branch protection still has the expected rules. From trusted integrated `main`, run the existing read-only candidate check:

```bash
python3 -m tools.ci_attestation native-candidate --pr NUMBER --reviewed-head REVIEWED_HEAD_SHA --run RUN_ID
```

The check verifies the current PR, base/head, review, required run, exact tested candidate, and live protected-main settings. The displayed PR base SHA is not by itself current-base evidence. Before integration, read the current named main and PR refs and verify the tested merge commit’s ordered parents and exact checkouts. After integration, use the tested candidate’s immutable first parent rather than treating the already advanced main as its own predecessor. A source-only draft receipt cannot satisfy this check. It writes no evidence files and stores no merge intent. If it passes, perform the ordinary merge bound to the reviewed head:

```bash
gh pr merge --repo Carpe-Diem-Media/NewYou --merge --match-head-commit REVIEWED_HEAD_SHA NUMBER
```

Do not use an administrative bypass. If the merge request times out or its result is unclear, read the PR and current `main` before doing anything else. Never repeat the merge based only on a timeout or client error.

After merge, run the existing read-only result check from trusted integrated `main`:

```bash
python3 -m tools.ci_attestation native-result --pr NUMBER --reviewed-head REVIEWED_HEAD_SHA --run RUN_ID --candidate TESTED_CANDIDATE_SHA
```

The result must show that `main` points to the merge commit, whose ordered parents are the reviewed base then head, and whose tree equals the tested candidate. This check writes no files and creates no status check. If GitHub shows no merge or the result check cannot establish those facts, stop completion and resolve the discrepancy before moving Plane to Done or opening dependent work.

### One-time historical WELL-125 closeout

The [Delivery Governance Standard v1.5.0, section 10.1](../governance/supporting/DELIVERY_GOVERNANCE_STANDARD_v1.5.0.md#101-one-time-historical-closeout-for-well-125--pr-244) governs the separate closeout decision for already merged PR #244. Use its exact read-only evidence and Done guard only after the amendment has completed the ordinary merge and resulting-main procedure above. The resulting Plane record preserves the historical AC7 failure and the absence of contemporaneous native attestation evidence.

### PR #224 establishing transition

PR #224 remains under the current `main` requirements and cannot use the proposed future settings to approve itself. It requires fresh complete review and successful current CI, followed by explicit owner authorization for the exact merge transition. Collection-only comment 6821263762 is not merge authorization. Do not self-approve or self-merge PR #224. Since `.github/CODEOWNERS` is read from the base branch, its proposed contents cannot enforce review on this establishing PR.

### One-time GitHub settings after PR #224

The historical PR #224 transition proposed the earlier single-code-owner configuration under separate authorization. After the reciprocal policy reaches main, GitHub uses both code owners. Ruleset 24191860 must require one code-owner approval, stale-review dismissal, approval of the latest push by someone other than its pusher, resolved threads, and the Foundation Integrity check. Preserve PR-only integration, regular merges, and protections against bypass, force pushes, and deletion. Verify the live settings and repository access before claiming enforcement.

The proposal in [founder-merge-admin-proposal.md](founder-merge-admin-proposal.md) is not authorization and does not change current settings.

### Legacy strict attestation lifecycle

The `ci_attestation before` and `ci_attestation after` file-based lifecycle is legacy. Do not use it for routine development merges. Use it only when a specific governing or external obligation explicitly requires that lifecycle. Existing archived attestations remain historical records and are not evidence for a new candidate. No new private custody files, JSON review records, before/after files, or custom merge wrapper are part of the routine route.

## Hex security audit

WELL-83 adds an independent blocking Hex lane to the same required Foundation
Integrity aggregate. Foundation Full is not selected from PR paths. The audit
selects dependency/toolchain inputs, production source and configuration, all
workflows and tools, Python regression tests, and the compiled authentication
reachability guard. Unknown or unreadable event ranges select the audit. These
extra source/config inputs detect changes to exception reachability.
The aggregate rejects a missing routing decision and any required audit result
other than success. Smoke runs the audit boundary regression tests on every PR.

The separate `hex-security-audit.yml` schedule checks out current `main` at run
time, only on the main ref. It does not depend on a PR diff or Foundation Full.
A failing nightly job is a maintainer obligation to triage in Plane, not permission
to suppress findings. No external scanner or policy service is introduced.

Hex 2.6.0 was verified on 2026-11-04 against its official installation manifest,
tagged task/SARIF source and the actual CLI on Elixir 1.20.5 / OTP 29.1.2.
References: [audit task](https://hex.hexdocs.pm/Mix.Tasks.Hex.Audit.html),
[tagged implementation](https://github.com/hexpm/hex/blob/v2.6.0/lib/mix/tasks/hex.audit.ex),
[installation manifest](https://builds.hex.pm/installs/hex-1.x.csv).
The task emits SARIF 2.1.0 and exits 1 for findings. Suppressed findings disappear
from SARIF, so the runner does not evaluate the application project or inherit
Hex ignores. It generates a minimal project with every locked Hex package as an
exact root, copies the committed lock, uses fresh temporary Hex/Mix homes, installs
exact Hex 2.6.0, and runs `deps.get --check-locked` followed by `hex.audit`.
No compilation, application loading/startup or project aliases run. The lock must
remain byte-identical. Git asset dependencies remain in the lock but are outside
Hex package-registry coverage and are not fetched. Unsupported lock shapes fail.
No registry, dependency or advisory caches are restored. CLI output and SARIF stay
in job logs. Missing reports, malformed evidence, network failures and unexpected
exit codes fail visibly. The audit is absent from ordinary `mix check`.

### Assent disposition history and WELL-100 retirement approval

The former active record and approval in WELL-91 comment
`b8ac8764-c2c8-4dd9-b13e-802039e34790` applied to PR #190 candidate
`4bec2a65aefbe2c6359c3857a4a53f20a8cf997c`, not the current dependency graph.
Its input digest is invalidated by the WELL-100 lock and source changes. The
approval, owner and exclusive expiry `2026-11-18T00:00:00Z` remain historical
evidence; this PR does not renew or extend them.

The current runner has no controlled-disposition path and does not read
`tools/hex_audit/assent_exception.json`. It accepts only a complete clean SARIF
report with no rules or results. Any result, including a suppressed one, fails.
Malformed or missing evidence, conflicting exit status, a changed lock during
resolution, or a dependency-resolution failure also fails closed. It no longer
probes for a later parent or Assent release because no exception is available to
revalidate.

The WELL-100 candidate resolves Assent `0.3.2`, which satisfies
AshAuthentication `5.0.0-rc.17` and is fixed for the referenced advisory. The
exception record now says `retirement_approved`. The accountable maintainer
approved retirement for dependency candidate head
`2376dda3a530f31b99d633f9061df0ece2d6977b`; the decision is recorded in
[WELL-91 comment `feab6ecf-0a09-4b9c-8240-0d055e700075`](https://app.plane.so/symphony-development/browse/WELL-91)
and the [WELL-100 addendum](ash-authentication-v5-well-100.md). The record is
not read by CI. Owner approval does not certify the current PR head or change
`main`. Independent Master Gate must review the exact head, graph, advisory,
route and action reachability, and both clean audit results before merge. The
exception retirement becomes effective on `main` only when the approved change
merges. WELL-91 remains in Planning with its original expiry unchanged. Any new
audit finding fails; no suppression, automatic renewal, environment escape hatch
or broad ignore exists.

Each audit still runs from fresh temporary Hex/Mix homes, pins Hex `2.6.0`, uses
the committed lock as exact dependency roots, verifies locked resolution and
byte-identical lock content, and prints its SARIF evidence. Audit script/workflow
changes select the gate and require full-diff review. As with other repository
CI, an author able to rewrite the scanner or tests cannot be restrained by those
same files alone. Independent Master Gate review remains the approval boundary.

### HIGH / privileged_security proof matrix

- Positive/negative and invariant proof applies. Tests cover a clean report, any
  finding, suppressed findings, malformed/missing evidence, scanner mismatch,
  lock resolution and unchanged-lock checks. The former exception behavior is
  removed rather than rebound.
- Lifecycle and authorization proof applies. There is no active exception state
  to transition and no application capability is granted. The owner approved
  retirement for dependency candidate head
  `2376dda3a530f31b99d633f9061df0ece2d6977b`; independent Master Gate must
  certify the current PR head before merge. Retirement takes effect on `main`
  only when the approved change merges.
- Routing/bypass proof applies. Tests cover dependency/source/config/tool/workflow
  changes and execute the aggregate shell against success, failure, cancellation,
  skipped and missing decisions. Smoke checks the aggregate dependency topology.
- Failure/retry/recovery proof applies. Installation/resolution failures stop the
  run, missing evidence cannot become a fabricated clean result, subprocesses and
  metadata requests have timeouts, and retries reconstruct from fresh state.
- Provider evidence applies to Hex only. For the WELL-100 candidate, the real
  fresh-home CLI run completed with exit 0 and no findings. The wrapper accepts
  that clean report only; an audit finding fails the job. No stable-release probe
  is needed because the exception path was removed.
- Leakage review applies. Jobs have `contents: read` only, no application/database
  secrets, no persisted checkout credentials and no upload write permission.
  Package metadata and committed public lock evidence appear in diagnostics.
- Concurrency, duplicate/reorder and idempotent business writes are N/A. The audit
  has no business mutations or shared mutable exception state. Concurrent jobs
  use isolated temporary homes and independently compute the same decision.
- Migration/rollback, financial calculations, participant copy and privacy deletion
  are N/A. This change alters CI evidence only, with no schema, application
  behaviour, participant data or financial calculation changes.
- Independent security review applies. A read-only reviewer checked the audit,
  routing and exception boundary and identified the negative-rule-index parser
  case, now rejected with permanent regression coverage. Final exact-head
  approval remains with ChatGPT Master Gate.
