import unittest
from unittest.mock import patch

from tools import local_verification


class DevCoreVerificationTests(unittest.TestCase):
    def test_rejects_wrong_candidate_even_with_a_green_engine_state(self):
        source = {"head": "head", "tree": "tree"}
        record = {"source": {"head": "stale", "tree": "tree"}, "state": "completed", "cleanup": "clean"}
        with self.assertRaisesRegex(ValueError, "candidate"):
            local_verification.validate_receipt(record, {}, source, "base", 17, False)

    def test_missing_binary_fails_closed(self):
        with patch.object(local_verification.shutil, "which", return_value=None):
            with self.assertRaisesRegex(ValueError, "DevCore"):
                local_verification.executable()

    def test_wrong_version_fails_even_with_matching_digest_and_verify_command(self):
        from hashlib import sha256
        from pathlib import Path
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as home:
            executable = Path(home) / ".local/bin/devcore-project"
            executable.parent.mkdir(parents=True)
            executable.write_bytes(b"test binary")
            digest = sha256(executable.read_bytes()).hexdigest()
            with patch.object(Path, "home", return_value=Path(home)), \
                 patch.object(local_verification.shutil, "which", return_value=str(executable)), \
                 patch.object(local_verification, "SHA256", digest), \
                 patch.object(local_verification.subprocess, "check_output",
                              side_effect=["devcore-project 1.3.10\n", "usage: devcore-project verify\n"]):
                with self.assertRaisesRegex(ValueError, "DevCore version"):
                    local_verification.executable()

    def test_short_temp_is_visible_to_children_and_keeps_worker_ownership(self):
        import os
        from pathlib import Path
        import subprocess
        import sys
        from tempfile import TemporaryDirectory

        with TemporaryDirectory() as temporary:
            worker = Path(temporary) / ('long-worker-directory-' * 8)
            worker.mkdir()
            with patch.dict(os.environ, TMPDIR=str(worker)):
                with local_verification.short_browser_temp():
                    self.assertLess(len(os.environ["NEWYOU_BROWSER_TMPDIR"]), 48)
                    subprocess.run([sys.executable, "-c",
                                    "import os; from pathlib import Path; "
                                    "(Path(os.environ['NEWYOU_BROWSER_TMPDIR']) / 'child').touch()"], check=True)
                    self.assertTrue((worker / "child").is_file())
                    self.assertEqual(os.environ["TMPDIR"], str(worker))
                self.assertNotIn("NEWYOU_BROWSER_TMPDIR", os.environ)

    def test_incomplete_cleanup_blocks_even_a_matching_candidate(self):
        source = {"head": "head", "tree": "tree"}
        state = {"source": source, "state": "completed", "cleanup": "quarantined"}
        with self.assertRaisesRegex(ValueError, "cleanup"):
            local_verification.validate_receipt(state, {}, source, "base", 17, False)

    def test_mix_does_not_require_host_signing_for_private_proof_fixtures(self):
        import os

        with patch.object(local_verification.subprocess, "run") as run:
            local_verification.mix(["test"], {"MIX_ENV": "test"})
        env = run.call_args.kwargs["env"]
        self.assertEqual((env["GIT_CONFIG_KEY_0"], env["GIT_CONFIG_VALUE_0"]), ("commit.gpgsign", "false"))
        self.assertEqual(env["MIX_ENV"], "test")
        self.assertNotEqual(os.environ.get("GIT_CONFIG_KEY_0"), "commit.gpgsign")
