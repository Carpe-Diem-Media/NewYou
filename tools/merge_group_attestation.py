"""Read-only native result/ejection proof for the bounded WELL-571 queue pilot.

A real merge-group workflow receipt is not a PR receipt, local verification,
human acceptance, or authority to merge. Never mutate provider state. The
pilot deliberately accepts only the exact synthetic owned target and normal
added ExUnit pilot files. Main continues to use ci_attestation.
"""
from __future__ import annotations

import argparse
import base64
from collections import Counter
import hashlib
import io
import json
import re
import subprocess
import sys
import zipfile

from tools import ci_attestation as native, ci_pair, exunit_ci as ci, newyou_attest as accounts
from tools import merge_group_policy as policy
from tools.hosted_verification import decode, unique_rows, step_passed

REPO, REPO_ID = accounts.REPOSITORY, accounts.REPOSITORY_ID
PILOT = "well-571-merge-queue-pilot"
PREFIX = f"refs/heads/gh-readonly-queue/{PILOT}/"
WORKFLOW = ".github/workflows/foundation-integrity.yml"
PAIR_KIND = "merge-group-pair-v2"
SCOPE_KIND = "newyou-merge-queue-pilot-scope/v2"
SCOPE_PREFIX = "newyou-merge-queue-pilot-scope/"
RESULT_KIND = "newyou-merge-queue-pilot-result/v2"
GITHUB_ACTIONS_APP = 15368
MAX_ZIP = 8 * 1024 * 1024
SHA = re.compile(r"[0-9a-f]{40}")
DIGEST = re.compile(r"[0-9a-f]{64}")
PILOT_FILE = re.compile(r"test/new_you/merge_queue_pilot_[a-z0-9]+_test\.exs")
UUID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
QUEUE = {
    "merge_method": "MERGE", "grouping_strategy": "ALLGREEN", "max_entries_to_build": 2,
    "min_entries_to_merge": 1, "max_entries_to_merge": 1,
    "min_entries_to_merge_wait_minutes": 1, "check_response_timeout_minutes": 45,
}
# GraphQL's actual pilot readback reports seconds, while QUEUE uses REST
# minutes. The one-minute wait and 45-minute check window are unchanged.
GRAPH_CONFIG = {
    "mergeMethod": "MERGE", "mergingStrategy": "ALLGREEN", "maximumEntriesToBuild": 2,
    "minimumEntriesToMerge": 1, "maximumEntriesToMerge": 1,
    "minimumEntriesToMergeWaitTime": 60, "checkResponseTimeout": 2700,
}
PAIR_FIELDS = frozenset("""kind event repository repository_id head_repository_id sha head tree base
    event_base base_ref group_ref run attempt queue_id policy entries""".split())
ENTRY_FIELDS = frozenset("""entry_id position pr source_head source_ref source_tree base candidate tree
    author approval_review scope_review scope_sha256 plane_decision path blob""".split())
ROUTE = "Route CI lanes"
FOUNDATION = "Foundation Integrity"
PLAN = ci.CAPACITY + "Discover application tests"
COVERAGE = ci.CAPACITY + "Verify application coverage"
STUDIO = ci.CAPACITY + ci.STUDIO_JOB
ROUTE_UPLOAD = "Preserve exact queue binding"
FINAL_UPLOAD = "Preserve verified queue integration"
SKIPS = {"Hex security audit", ci.CAPACITY + "mix check.deep"}
SUCCESS_JOBS = {
    ROUTE, "Foundation Smoke", FOUNDATION, PLAN, COVERAGE, STUDIO,
    *(ci.CAPACITY + name for name in (
        "Static application checks", "DEV environment exclusion", "PROD environment exclusion",
        "Integrated workload proof", *ci.PAYSTACK_JOBS.values(),
        *(f"Test shard {i}" for i in range(1, ci.SHARDS + 1)),
    )),
}
QUERY_QUEUE = """query($pr: Int!) {
  repository(owner:"Carpe-Diem-Media",name:"NewYou") {
    databaseId nameWithOwner
    mainQueue: mergeQueue(branch:"main") { id }
    pilotQueue: mergeQueue(branch:"well-571-merge-queue-pilot") {
      id configuration { mergeMethod mergingStrategy maximumEntriesToBuild
        minimumEntriesToMerge maximumEntriesToMerge minimumEntriesToMergeWaitTime
        checkResponseTimeout }
      entries(first: 100) { totalCount pageInfo { hasNextPage }
        nodes { id position baseCommit { oid } headCommit { oid }
          pullRequest { number headRefOid baseRefName } } }
    }
    pullRequest(number: $pr) {
      number headRefOid baseRefName isDraft state isInMergeQueue mergeQueueEntry { id }
      timelineItems(last:100,itemTypes:[ADDED_TO_MERGE_QUEUE_EVENT,REMOVED_FROM_MERGE_QUEUE_EVENT]) {
        pageInfo { hasPreviousPage } nodes {
          __typename
          ... on AddedToMergeQueueEvent { id createdAt mergeQueue { id } pullRequest { number } }
          ... on RemovedFromMergeQueueEvent { id createdAt beforeCommit { oid } reason
            mergeQueue { id } pullRequest { number } }
        }
      }
    }
  }
}"""


class GateError(ValueError):
    pass


def require(value, reason):
    if not value:
        raise GateError(reason)


def oid(value):
    return isinstance(value, str) and SHA.fullmatch(value) is not None


def integer(value):
    return type(value) is int and value > 0


def nonempty(value):
    return isinstance(value, str) and 0 < len(value) <= 256


def same(actual, expected):
    return ci_pair.same_json(actual, expected)


def timestamp(value):
    parsed = ci.timestamp(value)
    require(parsed is not None, "missing or invalid provider timestamp")
    return parsed


def ref_name(value):
    return (nonempty(value) and re.fullmatch(r"[A-Za-z0-9._/-]+", value)
            and not any(part in ("", ".", "..") or part.endswith(".lock") or part.startswith(".")
                        for part in value.split("/"))
            and ".." not in value and not value.endswith("."))


def no_hold(pr):
    labels = pr.get("labels")
    require(isinstance(labels, list) and all(isinstance(x, dict) and isinstance(x.get("name"), str)
                                             for x in labels), "unknown pilot PR label disposition")
    texts = [pr.get("title"), pr.get("body") or "", *(row["name"] for row in labels)]
    require(all(isinstance(text, str) and not re.search(r"\b(?:do[\s_-]+not[\s_-]+merge|dnm)\b",
                                                        text, re.IGNORECASE) for text in texts),
            "member PR remains held")


def member_binding(value):
    require(isinstance(value, dict) and set(value) == ENTRY_FIELDS, "invalid member binding shape")
    require(all(oid(value[k]) for k in ("source_head", "source_tree", "base", "candidate", "tree", "blob"))
            and all(integer(value[k]) for k in ("pr", "approval_review", "scope_review"))
            and type(value["position"]) is int and value["position"] >= 0
            and nonempty(value["entry_id"]) and ref_name(value["source_ref"])
            and value["scope_review"] < value["approval_review"]
            and value["candidate"] not in (value["base"], value["source_head"])
            and value["source_head"] != value["base"]
            and value["author"] == accounts.AGENT_LOGIN
            and isinstance(value["scope_sha256"], str) and DIGEST.fullmatch(value["scope_sha256"])
            and isinstance(value["plane_decision"], str) and UUID.fullmatch(value["plane_decision"])
            and isinstance(value["path"], str) and PILOT_FILE.fullmatch(value["path"]),
            "invalid pilot member identity")


def binding(value, run, group):
    require(isinstance(value, dict) and set(value) == PAIR_FIELDS, "not exact group binding schema")
    require(value["kind"] == PAIR_KIND and value["event"] == "merge_group"
            and value["repository"] == REPO and type(value["repository_id"]) is int
            and value["repository_id"] == value["head_repository_id"] == REPO_ID
            and value["base_ref"] == PILOT and value["sha"] == value["head"] == group
            and type(value["run"]) is int and value["run"] == run and integer(value["attempt"])
            and all(oid(value[k]) for k in ("sha", "head", "tree", "base", "event_base"))
            and isinstance(value["group_ref"], str) and value["group_ref"].startswith(PREFIX)
            and len(value["group_ref"]) > len(PREFIX)
            and nonempty(value["queue_id"]), "wrong repository, pilot, run or group identity")
    policy.validate_policy(value["policy"])
    require(value["policy"]["queue_id"] == value["queue_id"], "group policy queue identity differs")
    entries = value["entries"]
    require(isinstance(entries, list) and 1 <= len(entries) <= 2, "pilot bounds exceeded")
    for i, entry in enumerate(entries):
        member_binding(entry)
        require(entry["base"] == (value["base"] if i == 0 else entries[i - 1]["candidate"]),
                "group is not an exact ordered merge spine")
        require(entry["position"] == entries[0]["position"] + i, "noncontiguous group positions")
    require(entries[0]["position"] in (0, 1), "unknown initial queue position")
    for key in ("entry_id", "pr", "source_head", "source_ref", "candidate", "path"):
        require(len({row[key] for row in entries}) == len(entries), "duplicate group member")
    require(entries[-1]["candidate"] == group and entries[-1]["tree"] == value["tree"]
            and entries[-1]["base"] == value["event_base"], "group tail differs from bound checkout")
    return value


def final_receipt(value, pair):
    require(isinstance(value, dict) and set(value) == {"binding", "status", "current_base", "landed_prefix"}
            and value["status"] == "verified" and same(value["binding"], pair),
            "invalid final group witness")
    prefix = value["landed_prefix"]
    expected = [r["candidate"] for r in pair["entries"][:-1]]
    require(isinstance(prefix, list) and prefix == expected[:len(prefix)]
            and value["current_base"] == (prefix[-1] if prefix else pair["base"]),
            "final group witness has an invalid landed prefix")
    return value


class GitHub:
    """Only authenticated GET and a fixed GraphQL query; no state mutations."""

    @staticmethod
    def raw(*args, timeout=60):
        try:
            return subprocess.run(["gh", "api", *args], check=True, capture_output=True,
                                  timeout=timeout).stdout
        except (OSError, subprocess.SubprocessError) as error:
            raise GateError("provider evidence unavailable") from error

    def api(self, path):
        return decode(self.raw(path))

    def get(self, path):
        return self.api(f"repos/{REPO}/{path}" if path else f"repos/{REPO}")

    def fresh(self, path):
        # Authentication and fresh private HTTP response metadata are checked
        # centrally; never substitute an anonymous cached public observation.
        return policy.fresh_json(f"repos/{REPO}/{path}" if path else f"repos/{REPO}")

    def fresh_user(self):
        return policy.fresh_json("user")

    def pages(self, path):
        result = decode(self.raw("--paginate", "--slurp", f"repos/{REPO}/{path}"))
        require(isinstance(result, list) and all(isinstance(v, list) for v in result),
                "incomplete paginated provider evidence")
        return [row for page in result for row in page]

    def queue(self, pr):
        require(integer(pr), "invalid pilot PR number")
        result = decode(self.raw("graphql", "-f", f"query={QUERY_QUEUE}", "-F", f"pr={pr}"))
        require(not result.get("errors") and isinstance(result.get("data"), dict),
                "queue GraphQL evidence incomplete")
        return result["data"]["repository"]

    def logs(self, ident):
        require(integer(ident), "invalid provider job identity")
        return self.raw("--allow-escape-sequences", f"repos/{REPO}/actions/jobs/{ident}/logs").decode("utf-8")

    def archive(self, ident):
        require(integer(ident), "invalid provider artifact identity")
        return self.raw(f"repos/{REPO}/actions/artifacts/{ident}/zip")


def rule_snapshot(api, ruleset_id, pr):
    """Authenticate both full admin revisions; no redacted fields are accepted."""
    actor = api.fresh_user()
    require(accounts.pr_account(actor) == accounts.FOUNDER_LOGIN,
            "actual authenticated personal admin is required")
    require(integer(ruleset_id) and ruleset_id != policy.MAIN_ID, "invalid dedicated ruleset selector")
    repository = api.fresh("")
    require(repository.get("permissions", {}).get("admin") is True,
            "actual personal repository admin permission is required")
    current_main = api.fresh("branches/main")
    pilot_branch = api.fresh(f"branches/{PILOT}")
    # These must be authenticated, fresh provider reads, never an anonymous
    # public cache. The shared capture validates the complete exact policy.
    main_rule = api.fresh("rulesets/24191860?includes_parents=false")
    main_effective = api.fresh("rules/branches/main")
    rule = api.fresh(f"rulesets/{ruleset_id}?includes_parents=false")
    effective = api.fresh(f"rules/branches/{PILOT}")
    require(rule.get("id") == ruleset_id, "actual dedicated ruleset differs")
    q = api.queue(pr)
    require(q.get("databaseId") == REPO_ID and q.get("nameWithOwner") == REPO
            and "mainQueue" in q and q["mainQueue"] is None and isinstance(q.get("pilotQueue"), dict)
            and same(q["pilotQueue"].get("configuration"), GRAPH_CONFIG),
            "actual GraphQL queue configuration differs")
    entries = q["pilotQueue"]["entries"]
    require(entries["pageInfo"]["hasNextPage"] is False and type(entries["totalCount"]) is int
            and entries["totalCount"] == len(entries["nodes"]), "queue membership is incomplete")
    owners = api.get(f"contents/.github/CODEOWNERS?ref={PILOT}")
    require(owners.get("encoding") == "base64"
            and base64.b64decode(owners["content"]).decode("utf-8") == accounts.CODEOWNERS,
            "pilot CODEOWNERS differs from reviewed authority")
    witness = policy.capture(repository, current_main, main_rule, main_effective, pilot_branch,
                             rule, effective, q["pilotQueue"]["id"], admin=True, actor=actor)
    return q, witness


def policy_witness(api, ruleset_id, pr, head):
    """Read-only admin witness for an exact not-yet-queued synthetic pilot source.

    This emits only actual current rule evidence, not approval, CI or authority
    to enqueue. The independent counterpart must bind it in a v2 scope review.
    """
    p = api.get(f"pulls/{pr}")
    require(p.get("number") == pr and p.get("state") == "open" and p.get("merged") is False
            and p.get("draft") is False and accounts.pr_account(p.get("user", {})) == accounts.AGENT_LOGIN
            and p["head"]["sha"] == head and p["base"]["ref"] == PILOT
            and all(side["repo"]["id"] == REPO_ID and side["repo"]["full_name"] == REPO
                    for side in (p["base"], p["head"])), "policy witness is not for the exact ready pilot PR")
    no_hold(p)
    q, witness = rule_snapshot(api, ruleset_id, pr)
    row = q["pullRequest"]
    require(row["number"] == pr and row["headRefOid"] == head and row["baseRefName"] == PILOT
            and row["state"] == "OPEN" and row["isDraft"] is False and row["isInMergeQueue"] is False
            and row["mergeQueueEntry"] is None, "policy witness requires current unqueued exact source")
    q2, witness2 = rule_snapshot(api, ruleset_id, pr)
    require(same(p, api.get(f"pulls/{pr}")) and same(q, q2) and same(witness, witness2),
            "policy witness source or actual admin revision changed")
    return witness


def exact_group_run(record, group):
    return (isinstance(record, dict) and integer(record.get("id"))
            and record.get("event") == "merge_group" and record.get("head_sha") == group
            and isinstance(record.get("path"), str) and record["path"].split("@")[0] == WORKFLOW
            and integer(record.get("workflow_id"))
            and record.get("repository", {}).get("id") == REPO_ID
            and record.get("head_repository", {}).get("id") == REPO_ID)


def latest_group_run(api, record):
    """A newer exact group run, even pending, supersedes the supplied proof."""
    group = record["head_sha"]
    response = api.get("actions/workflows/foundation-integrity.yml/runs?"
                       f"event=merge_group&head_sha={group}&per_page=100")
    rows = response.get("workflow_runs")
    require(isinstance(rows, list) and type(response.get("total_count")) is int
            and 0 < response["total_count"] == len(rows) <= 100
            and all(exact_group_run(row, group) for row in rows)
            and len({row["id"] for row in rows}) == len(rows)
            and all(integer(row.get("run_attempt")) for row in rows),
            "incomplete or mixed latest exact group run inventory")
    fields = ("id", "run_attempt", "head_sha", "head_branch", "event", "path",
              "workflow_id", "check_suite_id", "status", "conclusion", "run_started_at", "created_at")
    require(all(same(rows[0].get(key), record.get(key)) for key in fields)
            and all(timestamp(row.get("created_at")) <= timestamp(rows[0].get("created_at")) for row in rows),
            "selected group run or attempt is superseded or unavailable")
    return rows[0]


def provider_run(api, run, group, outcome):
    record = api.get(f"actions/runs/{run}")
    require(integer(run) and oid(group) and record.get("id") == run
            and exact_group_run(record, group)
            and record.get("status") == "completed" and record.get("conclusion") == outcome
            and integer(record.get("run_attempt")) and integer(record.get("check_suite_id"))
            and record.get("repository", {}).get("id") == REPO_ID
            and record.get("head_repository", {}).get("id") == REPO_ID,
            "no exact completed native group run")
    latest_group_run(api, record)
    attempt = record["run_attempt"]
    rows = api.get(f"actions/runs/{run}/attempts/{attempt}/jobs?per_page=100")
    jobs = unique_rows(rows["jobs"], "name")
    require(rows["total_count"] == len(jobs)
            and len({row["id"] for row in jobs.values()}) == len(jobs)
            and all(integer(j["id"]) and j.get("run_id") == run and j.get("run_attempt") == attempt
                    and j.get("head_sha") == group and j.get("status") == "completed"
                    for j in jobs.values()), "missing or mixed group job attempt")
    # A genuinely assigned job must have the reviewed GitHub-hosted selector.
    # Unstarted skipped/cancelled jobs need not have runner metadata.
    require(all((j["conclusion"] in ("skipped", "cancelled")
                 and not j.get("runner_name"))
                or (j.get("runner_group_name") == "GitHub Actions"
                    and nonempty(j.get("runner_name")) and same(j.get("labels"), ["ubuntu-latest"]))
                for j in jobs.values()), "pilot job does not use the exact GitHub-hosted runner")
    required = jobs.get(FOUNDATION, {})
    require(required.get("conclusion") == outcome, "required Foundation result differs")
    check = api.get(f"check-runs/{required['id']}")
    require(check.get("id") == required["id"] and check.get("head_sha") == group
            and check.get("name") == FOUNDATION and check.get("status") == "completed"
            and check.get("conclusion") == outcome
            and check.get("app", {}).get("id") == GITHUB_ACTIONS_APP
            and check.get("check_suite", {}).get("id") == record["check_suite_id"],
            "wrong provider required-check identity or producer")
    rows = api.get(f"actions/runs/{run}/artifacts?per_page=100")
    artifacts = unique_rows(rows["artifacts"], "name")
    require(rows["total_count"] == len(artifacts), "incomplete group artifact inventory")
    return record, jobs, artifacts


def artifact(api, record, jobs, artifacts, name, producer, files, binding_value=None):
    item = artifacts.get(name, {})
    run, job = record["id"], jobs[producer]
    require(integer(item.get("id")) and item.get("expired") is False
            and type(item.get("size_in_bytes")) is int and 0 < item["size_in_bytes"] <= MAX_ZIP
            and isinstance(item.get("digest"), str) and item["digest"].startswith("sha256:")
            and DIGEST.fullmatch(item["digest"][7:]) is not None,
            "missing, expired or unbounded exact group artifact")
    origin = item.get("workflow_run", {})
    require(origin.get("id") == run and origin.get("head_sha") == record["head_sha"]
            and origin.get("repository_id") == origin.get("head_repository_id") == REPO_ID
            and timestamp(job["started_at"]) <= timestamp(item["created_at"]) <= timestamp(job["completed_at"]),
            "group artifact origin or producer window differs")
    raw = api.archive(item["id"])
    require(len(raw) == item["size_in_bytes"] and hashlib.sha256(raw).hexdigest() == item["digest"][7:],
            "group artifact bytes or digest differ")
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        entries = z.infolist()
        require(len(entries) == len(files) and {x.filename for x in entries} == set(files)
                and all(not x.is_dir() and not x.flag_bits & 1 for x in entries)
                and sum(x.file_size for x in entries) <= MAX_ZIP,
                "group artifact entries differ or exceed size bound")
        values = {f: z.read(f) for f in files}
    if binding_value is not None and "job.json" in values:
        data = decode(values["job.json"])
        require(same({k: data.get(k) for k in binding_value}, binding_value)
                and data.get("runner") == job.get("runner_name"),
                "artifact execution binding or runner differs")
    return values, {"id": item["id"], "sha256": item["digest"][7:]}


def commit(api, sha, tree, parents=None):
    c = api.get(f"commits/{sha}")
    require(c.get("sha") == sha and c.get("commit", {}).get("tree", {}).get("sha") == tree,
            "provider commit tree differs")
    if parents is not None:
        require([p.get("sha") for p in c["parents"]] == parents, "provider commit parents differ")
    return c


def tree_blobs(api, tree):
    data = api.get(f"git/trees/{tree}?recursive=1")
    require(data.get("sha") == tree and data.get("truncated") is False, "provider tree incomplete")
    nodes = unique_rows(data["tree"], "path")
    return {p: r["sha"] for p, r in nodes.items()
            if r.get("type") == "blob" and r.get("mode") == "100644" and oid(r.get("sha"))}


def scope_expected(entry, witness):
    return {"schema": SCOPE_KIND, "ticket": "WELL-571", "plane_decision": entry["plane_decision"],
            "decision": "eligible", "local_required": False, "manual_required": False,
            "rights_required": False, "hold": False, "pr": entry["pr"], "head": entry["source_head"],
            "base_ref": PILOT, "path": entry["path"], "blob": entry["blob"], "policy": witness}


def reviews(api, entry, pr, start, witness):
    number = entry["pr"]
    rows = api.pages(f"pulls/{number}/reviews?per_page=100")
    by_id = unique_rows(rows, "id")
    approval = native.verify_native_review(pr, rows)
    scope = by_id.get(entry["scope_review"], {})
    counterpart = accounts.counterpart(pr["user"])
    require(counterpart == accounts.FOUNDER_LOGIN and entry["author"] == accounts.AGENT_LOGIN,
            "pilot scope requires the actual independent personal administrator")
    require(approval["id"] == entry["approval_review"]
            and scope.get("state") == "COMMENTED" and scope.get("commit_id") == entry["source_head"]
            and accounts.pr_account(scope.get("user", {})) == counterpart
            and scope.get("html_url") == f"https://github.com/{REPO}/pull/{number}#pullrequestreview-{entry['scope_review']}"
            and all(timestamp(witness[k]["updated_at"]) <= timestamp(scope.get("submitted_at"))
                    for k in ("main", "pilot"))
            and timestamp(scope.get("submitted_at")) <= timestamp(approval["submitted_at"]) <= start
            and isinstance(scope.get("body"), str) and len(scope["body"]) <= 65536,
            "member scope chronology or independent approval differs")
    document = decode(scope["body"])
    require(same(document, scope_expected(entry, witness))
            and policy.digest(document) == entry["scope_sha256"],
            "member authenticated v2 policy scope or complete digest differs")
    for item in rows:
        if item["id"] > scope["id"] and item.get("user", {}).get("id") == accounts.PR_ACCOUNTS[counterpart]:
            require(item.get("state") not in ("CHANGES_REQUESTED", "DISMISSED")
                    and SCOPE_PREFIX not in (item.get("body") or ""), "newer scope/hold supersedes member")
    return {"approval_review": approval["id"], "scope_review": scope["id"]}


def member(api, pair, entry, start):
    p = api.get(f"pulls/{entry['pr']}")
    require(p.get("number") == entry["pr"] and accounts.pr_account(p.get("user", {})) == entry["author"]
            and p["base"]["ref"] == PILOT and p["base"]["repo"]["id"] == REPO_ID
            and p["head"]["repo"]["id"] == REPO_ID and p["head"]["ref"] == entry["source_ref"]
            and p["base"]["repo"]["full_name"] == p["head"]["repo"]["full_name"] == REPO
            and p["head"]["sha"] == entry["source_head"] and p.get("draft") is False,
            "member PR identity differs")
    no_hold(p)
    c = commit(api, entry["source_head"], entry["source_tree"])
    require(accounts.pr_account(c.get("committer", {})) == entry["author"]
            and c["commit"]["verification"].get("verified") is True
            and c["commit"]["verification"].get("reason") == "valid",
            "source head is not the authenticated signed member")
    commit(api, entry["candidate"], entry["tree"], [entry["base"], entry["source_head"]])
    # Same exact path/blob on source and native integration tree. No hidden
    # deletions, changes to other paths, symlinks, or mode-only edits.
    difference = api.get(f"compare/{entry['base']}...{entry['candidate']}")
    files = difference.get("files", [])
    require(len(files) == 1 and files[0].get("filename") == entry["path"]
            and files[0].get("status") == "added" and files[0].get("sha") == entry["blob"]
            and difference.get("merge_base_commit", {}).get("sha") == entry["base"],
            "candidate member differs from its single approved pilot addition")
    actual_files = api.pages(f"pulls/{entry['pr']}/files?per_page=100")
    require(type(p.get("changed_files")) is int and p["changed_files"] == 1 and len(actual_files) == 1
            and isinstance(actual_files[0], dict) and "previous_filename" not in actual_files[0]
            and actual_files[0].get("filename") == entry["path"]
            and actual_files[0].get("status") == "added"
            and actual_files[0].get("sha") == entry["blob"],
            "source PR is not the same single approved pilot addition")
    for tree in (entry["source_tree"], entry["tree"]):
        require(tree_blobs(api, tree).get(entry["path"]) == entry["blob"],
                "member path/blob absent in exact provider tree")
    reviews(api, entry, p, start, pair["policy"])
    return p


def checkout_jobs(api, pair, jobs, complete):
    if complete:
        require(set(jobs) == SUCCESS_JOBS | SKIPS
                and all(jobs[k]["conclusion"] == "success" for k in SUCCESS_JOBS)
                and all(jobs[k]["conclusion"] == "skipped" for k in SKIPS),
                "pilot required job cohort differs")
    names = SUCCESS_JOBS if complete else {ROUTE}
    for name in names:
        j = jobs[name]
        require(j.get("runner_group_name") == "GitHub Actions"
                and native.checkout_from_log(api.logs(j["id"])) == pair["sha"],
                "group checkout or GitHub-hosted runner differs")


def verify_coverage(api, pair, record, jobs, artifacts):
    suffix = f"-attempt-{pair['attempt']}"
    plan_bytes, plan_art = artifact(api, record, jobs, artifacts, "application-evidence-plan" + suffix,
                                    PLAN, ("plan.json", "job.json", "events.jsonl"), pair)
    report_bytes, report_art = artifact(api, record, jobs, artifacts, "application-timings" + suffix,
                                        COVERAGE, ("report.json",))
    studio_bytes, studio_art = artifact(api, record, jobs, artifacts, "studio-proof" + suffix, STUDIO,
                                        ("job.json", "cleanup.json", "discover.jsonl", "execute.jsonl"), pair)
    plan, meta, report = (decode(plan_bytes["plan.json"]), decode(plan_bytes["job.json"]),
                          decode(report_bytes["report.json"]))
    require(same({k: report.get(k) for k in pair}, pair) and report.get("verdict") == "complete"
            and type(report.get("version")) is int and report["version"] == 1,
            "group coverage report incomplete or misbound")
    seed = plan["seed"]
    require(type(seed) is int and seed >= 0 and same(meta.get("seed"), seed) and same(report.get("seed"), seed),
            "group inventory seed differs")
    events = [decode(line) for line in plan_bytes["events.jsonl"].splitlines()]
    inventory, _, _ = ci.observe(events, "discover", seed)
    require(Counter(map(tuple, plan["identities"])) == inventory
            and all(n == 1 and identity[0] != ci.STUDIO_FILE for identity, n in inventory.items()),
            "group ordinary discovery identities differ")
    files, shards, blobs = plan["files"], plan["shards"], tree_blobs(api, pair["tree"])
    require(files and set(files) == {k[0] for k in inventory}
            and all(ci.test_file(path) and blobs.get(path) == blob for path, blob in files.items())
            and len(shards) == ci.SHARDS and all(shards)
            and Counter(file for group in shards for file in group) == Counter(files.keys())
            and all(files.get(e["path"]) == e["blob"] for e in pair["entries"]),
            "group coverage excludes changed pilot source or discovered files")
    require(set(report["files"]) == set(files)
            and all(report["files"][p]["blob"] == blob for p, blob in files.items())
            and same(report.get("tests"), len(inventory)), "completed group coverage differs from discovery")
    summary = unique_rows(report["shards"], "shard")
    require(set(summary) == set(range(1, ci.SHARDS + 1))
            and all(type(n) is int and same(summary[n]["job"], jobs[ci.CAPACITY + f"Test shard {n}"]["id"])
                    for n in summary)
            and set(report["paystack"]) == set(ci.PAYSTACK_JOBS), "group coverage job cohort differs")
    ci.verify_paystack_scenarios(ci.PAYSTACK_SCENARIOS, {
        lane: [row["name"] for row in values["scenarios"]]
        for lane, values in report["paystack"].items()
    })
    studio_meta = decode(studio_bytes["job.json"])
    cleanup = decode(studio_bytes["cleanup.json"])
    studio_inventory = ci.studio_inventory(
        [decode(line) for line in studio_bytes["discover.jsonl"].splitlines()],
        [decode(line) for line in studio_bytes["execute.jsonl"].splitlines()],
    )
    studio_blob = blobs.get(ci.STUDIO_FILE)
    allocation, container = studio_meta["allocation"], studio_meta["container"]
    require(oid(studio_blob) and studio_meta["blob"] == studio_blob and studio_meta["file"] == ci.STUDIO_FILE
            and studio_meta["inventory_sha256"] == studio_inventory and same(studio_meta["seed"], ci.STUDIO_SEED)
            and same(studio_meta["postgres_version"], 180006) and same(studio_meta["port"], ci.STUDIO_PORT)
            and same(studio_meta["controls"], ci.STUDIO_CONTROLS)
            and all(DIGEST.fullmatch(x) for x in (allocation, container, meta["allocation"]))
            and allocation != meta["allocation"], "separate Studio source or controls differ")
    require(same(cleanup, {"allocation": allocation, "container": container, "port": ci.STUDIO_PORT,
                          "database_identity_verified": True, "owned_id_absent": True,
                          "allocation_label_absent": True, "owned_name_absent": True,
                          "loopback_port_free": True}), "Studio owned cleanup differs")
    require(same(report["studio"], {"tests": len(ci.studio_identities()), "file": ci.STUDIO_FILE,
                                    "blob": studio_blob, "seed": ci.STUDIO_SEED,
                                    "inventory_sha256": studio_inventory, "allocation": allocation,
                                    "cleanup": True}), "Studio aggregate receipt differs")
    for name, step in (
        (PLAN, "Discover independent inventory and schedule files"),
        (PLAN, "Preserve declared inventory"),
        (STUDIO, "Run Studio in owned disposable TEST"),
        (ci.CAPACITY + "Static application checks", "Run canonical static obligations"),
        (ci.CAPACITY + "Static application checks", "Verify actual pinned ExUnit event contract"),
        (ci.CAPACITY + "DEV environment exclusion", "Prove TEST fixtures are absent in DEV"),
        (ci.CAPACITY + "PROD environment exclusion", "Prove production checkout remains disabled"),
        (ci.CAPACITY + "Integrated workload proof", "Run isolated workload proof"),
        *((ci.CAPACITY + name, "Run isolated Paystack proof") for name in ci.PAYSTACK_JOBS.values()),
        (COVERAGE, "Require complete and successful prerequisites"),
        (COVERAGE, "Download same-attempt Studio evidence"),
        (COVERAGE, "Verify independent inventory and publish measurements"),
        *((ci.CAPACITY + f"Test shard {n}", "Run complete assigned files") for n in range(1, ci.SHARDS + 1)),
    ):
        step_passed(jobs, name, step)
    return {"tests": len(inventory), "files": len(files), "shards": len(shards),
            "studio": len(ci.studio_identities()), "artifacts": [plan_art, report_art, studio_art]}


def read_binding(api, run, group, success):
    record, jobs, artifacts = provider_run(api, run, group, "success" if success else "failure")
    suffix = f"{run}-{record['run_attempt']}"
    step_passed(jobs, ROUTE, "Bind current named refs to the immutable integration checkout")
    step_passed(jobs, ROUTE, ROUTE_UPLOAD)
    initial, bind_art = artifact(api, record, jobs, artifacts, f"queue-binding-{suffix}",
                                 ROUTE, ("binding.json",))
    pair = binding(decode(initial["binding.json"]), run, group)
    require(pair["attempt"] == record["run_attempt"]
            and record.get("head_branch") == pair["group_ref"].removeprefix("refs/heads/"),
            "provider group branch or attempt differs")
    checkout_jobs(api, pair, jobs, success)
    if success:
        step_passed(jobs, FOUNDATION, "Recheck named refs before reporting a current pair")
        step_passed(jobs, FOUNDATION, FINAL_UPLOAD)
        final, final_art = artifact(api, record, jobs, artifacts, f"queue-integration-{suffix}",
                                    FOUNDATION, ("queue.json",))
        result = final_receipt(decode(final["queue.json"]), pair)
        coverage = verify_coverage(api, pair, record, jobs, artifacts)
        proof = [bind_art, final_art, *coverage.pop("artifacts")]
        fresh_record, fresh_jobs, fresh_artifacts = provider_run(api, run, group, "success")
        require(same(fresh_record, record) and same(fresh_jobs, jobs)
                and same(fresh_artifacts, artifacts), "group run or artifact inventory changed during proof")
        return pair, jobs, record, result, coverage, proof
    fresh_record, fresh_jobs, fresh_artifacts = provider_run(api, run, group, "failure")
    require(same(fresh_record, record) and same(fresh_jobs, jobs)
            and same(fresh_artifacts, artifacts), "failed group run changed during proof")
    return pair, jobs, record, None, None, [bind_art]


def landed(api, entries, prs, gates, root):
    actual = root
    result = []
    for entry, pr, gate in zip(entries, prs, gates, strict=True):
        require(pr.get("state") == "closed" and pr.get("merged") is True
                and oid(pr.get("merge_commit_sha"))
                and timestamp(gate["completed_at"]) <= timestamp(pr.get("merged_at")),
                "member was not landed after its exact required group check")
        sha = pr["merge_commit_sha"]
        commit(api, sha, entry["tree"], [actual, entry["source_head"]])
        result.append({"pr": entry["pr"], "source_head": entry["source_head"],
                       "group_candidate": entry["candidate"], "merge_sha": sha,
                       "base": actual, "tree": entry["tree"]})
        actual = sha
    return result


def collect(api, run, group, ruleset_id, prior_runs=None, rejected_pr=None):
    accounts.pr_account(api.fresh_user())
    success = rejected_pr is None
    prior_runs = prior_runs or {}
    pair, jobs, record, witness, coverage, artifacts = read_binding(api, run, group, success)
    last = pair["entries"][-1]
    q, actual_policy = rule_snapshot(api, ruleset_id, last["pr"])
    require(q["pilotQueue"]["id"] == pair["queue_id"] and same(actual_policy, pair["policy"]),
            "actual full admin policy revision or native queue identity differs")
    start = timestamp(record.get("run_started_at"))
    require(start <= timestamp(jobs[ROUTE]["started_at"]), "group route started before the recorded run")
    prs = [member(api, pair, e, start) for e in pair["entries"]]
    require(q["pullRequest"]["number"] == last["pr"]
            and q["pullRequest"]["headRefOid"] == last["source_head"]
            and q["pullRequest"]["baseRefName"] == PILOT
            and q["pullRequest"]["state"] == ("MERGED" if success else "OPEN")
            and q["pullRequest"]["isDraft"] is False
            and q["pullRequest"]["isInMergeQueue"] is False
            and q["pullRequest"]["mergeQueueEntry"] is None,
            "tail member still queued or provider identity differs")
    active = q["pilotQueue"]["entries"]["nodes"]
    require(not any(node.get("id") in {e["entry_id"] for e in pair["entries"]}
                    or node.get("pullRequest", {}).get("number") in {e["pr"] for e in pair["entries"]}
                    for node in active), "completed member remains in the active queue")
    tip = api.get(f"branches/{PILOT}")
    require(tip.get("name") == PILOT and tip.get("protected") is True, "pilot branch no longer protected")
    prior_records = []
    if success:
        require(set(prior_runs) == {e["pr"] for e in pair["entries"][:-1]},
                "explicit authentic preceding group run required for each earlier member")
        gates = []
        earlier = []
        for i, entry in enumerate(pair["entries"][:-1]):
            prev, prev_jobs, prev_record, _, prev_coverage, prev_art = read_binding(
                api, prior_runs[entry["pr"]], entry["candidate"], True)
            require(same(prev["entries"], pair["entries"][:i + 1])
                    and prev["base"] == pair["base"] and prev["queue_id"] == pair["queue_id"]
                    and same(prev["policy"], pair["policy"]),
                    "preceding group proof does not bind identical ordered member prefix and policy")
            prior_start = timestamp(prev_record.get("run_started_at"))
            require(prior_start <= timestamp(prev_jobs[ROUTE]["started_at"]),
                    "preceding group route started before the recorded run")
            for previous_entry, previous_pr in zip(prev["entries"], prs[:i + 1], strict=True):
                reviews(api, previous_entry, previous_pr, prior_start, prev["policy"])
            prior_records.append(prev_record)
            gates.append(prev_jobs[FOUNDATION])
            earlier.append({"run": prev["run"], "attempt": prev["attempt"],
                            "coverage": prev_coverage, "artifacts": prev_art})
        results = landed(api, pair["entries"], prs, gates + [jobs[FOUNDATION]], pair["base"])
        require(tip["commit"]["sha"] == results[-1]["merge_sha"],
                "pilot tip differs from exact landed member sequence")
        # A recheck that observed a prefix landed before green must bind the
        # actual preceding merge SHA, not merely a same-tree unmerged object.
        for i, sha in enumerate(witness["landed_prefix"]):
            require(results[i]["merge_sha"] == sha, "witness landed prefix differs from actual provider merge")
        outcome = {"status": "landed", "landed": results, "coverage": coverage, "prior_groups": earlier}
    else:
        require(not prior_runs and rejected_pr == last["pr"] and len(pair["entries"]) == 1,
                "rejection qualification requires one isolated pilot member")
        p = prs[-1]
        require(p.get("state") == "open" and p.get("merged") is False
                and tip["commit"]["sha"] == pair["base"], "rejected member or other change landed")
        timeline = q["pullRequest"]["timelineItems"]
        require(not timeline["pageInfo"]["hasPreviousPage"], "incomplete queue event history")
        nodes = timeline["nodes"]
        require(len(nodes) >= 2 and nodes[-2]["__typename"] == "AddedToMergeQueueEvent"
                and nodes[-1]["__typename"] == "RemovedFromMergeQueueEvent", "no terminal enqueue/removal pair")
        added, removed = nodes[-2:]
        require(all(x["mergeQueue"]["id"] == pair["queue_id"] and x["pullRequest"]["number"] == last["pr"]
                    and nonempty(x["id"]) for x in (added, removed))
                and removed["beforeCommit"]["oid"] == group
                and nonempty(removed.get("reason"))
                and timestamp(added["createdAt"]) <= start
                and timestamp(jobs[FOUNDATION]["completed_at"]) <= timestamp(removed["createdAt"]),
                "provider removal not exactly bound to the failed group and its check")
        # Do not guess the provider's evolving explanation text; actual
        # required failure plus exact removal and no landing are the claim.
        outcome = {"status": "rejected", "pr": rejected_pr, "removal_event": removed["id"],
                   "enqueue_event": added["id"], "removed_at": removed["createdAt"],
                   "required_failure": jobs[FOUNDATION]["id"]}
    fresh_q, fresh_policy = rule_snapshot(api, ruleset_id, last["pr"])
    require(same(q, fresh_q) and same(actual_policy, fresh_policy)
            and same(record, api.get(f"actions/runs/{run}"))
            and api.get(f"branches/{PILOT}")["commit"]["sha"] == tip["commit"]["sha"]
            and all(api.get(f"pulls/{e['pr']}") == p for e,p in zip(pair["entries"], prs, strict=True)),
            "provider group, rules or result changed during evidence collection")
    for entry, pr in zip(pair["entries"], prs, strict=True):
        reviews(api, entry, pr, start, pair["policy"])
    # Final recheck includes every preceding cohort used to justify a merge.
    for checked in [*prior_records, record]:
        require(same(checked, api.get(f"actions/runs/{checked['id']}")),
                "group run changed after review collection")
        latest_group_run(api, checked)
    final_q, final_policy = rule_snapshot(api, ruleset_id, last["pr"])
    require(same(q, final_q) and same(actual_policy, final_policy),
            "actual full admin rule revision changed after final review/run checks")
    return {"schema": RESULT_KIND, "scope": "WELL-571 isolated pilot, not main authority",
            "binding": pair, "ruleset": ruleset_id, "required_check": jobs[FOUNDATION]["id"],
            "artifacts": artifacts, "local": "NOT_RUN", "human": "NOT_CLAIMED",
            "pilot_tip": tip["commit"]["sha"], **outcome}


def main(argv=None, provider=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("result", "rejected", "policy"))
    parser.add_argument("--run", type=int)
    parser.add_argument("--group")
    parser.add_argument("--ruleset", required=True, type=int)
    parser.add_argument("--prior-run", action="append", default=[], metavar="PR=RUN")
    parser.add_argument("--pr", type=int, help="required for policy witness or rejected singleton")
    parser.add_argument("--head", help="exact source head for policy witness only")
    args = parser.parse_args(argv)
    try:
        if args.mode == "policy":
            require(integer(args.ruleset) and integer(args.pr) and oid(args.head)
                    and args.run is None and args.group is None and not args.prior_run,
                    "policy requires only exact ruleset, PR and source head")
            print(json.dumps(policy_witness(provider or GitHub(), args.ruleset, args.pr, args.head),
                             indent=2, sort_keys=True))
            return 0
        require(integer(args.run) and oid(args.group) and integer(args.ruleset) and args.head is None,
                "invalid exact evidence selector")
        require((args.mode == "rejected" and integer(args.pr)) or (args.mode == "result" and args.pr is None),
                "rejected requires one explicit PR; result must not override receipt members")
        prior = {}
        for item in args.prior_run:
            text = re.fullmatch(r"([1-9][0-9]*)=([1-9][0-9]*)", item)
            require(text is not None and int(text[1]) not in prior, "invalid or duplicate preceding run")
            prior[int(text[1])] = int(text[2])
        proof = collect(provider or GitHub(), args.run, args.group, args.ruleset,
                        prior_runs=prior, rejected_pr=args.pr)
        print(json.dumps(proof, indent=2, sort_keys=True))
        return 0
    except (ValueError, KeyError, TypeError, AttributeError, OSError, IndexError,
            zipfile.BadZipFile, RuntimeError, subprocess.SubprocessError) as exc:
        # Only controlled GateError messages; never raw provider/log or claims.
        detail = str(exc) if isinstance(exc, GateError) else type(exc).__name__
        print(f"Queue pilot evidence HOLD: {detail}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
