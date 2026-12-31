"""Job-local build guard regression controls; no Mix, Docker or network."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from tools.ci import hosted_build_guard as guard


def stat_line(pid, ppid, birth, comm="beam.smp", pgrp=190, session=190):
    tail = ["S", str(ppid), str(pgrp), str(session)] + ["0"] * 15 + [str(birth), "0", "0"]
    return f"{pid} ({comm}) {' '.join(tail)}\n".encode()


def put_process(root, pid, ppid, birth, comm="beam.smp"):
    directory = root / str(pid)
    directory.mkdir(exist_ok=True)
    (directory / "stat").write_bytes(stat_line(pid, ppid, birth, comm))


class ProcessObservationTests(unittest.TestCase):
    def test_numeric_identity_and_allowlisted_family_not_raw_name(self):
        row = guard.parse_stat(stat_line(12, 2, 700, "private (not a process title)"), 12)
        self.assertEqual({"pid": 12, "ppid": 2, "pgrp": 190, "session": 190,
                          "birth": 700, "family": "other", "process_state": "S"}, row)
        self.assertNotIn("private", json.dumps(row))
        self.assertEqual(guard.parse_stat(stat_line(12, 2, 700), 12)["family"], "beam.smp")
        for raw in (b"not a proc stat", stat_line(13, 2, 700), stat_line(12, 2, 0), b"x" * 8193):
            with self.subTest(raw_length=len(raw)), self.assertRaises(ValueError):
                guard.parse_stat(raw, 12)

    def test_positive_ancestry_only_and_stable_birth(self):
        with tempfile.TemporaryDirectory() as root:
            proc = Path(root)
            for pid, ppid, birth, family in ((1, 0, 1, "init"), (10, 1, 10, "timeout"),
                                              (11, 10, 12, "beam.smp"), (12, 11, 13, "erl_child_setup"),
                                              (13, 1, 14, "beam.smp"), (14, 10, 9, "beam.smp")):
                put_process(proc, pid, ppid, birth, family)
            rows, complete = guard.descendants(10, proc)
            self.assertTrue(complete)
            self.assertEqual({(10, 10), (11, 12), (12, 13)}, set(rows))
            # Same PID with a new birth is not the previous observed descendant.
            before = guard.parse_stat(stat_line(15, 1, 20), 15)
            after = guard.parse_stat(stat_line(15, 1, 21), 15)
            with patch.object(guard, "process", side_effect=[before, after]):
                self.assertIsNone(guard.stable_process(15, proc))

    def test_holder_classification_requires_pid_birth_and_observed_lineage(self):
        with tempfile.TemporaryDirectory() as root:
            proc = Path(root)
            put_process(proc, 10, 1, 10, "timeout")
            put_process(proc, 11, 10, 12)
            put_process(proc, 12, 11, 13)
            put_process(proc, 13, 1, 14)
            put_process(proc, 14, 1, 16)
            current, _ = guard.descendants(10, proc)
            earlier = {(13, 14), (14, 15)}
            evidence = [guard.holder_observation(pid, 10, earlier, current, 1.0, "first_lock_wait", proc)
                        for pid in (11, 12, 13, 14, 15)]
            self.assertEqual([x["classification"] for x in evidence], [
                "current_stage_launcher_or_possible_self_lock", "current_stage_observed_descendant",
                "earlier_setup_observed_descendant", "unknown_or_reused_pid", "unavailable_or_changed",
            ])
            self.assertTrue(all(x["socket_owner_proven"] is False for x in evidence))
            self.assertNotIn("process", evidence[-1])

    def test_marker_split_and_bounded_dedup(self):
        parser = guard.Markers()
        self.assertEqual([], parser.feed(b"stdout\n\x1b[0mWaiting for lock on the build dir"))
        self.assertEqual([3598], parser.feed(b"ectory (held by process 3598)\n"))
        self.assertEqual([], parser.feed(b"Waiting for lock on the build directory (held by process 3598)\n"))
        self.assertEqual([], parser.feed(b"Waiting for lock on the build directory (held by process 1/not-a-pid)"))
        parser.feed(b"timeout: sending signal TERM to command")
        self.assertTrue(parser.timeout_signal)
        self.assertEqual("asset_timeout", guard.outcome(124, True, 300))
        self.assertEqual("nonzero_124_without_observed_timeout", guard.outcome(124, False, 1))
        self.assertEqual("killed_without_observed_timeout", guard.outcome(137, False, 1))
        self.assertEqual("nonzero", guard.outcome(2, False, 1))
        self.assertEqual("success", guard.outcome(0, True, 300))


class GuardStateTests(unittest.TestCase):
    def test_private_job_bound_stage_order_and_no_reuse(self):
        with tempfile.TemporaryDirectory() as root:
            tmp = Path(root)
            directory = tmp / "guard"
            directory.mkdir(mode=0o700)
            actual = guard.validate_directory(directory, tmp)
            binding = {"GITHUB_RUN_ID": "3", "GITHUB_RUN_ATTEMPT": "1", "GITHUB_JOB": "test"}
            state = guard.load_state(actual, binding, "dependencies")
            state["stages"].append({"name": "dependencies",
                                    "observed": [guard.parse_stat(stat_line(12, 2, 700), 12)]})
            guard.save_state(actual, state)
            self.assertEqual(guard.load_state(actual, binding, "unused-locks"), state)
            with self.assertRaises(ValueError):
                guard.load_state(actual, binding, "assets")
            with self.assertRaises(ValueError):
                guard.load_state(actual, {**binding, "GITHUB_RUN_ATTEMPT": "2"}, "unused-locks")
            with self.assertRaises(ValueError):
                guard.load_state(actual, binding, "dependencies")
            link = tmp / "symlink"
            link.symlink_to(directory, target_is_directory=True)
            with self.assertRaises(ValueError):
                guard.validate_directory(link, tmp)

    def test_actual_commands_preserve_scope_and_do_not_override_mix_lock(self):
        self.assertEqual(["bash", "tools/ci/prepare_cached_dependencies.sh"], guard.STAGES["dependencies"])
        self.assertEqual(["mix", "deps.unlock", "--check-unused"], guard.STAGES["unused-locks"])
        self.assertEqual(["timeout", "--verbose", "--signal=TERM", "--kill-after=10s",
                          "300s", "mix", "assets.build"], guard.STAGES["assets"])
        self.assertNotIn("MIX_OS_CONCURRENCY_LOCK", " ".join(sum(guard.STAGES.values(), [])))


class CommandControls(unittest.TestCase):
    def test_existing_exit_and_output_are_preserved_on_synthetic_commands(self):
        for code in (0, 7):
            with self.subTest(code=code):
                out, records = io.BytesIO(), []
                rc, _ = guard.supervise("dependencies", [sys.executable, "-c",
                    f"print('synthetic stage'); raise SystemExit({code})"], set(),
                    output=out, report=records.append)
                self.assertEqual(code, rc)
                self.assertEqual(b"synthetic stage\n", out.getvalue())
                self.assertEqual("success" if code == 0 else "nonzero", records[-1]["outcome"])

    def test_terminal_output_snapshot_drains_beyond_old_cap_and_ignores_late_append(self):
        from unittest.mock import Mock
        import os
        captured_fd = None
        payload = b"x" * (10 * 1024 * 1024) + b"\nDependency preparation failed; retrying once without cached files.\n"
        orphan_tail = b"later bytes outside the terminal snapshot"
        child = Mock(pid=999999999)
        child.poll.return_value = 0
        real_fstat = os.fstat
        appended = False

        def spawn(_command, *, stdout, stderr, start_new_session):
            nonlocal captured_fd
            self.assertTrue(start_new_session)
            captured_fd = stdout.fileno()
            stdout.write(payload)
            stdout.flush()
            return child

        def snapshot(fd):
            nonlocal appended
            value = real_fstat(fd)
            if fd == captured_fd and not appended:
                appended = True
                os.write(fd, orphan_tail)
            return value

        with tempfile.TemporaryDirectory() as directory, patch.object(guard.os, "fstat", side_effect=snapshot):
            output, results = io.BytesIO(), []
            rc, _ = guard.supervise("dependencies", ["synthetic only"], set(), proc=Path(directory),
                                    spawn=spawn, output=output, report=results.append)
        self.assertEqual(rc, 0)
        self.assertTrue(appended)
        self.assertEqual(output.getvalue(), payload)
        self.assertNotIn(orphan_tail, output.getvalue())

    def test_cancel_only_owns_live_child_process_group(self):
        from unittest.mock import Mock
        import signal
        child = Mock(pid=9001)
        child.poll.return_value = None
        child.wait.return_value = 0
        with patch.object(guard.os, "getpgid", return_value=9001), \
                patch.object(guard.os, "killpg") as kill:
            guard.stop_own_group(child)
            kill.assert_called_once_with(9001, signal.SIGTERM)
        with patch.object(guard.os, "getpgid", return_value=9999), \
                patch.object(guard.os, "killpg") as kill:
            with self.assertRaises(ValueError):
                guard.stop_own_group(child)
            kill.assert_not_called()
        child.poll.return_value = 0
        with patch.object(guard.os, "killpg") as kill:
            guard.stop_own_group(child)
            kill.assert_not_called()

    @unittest.skipUnless(shutil.which("timeout"), "GNU timeout required by the hosted Linux setup")
    def test_synthetic_timeout_keeps_unrelated_reported_holder_alive(self):
        # This unrelated process is owned by the test, not by the asset command.
        # Only the test cleans it up; the guard must never signal the reported PID.
        unrelated = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(15)"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                     start_new_session=True)
        try:
            out, records = io.BytesIO(), []
            text = f"Waiting for lock on the build directory (held by process {unrelated.pid})"
            synthetic = f"import time; print({text!r}, flush=True); time.sleep(12)"
            with patch.object(guard, "ASSET_TIMEOUT", 0.4):
                rc, _ = guard.supervise("assets", ["timeout", "--verbose", "--signal=TERM",
                    "--kill-after=1s", "0.4s", sys.executable, "-c", synthetic], set(),
                    output=out, report=records.append)
            self.assertEqual(rc, 124)
            self.assertIsNone(unrelated.poll())
            self.assertTrue(any(r.get("reported_pid") == unrelated.pid
                                and r["classification"] == "unknown_or_reused_pid" for r in records))
            self.assertEqual(records[-1]["outcome"], "asset_timeout")
            self.assertTrue(records[-1]["lock_wait_observed"])
        finally:
            unrelated.terminate()
            unrelated.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
