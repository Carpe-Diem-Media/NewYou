"""Synthetic source-owned lease and recovery contracts. No live database access."""
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from tools import full_verification_lease as lease, parallel_admission as admission

ROOT = Path(__file__).resolve().parents[1]
BINDING = dict(head="a"*40, tree="b"*40, base="c"*40, merge_base="d"*40)


class FullVerificationLeaseTests(unittest.TestCase):
    def setUp(self):
        self.scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.state = self.scratch / "state"
        self.enterContext(patch.object(admission, "state_directory", return_value=self.state))

    def test_all_consented_modes_use_the_same_lock_and_defer_before_operations(self):
        for mode in ("serial", "parallel", "direct-disposable"):
            with self.subTest(mode=mode), lease.acquire(mode, None if mode == "direct-disposable" else BINDING) as current:
                for contender in ("serial", "parallel", "direct-disposable"):
                    with self.assertRaisesRegex(admission.AdmissionError, "another NewYou"):
                        with lease.acquire(contender, None if contender == "direct-disposable" else BINDING):
                            self.fail("contending full verification admitted")
                self.assertEqual(current.row["mode"], mode)
                self.assertIsNone(lease.read(self.state)["operation"])
            self.assertEqual(lease.read(self.state)["status"], "clean")

    def test_nested_descriptor_requires_already_held_open_file_description(self):
        with lease.acquire("serial", BINDING) as current:
            lease.held_fd(self.state, current.fd)
            separately_opened = os.open(self.state / "parallel.lock", os.O_RDWR)
            try:
                with self.assertRaisesRegex(admission.AdmissionError, "not the existing held"):
                    lease.held_fd(self.state, separately_opened)
            finally:
                os.close(separately_opened)
            with tempfile.TemporaryFile() as unrelated:
                with self.assertRaisesRegex(admission.AdmissionError, "wrong"):
                    lease.held_fd(self.state, unrelated.fileno())
            duplicate = os.dup(current.fd)
            lease.held_fd(self.state, duplicate)
            os.close(duplicate)
            with self.assertRaises(admission.AdmissionError):
                with admission.exclusive():
                    self.fail("nested close released parent lock")
        fd = os.open(self.state / "parallel.lock", os.O_RDWR)
        try:
            with self.assertRaisesRegex(admission.AdmissionError, "not the existing held"):
                lease.held_fd(self.state, fd)
        finally:
            os.close(fd)

    def test_nested_wrapper_requires_exact_mode_operation_and_ancestor(self):
        with lease.acquire("serial", BINDING) as current:
            execution = "b"*32
            current.begin("disposable", execution=execution, port=56519)
            env = current.environment(disposable=True)
            with patch.dict(os.environ, env, clear=True), patch.object(lease, "ancestor", return_value=False):
                with self.assertRaisesRegex(admission.AdmissionError, "no live lease ancestor"):
                    lease.transition("claim", execution, 56519)
                with self.assertRaises(admission.AdmissionError):
                    lease.transition("claim", execution, 56520)
            with patch.dict(os.environ, {**env, lease.LEASE: "f"*32}, clear=True):
                with self.assertRaises(admission.AdmissionError):
                    lease.transition("claim", execution, 56519)
            self.assertEqual(lease.read(self.state)["operation"]["phase"], "launch-intent")
        self.assertEqual(lease.read(self.state)["status"], "quarantined")

    def test_nested_serial_reaches_clean_without_reacquiring_or_unlocking(self):
        with lease.acquire("serial", BINDING) as current:
            execution = "b"*32
            current.begin("disposable", execution=execution, port=56519)
            env = current.environment(disposable=True)
            wrapper = ["synthetic-boot", os.getpid(), "1"]
            with patch.dict(os.environ, env, clear=True), patch.object(lease, "identity", return_value=wrapper),                  patch.object(lease, "ancestor", return_value=True),                  patch.object(lease.subprocess, "check_output", side_effect=["f"*40+"\n"+BINDING["tree"], ""]):
                with self.assertRaisesRegex(admission.AdmissionError, "candidate changed"):
                    lease.transition("claim", execution, 56519)
            with patch.dict(os.environ, env, clear=True), patch.object(lease, "identity", return_value=wrapper),                  patch.object(lease, "ancestor", return_value=True),                  patch.object(lease.subprocess, "check_output", side_effect=[BINDING["head"]+"\n"+BINDING["tree"], ""]),                  patch.object(lease, "prove_absent") as absent:
                lease.transition("claim", execution, 56519)
                lease.transition("creating", execution, 56519)
                lease.transition("known", execution, 56519, "e"*64)
                lease.transition("clean", execution, 56519)
                absent.assert_called_once()
            with patch.object(lease, "tagged", return_value=[]):
                current.complete(disposable=True)
            with self.assertRaises(admission.AdmissionError):
                with admission.exclusive():
                    self.fail("nested wrapper unlocked parent")
        self.assertEqual(lease.read(self.state)["status"], "clean")

    def test_managed_or_alternate_shared_backend_fails_before_any_ordinary_run(self):
        config = self.scratch / ".devcore/project.conf"
        config.parent.mkdir()
        config.write_text("PROJECT_KEY=new_you\n")
        with patch.dict(os.environ, {}, clear=True):
            lease.require_ordinary_shared(self.scratch)
        with patch.dict(os.environ, {"DEVCORE_SLOT_JOB": "synthetic"}, clear=True):
            with self.assertRaisesRegex(admission.AdmissionError, "managed nested"):
                lease.require_ordinary_shared(self.scratch)
        alternate = self.scratch / "alternate.conf"
        alternate.write_text("SLOT_POOL=managed\n")
        with patch.dict(os.environ, {"DEVCORE_PROJECT_CONF": str(alternate)}, clear=True):
            with self.assertRaisesRegex(admission.AdmissionError, "alternate"):
                lease.require_ordinary_shared(self.scratch)
        config.write_text("PROJECT_KEY=new_you\nSLOT_POOL=managed\n")
        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaisesRegex(admission.AdmissionError, "managed shared"):
                lease.require_ordinary_shared(self.scratch)

    def test_failed_command_cannot_publish_clean_even_without_tagged_process(self):
        with lease.acquire("serial", BINDING) as current:
            current.begin("shared")
            with patch.object(lease, "tagged", return_value=[]), self.assertRaisesRegex(admission.AdmissionError, "failed or interrupted"):
                current.complete(exit_code=-15)
        row = lease.read(self.state)
        self.assertEqual(row["status"], "quarantined")
        self.assertEqual(row["operation"]["phase"], "launch-intent")

    def test_successful_return_does_not_hide_live_descendant_without_environment_or_fd(self):
        with lease.acquire("serial", BINDING) as current:
            current.begin("shared")
            # Real isolated child intentionally has no shared lease descriptor
            # or operation env marker; only subreaping/child identity can see it.
            child = subprocess.Popen([sys.executable,"-c","import time; time.sleep(30)"], env={})
            try:
                with patch.object(lease, "tagged", return_value=[]), self.assertRaisesRegex(admission.AdmissionError, "descendants remain"):
                    current.complete(exit_code=0)
            finally:
                child.terminate(); child.wait(timeout=5)
        self.assertEqual(lease.read(self.state)["status"], "quarantined")

    def test_ordinary_disposable_check_task_classification(self):
        for args in (["mix", "check"], ["mix", "check.deep"], ["mix", "do", "check", "+", "check.deep"],
                     ["mix", "do", "format,", "check.deep"], ["mix", "test"], ["mix", "test", "--seed", "7"],
                     ["mix", "test", "check"], ["mix", "do", "test", "+", "format"],
                     ["mix", "test", "test/../other_test.exs"], ["mix", "test", "test/focus_test.exs", "--unknown"]):
            self.assertTrue(lease.broad_tasks(args), args)
        for args in (["mix", "test", "test/focus_test.exs"], ["mix", "check.architecture"],
                     ["mix", "test", "test/focus_test.exs:9", "--seed", "123"], ["mix", "do", "format", "+", "compile"]):
            self.assertFalse(lease.broad_tasks(args), args)

    def test_unknown_create_preserves_quarantine_and_requires_reviewed_drained_exact_absence(self):
        with lease.acquire("serial", BINDING) as current:
            current.begin("disposable", execution="d"*32, port=56519)
            row = lease.read(self.state)
            row["operation"].update(phase="create-uncertain", wrapper=["old-boot", 48123, "1"])
            lease.save(self.state, row)
            expected = row["lease"]
        with self.assertRaisesRegex(admission.AdmissionError, "quarantine"):
            with lease.acquire("parallel", BINDING):
                self.fail("orphan admitted")
        # Missing response/ID does not mean absence and no cleanup is attempted.
        with patch.object(lease, "identity", return_value=None), patch.object(lease, "tagged", return_value=[]), \
             patch.object(lease, "prove_absent", side_effect=ValueError("unresolved exact physical state")) as verify:
            with self.assertRaises(admission.AdmissionError):
                lease.recover(expected, reviewed_drained="f"*32, evidence_ref="synthetic evidence")
            verify.assert_not_called()
            with self.assertRaises(ValueError):
                lease.recover(expected, reviewed_drained=expected, evidence_ref="synthetic evidence")
        self.assertEqual(lease.read(self.state)["status"], "quarantined")
        with patch.object(lease, "identity", return_value=None), patch.object(lease, "tagged", return_value=[]), \
             patch.object(lease, "prove_absent") as verify:
            lease.recover(expected, reviewed_drained=expected, evidence_ref="synthetic evidence")
            verify.assert_called_once()
        with lease.acquire("direct-disposable"):
            pass

    def test_exact_absence_checks_id_name_label_and_port_without_removal(self):
        op = dict(container="a"*64, name="newyou-test-"+"b"*32, execution="b"*32, port=56519)
        with patch.object(lease, "docker_absent", return_value=True) as inventory, patch.object(lease.socket, "socket") as port:
            lease.prove_absent(op)
            self.assertEqual([c.args[0] for c in inventory.call_args_list], [
                "id="+"a"*64, "name=^/newyou-test-"+"b"*32+"$", "label=io.newyou.disposable-test="+"b"*32])
            port.return_value.__enter__.return_value.bind.assert_called_once_with(("127.0.0.1", 56519))
        with patch.object(lease, "docker_absent", side_effect=[True, False]), patch.object(lease.socket, "socket") as port:
            with self.assertRaises(admission.AdmissionError):
                lease.prove_absent(op)
            port.assert_not_called()

    def test_unsafe_journal_cannot_be_overwritten(self):
        with lease.acquire("serial", BINDING):
            pass
        journal = self.state / lease.JOURNAL
        original = journal.read_bytes()
        journal.chmod(0o644)
        with self.assertRaisesRegex(admission.AdmissionError, "unsafe full-verification journal"):
            with lease.acquire("parallel", BINDING):
                self.fail("unsafe journal accepted")
        self.assertEqual(journal.read_bytes(), original)

    def test_parent_death_child_descriptor_and_durable_quarantine(self):
        # A disposable subprocess fixture only; no real application or Docker.
        # The parent creates a child holding the same FD, then announces exact
        # child PID. Killing only that fixture parent cannot free the lease.
        script = """
from pathlib import Path
import subprocess, sys
from tools import full_verification_lease as lease, parallel_admission as admission
admission.state_directory=lambda: Path(sys.argv[1])
with lease.acquire('serial',dict(head='a'*40,tree='b'*40,base='c'*40,merge_base='d'*40)) as current:
    current.begin('shared')
    child=subprocess.Popen([sys.executable,'-c','import time; time.sleep(60)'],pass_fds=(current.fd,))
    print(child.pid,flush=True)
    sys.stdin.read()
"""
        parent = subprocess.Popen([sys.executable, "-c", script, str(self.state)], cwd=ROOT,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        child_fd = None
        try:
            child = int(parent.stdout.readline().strip())
            child_fd = os.pidfd_open(child)
            parent.kill(); parent.wait(timeout=5)
            with self.assertRaises(admission.AdmissionError):
                with admission.exclusive():
                    self.fail("dead parent released the running child descriptor")
            # This exact owned synthetic child is the only process signalled.
            signal.pidfd_send_signal(child_fd, signal.SIGTERM)
            # The orphan's process exit is observed via its process identity/FD.
            for _ in range(100):
                try:
                    with admission.exclusive():
                        break
                except admission.AdmissionError:
                    import time
                    time.sleep(0.05)
            else:
                self.fail("synthetic child retained descriptor after exit")
            with self.assertRaisesRegex(admission.AdmissionError, "quarantine"):
                with lease.acquire("parallel", BINDING):
                    self.fail("durable launch intent lost on parent death")
        finally:
            if parent.poll() is None:
                parent.kill(); parent.wait(timeout=5)
            if child_fd is not None:
                try:
                    signal.pidfd_send_signal(child_fd, signal.SIGTERM)
                except ProcessLookupError:
                    pass
                finally:
                    os.close(child_fd)
