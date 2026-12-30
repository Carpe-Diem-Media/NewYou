"""Exercise the provisioning receipt without access to Docker or PostgreSQL."""

import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import full_verification_lease as full_lease, parallel_admission as admission

ROOT = Path(__file__).resolve().parents[1]
CONTAINER_ID = "a" * 64

DOCKER_SHIM = """import json
import os
import signal
import sys
from pathlib import Path

args = sys.argv[3:]
observation = Path(os.environ["DISPOSABLE_TEST_OBSERVATION"])
container_id = "a" * 64

if args[0] == "create":
    mount = args[args.index("--mount") + 1]
    directory = Path(mount.split(",")[1].removeprefix("src=")).parent
    receipt = directory / "allocation.log"
    observation.write_text(json.dumps({
        "before_create": receipt.read_text() if receipt.exists() else None,
        "name": args[args.index("--name") + 1],
        "execution": args[args.index("--label") + 1].split("=", 1)[1],
        "publish": args[args.index("--publish") + 1],
        "removed": [],
    }))
    mode = os.environ["DISPOSABLE_TEST_MODE"]
    if mode == "interrupt":
        os.kill(os.getpgrp(), signal.SIGTERM)
        sys.exit(1)
    print(container_id)
    sys.exit(1 if mode == "failed-create" else 0)

state = json.loads(observation.read_text())
mode = os.environ["DISPOSABLE_TEST_MODE"]
if args[0] == "start":
    sys.exit(1 if mode == "failed-start" else 0)
elif args[0] == "port":
    print(state["publish"].removesuffix(":5432"))
elif args[0] == "exec":
    sys.exit(0)
elif args[0] == "ps":
    assert args[-1] in ("id=" + container_id, "name=^/" + state["name"] + "$", "label=io.newyou.disposable-test=" + state["execution"])
    if mode == "still-present":
        print(container_id)
    sys.exit(1 if mode == "unknown-cleanup" else 0)
elif args[0] == "inspect":
    label = "foreign" if os.environ["DISPOSABLE_TEST_MODE"] == "unknown-owner" else state["execution"]
    print(container_id, label)
elif args[0] == "rm":
    state["removed"].append(args[-1])
    observation.write_text(json.dumps(state))
elif args[0] != "logs":
    sys.exit(91)
"""


def free_loopback_port():
    while True:
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        if port >= 1024 and port not in (5432, 55432, 55433, 55438, *range(55680, 55688)):
            return port


def lease_python_shim(directory, *, mock_port=False):
    """Patch state and reviewed executable selection only inside the synthetic fixture."""
    shim = directory / "python3"
    shim.write_text(f"#!{sys.executable}\n" + f"""import os,sys
from pathlib import Path
if sys.argv[1:3] == ['-m', 'tools.full_verification_lease']:
    sys.path.insert(0, os.getcwd())
    from tools import full_verification_lease, parallel_admission, local_verification
    parallel_admission.state_directory = lambda: Path({str(directory / 'lease-state')!r})
    # The synthetic Docker/mise wrapper must never consult the real installed
    # DevCore or canonical registry. Pin/digest behavior has separate tests.
    local_verification.select_executable = lambda **_: local_verification.EngineSelection('/synthetic/devcore-project', local_verification.legacy_pin())
    if {mock_port!r}:
        from unittest.mock import patch
        with patch.object(full_verification_lease.socket, "socket"):
            raise SystemExit(full_verification_lease.main(sys.argv[3:]))
    raise SystemExit(full_verification_lease.main(sys.argv[3:]))
if sys.argv[1:2] == ["-"]:
    Path({str(directory / "probe-observed")!r}).touch()
    if {mock_port!r}:
        raise SystemExit(0)
os.execv({sys.executable!r}, [{sys.executable!r}, *sys.argv[1:]])
""")
    shim.chmod(0o700)


class DisposableTestRunnerTests(unittest.TestCase):
    def test_broad_direct_wrapper_contends_before_provision_while_focused_stays_independent(self):
        with tempfile.TemporaryDirectory() as scratch:
            directory = Path(scratch)
            lease_python_shim(directory)
            docker = directory / "docker"
            docker.write_text(f"#!{sys.executable}\n" + DOCKER_SHIM)
            docker.chmod(0o700)
            mise = directory / "mise"
            mise.write_text('#!/bin/sh\necho "Result: 2 passed"\n')
            mise.chmod(0o700)
            observed = directory / "observed.json"
            env = {**os.environ, "PATH": str(directory) + os.pathsep + os.environ["PATH"],
                   "DISPOSABLE_TEST_MODE": "normal", "DISPOSABLE_TEST_OBSERVATION": str(observed)}
            base = ["bash", str(ROOT / "tools/disposable_test.sh"), str(free_loopback_port()), "--", "mix"]
            binding = dict(head="a"*40, tree="b"*40, base="c"*40, merge_base="d"*40)
            with patch.object(admission, "state_directory", return_value=directory/"lease-state"):
                for mode in ("serial", "parallel"):
                    with full_lease.acquire(mode, binding):
                        for tasks in (["check"], ["check.deep"], ["do", "check", "+", "check.deep"],
                                      ["test"], ["do", "test", "+", "format"],
                                      ["do", "--app", "synthetic", "test"],
                                      ["do", "--unknown", "check"], ["do", "format", "+", "compile"]):
                            with self.subTest(mode=mode, tasks=tasks):
                                blocked = subprocess.run([*base, *tasks], cwd=ROOT, env=env, capture_output=True,
                                                         text=True, timeout=15)
                                self.assertNotEqual(blocked.returncode, 0)
                                self.assertIn("another NewYou", blocked.stderr)
                                self.assertFalse(observed.exists())
                                self.assertFalse((directory / "probe-observed").exists())
                        focused = subprocess.run([*base, "test", "test/theme_test.exs"], cwd=ROOT, env=env,
                                                 capture_output=True, text=True, timeout=15)
                        self.assertEqual(focused.returncode, 0, focused.stderr)
                        self.assertTrue(observed.exists())
                        observed.unlink()
                        (directory / "probe-observed").unlink()
                direct = subprocess.run([*base, "do", "check", "+", "check.deep"], cwd=ROOT, env=env,
                                        capture_output=True, text=True, timeout=15)
                self.assertEqual(direct.returncode, 0, direct.stderr)
                journal = full_lease.read(directory/"lease-state")
                self.assertEqual(journal["mode"], "direct-disposable")
                self.assertEqual(journal["status"], "clean")
                self.assertEqual(journal["operation"]["phase"], "clean")

    def test_reserved_ports_fail_before_probe_or_docker_even_when_unbound(self):
        with tempfile.TemporaryDirectory() as scratch:
            directory = Path(scratch)
            observed = directory / "unexpected-command"
            # An otherwise successful, unbound socket probe is deliberately mocked.
            probe = directory / "python3"
            probe.write_text('#!/bin/sh\necho socket >> "$PORT_PROBE_OBSERVED"\nexit 0\n')
            probe.chmod(0o700)
            for name in ("docker", "mktemp", "openssl", "mise"):
                shim = directory / name
                shim.write_text('#!/bin/sh\necho command >> "$PORT_PROBE_OBSERVED"\nexit 97\n')
                shim.chmod(0o700)
            env = {
                **os.environ,
                "PATH": str(directory) + os.pathsep + os.environ["PATH"],
                "PORT_PROBE_OBSERVED": str(observed),
            }
            for port in (5432, 55432, 55433, 55438, *range(55680, 55688)):
                with self.subTest(port=port):
                    result = subprocess.run(
                        ["bash", str(ROOT / "tools/disposable_test.sh"), str(port), "--", "mix", "check"],
                        cwd=ROOT, env=env, capture_output=True, text=True, timeout=15, check=False,
                    )
                    self.assertEqual(1, result.returncode)
                    self.assertIn("selected port is reserved", result.stderr)
                    self.assertEqual("", result.stdout)
                    self.assertFalse(observed.exists())

    def test_free_port_probe_skips_each_protected_ephemeral_choice(self):
        for eligible in (55434, 55439):
            with self.subTest(eligible=eligible), patch.object(socket, "socket") as make:
                probe = make.return_value.__enter__.return_value
                probe.getsockname.side_effect = [
                    ("127.0.0.1", port) for port in (5432, 55432, 55433, 55438, *range(55680, 55688), eligible)
                ]
                self.assertEqual(eligible, free_loopback_port())
                self.assertEqual(13, probe.bind.call_count)

    def test_eligible_ports_still_reach_exact_disposable_cleanup(self):
        for port in (55434, 55439):
            with self.subTest(port=port), tempfile.TemporaryDirectory() as scratch:
                directory = Path(scratch)
                shim = directory / "docker"
                shim.write_text(f"#!{sys.executable}\n" + DOCKER_SHIM)
                shim.chmod(0o700)
                lease_python_shim(directory, mock_port=True)
                mise = directory / "mise"
                mise.write_text('#!/bin/sh\n[ "$*" = "exec -- mix check" ] || exit 92\necho "Result: 2 passed"\n')
                mise.chmod(0o700)
                observed = directory / "observed.json"
                run_id = "b" * 32
                result = subprocess.run(
                    ["bash", str(ROOT / "tools/disposable_test.sh"), str(port), "--handoff-id", run_id,
                     "--", "mix", "check"],
                    cwd=ROOT,
                    env={
                        **os.environ,
                        "PATH": str(directory) + os.pathsep + os.environ["PATH"],
                        "DISPOSABLE_TEST_MODE": "success",
                        "DISPOSABLE_TEST_OBSERVATION": str(observed),
                    },
                    capture_output=True, text=True, timeout=15, check=False,
                )
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertIn(f"Disposable TEST cleaned: {run_id} {port} {CONTAINER_ID}", result.stdout)
                state = json.loads(observed.read_text())
                self.assertEqual(f"127.0.0.1:{port}:5432", state["publish"])
                self.assertEqual([CONTAINER_ID], state["removed"])
                journal = full_lease.read(directory / "lease-state")
                self.assertEqual("clean", journal["status"])
                self.assertEqual("clean", journal["operation"]["phase"])

    def run_failure(self, mode, expected_status):
        with tempfile.TemporaryDirectory() as scratch:
            directory = Path(scratch)
            lease_python_shim(directory)
            shim = directory / "docker"
            shim.write_text(f"#!{sys.executable}\n" + DOCKER_SHIM)
            shim.chmod(0o700)
            mise = directory / "mise"
            mise.write_text('#!/bin/sh\n[ "$*" = "exec -- mix check" ] || exit 92\necho "Result: 2 passed"\n')
            mise.chmod(0o700)
            observed = directory / "observed.json"
            port = free_loopback_port()

            handoff = ["--handoff-id", "b"*32] if mode in ("still-present", "unknown-cleanup") else []
            result = subprocess.run(
                ["bash", str(ROOT / "tools/disposable_test.sh"), str(port), *handoff, "--", "mix", "check"],
                cwd=ROOT,
                env={
                    **os.environ,
                    "PATH": str(directory) + os.pathsep + os.environ["PATH"],
                    "DISPOSABLE_TEST_MODE": mode,
                    "DISPOSABLE_TEST_OBSERVATION": str(observed),
                },
                start_new_session=True,
                capture_output=True,
                text=True,
                timeout=15,
                check=False,
            )
            self.assertNotIn("Disposable TEST cleaned:", result.stdout)
            if mode in ("still-present", "unknown-cleanup"):
                self.assertIn("Result: 2 passed", result.stdout)
            match = re.search(r"^Disposable TEST diagnostics: (.+)$", result.stderr, re.M)
            self.assertIsNotNone(match, result.stderr)
            evidence = Path(match[1])
            self.addCleanup(shutil.rmtree, evidence)
            self.assertEqual(expected_status, result.returncode, result.stderr)
            journal = json.loads((directory / "lease-state" / full_lease.JOURNAL).read_text())
            self.assertEqual(journal["status"], "clean" if mode == "failed-start" else "quarantined")
            state = json.loads(observed.read_text())
            expected = (
                f"execution={state['execution']}\n"
                f"name={state['name']}\n"
                f"port={port}\n"
            )
            self.assertEqual(f"newyou-test-{state['execution']}", state["name"])
            self.assertEqual(f"127.0.0.1:{port}:5432", state["publish"])
            self.assertEqual(expected, state["before_create"])
            self.assertEqual(0o700, evidence.stat().st_mode & 0o777)
            self.assertFalse((evidence / "admin-password").exists())
            receipt = evidence / "allocation.log"
            self.assertEqual(0o600, receipt.stat().st_mode & 0o777)
            return expected, receipt.read_text(), state["removed"]

    def test_mix_success_cannot_mask_incomplete_or_uncertain_cleanup(self):
        for mode in ("still-present", "unknown-cleanup"):
            with self.subTest(mode=mode):
                _, _, removed = self.run_failure(mode, 1)
                self.assertEqual([CONTAINER_ID], removed)

    def test_interrupted_create_preserves_intent_without_unsafe_cleanup(self):
        expected, receipt, removed = self.run_failure("interrupt", 143)
        self.assertEqual(expected, receipt)
        self.assertEqual([], removed)

    def test_failed_create_does_not_trust_its_output_as_a_container_id(self):
        expected, receipt, removed = self.run_failure("failed-create", 1)
        self.assertEqual(expected, receipt)
        self.assertEqual([], removed)

    def test_failed_start_preserves_reported_id_and_cleans_the_verified_container(self):
        expected, receipt, removed = self.run_failure("failed-start", 1)
        self.assertEqual(expected + f"container={CONTAINER_ID}\n", receipt)
        self.assertEqual([CONTAINER_ID], removed)

    def test_failed_start_leaves_container_with_an_unverified_label_untouched(self):
        getsockname = socket.socket.getsockname
        for first_port in (None, 55432, 55433, 5432, 55438, *range(55680, 55688)):
            with self.subTest(first_port=first_port):
                ports = [first_port] if first_port is not None else []

                def candidate(probe):
                    return ("127.0.0.1", ports.pop()) if ports else getsockname(probe)

                with patch.object(socket.socket, "getsockname", candidate):
                    expected, receipt, removed = self.run_failure("unknown-owner", 1)
                self.assertFalse(ports)
                self.assertEqual(expected + f"container={CONTAINER_ID}\n", receipt)
                self.assertEqual([], removed)
