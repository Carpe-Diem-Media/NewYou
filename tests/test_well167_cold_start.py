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


def child(mode="sample_budget", arm="treatment", **override):
    row = {"kind": "child", "mode": mode, "probe": None, "status": "ok", "preparation": prep(arm),
           "lease": [lease(1, 300000), lease(2, 200000)] if mode == "sample_budget" else []}
    row.update(override)
    return row


def records(rows):
    return "\n".join(json.dumps(row) for row in rows) + "\n"


def events(seed=cold.SEED, max_cases=cold.MAX_CASES, finished=True, suite=True):
    identity = ["test/a_test.exs", "A", "test a", ""]
    rows = [{"kind": "declared", "identity": identity}]
    if finished:
        rows.append({"kind": "finished", "identity": identity, "status": "passed", "us": 1})
    if suite:
        rows.append({"kind": "suite", "mode": "execute", "seed": seed, "max_cases": max_cases})
    return records(rows)


def complete(arm="treatment", extra=()):
    return [child(arm=arm) for _ in range(6)] + [child("request", arm)] + list(extra)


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


if __name__ == "__main__":
    unittest.main()
