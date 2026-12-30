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
        self.enterContext(patch.object(lease.local_verification, "select_executable", return_value=
            lease.local_verification.EngineSelection("/reviewed/devcore-project", lease.local_verification.legacy_pin())))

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
            wrapper = ["11111111-1111-1111-1111-111111111111", os.getpid(), "1"]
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
from types import SimpleNamespace
local_verification.pwd.getpwuid=lambda _uid: SimpleNamespace(pw_dir={str(scratch)!r})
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
                             patch.object(lease, "boot_identity", return_value="22222222-2222-2222-2222-222222222222"):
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
            row["operation"].update(phase="create-uncertain", wrapper=["11111111-1111-1111-1111-111111111111", 48123, "1"])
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
                         patch.object(lease, "boot_identity", return_value="22222222-2222-2222-2222-222222222222"), \
                         patch.object(lease, "prove_absent", side_effect=[ValueError("Docker unresolved"), None]) as verify:
                        with self.assertRaisesRegex(ValueError, "Docker unresolved"):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed after reboot")
                        self.assertEqual(lease.read(state)["status"], "active")
                        lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed after reboot")
                        self.assertEqual(verify.call_count, 2)
                    self.assertEqual(lease.read(state)["status"], "clean")

    def test_protected_direct_transition_and_journal_deny_before_lock_docker_or_socket(self):
        for port in (5432, 55432, 55433, 55438, 1023, 65536, *admission.EIGHT_PORTS):
            with self.subTest(port=port), patch.object(lease, "acquire") as held, \
                 patch.object(admission, "state_directory") as state, \
                 patch.object(lease, "docker_absent") as docker, patch.object(lease.socket, "socket") as probe:
                with self.assertRaisesRegex(admission.AdmissionError, "unreserved"):
                    lease.direct(port, "", ["mix", "check"])
                with self.assertRaisesRegex(admission.AdmissionError, "unreserved"):
                    lease.transition("claim", "a"*32, port)
                with self.assertRaisesRegex(admission.AdmissionError, "unreserved"):
                    lease.prove_absent(dict(port=port))
                for untouched in (held, state, docker, probe): untouched.assert_not_called()
        for port in (55434, 55439, 56519):
            with self.subTest(eligible=port), patch.object(lease, "acquire",
                    side_effect=admission.AdmissionError("synthetic stop before work")) as held:
                with self.assertRaisesRegex(admission.AdmissionError, "synthetic stop"):
                    lease.direct(port, "", ["mix", "check"])
                held.assert_called_once_with("direct-disposable")
        for port in (5432, 55432, 55433, 55438, *admission.EIGHT_PORTS):
            with self.subTest(corrupt_port=port):
                state = self.scratch / ("corrupt-" + str(port))
                with patch.object(admission, "state_directory", return_value=state):
                    with lease.acquire("serial", BINDING) as current:
                        current.begin("disposable", execution="d"*32, port=56519)
                        expected = current.row["lease"]
                    row = lease.read(state)
                    row["operation"]["port"] = port
                    # Emulate a corrupted retained journal without calling
                    # the production validator or mutating any real lock.
                    journal = state / lease.JOURNAL
                    journal.write_text(json.dumps(row))
                    original = journal.read_bytes()
                    with patch.object(admission, "exclusive") as held, \
                         patch.object(lease, "docker_absent") as docker, patch.object(lease.socket, "socket") as probe:
                        with self.assertRaises(admission.AdmissionError):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="synthetic evidence")
                        with self.assertRaises(admission.AdmissionError):
                            with lease.acquire("parallel", BINDING):
                                self.fail("invalid old journal admitted")
                        for untouched in (held, docker, probe): untouched.assert_not_called()
                    self.assertEqual(journal.read_bytes(), original)

    def test_malformed_owner_boot_is_not_distinct_boot_recovery(self):
        with lease.acquire("parallel", BINDING) as current:
            current.begin("parallel")
            expected = current.row["lease"]
        row = lease.read(self.state)
        row["status"] = "active"
        row["operation"]["processes_drained"] = False
        row["owner"][0] = "not-a-boot-id"
        (self.state / lease.JOURNAL).write_text(json.dumps(row))
        with patch.object(admission,"exclusive") as held, patch.object(lease,"canonical_registry_clean") as registry:
            with self.assertRaises(admission.AdmissionError):
                lease.recover(expected, reviewed_drained=expected, evidence_ref="synthetic reboot claim")
            held.assert_not_called()
            registry.assert_not_called()

    def write_canonical(self, state, generation, owner, checkout, source, allocations, **overrides):
        registry = state.parent / "devcore-verification-v1"
        registry.mkdir(mode=0o700, parents=True, exist_ok=True)
        run = registry / ("run-" + generation)
        run.mkdir(mode=0o700)
        row = dict(generation=generation, owner=owner, checkout=str(checkout), source=source,
                   allocations=allocations, cleanup="clean", state="incomplete")
        row.update(overrides)
        path = run / "state.json"
        path.write_text(json.dumps(row))
        path.chmod(0o600)
        return path

    def stock_allocation(self, generation, port=55434, aid="b"*32, cid="e"*64, creation="absent"):
        result = dict(port=port, identity=aid, name=f"dc-verify-{generation}-{port}", id=cid)
        if creation is not None:
            result["creation"] = creation
        return result

    def test_parallel_recovery_needs_process_drain_and_exact_generation_absence(self):
        for mode in ("same-boot-drained", "distinct-boot"):
            with self.subTest(mode=mode):
                state = self.scratch / mode / "lease"
                checkout = self.scratch.resolve()
                generation = "a"*32
                with patch.object(admission, "state_directory", return_value=state):
                    with lease.acquire("parallel", BINDING, checkout) as current:
                        current.begin("parallel")
                        boot = current.row["owner"][0]
                        launch = [boot, 48123, "7"]
                        with patch.object(lease, "identity", return_value=launch):
                            current.record_launch(launch[1])
                        expected = current.row["lease"]
                    self.write_canonical(state, generation, launch, checkout,
                                         {"head":BINDING["head"],"tree":BINDING["tree"]},
                                         [self.stock_allocation(generation)])
                    row = lease.read(state)
                    row["status"] = "active"
                    row["operation"]["processes_drained"] = False
                    lease.save(state, row)
                    # Even a perfect matching clean engine row does not prove
                    # a dead same-boot owner's unknown descendants absent.
                    with patch.object(lease, "identity", return_value=None), \
                         patch.object(lease, "tagged", return_value=[]), \
                         patch.object(lease, "boot_identity", return_value=boot), \
                         patch.object(lease, "canonical_registry_clean") as registry:
                        with self.assertRaisesRegex(admission.AdmissionError, "same-boot process drain"):
                            lease.recover(expected, reviewed_drained=expected, evidence_ref="synthetic clean engine")
                        registry.assert_not_called()
                        self.assertEqual(lease.read(state)["status"], "active")
                    if mode == "same-boot-drained":
                        row["operation"]["processes_drained"] = True
                        lease.save(state, row)
                    current_boot = boot if mode == "same-boot-drained" else "22222222-2222-2222-2222-222222222222"
                    with patch.object(lease, "identity", return_value=None), \
                         patch.object(lease, "tagged", return_value=[]), \
                         patch.object(lease, "boot_identity", return_value=current_boot), \
                         patch.object(lease, "docker_absent", return_value=True) as docker, \
                         patch.object(lease.socket, "socket") as probe:
                        lease.recover(expected, reviewed_drained=expected, evidence_ref="reviewed exact registry")
                        self.assertEqual([c.args[0] for c in docker.call_args_list], [
                            "id="+"e"*64, "name=^/dc-verify-"+generation+"-55434$",
                            "label=io.devcore.verify.allocation="+"b"*32,
                            "label=io.devcore.verify.generation="+generation])
                        probe.return_value.__enter__.return_value.bind.assert_called_once_with(("127.0.0.1",55434))
                    self.assertEqual(lease.read(state)["status"], "clean")

    def test_parallel_registry_missing_ambiguous_or_invalid_never_probes_any_resource(self):
        source = {"head":BINDING["head"],"tree":BINDING["tree"]}
        checkout = self.scratch.resolve()
        boot = lease.boot_identity()
        launch = [boot,48123,"7"]
        for case in ("missing-registry", "wrong-owner", "ambiguous", "unresolved-creation",
                     "protected-unrelated", "duplicate-unrelated", "duplicate-label",
                     "unsafe-unrelated", "invalid-source"):
            with self.subTest(case=case), patch.object(lease, "identity", return_value=None):
                state = self.scratch / case / "lease"
                row = dict(binding=BINDING, checkout=str(checkout), operation=dict(launch=launch))
                generation = "a"*32
                if case != "missing-registry":
                    owner = [boot,48124,"8"] if case=="wrong-owner" else launch
                    creation = None if case=="unresolved-creation" else "absent"
                    self.write_canonical(state,generation,owner,checkout,source,
                                         [self.stock_allocation(generation,creation=creation)])
                if case in ("ambiguous","protected-unrelated","duplicate-unrelated","duplicate-label","unsafe-unrelated","invalid-source"):
                    other = "c"*32
                    other_owner = launch if case=="ambiguous" else [boot,48125,"9"]
                    other_source = source if case=="ambiguous" else {"head":"f"*40,"tree":"d"*40}
                    allocations = [self.stock_allocation(other,port=55438 if case=="protected-unrelated" else 55435)]
                    if case=="duplicate-unrelated":
                        allocations.append(self.stock_allocation(other,port=55435,aid="d"*32,cid="f"*64))
                    if case=="duplicate-label":
                        allocations.append(self.stock_allocation(other,port=55436,cid="f"*64))
                    if case=="invalid-source":
                        other_source = {"head":"not-a-sha","tree":"d"*40}
                    path = self.write_canonical(state,other,other_owner,checkout,other_source,allocations)
                    if case=="unsafe-unrelated":
                        path.chmod(0o644)
                with patch.object(admission,"state_directory",return_value=state), \
                     patch.object(lease,"docker_absent") as docker, patch.object(lease.socket,"socket") as probe:
                    with self.assertRaises(admission.AdmissionError):
                        lease.canonical_registry_clean(row)
                    docker.assert_not_called()
                    probe.assert_not_called()

    def test_parallel_registry_legacy_unrelated_clean_row_and_known_exact_launch(self):
        state = self.scratch / "unique" / "lease"
        source = {"head":BINDING["head"],"tree":BINDING["tree"]}
        checkout = self.scratch.resolve()
        boot = lease.boot_identity()
        launch = [boot,48123,"7"]
        row = dict(binding=BINDING, checkout=str(checkout), operation=dict(launch=launch))
        self.write_canonical(state,"a"*32,launch,checkout,source,
                             [self.stock_allocation("a"*32)])
        # Actual historical stock rows lack creation but are structurally
        # private and clean; they must never be used as current exact proof.
        self.write_canonical(state,"c"*32,[boot,48124,"8"],checkout,{"head":"f"*40,"tree":"d"*40},
                             [self.stock_allocation("c"*32,55435,creation=None)])
        with patch.object(admission,"state_directory",return_value=state), \
             patch.object(lease,"identity",return_value=None), \
             patch.object(lease,"docker_absent",return_value=True) as docker, \
             patch.object(lease.socket,"socket") as probe:
            lease.canonical_registry_clean(row)
            probe.return_value.__enter__.return_value.bind.assert_called_once_with(("127.0.0.1",55434))
            self.assertTrue(all("c"*32 not in call.args[0] for call in docker.call_args_list))

    def test_unknown_parallel_launch_cannot_reuse_stale_matching_generation_after_reboot(self):
        checkout = self.scratch.resolve()
        source = {"head":BINDING["head"],"tree":BINDING["tree"]}
        boot = lease.boot_identity()
        previous_owner = [boot,48124,"8"]
        # An exact same-candidate historical clean run existed before the
        # current launch. It cannot stand in for our missing launch identity.
        self.write_canonical(self.state,"a"*32,previous_owner,checkout,source,
                             [self.stock_allocation("a"*32)])
        with lease.acquire("parallel", BINDING, checkout) as current:
            current.begin("parallel")
            expected = current.row["lease"]
        row = lease.read(self.state)
        row["status"] = "active"
        row["operation"]["processes_drained"] = False
        self.assertIsNone(row["operation"]["launch"])
        lease.save(self.state,row)
        with patch.object(lease,"identity",return_value=None), \
             patch.object(lease,"tagged",return_value=[]), \
             patch.object(lease,"boot_identity",return_value="22222222-2222-2222-2222-222222222222"), \
             patch.object(lease,"docker_absent") as docker, patch.object(lease.socket,"socket") as probe:
            with self.assertRaisesRegex(admission.AdmissionError,"launch identity unavailable"):
                lease.recover(expected,reviewed_drained=expected,evidence_ref="reviewed prior same-candidate row")
            docker.assert_not_called()
            probe.assert_not_called()
        self.assertEqual(lease.read(self.state)["status"],"active")

    def test_parallel_unsubmitted_can_only_be_certified_by_original_live_owner_before_attempt(self):
        operation="a"*32
        with lease.acquire("parallel",BINDING) as current:
            self.assertEqual(current.planned_parallel_environment(operation)[lease.TAG],operation)
            self.assertIsNone(current.row["operation"])
            current.begin("parallel",engine_pin=lease.local_verification.legacy_pin(),operation_id=operation)
            with self.assertRaises(admission.AdmissionError):current.parallel_not_started("f"*32)
            with patch.object(lease,"surviving_children",return_value=[48123]):
                with self.assertRaises(admission.AdmissionError):current.parallel_not_started(operation)
            current.parallel_not_started(operation)
            self.assertEqual(current.row["operation"]["launch_disposition"],"not-submitted")
            self.assertEqual(current.row["operation"]["phase"],"clean")
            with self.assertRaises(admission.AdmissionError):current.complete()
            with self.assertRaises(admission.AdmissionError):current.expect_success()
        self.assertEqual(lease.read(self.state)["status"],"clean")
        with lease.acquire("parallel",BINDING) as current:
            current.begin("parallel",engine_pin=lease.local_verification.legacy_pin(),operation_id=operation)
            current.parallel_launch_attempted(operation)
            with self.assertRaises(admission.AdmissionError):current.parallel_not_started(operation)
        self.assertEqual(lease.read(self.state)["status"],"quarantined")
        with self.assertRaises(admission.AdmissionError):
            with lease.acquire("serial",BINDING):self.fail("unknown attempted launch admitted")

    def test_unsubmitted_durable_terminal_save_survives_loss_before_context_finish(self):
        operation="a"*32
        with patch.object(lease.Lease,"finish",side_effect=RuntimeError("synthetic owner loss before finish")):
            with self.assertRaisesRegex(RuntimeError,"synthetic owner loss"):
                with lease.acquire("parallel",BINDING) as current:
                    current.begin("parallel",engine_pin=lease.local_verification.legacy_pin(),operation_id=operation)
                    current.parallel_not_started(operation)
                    durable=lease.read(self.state)
                    self.assertEqual(durable["status"],"clean")
                    self.assertEqual(durable["operation"]["launch_disposition"],"not-submitted")
                    self.assertTrue(durable["operation"]["processes_drained"])
                    with self.assertRaises(admission.AdmissionError):current.expect_success()
                    with self.assertRaises(admission.AdmissionError):current.begin("parallel")
                    # Clean metadata does not unlock the still-live owner.
                    with self.assertRaises(admission.AdmissionError):
                        with admission.exclusive():self.fail("held OFD was released by terminal metadata")
        # No recovery guess, generation fabrication or success receipt is needed.
        self.assertEqual(lease.read(self.state)["status"],"clean")
        with lease.acquire("serial",BINDING):pass

    def test_unsubmitted_terminal_disposition_fails_closed_if_final_drain_is_unexpected(self):
        for surprise in ([48123],admission.AdmissionError("final drain unreadable")):
            with self.subTest(surprise=surprise),tempfile.TemporaryDirectory() as tmp:
                state=Path(tmp)/"state"
                with patch.object(admission,"state_directory",return_value=state), \
                     patch.object(lease,"surviving_children",side_effect=[[],surprise]):
                    if isinstance(surprise,Exception):
                        with self.assertRaisesRegex(admission.AdmissionError,"final drain unreadable"):
                            with lease.acquire("parallel",BINDING) as current:
                                op=current.begin("parallel",engine_pin=lease.local_verification.legacy_pin())
                                current.parallel_not_started(op["id"])
                    else:
                        with lease.acquire("parallel",BINDING) as current:
                            op=current.begin("parallel",engine_pin=lease.local_verification.legacy_pin())
                            current.parallel_not_started(op["id"])
                    retained=lease.read(state)
                    self.assertEqual(retained["status"],"quarantined")
                    self.assertNotIn("launch_disposition",retained["operation"])
                    self.assertFalse(retained["operation"]["processes_drained"])
                    with self.assertRaises(admission.AdmissionError):
                        with lease.acquire("serial",BINDING):self.fail("unexpected residue admitted")

    def test_parallel_recovery_requires_same_recorded_pin_in_both_directions(self):
        old=lease.local_verification.legacy_pin(); previous=admission.previous_eight_pin(); new=admission.eight_pin()
        for recorded in (None,old,previous,new):
            for actual in (old,previous,new):
                self.assert_ordinary_recovery_pin(recorded,actual)

    def assert_ordinary_recovery_pin(self,recorded,actual):
        with self.subTest(recorded=recorded,actual=actual), tempfile.TemporaryDirectory() as tmp:
            state=Path(tmp)/"state"
            with patch.object(admission,"state_directory",return_value=state):
                with lease.acquire("parallel",BINDING) as current:
                    current.begin("parallel",engine_pin=recorded)
                    launch=[current.row["owner"][0],48123,"7"]
                    with patch.object(lease,"identity",return_value=launch):current.record_launch(launch[1])
                    expected=current.row["lease"]
                with patch.object(lease,"identity",return_value=None),patch.object(lease,"tagged",return_value=[]), \
                     patch.object(lease.local_verification,"select_executable",return_value=lease.local_verification.EngineSelection("/reviewed",actual)), \
                     patch.object(lease,"canonical_registry_clean") as registry,patch.object(lease,"docker_absent") as docker,patch.object(lease.socket,"socket") as probe:
                    if recorded is not None and actual!=recorded:
                        with self.assertRaisesRegex(admission.AdmissionError,"recorded recovery launcher pin"):
                            lease.recover(expected,reviewed_drained=expected,evidence_ref="synthetic reviewed drain")
                        registry.assert_not_called();self.assertEqual(lease.read(state)["status"],"quarantined")
                    else:
                        lease.recover(expected,reviewed_drained=expected,evidence_ref="synthetic reviewed drain")
                        registry.assert_called_once();self.assertEqual(lease.read(state)["status"],"clean")
                    docker.assert_not_called();probe.assert_not_called()

    def historical_exact_row(self,pin,status="quarantined"):
        owner=[lease.boot_identity(),48123,"7"]
        launcher=[owner[0],48124,"8"]
        return dict(schema=1,mode="parallel",lease="a"*32,owner=owner,
                    checkout=str(self.scratch.resolve()),binding=BINDING,status=status,
                    operation=dict(id="b"*32,kind="parallel",launch=launcher,
                        phase="clean" if status=="clean" else "launch-intent",
                        processes_drained=True,profile=admission.EXACT_EIGHT,engine_pin=pin))

    def test_historical_exact_recovery_requires_matching_recorded_expanded_pin(self):
        prior=admission.previous_eight_pin(); current=admission.eight_pin()
        for recorded in (prior,current):
            for actual in (lease.local_verification.legacy_pin(),prior,current):
                with self.subTest(recorded=recorded,actual=actual),tempfile.TemporaryDirectory() as tmp:
                    state=Path(tmp)/"state";state.mkdir(mode=0o700)
                    row=self.historical_exact_row(recorded)
                    with patch.object(admission,"state_directory",return_value=state):
                        lease.save(state,row)
                        self.assertEqual(lease.read(state),row)
                        with patch.object(lease,"identity",return_value=None),patch.object(lease,"tagged",return_value=[]), \
                             patch.object(lease.local_verification,"select_executable",return_value=lease.local_verification.EngineSelection("/reviewed",actual)) as select, \
                             patch.object(lease,"canonical_registry_clean") as registry,patch.object(lease,"docker_absent") as docker,patch.object(lease.socket,"socket") as probe:
                            if actual!=recorded:
                                with self.assertRaisesRegex(admission.AdmissionError,"recorded recovery launcher pin"):
                                    lease.recover(row["lease"],reviewed_drained=row["lease"],evidence_ref="synthetic exact recorded recovery")
                                registry.assert_not_called()
                                self.assertEqual(lease.read(state),row)
                            else:
                                lease.recover(row["lease"],reviewed_drained=row["lease"],evidence_ref="synthetic exact recorded recovery")
                                registry.assert_called_once()
                                self.assertEqual(registry.call_args.args[0]["lease"],row["lease"])
                                self.assertEqual(lease.read(state)["status"],"clean")
                            select.assert_called_once_with()
                            docker.assert_not_called();probe.assert_not_called()

    def test_historical_clean_exact_journal_accepts_new_acquire_but_not_old_exact_launch(self):
        # A clean historical operation may reference an archived generation.
        # Reading it and acquiring a fresh lease must not attempt to recover
        # that archived row. New exact begin still requires current pin.
        self.state.mkdir(mode=0o700)
        previous=self.historical_exact_row(admission.previous_eight_pin(),status="clean")
        lease.save(self.state,previous)
        with patch.object(lease,"canonical_registry_clean") as registry:
            self.assertEqual(lease.read(self.state),previous)
            with lease.acquire("parallel",BINDING) as current:
                with self.assertRaisesRegex(admission.AdmissionError,"unsupported common lease profile"):
                    current.begin("parallel",profile=admission.EXACT_EIGHT,engine_pin=admission.previous_eight_pin())
                self.assertIsNone(lease.read(self.state)["operation"])
                op=current.begin("parallel",profile=admission.EXACT_EIGHT,engine_pin=admission.eight_pin())
                current.parallel_not_started(op["id"])
            self.assertEqual(lease.read(self.state)["status"],"clean")
            registry.assert_not_called()

    def test_exact_eight_peer_requires_real_common_descriptor_and_durable_launch(self):
        with lease.acquire("parallel", BINDING, self.scratch) as current:
            owner = current.row["owner"]
            # Actual current descriptor is the held OFD; another opening of
            # the same inode is not authority.
            self.assertEqual(lease.held_peer_fd(self.state, owner, current.fd),
                             [os.fstat(current.fd).st_dev, os.fstat(current.fd).st_ino])
            with open(self.state/"parallel.lock", "rb") as other:
                with self.assertRaises(admission.AdmissionError):
                    lease.held_peer_fd(self.state, owner, other.fileno())
            op = current.begin("parallel", profile=admission.EXACT_EIGHT, engine_pin=admission.eight_pin())
            engine = [owner[0], 48123, "7"]
            with patch.object(lease, "identity", return_value=engine):
                current.record_launch(engine[1])
            approval = dict(handoff=owner, checkout=str(self.scratch), fd=current.fd,
                            lease_binding={"lease":current.row["lease"],"operation":op["id"]})
            request = dict(source={key:BINDING[key] for key in ("head","tree")})
            with patch.object(lease,"identity",side_effect=lambda pid: owner if pid==owner[1] else engine), \
                 patch.object(lease,"ancestor",return_value=True), \
                 patch.object(lease,"held_peer_fd",return_value=[1,2]) as peer:
                self.assertEqual(lease.require_exact_eight_peer(approval,request,engine),[1,2])
                for wrong in (dict(approval,lease_binding=dict(approval["lease_binding"],operation="f"*32)),
                              dict(approval,checkout="/wrong"),dict(approval,handoff=engine)):
                    with self.assertRaises(admission.AdmissionError):
                        lease.require_exact_eight_peer(wrong,request,engine)
                peer.assert_called_once_with(self.state,engine,current.fd)

    def test_exact_eight_registry_recovery_uses_only_bound_high_pool(self):
        generation="a"*32
        owner=[lease.boot_identity(),48123,"7"]
        checkout=self.scratch.resolve()
        source={key:BINDING[key] for key in ("head","tree")}
        row=dict(binding=BINDING,checkout=str(checkout),operation=dict(launch=owner,profile=admission.EXACT_EIGHT,engine_pin=admission.eight_pin()))
        allocations=[self.stock_allocation(generation,port,aid=f"{i:032x}",cid=f"{i:064x}") for i,port in enumerate(admission.EIGHT_PORTS,1)]
        path=self.write_canonical(self.state,generation,owner,checkout,source,allocations,profile=admission.EXACT_EIGHT,seed=17,deep=True,schedulers=2)
        with patch.object(lease,"identity",return_value=None), patch.object(admission,"require_clean_cache_publication"), patch.object(lease,"docker_absent",return_value=True) as docker, patch.object(lease.socket,"socket") as probe:
            lease.canonical_registry_clean(row)
            self.assertEqual(docker.call_count,25)
            self.assertEqual([call.args[0][1] for call in probe.return_value.__enter__.return_value.bind.call_args_list],list(admission.EIGHT_PORTS))
            docker.reset_mock();probe.reset_mock()
            lease.canonical_registry_clean(dict(row,operation=dict(row["operation"],engine_pin=admission.previous_eight_pin())))
            self.assertEqual(docker.call_count,25)
            self.assertEqual([call.args[0][1] for call in probe.return_value.__enter__.return_value.bind.call_args_list],list(admission.EIGHT_PORTS))
            for bad in (dict(row,operation=dict(row["operation"],profile=None)),dict(row,operation=dict(row["operation"],engine_pin=lease.local_verification.legacy_pin()))):
                docker.reset_mock();probe.reset_mock()
                with self.assertRaises(admission.AdmissionError):lease.canonical_registry_clean(bad)
                docker.assert_not_called();probe.assert_not_called()
            state=json.loads(path.read_text())
            for changed in (dict(state,state="completed",allocations=[]),
                            dict(state,state="completed",allocations=[dict(a,id=None,creation="not-submitted") for a in allocations])):
                path.write_text(json.dumps(changed))
                with self.assertRaisesRegex(admission.AdmissionError,"completed exact-eight"):
                    lease.canonical_registry_clean(row)
                docker.assert_not_called();probe.assert_not_called()
            path.write_text(json.dumps(dict(state,state="completed")))
            lease.canonical_registry_clean(row);self.assertEqual(docker.call_count,25)
            docker.reset_mock();probe.reset_mock()
            path.write_text(json.dumps(dict(state,state="failed",allocations=[])))
            lease.canonical_registry_clean(row);docker.assert_called_once_with("label=io.devcore.verify.generation="+generation);probe.assert_not_called()
            docker.reset_mock();probe.reset_mock()
            state["allocations"][0]["port"]=55438;path.write_text(json.dumps(state))
            with self.assertRaises(admission.AdmissionError):lease.canonical_registry_clean(row)
            docker.assert_not_called();probe.assert_not_called()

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
