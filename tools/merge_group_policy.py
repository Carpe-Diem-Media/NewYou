"""Bounded pilot policy evidence: public observation is not admin authority.

GitHub deliberately withholds bypass configuration from read-only callers.
A genuine group may proceed only with an authenticated prior administrator
witness for these same exact current public revisions. This pilot contract
neither gives the runner admin access nor establishes a race-free main cutover.
"""
from __future__ import annotations

from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
import hashlib
import json
import os
import re
import subprocess

from tools import ci_attestation as native, newyou_attest as accounts

REPO, REPO_ID = accounts.REPOSITORY, accounts.REPOSITORY_ID
PILOT = "well-571-merge-queue-pilot"
MAIN_ID = 24191860
ADMIN = {"login": accounts.FOUNDER_LOGIN, "id": accounts.FOUNDER_ID}
PUBLIC_KIND = "newyou-pilot-public-policy/v1"
ADMIN_KIND = "newyou-pilot-admin-policy/v1"
BROKER_PUBLIC_KIND = "newyou-pilot-broker-public-policy/v2"
BROKER_ADMIN_KIND = "newyou-pilot-broker-admin-policy/v2"
BROKER_CHECK = "NewYou Queue Authority"
MAIN_TYPES = {"pull_request", "required_status_checks", "non_fast_forward", "deletion"}
PILOT_TYPES = MAIN_TYPES | {"merge_queue"}
REST_CONFIG = {
    "check_response_timeout_minutes": 45, "max_entries_to_build": 2,
    "max_entries_to_merge": 1, "min_entries_to_merge": 1,
    "min_entries_to_merge_wait_minutes": 1, "merge_method": "MERGE",
    "grouping_strategy": "ALLGREEN",
}
# The actual privileged GraphQL configuration uses seconds, while the
# independently accessible configured/effective REST rule uses minutes.
GRAPH_CONFIG = {
    "checkResponseTimeout": 2700, "maximumEntriesToBuild": 2,
    "maximumEntriesToMerge": 1, "minimumEntriesToMerge": 1,
    "minimumEntriesToMergeWaitTime": 60, "mergeMethod": "MERGE",
    "mergingStrategy": "ALLGREEN",
}
PUBLIC_FIELDS = {
    "id", "node_id", "name", "source_type", "source", "target", "enforcement",
    "conditions", "rules", "created_at", "updated_at",
}
KNOWN_EXTRA = {"_links", "bypass_actors", "current_user_can_bypass"}
ROW_FIELDS = {"id", "node_id", "updated_at", "projection_sha256", "effective_sha256"}
ADMIN_ROW_FIELDS = ROW_FIELDS | {"bypass_actors", "current_user_can_bypass", "admin_sha256"}
OBS_FIELDS = {"schema", "repository_id", "queue_id", "main", "pilot"}
CERT_FIELDS = OBS_FIELDS | {"admin"}
SHA256 = re.compile(r"[0-9a-f]{64}")
ISO = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}"
                 r"(?:\.[0-9]{1,6})?(?:Z|[+-][0-9]{2}:[0-9]{2})")


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def positive(value):
    return type(value) is int and value > 0


def text(value):
    return isinstance(value, str) and 0 < len(value) <= 1024


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"),
                                     allow_nan=False).encode()).hexdigest()


def same(a, b):
    return json.dumps(a, sort_keys=True, allow_nan=False) == json.dumps(b, sort_keys=True, allow_nan=False)


def timestamp(value):
    """Compare provider revisions by exact instant; do not truncate precision."""
    require(isinstance(value, str) and ISO.fullmatch(value), "missing or invalid provider revision timestamp")
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    require(parsed.tzinfo is not None, "provider revision must include timezone")
    return parsed.astimezone(timezone.utc).isoformat(timespec="microseconds")


def checked_http_json(raw, now=None, max_age=10):
    """Accept only a fresh private authenticated HTTP 200, never cached public proof."""
    require(isinstance(raw, bytes) and 0 < len(raw) <= 4 * 1024 * 1024,
            "fresh provider response missing or oversized")
    delimiter = b"\r\n\r\n" if b"\r\n\r\n" in raw else b"\n\n"
    pieces = raw.split(delimiter, 1)
    require(len(pieces) == 2, "fresh provider response missing HTTP metadata")
    lines = pieces[0].decode("ascii").splitlines()
    require(lines and re.fullmatch(r"HTTP/[0-9.]+ 200(?: .*)?", lines[0]),
            "fresh provider response is not HTTP 200")
    watched = {"date", "age", "cache-control", "x-github-request-id", "x-cache"}
    headers = {}
    for line in lines[1:]:
        require(":" in line, "malformed fresh provider header")
        name, value = line.split(":", 1)
        name = name.lower()
        if name in watched:
            require(name not in headers, "ambiguous fresh provider headers")
            headers[name] = value.strip()
    directives = {v.split("=", 1)[0].strip().lower() for v in headers.get("cache-control", "").split(",")}
    require("public" not in directives and bool(directives & {"private", "no-store", "no-cache"})
            and "hit" not in headers.get("x-cache", "").lower()
            and text(headers.get("x-github-request-id")),
            "provider response not positively private/fresh")
    require("age" not in headers or headers["age"] == "0", "provider response has cached age")
    require(text(headers.get("date")), "provider response missing Date")
    try:
        observed = parsedate_to_datetime(headers["date"])
    except (TypeError, ValueError) as e:
        raise ValueError("invalid fresh provider Date") from e
    now = now or datetime.now(timezone.utc)
    require(observed is not None and observed.tzinfo is not None and now.tzinfo is not None
            and -2 <= (now - observed).total_seconds() <= max_age,
            "provider response Date stale or clock differs")
    def unique(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "duplicate fresh provider response field")
        return result
    return json.loads(pieces[1], object_pairs_hook=unique,
                      parse_constant=lambda _: require(False, "nonfinite fresh provider value"))


def fresh_json(path):
    """Use authorized gh authentication, explicitly revalidate; no token or raw response output."""
    if os.environ.get("GITHUB_ACTIONS") == "true":
        require(bool(os.environ.get("GH_TOKEN")), "fresh provider observation requires the actual workflow token")
    try:
        raw = subprocess.check_output(
            ["gh", "api", "--include", "-H", "Cache-Control: no-cache, max-age=0",
             "-H", "Pragma: no-cache", path], stderr=subprocess.DEVNULL, timeout=45
        )
    except (subprocess.SubprocessError, OSError) as e:
        raise ValueError("fresh authenticated provider observation unavailable") from e
    return checked_http_json(raw)


def positive_privileged(rule, admin):
    # An omitted/redacted field is NOT equivalent to an empty value.
    # In the read-only observer it remains absent. An explicit contradiction
    # is never hidden behind an old admin certificate.
    for key, expected in (("bypass_actors", []), ("current_user_can_bypass", "never")):
        if admin or key in rule:
            require(key in rule and same(rule[key], expected), "positive no-bypass provider evidence absent or contradictory")


def exact_rules(configured, effective, rid, expected):
    require(isinstance(configured, list) and isinstance(effective, list),
            "configured or effective protection missing")
    require(all(isinstance(r, dict) and set(r) in ({"type"}, {"type", "parameters"})
                for r in configured), "unknown configured rule shape")
    provenance = {"type", "ruleset_id", "ruleset_source", "ruleset_source_type"}
    require(all(isinstance(r, dict) and set(r) in (provenance, provenance | {"parameters"})
                for r in effective), "unknown effective rule shape")
    left = {r["type"]: r for r in configured}
    right = {r["type"]: r for r in effective}
    require(len(left) == len(configured) and len(right) == len(effective)
            and set(left) == set(right) == expected, "unexpected exact protection set")
    require(all(type(r.get("ruleset_id")) is int and r["ruleset_id"] == rid
                and r.get("ruleset_source") == REPO and r.get("ruleset_source_type") == "Repository"
                for r in effective), "effective protection source differs")
    require(all(same(left[k].get("parameters"), right[k].get("parameters")) for k in expected),
            "effective protection parameters differ")
    native.verify_native_review_rules(configured)
    native.verify_native_review_rules(effective)
    return left


def project(rule, rid, conditions, admin):
    require(isinstance(rule, dict) and PUBLIC_FIELDS <= set(rule) <= PUBLIC_FIELDS | KNOWN_EXTRA,
            "public ruleset projection missing or unknown fields")
    require(type(rule["id"]) is int and rule["id"] == rid and text(rule["node_id"])
            and text(rule["name"]) and rule["source"] == REPO and rule["source_type"] == "Repository"
            and rule["target"] == "branch" and rule["enforcement"] == "active"
            and same(rule["conditions"], conditions), "ruleset exact identity or enforcement differs")
    # _links is known non-policy navigation metadata. No other unknown field
    # is silently removed from the public protection projection.
    if "_links" in rule:
        require(isinstance(rule["_links"], dict), "unknown ruleset links")
    projection = {k: rule[k] for k in PUBLIC_FIELDS}
    projection["created_at"] = timestamp(projection["created_at"])
    projection["updated_at"] = timestamp(projection["updated_at"])
    require(projection["created_at"] <= projection["updated_at"], "ruleset revision precedes creation")
    positive_privileged(rule, admin)
    return projection


def observation_row(projection, effective, admin):
    row = {"id": projection["id"], "node_id": projection["node_id"],
           "updated_at": projection["updated_at"], "projection_sha256": digest(projection),
           "effective_sha256": digest(sorted(effective, key=lambda r: r["type"]))}
    if admin:
        # This path is reached ONLY after the actual privileged provider fields
        # and actual operator identity have positively passed.
        row.update(bypass_actors=[], current_user_can_bypass="never")
        row["admin_sha256"] = digest(row)
    return row


def _capture(repo, main_branch, main_rule, main_effective, pilot_branch, pilot_rule,
             pilot_effective, queue_id, *, admin=False, actor=None, broker_id=None, native_configuration=None):
    """Validate live authentic API data; caller supplies actual provider reads."""
    require(type(admin) is bool and text(queue_id), "invalid pilot policy observation context")
    require(isinstance(repo, dict) and type(repo.get("id")) is int and repo["id"] == REPO_ID
            and repo.get("full_name") == REPO and repo.get("visibility") == "public"
            and repo.get("private") is False and repo.get("default_branch") == "main",
            "canonical public repository identity differs")
    for branch, name in ((main_branch, "main"), (pilot_branch, PILOT)):
        require(isinstance(branch, dict) and branch.get("name") == name
                and branch.get("protected") is True, "actual named branch is not protected")
    if admin:
        require(isinstance(actor, dict) and same({k: actor.get(k) for k in ADMIN}, ADMIN),
                "admin policy witness requires actual authenticated founder")
        # The established full admin trust check remains untouched.
        native.verify_trust_mode("public-protected", repo, main_branch, main_rule, main_effective)
    require(isinstance(pilot_rule, dict) and positive(pilot_rule.get("id"))
            and pilot_rule["id"] != MAIN_ID, "wrong dedicated pilot ruleset ID")
    rid = pilot_rule["id"]
    main = project(main_rule, MAIN_ID, {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}}, admin)
    pilot = project(pilot_rule, rid, {"ref_name": {"include": [f"refs/heads/{PILOT}"], "exclude": []}}, admin)
    mr = exact_rules(main["rules"], main_effective, MAIN_ID, MAIN_TYPES)
    pr = exact_rules(pilot["rules"], pilot_effective, rid, PILOT_TYPES)
    require(same(mr["required_status_checks"].get("parameters"), {
        "do_not_enforce_on_create": False, "strict_required_status_checks_policy": True,
        "required_status_checks": [{"context": "Foundation Integrity"}],
    }), "existing main strict required protection differs")
    require(all(same(pr[k].get("parameters"), mr[k].get("parameters"))
                for k in ("pull_request", "non_fast_forward", "deletion")),
            "pilot must retain exact existing main review and branch protections")
    require(same(pr["merge_queue"].get("parameters"), REST_CONFIG),
            "pilot REST native queue configuration differs")
    checks = [{"context": "Foundation Integrity", "integration_id": 15368}]
    if broker_id is not None:
        require(positive(broker_id) and broker_id != 15368, "invalid distinct queue authority App ID")
        checks.append({"context": BROKER_CHECK, "integration_id": broker_id})
    require(same(pr["required_status_checks"].get("parameters"), {
        "do_not_enforce_on_create": False, "strict_required_status_checks_policy": False,
        "required_status_checks": checks,
    }), "pilot required native check producer set differs")
    kind = ((BROKER_ADMIN_KIND if admin else BROKER_PUBLIC_KIND) if broker_id is not None
            else (ADMIN_KIND if admin else PUBLIC_KIND))
    value = {"schema": kind,
             "repository_id": REPO_ID, "queue_id": queue_id,
             "main": observation_row(main, main_effective, admin),
             "pilot": observation_row(pilot, pilot_effective, admin)}
    if broker_id is not None:
        value["authority_app_id"] = broker_id
        # Retain ACTUAL verified configured/effective REST parameters.
        # Never substitute these for an App-denied GraphQL field.
        value["rest_configuration"] = pr["merge_queue"]["parameters"]
        if admin:
            require(isinstance(native_configuration,dict)
                    and set(native_configuration)=={"queue_id","configuration"}
                    and native_configuration["queue_id"]==queue_id
                    and same(native_configuration["configuration"],GRAPH_CONFIG),
                    "authenticated admin full native GraphQL configuration missing or differs")
            value["native_configuration"] = {
                "queue_id":native_configuration["queue_id"],
                "configuration":native_configuration["configuration"],
                "pilot_rule_revision":value["pilot"]["updated_at"],
                "pilot_projection_sha256":value["pilot"]["projection_sha256"],
            }
        else:
            require(native_configuration is None, "read-only REST observer cannot assert privileged GraphQL configuration")
    else:
        require(native_configuration is None,"legacy policy cannot accept broker configuration witness")
    if admin:
        value["admin"] = dict(ADMIN)
        check_top(value, True, broker_id)
    return value


def capture(repo, main_branch, main_rule, main_effective, pilot_branch, pilot_rule,
            pilot_effective, queue_id, *, admin=False, actor=None):
    """Legacy isolated v2 study requires the exact original single-check pilot."""
    return _capture(repo, main_branch, main_rule, main_effective, pilot_branch, pilot_rule,
                    pilot_effective, queue_id, admin=admin, actor=actor)


def capture_broker(repo, main_branch, main_rule, main_effective, pilot_branch, pilot_rule,
                   pilot_effective, queue_id, *, authority_app_id, admin=False, actor=None, native_configuration=None):
    """V3 broker pilot requires both exact producer-pinned checks, no optional fallback."""
    require(positive(authority_app_id) and authority_app_id != 15368, "missing distinct authority App ID")
    return _capture(repo, main_branch, main_rule, main_effective, pilot_branch, pilot_rule,
                    pilot_effective, queue_id, admin=admin, actor=actor, broker_id=authority_app_id,
                    native_configuration=native_configuration)


def valid_row(row, admin):
    require(isinstance(row, dict) and set(row) == (ADMIN_ROW_FIELDS if admin else ROW_FIELDS)
            and positive(row["id"]) and text(row["node_id"])
            and timestamp(row["updated_at"]) == row["updated_at"]
            and all(isinstance(row[k], str) and SHA256.fullmatch(row[k])
                    for k in ("projection_sha256", "effective_sha256")),
            "policy revision row is malformed")
    if admin:
        require(same(row["bypass_actors"], []) and row["current_user_can_bypass"] == "never"
                and row["admin_sha256"] == digest({k: v for k, v in row.items() if k != "admin_sha256"}),
                "admin scope does not positively prove exact no-bypass policy")


def check_top(value, admin, broker_id=None):
    fields = CERT_FIELDS if admin else OBS_FIELDS
    kind = ADMIN_KIND if admin else PUBLIC_KIND
    if broker_id is not None:
        require(positive(broker_id) and broker_id != 15368, "missing distinct authority App ID")
        fields = fields | {"authority_app_id","rest_configuration"} | ({"native_configuration"} if admin else set())
        kind = BROKER_ADMIN_KIND if admin else BROKER_PUBLIC_KIND
    require(isinstance(value, dict) and set(value) == fields and value["schema"] == kind
            and type(value["repository_id"]) is int and value["repository_id"] == REPO_ID
            and text(value["queue_id"]), "invalid exact policy witness shape")
    if broker_id is not None:
        require(type(value["authority_app_id"]) is int and value["authority_app_id"] == broker_id,
                "policy witness has wrong authority App ID")
        require(same(value["rest_configuration"],REST_CONFIG),"actual broker REST configuration differs")
        if admin:
            witness=value["native_configuration"]
            require(isinstance(witness,dict) and set(witness)=={"queue_id","configuration","pilot_rule_revision",
                                                                "pilot_projection_sha256"}
                    and witness["queue_id"]==value["queue_id"]
                    and same(witness["configuration"],GRAPH_CONFIG)
                    and witness["pilot_rule_revision"]==value["pilot"]["updated_at"]
                    and witness["pilot_projection_sha256"]==value["pilot"]["projection_sha256"],
                    "authenticated full native configuration is unbound to exact current pilot rule")
    if admin:
        require(same(value["admin"], ADMIN), "policy witness has wrong admin identity")
    for key in ("main", "pilot"):
        valid_row(value[key], admin)
    require(value["main"]["id"] == MAIN_ID and value["pilot"]["id"] != MAIN_ID
            and value["main"]["node_id"] != value["pilot"]["node_id"],
            "policy witness ruleset IDs are invalid")


def validate_policy(witness):
    """Shape/self-consistency only, NOT an authenticated or current witness."""
    check_top(witness, True)
    return witness


def verify_policy(witness, observed):
    """Authentic counterpart scope supplies admin facts; current public read must match."""
    validate_policy(witness)
    check_top(observed, False)
    require(witness["queue_id"] == observed["queue_id"]
            and all(same({f: witness[k][f] for f in ROW_FIELDS}, observed[k])
                    for k in ("main", "pilot")),
            "admin policy scope is stale or public/effective protection differs")
    return witness


def validate_broker_policy(witness, authority_app_id):
    """Shape and exact dual-check App certificate only; live evidence is separate."""
    check_top(witness, True, authority_app_id)
    return witness


def verify_broker_policy(witness, observed, authority_app_id):
    validate_broker_policy(witness, authority_app_id)
    check_top(observed, False, authority_app_id)
    require(witness["queue_id"] == observed["queue_id"]
            and same(witness["rest_configuration"],observed["rest_configuration"])
            and witness["native_configuration"]["pilot_rule_revision"]==observed["pilot"]["updated_at"]
            and witness["native_configuration"]["pilot_projection_sha256"]==observed["pilot"]["projection_sha256"]
            and all(same({f: witness[k][f] for f in ROW_FIELDS}, observed[k])
                    for k in ("main", "pilot")),
            "broker admin full native configuration scope is stale or public/effective protection differs")
    return witness
