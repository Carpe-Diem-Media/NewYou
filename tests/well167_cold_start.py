"""Validate one WELL-167 cold-start replicate and summarize its matched evidence.

Temporary diagnostic support for docs/development/well-167-cold-start-experiment-plan.md.
It is removed with the diagnostic job before final integration review.

A replicate is invalid when its measurements are missing or incomplete. Recovery
failures inside a complete replicate are outcomes, not invalidity.
"""

import json
import statistics
import sys
from collections import Counter
from pathlib import Path

SEED = 308063
MAX_CASES = 8
ARMS = {"control", "treatment"}
# P815_CHARACTERIZE_BUDGET=account: known and unknown, three pairs each.
CHARACTERIZATION_CHILDREN = 6
# Every characterization child yields one budget sample per ordinal.
BUDGET_SAMPLES = {(scenario, replicate, ordinal) for scenario in ("known", "unknown")
                  for replicate in (1, 2, 3) for ordinal in (1, 2)}
# Deliberate lease controls whose deadlines are expected.
DELIBERATE_PROBES = {"expiry", "checkin"}
# Child statuses that mean the harness, not Recovery, failed. A treatment-only
# timeout would otherwise bias the arm comparison.
HARNESS_STATUSES = {"timeout", "startup_failure", "harness_failure", "output_overflow"}
# P815Port phases and database categories that show a failed Recovery transaction.
FAILURE_PHASES = {"transaction_error", "transaction_exception"}
FAILURE_DATABASE = {"lease_lost", "checkout_failed", "connection_error"}


def _jsonl(text, where, invalid):
    rows = []
    for number, line in enumerate(text.splitlines(), 1):
        try:
            row = json.loads(line)
        except ValueError:
            invalid.append(f"{where}:{number}:malformed")
            continue
        if not isinstance(row, dict):
            invalid.append(f"{where}:{number}:malformed")
            continue
        rows.append(row)
    return rows


def _suite(events, invalid):
    if not events or events[-1].get("kind") != "suite":
        invalid.append("suite:incomplete")
        return Counter()
    suite = events[-1]
    if suite.get("mode") != "execute" or suite.get("seed") != SEED:
        invalid.append("suite:wrong_mode_or_seed")
    if suite.get("max_cases") != MAX_CASES:
        invalid.append("suite:wrong_max_cases")
    declared = Counter(tuple(row["identity"]) for row in events if row.get("kind") == "declared")
    finished = Counter(tuple(row["identity"]) for row in events if row.get("kind") == "finished")
    if not declared or finished != declared:
        invalid.append("suite:unfinished_tests")
    return Counter(row.get("status") for row in events if row.get("kind") == "finished")


def _preparation(child, arm, invalid, index):
    reports = child.get("preparation")
    if not isinstance(reports, list) or len(reports) != 1 or not isinstance(reports[0], dict):
        invalid.append(f"child:{index}:missing_preparation")
        return None
    report = reports[0]
    if "invalid" in report:
        invalid.append(f"child:{index}:invalid_preparation:{report['invalid']}")
        return None
    if report.get("arm") != arm:
        invalid.append(f"child:{index}:arm_mismatch")
        return None
    if report.get("failures") != 0:
        invalid.append(f"child:{index}:load_failure")
        return None
    loaded = report.get("declared", 0) > 0 and report.get("preload_us", 0) > 0
    if (arm == "treatment") != loaded:
        invalid.append(f"child:{index}:arm_mismatch")
        return None
    return report


def _pair(child, index, invalid):
    lease = {row.get("ordinal"): row for row in child.get("lease") or [] if isinstance(row, dict)}
    budget = {row.get("ordinal") for row in child.get("budget") or [] if isinstance(row, dict)}
    if (set(lease) != {1, 2} or len(child.get("lease")) != 2
            or budget != {1, 2} or len(child.get("budget")) != 2):
        invalid.append(f"child:{index}:incomplete_pair")
        return None
    cold, warm = lease[1], lease[2]
    # RecoveryLease reports -1 when a timing endpoint is missing.
    if not all(_duration(row.get("callback_to_result_us")) for row in (cold, warm)):
        invalid.append(f"child:{index}:incomplete_timing")
        return None
    return {"cold_us": cold.get("callback_to_result_us"), "warm_us": warm.get("callback_to_result_us"),
            "cold_closure": cold.get("closure"), "warm_closure": warm.get("closure"),
            "status": child.get("status")}


def _duration(value):
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def _deliberate(child):
    return bool(child.get("probe") in DELIBERATE_PROBES or child.get("interrupt")
                or child.get("rollback_once"))


def _restart_failure(child):
    """Bounded evidence for a child whose Recovery run failed.

    Rule 1 counts a restart failure attributed to the Recovery transaction, not
    only an explicit checkout_deadline closure. Listing these keeps an empty
    deadline list from being read as no reproduction. Fault-injection children
    are listed too, marked deliberate, because a failure before their injected
    fault is still real; attribution is decided from the preserved diagnostics.
    """
    phases = set(child.get("phases") or [])
    database = set(child.get("database_failures") or [])
    failed = (child.get("status") != "ok" or child.get("failure_class") is not None
              or phases & FAILURE_PHASES or database & FAILURE_DATABASE)
    if child.get("status") in HARNESS_STATUSES or not failed:
        return None
    evidence = {key: child.get(key) for key in
                ("attempt", "mode", "probe", "status", "marker", "failure_class", "phases",
                 "database_failures")}
    evidence["deliberate"] = _deliberate(child)
    return evidence


def _median(values, signed=False):
    # Durations are nonnegative; a paired cold-minus-warm difference is signed.
    values = [value for value in values if isinstance(value, int) and (signed or value >= 0)]
    return statistics.median(values) if values else None


def validate(records_text, events_text, arm):
    invalid = []
    if arm not in ARMS:
        return {"valid": False, "invalid": ["arm:unknown"]}
    records = _jsonl(records_text, "records", invalid)
    events = _jsonl(events_text, "events", invalid)
    tests = _suite(events, invalid)
    starts = [row for row in records if row.get("kind") == "start"]
    children = [row for row in records if row.get("kind") == "child"]
    samples = [row for row in records if row.get("kind") == "budget_sample"]
    if len(starts) + len(children) + len(samples) != len(records):
        invalid.append("records:unknown_kind")
    if not children:
        invalid.append("records:no_children")
    started = Counter(row.get("attempt") for row in starts)
    completed = Counter(row.get("attempt") for row in children)
    if any(count != 1 for count in started.values()) or started != completed:
        invalid.append("records:unmatched_attempts")
    for index, child in enumerate(children):
        if child.get("status") in HARNESS_STATUSES or child.get("cleanup") != "confirmed":
            invalid.append(f"child:{index}:harness:{child.get('status')}:{child.get('cleanup')}")
    identities = Counter((row.get("scenario"), row.get("replicate"), row.get("ordinal")) for row in samples)
    if set(identities) != BUDGET_SAMPLES or any(count != 1 for count in identities.values()):
        invalid.append("budget_samples:incomplete")
    preparations = [_preparation(child, arm, invalid, index) for index, child in enumerate(children)]
    characterization = [(index, child) for index, child in enumerate(children)
                        if child.get("mode") == "sample_budget"]
    if len(characterization) != CHARACTERIZATION_CHILDREN:
        invalid.append("records:characterization_count")
    pairs = [_pair(child, index, invalid) for index, child in characterization]
    deadlines = [
        {"mode": child.get("mode"), "probe": child.get("probe"), "ordinal": row.get("ordinal")}
        for child in children
        if child.get("probe") not in DELIBERATE_PROBES
        for row in child.get("lease") or []
        if isinstance(row, dict) and row.get("closure") == "checkout_deadline"
    ]
    complete = [pair for pair in pairs if pair]
    prepared = [report for report in preparations if report]
    return {
        "valid": not invalid,
        "invalid": invalid,
        "arm": arm,
        "tests": dict(tests),
        "children": len(children),
        "child_status": dict(Counter(f"{child.get('mode')}:{child.get('status')}" for child in children)),
        "unexpected_deadlines": deadlines,
        "restart_failures": [failure for failure in map(_restart_failure, children) if failure],
        "pairs": complete,
        "median_cold_us": _median([pair["cold_us"] for pair in complete]),
        "median_warm_us": _median([pair["warm_us"] for pair in complete]),
        "median_cold_minus_warm_us": _median([
            pair["cold_us"] - pair["warm_us"] for pair in complete
            if isinstance(pair["cold_us"], int) and isinstance(pair["warm_us"], int)], signed=True),
        "median_startup_us": _median([report.get("startup_us") for report in prepared]),
        "median_guard_us": _median([report.get("guard_us") for report in prepared]),
        "median_preload_us": _median([report.get("preload_us") for report in prepared]),
        "unexpected_effects": [row for row in samples if row.get("effect") == "unexpected"],
        "budget_samples": samples,
    }


def main(argv):
    records, events, arm, output = argv
    records_path, events_path = Path(records), Path(events)
    summary = validate(records_path.read_text() if records_path.is_file() else "",
                       events_path.read_text() if events_path.is_file() else "", arm)
    Path(output).write_text(json.dumps(summary, indent=2, sort_keys=True))
    print(json.dumps({key: value for key, value in summary.items()
                      if key not in {"pairs", "budget_samples", "unexpected_effects"}}, sort_keys=True))
    return 0 if summary["valid"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
