"""Read-only hosted evidence for explicitly eligible ordinary NewYou PRs.

The counterpart's exact-head scope review records the live Plane determination,
not merge approval. GitHub's protected merge and independent Master Gate remain
the delivery authority. No local receipt is constructed or imported.
"""
from collections import Counter
import hashlib
import io
import json
from pathlib import PurePosixPath
import re
import subprocess
import zipfile

from tools import ci_attestation, ci_pair, exunit_ci, newyou_attest
from tools.foundation_integrity_routing import (
    classify_changed_paths, classify_deep_application_changes, classify_hex_audit_changes,
)

REPO = newyou_attest.REPOSITORY
REPO_ID = newyou_attest.REPOSITORY_ID
SCHEMA = "newyou-hosted-scope/v1"
CAPACITY = exunit_ci.CAPACITY
SHARDS = exunit_ci.SHARDS
SHA = re.compile(r"[0-9a-f]{40}")
DIGEST = re.compile(r"[0-9a-f]{64}")
UUID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
MAX_ARTIFACT = 8 * 1024 * 1024
# Ordinary paths only. A clean hosted check cannot authorize changes to its own
# verifier, routing, toolchain, infrastructure, policy or committed-state proof.
PREFIXES = {
    "lib/new_you/": (".ex",), "lib/new_you_web/": (".ex", ".heex"),
    "test/new_you/": ("_test.exs",), "test/new_you_web/": ("_test.exs",),
    "assets/css/": (".css",), "assets/js/": (".js",), "priv/gettext/": (".po", ".pot"),
}
# All migration/resource-snapshot changes can affect committed-state proof and
# stay local. Do not infer safety from filenames: WELL-558 includes separately
# named receipts/events migrations, not only things named Studio.
LOCAL_TOKEN = re.compile(r"(?:^|[/_.-])(?:studio|programme|programmes|identity|audit|privileged|security|campaign)(?:[/_.-]|$)", re.ASCII)
REGULAR_MODES = {"100644", "100755"}
LOCAL_PREFIXES = (
    "lib/new_you/programmes", "lib/new_you/identity", "lib/new_you/audit",
    "lib/new_you/local_config", "lib/new_you/application", "lib/new_you/repo",
    "lib/new_you/persistence", "lib/new_you/secrets", "lib/new_you/campaign_",
    "lib/new_you_web/controllers/studio", "lib/new_you_web/live/studio",
    "lib/new_you_web/router", "lib/new_you_web/endpoint",
    "test/new_you/programmes", "test/new_you/identity", "test/new_you/audit",
    "test/new_you/local_config", "test/new_you/bootstrap", "test/new_you/campaign_",
    "test/new_you/persistence", "test/new_you/proof", "test/new_you/security",
    "test/new_you_web/security",
    "docs/development/knowledge/identity.", "docs/development/knowledge/programmes.",
    "docs/development/knowledge/audit.", "docs/development/knowledge/proof.",
    "lib/new_you/proof", "lib/new_you_web/fixture_webhook", "lib/new_you_web/paystack_test_webhook",
)
# Extra required coverage is admitted only through actual successful, narrowly
# named steps of the unchanged, reviewed CI workflow; a job label alone cannot
# stand in for a focused assertion.
STEP_PROOFS = {
    (CAPACITY + "Static application checks", "Run canonical static obligations"),
    (CAPACITY + "Static application checks", "Verify actual pinned ExUnit event contract"),
    (CAPACITY + "DEV environment exclusion", "Prove TEST fixtures are absent in DEV"),
    (CAPACITY + "PROD environment exclusion", "Prove production checkout remains disabled"),
    (CAPACITY + "Integrated workload proof", "Run isolated workload proof"),
    (CAPACITY + exunit_ci.STUDIO_JOB, "Run Studio in owned disposable TEST"),
    *((CAPACITY + name, "Run isolated Paystack proof") for name in exunit_ci.PAYSTACK_JOBS.values()),
    (CAPACITY + "mix check.deep", "Run slower engineering gate"),
    ("Hex security audit / Fresh Hex advisory and retirement audit", "Audit committed lock with isolated pinned Hex"),
}
DISCOVERY = CAPACITY + "Discover application tests"
COVERAGE = CAPACITY + "Verify application coverage"
STUDIO = CAPACITY + exunit_ci.STUDIO_JOB
STUDIO_STEP = "Run Studio in owned disposable TEST"
STUDIO_ENTRIES = ("job.json", "cleanup.json", "discover.jsonl", "execute.jsonl")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_rows(rows, field):
    require(isinstance(rows, list) and all(isinstance(row, dict) and field in row for row in rows),
            "incomplete hosted metadata")
    result = {row[field]: row for row in rows}
    require(len(result) == len(rows), "duplicate hosted metadata")
    return result


def decode(raw):
    def unique(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "duplicate hosted JSON key")
        return result
    return json.loads(raw, object_pairs_hook=unique)


def ordinary_paths(paths, pr_number):
    require(isinstance(paths, list) and paths and len(set(paths)) == len(paths),
            "unknown or duplicate hosted scope paths")
    for path in paths:
        require(isinstance(path, str) and path == str(PurePosixPath(path)) and
                not path.startswith("/") and ".." not in PurePosixPath(path).parts
                and re.fullmatch(r"[a-z0-9_./-]+", path),
                "invalid hosted scope path")
        require(not path.startswith(LOCAL_PREFIXES) and not LOCAL_TOKEN.search(path),
                "scope requires local proof; consider affected committed-state contracts")
        knowledge = (path != "docs/development/knowledge/capability.schema.json"
                     and bool(re.fullmatch(r"docs/development/knowledge/[a-z0-9_]+(?:\.[a-z0-9_]+)+\.json", path)))
        require(path == "mix.lock" or knowledge or
                any(path.startswith(prefix) and path.endswith(extensions) for prefix, extensions in PREFIXES.items()),
                "scope outside ordinary CI-covered paths or file types; use local verification")
        require(not path.startswith(("test/new_you/", "test/new_you_web/")) or exunit_ci.test_file(path),
                "test path is not in the trusted ExUnit discovery grammar; use local verification")
    route = classify_changed_paths(paths, pr_number=pr_number)
    require(route["application_changes"] is True, "ordinary hosted scope has no required Application CI")
    # Architecture rule and verifier changes are not accepted by this route.
    # A material change to tested dependencies needs both hosted deep and audit.
    deep = classify_deep_application_changes(paths)
    audit = classify_hex_audit_changes(paths)
    require("mix.lock" not in paths or (deep and audit), "dependency change lacks deep/audit routing")
    return deep, audit



def change_modes(raw, paths):
    """Read no-rename raw Git diff, reject unusual object modes and paths.

    No path allowlist may accept an executable symlink, gitlink, mode-only
    transition, or deleted test. Compare the complete raw path set with the
    independently bound ordinary diff before requesting hosted CI.
    """
    require(isinstance(raw, str) and raw.endswith("\0"), "unavailable raw hosted change scope")
    entries = raw[:-1].split("\0")
    require(entries and len(entries) % 2 == 0, "malformed raw hosted change scope")
    result = {}
    for meta, path in zip(entries[::2], entries[1::2]):
        match = re.fullmatch(r":([0-9]{6}) ([0-9]{6}) ([0-9a-f]{40}) ([0-9a-f]{40}) ([AMD])", meta)
        require(match is not None and path not in result, "unknown mode/change or duplicate raw path")
        before, after, old_blob, new_blob, action = match.groups()
        require(before in REGULAR_MODES | {"000000"} and after in REGULAR_MODES | {"000000"}
                and (before == "000000") == (old_blob == "0"*40)
                and (after == "000000") == (new_blob == "0"*40),
                "non-regular Git object in hosted scope")
        require((action == "A" and before == "000000" and after in REGULAR_MODES)
                or (action == "D" and before in REGULAR_MODES and after == "000000")
                or (action == "M" and before == after and after in REGULAR_MODES and old_blob != new_blob),
                "unsupported raw mode or unsupported change type")
        require(not exunit_ci.test_file(path) or action != "D",
                "deleted test cannot be proven by hosted discovery; use scoped local proof")
        result[path] = {"mode": after, "blob": new_blob, "action": action}
    require(set(result) == set(paths), "raw Git changes differ from candidate diff")
    return result


def exact_binding(binding, ci, pr):
    require(binding["merge_base"] == binding["base"] and binding["tree"] == ci["tree"],
            "hosted verification requires an up-to-date branch and identical exact preview tree")
    require(ci["pr"] == pr["number"] and ci["head"] == binding["head"]
            and ci["base"] == binding["base"] and ci["candidate_parents"] == [binding["base"], binding["head"]]
            and ci["run_event"] == "pull_request" and ci.get("named_ref_witnesses") is True,
            "wrong or unauthenticated current candidate")
    return {"head": binding["head"], "base": binding["base"], "tree": ci["tree"], "candidate": ci["candidate"],
            "run": ci["run_id"], "attempt": ci["run_attempt"]}


def signed_author(api, pr, binding):
    author = newyou_attest.pr_account(pr["user"])
    commit = api(f'commits/{binding["head"]}')
    verification = commit.get("commit", {}).get("verification", {})
    require(commit.get("sha") == binding["head"]
            and commit.get("commit", {}).get("tree", {}).get("sha") == binding["tree"]
            and newyou_attest.pr_account(commit.get("committer", {})) == author
            and verification.get("verified") is True and verification.get("reason") == "valid",
            "signed exact head does not bind the authenticated PR author")
    return author


def step_passed(jobs, name, label):
    job = jobs.get(name, {})
    steps = unique_rows(job.get("steps"), "name")
    step = steps.get(label, {})
    require(job.get("status") == "completed" and job.get("conclusion") == "success"
            and step.get("status") == "completed" and step.get("conclusion") == "success",
            "missing or unsuccessful required hosted proof step")


def exact_run_jobs(api, pr, ci):
    run = api(f'actions/runs/{ci["run_id"]}')
    require(run.get("status") == "completed" and run.get("conclusion") == "success"
            and run.get("path", "").split("@")[0] == ".github/workflows/foundation-integrity.yml"
            and run.get("check_suite_id") == ci["check_suite_id"], "hosted workflow not complete and successful")
    # The shared native check binds attempt and named source/base association.
    ci_attestation._native_run_pair(run, ci, pr)
    rows = api(f'actions/runs/{ci["run_id"]}/attempts/{ci["run_attempt"]}/jobs?per_page=100')
    jobs = unique_rows(rows.get("jobs"), "name")
    require(rows.get("total_count") == len(jobs)
            and len({j["id"] for j in jobs.values()}) == len(jobs), "incomplete or duplicate hosted job list")
    actual = {name: {key: row.get(key) for key in ("id", "name", "status", "conclusion")}
              for name, row in jobs.items()}
    require(actual == unique_rows(ci["jobs"], "name"), "hosted job list changed after candidate verification")
    require(all(j.get("run_id") == ci["run_id"] and j.get("run_attempt") == ci["run_attempt"]
                and j.get("head_sha") == ci["head"] and
                (j.get("conclusion") == "skipped" or j.get("runner_group_name") == "GitHub Actions")
                for j in jobs.values()), "hosted job attempt, head or runner differs")
    return run, jobs


def scope_review(review, pr, ticket, facts, run):
    reviewer = newyou_attest.counterpart(pr["user"])
    require(newyou_attest.pr_account(review.get("user", {})) == reviewer
            and type(review.get("id")) is int and review["id"] > 0
            and review.get("state") == "COMMENTED" and review.get("commit_id") == facts["head"]
            and review.get("html_url") == f'https://github.com/{REPO}/pull/{pr["number"]}#pullrequestreview-{review["id"]}',
            "scope requires authenticated exact-head counterpart COMMENTED review")
    submitted = exunit_ci.timestamp(review.get("submitted_at"))
    # Bind the scope review to this completed run, not an old comment on a
    # reused head or earlier attempt. Native merge still checks latest push.
    updated = exunit_ci.timestamp(run.get("updated_at"))
    require(submitted is not None and updated is not None and submitted >= updated,
            "scope review predates the completed exact run")
    body = review.get("body")
    require(isinstance(body, str) and len(body) <= 65536, "scope record unavailable or oversized")
    record = decode(body)
    require(isinstance(record, dict) and set(record) == {
        "schema", "ticket", "plane_decision", "binding", "decision", "local_required",
        "unresolved_holds", "unknown_or_manual_required", "local_only_coverage_unaffected", "requirements"},
        "invalid hosted scope record")
    require(record["schema"] == SCHEMA and record["ticket"] == ticket and
            isinstance(record["plane_decision"], str) and UUID.fullmatch(record["plane_decision"])
            and isinstance(record["binding"], dict) and set(record["binding"]) == set(facts)
            and all(type(record["binding"][key]) is type(value) and record["binding"][key] == value
                    for key, value in facts.items()) and record["decision"] == "eligible"
            and record["local_required"] is False and record["unresolved_holds"] is False
            and record["unknown_or_manual_required"] is False and record["local_only_coverage_unaffected"] is True,
            "scope is stale, held, uncertain or requires local/manual proof")
    requirements = record["requirements"]
    require(isinstance(requirements, list) and 0 < len(requirements) <= 100,
            "missing acceptance-to-hosted-evidence mapping")
    criteria = unique_rows(requirements, "criterion")
    for key, row in criteria.items():
        require(isinstance(key, str) and re.fullmatch(r"[A-Za-z0-9_.-]{1,80}", key)
                and set(row) == {"criterion", "tests", "steps"}
                and isinstance(row["tests"], list) and isinstance(row["steps"], list)
                and 0 < len(row["tests"]) + len(row["steps"]) <= 100,
                "invalid or empty hosted criterion mapping")
    return record



def require_scope_current(api, pr, review):
    # A known newer independent changes-requested/dismissal or scope revision
    # cannot be hidden by passing an older valid review ID. The final native
    # gate independently enforces the latest decisive approval of the push.
    rows = api(f'pulls/{pr["number"]}/reviews?per_page=100')
    require(isinstance(rows, list) and len(rows) < 100
            and all(isinstance(row, dict) and type(row.get("id")) is int for row in rows),
            "scope review history unavailable or truncated")
    by_id = unique_rows(rows, "id")
    require(review["id"] in by_id and by_id[review["id"]].get("body") == review["body"]
            and by_id[review["id"]].get("commit_id") == review["commit_id"]
            and by_id[review["id"]].get("state") == "COMMENTED", "scope review no longer present")
    for row in rows:
        if row["id"] <= review["id"] or row.get("user", {}).get("id") != review["user"]["id"]:
            continue
        require(row.get("state") not in ("CHANGES_REQUESTED", "DISMISSED"),
                "newer independent blocking review")
        # A later explicit eligibility record supersedes the original even if
        # malformed or it refers to another source. Ordinary discussion does not.
        body = row.get("body")
        require(not isinstance(body, str) or SCHEMA not in body, "newer scope review supersedes eligibility")


def archive_data(artifact, names):
    size = artifact.get("size_in_bytes")
    digest = artifact.get("digest")
    require(type(size) is int and 0 < size <= MAX_ARTIFACT and
            isinstance(digest, str) and re.fullmatch(r"sha256:[0-9a-f]{64}", digest), "unbounded or unsigned artifact")
    try:
        data = subprocess.run(["gh", "api", f'repos/{REPO}/actions/artifacts/{artifact["id"]}/zip'],
                              check=True, capture_output=True, timeout=60).stdout
        require(len(data) == size and hashlib.sha256(data).hexdigest() == digest[7:],
                "hosted artifact byte digest or size differs")
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            entries = archive.infolist()
            require(len(entries) == len(names) and {info.filename for info in entries} == set(names)
                    and sum(info.file_size for info in entries) <= MAX_ARTIFACT
                    and all(not info.is_dir() and not info.flag_bits & 1 for info in entries),
                    "unexpected or unbounded hosted artifact entries")
            return {name: archive.read(name) for name in names}
    except (OSError, subprocess.SubprocessError, zipfile.BadZipFile, RuntimeError) as error:
        raise ValueError("cannot read verified hosted artifact") from error


def run_artifacts(api, pr, ci, jobs):
    response = api(f'actions/runs/{ci["run_id"]}/artifacts?per_page=100')
    artifacts = unique_rows(response.get("artifacts"), "name")
    require(response.get("total_count") == len(artifacts) and
            len({a["id"] for a in artifacts.values()}) == len(artifacts), "incomplete hosted artifact list")
    found = []
    for label, job_name in (("application-evidence-plan", DISCOVERY), ("application-timings", COVERAGE),
                            ("studio-proof", STUDIO)):
        name = f'{label}-attempt-{ci["run_attempt"]}'
        a = artifacts.get(name, {})
        origin = a.get("workflow_run", {})
        job = jobs[job_name]
        created = exunit_ci.timestamp(a.get("created_at"))
        started, completed = (exunit_ci.timestamp(job.get(key)) for key in ("started_at", "completed_at"))
        require(type(a.get("id")) is int and a["id"] > 0 and a.get("expired") is False
                and origin.get("id") == ci["run_id"] and origin.get("repository_id") == REPO_ID
                and origin.get("head_repository_id") == REPO_ID and origin.get("head_sha") == ci["head"]
                and origin.get("head_branch") == pr["head"]["ref"]
                and None not in (created, started, completed) and started <= created <= completed,
                "missing, expired, wrong origin/attempt or stale hosted coverage artifact")
        found.append(a)
    return found


def artifact_binding(pr, ci):
    return {"kind": "integration-pair-v1", "repository": REPO, "pr": pr["number"],
            "sha": ci["candidate"], "tree": ci["tree"], "base": ci["base"], "head": ci["head"],
            "repository_id": REPO_ID, "head_repository_id": REPO_ID, "base_ref": "main",
            "head_repository": REPO, "head_ref": pr["head"]["ref"], "run": ci["run_id"], "attempt": ci["run_attempt"]}



def studio_coverage(studio_bytes, report, discovery_metadata, pr, ci, jobs, tracked_blobs):
    """Require the actual independently verified WELL-569 owned-DB lane.

    Reuse its landed identity inventory validator on the authenticated bytes.
    No database command, synthetic marker, ZIP extraction or local evidence is
    used here. The coverage job also validates allocations across all proofs.
    """
    metadata = decode(studio_bytes["job.json"])
    cleanup = decode(studio_bytes["cleanup.json"])
    expected = artifact_binding(pr, ci)
    require(isinstance(metadata, dict) and all(type(metadata.get(k)) is type(v) and metadata[k] == v
                                                for k, v in expected.items())
            and metadata.get("runner") == jobs[STUDIO]["runner_name"],
            "Studio artifact candidate or runner binding differs")
    discovery = [decode(line) for line in studio_bytes["discover.jsonl"].splitlines()]
    execution = [decode(line) for line in studio_bytes["execute.jsonl"].splitlines()]
    inventory = exunit_ci.studio_inventory(discovery, execution)
    blob = tracked_blobs.get(exunit_ci.STUDIO_FILE)
    allocation = metadata.get("allocation")
    container = metadata.get("container")
    discovery_allocation = discovery_metadata.get("allocation")
    require(isinstance(blob, str) and SHA.fullmatch(blob) and metadata.get("file") == exunit_ci.STUDIO_FILE
            and metadata.get("blob") == blob and metadata.get("inventory_sha256") == inventory
            and type(metadata.get("seed")) is int and metadata["seed"] == exunit_ci.STUDIO_SEED
            and type(metadata.get("port")) is int and metadata["port"] == exunit_ci.STUDIO_PORT
            and type(metadata.get("postgres_version")) is int and metadata["postgres_version"] == 180006
            and ci_pair.same_json(metadata.get("controls"), exunit_ci.STUDIO_CONTROLS)
            and all(isinstance(value, str) and DIGEST.fullmatch(value)
                    for value in (allocation, container, discovery_allocation))
            and allocation != discovery_allocation,
            "Studio source, identity, controls or isolated allocation proof differs")
    expected_cleanup = {"allocation": allocation, "container": container, "port": exunit_ci.STUDIO_PORT,
                        "database_identity_verified": True, "owned_id_absent": True,
                        "allocation_label_absent": True, "owned_name_absent": True, "loopback_port_free": True}
    require(ci_pair.same_json(cleanup, expected_cleanup), "Studio owned disposable cleanup not proven")
    summary = {"tests": len(exunit_ci.studio_identities()), "file": exunit_ci.STUDIO_FILE, "blob": blob,
               "seed": exunit_ci.STUDIO_SEED, "inventory_sha256": inventory, "allocation": allocation, "cleanup": True}
    require(ci_pair.same_json(report.get("studio"), summary), "aggregate Studio receipt missing or misbound")
    # Do not expose allocation identifiers or raw test events in the handoff.
    return {"tests": summary["tests"], "inventory_sha256": inventory, "cleanup": True}


def coverage(plan_bytes, report_bytes, studio_bytes, pr, ci, jobs, tracked_blobs, requirements, changes):
    """Use the exact CI coverage verifier plus independent plan/report checks.

    The trusted unchanged coverage job validates every executed identity,
    assignment, allocation, success and attempt before generating report.json.
    This consumer verifies the discovery itself and binds specific acceptance
    identities to the resulting report; it never accepts a bare green quote.
    """
    plan = decode(plan_bytes["plan.json"])
    metadata = decode(plan_bytes["job.json"])
    report = decode(report_bytes["report.json"])
    expected = artifact_binding(pr, ci)
    for data in (metadata, report):
        require(isinstance(data, dict) and all(type(data.get(k)) is type(v) and data[k] == v
                                                for k, v in expected.items()),
                "coverage artifact candidate binding differs")
    require(metadata.get("runner") == jobs[DISCOVERY]["runner_name"], "discovery artifact runner differs")
    seed = plan.get("seed")
    require(type(seed) is int and seed >= 0 and type(metadata.get("seed")) is int and type(report.get("seed")) is int
            and seed == metadata["seed"] == report["seed"] and report.get("verdict") == "complete" and type(report.get("version")) is int
            and report["version"] == 1, "coverage is partial or uses different seed/schema")
    events = [decode(line) for line in plan_bytes["events.jsonl"].splitlines()]
    inventory, _, _ = exunit_ci.observe(events, "discover", seed)
    require(all(identity[0] != exunit_ci.STUDIO_FILE for identity in inventory),
            "ordinary discovery must remain marker-free; Studio proof is separate")
    rows = plan["identities"]
    require(isinstance(rows, list) and all(isinstance(row, list) and len(row) == 4 for row in rows)
            and Counter(map(tuple, rows)) == inventory and all(count == 1 for count in inventory.values()),
            "missing or duplicate hosted test identity")
    groups = plan["shards"]
    files = plan["files"]
    require(isinstance(files, dict) and files and set(files) == {key[0] for key in inventory}
            and all(exunit_ci.test_file(file) and isinstance(blob, str) and SHA.fullmatch(blob)
                    and tracked_blobs.get(file) == blob for file, blob in files.items())
            and isinstance(groups, list) and len(groups) == SHARDS and all(isinstance(g, list) and g for g in groups)
            and Counter(file for group in groups for file in group) == Counter(files.keys()),
            "missing or duplicated hosted file assignment or stale source blob")
    # A mapped unrelated test cannot hide an edited test that never registered.
    # Conditional/absent/deleted tests require explicit scoped local proof.
    for path, change in changes.items():
        if exunit_ci.test_file(path):
            require(change["action"] != "D" and path in files and files[path] == change["blob"],
                    "changed test absent from exact hosted discovery; local proof required")
    report_files = report["files"]
    require(isinstance(report_files, dict) and set(report_files) == set(files)
            and all(report_files[file]["blob"] == blob for file, blob in files.items())
            and type(report.get("tests")) is int and report["tests"] == len(inventory),
            "covered identities or file inventory differ from independent discovery")
    shards = unique_rows(report["shards"], "shard")
    require(set(shards) == set(range(1, SHARDS + 1))
            and all(type(n) is int and shards[n]["job"] == jobs[CAPACITY + f"Test shard {n}"]["id"] for n in shards),
            "wrong or duplicate hosted shard disposition")
    studio = studio_coverage(studio_bytes, report, metadata, pr, ci, jobs, tracked_blobs)
    # Only the already-verified curated separate identities may be mapped by a
    # scope reviewer. This does not expand the conservative changed-path scope.
    verified_identities = inventory + exunit_ci.studio_identities()
    require(all(count == 1 for count in verified_identities.values()), "overlapping hosted test identities")
    for criterion in requirements:
        targets = criterion["tests"]
        step_targets = criterion["steps"]
        require(all(isinstance(row, list) and len(row) == 4 and all(isinstance(v, str) for v in row)
                    for row in targets) and len({tuple(t) for t in targets}) == len(targets),
                "invalid or duplicate mapped test identity")
        require(all(tuple(target) in verified_identities for target in targets),
                "acceptance test absent from authenticated hosted inventory; local proof required")
        require(all(isinstance(row, list) and len(row) == 2 and all(isinstance(v, str) for v in row)
                    for row in step_targets) and len({tuple(t) for t in step_targets}) == len(step_targets),
                "invalid or duplicate mapped proof step")
        for job, step in step_targets:
            require((job, step) in STEP_PROOFS, "unrecognized acceptance proof step")
            step_passed(jobs, job, step)
    return {"tests": len(inventory), "files": len(files), "shards": len(shards), "seed": seed,
            "studio": studio, "criteria": len(requirements)}


def finish(*, binding, paths, changes, ticket, pr, ci, review_id, api, blobs, fresh_binding):
    """Read actual GitHub proof; never write or convert local evidence."""
    require(type(review_id) is int and review_id > 0, "exact independent hosted-scope review is required")
    newyou_attest.pr_account(ci_attestation._api("user"))
    deep, audit = ordinary_paths(paths, pr["number"])
    require(set(changes) == set(paths), "raw Git scope missing or mismatched")
    facts = exact_binding(binding, ci, pr)
    author = signed_author(api, pr, binding)
    require(pr.get("draft") is True, "hosted author handoff requires an open draft")
    run, jobs = exact_run_jobs(api, pr, ci)
    require(newyou_attest.pr_account(run.get("actor", {})) == author,
            "current integration run was not initiated by the implementation account")
    review = api(f'pulls/{pr["number"]}/reviews/{review_id}')
    require(review.get("id") == review_id, "scope review identity differs")
    record = scope_review(review, pr, ticket, facts, run)
    require_scope_current(api, pr, review)
    for name, label in (
        (DISCOVERY, "Discover independent inventory and schedule files"),
        (DISCOVERY, "Preserve declared inventory"),
        (CAPACITY + "Static application checks", "Run canonical static obligations"),
        *((CAPACITY + f"Test shard {n}", "Run complete assigned files") for n in range(1, SHARDS + 1)),
        (STUDIO, STUDIO_STEP),
        (COVERAGE, "Require complete and successful prerequisites"),
        (COVERAGE, "Download same-attempt Studio evidence"),
        (COVERAGE, "Verify independent inventory and publish measurements"),
    ):
        step_passed(jobs, name, label)
    if deep:
        step_passed(jobs, CAPACITY + "mix check.deep", "Run slower engineering gate")
    if audit:
        step_passed(jobs, "Hex security audit / Fresh Hex advisory and retirement audit",
                    "Audit committed lock with isolated pinned Hex")
    planner, report, studio = run_artifacts(api, pr, ci, jobs)
    result = coverage(archive_data(planner, ("plan.json", "job.json", "events.jsonl")),
                      archive_data(report, ("report.json",)), archive_data(studio, STUDIO_ENTRIES),
                      pr, ci, jobs, blobs, record["requirements"], changes)
    # Re-read exact identities after the artifact work. No cached verification
    # or caller-provided local approval can replace these current observations.
    fresh, fresh_paths = fresh_binding()
    require(fresh == binding and fresh_paths == paths, "local source or base changed during hosted verification")
    current = api(f'pulls/{pr["number"]}')
    require(current["head"]["sha"] == facts["head"]
            and current["merge_commit_sha"] == facts["candidate"] and current["state"] == "open"
            and current.get("draft") is True, "open draft candidate changed during hosted verification")
    # PR API's informational base can be stale. Only authenticated same-attempt
    # named-ref witnesses (already required above) and the exact tested ordered
    # current pair allow this. The named main/branch/preview are re-read below.
    ci_attestation._check_reported_base(current, facts["base"], ci.get("named_ref_witnesses") is True)
    ci_attestation._verify_pr_refs(REPO, pr["number"], current, facts["head"], facts["base"],
                                  facts["candidate"], False, ci_attestation._source_identity(pr))
    final_run, _ = exact_run_jobs(api, current, ci)
    require(final_run.get("updated_at") == run.get("updated_at"), "hosted attempt changed during verification")
    latest = api(f'actions/workflows/foundation-integrity.yml/runs?event=pull_request&head_sha={facts["head"]}&per_page=100')
    relevant = [row for row in latest.get("workflow_runs", []) if any(p.get("number") == pr["number"]
                for p in row.get("pull_requests", []))]
    require(latest.get("total_count", 101) <= 100 and relevant and relevant[0].get("id") == facts["run"],
            "hosted run superseded during verification")
    require(api(f'pulls/{pr["number"]}/reviews/{review_id}') == review,
            "scope review changed during verification")
    require_scope_current(api, current, review)
    require(run_artifacts(api, current, ci, jobs) == [planner, report, studio], "hosted artifacts changed during verification")
    ruleset, rules = api("rulesets/24191860"), api("rules/branches/main")
    ci_attestation.verify_trust_mode("public-protected", ci_attestation._api(f"repos/{REPO}"), api("branches/main"), ruleset, rules)
    require(ruleset == ci["ruleset"] and rules == ci["effective_rules"], "protected merge rules changed during verification")
    ci_attestation.verify_native_review_rules(ruleset["rules"])
    ci_attestation.verify_native_review_rules(rules)
    return {"ticket": ticket, "route": "hosted", "verification": "HOSTED_VERIFIED", "binding": facts,
            "author": author, "scope_review": review_id, "plane_decision": record["plane_decision"],
            "coverage": result, "artifacts": [{"id": a["id"], "sha256": a["digest"][7:]} for a in (planner, report, studio)],
            "local": "NOT_RUN_BY_THIS_ROUTE", "ocr": "NOT_RUN", "status": "awaiting independent Master Gate",
            "limitation": "Live Plane eligibility and complete diff must be rechecked before independent approval; not merge authority."}
