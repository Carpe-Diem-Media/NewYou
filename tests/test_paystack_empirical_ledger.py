"""Focused rejection tests for the Paystack empirical ledger checker."""

from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tools import check_paystack_empirical_ledger as ledger


class EmpiricalLedgerTest(unittest.TestCase):
    case = "PAYSTACK-EV-050"
    stage = "PRE_JIT_HARNESS_SANITY"
    receipt = (
        "https://app.plane.so/symphony-development/browse/WELL-176"
        "#comment-7aa1006f-c8ad-48b4-8134-bd15d460695f"
    )

    def stage_errors(self, wave="1", disposition="PASS", evidence=receipt):
        row = (self.case, wave, self.stage, disposition, evidence)
        return list(ledger.validate_stage_rows([row], {self.case: ("1", [self.stage])}))

    def test_exact_wave(self):
        self.assertEqual(self.stage_errors(), [])
        self.assertIn("wave", self.stage_errors(wave="2")[0])

    def test_disposition_requires_receipt(self):
        self.assertIn("missing disposition receipt", self.stage_errors(evidence="MG, 2026-11-22")[0])

    def test_disposition_must_be_canonical(self):
        self.assertIn("invalid disposition", self.stage_errors(disposition="PASS-SCOPED")[0])

    def test_mismatched_summary_count(self):
        expected = {"Executed stage slots": "3 / 85"}
        self.assertEqual(list(ledger.validate_summary("| Executed stage slots | 3 / 85 |", expected, "readme")), [])
        errors = list(ledger.validate_summary("| Executed stage slots | 2 / 85 |", expected, "readme"))
        self.assertIn("incorrect summary", errors[0])

    def test_current_document_hash_detects_changed_file(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "ledger.md"
            path.write_text("before", encoding="utf-8")
            readme = f"| `ledger.md` | — | `{ledger.sha256(path)}` | current |"
            self.assertEqual(list(ledger.validate_digests(readme, [path])), [])
            path.write_text("after", encoding="utf-8")
            self.assertIn("incorrect current digest", next(ledger.validate_digests(readme, [path])))

    def test_redaction_reports_only_filename_line_and_category(self):
        synthetic = "sk_" + "test_" + "DummyValue123"
        findings = list(ledger.redaction_errors(Path("ledger.md"), f"safe line\n{synthetic}\n"))
        self.assertEqual(findings, ["ledger.md:2: Paystack key material"])


if __name__ == "__main__":
    unittest.main()
