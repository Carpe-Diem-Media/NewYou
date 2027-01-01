from contextlib import chdir
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import local_verification, parallel_admission as admission


class DevCoreVerificationTests(unittest.TestCase):
    def test_prepare_installs_verified_tailwind_before_mix(self):
        request = dict(protocol=1, generation="abc", source=dict(head="sha", tree="sha"),
                       seed=17, evidence="evidence")
        binary = Path("_build/tailwind-linux-x64-4.3.3")

        def fetch(args, *, stdout, check):
            self.assertTrue(check)
            self.assertEqual(args[:2], ["curl", "-q"])
            for option in ("--proto", "--proto-redir"):
                self.assertEqual(args[args.index(option) + 1], "=https")
            self.assertIn("--fail", args)
            self.assertNotIn("--insecure", args)
            self.assertNotIn("-k", args)
            self.assertEqual(args[-1], "https://github.com/tailwindlabs/tailwindcss/releases/download/"
                                       "v4.3.3/tailwindcss-linux-x64")
            stdout.write(b"verified")

        def assets(args):
            self.assertIn("assets.setup", args)
            self.assertEqual(binary.read_bytes(), b"verified")
            self.assertTrue(os.access(binary, os.X_OK))

        with (TemporaryDirectory() as tmp, chdir(tmp),
              patch.dict(os.environ, DEVCORE_VERIFY_GENERATION="abc"),
              patch.object(local_verification.ci, "git", return_value="sha"),
              patch.object(local_verification, "mix", side_effect=assets) as mix,
              patch.object(local_verification.subprocess, "run", side_effect=fetch),
              patch.object(local_verification, "TAILWIND_SHA256", hashlib.sha256(b"verified").hexdigest())):
            local_verification.adapter("prepare", request)
            mix.assert_called_once()

    def test_cold_warm_corrupt_symlink_and_failure_through_cli(self):
        good = b"verified test fixture"
        digest = hashlib.sha256(good).hexdigest()
        target = Path("_build/tailwind-linux-x64-4.3.3")
        with (TemporaryDirectory() as d, chdir(d),
              patch.object(local_verification, "TAILWIND_SHA256", digest),
              patch.object(sys, "argv", ["local_verification", "prepare-serial-tailwind"]),
              patch.object(local_verification.platform, "system", return_value="Linux"),
              patch.object(local_verification.platform, "machine", return_value="x86_64"),
              patch('builtins.print')):
            for setup, expected, body in (
                ("cold", ["curl"], good), ("warm", [], good),
                ("corrupt", ["curl"], good), ("symlink", ["curl"], good),
                ("bad_body", ["curl"], b"bad"), ("failed_transfer", ["curl"], good),
                ("unsafe_build", [], good)):
                with self.subTest(setup=setup):
                    if setup in ("corrupt", "bad_body", "failed_transfer"):
                        target.write_bytes(b"wrong")
                    if setup == "symlink":
                        Path("outside").write_bytes(good)
                        Path("outside").chmod(0o700)
                        target.unlink()
                        target.symlink_to(Path("outside").absolute())
                    if setup == "unsafe_build":
                        target.unlink()
                        target.parent.rmdir()
                        Path("other").mkdir()
                        target.parent.symlink_to(Path("other").absolute())
                    calls = []

                    def run(cmd, **kw):
                        calls.append(cmd[0])
                        self.assertTrue(kw["check"])
                        if cmd[0] == "curl":
                            self.assertEqual(cmd[1], "-q")
                            for arg in ("--proto", "--proto-redir"):
                                self.assertEqual(cmd[cmd.index(arg) + 1], "=https")
                            self.assertNotIn("-k", cmd)
                            kw["stdout"].write(body)
                            if setup == "failed_transfer":
                                raise subprocess.CalledProcessError(60, cmd)

                    with patch.object(local_verification.subprocess, "run", side_effect=run):
                        if setup in ("bad_body", "unsafe_build"):
                            with self.assertRaisesRegex(ValueError, "checksum|directory"):
                                local_verification.main()
                        elif setup == "failed_transfer":
                            with self.assertRaises(subprocess.CalledProcessError):
                                local_verification.main()
                        else:
                            local_verification.main()
                    self.assertEqual(calls, expected)
                    if setup in ("cold", "warm", "corrupt", "symlink"):
                        self.assertFalse(target.is_symlink())
                        self.assertEqual(target.read_bytes(), good)
                        self.assertTrue(target.stat().st_mode & 0o100)
                    if setup in ("bad_body", "failed_transfer"):
                        self.assertEqual(target.read_bytes(), b"wrong")
                        self.assertEqual(list(target.parent.iterdir()), [target])

    def test_tailwind_pins_match_hosted_setup(self):
        root = Path(__file__).resolve().parents[1]
        setup = (root / ".github/actions/application-test-setup/action.yml").read_text()
        self.assertIn(f"version={local_verification.TAILWIND_VERSION}\n", setup)
        self.assertIn(f"sha256={local_verification.TAILWIND_SHA256}\n", setup)

    def test_failed_tailwind_download_or_checksum_leaves_no_binary(self):
        for error in (subprocess.CalledProcessError(60, "curl"), None):
            with (self.subTest(error=error), TemporaryDirectory() as tmp, chdir(tmp),
                  patch.object(local_verification.subprocess, "run", side_effect=error)):
                with self.assertRaises(subprocess.CalledProcessError if error else ValueError):
                    local_verification.install_tailwind()
                self.assertEqual(list(Path("_build").iterdir()), [])

    def test_rejects_wrong_candidate_even_with_a_green_engine_state(self):
        source = {"head": "head", "tree": "tree"}
        record = {"source": {"head": "stale", "tree": "tree"}, "state": "completed", "cleanup": "clean"}
        with self.assertRaisesRegex(ValueError, "candidate"):
            local_verification.validate_receipt(record, {}, source, "base", 17, False)

    def test_receipt_requires_distinct_clean_disposable_containers(self):
        source = {"head": "head", "tree": "tree"}
        allocations = [dict(identity=letter * 32, id=letter * 64, port=port, creation="absent")
                       for letter, port in (("a", 55434), ("b", 55435))]
        record = dict(source=source, state="completed", cleanup="clean",
                      generation="c" * 32, allocations=allocations)
        verdict = dict(source=source, base="base", generation=record["generation"], protocol=1,
                       status="complete", seed=17, deep=False, tests=1,
                       allocations=[row["identity"] for row in allocations])
        receipt = local_verification.validate_receipt(record, verdict, source, "base", 17, False)
        self.assertEqual(receipt["workers"], 2)
        for change in (dict(id=allocations[0]["id"]), dict(port=55433), dict(creation="uncertain")):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "allocation"):
                changed = dict(record, allocations=[allocations[0], dict(allocations[1], **change)])
                local_verification.validate_receipt(changed, verdict, source, "base", 17, False)

    def test_ordinary_workload_identity_cannot_be_replaced_by_isolated_proof(self):
        ci = local_verification.ci
        identity = [ci.WORKLOAD_FILE, "NewYou.Commerce.IntegratedWorkloadTest",
                    "test IW-05 counts distinct verified obligations, preserving missing and late facts", ""]
        declared = dict(kind="declared", identity=identity)
        suite = dict(kind="suite", mode="discover", seed=17, max_cases=4)
        discovery = [declared, suite]
        events = [declared, dict(kind="finished", identity=identity, status="passed", us=1),
                  dict(kind="module", file=ci.WORKLOAD_FILE, status="passed", us=2),
                  dict(suite, mode="execute")]
        files = [ci.WORKLOAD_FILE]
        result = dict(protocol=1, source="source", generation="generation", seed=17, shard=1,
                      allocation="worker", units=files, status="executed", events=events)

        def verify(rows):
            return local_verification.verify_inventory(
                discovery, [files], ["worker"], {ci.WORKLOAD_FILE: "hash"},
                [dict(result, events=rows)], "source", "generation", 17)

        self.assertEqual(verify(events), (1, {ci.WORKLOAD_FILE: 2}))
        isolated = [*identity[:2], ci.WORKLOAD_TEST, ""]
        swapped = [dict(row, identity=isolated) if "identity" in row else row for row in events]
        with self.assertRaisesRegex(ValueError, "executed identities differ"):
            verify(swapped)
        with self.assertRaisesRegex(ValueError, "execution differs"):
            verify([events[0], *events[2:]])
        with self.assertRaisesRegex(ValueError, "execution differs"):
            verify([events[0], events[1], *events[1:]])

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

    def test_preflight_age_uses_monotonic_clock_and_rejects_missing_or_reversed_time(self):
        rows = self.samples()
        with patch.object(admission.time, "monotonic", return_value=180):
            self.assertEqual(admission.MAX_PRELAUNCH_WINDOW_AGE_SECONDS, 60)
            self.assertEqual(admission.preflight_age(rows), 60)
            with self.assertRaisesRegex(admission.AdmissionError, "no samples"):
                admission.preflight_age([])
        with patch.object(admission.time, "monotonic", return_value=119):
            with self.assertRaisesRegex(admission.AdmissionError, "clock moved backwards"):
                admission.preflight_age(rows)

    def test_recheck_preserves_actual_rejected_sample_and_original_swap_budget(self):
        rows = self.samples()
        current = dict(rows[-1], pressure=dict(rows[-1]["pressure"], cpu=(1.01, 120000)))
        with patch.object(admission, "sample", return_value=current):
            with self.assertRaisesRegex(admission.AdmissionError, "cpu PSI changed") as failed:
                admission.recheck(rows)
            self.assertEqual(failed.exception.rejected_sample, current)

        original_first = self.samples()[0]
        for extra in (0, 1):
            for row in rows:
                row["swap_out_bytes"] = admission.MAX_SWAP_OUT + extra
            current = dict(rows[-1], at=121)
            with patch.object(admission, "sample", return_value=current):
                if not extra:
                    self.assertEqual(admission.recheck(rows, original_first=original_first), current)
                else:
                    with self.assertRaisesRegex(admission.AdmissionError, "limit 16 MiB") as failed:
                        admission.recheck(rows, original_first=original_first)
                    self.assertEqual(failed.exception.rejected_sample, current)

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

    def test_workload_spread_boundaries_are_host_specific_at_each_admission_check(self):
        for host in ("jc-kubuntu", "acer-server", "dell-server", "jc-kubuntu.example"):
            for group in ("agent", "browser", "BEAM"):
                limit = (1024 if host == "jc-kubuntu" and group != "BEAM" else 512) * admission.MIB
                with self.subTest(host=host, group=group, limit=limit), \
                     patch.object(admission, "gethostname", return_value=host):
                    self.assertEqual(admission.is_kubuntu_host(), host == "jc-kubuntu")
                    rows = self.samples()
                    middle = rows[len(rows) // 2]
                    middle["pss"][group] = limit
                    admission.check_window(rows)
                    middle["pss"][group] += 1
                    with self.assertRaisesRegex(admission.AdmissionError, f"{group} memory changed"):
                        admission.check_window(rows)
                    middle["pss"][group] -= 1

                    now = dict(rows[-1], at=rows[-1]["at"] + 1,
                               pss=dict(rows[-1]["pss"], **{group: limit}))
                    with patch.object(admission, "sample", return_value=now):
                        self.assertEqual(admission.recheck(rows), now)
                    admission.check_execution_start(rows[0], rows[-1], now)
                    now["pss"][group] += 1
                    with patch.object(admission, "sample", return_value=now):
                        with self.assertRaisesRegex(admission.AdmissionError, f"{group} memory changed"):
                            admission.recheck(rows)
                    with self.assertRaisesRegex(admission.AdmissionError, f"{group} memory changed"):
                        admission.check_execution_start(rows[0], rows[-1], now)

    def test_window_rejects_workload_and_psi_drift(self):
        rows = self.samples()
        rows[-1]["pss"]["BEAM"] = 512 * admission.MIB + 1
        with self.assertRaisesRegex(admission.AdmissionError, "BEAM memory changed"):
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

    def test_four_or_two_checks_actual_admission_before_preparation(self):
        first, immediate = self.samples()[::24]
        with (TemporaryDirectory() as directory,
              patch.object(admission, "state_directory", return_value=Path(directory)),
              patch.object(admission, "sample", return_value=immediate),
              admission.exclusive() as fd):
            request = dict(generation="trial", source={"head": "h", "tree": "t"}, seed=17,
                           deep=False, evidence=str(Path(directory) / "evidence"))
            identity = admission.process_identity(os.getpid())
            admission.bind_launch(fd, request["source"], 17, False, first, immediate, four_or_two=True)
            with patch.object(admission.os, "getppid", return_value=os.getpid()), \
                 patch.object(admission, "process_stat", return_value=["S", os.getpid(), *range(18)]), \
                 patch.object(admission, "process_identity", return_value=identity):
                for count, generation in [(1, "trial"), (2, "trial"), (3, "trial"), (4, "stale"), (4, "trial")]:
                    record = dict(generation=generation, source=request["source"], state="preparing",
                                  allocations=[{}] * count)
                    (Path(directory) / "state.json").write_text(json.dumps(record))
                    if count in (2, 4) and generation == "trial":
                        admission.authorize_execution_start(request)
                    else:
                        message = "deferred" if count == 1 else "invalid admission"
                        with self.assertRaisesRegex(admission.AdmissionError, message):
                            admission.authorize_execution_start(request)

    def test_adapter_describe_checks_post_admission_before_returning_cache_settings(self):
        request = dict(protocol=1, generation="generation", source={"head": "h", "tree": "t"},
                       seed=17, evidence="/unused", deep=False)
        with patch.dict("os.environ", DEVCORE_VERIFY_GENERATION="generation"), \
             patch.object(local_verification.ci, "git", side_effect=["h", "t"] * 2), \
             patch.object(admission, "authorize_execution_start", create=True,
                          side_effect=admission.AdmissionError("preflight expired")) as gate:
            with self.assertRaisesRegex(admission.AdmissionError, "preflight expired"):
                local_verification.adapter("describe", request)
            gate.assert_called_once_with(request)
            gate.side_effect = admission.CapacityDeferred("insufficient capacity")
            with patch("sys.stderr"), self.assertRaises(SystemExit) as stopped:
                local_verification.adapter("describe", request)
            self.assertEqual(stopped.exception.code, os.EX_TEMPFAIL)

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
