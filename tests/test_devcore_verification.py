import unittest
from unittest.mock import patch

from tools import local_verification


class DevCoreVerificationTests(unittest.TestCase):
    def test_rejects_wrong_candidate_even_with_a_green_engine_state(self):
        source = {"head": "head", "tree": "tree"}
        record = {"source": {"head": "stale", "tree": "tree"}, "state": "completed", "cleanup": "clean"}
        with self.assertRaisesRegex(ValueError, "candidate"):
            local_verification.validate_receipt(record, {}, source, "base", 17, False)

    def test_missing_or_replaced_binary_fails_closed(self):
        with patch.object(local_verification.shutil, "which", return_value=None):
            with self.assertRaisesRegex(ValueError, "DevCore"):
                local_verification.executable()
