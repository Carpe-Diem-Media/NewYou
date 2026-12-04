from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import local_verification, parallel_admission as admission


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


class ParallelAdmissionTests(unittest.TestCase):
    def samples(self):
        return [dict(at=i, available_bytes=admission.MIN_AVAILABLE, swap_out_bytes=0,
                     pss={"BEAM": 0, "browser": 0, "agent": 0},
                     pressure={name: (0, i * 1000) for name in admission.PSI_LIMITS})
                for i in range(0, 121, 5)]

    def test_stable_window_and_late_recheck(self):
        rows = self.samples()
        admission.check_window(rows)
        with patch.object(admission, "sample", return_value=rows[-1]):
            self.assertEqual(admission.recheck(rows), rows[-1])
        recent_swap = dict(rows[-1], swap_out_bytes=4096)
        with patch.object(admission, "sample", return_value=recent_swap):
            with self.assertRaisesRegex(admission.AdmissionError, "after preflight"):
                admission.recheck(rows)

    def test_window_rejects_short_memory_and_swap_failures(self):
        with self.assertRaisesRegex(admission.AdmissionError, "120 seconds"):
            admission.check_window(self.samples()[:-1])
        rows = self.samples()
        rows[10]["available_bytes"] -= 4096
        with self.assertRaisesRegex(admission.AdmissionError, "available"):
            admission.check_window(rows)
        rows = self.samples()
        rows[-1]["swap_out_bytes"] = admission.MAX_SWAP_OUT + 4096
        with self.assertRaisesRegex(admission.AdmissionError, "limit 16 MiB"):
            admission.check_window(rows)
        for i, row in enumerate(rows):
            row["swap_out_bytes"] = min(i, 3) * 4096
        with self.assertRaisesRegex(admission.AdmissionError, "sustained"):
            admission.check_window(rows)

    def test_window_rejects_workload_and_psi_drift(self):
        rows = self.samples()
        rows[-1]["pss"]["browser"] = admission.MAX_WORKLOAD_SPREAD + 4096
        with self.assertRaisesRegex(admission.AdmissionError, "browser memory changed"):
            admission.check_window(rows)
        rows = self.samples()
        rows[-1]["pressure"]["memory"] = (0, 200_000)
        with self.assertRaisesRegex(admission.AdmissionError, "memory PSI changed"):
            admission.check_window(rows)

    def test_effective_headroom_uses_nested_current_usage_and_mount(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            proc = root/"proc"
            (proc/"self").mkdir(parents=True)
            mount = root/"cgroup mount"
            agent = mount/"user.slice/agent.scope"
            agent.mkdir(parents=True)
            (proc/"self/cgroup").write_text("0::/user.slice/agent.scope\n")
            escaped = str(mount).replace(" ", r"\040")
            (proc/"self/mountinfo").write_text(f"10 9 0:30 / {escaped} rw - cgroup2 cgroup rw\n")
            for scope, maximum, high, current in (
                (mount, "max", "max", 0),
                (agent.parent, str(12*1024**3), str(10*1024**3), 4*1024**3),
                (agent, str(9*1024**3), "max", 1*1024**3),
            ):
                (scope/"memory.max").write_text(maximum)
                (scope/"memory.high").write_text(high)
                (scope/"memory.current").write_text(str(current))
            self.assertEqual(admission.cgroup_headroom(proc), 6*1024**3)
            (agent.parent/"memory.current").unlink()
            with self.assertRaises(FileNotFoundError):
                admission.cgroup_headroom(proc)

    def test_post_admission_check_rejects_stale_or_changed_resources(self):
        first, immediate = self.samples()[::24]
        current = dict(immediate, at=121)
        admission.check_execution_start(first, immediate, current)
        cases = (
            (dict(current, at=126), "expired"),
            (dict(current, swap_out_bytes=4096), "swapped out"),
            (dict(current, available_bytes=admission.MIN_AVAILABLE-1), "available"),
        )
        for changed, message in cases:
            with self.subTest(message=message), self.assertRaisesRegex(admission.AdmissionError, message):
                admission.check_execution_start(first, immediate, changed)

    def test_adapter_describe_checks_post_admission_before_returning_cache_settings(self):
        request = dict(protocol=1, generation="generation", source={"head": "h", "tree": "t"},
                       seed=17, evidence="/unused", deep=False)
        with patch.dict("os.environ", DEVCORE_VERIFY_GENERATION="generation"), \
             patch.object(local_verification.ci, "git", side_effect=["h", "t"]), \
             patch.object(admission, "authorize_execution_start", create=True,
                          side_effect=admission.AdmissionError("preflight expired")) as gate:
            with self.assertRaisesRegex(admission.AdmissionError, "preflight expired"):
                local_verification.adapter("describe", request)
            gate.assert_called_once_with(request)

    def test_lock_excludes_other_worktrees_until_engine_descriptor_closes(self):
        with TemporaryDirectory() as directory:
            path = Path(directory)
            first, second = path/"first", path/"second"
            first.mkdir()
            second.mkdir()
            with patch.object(admission, "state_directory", return_value=path/"state"):
                with admission.exclusive() as fd:
                    child = subprocess.Popen(
                        [sys.executable, "-c", "import sys; sys.stdin.read()"],
                        stdin=subprocess.PIPE, pass_fds=(fd,), cwd=first,
                    )
                try:
                    script = "from tools import parallel_admission as a; with_lock = a.exclusive(); with_lock.__enter__()"
                    with patch.dict("os.environ", PYTHONPATH=str(Path(__file__).resolve().parents[1])):
                        script = f"from pathlib import Path; from tools import parallel_admission as a; a.state_directory = lambda: Path({str(path/'state')!r}); " + script
                        attempt = subprocess.run([sys.executable, "-c", script], cwd=second,
                                                 text=True, capture_output=True, timeout=5)
                    self.assertNotEqual(attempt.returncode, 0)
                    self.assertIn("another NewYou parallel handoff is active", attempt.stderr)
                finally:
                    child.communicate(timeout=5)
                with admission.exclusive():
                    pass
