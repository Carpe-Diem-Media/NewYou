"""Pure isolated pilot App authority transcript contract.

A caller must collect authentic GitHub API/check/artifact data. Nothing here
mints a credential, changes a check, creates a queue entry, or enables main.
Actual installed App identity remains explicit; no implicit default or production scope.
"""
from __future__ import annotations

from datetime import datetime, timezone
import re

from tools import merge_group_ci as q, merge_group_policy as p

PAIR_KIND = "merge-group-pair-v3"
SCOPE_KIND = "newyou-merge-queue-pilot-scope/v3"
EVENT_KIND = "newyou-merge-group-event/v1"
AUTHORITY_KIND = "newyou-queue-authority-begin/v1"
OBS_KIND = "newyou-queue-authority-observation/v1"
CHECK_NAME = p.BROKER_CHECK
CHECK_TITLE = "WELL-571 native queue authority"
TTL_SECONDS = 60
EVENT_FIELDS = {"schema", "action", "event", "repository", "repository_id", "head_repository_id",
                "sha", "head", "tree", "event_base", "base_ref", "group_ref", "run", "attempt",
                "parents", "run_started_at"}
APP_FIELDS = {"id", "installation_id", "slug", "repository_id"}
AUTHORITY_FIELDS = {"schema", "app", "binding", "binding_sha256", "admitted_at",
                    "observation", "observation_sha256"}
OBS_FIELDS = {"schema", "sequence", "observed_at", "queue_id", "group_ref",
              "current_base", "landed_prefix", "active_entries", "policy_sha256"}
PROOF_FIELDS = {"check_id", "external_id", "authority"}


def require(value, reason):
    if not value:
        raise ValueError(reason)


def when(value):
    return datetime.fromisoformat(p.timestamp(value))


def app_config(app):
    require(isinstance(app, dict) and set(app) == APP_FIELDS
            and p.positive(app["id"]) and app["id"] != 15368
            and p.positive(app["installation_id"]) and isinstance(app["slug"], str)
            and re.fullmatch(r"[a-z0-9-]+", app["slug"])
            and type(app["repository_id"]) is int and app["repository_id"] == p.REPO_ID,
            "actual dedicated authority App identity is missing or wrong")
    return app


def event_from_actual(payload, env, checked, run_started_at):
    """Route's real merge_group event and checkout identity, not membership."""
    identity = q.event_identity(payload, env, checked)
    identity.pop("kind")
    return validate_event({**identity, "schema": EVENT_KIND, "action": "checks_requested",
                           "parents": checked[2], "run_started_at": p.timestamp(run_started_at)})


def validate_event(value):
    require(isinstance(value, dict) and set(value) == EVENT_FIELDS
            and value["schema"] == EVENT_KIND and value["action"] == "checks_requested"
            and value["event"] == "merge_group" and value["repository"] == p.REPO
            and type(value["repository_id"]) is int and value["repository_id"] == p.REPO_ID
            and type(value["head_repository_id"]) is int and value["head_repository_id"] == p.REPO_ID
            and value["base_ref"] == p.PILOT and q.pilot_group_ref(value["group_ref"])
            and p.positive(value["run"]) and p.positive(value["attempt"])
            and all(q.valid_sha(value[k]) for k in ("sha", "head", "tree", "event_base"))
            and value["sha"] == value["head"]
            and isinstance(value["parents"], list) and len(value["parents"]) == 2
            and all(q.valid_sha(k) for k in value["parents"]) and len(set(value["parents"])) == 2
            and value["parents"][0] == value["event_base"]
            and p.timestamp(value["run_started_at"]) == value["run_started_at"],
            "malformed genuine queue event identity")
    return value


def verify_event(value, actual_run, actual_commit, active_job=None, required_job=None):
    """Compare the authenticated route artifact with actual provider run/commit."""
    validate_event(value)
    require(q.exact_group_run(actual_run, value["sha"])
            and actual_run["id"] == value["run"] and actual_run["run_attempt"] == value["attempt"]
            and actual_run.get("head_branch") == value["group_ref"].removeprefix("refs/heads/")
            and p.timestamp(actual_run.get("run_started_at")) == value["run_started_at"],
            "genuine route event differs from actual native run")
    q.verify_active_phase(actual_run, active_job, required_job)
    require(actual_commit == (value["sha"], value["tree"], value["parents"]),
            "genuine route event differs from actual native commit")
    return value


def validate_broker_binding(binding, authority_app_id):
    return q.validate_binding_with_policy(
        binding, PAIR_KIND, lambda witness: p.validate_broker_policy(witness, authority_app_id))


def match_event(binding, event, app):
    validate_event(event)
    validate_broker_binding(binding, app_config(app)["id"])
    for key in ("event", "repository", "repository_id", "head_repository_id", "sha", "head",
                "tree", "event_base", "base_ref", "group_ref", "run", "attempt"):
        require(p.same(binding[key], event[key]), "broker admission differs from genuine event identity")
    require(binding["entries"][-1]["source_head"] == event["parents"][1],
            "broker tail does not match actual event second parent")
    return binding


def active_members(binding, prefix):
    expected = [row["candidate"] for row in binding["entries"][:-1]]
    require(isinstance(prefix, list) and prefix == expected[:len(prefix)]
            and len(prefix) <= len(expected), "invalid broker observed landed prefix")
    return [{**{k: row[k] for k in ("entry_id", "pr", "source_head", "base", "candidate")},
             "position": row["position"] - len(prefix)}
            for row in binding["entries"][len(prefix):]]


def observation_from_verified(binding, receipt, sequence, observed_at, app):
    """Only an actual trusted provider live membership recheck may supply receipt."""
    validate_broker_binding(binding, app_config(app)["id"])
    require(isinstance(receipt, dict) and set(receipt) == {"binding", "status", "current_base", "landed_prefix"}
            and receipt["status"] == "verified" and p.same(receipt["binding"], binding)
            and p.positive(sequence), "broker lacks exact live verified membership")
    prefix = receipt["landed_prefix"]
    entries = active_members(binding, prefix)
    require(receipt["current_base"] == (prefix[-1] if prefix else binding["base"]),
            "current broker base differs from exact landed prefix")
    return {"schema": OBS_KIND, "sequence": sequence, "observed_at": p.timestamp(observed_at),
            "queue_id": binding["queue_id"], "group_ref": binding["group_ref"],
            "current_base": receipt["current_base"], "landed_prefix": prefix,
            "active_entries": entries, "policy_sha256": p.digest(binding["policy"])}


def make_authority(app, binding, receipt, sequence, admitted_at, observed_at):
    """Pure encoding after trusted actual provider collection, never network authority."""
    app_config(app)
    observation = observation_from_verified(binding, receipt, sequence, observed_at, app)
    return {"schema": AUTHORITY_KIND, "app": app, "binding": binding,
            "binding_sha256": p.digest(binding), "admitted_at": p.timestamp(admitted_at),
            "observation": observation, "observation_sha256": p.digest(observation)}


def external_id(binding):
    return "newyou-queue-authority/v1:" + p.digest(binding)


def authority_shape(value, expected_app):
    """Complete immutable/observation schema without a claim of freshness."""
    app_config(expected_app)
    require(isinstance(value, dict) and set(value) == AUTHORITY_FIELDS
            and value["schema"] == AUTHORITY_KIND and p.same(value["app"], expected_app),
            "authority witness has wrong schema or App identity")
    binding = validate_broker_binding(value["binding"], expected_app["id"])
    require(value["binding_sha256"] == p.digest(binding), "immutable broker admission digest differs")
    o = value["observation"]
    require(isinstance(o, dict) and set(o) == OBS_FIELDS and o["schema"] == OBS_KIND
            and p.positive(o["sequence"]) and o["queue_id"] == binding["queue_id"]
            and o["group_ref"] == binding["group_ref"] and o["policy_sha256"] == p.digest(binding["policy"])
            and value["observation_sha256"] == p.digest(o),
            "broker observation identity or digest differs")
    expected_active = active_members(binding, o["landed_prefix"])
    require(p.same(o["active_entries"], expected_active)
            and o["current_base"] == (o["landed_prefix"][-1] if o["landed_prefix"] else binding["base"]),
            "broker observed membership or ordered landed prefix differs")
    require(p.timestamp(value["admitted_at"]) == value["admitted_at"]
            and p.timestamp(o["observed_at"]) == o["observed_at"]
            and when(value["admitted_at"]) <= when(o["observed_at"]),
            "broker observation timestamps not canonical")
    return value


def validate_authority(value, expected_app, event, now=None):
    """Machine-readable witness shape/freshness; not an App authentication itself."""
    authority_shape(value, expected_app)
    match_event(value["binding"], event, expected_app)
    admitted, observed = when(value["admitted_at"]), when(value["observation"]["observed_at"])
    now = now or datetime.now(timezone.utc)
    require(now.tzinfo is not None and when(event["run_started_at"]) <= admitted <= observed
            and -2 <= (now - observed).total_seconds() <= TTL_SECONDS,
            "broker observation stale, future or predates actual run")
    return value


def proof_shape(value):
    require(isinstance(value, dict) and set(value) == PROOF_FIELDS and p.positive(value["check_id"])
            and isinstance(value["authority"], dict), "invalid authority check proof shape")
    authority_shape(value["authority"], value["authority"].get("app"))
    require(value["external_id"] == external_id(value["authority"]["binding"]),
            "invalid authority check proof external identity")
    return value

def verify_pending(check, expected_app, event, now=None):
    """Caller obtains actual provider check record using read-only authentication."""
    app_config(expected_app)
    require(isinstance(check, dict) and p.positive(check.get("id"))
            and check.get("name") == CHECK_NAME and check.get("head_sha") == event["sha"]
            and type(check.get("app", {}).get("id")) is int
            and check["app"]["id"] == expected_app["id"]
            and check["app"].get("slug") == expected_app["slug"]
            and check.get("status") == "in_progress" and "conclusion" in check
            and check["conclusion"] is None and check.get("completed_at") is None,
            "authority check is not the exact in-progress provider App check")
    output = check.get("output", {})
    summary = output.get("summary")
    require(output.get("title") == CHECK_TITLE and isinstance(summary, str)
            and 0 < len(summary) <= 65536, "authority check lacks bounded machine-readable witness")
    value = validate_authority(q.strict_json(summary), expected_app, event, now)
    require(check.get("external_id") == external_id(value["binding"]), "authority check external identity differs")
    begun = when(check.get("started_at"))
    require(when(event["run_started_at"]) <= begun <= (now or datetime.now(timezone.utc)),
            "authority check start time differs")
    return {"check_id": check["id"], "external_id": check["external_id"], "authority": value}


def select_pending(listing, expected_app, event, now=None):
    """Require complete unambiguous exact current App producer lookup."""
    rows = listing.get("check_runs") if isinstance(listing, dict) else None
    require(isinstance(rows, list) and type(listing.get("total_count")) is int
            and listing["total_count"] == len(rows) == 1,
            "missing, mixed or ambiguous exact authority check")
    return verify_pending(rows[0], expected_app, event, now)


def recheck_pending(pinned, current):
    """Retain the same immutable admission and check ID; observations may only advance."""
    proof_shape(pinned)
    proof_shape(current)
    require(pinned["check_id"] == current["check_id"] and pinned["external_id"] == current["external_id"],
            "authority check changed")
    old, new = pinned["authority"], current["authority"]
    for key in ("schema", "app", "binding", "binding_sha256", "admitted_at"):
        require(p.same(old[key], new[key]), "immutable broker admission changed")
    a, b = old["observation"], new["observation"]
    require(b["sequence"] >= a["sequence"] and when(b["observed_at"]) >= when(a["observed_at"])
            and b["landed_prefix"][:len(a["landed_prefix"])] == a["landed_prefix"],
            "authority observation sequence or landed prefix regressed")
    if a["sequence"] == b["sequence"]:
        require(old["observation_sha256"] == new["observation_sha256"],
                "same observation sequence was edited")
    else:
        require(when(b["observed_at"]) > when(a["observed_at"]), "new observation lacks a newer actual time")
    return current


def authorize_completion(pinned, final_foundation, latest_run, foundation_check, coverage, current,
                         *, expected_app, event, now):
    """Pure final contract; caller independently authenticated actual provider/artifact evidence.

    This function does not post a check or certify caller-provided booleans.
    Broker must perform real provider, review, rule, membership, and archive
    validation before supplying these exact typed inputs.
    """
    recheck_pending(pinned, current)
    validate_authority(current["authority"], expected_app, event, now)
    binding = current["authority"]["binding"]
    require(isinstance(final_foundation, dict)
            and set(final_foundation) == {"binding", "status", "current_base", "landed_prefix", "broker"}
            and final_foundation["status"] == "verified" and p.same(final_foundation["binding"], binding),
            "missing exact Foundation final broker receipt")
    final_proof = final_foundation["broker"]
    recheck_pending(pinned, final_proof)
    recheck_pending(final_proof, current)
    final_o = final_proof["authority"]["observation"]
    require(final_foundation["current_base"] == final_o["current_base"]
            and final_foundation["landed_prefix"] == final_o["landed_prefix"],
            "Foundation final observed prefix differs")
    require(q.exact_group_run(latest_run, binding["sha"])
            and latest_run["id"] == binding["run"] and latest_run["run_attempt"] == binding["attempt"]
            and latest_run.get("head_branch") == binding["group_ref"].removeprefix("refs/heads/")
            and p.timestamp(latest_run.get("run_started_at")) == event["run_started_at"]
            and latest_run.get("status") == "completed" and latest_run.get("conclusion") == "success",
            "exact Foundation group run has not completed green")
    require(isinstance(foundation_check, dict) and p.positive(foundation_check.get("id"))
            and foundation_check.get("name") == "Foundation Integrity"
            and foundation_check.get("head_sha") == binding["sha"]
            and foundation_check.get("app", {}).get("id") == 15368
            and foundation_check.get("check_suite", {}).get("id") == latest_run["check_suite_id"]
            and foundation_check.get("status") == "completed" and foundation_check.get("conclusion") == "success",
            "actual exact Foundation producer check is not green")
    finished = when(foundation_check.get("completed_at"))
    require(-2 <= (finished - when(final_o["observed_at"])).total_seconds() <= TTL_SECONDS + 2,
            "Foundation final authority observation predates its actual completion")
    # The App must independently collect a NEW actual membership/policy
    # observation after Foundation completed; the worker's earlier receipt
    # can never be replayed as the App's final authority.
    current_o = current["authority"]["observation"]
    run_finished = when(latest_run.get("updated_at"))
    require(current_o["sequence"] > final_o["sequence"]
            and when(current_o["observed_at"]) > when(final_o["observed_at"])
            and when(current_o["observed_at"]) >= max(finished, run_finished),
            "broker success requires a new fresh post-Foundation observation")
    require(isinstance(coverage, dict)
            and set(coverage) == {"verdict", "binding_sha256", "run", "attempt",
                                  "ordinary_tests", "studio_tests", "coverage_sha256"}
            and coverage["verdict"] == "complete" and coverage["binding_sha256"] == p.digest(binding)
            and coverage["run"] == binding["run"] and coverage["attempt"] == binding["attempt"]
            and p.positive(coverage["ordinary_tests"]) and type(coverage["studio_tests"]) is int
            and coverage["studio_tests"] == 17 and isinstance(coverage["coverage_sha256"], str)
            and p.SHA256.fullmatch(coverage["coverage_sha256"]),
            "actual complete authenticated Foundation coverage is missing")
    return {"status": "eligible_after_independent_live_verification", "check_id": current["check_id"],
            "binding_sha256": p.digest(binding), "foundation_check_id": foundation_check["id"],
            "observation_sha256": current["authority"]["observation_sha256"]}
