import importlib.util
import json
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location(
    "well167_cold_start", Path(__file__).with_name("well167_cold_start.py"))
cold = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cold)


def prep(arm="treatment", **override):
    report = {"arm": arm, "startup_us": 800000, "guard_us": 0, "preload_us": 0,
              "declared": 0, "added": 0, "failures": 0}
    if arm == "treatment":
        report.update(guard_us=2000000, preload_us=700000, declared=2940, added=2666)
    report.update(override)
    return [report]


def lease(ordinal, us, closure="none"):
    return {"ordinal": ordinal, "closure": closure, "callback_to_result_us": us}


_attempts = iter(range(1, 10**6))


def child(mode="sample_budget", arm="treatment", **override):
    pair = mode == "sample_budget"
    row = {"kind": "child", "attempt": next(_attempts), "mode": mode, "probe": None, "status": "ok",
           "cleanup": "confirmed", "preparation": prep(arm), "interrupt": False,
           "rollback_once": False, "failure_class": None, "phases": [], "database_failures": [],
           "lease": [lease(1, 300000), lease(2, 200000)] if pair else [],
           "budget": [{"ordinal": 1}, {"ordinal": 2}] if pair else []}
    row.update(override)
    return row


def sample(scenario, replicate, ordinal, effect="issued"):
    return {"kind": "budget_sample", "scenario": scenario, "replicate": replicate,
            "ordinal": ordinal, "effect": effect}


def samples():
    return [sample(*identity) for identity in sorted(cold.BUDGET_SAMPLES)]


def records(rows):
    lines = []
    for row in rows:
        if row.get("kind") == "child" and not row.pop("_unstarted", False):
            lines.append({"kind": "start", "attempt": row["attempt"], "mode": row["mode"]})
        lines.append(row)
    return "\n".join(json.dumps(row) for row in lines) + "\n"


def events(seed=cold.SEED, max_cases=cold.MAX_CASES, finished=True, suite=True):
    identity = ["test/a_test.exs", "A", "test a", ""]
    rows = [{"kind": "declared", "identity": identity}]
    if finished:
        rows.append({"kind": "finished", "identity": identity, "status": "passed", "us": 1})
    if suite:
        rows.append({"kind": "suite", "mode": "execute", "seed": seed, "max_cases": max_cases})
    return "\n".join(json.dumps(row) for row in rows) + "\n"


def complete(arm="treatment", extra=()):
    return [child(arm=arm) for _ in range(6)] + [child("request", arm)] + list(extra) + samples()


class ColdStartValidationTests(unittest.TestCase):
    def check(self, rows, arm="treatment", **event_options):
        return cold.validate(records(rows), events(**event_options), arm)

    def test_complete_replicates_are_valid_in_both_arms(self):
        for arm in ("control", "treatment"):
            with self.subTest(arm=arm):
                summary = self.check(complete(arm), arm)
                self.assertTrue(summary["valid"], summary["invalid"])
                self.assertEqual(summary["median_cold_minus_warm_us"], 100000)

    def test_recovery_deadline_is_an_outcome_not_invalidity(self):
        failed = child(status="ok", lease=[lease(1, 360000, "checkout_deadline"), lease(2, 200000)])
        summary = self.check(complete()[1:] + [failed])
        self.assertTrue(summary["valid"], summary["invalid"])
        self.assertEqual(len(summary["unexpected_deadlines"]), 1)

    def test_deliberate_expiry_deadline_is_not_counted(self):
        probe = child("request", probe="expiry", lease=[lease(0, 400000, "checkout_deadline")])
        self.assertEqual(self.check(complete(extra=[probe]))["unexpected_deadlines"], [])

    def test_missing_preparation_line_is_invalid(self):
        summary = self.check(complete(extra=[child("request", preparation=[])]))
        self.assertIn("child:7:missing_preparation", summary["invalid"])

    def test_treatment_load_failure_is_invalid(self):
        for report in (prep(failures=3), [{"invalid": "on_load"}], [{"invalid": "missing_application"}]):
            with self.subTest(report=report):
                summary = self.check(complete(extra=[child("request", preparation=report)]))
                self.assertFalse(summary["valid"])

    def test_arm_mismatch_is_invalid(self):
        self.assertFalse(self.check(complete("control"), "treatment")["valid"])
        self.assertFalse(self.check(complete(extra=[child("request", preparation=prep("control"))]))["valid"])

    def test_output_overflow_losing_a_pair_is_invalid(self):
        overflow = child(status="output_overflow", lease=[lease(1, 300000)])
        summary = self.check(complete()[1:] + [overflow])
        self.assertIn("incomplete_pair", " ".join(summary["invalid"]))

    def test_missing_characterization_child_is_invalid(self):
        self.assertIn("records:characterization_count", self.check(complete()[1:])["invalid"])

    def test_incomplete_or_mismatched_suite_is_invalid(self):
        cases = {"suite:incomplete": {"suite": False},
                 "suite:unfinished_tests": {"finished": False},
                 "suite:wrong_max_cases": {"max_cases": 48},
                 "suite:wrong_mode_or_seed": {"seed": 1}}
        for reason, options in cases.items():
            with self.subTest(reason=reason):
                self.assertIn(reason, self.check(complete(), **options)["invalid"])

    def test_malformed_or_missing_records_are_invalid(self):
        summary = cold.validate("{not json\n", events(), "treatment")
        self.assertIn("records:1:malformed", summary["invalid"])
        self.assertIn("records:no_children", summary["invalid"])
        self.assertFalse(cold.validate("", events(), "warm")["valid"])

    def test_child_without_completion_record_is_invalid(self):
        text = records(complete()) + json.dumps({"kind": "start", "attempt": -1, "mode": "request"}) + "\n"
        self.assertIn("records:unmatched_attempts", cold.validate(text, events(), "treatment")["invalid"])

    def test_completion_without_start_record_is_invalid(self):
        orphan = child("request", _unstarted=True)
        self.assertIn("records:unmatched_attempts", self.check(complete(extra=[orphan]))["invalid"])

    def test_harness_status_or_unconfirmed_cleanup_is_invalid(self):
        for override in ({"status": "timeout"}, {"status": "harness_failure"},
                         {"cleanup": "unconfirmed"}):
            with self.subTest(override=override):
                summary = self.check(complete(extra=[child("request", **override)]))
                self.assertIn("harness", " ".join(summary["invalid"]))

    def test_child_exit_status_is_an_outcome(self):
        summary = self.check(complete(extra=[child("request", status="exit_1")]))
        self.assertTrue(summary["valid"], summary["invalid"])

    def test_missing_or_duplicate_budget_samples_are_invalid(self):
        rows = complete()
        missing = [row for row in rows if row != sample("known", 1, 1)]
        self.assertIn("budget_samples:incomplete", self.check(missing)["invalid"])
        self.assertIn("budget_samples:incomplete",
                      self.check(complete(extra=[sample("known", 1, 1)]))["invalid"])

    def test_missing_budget_report_in_child_is_invalid(self):
        partial = child(budget=[{"ordinal": 1}])
        summary = self.check(complete()[1:] + [partial])
        self.assertIn("incomplete_pair", " ".join(summary["invalid"]))

    def test_unexpected_effect_with_complete_pairs_is_an_outcome(self):
        rows = [row for row in complete() if row != sample("known", 2, 1)] + [sample("known", 2, 1, "unexpected")]
        summary = self.check(rows)
        self.assertTrue(summary["valid"], summary["invalid"])
        self.assertEqual(len(summary["unexpected_effects"]), 1)

    def test_paired_difference_median_keeps_negative_values(self):
        cases = {"mixed": ([(200000, 300000), (250000, 300000), (400000, 300000)], -50000),
                 "all_negative": ([(100000, 300000), (200000, 300000), (250000, 300000)], -100000)}
        for name, (timings, expected) in cases.items():
            with self.subTest(name):
                rows = [child(lease=[lease(1, cold_us), lease(2, warm_us)])
                        for cold_us, warm_us in timings * 2]
                summary = self.check(rows + [child("request")] + samples())
                self.assertTrue(summary["valid"], summary["invalid"])
                self.assertEqual(summary["median_cold_minus_warm_us"], expected)

    def test_missing_or_invalid_timing_is_invalid(self):
        for cold_us in (-1, None, "300000", True):
            with self.subTest(cold_us=cold_us):
                broken = child(lease=[lease(1, cold_us), lease(2, 300000)])
                summary = self.check(complete()[1:] + [broken])
                self.assertIn("incomplete_timing", " ".join(summary["invalid"]))

    def test_transaction_failure_without_deadline_closure_is_reported(self):
        failed = child("request", status="exit_1", failure_class="connection",
                       phases=["transaction_entered", "transaction_exception"],
                       database_failures=["checkout_failed"])
        summary = self.check(complete(extra=[failed]))
        self.assertTrue(summary["valid"], summary["invalid"])
        self.assertEqual(summary["unexpected_deadlines"], [])
        self.assertEqual(len(summary["restart_failures"]), 1)
        self.assertFalse(summary["restart_failures"][0]["deliberate"])
        self.assertEqual(summary["restart_failures"][0]["database_failures"], ["checkout_failed"])

    def test_failed_fault_injection_child_is_reported_as_deliberate(self):
        interrupted = child("request", interrupt=True, status="exit_1",
                            phases=["transaction_exception"])
        summary = self.check(complete(extra=[interrupted]))
        self.assertEqual([failure["deliberate"] for failure in summary["restart_failures"]], [True])

    def test_successful_children_report_no_restart_failures(self):
        self.assertEqual(self.check(complete())["restart_failures"], [])


if __name__ == "__main__":
    unittest.main()
