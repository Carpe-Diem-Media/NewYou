"""Synthetic source-owned lease and recovery contracts. No live database access."""
import fcntl
import hashlib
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

    def test_effective_mise_environment_guard_refuses_managed_and_alternate_before_backend(self):
        # Pure fake Mise/DevCore executables: no shared database, no real tool.
        for mode in ("ordinary", "managed", "alternate", "shadow", "wrong-digest"):
            with self.subTest(mode=mode):
                scratch = self.scratch / mode
                scratch.mkdir()
                state = scratch / "lease-state"
                backend = scratch / ".local/bin/devcore-project"
                backend.parent.mkdir(parents=True)
                marker = scratch / "backend-invoked"
                backend.write_text("""#!/bin/sh
if [ "$1" = --version ]; then echo 'devcore-project 1.3.1'; exit 0; fi
if [ "$*" = 'verify --help' ]; then echo 'usage: devcore-project verify options'; exit 0; fi
printf called > "$FAKE_BACKEND_MARKER"
""")
                backend.chmod(0o700)
                digest = hashlib.sha256(backend.read_bytes()).hexdigest() if mode != "wrong-digest" else "0"*64
                if mode == "shadow":
                    shadow = scratch / "devcore-project"
                    shadow.write_text('#!/bin/sh\nprintf shadow > "$FAKE_BACKEND_MARKER"\n')
                    shadow.chmod(0o700)
                shim = scratch / "python3"
                shim.write_text(f"#!{sys.executable}\n" + f"""import os,sys
from pathlib import Path
sys.path.insert(0,os.getcwd())
from tools import full_verification_lease, parallel_admission, local_verification
parallel_admission.state_directory=lambda: Path({str(state)!r})
local_verification.SHA256={digest!r}
assert sys.argv[1:3] == ['-m','tools.full_verification_lease']
raise SystemExit(full_verification_lease.main(sys.argv[3:]))
""")
                shim.chmod(0o700)
                mise = scratch / "mise"
                mise.write_text("""#!/bin/sh
[ "$1" = exec ] && [ "$2" = -- ] || exit 97
shift 2
case $FAKE_MISE_MODE in
  managed) export DEVCORE_SLOT_JOB=synthetic ;;
  alternate) export DEVCORE_PROJECT_CONF="$FAKE_ALTERNATE" ;;
esac
exec "$@"
""")
                mise.chmod(0o700)
                alternate = scratch / "alternate.conf"
                alternate.write_text("SLOT_POOL=managed\n")
                argv = ["mise","exec","--","devcore-project","run","test","--","mix","check"]
                actual = lease.guarded_shared_command(argv)
                self.assertEqual(actual[:3], argv[:3])
                env = {key: value for key, value in os.environ.items()
                       if not key.startswith("DEVCORE_SLOT_") and key != "DEVCORE_PROJECT_CONF"}
                env.update(HOME=str(scratch), PATH=os.pathsep.join((str(scratch), str(backend.parent), env["PATH"])),
                           FAKE_MISE_MODE=mode, FAKE_ALTERNATE=str(alternate), FAKE_BACKEND_MARKER=str(marker))
                with patch.dict(os.environ, env, clear=True), patch.object(admission, "state_directory", return_value=state):
                    with lease.acquire("serial", BINDING, ROOT) as current:
                        # Outer environment is ordinary in all cases; only Mise
                        # introduces the unsupported actual child environment.
                        lease.require_ordinary_shared(ROOT)
                        current.begin("shared")
                        effective_env = current.environment()
                        effective_env.update({lease.FD: str(current.fd), lease.LEASE: current.row["lease"]})
                        with subprocess.Popen(actual, cwd=ROOT, env=effective_env, pass_fds=(current.fd,),
                                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as child:
                            current.record_launch(child.pid)
                            _stdout, errors = child.communicate(timeout=10)
                        if mode == "ordinary":
                            self.assertEqual(child.returncode, 0, errors)
                            self.assertTrue(marker.exists())
                            current.complete()
                        else:
                            self.assertNotEqual(child.returncode, 0)
                            expected_error = {"managed": "managed nested", "alternate": "alternate",
                                              "shadow": "reviewed DevCore executable", "wrong-digest": "reviewed DevCore executable"}
                            self.assertIn(expected_error[mode], errors)
                            self.assertFalse(marker.exists())
                    row = lease.read(state)
                    self.assertEqual(row["status"], "clean" if mode == "ordinary" else "quarantined")
                    if mode != "ordinary":
                        self.assertTrue(row["operation"]["processes_drained"])
                # No inherited lease: internal ordinary guard is not a raw route.
                if mode == "ordinary":
                    marker.unlink()
                    result = subprocess.run(actual, cwd=ROOT, env=env, capture_output=True, text=True, timeout=10)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertFalse(marker.exists())

    def test_reap_rescans_for_adopted_descendants_and_fails_on_uncertainty(self):
        # Deterministic adoption race: an exiting direct child can leave a
        # previously invisible markerless descendant adopted by our subreaper.
        with patch.object(lease, "child_pids", side_effect=[[11], [12]]), \
             patch.object(lease.os, "waitpid", side_effect=[(11, 0), (0, 0)]) as wait:
            self.assertEqual(lease.surviving_children(), [12])
            self.assertEqual([call.args[0] for call in wait.call_args_list], [11, 12])
        with patch.object(lease, "child_pids", side_effect=[[11], [12], []]), \
             patch.object(lease.os, "waitpid", side_effect=[(11, 0), (12, 0)]):
            self.assertEqual(lease.surviving_children(), [])
        with patch.object(lease, "child_pids", return_value=[11]), \
             patch.object(lease.os, "waitpid", side_effect=ChildProcessError):
            with self.assertRaisesRegex(admission.AdmissionError, "identity changed"):
                lease.surviving_children()

    def test_unknown_ordinary_same_boot_drain_requires_authoritative_proof(self):
        for mode in ("owner-drained", "owner-dead"):
            with self.subTest(mode=mode):
                state = self.scratch / mode
                with patch.object(admission, "state_directory", return_value=state):
                    with lease.acquire("serial", BINDING) as current:
                        current.begin("shared")
                        boot = current.row["owner"][0]
                        launch = [boot, 48123, "7"]
                        with patch.object(lease, "identity", return_value=launch):
                            current.record_launch(launch[1])
                        self.assertEqual(lease.read(state)["operation"]["launch"], launch)
                        expected = current.row["lease"]
                    row = lease.read(state)
                    self.assertTrue(row["operation"]["processes_drained"])
                    self.assertEqual(row["status"], "quarantined")
                    if mode == "owner-dead":
                        # Simulate durable intent before original supervisor
                        # death: no completed authoritative drain was written.
                        row["status"] = "active"
                        row["operation"]["processes_drained"] = False
                        lease.save(state, row)
                    with patch.object(lease, "identity", return_value=None), \
                         patch.object(lease, "tagged", return_value=[]), \
                         patch.object(lease, "boot_identity", return_value=boot):
                        if mode == "owner-dead":
                            with self.assertRaisesRegex(admission.AdmissionError, "same-boot process drain"):
                                lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed reference")
                            self.assertEqual(lease.read(state)["status"], "active")
                        else:
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed reference")
                            self.assertEqual(lease.read(state)["status"], "clean")
                    if mode == "owner-dead":
                        with patch.object(lease, "identity", return_value=None), \
                             patch.object(lease, "tagged", return_value=[]), \
                             patch.object(lease, "boot_identity", return_value="distinct-boot"):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed after reboot")
                        self.assertEqual(lease.read(state)["status"], "clean")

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
                     ["mix", "test", "test/../other_test.exs"], ["mix", "test", "test/focus_test.exs", "--unknown"],
                     ["mix", "do", "--app", "synthetic", "test"], ["mix", "do", "--unknown", "check"],
                     ["mix", "do", "format", "+", "compile"]):
            self.assertTrue(lease.broad_tasks(args), args)
        for args in (["mix", "test", "test/focus_test.exs"], ["mix", "check.architecture"],
                     ["mix", "test", "test/focus_test.exs:9", "--seed", "123"]):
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

    def test_disposable_same_boot_unknown_descendant_cannot_clear_on_database_absence(self):
        for phase in ("create-uncertain", "known-id"):
            with self.subTest(phase=phase):
                state = self.scratch / phase
                with patch.object(admission, "state_directory", return_value=state):
                    with lease.acquire("serial", BINDING) as current:
                        current.begin("disposable", execution="d"*32, port=56519)
                        row = lease.read(state)
                        boot = row["owner"][0]
                        row["operation"].update(phase=phase, wrapper=[boot, 48123, "1"],
                                                container=None if phase == "create-uncertain" else "a"*64)
                        lease.save(state, row)
                        expected = row["lease"]
                    # Simulate supervisor loss before original live drain
                    # disposition, with no marker or known wrapper remaining.
                    row = lease.read(state)
                    row["status"] = "active"
                    row["operation"]["processes_drained"] = False
                    lease.save(state, row)
                    with patch.object(lease, "identity", return_value=None), \
                         patch.object(lease, "tagged", return_value=[]), \
                         patch.object(lease, "boot_identity", return_value=boot), \
                         patch.object(lease, "prove_absent") as verify:
                        with self.assertRaisesRegex(admission.AdmissionError, "same-boot process drain"):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed exact absence")
                        verify.assert_not_called()
                        self.assertEqual(lease.read(state)["status"], "active")
                    # A distinct boot rules out the earlier process population,
                    # but exact database absence must still pass independently.
                    with patch.object(lease, "identity", return_value=None), \
                         patch.object(lease, "tagged", return_value=[]), \
                         patch.object(lease, "boot_identity", return_value="distinct-boot"), \
                         patch.object(lease, "prove_absent", side_effect=[ValueError("Docker unresolved"), None]) as verify:
                        with self.assertRaisesRegex(ValueError, "Docker unresolved"):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed after reboot")
                        self.assertEqual(lease.read(state)["status"], "active")
                        lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed after reboot")
                        self.assertEqual(verify.call_count, 2)
                    self.assertEqual(lease.read(state)["status"], "clean")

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
    current.record_launch(child.pid)
    print(child.pid,flush=True)
    sys.stdin.read()
"""
        parent = subprocess.Popen([sys.executable, "-c", script, str(self.state)], cwd=ROOT,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        child_fd = None
        try:
            child = int(parent.stdout.readline().strip())
            child_fd = os.pidfd_open(child)
            self.assertEqual(lease.read(self.state)["operation"]["launch"], lease.identity(child))
            parent.kill(); parent.wait(timeout=5)
            self.assertFalse(lease.read(self.state)["operation"]["processes_drained"])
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
            try:
                if parent.poll() is None:
                    parent.kill(); parent.wait(timeout=5)
                if child_fd is not None:
                    try:
                        signal.pidfd_send_signal(child_fd, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    finally:
                        os.close(child_fd)
            finally:
                parent.stdin.close()
                parent.stdout.close()
