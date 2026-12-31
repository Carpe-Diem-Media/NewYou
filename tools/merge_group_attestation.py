"""Read-only native result/ejection proof for the bounded WELL-571 queue pilot.

A real merge-group workflow receipt is not a PR receipt, local verification,
human acceptance, or authority to merge. Never mutate provider state. The
pilot deliberately accepts only the exact synthetic owned target and normal
added ExUnit pilot files. Main continues to use ci_attestation.
"""
from __future__ import annotations

import argparse
import base64
from datetime import datetime, timezone, timedelta
from collections import Counter
import hashlib
import io
import json
import re
import subprocess
import sys
from urllib.parse import quote, urlencode
import zipfile

from tools import ci_attestation as native, ci_pair, exunit_ci as ci, newyou_attest as accounts
from tools import merge_group_policy as policy, merge_group_broker_contract as contract, merge_group_ci as q
from tools.hosted_verification import decode, unique_rows, step_passed

REPO, REPO_ID = accounts.REPOSITORY, accounts.REPOSITORY_ID
PILOT = "well-571-merge-queue-pilot"
PREFIX = f"refs/heads/gh-readonly-queue/{PILOT}/"
WORKFLOW = ".github/workflows/foundation-integrity.yml"
PAIR_KIND = "merge-group-pair-v2"
SCOPE_KIND = "newyou-merge-queue-pilot-scope/v2"
SCOPE_PREFIX = "newyou-merge-queue-pilot-scope/"
RESULT_KIND = "newyou-merge-queue-pilot-result/v2"
BROKER_RESULT_KIND = "newyou-merge-queue-pilot-result/v3"
PREQUAL_KIND = "newyou-merge-queue-pilot-prequalification/v1"
APP_VAR = "NEWYOU_QUEUE_AUTHORITY_APP"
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


def binding(value, run, group, app=None):
    if app is not None:
        contract.validate_broker_binding(value, contract.app_config(app)["id"])
        require(value["run"] == run and value["sha"] == group,
                "wrong exact v3 run or group")
        return value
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


def final_receipt(value, pair, app=None):
    fields = {"binding", "status", "current_base", "landed_prefix"}
    if app is not None:
        fields.add("broker")
    require(isinstance(value, dict) and set(value) == fields
            and value["status"] == "verified" and same(value["binding"], pair),
            "invalid final group witness")
    prefix = value["landed_prefix"]
    expected = [r["candidate"] for r in pair["entries"][:-1]]
    require(isinstance(prefix, list) and prefix == expected[:len(prefix)]
            and value["current_base"] == (prefix[-1] if prefix else pair["base"]),
            "final group witness has an invalid landed prefix")
    if app is not None:
        proof = contract.proof_shape(value["broker"])
        witness = proof["authority"]
        require(same(witness["app"], app) and same(witness["binding"], pair)
                and same(witness["observation"]["landed_prefix"], prefix)
                and witness["observation"]["current_base"] == value["current_base"],
                "Foundation final v3 authority proof differs")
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


def actual_app_config(api, app):
    contract.app_config(app)
    observed = api.fresh(f"actions/variables/{APP_VAR}")
    require(observed.get("name") == APP_VAR and isinstance(observed.get("value"), str)
            and same(decode(observed["value"]), app),
            "actual configured repository App identity differs")
    return observed


class BrokerRead:
    """Adapt external authenticated read-only provider to shared immutable collectors."""
    def __init__(self, api):
        self.api = api
    def __getattr__(self, key):
        return getattr(self.api, key)
    def commit(self, sha):
        require(oid(sha), "invalid immutable commit selector")
        return self.api.get(f"commits/{sha}")


def rule_snapshot(api, ruleset_id, pr, app=None):
    """Authenticate both full admin revisions; no redacted fields are accepted."""
    configured = actual_app_config(api, app) if app is not None else None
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
    args = (repository, current_main, main_rule, main_effective, pilot_branch,
            rule, effective, q["pilotQueue"]["id"])
    if app is None:
        witness = policy.capture(*args, admin=True, actor=actor)
    else:
        witness = policy.capture_broker(*args, authority_app_id=app["id"], admin=True, actor=actor,
                                       native_configuration={"queue_id":q["pilotQueue"]["id"],
                                                             "configuration":q["pilotQueue"]["configuration"]})
        require(same(configured, actual_app_config(api, app)),
                "actual repository App configuration drifted during policy collection")
    return q, witness


def policy_witness(api, ruleset_id, pr, head, app=None):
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
    q, witness = rule_snapshot(api, ruleset_id, pr, app)
    row = q["pullRequest"]
    require(row["number"] == pr and row["headRefOid"] == head and row["baseRefName"] == PILOT
            and row["state"] == "OPEN" and row["isDraft"] is False and row["isInMergeQueue"] is False
            and row["mergeQueueEntry"] is None, "policy witness requires current unqueued exact source")
    q2, witness2 = rule_snapshot(api, ruleset_id, pr, app)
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


def latest_group_run(api, record, active=False):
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
              "workflow_id", "check_suite_id", "run_started_at", "created_at")
    if not active:
        fields = (*fields, "status", "conclusion")
    require(all(same(rows[0].get(key), record.get(key)) for key in fields)
            and all(timestamp(row.get("created_at")) <= timestamp(rows[0].get("created_at")) for row in rows),
            "selected group run or attempt is superseded or unavailable")
    if active:
        q.compatible_active_runs(record, rows[0], api)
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
    jobs, artifacts = provider_cohort(api, record, group, outcome)
    return record, jobs, artifacts


def provider_cohort(api, record, group, outcome):
    run, attempt = record["id"], record["run_attempt"]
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
    return jobs, artifacts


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


def scope_expected(entry, witness, app=None):
    return {"schema": contract.SCOPE_KIND if app is not None else SCOPE_KIND, "ticket": "WELL-571", "plane_decision": entry["plane_decision"],
            "decision": "eligible", "local_required": False, "manual_required": False,
            "rights_required": False, "hold": False, "pr": entry["pr"], "head": entry["source_head"],
            "base_ref": PILOT, "path": entry["path"], "blob": entry["blob"], "policy": witness}


def reviews(api, entry, pr, start, witness, app=None, not_before=None):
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
            and (not_before is None or not_before <= timestamp(scope.get("submitted_at")))
            and isinstance(scope.get("body"), str) and len(scope["body"]) <= 65536,
            "member scope chronology or independent approval differs")
    document = decode(scope["body"])
    require(same(document, scope_expected(entry, witness, app))
            and policy.digest(document) == entry["scope_sha256"],
            "member authenticated exact policy scope or complete digest differs")
    for item in rows:
        if item["id"] > scope["id"] and item.get("user", {}).get("id") == accounts.PR_ACCOUNTS[counterpart]:
            require(item.get("state") not in ("CHANGES_REQUESTED", "DISMISSED")
                    and SCOPE_PREFIX not in (item.get("body") or ""), "newer scope/hold supersedes member")
    return {"approval_review": approval["id"], "scope_review": scope["id"]}


def member(api, pair, entry, start, app=None):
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
    if app is not None:
        from tools import merge_group_broker as broker
        require(broker.pilot_delta(BrokerRead(api), entry) == (entry["path"], entry["blob"]),
                "native v3 member full immutable tree delta differs")
    reviews(api, entry, p, start, pair["policy"], app)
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


def verify_coverage(api, pair, record, jobs, artifacts, member_entries=None):
    entries = pair["entries"] if member_entries is None else member_entries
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
            and all(files.get(e["path"]) == e["blob"] for e in entries),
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


def raw_member_coverage(api, pair, record, jobs, artifacts, entries):
    """Read actual raw assigned pilot tests, not merely the coverage aggregate."""
    plan_bytes, _ = artifact(api, record, jobs, artifacts,
                             f"application-evidence-plan-attempt-{pair['attempt']}",
                             PLAN, ("plan.json", "job.json", "events.jsonl"), pair)
    plan = decode(plan_bytes["plan.json"])
    inventory, _, _ = ci.observe([decode(line) for line in plan_bytes["events.jsonl"].splitlines()],
                                "discover", plan["seed"])
    require(Counter(map(tuple, plan["identities"])) == inventory,
            "actual pilot ordinary inventory changed")
    required, proven, proofs = {e["path"] for e in entries}, set(), []
    for n, files in enumerate(plan["shards"], 1):
        relevant = required.intersection(files)
        if not relevant:
            continue
        raw, art = artifact(api, record, jobs, artifacts,
                            f"application-evidence-{n}-attempt-{pair['attempt']}",
                            ci.CAPACITY + f"Test shard {n}", ("job.json", "events.jsonl"), pair)
        observed, _, _ = ci.observe_shard([decode(line) for line in raw["events.jsonl"].splitlines()],
                                         plan["seed"], inventory, files, n)
        for path in relevant:
            identities = [key for key in inventory if key[0] == path]
            require(identities and all(observed[key] == 1 for key in identities) and path not in proven,
                    "actual pilot member test not executed exactly once")
            proven.add(path)
        proofs.append(art)
    require(required == proven, "raw assigned pilot member execution evidence missing")
    return proofs


def exact_ref(api, ref):
    row = api.get(f"git/ref/{quote(ref, safe='/')}")
    require(row.get("ref") == "refs/" + ref and row.get("object", {}).get("type") == "commit"
            and oid(row["object"]["sha"]), "exact ordinary pilot named ref differs")
    return row["object"]["sha"]


def exact_pr_run(record, pr, head):
    return (isinstance(record, dict) and integer(record.get("id"))
            and record.get("event") == "pull_request" and record.get("head_sha") == head
            and isinstance(record.get("path"), str) and record["path"].split("@")[0] == WORKFLOW
            and record.get("repository", {}).get("id") == REPO_ID
            and record.get("head_repository", {}).get("id") == REPO_ID
            and isinstance(record.get("pull_requests"), list)
            and len(record["pull_requests"]) == 1 and record["pull_requests"][0].get("number") == pr
            and integer(record.get("run_attempt")) and integer(record.get("workflow_id"))
            and integer(record.get("check_suite_id")))


def latest_pr_run(api, pr, head, record):
    rows = api.get("actions/workflows/foundation-integrity.yml/runs?"
                   f"event=pull_request&head_sha={head}&per_page=100")
    values = rows.get("workflow_runs")
    require(isinstance(values, list) and type(rows.get("total_count")) is int
            and 0 < rows["total_count"] == len(values) <= 100
            and all(exact_pr_run(row, pr, head) for row in values)
            and len({row["id"] for row in values}) == len(values)
            and all(same(values[0].get(k), record.get(k)) for k in (
                "id", "run_attempt", "head_sha", "head_branch", "event", "path", "workflow_id",
                "check_suite_id", "status", "conclusion", "run_started_at", "created_at", "updated_at"))
            and all(timestamp(row["created_at"]) <= timestamp(record["created_at"]) for row in values),
            "ordinary exact pilot Foundation run is superseded or ambiguous")


def ordinary_source(api, pr, head):
    """Exact live ordinary PR preview (never synthesize a merge-group identity)."""
    from tools import merge_group_broker as broker
    p = api.get(f"pulls/{pr}")
    require(p.get("number") == pr and p.get("state") == "open" and p.get("merged") is False
            and p.get("draft") is False and accounts.pr_account(p.get("user", {})) == accounts.AGENT_LOGIN
            and p["head"]["sha"] == head and p["base"]["ref"] == PILOT
            and all(side["repo"]["id"] == REPO_ID and side["repo"]["full_name"] == REPO
                    for side in (p["base"], p["head"])), "ordinary pilot source not exact ready canonical PR")
    no_hold(p)
    base = exact_ref(api, "heads/" + PILOT)
    preview = exact_ref(api, f"pull/{pr}/merge")
    require(p.get("merge_commit_sha") == preview and oid(preview)
            and exact_ref(api, "heads/" + p["head"]["ref"]) == head
            and exact_ref(api, f"pull/{pr}/head") == head,
            "ordinary pilot source/preview refs moved")
    _, tree, parents = broker.commit_tuple(BrokerRead(api), preview)
    require(parents == [base, head], "ordinary preview is not exact current B/H")
    _, source_tree, _ = broker.commit_tuple(BrokerRead(api), head)
    c = commit(api, head, source_tree)
    require(accounts.pr_account(c.get("committer", {})) == accounts.AGENT_LOGIN
            and c["commit"]["verification"].get("verified") is True
            and c["commit"]["verification"].get("reason") == "valid",
            "ordinary pilot current source not independently reviewable signed agent head")
    path, blob = broker.pilot_delta(BrokerRead(api), {
        "base": base, "source_head": head, "candidate": preview, "tree": tree})
    files = api.pages(f"pulls/{pr}/files?per_page=100")
    require(type(p.get("changed_files")) is int and p["changed_files"] == 1
            and isinstance(files, list) and len(files) == 1
            and files[0].get("filename") == path and files[0].get("sha") == blob
            and files[0].get("status") == "added" and "previous_filename" not in files[0],
            "ordinary PR differs from sole exact synthetic TEST addition")
    pair = {"kind": "integration-pair-v1", "repository": REPO, "pr": pr,
            "repository_id": REPO_ID, "head_repository_id": REPO_ID,
            "head_repository": REPO, "base_ref": PILOT, "head_ref": p["head"]["ref"],
            "base": base, "head": head, "sha": preview, "tree": tree, "event_base": base}
    return p, pair, {"pr": pr, "source_head": head, "path": path, "blob": blob}


def ordinary_foundation_context(api, foundation, head, preview):
    """Fresh unique actual source-H Foundation producer, no competing P context."""
    require(oid(head) and oid(preview) and head != preview
            and foundation.get("head_sha") == head and foundation.get("name") == FOUNDATION
            and foundation.get("app", {}).get("id") == GITHUB_ACTIONS_APP
            and foundation.get("status") == "completed" and foundation.get("conclusion") == "success"
            and integer(foundation.get("id")), "wrong actual ordinary Foundation source context")
    for candidate in (head, preview):
        response = api.get(f"commits/{candidate}/check-runs?"
                           + urlencode({"check_name": FOUNDATION, "filter": "all", "per_page": 100}))
        rows = response.get("check_runs")
        require(isinstance(rows, list) and type(response.get("total_count")) is int
                and response["total_count"] == len(rows)
                and (len(rows) == 1 and same(rows[0], foundation) if candidate == head else not rows),
                "actual ordinary provider required-check commit ambiguous or changed")
    require(same(foundation, api.get(f"check-runs/{foundation['id']}")),
            "actual ordinary Foundation check changed during unique context readback")


def ordinary_evidence(api, pr, head, run):
    """Actual source-H check and P checkout/coverage on current pilot base."""
    p, pair, member = ordinary_source(api, pr, head)
    record = api.get(f"actions/runs/{run}")
    require(exact_pr_run(record, pr, head) and record["id"] == run
            and record["status"] == "completed" and record["conclusion"] == "success",
            "exact ordinary pilot Foundation prequalification is not green")
    latest_pr_run(api, pr, head, record)
    pair.update(run=run, attempt=record["run_attempt"])
    jobs, artifacts = provider_cohort(api, record, head, "success")
    checkout_jobs(api, pair, jobs, True)
    step_passed(jobs, ROUTE, "Bind current named refs to the immutable integration checkout")
    step_passed(jobs, FOUNDATION, "Recheck named refs before reporting a current pair")
    coverage = verify_coverage(api, pair, record, jobs, artifacts, [member])
    proof = [*coverage.pop("artifacts"), *raw_member_coverage(api, pair, record, jobs, artifacts, [member])]
    foundation = api.get(f"check-runs/{jobs[FOUNDATION]['id']}")
    require(foundation.get("head_sha") == head and foundation.get("app", {}).get("id") == GITHUB_ACTIONS_APP
            and foundation.get("id") == jobs[FOUNDATION]["id"]
            and foundation.get("check_suite", {}).get("id") == record["check_suite_id"]
            and foundation.get("name") == FOUNDATION and foundation.get("conclusion") == "success"
            and foundation.get("status") == "completed",
            "ordinary required Foundation is not the authentic source-H check")
    # Qualification has one tested source-H semantics; if P has competing
    # required-check state, never guess which source the provider enforces.
    ordinary_foundation_context(api, foundation, head, pair["sha"])
    current, live_pair, live_member = ordinary_source(api, pr, head)
    require(same(current, p) and same(live_pair, {k: v for k, v in pair.items() if k not in ("run", "attempt")})
            and same(live_member, member) and same(record, api.get(f"actions/runs/{run}"))
            and same(foundation, api.get(f"check-runs/{foundation['id']}")),
            "ordinary exact source, preview, run or required check drifted")
    latest_pr_run(api, pr, head, record)
    ordinary_foundation_context(api, foundation, head, pair["sha"])
    return {"binding": pair, "member": member, "pr": p, "record": record,
            "foundation": foundation, "coverage": coverage, "artifacts": proof}


def prequalification(api, ruleset_id, pr, head, run, app, plane_decision):
    """Read-only exact founder scope draft, not approval or permission to enqueue."""
    require(isinstance(plane_decision, str) and UUID.fullmatch(plane_decision),
            "exact owner-authorized Plane decision required")
    witness = policy_witness(api, ruleset_id, pr, head, app)
    evidence = ordinary_evidence(api, pr, head, run)
    entry = {**evidence["member"], "plane_decision": plane_decision}
    require(same(witness, policy_witness(api, ruleset_id, pr, head, app)),
            "actual dual admin policy changed across ordinary prequalification")
    return {"schema": PREQUAL_KIND, "binding": evidence["binding"], "scope": scope_expected(entry, witness, app),
            "foundation_check": evidence["foundation"]["id"], "coverage": evidence["coverage"],
            "artifacts": evidence["artifacts"], "authority": "DRAFT_ONLY_INDEPENDENT_APPROVAL_REQUIRED"}


def ordinary_authority_check(api, head, preview, app):
    """Actual unique ordinary H-check; no P or G context/producer fallback."""
    from tools import merge_group_prequeue as prequeue
    query = urlencode({"check_name": contract.CHECK_NAME, "filter": "all", "per_page": 100})
    responses = [api.get(f"commits/{sha}/check-runs?{query}") for sha in (head, preview)]
    for response, count in zip(responses, (1, 0), strict=True):
        require(isinstance(response.get("check_runs"), list) and type(response.get("total_count")) is int
                and response["total_count"] == len(response["check_runs"]) == count,
                "ordinary authority check commit or producer ambiguous")
    row = responses[0]["check_runs"][0]
    initial, document = prequeue.owned(row, app, head)
    require(row["status"] == "completed" and row["conclusion"] == "success"
            and document["schema"] == prequeue.FINAL and same(row, api.get(f"check-runs/{row['id']}")),
            "actual exact ordinary source-H App check not terminal green")
    return row, initial, document


def prequeue_ready(api, ruleset_id, pr, head, run, app):
    """Independent founder readback immediately before exact native enqueue.

    Does not enqueue, grant new scope or turn the ordinary check into G
    authority. The actual subsequent merge_group requires its own two checks.
    """
    evidence = ordinary_evidence(api, pr, head, run)
    q1, current_policy = rule_snapshot(api, ruleset_id, pr, app)
    p, pair, item = evidence["pr"], evidence["binding"], evidence["member"]
    queue_pr = q1["pullRequest"]
    require(queue_pr["number"] == pr and queue_pr["headRefOid"] == head
            and queue_pr["baseRefName"] == PILOT and queue_pr["state"] == "OPEN"
            and queue_pr["isDraft"] is False and queue_pr["isInMergeQueue"] is False
            and queue_pr["mergeQueueEntry"] is None,
            "ordinary target already queued or provider identity changed")
    check, initial, doc = ordinary_authority_check(api, head, pair["sha"], app)
    admission = initial["admission"]
    require(same(admission["binding"], pair) and same(admission["member"], item)
            and same(admission["policy"], current_policy)
            and same(admission["foundation"], evidence["foundation"])
            and same(admission["coverage"], evidence["coverage"])
            and same(admission["artifacts"], evidence["artifacts"])
            and admission["queue_id"] == q1["pilotQueue"]["id"],
            "ordinary terminal App witness differs from independent exact current evidence")
    entry = {**item, "author": accounts.AGENT_LOGIN, "scope_review": admission["scope_review"],
             "approval_review": admission["approval_review"], "scope_sha256": admission["scope_sha256"],
             "plane_decision": admission["plane_decision"]}
    reviews(api, entry, p, timestamp(check["started_at"]), current_policy, app,
            not_before=timestamp(evidence["foundation"]["completed_at"]))
    active = q1["pilotQueue"]["entries"]["nodes"]
    prior = admission["prior"]
    require(len(active) == len(prior) <= 1, "ordinary currently allowed predecessor membership changed")
    for row, expected in zip(active, prior, strict=True):
        require(row["id"] == expected["entry_id"] and row["position"] == expected["position"]
                and row["pullRequest"]["number"] == expected["pr"]
                and row["pullRequest"]["headRefOid"] == expected["source_head"]
                and row["pullRequest"]["baseRefName"] == PILOT
                and row["baseCommit"]["oid"] == expected["base"]
                and row["headCommit"]["oid"] == expected["candidate"],
                "ordinary current exact predecessor differs from prior App admission")
        previous_pr = member(api, {"policy":current_policy}, expected, timestamp(check["started_at"]), app)
        require(previous_pr.get("state") == "open" and previous_pr.get("merged") is False,
                "ordinary allowed predecessor no longer open and queued")
    q2, fresh = rule_snapshot(api, ruleset_id, pr, app)
    p2, live_pair, live_member = ordinary_source(api, pr, head)
    require(same(q1, q2) and same(fresh, current_policy)
            and same(p,p2) and same(live_member,item)
            and same(live_pair,{k:v for k,v in pair.items() if k not in ("run","attempt")})
            and same(evidence["record"],api.get(f"actions/runs/{run}"))
            and same(evidence["foundation"],api.get(f"check-runs/{evidence['foundation']['id']}"))
            and same(check,ordinary_authority_check(api,head,pair["sha"],app)[0]),
            "ordinary current source, policy, check or queue changed during final readback")
    latest_pr_run(api,pr,head,evidence["record"])
    reviews(api,entry,p2,timestamp(check["started_at"]),fresh,app,
            not_before=timestamp(evidence["foundation"]["completed_at"]))
    ordinary_foundation_context(api,evidence["foundation"],head,pair["sha"])
    return {"schema":"newyou-queue-ordinary-ready/v1","binding":pair,"authority_check":check["id"],
            "foundation_check":evidence["foundation"]["id"],"admission_sha256":policy.digest(admission),
            "scope_review":entry["scope_review"],"approval_review":entry["approval_review"],
            "policy":current_policy,"status":"exact_ordinary_ready_for_separate_native_enqueue",
            "scope":"isolated pilot only; genuine new merge_group must independently pass both checks"}


def authority_check(api, group, app):
    """Actual complete unique App producer on exact G, not ordinary H."""
    from tools import merge_group_broker as broker
    response = api.get(f"commits/{group}/check-runs?"
                       + urlencode({"check_name": contract.CHECK_NAME, "filter": "all", "per_page": 100}))
    rows = response.get("check_runs")
    require(isinstance(rows, list) and type(response.get("total_count")) is int
            and response["total_count"] == len(rows) == 1, "missing, mixed or duplicate actual authority check")
    row = rows[0]
    proof, document = broker.owned_authority(row, app, group)
    fresh = api.get(f"check-runs/{proof['check_id']}")
    require(same(row, fresh), "actual authority App check changed between provider reads")
    return row, proof, document


def read_binding_v3(api, run, group, success, app):
    """Historical post-result evidence does not require deleted native ref.

    It authenticates the actual same-attempt event/binding, exact Foundation
    cohort and raw test identities, and the independent terminal App check.
    The App's short TTL is assessed at its provider-reported completion, not
    falsely refreshed by a later external read. No writes or gate authority.
    """
    from tools import merge_group_broker as broker
    configured = actual_app_config(api, app)
    record, jobs, artifacts = provider_run(api, run, group, "success" if success else "failure")
    suffix = f"{run}-{record['run_attempt']}"
    step_passed(jobs, ROUTE, "Bind current named refs to the immutable integration checkout")
    step_passed(jobs, ROUTE, ROUTE_UPLOAD)
    initial, bind_art = artifact(api, record, jobs, artifacts, f"queue-binding-{suffix}",
                                 ROUTE, ("binding.json",))
    pair = binding(decode(initial["binding.json"]), run, group, app)
    require(pair["attempt"] == record["run_attempt"]
            and record["head_branch"] == pair["group_ref"].removeprefix("refs/heads/"),
            "provider v3 attempt or native branch differs")
    # Broker event authenticator requires the real route's upload and
    # check App15368, actual source/parent object and artifact bytes. It can
    # verify completed route events without the deleted transient group ref.
    event, event_art = broker.authenticate_event(BrokerRead(api), record)
    contract.match_event(pair, event, app)
    checkout_jobs(api, pair, jobs, success)
    row, app_proof, document = authority_check(api, group, app)
    witness = app_proof["authority"]
    contract.match_event(witness["binding"], event, app)
    require(same(witness["binding"], pair) and row["status"] == "completed"
            and row["conclusion"] == ("success" if success else "failure")
            and timestamp(record["run_started_at"]) <= timestamp(row["started_at"])
            <= timestamp(row["completed_at"])
            and abs((timestamp(row["completed_at"]) - timestamp(document["completed_at"])).total_seconds()) <= 2,
            "terminal App authority is not bound to exact v3 group or chronology")
    require(timestamp(artifacts[f"queue-event-{suffix}"]["created_at"]) <= timestamp(witness["admitted_at"])
            <= timestamp(artifacts[f"queue-binding-{suffix}"]["created_at"])
            and timestamp(row["started_at"]) <= timestamp(artifacts[f"queue-binding-{suffix}"]["created_at"]) + timedelta(seconds=2),
            "App admission does not follow genuine route event and precede binding artifact")
    foundation = api.get(f"check-runs/{jobs[FOUNDATION]['id']}")
    require(foundation.get("id") == jobs[FOUNDATION]["id"]
            and foundation.get("head_sha") == group and foundation.get("app", {}).get("id") == GITHUB_ACTIONS_APP
            and foundation.get("check_suite", {}).get("id") == record["check_suite_id"]
            and foundation.get("status") == "completed"
            and foundation.get("conclusion") == ("success" if success else "failure")
            and timestamp(foundation.get("completed_at")) == timestamp(jobs[FOUNDATION]["completed_at"]),
            "actual Foundation terminal check differs")
    proof = [event_art, bind_art]
    coverage = result = None
    if success:
        step_passed(jobs, FOUNDATION, "Recheck named refs before reporting a current pair")
        step_passed(jobs, FOUNDATION, FINAL_UPLOAD)
        raw, final_art = artifact(api, record, jobs, artifacts, f"queue-integration-{suffix}",
                                  FOUNDATION, ("queue.json",))
        result = final_receipt(decode(raw["queue.json"]), pair, app)
        coverage = verify_coverage(api, pair, record, jobs, artifacts)
        proof.extend([final_art, *coverage.pop("artifacts"),
                      *raw_member_coverage(api, pair, record, jobs, artifacts, pair["entries"])])
        normalized = {"verdict": "complete", "binding_sha256": policy.digest(pair),
                      "run": run, "attempt": pair["attempt"], "ordinary_tests": coverage["tests"],
                      "studio_tests": coverage["studio"],
                      "coverage_sha256": policy.digest({"coverage": coverage, "artifacts": proof})}
        final = result["broker"]
        require(timestamp(final["authority"]["observation"]["observed_at"])
                <= timestamp(artifacts[f"queue-integration-{suffix}"]["created_at"]),
                "Foundation authority observation postdates actual final artifact")
        # Re-evaluate the same pure completion contract at the actual
        # terminal observation's provider completion. The token is not
        # replayed as a fresh admission, even when external proof is later.
        now = timestamp(row["completed_at"])
        decision = contract.authorize_completion(
            final, result, record, foundation, normalized, app_proof,
            expected_app=app, event=event, now=now)
        require(document["schema"] == broker.FINAL_SCHEMA and same(document["completion"], decision)
                and same(document["foundation"], {"run": run, "attempt": pair["attempt"],
                    "check_id": foundation["id"], "coverage": normalized, "artifacts": proof})
                and timestamp(witness["observation"]["observed_at"]) <= timestamp(document["completed_at"]),
                "terminal App completion differs from independent raw Foundation and prior pending witness")
    else:
        require(document["schema"] == broker.FAILURE_SCHEMA
                and document["reason"] == "actual_authority_unverified_or_superseded",
                "negative v3 result lacks exact independently terminal non-green App witness")
    fresh_record, fresh_jobs, fresh_artifacts = provider_run(api, run, group,
                                                            "success" if success else "failure")
    require(same(fresh_record, record) and same(fresh_jobs, jobs) and same(fresh_artifacts, artifacts)
            and same(foundation, api.get(f"check-runs/{foundation['id']}"))
            and same(row, authority_check(api, group, app)[0])
            and same(configured, actual_app_config(api, app)),
            "v3 native evidence, App authority or configuration changed")
    observed = witness["observation"]
    app_terminal = {"check_id": app_proof["check_id"], "completed_at": row["completed_at"],
                    "conclusion": row["conclusion"], "document_sha256": policy.digest(document),
                    "current_base": observed["current_base"], "landed_prefix": observed["landed_prefix"]}
    return pair, jobs, record, result, coverage, proof, app_terminal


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


def verify_observed_landed_prefix(results, root, *witnesses):
    """Every authenticated earlier and later observed merge SHA must be actual.

    Same-tree alternate merge SHA is permitted only when no authentic
    observation claimed the generated candidate already landed.
    """
    actual = [row["merge_sha"] for row in results]
    for witness in witnesses:
        require(isinstance(witness, dict) and isinstance(witness.get("landed_prefix"), list),
                "missing authenticated landed-prefix observation")
        prefix = witness["landed_prefix"]
        require(len(prefix) < len(actual) and same(prefix, actual[:len(prefix)])
                and witness.get("current_base") == (prefix[-1] if prefix else root),
                "witness landed prefix differs from actual provider merge")


def v3_rejection_chronology(foundation, terminal, removed_at):
    """Actual required Foundation failure can eject before App cleanup.

    Never claim the App caused the ejection or was already terminal when
    the provider removed the entry if it actually completed afterward.
    """
    removal = timestamp(removed_at)
    require(timestamp(foundation["completed_at"]) <= removal
            and terminal["conclusion"] == "failure",
            "v3 negative requires actual Foundation failure before removal and exact terminal App failure")
    if timestamp(terminal["completed_at"]) <= removal:
        return "both_required_checks_non_green_before_removal"
    return "foundation_failure_before_removal_app_failure_confirmed_after"


def collect(api, run, group, ruleset_id, prior_runs=None, rejected_pr=None, app=None):
    accounts.pr_account(api.fresh_user())
    success = rejected_pr is None
    prior_runs = prior_runs or {}
    if app is None:
        pair, jobs, record, witness, coverage, artifacts = read_binding(api, run, group, success)
        terminal = None
    else:
        pair, jobs, record, witness, coverage, artifacts, terminal = read_binding_v3(api, run, group, success, app)
    last = pair["entries"][-1]
    q, actual_policy = rule_snapshot(api, ruleset_id, last["pr"], app)
    require(q["pilotQueue"]["id"] == pair["queue_id"] and same(actual_policy, pair["policy"]),
            "actual full admin policy revision or native queue identity differs")
    start = timestamp(record.get("run_started_at"))
    require(start <= timestamp(jobs[ROUTE]["started_at"]), "group route started before the recorded run")
    prs = [member(api, pair, e, start, app) for e in pair["entries"]]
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
        earlier_observed = []
        for i, entry in enumerate(pair["entries"][:-1]):
            if app is None:
                prev, prev_jobs, prev_record, prev_witness, prev_coverage, prev_art = read_binding(
                    api, prior_runs[entry["pr"]], entry["candidate"], True)
                prev_terminal = None
            else:
                prev, prev_jobs, prev_record, prev_witness, prev_coverage, prev_art, prev_terminal = read_binding_v3(
                    api, prior_runs[entry["pr"]], entry["candidate"], True, app)
            require(same(prev["entries"], pair["entries"][:i + 1])
                    and prev["base"] == pair["base"] and prev["queue_id"] == pair["queue_id"]
                    and same(prev["policy"], pair["policy"]),
                    "preceding group proof does not bind identical ordered member prefix and policy")
            prior_start = timestamp(prev_record.get("run_started_at"))
            require(prior_start <= timestamp(prev_jobs[ROUTE]["started_at"]),
                    "preceding group route started before the recorded run")
            for previous_entry, previous_pr in zip(prev["entries"], prs[:i + 1], strict=True):
                reviews(api, previous_entry, previous_pr, prior_start, prev["policy"], app)
            prior_records.append(prev_record)
            gates.append(prev_jobs[FOUNDATION] if prev_terminal is None else
                         max((prev_jobs[FOUNDATION], prev_terminal), key=lambda row: timestamp(row["completed_at"])))
            prior = {"run": prev["run"], "attempt": prev["attempt"],
                     "coverage": prev_coverage, "artifacts": prev_art}
            if prev_terminal is not None:
                prior["authority"] = prev_terminal
            earlier_observed.append((i + 1, prev_witness, prev_terminal))
            earlier.append(prior)
        final_gate = jobs[FOUNDATION] if terminal is None else max(
            (jobs[FOUNDATION], terminal), key=lambda row: timestamp(row["completed_at"]))
        results = landed(api, pair["entries"], prs, gates + [final_gate], pair["base"])
        require(tip["commit"]["sha"] == results[-1]["merge_sha"],
                "pilot tip differs from exact landed member sequence")
        # Legacy only observes Foundation. V3 independently observes a
        # later native prefix, which may legitimately have advanced; BOTH
        # exact observed SHA sequences and current-base values must match.
        if app is None:
            for i, sha in enumerate(witness["landed_prefix"]):
                require(results[i]["merge_sha"] == sha, "witness landed prefix differs from actual provider merge")
        else:
            verify_observed_landed_prefix(results, pair["base"], witness, terminal)
            for length, earlier_witness, earlier_terminal in earlier_observed:
                verify_observed_landed_prefix(results[:length],pair["base"],earlier_witness,earlier_terminal)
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
        if app is not None:
            outcome["negative_chronology"] = v3_rejection_chronology(jobs[FOUNDATION],terminal,removed["createdAt"])
    fresh_q, fresh_policy = rule_snapshot(api, ruleset_id, last["pr"], app)
    require(same(q, fresh_q) and same(actual_policy, fresh_policy)
            and same(record, api.get(f"actions/runs/{run}"))
            and api.get(f"branches/{PILOT}")["commit"]["sha"] == tip["commit"]["sha"]
            and all(api.get(f"pulls/{e['pr']}") == p for e,p in zip(pair["entries"], prs, strict=True)),
            "provider group, rules or result changed during evidence collection")
    for entry, pr in zip(pair["entries"], prs, strict=True):
        reviews(api, entry, pr, start, pair["policy"], app)
    # Final recheck includes every preceding cohort used to justify a merge.
    for checked in [*prior_records, record]:
        require(same(checked, api.get(f"actions/runs/{checked['id']}")),
                "group run changed after review collection")
        latest_group_run(api, checked)
    final_q, final_policy = rule_snapshot(api, ruleset_id, last["pr"], app)
    require(same(q, final_q) and same(actual_policy, final_policy),
            "actual full admin rule revision changed after final review/run checks")
    result = {"schema": RESULT_KIND if app is None else BROKER_RESULT_KIND,
              "scope": "WELL-571 isolated pilot, not main authority",
              "binding": pair, "ruleset": ruleset_id, "required_check": jobs[FOUNDATION]["id"],
              "artifacts": artifacts, "local": "NOT_RUN", "human": "NOT_CLAIMED",
              "pilot_tip": tip["commit"]["sha"], **outcome}
    if app is not None:
        result["authority"] = terminal
        # Final exact current terminal check reads for every used member group.
        for ancestor in [*outcome.get("prior_groups", []), {"authority": terminal, "run": run}]:
            bound_group = next(r["head_sha"] for r in [*prior_records, record] if r["id"] == ancestor["run"])
            actual, current_proof, doc = authority_check(api, bound_group, app)
            expected = ancestor["authority"]
            observation = current_proof["authority"]["observation"]
            require(actual["id"] == expected["check_id"] and actual["conclusion"] == expected["conclusion"]
                    and actual["completed_at"] == expected["completed_at"]
                    and policy.digest(doc) == expected["document_sha256"]
                    and same(observation["landed_prefix"],expected["landed_prefix"])
                    and observation["current_base"] == expected["current_base"],
                    "terminal exact App authority changed after native result checks")
    return result


def main(argv=None, provider=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("result", "rejected", "policy", "prequal", "prequeue-ready"))
    parser.add_argument("--run", type=int)
    parser.add_argument("--group")
    parser.add_argument("--ruleset", required=True, type=int)
    parser.add_argument("--prior-run", action="append", default=[], metavar="PR=RUN")
    parser.add_argument("--pr", type=int, help="required for policy witness or rejected singleton")
    parser.add_argument("--head", help="exact source head for policy/prequalification")
    parser.add_argument("--app-id", type=int)
    parser.add_argument("--installation-id", type=int)
    parser.add_argument("--app-slug")
    parser.add_argument("--plane-decision", help="already authorized exact internal pilot decision UUID")
    args = parser.parse_args(argv)
    try:
        supplied = [args.app_id, args.installation_id, args.app_slug]
        app = None
        if any(v is not None for v in supplied):
            require(all(v is not None for v in supplied), "explicit complete dedicated App identity required")
            app = contract.app_config({"id": args.app_id, "installation_id": args.installation_id,
                                      "slug": args.app_slug, "repository_id": REPO_ID})
        if args.mode == "prequeue-ready":
            require(app is not None and integer(args.ruleset) and integer(args.pr) and oid(args.head)
                    and integer(args.run) and args.group is None and not args.prior_run
                    and args.plane_decision is None,
                    "ordinary source-H check readback requires exact App/PR/head/run/ruleset")
            print(json.dumps(prequeue_ready(provider or GitHub(), args.ruleset, args.pr, args.head,
                                            args.run, app), indent=2, sort_keys=True))
            return 0
        if args.mode == "prequal":
            require(app is not None and integer(args.ruleset) and integer(args.pr) and oid(args.head)
                    and integer(args.run) and args.group is None and not args.prior_run,
                    "v3 ordinary prequalification requires exact app/PR/head/run/ruleset")
            print(json.dumps(prequalification(provider or GitHub(), args.ruleset, args.pr, args.head,
                                              args.run, app, args.plane_decision), indent=2, sort_keys=True))
            return 0
        require(args.plane_decision is None, "Plane scope decision belongs only to prequalification")
        if args.mode == "policy":
            require(integer(args.ruleset) and integer(args.pr) and oid(args.head)
                    and args.run is None and args.group is None and not args.prior_run,
                    "policy requires only exact ruleset, PR and source head")
            print(json.dumps(policy_witness(provider or GitHub(), args.ruleset, args.pr, args.head, app),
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
                        prior_runs=prior, rejected_pr=args.pr, app=app)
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
