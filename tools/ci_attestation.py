"""Fail-closed checks for a reviewed PR candidate and its resulting main tree.

The caller must independently collect the evidence from GitHub and Git; this
module does not establish the provenance of supplied JSON or perform a review.
"""
from __future__ import annotations

import re


class AttestationError(ValueError):
    """The evidence is missing, inconsistent, or cannot establish the proof."""


def require(condition: object, message: str) -> None:
    if not condition:
        raise AttestationError(message)


def verify_trust_mode(mode: str, repo: dict, branch: dict, ruleset: dict | None = None,
                      effective_rules: list | None = None) -> None:
    require(mode in ("private-procedural", "public-protected"), "explicit trust mode is required")
    require(isinstance(repo, dict) and isinstance(branch, dict), "repository or branch evidence is missing")
    public = mode == "public-protected"
    require(repo.get("id") == 1332946467 and repo.get("full_name") == "Carpe-Diem-Media/NewYou" and repo.get("private") is (not public)
            and repo.get("visibility") == ("public" if public else "private")
            and repo.get("default_branch") == "main", "repository identity or visibility is inconsistent")
    require(branch.get("name") == "main" and branch.get("protected") is public,
            "main protection state is inconsistent")
    if not public:
        return
    require(isinstance(ruleset, dict) and ruleset.get("id") == 24191860
            and ruleset.get("source") == "Carpe-Diem-Media/NewYou"
            and ruleset.get("source_type") == "Repository" and ruleset.get("target") == "branch"
            and ruleset.get("enforcement") == "active" and ruleset.get("bypass_actors") == []
            and ruleset.get("current_user_can_bypass") == "never", "ruleset identity or enforcement is inconsistent")
    conditions = ruleset.get("conditions")
    require(isinstance(conditions, dict) and isinstance(conditions.get("ref_name"), dict),
            "ruleset conditions are missing")
    refs = conditions["ref_name"]
    require(refs.get("include") == ["~DEFAULT_BRANCH"] and refs.get("exclude") == [],
            "ruleset does not unambiguously cover main")
    require(isinstance(effective_rules, list), "effective rules are missing")
    required = {"pull_request", "required_status_checks", "non_fast_forward", "deletion"}
    configured = ruleset.get("rules")
    require(isinstance(configured, list) and all(isinstance(r, dict) for r in configured)
            and all(isinstance(r, dict) for r in effective_rules), "rules are incomplete")
    configured_by_type = {r.get("type"): r for r in configured}
    effective_by_type = {r.get("type"): r for r in effective_rules if r.get("ruleset_id") == 24191860
                         and r.get("ruleset_source") == "Carpe-Diem-Media/NewYou"
                         and r.get("ruleset_source_type") == "Repository"}
    require(required <= configured_by_type.keys() and required <= effective_by_type.keys(),
            "required rules are missing or not effective")
    for rules in (configured_by_type, effective_by_type):
        pull_request = rules["pull_request"].get("parameters")
        require(isinstance(pull_request, dict) and isinstance(pull_request.get("allowed_merge_methods"), list)
                and "merge" in pull_request["allowed_merge_methods"], "pull request rule is incomplete")
        params = rules["required_status_checks"].get("parameters", {})
        require(isinstance(params, dict), "status check rule is incomplete")
        checks = params.get("required_status_checks")
        require(params.get("strict_required_status_checks_policy") is True and isinstance(checks, list)
                and any(isinstance(c, dict) and c.get("context") == "Foundation Integrity" for c in checks),
                "strict Foundation Integrity check is missing")


def validate_review_record(record: dict, head: str) -> None:
    require(isinstance(record, dict) and record.get("reviewed_head") == head,
            "independent review record does not bind the reviewed head")
    for field in ("reviewer", "review_reference"):
        require(isinstance(record.get(field), str) and bool(record[field].strip()),
                f"missing {field}")
    digest = record.get("diff_sha256")
    require(isinstance(digest, str) and re.fullmatch(r"[0-9a-f]{64}", digest),
            "missing or invalid reviewed diff digest")


def verify_candidate(e: dict) -> None:
    for name in ("head", "base", "candidate", "tree"):
        require(isinstance(e.get(name), str) and re.fullmatch(r"[0-9a-f]{40}", e[name]),
                f"missing or invalid {name}")
    require(e.get("pr") and e.get("run_pr") == e["pr"], "run is not bound to this PR")
    require(e.get("run_event") == "pull_request", "run is not a pull request run")
    require(e.get("run_head") == e["head"] == e.get("current_head") == e.get("reviewed_head"),
            "head or reviewed head differs from the run")
    require(e.get("base") == e.get("current_base") == e.get("premerge_main"), "base or main drifted")
    require(e.get("candidate_parents") == [e["base"], e["head"]], "candidate parents differ")
    check = e.get("required_check")
    require(isinstance(check, dict) and bool(check.get("id"))
            and check.get("name") == "Foundation Integrity"
            and check.get("status") == "completed" and check.get("conclusion") == "success",
            "required check did not succeed")
    checkouts = e.get("checkout_shas")
    require(isinstance(checkouts, list) and len(checkouts) >= 2
            and all(sha == e["candidate"] for sha in checkouts),
            "missing or inconsistent job checkouts")
    jobs = e.get("jobs", [])
    require(isinstance(jobs, list) and all(isinstance(job, dict) for job in jobs), "invalid job evidence")
    application = [job for job in jobs if str(job.get("name", "")).startswith("Application CI / ")]
    if application:
        by_name = {job.get("name"): job for job in application}
        require(len(by_name) == len(application), "duplicate application jobs")
        names = ("Discover application tests", "Static application checks", "DEV environment exclusion",
                 "PROD environment exclusion", "Integrated workload proof", "Paystack fast proof", "Paystack worker recovery",
                 "Paystack PostgreSQL recovery", "Paystack unexpected Repo recovery", *(f"Test shard {n}" for n in range(1, 9)),
                 "Verify application coverage")
        for name in names:
            job = by_name.get("Application CI / " + name, {})
            require(job.get("status") == "completed" and job.get("conclusion") == "success",
                    f"missing or unsuccessful application job: {name}")
        require({name for name in by_name if name.startswith("Application CI / Paystack ")}
                == {"Application CI / Paystack fast proof", "Application CI / Paystack worker recovery",
                    "Application CI / Paystack PostgreSQL recovery",
                    "Application CI / Paystack unexpected Repo recovery"}, "unexpected Paystack job")
    verify_trust_mode(e.get("trust_mode"), e.get("repository", {}), e.get("branch", {}),
                      e.get("ruleset"), e.get("effective_rules"))


def verify_result(candidate: dict, result: dict) -> None:
    verify_candidate(candidate)
    merge = result.get("merge_sha")
    require(isinstance(merge, str) and re.fullmatch(r"[0-9a-f]{40}", merge), "missing merge SHA")
    require(result.get("method") == "merge", "merge method is not provable as a merge commit")
    require(result.get("main") == merge, "resulting main drifted")
    require(result.get("parents") == [candidate["base"], candidate["head"]], "merge parents differ")
    require(result.get("tree") == candidate["tree"], "resulting tree differs from tested tree")


# Executables observed in actions/checkout logs: GitHub-hosted runners use
# /usr/bin/git and Blacksmith runners use /usr/local/bin/git.
CHECKOUT_COMMANDS = {f"[command]{git} log -1 --format=%H" for git in ("/usr/bin/git", "/usr/local/bin/git")}
RUNNER_TIMESTAMP = r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d+Z"
RUNNER_PREFIX = rf"{RUNNER_TIMESTAMP} "
# Exported lines begin with a job, a step and a runner timestamp. Job and step must be
# nonempty and must not contain a tab or carriage return.
EXPORTED_PREFIX = rf"([^\t\r]+)\t([^\t\r]+)\t{RUNNER_TIMESTAMP} "


def _log_record(line: str) -> tuple[tuple[str, ...], str] | None:
    """Return (metadata, message) for a runner or exported line, or None without a record prefix.

    Raw runner lines have no metadata. Exported lines carry (job, step), so a checkout
    command and its SHA must share both the format and the metadata.
    """
    match = re.match(RUNNER_PREFIX, line)
    if match:
        return (), line[match.end():]
    match = re.match(EXPORTED_PREFIX, line)
    if match:
        return match.groups(), line[match.end():]
    return None


def checkout_from_log(log: str) -> str:
    """Read the full checkout SHA emitted by actions/checkout, or fail closed."""
    # Split on "\n" only: splitlines() also breaks on "\r", so forged text could stand alone.
    lines = log.split("\n")
    # Any line that names a checkout command counts, so a malformed copy beside a real record still fails closed.
    commands = [index for index, line in enumerate(lines) if any(known in line for known in CHECKOUT_COMMANDS)]
    require(len(commands) == 1, "job has missing, duplicate or conflicting checkout evidence")
    index = commands[0]
    command = _log_record(lines[index])
    require(command is not None and command[1] in CHECKOUT_COMMANDS, "job checkout command record is malformed")
    # The SHA must be the very next line, in the same format and with the same exported job and step.
    result = _log_record(lines[index + 1]) if index + 1 < len(lines) else None
    require(result is not None and result[0] == command[0] and re.fullmatch(r"[0-9a-f]{40}", result[1]),
            "job checkout evidence has no full SHA in the command's record format")
    return result[1]


def _command(*args: str) -> str:
    import subprocess
    try:
        output = subprocess.run(args, check=True, capture_output=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError) as exc:
        raise AttestationError(f"cannot collect GitHub evidence: {exc}") from exc
    # Keep CR and CRLF: text mode would rewrite them as LF before the checkout parser runs.
    try:
        return output.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise AttestationError("GitHub evidence is not valid UTF-8") from exc


def _api(path: str) -> dict:
    import json
    try:
        value = json.loads(_command("gh", "api", path))
    except ValueError as exc:
        raise AttestationError("invalid GitHub API response") from exc
    require(isinstance(value, dict), "unexpected GitHub API response")
    return value


def _api_rules(path: str) -> list:
    import json
    try:
        value = json.loads(_command("gh", "api", path))
    except ValueError as exc:
        raise AttestationError("invalid GitHub API response") from exc
    require(isinstance(value, list), "unexpected effective rules response")
    return value


def collect(pr_number: int, reviewed_head: str, run_id: int, *, candidate_sha: str | None = None,
            after_merge: bool = False, trust_mode: str | None = None) -> dict:
    """Collect run, checkout, PR, Git and repository evidence directly from GitHub."""
    repo = "Carpe-Diem-Media/NewYou"
    require(trust_mode in ("private-procedural", "public-protected"), "explicit trust mode is required")
    repository_response = _api(f"repos/{repo}")
    branch_response = _api(f"repos/{repo}/branches/main")
    repository = {k: repository_response.get(k) for k in ("id", "full_name", "private", "visibility", "default_branch")}
    branch = {k: branch_response.get(k) for k in ("name", "protected")}
    ruleset = _api(f"repos/{repo}/rulesets/24191860") if trust_mode == "public-protected" else None
    effective_rules = _api_rules(f"repos/{repo}/rules/branches/main") if trust_mode == "public-protected" else None
    verify_trust_mode(trust_mode, repository, branch, ruleset, effective_rules)
    pr = _api(f"repos/{repo}/pulls/{pr_number}")
    require(pr.get("base", {}).get("ref") == "main", "PR does not target main")
    require(pr.get("merged") is after_merge
            and pr.get("state") == ("closed" if after_merge else "open"),
            "PR merge state is unexpected")
    head = pr["head"]["sha"]
    base = pr["base"]["sha"]
    candidate = candidate_sha if after_merge else pr.get("merge_commit_sha")
    require(isinstance(candidate, str) and re.fullmatch(r"[0-9a-f]{40}", candidate),
            "GitHub did not provide a merge candidate")
    main = _api(f"repos/{repo}/commits/main")["sha"]
    run = _api(f"repos/{repo}/actions/runs/{run_id}")
    require(run.get("path", "").split("@")[0] == ".github/workflows/foundation-integrity.yml",
            "unexpected workflow")
    require(run.get("status") in ("in_progress", "completed"), "workflow has unexpected status")
    require(run.get("event") == "pull_request" and run.get("head_sha") == head,
            "workflow is not for the current PR head")
    associations = run.get("pull_requests", [])
    require((after_merge and not associations) or any(p.get("number") == pr_number for p in associations),
            "workflow is not associated with the PR")
    runs = _api(f"repos/{repo}/actions/workflows/foundation-integrity.yml/runs?event=pull_request&head_sha={head}&per_page=100")
    relevant = [item for item in runs.get("workflow_runs", [])
                if (after_merge and not item.get("pull_requests"))
                or any(p.get("number") == pr_number for p in item.get("pull_requests", []))]
    require(relevant and relevant[0].get("id") == run_id, "run is superseded or unavailable")
    require(runs.get("total_count", 0) <= 100, "too many runs to establish latest run")
    attempt = run.get("run_attempt")
    require(isinstance(attempt, int) and attempt > 0, "run attempt is missing")
    jobs_response = _api(f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100")
    jobs = jobs_response.get("jobs", [])
    require(jobs_response.get("total_count", 0) == len(jobs), "job list is incomplete")
    by_name = {job.get("name"): job for job in jobs}
    require(len(by_name) == len(jobs), "duplicate job names")
    for name in ("Route CI lanes", "Foundation Smoke", "Foundation Integrity"):
        require(name in by_name and by_name[name].get("status") == "completed"
                and by_name[name].get("conclusion") == "success", f"{name} did not succeed")
    aggregate = by_name["Foundation Integrity"]
    check = _api(f"repos/{repo}/check-runs/{aggregate['id']}")
    require(check.get("app", {}).get("slug") == "github-actions"
            and check.get("check_suite", {}).get("id") == run.get("check_suite_id")
            and check.get("head_sha") == head, "required check identity is unverifiable")
    checkouts = []
    job_ids = []
    job_evidence = []
    for job in sorted(jobs, key=lambda item: item["id"]):
        name = job.get("name", "")
        if name.startswith("Foundation Full"):
            continue
        job_evidence.append({k: job.get(k) for k in ("id", "name", "status", "conclusion")})
        if name == "Foundation Integrity":
            continue
        require(job.get("status") == "completed", f"job {name} is incomplete")
        if job.get("conclusion") == "skipped":
            continue
        require(job.get("conclusion") == "success", f"job {name} failed")
        log = _command("gh", "api", "--allow-escape-sequences",
                       f"repos/{repo}/actions/jobs/{job['id']}/logs")
        checkouts.append(checkout_from_log(log))
        job_ids.append(job["id"])
    commit = _api(f"repos/{repo}/git/commits/{candidate}")
    e = {"pr": pr_number, "head": head, "base": base, "candidate": candidate,
         "tree": commit["tree"]["sha"], "candidate_parents": [p["sha"] for p in commit["parents"]],
         "current_head": head, "current_base": base, "premerge_main": base if after_merge else main,
         "run_head": run["head_sha"], "run_event": run["event"], "run_pr": pr_number,
         "required_check": {k: check.get(k) for k in ("id", "name", "status", "conclusion")},
         "checkout_shas": checkouts, "trust_mode": trust_mode, "repository": repository, "branch": branch,
         "reviewed_head": reviewed_head, "run_id": run_id, "run_attempt": attempt,
         "check_suite_id": run["check_suite_id"], "job_ids": job_ids, "jobs": job_evidence}
    if trust_mode == "public-protected":
        e.update(ruleset=ruleset, effective_rules=effective_rules)
    verify_candidate(e)
    fresh_pr = _api(f"repos/{repo}/pulls/{pr_number}")
    require(fresh_pr["head"]["sha"] == head and fresh_pr["base"]["sha"] == base
            and fresh_pr.get("merged") is after_merge
            and fresh_pr.get("state") == ("closed" if after_merge else "open")
            and fresh_pr.get("merge_commit_sha") == pr.get("merge_commit_sha"),
            "PR changed while collecting evidence")
    fresh_run = _api(f"repos/{repo}/actions/runs/{run_id}")
    require(fresh_run.get("run_attempt") == attempt, "workflow was rerun while collecting evidence")
    fresh_runs = _api(f"repos/{repo}/actions/workflows/foundation-integrity.yml/runs?event=pull_request&head_sha={head}&per_page=100")
    fresh_relevant = [item for item in fresh_runs.get("workflow_runs", [])
                      if (after_merge and not item.get("pull_requests"))
                      or any(p.get("number") == pr_number for p in item.get("pull_requests", []))]
    require(fresh_relevant and fresh_relevant[0].get("id") == run_id, "run was superseded while collecting evidence")
    require(_api(f"repos/{repo}/commits/main")["sha"] == main, "main changed while collecting evidence")
    fresh_ruleset = _api(f"repos/{repo}/rulesets/24191860") if trust_mode == "public-protected" else None
    fresh_rules = _api_rules(f"repos/{repo}/rules/branches/main") if trust_mode == "public-protected" else None
    verify_trust_mode(trust_mode, _api(f"repos/{repo}"), _api(f"repos/{repo}/branches/main"), fresh_ruleset, fresh_rules)
    require(fresh_ruleset == ruleset and fresh_rules == effective_rules, "rules changed while collecting evidence")
    if after_merge:
        merge_sha = pr.get("merge_commit_sha")
        require(isinstance(merge_sha, str) and re.fullmatch(r"[0-9a-f]{40}", merge_sha), "missing PR merge SHA")
        merge = _api(f"repos/{repo}/git/commits/{merge_sha}")
        parents = [p["sha"] for p in merge["parents"]]
        result = {"method": "merge" if len(parents) == 2 else "unknown", "merge_sha": merge_sha,
                  "main": main, "parents": parents, "tree": merge["tree"]["sha"]}
        verify_result(e, result)
        require(_api(f"repos/{repo}/commits/main")["sha"] == main, "main changed while verifying result")
        return {"candidate": e, "result": result}
    return e


def verify_native_review(pr: dict, reviews: list) -> dict:
    """Read the other account's latest decisive GitHub review for the final head."""
    from tools.newyou_attest import PR_ACCOUNTS, counterpart
    reviewer = counterpart(pr.get("user", {}))
    require(isinstance(reviews, list) and all(isinstance(r, dict) for r in reviews),
            "GitHub review evidence is incomplete")
    opinions = [r for r in reviews if r.get("user", {}).get("id") == PR_ACCOUNTS[reviewer]
                and r.get("user", {}).get("login") == reviewer
                and r.get("state") in ("APPROVED", "CHANGES_REQUESTED", "DISMISSED")]
    require(opinions and all(type(r.get("id")) is int for r in opinions),
            "authenticated counterpart approval is missing")
    review = max(opinions, key=lambda r: r["id"])
    require(review.get("state") == "APPROVED" and review.get("commit_id") == pr["head"]["sha"]
            and review.get("submitted_at")
            and review.get("html_url") == f'https://github.com/Carpe-Diem-Media/NewYou/pull/{pr["number"]}#pullrequestreview-{review["id"]}',
            "counterpart approval is stale, dismissed, withdrawn or unverifiable")
    return review


def verify_native_review_rules(rules: list) -> None:
    """Require GitHub's ordinary code-owner review controls, without bypass."""
    pull = [r.get("parameters", {}) for r in rules if r.get("type") == "pull_request"]
    require(len(pull) == 1, "native PR review rule is missing or ambiguous")
    params = pull[0]
    require(type(params.get("required_approving_review_count")) is int
            and params["required_approving_review_count"] == 1
            and params.get("allowed_merge_methods") == ["merge"],
            "one approval and regular merge must be enforced")
    for key in ("require_code_owner_review", "dismiss_stale_reviews_on_push",
                "require_last_push_approval", "required_review_thread_resolution"):
        require(params.get(key) is True, f"native review protection missing: {key}")


def collect_native(pr_number: int, reviewed_head: str, run_id: int, *,
                   candidate_sha: str | None = None, after_merge: bool = False) -> dict:
    """Read live native protection, review, CI and integration facts. Never merge.

    The agent carries the tested candidate SHA into native-result. GitHub retains
    the durable review and CI evidence; no private custody files are required.
    A network error returns failure. The caller reads PR/main before deciding
    whether an uncertain merge request succeeded, and never retries it blindly.
    """
    import base64
    import json
    from tools.newyou_attest import AGENT_LOGIN, CODEOWNERS, FOUNDER_LOGIN, founder_account_id, pr_account
    repo = "Carpe-Diem-Media/NewYou"
    require(after_merge == (candidate_sha is not None), "result verification requires the tested candidate SHA")
    proof = collect(pr_number, reviewed_head, run_id, candidate_sha=candidate_sha,
                    after_merge=after_merge, trust_mode="public-protected")
    candidate = proof["candidate"] if after_merge else proof
    verify_native_review_rules(candidate["ruleset"]["rules"])
    effective = [r for r in candidate["effective_rules"] if r.get("ruleset_id") == 24191860]
    verify_native_review_rules(effective)
    pr_account(_api("user"))
    agent_permission = _api(f"repos/{repo}/collaborators/JC-Agents/permission")
    founder_permission = _api(f"repos/{repo}/collaborators/JCSchoeman96/permission")
    require(agent_permission.get("permission") in ("write", "admin")
            and agent_permission.get("role_name") == agent_permission["permission"],
            "agent must have effective Write or Admin")
    require(founder_permission.get("permission") == "admin", "founder Admin authority is missing")
    membership = _api("orgs/Carpe-Diem-Media/memberships/JC-Agents")
    require(membership.get("state") == "active" and membership.get("role") == "member",
            "agent organization access must be Member, not owner")
    founder_account_id(_api(f"repos/{repo}"))
    owners = _api(f'repos/{repo}/contents/.github/CODEOWNERS?ref={candidate["base"]}')
    require(owners.get("encoding") == "base64" and isinstance(owners.get("content"), str),
            "base-branch CODEOWNERS is missing")
    ownership = base64.b64decode(owners["content"]).decode()
    require(ownership in (CODEOWNERS, f"* @{FOUNDER_LOGIN}\n"),
            "base-branch CODEOWNERS must cover every file and itself")
    pr = _api(f"repos/{repo}/pulls/{pr_number}")
    require(pr["head"]["sha"] == reviewed_head and pr["base"]["sha"] == candidate["base"]
            and pr.get("merged") is after_merge, "PR changed after CI verification")
    if ownership != CODEOWNERS:
        require(pr_account(pr["user"]) == AGENT_LOGIN,
                "the previous base-branch CODEOWNERS requires a JC-Agents PR")
    pages = json.loads(_command("gh", "api", "--paginate", "--slurp", f"repos/{repo}/pulls/{pr_number}/reviews?per_page=100"))
    require(isinstance(pages, list) and all(isinstance(page, list) for page in pages),
            "GitHub review pagination is incomplete")
    review = verify_native_review(pr, [r for page in pages for r in page])
    candidate["independent_review"] = {k: review[k] for k in ("id", "commit_id", "html_url", "submitted_at", "user")}
    # GitHub enforces review threads, latest push approval and all required checks
    # atomically when the ordinary expected-head merge request is made.
    return proof


def main() -> int:
    import argparse
    import json
    import sys
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("before", "after", "native-candidate", "native-result"))
    parser.add_argument("--pr", type=int, required=True)
    parser.add_argument("--reviewed-head", required=True, help="exact head independently reviewed by Master Gate")
    parser.add_argument("--run", type=int, required=True)
    parser.add_argument("--trust-mode", choices=("private-procedural", "public-protected"))
    parser.add_argument("--review-record", help="independent review record JSON")
    parser.add_argument("--before", help="saved pre-merge evidence, required after merge")
    parser.add_argument("--candidate", help="tested candidate SHA for native-result")
    args = parser.parse_args()
    try:
        if args.phase.startswith("native-"):
            require(args.review_record is None and args.before is None and args.trust_mode is None,
                    "native verification uses live GitHub evidence without private records")
            proof = collect_native(args.pr, args.reviewed_head, args.run,
                                   candidate_sha=args.candidate, after_merge=args.phase == "native-result")
            print(json.dumps(proof, indent=2, sort_keys=True))
            return 0
        require(args.review_record is not None and args.trust_mode is not None,
                "legacy strict collection requires an explicit review record and trust mode")
        with open(args.review_record, encoding="utf-8") as file:
            review = json.load(file)
        validate_review_record(review, args.reviewed_head)
        if args.phase == "before":
            require(args.before is None, "--before is only valid after merge")
            proof = collect(args.pr, args.reviewed_head, args.run, trust_mode=args.trust_mode)
            proof["review_record"] = review
        else:
            require(args.before is not None, "--before is required after merge")
            with open(args.before, encoding="utf-8") as file:
                before = json.load(file)
            verify_candidate(before)
            proof = collect(args.pr, args.reviewed_head, args.run,
                            candidate_sha=before["candidate"], after_merge=True, trust_mode=args.trust_mode)
            proof["candidate"]["review_record"] = review
            require(proof["candidate"] == before, "pre-merge evidence differs from live GitHub evidence")
        print(json.dumps(proof, indent=2, sort_keys=True))
        return 0
    except (AttestationError, KeyError, TypeError, ValueError, OSError) as exc:
        print(f"attestation failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
