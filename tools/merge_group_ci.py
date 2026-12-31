"""Fail-closed native GitHub merge-group binding for the WELL-571 TEST pilot.

This is distinct from a PR integration-pair receipt.  No queue is enabled by
this module, and main is intentionally ineligible pending cutover approval and
actual pilot evidence. Provider entry/commit shape must be corroborated, not
inferred from a PR number embedded in a queue ref.
"""
from __future__ import annotations

import json
import re
import subprocess
from datetime import datetime
from urllib.parse import quote

from tools import ci_attestation, merge_group_policy as policy, newyou_attest

REPO = newyou_attest.REPOSITORY
REPO_ID = newyou_attest.REPOSITORY_ID
PILOT = "well-571-merge-queue-pilot"
KIND = "merge-group-pair-v2"
SCOPE = "newyou-merge-queue-pilot-scope/v2"
SCOPE_PREFIX = "newyou-merge-queue-pilot-scope/"
SHA = re.compile(r"[0-9a-f]{40}")
UUID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
PILOT_PATH = re.compile(r"test/new_you/merge_queue_pilot_[a-z0-9]+_test\.exs")
MAX_PREFIX = 2
# Actual isolated native queue readback: GraphQL times are seconds; the REST
# ruleset uses explicitly named minutes. Preserve the exact intended duration.
CONFIG = {
    "checkResponseTimeout": 2700, "maximumEntriesToBuild": 2,
    "maximumEntriesToMerge": 1, "minimumEntriesToMerge": 1,
    "minimumEntriesToMergeWaitTime": 60, "mergeMethod": "MERGE",
    "mergingStrategy": "ALLGREEN",
}
REST_CONFIG = policy.REST_CONFIG
MEMBER_FIELDS = {
    "entry_id", "position", "pr", "source_head", "source_ref", "source_tree",
    "base", "candidate", "tree", "author", "approval_review", "scope_review",
    "plane_decision", "path", "blob", "scope_sha256",
}
BINDING_FIELDS = {
    "kind", "event", "repository", "repository_id", "head_repository_id",
    "sha", "head", "tree", "base", "event_base", "base_ref", "group_ref",
    "run", "attempt", "queue_id", "entries", "policy",
}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def same_json(a, b):
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)


def valid_sha(value):
    return isinstance(value, str) and SHA.fullmatch(value) is not None


def valid_uuid(value):
    return isinstance(value, str) and UUID.fullmatch(value) is not None


def positive(value):
    return type(value) is int and value > 0


def text(value):
    return isinstance(value, str) and bool(value)


def ref_name(value):
    return (text(value) and re.fullmatch(r"[A-Za-z0-9._/-]+", value)
            and not any(part in ("", ".", "..") or part.endswith(".lock") or part.startswith(".")
                        for part in value.split("/"))
            and ".." not in value and not value.endswith(".")
            and "@{" not in value)


def pilot_group_ref(value):
    prefix = f"refs/heads/gh-readonly-queue/{PILOT}/"
    return (text(value) and value.startswith(prefix)
            and ref_name(value[len("refs/heads/"):]))


def checkout_commit(sha):
    """Actual immutable checkout object, not user-controlled event metadata."""
    output = subprocess.check_output(
        ["git", "show", "-s", "--format=%H%n%T%n%P", sha], text=True, timeout=30
    ).splitlines()
    commit, tree, parents = output
    require(commit == sha, "wrong merge-group commit object")
    return commit, tree, parents.split()


def event_identity(payload, env, checked):
    """Only the genuine checks-requested event and named pilot may bind."""
    group = payload.get("merge_group")
    repository = payload.get("repository")
    require(env.get("GITHUB_ACTIONS") == "true" and env.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and env.get("GITHUB_EVENT_NAME") == "merge_group"
            and payload.get("action") == "checks_requested"
            and "pull_request" not in payload and isinstance(group, dict)
            and isinstance(repository, dict), "not a genuine GitHub-hosted merge-group event")
    require(env.get("GITHUB_REPOSITORY") == repository.get("full_name") == REPO
            and type(repository.get("id")) is int and repository["id"] == REPO_ID
            and env.get("GITHUB_REPOSITORY_ID") == str(REPO_ID), "wrong queue repository")
    sha, tree, parents = checked
    require(valid_sha(sha) and valid_sha(tree) and len(parents) == 2
            and all(valid_sha(p) for p in parents) and len(set(parents)) == 2,
            "queue pilot requires an actual two-parent merge commit")
    commit = group.get("head_commit")
    require(isinstance(commit, dict) and sha == group.get("head_sha") == commit.get("id")
            == env.get("GITHUB_SHA") and tree == commit.get("tree_id"),
            "merge-group checkout/event head or tree differs")
    require(group.get("base_ref") == f"refs/heads/{PILOT}"
            and group.get("base_sha") == parents[0]
            and pilot_group_ref(group.get("head_ref"))
            and group["head_ref"] == env.get("GITHUB_REF"),
            "unknown pilot target, group ref or actual parent")
    run, attempt = int(env["GITHUB_RUN_ID"]), int(env["GITHUB_RUN_ATTEMPT"])
    require(run > 0 and attempt > 0, "invalid native run or attempt")
    return {"kind": KIND, "event": "merge_group", "repository": REPO,
            "repository_id": REPO_ID, "head_repository_id": REPO_ID,
            "sha": sha, "head": sha, "tree": tree, "event_base": parents[0],
            "base_ref": PILOT, "group_ref": group["head_ref"], "run": run, "attempt": attempt}


def merge_spine(root, checked, read_commit):
    """Recover bounded ordered merge ancestry from actual commit objects."""
    require(valid_sha(root), "missing live pilot base")
    backwards = []
    sha, tree, parents = checked
    while sha != root:
        require(len(backwards) < MAX_PREFIX and valid_sha(sha) and valid_sha(tree)
                and len(parents) == 2 and all(valid_sha(p) for p in parents)
                and len(set(parents)) == 2, "unknown, non-merge or oversized queue ancestry")
        backwards.append({"candidate": sha, "tree": tree, "base": parents[0],
                          "source_head": parents[1]})
        if parents[0] == root:
            break
        sha, tree, parents = read_commit(parents[0])
        require(sha == backwards[-1]["base"], "queue ancestry object differs")
    require(backwards and backwards[-1]["base"] == root, "queue does not descend from live pilot")
    return list(reversed(backwards))


def queue_entries(queue):
    """Require complete, unambiguous provider metadata; no inferred membership."""
    require(isinstance(queue, dict) and text(queue.get("id"))
            and same_json(queue.get("configuration"), CONFIG), "wrong/missing pilot queue configuration")
    connection = queue.get("entries", {})
    rows = connection.get("nodes")
    require(isinstance(rows, list) and type(connection.get("totalCount")) is int
            and connection["totalCount"] == len(rows)
            and connection.get("pageInfo", {}).get("hasNextPage") is False
            and rows and all(isinstance(row, dict) for row in rows),
            "incomplete, empty or paginated merge queue")
    require(all(text(row.get("id")) and type(row.get("position")) is int
                and row["position"] >= 0 for row in rows)
            and len({row["id"] for row in rows}) == len(rows), "invalid/duplicate queue entry")
    ordered = sorted(rows, key=lambda row: row["position"])
    positions = [row["position"] for row in ordered]
    require(positions[0] in (0, 1) and positions == list(range(positions[0], positions[0] + len(rows))),
            "unknown/ambiguous native queue order")
    return ordered


def membership_entries(queue, allow_empty=False):
    """Complete native membership only; do not fabricate a denied config field.

    Empty current inventory is a valid observation, never proof of populated
    entry fields. Nullable commits can occur before allocation; all bound
    group members independently require exact non-null member_row evidence.
    """
    require(isinstance(queue,dict) and set(queue)=={"id","entries"} and text(queue["id"]),
            "wrong typed native membership-only queue")
    connection=queue["entries"]
    require(isinstance(connection,dict) and set(connection)=={"totalCount","pageInfo","nodes"}
            and isinstance(connection["pageInfo"],dict) and set(connection["pageInfo"])=={"hasNextPage"}
            and connection["pageInfo"]["hasNextPage"] is False,
            "incomplete or mixed native membership connection")
    rows=connection["nodes"]
    require(isinstance(rows,list) and type(connection["totalCount"]) is int
            and connection["totalCount"]==len(rows)<=50 and (allow_empty or bool(rows)),
            "native membership inventory not complete")
    for row in rows:
        require(isinstance(row,dict) and set(row)=={"id","position","state","baseCommit","headCommit","pullRequest"}
                and text(row["id"]) and type(row["position"]) is int and row["position"]>=0
                and text(row["state"]), "native membership row missing fields")
        for key in ("baseCommit","headCommit"):
            require(row[key] is None or (isinstance(row[key],dict) and set(row[key])=={"oid"}
                                         and valid_sha(row[key]["oid"])),
                    "invalid native membership candidate tuple")
        pr=row["pullRequest"]
        require(isinstance(pr,dict) and set(pr)=={"number","isDraft","isInMergeQueue","reviewDecision",
                                                "headRefOid","headRefName","baseRefName","mergeQueueEntry"}
                and positive(pr["number"]) and type(pr["isDraft"]) is bool and type(pr["isInMergeQueue"]) is bool
                and (pr["reviewDecision"] is None or text(pr["reviewDecision"]))
                and valid_sha(pr["headRefOid"]) and ref_name(pr["headRefName"]) and pr["baseRefName"]==PILOT
                and (pr["mergeQueueEntry"] is None or
                     (isinstance(pr["mergeQueueEntry"],dict) and set(pr["mergeQueueEntry"])=={"id"}
                      and text(pr["mergeQueueEntry"]["id"]))),
                "native membership PR fields incomplete")
    require(len({row["id"] for row in rows})==len(rows)
            and len({row["pullRequest"]["number"] for row in rows})==len(rows),
            "duplicate native membership identity")
    ordered=sorted(rows,key=lambda row:row["position"])
    positions=[row["position"] for row in ordered]
    require(not positions or (positions[0] in (0,1)
            and positions==list(range(positions[0],positions[0]+len(rows)))),
            "native membership order differs")
    return ordered


def member_row(row, node):
    """A provider entry must corroborate this exact candidate and its PR source."""
    pr = row.get("pullRequest")
    require(isinstance(pr, dict) and positive(pr.get("number"))
            and pr.get("isDraft") is False and pr.get("isInMergeQueue") is True
            and pr.get("reviewDecision") == "APPROVED"
            and (pr.get("mergeQueueEntry") or {}).get("id") == row["id"]
            and pr.get("baseRefName") == PILOT and ref_name(pr.get("headRefName"))
            and pr.get("headRefOid") == node["source_head"]
            and row.get("state") in ("AWAITING_CHECKS", "MERGEABLE")
            and (row.get("baseCommit") or {}).get("oid") == node["base"]
            and (row.get("headCommit") or {}).get("oid") == node["candidate"],
            "native queue entry does not corroborate the exact approved member/parent/group commit")
    return pr


def no_hold(pr):
    strings = [pr.get("title"), pr.get("body") or ""]
    labels = pr.get("labels")
    require(isinstance(labels, list) and all(isinstance(row, dict)
                and isinstance(row.get("name"), str) for row in labels), "unknown PR labels")
    strings.extend(row["name"] for row in labels)
    require(all(isinstance(value, str) and not re.search(
        r"\b(?:do[\s_-]+not[\s_-]+merge|dnm)\b", value, re.IGNORECASE)
        for value in strings), "a held queue PR is ineligible")


def path_blob(revision, path):
    row = subprocess.check_output(["git", "ls-tree", "-z", revision, "--", path], timeout=30)
    match = re.fullmatch(rb"100644 blob ([0-9a-f]{40})\t" + re.escape(path.encode()) + b"\x00", row)
    require(match is not None, "pilot file is not a regular tracked exact blob")
    return match[1].decode()


def pilot_change(node):
    """Only one new inert TEST file per pilot member, never a policy/product edit."""
    raw = subprocess.check_output(
        ["git", "diff", "--no-renames", "--name-status", "-z", node["base"], node["candidate"]],
        timeout=30,
    ).split(b"\0")
    require(len(raw) == 3 and raw[0] == b"A" and not raw[-1], "pilot member must add one TEST file")
    path = raw[1].decode("utf-8")
    require(PILOT_PATH.fullmatch(path) is not None, "pilot path outside restricted synthetic TEST scope")
    blob = path_blob(node["candidate"], path)
    require(path_blob(node["source_head"], path) == blob, "merged pilot file differs from signed source")
    return path, blob


def strict_json(value):
    def unique(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "duplicate scope evidence key")
        return result
    return json.loads(value, object_pairs_hook=unique)


def source_files(pr, provider, path, blob):
    files = provider.files(pr["number"])
    require(type(pr.get("changed_files")) is int and pr["changed_files"] == 1
            and isinstance(files, list) and len(files) == 1 and isinstance(files[0], dict)
            and files[0].get("filename") == path and files[0].get("status") == "added"
            and files[0].get("sha") == blob and "previous_filename" not in files[0],
            "source PR is not the same single approved pilot addition")


def exact_group_run(record, sha):
    return (isinstance(record, dict) and valid_sha(sha)
            and positive(record.get("id")) and positive(record.get("run_attempt"))
            and record.get("event") == "merge_group" and record.get("head_sha") == sha
            and text(record.get("path")) and record["path"].split("@")[0] == ".github/workflows/foundation-integrity.yml"
            and positive(record.get("workflow_id")) and positive(record.get("check_suite_id"))
            and record.get("repository", {}).get("id") == REPO_ID
            and record.get("head_repository", {}).get("id") == REPO_ID)


def provider_time(raw):
    require(text(raw), "missing native run time")
    value = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    require(value.tzinfo is not None, "missing native run timezone")
    return value


ACTIVE_RUN_STATES = frozenset(("queued", "in_progress"))
ROUTE_JOB = "Route CI lanes"
FOUNDATION_JOB = "Foundation Integrity"


def verify_active_phase(record, observation=None, required_job=None):
    """Queued aggregate state never proves execution: require an actual active job.

    This is native merge_group lifecycle evidence only, not application coverage
    or queue authority. A terminal/cancelled/wrong run can never borrow it.
    """
    require(isinstance(record, dict) and exact_group_run(record, record.get("head_sha"))
            and text(record.get("head_branch"))
            and pilot_group_ref("refs/heads/" + record["head_branch"])
            and positive(record.get("run_attempt"))
            and record.get("status") in ACTIVE_RUN_STATES
            and "conclusion" in record and record["conclusion"] is None,
            "actual native run is not in an eligible active phase")
    if record["status"] == "in_progress" and required_job is None and observation is None:
        return
    require(isinstance(observation, dict) and set(observation) == {"job", "check"},
            "active native run requires an authenticated assigned job")
    job, check = observation["job"], observation["check"]
    require(isinstance(job, dict) and isinstance(check, dict)
            and positive(job.get("id")) and text(job.get("name"))
            and (required_job is None or job["name"] == required_job)
            and type(job.get("run_id")) is int and type(job.get("run_attempt")) is int
            and job["run_id"] == record["id"] and job["run_attempt"] == record["run_attempt"]
            and job.get("head_sha") == record["head_sha"]
            and job.get("status") == "in_progress" and "conclusion" in job and job["conclusion"] is None
            and job.get("completed_at") is None and job.get("runner_group_name") == "GitHub Actions"
            and text(job.get("runner_name")) and job.get("labels") == ["ubuntu-latest"]
            and type(check.get("id")) is int and check["id"] == job["id"] and check.get("name") == job["name"]
            and check.get("head_sha") == record["head_sha"] and check.get("status") == "in_progress"
            and "conclusion" in check and check["conclusion"] is None and check.get("completed_at") is None
            and isinstance(check.get("app"), dict) and check["app"].get("id") == 15368
            and isinstance(check.get("check_suite"), dict) and check["check_suite"].get("id") == record["check_suite_id"]
            and provider_time(job.get("started_at")) == provider_time(check.get("started_at"))
            and provider_time(record.get("run_started_at")) <= provider_time(job.get("started_at")),
            "native active job or authentic Actions check differs from exact run/attempt")


def active_job_observation(record, provider, required_job=None):
    """Read complete exact attempt jobs and corroborate the named active job."""
    require(isinstance(record, dict) and exact_group_run(record, record.get("head_sha"))
            and text(record.get("head_branch"))
            and pilot_group_ref("refs/heads/" + record["head_branch"])
            and positive(record.get("run_attempt"))
            and record.get("status") in ACTIVE_RUN_STATES
            and "conclusion" in record and record["conclusion"] is None,
            "actual native run is not in an eligible active phase")
    if record["status"] == "in_progress" and required_job is None:
        return None
    response = provider.active_jobs(record["id"], record["run_attempt"])
    rows = response.get("jobs") if isinstance(response, dict) else None
    require(isinstance(rows, list) and type(response.get("total_count")) is int
            and 0 < response["total_count"] == len(rows) <= 100
            and all(isinstance(row, dict) and positive(row.get("id")) and text(row.get("name"))
                    and type(row.get("run_id")) is int and type(row.get("run_attempt")) is int
                    and row["run_id"] == record["id"]
                    and row["run_attempt"] == record["run_attempt"]
                    and row.get("head_sha") == record["head_sha"] for row in rows)
            and len({row["id"] for row in rows}) == len(rows)
            and len({row["name"] for row in rows}) == len(rows),
            "native exact attempt job inventory is incomplete or mixed")
    active = [row for row in rows if row.get("status") == "in_progress"
              and (required_job is None or row["name"] == required_job)]
    require(active and (required_job is None or len(active) == 1),
            "native aggregate active status lacks the required assigned job")
    # A malformed active candidate is a hard hold, not a fallback to another
    # unchecked job. All active rows have exact run/attempt/head above.
    job = sorted(active, key=lambda row: row["id"])[0]
    observed = {"job": job, "check": provider.active_job_check(job["id"])}
    verify_active_phase(record, observed, required_job)
    return observed


def compatible_active_runs(record, latest, provider, required_job=None):
    """Only queued/in_progress may differ, and only with active job evidence."""
    fields = ("id", "run_attempt", "head_sha", "head_branch", "event", "path", "workflow_id",
              "check_suite_id", "run_started_at", "created_at")
    require(all(same_json(record.get(k), latest.get(k)) for k in fields),
            "native run immutable identity changed")
    probe = latest if latest.get("status") == "queued" else record
    observed = active_job_observation(probe, provider, required_job)
    verify_active_phase(record, observed, required_job)
    verify_active_phase(latest, observed, required_job)
    return observed


def run_context(identity, provider, required_job=None):
    """Observe actual current provider attempt; later review cannot predate it."""
    record = provider.run(identity["run"])
    require(exact_group_run(record, identity["sha"])
            and record["id"] == identity["run"] and record["run_attempt"] == identity["attempt"]
            and record.get("head_branch") == identity["group_ref"].removeprefix("refs/heads/")
            and record.get("status") in ACTIVE_RUN_STATES and record.get("conclusion") is None,
            "current actual native group run/attempt differs")
    listing = provider.runs(identity["sha"])
    rows = listing.get("workflow_runs")
    require(isinstance(rows, list) and rows and type(listing.get("total_count")) is int
            and listing["total_count"] == len(rows) <= 100
            and all(exact_group_run(row, identity["sha"]) for row in rows)
            and len({row["id"] for row in rows}) == len(rows)
            and all(provider_time(row.get("created_at")) <= provider_time(rows[0].get("created_at"))
                    for row in rows),
            "native group run is superseded or latest-run evidence incomplete")
    compatible_active_runs(record, rows[0], provider, required_job)
    return provider_time(record.get("run_started_at"))


def scope_review_with_policy(pr, reviews, node, path, blob, approval, start, public_policy,
                             expected_scope, verifier):
    counterpart = newyou_attest.counterpart(pr["user"])
    require(counterpart == newyou_attest.FOUNDER_LOGIN,
            "pilot scope must be the independent authenticated founder administrator")
    eligible = [r for r in reviews if r.get("user", {}).get("login") == counterpart
                and r.get("user", {}).get("id") == newyou_attest.PR_ACCOUNTS[counterpart]
                and isinstance(r.get("body"), str) and SCOPE_PREFIX in r["body"]]
    require(eligible and all(positive(r.get("id")) for r in eligible), "pilot scope review absent")
    review = max(eligible, key=lambda r: r["id"])
    require(review.get("state") == "COMMENTED" and review.get("commit_id") == node["source_head"]
            and text(review.get("submitted_at")) and text(approval.get("submitted_at"))
            and review["id"] < approval["id"]
            and review.get("html_url") == f"https://github.com/{REPO}/pull/{pr['number']}#pullrequestreview-{review['id']}",
            "pilot scope review must precede the current exact counterpart approval")
    scope_time = datetime.fromisoformat(review["submitted_at"].replace("Z", "+00:00"))
    approval_time = datetime.fromisoformat(approval["submitted_at"].replace("Z", "+00:00"))
    require(scope_time.tzinfo is not None and approval_time.tzinfo is not None
            and scope_time <= approval_time <= start,
            "scope review and approval must precede the actual group run")
    require(not any(r.get("user", {}).get("id") == newyou_attest.PR_ACCOUNTS[counterpart]
                    and r["id"] > review["id"]
                    and (r.get("state") in ("CHANGES_REQUESTED", "DISMISSED")
                         or SCOPE_PREFIX in (r.get("body") or "")) for r in reviews),
            "newer scope or hold supersedes member")
    record = strict_json(review["body"])
    require(isinstance(record, dict) and valid_uuid(record.get("plane_decision")),
            "missing owner-authorized pilot Plane decision")
    certified = verifier(record.get("policy"), public_policy)
    require(all(provider_time(certified[k]["updated_at"]) <= scope_time for k in ("main", "pilot")),
            "admin scope predates the current provider policy revision")
    expected = {"schema": expected_scope, "ticket": "WELL-571", "plane_decision": record["plane_decision"],
                "decision": "eligible", "local_required": False, "manual_required": False,
                "rights_required": False, "hold": False, "pr": pr["number"],
                "head": node["source_head"], "base_ref": PILOT, "path": path, "blob": blob,
                "policy": certified}
    require(same_json(record, expected), "pilot eligibility scope is not exact or asks to waive another gate")
    return review["id"], record["plane_decision"], policy.digest(record), certified


def scope_review(pr, reviews, node, path, blob, approval, start, public_policy):
    return scope_review_with_policy(pr, reviews, node, path, blob, approval, start, public_policy,
                                    SCOPE, policy.verify_policy)


def member_evidence_with_policy(node, row, provider, start, public_policy, expected_scope, verifier,
                                change=pilot_change, commit_tree=checkout_commit):
    queued = member_row(row, node)
    found, certified = source_member_evidence(node, queued["number"], queued["headRefName"], provider,
                                                start, public_policy, expected_scope, verifier, change, commit_tree)
    return {**found, "entry_id": row["id"], "position": row["position"]}, certified


def source_member_evidence(node, number, source_ref, provider, start, public_policy, expected_scope, verifier,
                           change=pilot_change, commit_tree=checkout_commit):
    """Independent source/REST proof; does not assert queue membership.

    The private App authenticates entry/order. A hosted observer can verify
    these exact independently accessible source facts without synthesizing a
    GraphQL queue entry or treating a source PR as membership evidence.
    """
    pr = provider.pr(number)
    source, base = pr["head"], pr["base"]
    require(pr.get("number") == number and pr.get("state") == "open"
            and pr.get("draft") is False and pr.get("merged") is False
            and source.get("sha") == node["source_head"] and source.get("ref") == source_ref
            and base.get("ref") == PILOT, "live pilot PR identity/head/target differs")
    for repo in (source["repo"], base["repo"]):
        require(repo.get("id") == REPO_ID and repo.get("full_name") == REPO, "fork or wrong PR repository")
    no_hold(pr)
    author = newyou_attest.pr_account(pr["user"])
    require(author == newyou_attest.AGENT_LOGIN, "isolated pilot source must be independently founder-reviewed JC-Agents")
    signed = provider.commit(node["source_head"])
    source_tree = commit_tree(node["source_head"])[1]
    verification = signed.get("commit", {}).get("verification", {})
    require(signed.get("sha") == node["source_head"] and valid_sha(source_tree)
            and signed.get("commit", {}).get("tree", {}).get("sha") == source_tree
            and newyou_attest.pr_account(signed.get("committer", {})) == author
            and verification.get("verified") is True and verification.get("reason") == "valid",
            "source head is not signed by the authenticated PR author")
    require(provider.ref("heads/" + source["ref"]) == node["source_head"]
            and provider.ref(f"pull/{pr['number']}/head") == node["source_head"],
            "pilot PR source references moved")
    reviews = provider.reviews(pr["number"])
    approval = ci_attestation.verify_native_review(pr, reviews)
    path, blob = change(node)
    source_files(pr, provider, path, blob)
    scope, plane, scope_sha, certified = scope_review_with_policy(
        pr, reviews, node, path, blob, approval, start, public_policy, expected_scope, verifier)
    return {**node, "pr": pr["number"],
            "source_ref": source["ref"], "source_tree": source_tree, "author": author,
            "approval_review": approval["id"], "scope_review": scope, "plane_decision": plane,
            "path": path, "blob": blob, "scope_sha256": scope_sha}, certified


def member_evidence(node, row, provider, start, public_policy, change=pilot_change, commit_tree=checkout_commit):
    return member_evidence_with_policy(node, row, provider, start, public_policy, SCOPE,
                                       policy.verify_policy, change, commit_tree)


def validate_binding_with_policy(binding, expected_kind, validator):
    require(isinstance(binding, dict) and set(binding) == BINDING_FIELDS
            and binding["kind"] == expected_kind and binding["event"] == "merge_group"
            and binding["repository"] == REPO
            and type(binding["repository_id"]) is int and binding["repository_id"] == REPO_ID
            and type(binding["head_repository_id"]) is int and binding["head_repository_id"] == REPO_ID
            and binding["base_ref"] == PILOT and pilot_group_ref(binding["group_ref"])
            and all(valid_sha(binding[k]) for k in ("sha", "head", "tree", "base", "event_base"))
            and binding["sha"] == binding["head"] and positive(binding["run"])
            and positive(binding["attempt"]) and text(binding["queue_id"]),
            "invalid merge-group binding")
    validator(binding["policy"])
    require(binding["policy"]["queue_id"] == binding["queue_id"], "policy witness queue differs")
    rows = binding["entries"]
    require(isinstance(rows, list) and 1 <= len(rows) <= MAX_PREFIX
            and all(isinstance(row, dict) and set(row) == MEMBER_FIELDS for row in rows),
            "invalid bounded merge-group member set")
    prior = binding["base"]
    for row in rows:
        require(all(valid_sha(row[k]) for k in ("base", "candidate", "tree", "source_head", "source_tree", "blob"))
                and row["base"] == prior and row["source_head"] != prior
                and row["candidate"] not in (prior, row["source_head"])
                and positive(row["pr"]) and text(row["entry_id"]) and ref_name(row["source_ref"])
                and type(row["position"]) is int and row["position"] >= 0
                and row["author"] == newyou_attest.AGENT_LOGIN
                and positive(row["scope_review"]) and positive(row["approval_review"])
                and isinstance(row["scope_sha256"], str) and policy.SHA256.fullmatch(row["scope_sha256"])
                and row["scope_review"] < row["approval_review"] and valid_uuid(row["plane_decision"])
                and isinstance(row["path"], str) and PILOT_PATH.fullmatch(row["path"]),
                "invalid member identity/ordered ancestry/scope")
        prior = row["candidate"]
    require(prior == binding["sha"] and rows[-1]["tree"] == binding["tree"]
            and rows[-1]["base"] == binding["event_base"], "group identity does not bind last member")
    pos = [r["position"] for r in rows]
    require(pos[0] in (0, 1) and pos == list(range(pos[0], pos[0] + len(pos)))
            and all(len({row[k] for row in rows}) == len(rows)
                    for k in ("pr", "entry_id", "candidate", "source_head", "source_ref", "path")),
            "merge-group member order or identity is ambiguous")
    return binding


def validate_binding(binding):
    return validate_binding_with_policy(binding, KIND, policy.validate_policy)


def bind(payload, env, checked, provider, read_commit=checkout_commit, change=pilot_change):
    identity = event_identity(payload, env, checked)
    start = run_context(identity, provider)
    root = provider.ref("heads/" + PILOT)
    require(provider.ref(identity["group_ref"].removeprefix("refs/")) == identity["sha"],
            "live native group reference differs")
    nodes = merge_spine(root, checked, read_commit)
    queue = provider.queue()
    ordered = queue_entries(queue)
    public_policy = provider.rules(queue["id"])
    require(len(ordered) >= len(nodes), "native queue does not contain full ordered group")
    pairs = [member_evidence(node, row, provider, start, public_policy, change, read_commit)
             for node, row in zip(nodes, ordered)]
    certified = pairs[0][1]
    require(all(same_json(witness, certified) for _, witness in pairs),
            "pilot members have mixed admin policy scope witnesses")
    binding = validate_binding({**identity, "base": root, "queue_id": queue["id"],
                                "entries": [row for row, _ in pairs], "policy": certified})
    recheck(binding, provider, read_commit, change)
    return binding


def pinned(payload, env, checked, value):
    """Jobs bind actual checkout/event to the route's exact group receipt."""
    identity = event_identity(payload, env, checked)
    binding = validate_binding(strict_json(value))
    require(same_json({k: binding[k] for k in identity}, identity),
            "checkout/run differs from the exact merge-group receipt")
    return binding


def verify_landed_with_policy(row, provider, start, public_policy, certified, expected_scope, verifier):
    pr = provider.pr(row["pr"])
    require(pr.get("number") == row["pr"] and pr.get("state") == "closed"
            and pr.get("merged") is True and pr.get("merge_commit_sha") == row["candidate"]
            and pr.get("head", {}).get("sha") == row["source_head"]
            and pr.get("head", {}).get("ref") == row["source_ref"]
            and pr.get("base", {}).get("ref") == PILOT
            and pr.get("draft") is False
            and all(side.get("repo", {}).get("id") == REPO_ID
                    and side.get("repo", {}).get("full_name") == REPO
                    for side in (pr.get("head", {}), pr.get("base", {})))
            and newyou_attest.pr_account(pr.get("user", {})) == row["author"],
            "advanced pilot base is not the previously bound actually merged member")
    no_hold(pr)
    source_files(pr, provider, row["path"], row["blob"])
    reviews = provider.reviews(row["pr"])
    approval = ci_attestation.verify_native_review(pr, reviews)
    scope, plane, scope_sha, witness = scope_review_with_policy(
        pr, reviews, row, row["path"], row["blob"], approval, start, public_policy, expected_scope, verifier)
    require(approval["id"] == row["approval_review"] and scope == row["scope_review"]
            and plane == row["plane_decision"] and scope_sha == row["scope_sha256"]
            and same_json(witness, certified), "landed prefix review/scope/policy differs")


def verify_landed(row, provider, start, public_policy, certified):
    return verify_landed_with_policy(row, provider, start, public_policy, certified, SCOPE, policy.verify_policy)


def recheck(binding, provider, read_commit=checkout_commit, change=pilot_change):
    """Allow only an exactly landed prefix, never speculative churn/reassociation."""
    validate_binding(binding)
    start = run_context(binding, provider)
    require(provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"],
            "native group reference changed/removed")
    current = provider.ref("heads/" + PILOT)
    entries = binding["entries"]
    roots = [binding["base"], *(row["candidate"] for row in entries[:-1])]
    require(current in roots, "pilot base changed outside bound proper prefix")
    landed = roots.index(current)
    queue = provider.queue()
    require(queue.get("id") == binding["queue_id"], "native queue identity replaced")
    ordered = queue_entries(queue)
    public_policy = provider.rules(queue["id"])
    certified = policy.verify_policy(binding["policy"], public_policy)
    for row in entries[:landed]:
        verify_landed(row, provider, start, public_policy, certified)
    remaining = entries[landed:]
    require(len(ordered) >= len(remaining), "native queue member removed")
    for expected, actual in zip(remaining, ordered):
        node = {key: expected[key] for key in ("candidate", "tree", "base", "source_head")}
        observed, witness = member_evidence(node, actual, provider, start, public_policy, change, read_commit)
        require(same_json(witness, certified), "member admin policy scope changed")
        # Position may shift ONLY because an exact preceding member actually landed.
        require(observed["position"] == expected["position"] - landed,
                "native queue order changed")
        observed["position"] = expected["position"]
        require(same_json(observed, expected), "queue member/source/scope/review changed")
    require(provider.ref("heads/" + PILOT) == current
            and provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"],
            "pilot base/group changed while rechecking")
    require(run_context(binding, provider) == start, "native run changed while rechecking")
    final_queue = provider.queue()
    require(final_queue.get("id") == binding["queue_id"], "native queue identity changed while rechecking")
    final_ordered = queue_entries(final_queue)
    require(len(final_ordered) >= len(remaining), "native queue member removed during final policy read")
    for expected, actual in zip(remaining, final_ordered):
        node = {key: expected[key] for key in ("candidate", "tree", "base", "source_head")}
        pr = member_row(actual, node)
        require(pr["number"] == expected["pr"] and actual["id"] == expected["entry_id"]
                and actual["position"] == expected["position"] - landed,
                "native queue membership changed during final policy read")
    policy.verify_policy(certified, provider.rules(final_queue["id"]))
    require(provider.ref("heads/" + PILOT) == current
            and provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"],
            "pilot base/group changed during final policy read")
    return {"binding": binding, "status": "verified", "current_base": current,
            "landed_prefix": [row["candidate"] for row in entries[:landed]]}


QUEUE_QUERY = """
query($owner:String!, $name:String!, $branch:String!) {
 repository(owner:$owner,name:$name) {
  databaseId nameWithOwner
  mainQueue: mergeQueue(branch:"main") { id }
  mergeQueue(branch:$branch) {
   id
   configuration { checkResponseTimeout maximumEntriesToBuild maximumEntriesToMerge
    minimumEntriesToMerge minimumEntriesToMergeWaitTime mergeMethod mergingStrategy }
   entries(first:50) {
    totalCount pageInfo { hasNextPage }
    nodes {
     id position state baseCommit { oid } headCommit { oid }
     pullRequest { number isDraft isInMergeQueue reviewDecision headRefOid headRefName
      baseRefName mergeQueueEntry { id } }
    }
   }
  }
 }
}
"""


# Restricted App can read complete membership but GitHub denies the
# separate privileged GraphQL configuration field. The founder operator
# independently authenticates full QUEUE_QUERY above; current effective
# REST rules provide the App's live configuration/revision evidence.
MEMBERSHIP_QUERY = """
query($owner:String!, $name:String!, $branch:String!) {
 repository(owner:$owner,name:$name) {
  databaseId nameWithOwner
  mainQueue: mergeQueue(branch:"main") { id }
  mergeQueue(branch:$branch) {
   id
   entries(first:50) {
    totalCount pageInfo { hasNextPage }
    nodes {
     id position state baseCommit { oid } headCommit { oid }
     pullRequest { number isDraft isInMergeQueue reviewDecision headRefOid headRefName
      baseRefName mergeQueueEntry { id } }
    }
   }
  }
 }
}
"""


class GitHub:
    """Read-only live provider facts via the existing workflow token."""

    def api(self, *args):
        return strict_json(subprocess.check_output(["gh", "api", *args], text=True, timeout=45))

    def queue(self):
        value = self.api("graphql", "-f", "query=" + QUEUE_QUERY,
                         "-f", "owner=Carpe-Diem-Media", "-f", "name=NewYou", "-f", "branch=" + PILOT)
        require(not value.get("errors"), "native queue GraphQL evidence unavailable")
        repo = value["data"]["repository"]
        require(repo.get("databaseId") == REPO_ID and repo.get("nameWithOwner") == REPO
                and "mainQueue" in repo and repo["mainQueue"] is None,
                "native queue repository differs or main queue is active")
        return repo["mergeQueue"]

    def ref(self, ref):
        value = self.api(f"repos/{REPO}/git/ref/{quote(ref, safe='/')}")
        require(value.get("ref") == "refs/" + ref and value["object"]["type"] == "commit"
                and valid_sha(value["object"]["sha"]), "wrong live Git ref")
        return value["object"]["sha"]

    def pr(self, number):
        return self.api(f"repos/{REPO}/pulls/{number}")

    def pages(self, path):
        pages = self.api("--paginate", "--slurp", f"repos/{REPO}/{path}")
        require(isinstance(pages, list) and all(isinstance(page, list) for page in pages),
                "incomplete native provider pagination")
        return [row for page in pages for row in page]

    def reviews(self, number):
        return self.pages(f"pulls/{number}/reviews?per_page=100")

    def files(self, number):
        return self.pages(f"pulls/{number}/files?per_page=100")

    def run(self, ident):
        return self.api(f"repos/{REPO}/actions/runs/{ident}")

    def runs(self, group):
        require(valid_sha(group), "invalid group workflow lookup")
        return self.api(f"repos/{REPO}/actions/workflows/foundation-integrity.yml/runs"
                        f"?event=merge_group&head_sha={group}&per_page=100")

    def active_jobs(self, run, attempt):
        require(positive(run) and positive(attempt), "invalid active native attempt selector")
        return self.fresh(f"repos/{REPO}/actions/runs/{run}/attempts/{attempt}/jobs?per_page=100")

    def active_job_check(self, ident):
        require(positive(ident), "invalid native active job check selector")
        return self.fresh(f"repos/{REPO}/check-runs/{ident}")

    def commit(self, sha):
        return self.api(f"repos/{REPO}/commits/{sha}")

    def fresh(self, path):
        return policy.fresh_json(path)

    def rules(self, queue_id):
        """Legacy v2 rule proof, retained only for pure historical controls."""
        return self._rules(queue_id)

    def broker_rules(self, queue_id, app_id):
        """Dual-check pilot protections; no implicit legacy/single-check fallback."""
        return self._rules(queue_id, authority_app_id=app_id)

    def _rules(self, queue_id, authority_app_id=None):
        """Only fresh live visible protections. Admin evidence comes from the exact scope."""
        repo = self.fresh(f"repos/{REPO}")
        main = self.fresh(f"repos/{REPO}/branches/main")
        main_rule = self.fresh(f"repos/{REPO}/rulesets/{policy.MAIN_ID}?includes_parents=true")
        main_effective = self.fresh(f"repos/{REPO}/rules/branches/main")
        pilot = self.fresh(f"repos/{REPO}/branches/{quote(PILOT, safe='')}")
        effective = self.fresh(f"repos/{REPO}/rules/branches/{quote(PILOT, safe='')}")
        require(isinstance(effective, list), "pilot effective rules unavailable")
        queues = [row for row in effective if row.get("type") == "merge_queue"]
        require(len(queues) == 1 and positive(queues[0].get("ruleset_id"))
                and queues[0]["ruleset_id"] != policy.MAIN_ID
                and queues[0].get("ruleset_source") == REPO
                and queues[0].get("ruleset_source_type") == "Repository",
                "pilot queue rule missing or ambiguous")
        configured = self.fresh(f"repos/{REPO}/rulesets/{queues[0]['ruleset_id']}?includes_parents=true")
        require(configured.get("id") == queues[0]["ruleset_id"], "pilot ruleset identity differs")
        capture = policy.capture if authority_app_id is None else policy.capture_broker
        kwargs = {} if authority_app_id is None else {"authority_app_id": authority_app_id}
        observed = capture(repo, main, main_rule, main_effective, pilot, configured,
                           effective, queue_id, **kwargs)
        # Existing reviewed CODEOWNERS must still govern the tested pilot base.
        owners = subprocess.check_output(
            ["git", "show", f"{self.ref('heads/' + PILOT)}:.github/CODEOWNERS"], text=True, timeout=30
        )
        require(owners == newyou_attest.CODEOWNERS, "pilot CODEOWNERS differs from reviewed authority")
        return observed
