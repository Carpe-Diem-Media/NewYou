"""Focused contract tests for opt-in local parallel execution."""

from collections import Counter
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import unittest

from tools import exunit_ci as ci
from tools import exunit_local as local


FILE = "test/case_test.exs"
CASE = (FILE, "CaseTest", "test case", "")


class LocalCoverageTests(unittest.TestCase):
    def test_complete_shard_is_checked_against_independent_assignment(self):
        expected = Counter({CASE: 1})
        records = [
            {"kind": "declared", "identity": CASE},
            {"kind": "finished", "identity": CASE, "us": 5, "status": "passed"},
            {"kind": "module", "file": FILE, "us": 6, "status": "passed"},
            {"kind": "suite", "mode": "execute", "seed": 5, "max_cases": 2},
        ]
        actual, _, _ = ci.observe_shard(records, 5, expected, [FILE], 1)
        self.assertEqual(actual, expected)
        with self.assertRaisesRegex(ValueError, "differ from assignment"):
            ci.observe_shard(records, 5, expected, ["test/other_test.exs"], 1)
        with self.assertRaisesRegex(ValueError, "execution differs"):
            ci.observe_shard(records[:1] + records[2:], 5, expected, [FILE], 1)

    def test_explicit_ports_are_unique_bounded_and_available(self):
        self.assertEqual(local.validate_ports([55434, 55437]), [55434, 55437])
        for ports in ([55432], [55433], [55434, 55434], [55434, 55435, 55436], [55438]):
            with self.subTest(ports=ports), self.assertRaises(ValueError):
                local.validate_ports(ports)

    def test_occupied_port_is_rejected_without_disrupting_its_listener(self):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            port = listener.getsockname()[1]
            with self.assertRaisesRegex(ValueError, f"port {port} is occupied"):
                local.probe_ports([port])
            with socket.create_connection(("127.0.0.1", port), timeout=1):
                pass

    def test_failed_worker_propagates_first_error_and_stops_owned_peer(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            commands = [
                ("first", ["sh", "-c", "exit 37"], root, os.environ, root / "first.log"),
                ("peer", ["sleep", "60"], root, os.environ, root / "peer.log"),
            ]
            with self.assertRaisesRegex(ValueError, "first exited 37"):
                local.run_commands(commands)
            self.assertTrue((root / "peer.log").exists())

    def test_supervisor_reaps_exited_adopted_children_while_worker_runs(self):
        # A terminated proof child can be adopted by the supervisor while the
        # worker is still checking that the original process group is gone.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            worker = root / "worker.py"
            worker.write_text("""
import os
import subprocess
import sys
import time

pid = int(subprocess.check_output([sys.executable, "-c",
    "import os; pid=os.fork(); os._exit(0) if pid == 0 else print(pid, flush=True)"]))
for _ in range(100):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        sys.exit(0)
    time.sleep(0.02)
sys.exit(39)
""")
            supervisor = """
import ctypes
import os
from pathlib import Path
import sys
from tools import exunit_local as local

assert ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) == 0
root = Path(sys.argv[1])
local.run_commands([("worker", [sys.executable, str(root / "worker.py")],
    root, os.environ, root / "worker.log")], lambda: None)
"""
            result = subprocess.run([sys.executable, "-c", supervisor, str(root)],
                                    capture_output=True, text=True, timeout=12)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_cancellation_is_observed_after_process_launch_is_owned(self):
        try:
            local.interrupt(signal.SIGTERM, None)
            with self.assertRaises(KeyboardInterrupt):
                local.run_commands([])
        finally:
            local.CANCELLED = False

    def test_preparation_debug_does_not_leak_into_test_children(self):
        with tempfile.TemporaryDirectory(prefix="ny-local-", dir="/tmp") as directory:
            root = Path(directory)
            _, _, _, env, _ = local.command({"base": "a" * 40}, root, root, 55434, 4, ["test"],
                                            {"MIX_DEBUG": "1", "TMPDIR": "/arbitrary/path"}, prepare=True)
            self.assertNotIn("MIX_DEBUG", env)
            self.assertEqual(env["NEWYOU_DISPOSABLE_TEST_PREPARE"], "true")
            self.assertEqual(Path(env["TMPDIR"]), root / "tmp")

    def test_local_timing_is_reused_only_for_compatible_profiles(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "timing.json"
            profile = {"schedulers": 3}
            files = {FILE: "a" * 40, "test/slow_test.exs": "b" * 40}
            durations = {FILE: 1_000_000, "test/slow_test.exs": 45_000_000}
            local.publish_timing(path, profile, files, durations)
            snapshot = local.read_timing(path, profile)
            weights, counts = local.timing.weights(files, snapshot)
            self.assertEqual(weights, durations)
            self.assertEqual(counts["measured"], 2)
            self.assertIsNone(local.read_timing(path, {"schedulers": 5}))
            snapshot["generated_at"] = (datetime.now(timezone.utc) - timedelta(days=22)).isoformat()
            path.write_text(json.dumps(snapshot))
            self.assertIsNone(local.read_timing(path, profile))
            path.write_text("{")
            self.assertIsNone(local.read_timing(path, profile))

    def test_cache_copies_have_private_writable_state_and_detect_corruption(self):
        with tempfile.TemporaryDirectory() as directory:
            source, first, second = [Path(directory) / name for name in ("source", "one", "two")]
            for root in [source, first, second]:
                root.mkdir()
            for name in ("deps", "_build/test/lib"):
                (source / name).mkdir(parents=True)
            artifact = source / "_build/test/lib/artifact"
            artifact.write_text("prepared")
            local.publish_cache_manifest(source)
            local.copy_cache(source, first)
            local.copy_cache(source, second)
            (first / "_build/test/lib/artifact").write_text("private")
            self.assertEqual((second / "_build/test/lib/artifact").read_text(), "prepared")
            self.assertEqual(artifact.read_text(), "prepared")
            artifact.write_text("damaged")
            with self.assertRaisesRegex(ValueError, "cache contents"):
                local.validate_cache(source)

    def test_clean_candidate_rejects_modified_and_untracked_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            (root / "file").write_text("initial")
            subprocess.run(["git", "-C", str(root), "add", "file"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                 "-c", "commit.gpgSign=false", "commit", "-qm", "initial"],
                check=True,
            )
            source = local.checkout_identity(root)
            self.assertEqual(set(source), {"head", "tree"})
            (root / "new").touch()
            with self.assertRaisesRegex(ValueError, "clean"):
                local.checkout_identity(root)
            (root / "new").unlink()
            (root / "file").write_text("different")
            with self.assertRaisesRegex(ValueError, "clean"):
                local.checkout_identity(root)


if __name__ == "__main__":
    unittest.main()
