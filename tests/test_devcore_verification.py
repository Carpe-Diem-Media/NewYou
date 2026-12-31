from contextlib import chdir
from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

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
        newer = local_verification.validate_receipt(record, verdict, source, "base", 17, False,
                                                       pin=admission.eight_pin())
        self.assertEqual(newer["workers"], 2)
        self.assertEqual(newer["devcore_release"], admission.EIGHT_RELEASE)
        self.assertEqual(newer["devcore_sha256"], admission.EIGHT_SHA256)
        previous=local_verification.validate_receipt(record,verdict,source,"base",17,False,pin=admission.previous_eight_pin())
        self.assertEqual((previous["workers"],previous["devcore_version"],previous["devcore_release"],previous["devcore_sha256"]),
                         (2,admission.EIGHT_PREVIOUS_VERSION,admission.EIGHT_PREVIOUS_RELEASE,admission.EIGHT_PREVIOUS_SHA256))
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
            with patch.object(local_verification.pwd, "getpwuid", return_value=SimpleNamespace(pw_dir=home)), \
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


class ExactEightConsumerTests(unittest.TestCase):
    source = {"head": "a" * 40, "tree": "b" * 40}
    base = "c" * 40
    generation = "d" * 32
    engine = ["12345678-1234-1234-1234-123456789abc", 42, "11"]
    handoff = ["12345678-1234-1234-1234-123456789abc", 41, "10"]
    lease_binding = {"lease":"a"*32,"operation":"b"*32}

    def sample(self, at):
        return dict(at=at, available_bytes=21 * 1024**3, swap_out_bytes=0,
                    pss={"agent": 0, "browser": 0, "BEAM": 0},
                    pressure={name: [0, at*1000] for name in admission.PSI_LIMITS})

    @staticmethod
    def write(path, value):
        path.write_text(json.dumps(value))
        path.chmod(0o600)

    def allocation_rows(self, *, complete=True):
        result = []
        for index, port in enumerate(admission.EIGHT_PORTS, 1):
            result.append(dict(port=port, identity=f"{index:032x}",
                               id=f"{index:064x}" if complete else None,
                               name=f"dc-verify-{self.generation}-{port}",
                               creation="absent" if complete else "not-submitted"))
        return result

    def row(self, *, complete=True):
        return dict(profile=admission.EXACT_EIGHT, source=self.source, generation=self.generation,
                    seed=17, deep=True, schedulers=2, owner=self.engine, allocations=self.allocation_rows(complete=complete),
                    state="completed" if complete else "preparing", cleanup="clean" if complete else "pending",
                    cache="hit", admission=self.metric())

    def metric(self, at=None):
        value = dict(available=21*1024**3, swap_out=0, cpus=24, affinity=list(range(24)),
                     cpu_limits=[["max", "100000"]], load=1.0, disk_free=40*1024**3,
                     io={name:["some avg10=0.0 avg60=0.0 total=0", "full avg10=0.0 avg60=0.0 total=0"]
                         for name in ("memory", "io")})
        if at is not None:
            value["observed_at"] = at
        return value

    def preflight(self, witness, *, aged=False):
        initial = [self.sample(i) for i in range(0, 121, 5)]
        value = dict(binding=dict(self.source, base=self.base), status="engine-observing",
                     samples=initial, immediate=self.sample(121),
                     exact_eight_witness=str(witness))
        if aged:
            value.update(initial_samples=initial, samples=[self.sample(i) for i in range(200, 321, 5)],
                         immediate=self.sample(321),
                         refresh=dict(reason="aged after focused verification", age_seconds=80,
                                      limit_seconds=60, post_refresh_age_seconds=1))
        return value

    def make_screen(self, root, run, record, *, start=True):
        witness = root / ("exact-eight-launch-" + "e"*32 + ".json")
        preflight = self.preflight(witness)
        self.write(root / ("parallel-preflight-" + "f"*32 + ".json"), preflight)
        initial = preflight["samples"][0]
        launch = preflight["immediate"]
        proof = dict(status="accepted", generation=self.generation, source=self.source, seed=17, deep=True,
                     execution_profile=admission.eight_profile(), engine_pin=admission.eight_pin(),
                     engine=self.engine, handoff=self.handoff, first=initial, launch=launch, lease_binding=self.lease_binding,
                     prelaunch=admission.prelaunch_observation(preflight, self.source, initial, launch),
                     samples=[self.sample(i) for i in range(122, 243, 5)], immediate=self.sample(243))
        self.write(witness, proof)
        self.write(run/"exact-profile-preflight.json", dict(profile=admission.EXACT_EIGHT, requested=8,
               samples=[self.metric(i) for i in range(122, 243, 5)]))
        for phase in ("before-execution", "post-describe", "before-databases"):
            self.write(run/"evidence"/f"exact-profile-{phase}.json",
                       dict(profile=admission.EXACT_EIGHT, requested=8, generation=self.generation,
                            phase=phase, accepted=True, admitted=record["admission"], current=record["admission"]))
        if start:
            self.write(run/"evidence/newyou-exact-eight-start.json",
                       dict(generation=self.generation, source=self.source, seed=17, deep=True,
                            execution_profile=admission.eight_profile(), engine_pin=admission.eight_pin(),
                            handoff=self.handoff, engine=self.engine, fd=7, lease_identity=[1, 2], lease_binding=self.lease_binding,
                            observed=self.sample(244), witness_sha256=hashlib.sha256(witness.read_bytes()).hexdigest()))
            self.make_process_proofs(run, record)
            baseline=dict(self.metric(),swap_used=0,cpu=[1]*8,iowait_ticks=1)
            self.write(run/"evidence/resources.json",dict(profile=admission.EXACT_EIGHT,baseline=baseline,
                samples=[dict(baseline,at=200,phase="running",owned_processes=8,owned_rss_bytes=100),
                         dict(baseline,at=300,phase="verifying",owned_processes=1,owned_rss_bytes=50)]))
            self.write(run/"evidence/postgres.json",dict(units=["backends","blocks_read","blocks_hit"],rows=["0|1|2"]*8))
        return witness, proof

    def make_process_proofs(self, run, record, *, cleanup=True):
        identity = dict(generation=self.generation, source=self.source, engine=self.engine, handoff=self.handoff, lease_binding=self.lease_binding)
        (run/"evidence").mkdir(exist_ok=True, mode=0o700)
        self.write(run/"evidence/newyou-exact-eight-processes.json",
                   dict(identity, status="exited", exit_code=0, observed_descendants=[]))
        if cleanup:
            self.write(run/"evidence/newyou-exact-eight-cleanup.json",
                       dict(identity, status="absent", engine_exited=True, handoff_active=True,
                            observed_descendants=[], tagged_processes=[], work_absent=True, admin_absent=True,
                            pending_cache_absent=True, allocations=local_verification.exact_immutable_allocations(record["allocations"])))

    def test_exact_terminal_lease_must_bind_clean_owner_launch_source_and_operation(self):
        binding=dict(self.source,base=self.base,merge_base=self.base)
        checkout=Path("/fixture")
        observation=dict(handoff=self.handoff,engine=self.engine,lease_binding=self.lease_binding)
        row=dict(schema=1,lease=self.lease_binding["lease"],owner=self.handoff,mode="parallel",
                 checkout=str(checkout),binding=binding,status="clean",
                 operation=dict(id=self.lease_binding["operation"],kind="parallel",phase="clean",launch=self.engine,
                                processes_drained=True,profile=admission.EXACT_EIGHT,engine_pin=admission.eight_pin()))
        self.assertEqual(local_verification.validate_terminal_eight_lease(row,binding,checkout,observation),row)
        for changed in (dict(row,status="active"),dict(row,owner=self.engine),dict(row,binding=dict(binding,head="f"*40)),
                        dict(row,operation=dict(row["operation"],processes_drained=False)),
                        dict(row,operation=dict(row["operation"],id="f"*32)),
                        dict(row,operation=dict(row["operation"],launch=self.handoff))):
            with self.assertRaises(ValueError):
                local_verification.validate_terminal_eight_lease(changed,binding,checkout,observation)

    def test_alternate_home_does_not_authorize_shadow_engine(self):
        with TemporaryDirectory() as actual, TemporaryDirectory() as alternate:
            binary = Path(alternate)/".local/bin/devcore-project"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"foreign home")
            with (patch.dict(os.environ, HOME=alternate),
                  patch.object(local_verification.pwd, "getpwuid", return_value=SimpleNamespace(pw_dir=actual)),
                  patch.object(local_verification.shutil, "which", return_value=str(binary)),
                  patch.object(local_verification.subprocess, "check_output") as invoke):
                with self.assertRaisesRegex(ValueError, "shadowed"):
                    local_verification.select_executable(exact_workers=8)
                invoke.assert_not_called()

    def test_aged_prelaunch_replay_refuses_missing_refresh_swap_or_stale_launch(self):
        witness = Path("/fixture/witness.json")
        approved = self.preflight(witness, aged=True)
        first, launch = approved["initial_samples"][0], approved["immediate"]
        admission.prelaunch_observation(approved, self.source, first, launch)
        for case in ("missing-refresh", "gap-swap", "age", "first", "launch"):
            changed = deepcopy(approved)
            if case == "missing-refresh": changed.pop("refresh")
            elif case == "gap-swap":
                for row in [*changed["samples"], changed["immediate"]]: row["swap_out_bytes"]=4096
            elif case == "age": changed["refresh"]["age_seconds"]=60
            elif case == "first": changed["initial_samples"][0]["available_bytes"]+=1
            elif case == "launch": changed["immediate"]["at"]=381
            with self.subTest(case=case), self.assertRaises(ValueError):
                admission.prelaunch_observation(changed, self.source, first, changed["immediate"] if case in ("gap-swap","launch") else launch)

    def test_engine_metric_replays_all_pinned_guard_values(self):
        metric = self.metric()
        admission.engine_metric(metric, metric)
        alternatives = dict(cpus=17, affinity=list(range(23)), cpu_limits=[["1700000","100000"]],
                            load=10.0, disk_free=14*1024**3, available=18*1024**3,
                            swap_out=4096, io={"memory":["some avg10=0", "full avg10=1.2"],"io":["some avg10=0","full avg10=0"]})
        for key, value in alternatives.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                admission.engine_metric(dict(metric, **{key:value}), metric)

    def test_only_reviewed_binary_versions_and_capability_are_selected(self):
        for kind in ("legacy", "previous-eight", "eight", "wrong-digest", "wrong-version",
                     "wrong-capability", "previous-wrong-capability"):
            with self.subTest(kind=kind), TemporaryDirectory() as temporary:
                home = Path(temporary)
                binary = home/".local/bin/devcore-project"
                binary.parent.mkdir(parents=True)
                binary.write_bytes(b"test artifact")
                binary.chmod(0o700)
                digest = hashlib.sha256(binary.read_bytes()).hexdigest()
                legacy = kind == "legacy"
                previous = kind.startswith("previous-")
                expected = (local_verification.legacy_pin() if legacy else
                            admission.previous_eight_pin() if previous else admission.eight_pin())
                version = "9.9.9" if kind == "wrong-version" else expected["version"]
                help_text = "usage: devcore-project verify "
                if not legacy and not kind.endswith("wrong-capability"):
                    help_text += "[--exact-workers {8}]"
                patch_module = local_verification if legacy else admission
                pin_name = ("SHA256" if legacy else "EIGHT_PREVIOUS_SHA256" if previous else "EIGHT_SHA256")
                with (patch.object(local_verification.pwd, "getpwuid", return_value=SimpleNamespace(pw_dir=str(home))),
                      patch.object(local_verification.shutil, "which", return_value=str(binary)),
                      patch.object(patch_module, pin_name, digest if kind != "wrong-digest" else "0"*64),
                      patch.object(local_verification, "require_legacy_compatible") as barrier,
                      patch.object(local_verification.subprocess, "check_output",
                                   side_effect=[f"devcore-project {version}\n", help_text] * 2) as invoke):
                    if kind.startswith("wrong") or kind == "previous-wrong-capability":
                        with self.assertRaises(ValueError):
                            local_verification.select_executable()
                        barrier.assert_not_called()
                    elif legacy or previous:
                        result = local_verification.select_executable()
                        self.assertEqual(result.pin, local_verification.legacy_pin() if legacy else admission.previous_eight_pin())
                        with self.assertRaisesRegex(ValueError, "older releases cannot admit eight"):
                            local_verification.select_executable(exact_workers=8)
                        self.assertEqual(invoke.call_count, 2)
                        if legacy:
                            barrier.assert_called_once()
                        else:
                            barrier.assert_not_called()
                    else:
                        self.assertEqual(local_verification.select_executable().pin, admission.eight_pin())
                        self.assertEqual(local_verification.select_executable(exact_workers=8).pin, admission.eight_pin())
                        barrier.assert_not_called()

    def test_expanded_prior_pin_ordinary_selection_preserves_marker_but_refuses_exact_launch(self):
        # Actual synthetic registry marker remains intact.  Only legacy 1.3.1
        # is unable to read the expanded format; older expanded 1.4.0 can run
        # ordinary jobs with the marker but cannot start a new exact profile.
        with TemporaryDirectory() as temporary:
            home = Path(temporary)
            binary = home/".local/bin/devcore-project"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"test artifact")
            binary.chmod(0o700)
            digest = hashlib.sha256(binary.read_bytes()).hexdigest()
            registry=home/"registry"
            registry.mkdir(mode=0o700)
            marker=registry/"exact-profile-reservations.json"
            self.write(marker, {"schema":1,"exact_profile_records":True})
            original=marker.read_bytes()
            with (patch.object(local_verification.pwd,"getpwuid",return_value=SimpleNamespace(pw_dir=str(home))),
                  patch.object(local_verification.shutil,"which",return_value=str(binary)),
                  patch.object(admission,"registry_directory",return_value=registry)):
                with (patch.object(local_verification,"SHA256",digest),
                      patch.object(local_verification.subprocess,"check_output",
                                   side_effect=["devcore-project 1.3.1\n","usage: devcore-project verify "])):
                    with self.assertRaisesRegex(ValueError,"archive"):
                        local_verification.select_executable()
                with (patch.object(admission,"EIGHT_PREVIOUS_SHA256",digest),
                      patch.object(local_verification.subprocess,"check_output",
                                   side_effect=["devcore-project 1.4.0\n","usage: devcore-project verify [--exact-workers {8}]"]) as invoke):
                    self.assertEqual(local_verification.select_executable().pin,admission.previous_eight_pin())
                    with self.assertRaisesRegex(ValueError,"older releases cannot admit eight"):
                        local_verification.select_executable(exact_workers=8)
                    self.assertEqual(invoke.call_count,2)
            self.assertEqual(marker.read_bytes(),original)

    def test_older_executable_cannot_bypass_live_records_or_rollback_marker(self):
        with TemporaryDirectory() as temp:
            state = Path(temp)
            run = state / f"run-{self.generation}"
            run.mkdir(mode=0o700)
            marker = state / "exact-profile-reservations.json"
            with patch.object(admission, "registry_directory", return_value=state):
                self.write(run/"state.json", self.row())
                with self.assertRaisesRegex(ValueError, "extended live"):
                    local_verification.require_legacy_compatible()
                self.write(marker, {"schema": 1, "exact_profile_records": True})
                with self.assertRaisesRegex(ValueError, "archive"):
                    local_verification.require_legacy_compatible()
                # Synthetic model of the upstream independently validated
                # clean archival: retained row+byte manifest, then barrier removal.
                archive = state/"archived-exact-profiles-v1"
                archive.mkdir(mode=0o700)
                raw = (run/"state.json").read_bytes()
                run.rename(archive/run.name)
                self.write(archive/(run.name+".manifest.json"),
                           {"schema":1,"generation":self.generation,"files":{"state.json":{
                            "bytes":len(raw),"sha256":hashlib.sha256(raw).hexdigest()}}})
                marker.unlink()
                local_verification.require_legacy_compatible()
                marker.symlink_to(state/"missing-marker-target")
                with self.assertRaisesRegex(ValueError, "archive"):
                    local_verification.require_legacy_compatible()
                marker.unlink()
                run.mkdir(mode=0o700)
                self.write(run/"state.json", {"allocations": [{"port": 55434}]})
                local_verification.require_legacy_compatible()

    def test_exact_profile_and_ordered_ids_reject_loopholes(self):
        for changed in (None, {"name": "exact-twelve"},
                        dict(admission.eight_profile(), workers=8.0),
                        dict(admission.eight_profile(), ports=[55438, *admission.EIGHT_PORTS[1:]])):
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                admission.request_profile({"execution_profile": changed})
        self.assertIsNone(admission.request_profile({}))
        self.assertEqual(admission.request_profile({"execution_profile": admission.eight_profile()}),
                         admission.EXACT_EIGHT)
        row = self.row()
        admission.eight_allocations(row, source=self.source, generation=self.generation, seed=17, deep=True,
                                     creation="absent")
        for change in ("short", "duplicate", "protected", "wrong-deep", "wrong-scheduler", "missing-id"):
            altered = deepcopy(row)
            if change == "short": altered["allocations"].pop()
            elif change == "duplicate": altered["allocations"][1]["id"] = altered["allocations"][0]["id"]
            elif change == "protected": altered["allocations"][0]["port"] = 55438
            elif change == "wrong-deep": altered["deep"] = 1
            elif change == "wrong-scheduler": altered["schedulers"] = 4
            else: altered["allocations"][0]["id"] = None
            with self.subTest(change=change), self.assertRaises(ValueError):
                admission.eight_allocations(altered, source=self.source, generation=self.generation,
                                             seed=17, deep=True, creation="absent")

    def test_exact_describe_ack_matches_profile_but_preserves_ordinary_cache_inputs(self):
        request = dict(protocol=1, source=self.source, generation=self.generation, seed=17, deep=True,
                       execution_profile=admission.eight_profile(), evidence="/fixture/evidence")
        row = self.row(complete=False)
        with (patch.dict(os.environ, DEVCORE_VERIFY_GENERATION=self.generation),
              patch.object(local_verification.ci, "git", side_effect=[self.source["head"], self.source["tree"]] * 2),
              patch.object(admission, "exact_run", return_value=(Path("/fixture"), row, row["allocations"])),
              patch.object(admission, "process_identity", return_value=self.engine),
              patch.object(admission, "authorize_execution_start") as authorize,
              patch.object(admission, "require_exact_adapter_peer") as common_peer,
              patch.object(local_verification, "select_executable",
                           return_value=local_verification.EngineSelection("/pinned", admission.eight_pin()))):
            exact = local_verification.adapter("describe", request)
            ordinary = local_verification.adapter("describe", {k:v for k,v in request.items() if k!="execution_profile"})
        self.assertEqual(exact["execution_profile"], admission.eight_profile())
        for key in ("source", "generation", "seed", "deep"):
            self.assertEqual(exact[key], request[key])
        self.assertNotIn("execution_profile", ordinary)
        for key in ("cache_inputs", "cache_paths", "role", "database", "marker"):
            self.assertEqual(exact[key], ordinary[key])
        self.assertEqual(authorize.call_count, 2)
        common_peer.assert_called_once_with(request)

    def test_exact_database_environment_needs_assigned_port_not_just_free_port(self):
        allocation = "e" * 32
        selected = admission.EIGHT_PORTS[2]
        env = {"DEVCORE_VERIFY_DB_HOST": "127.0.0.1", "DEVCORE_VERIFY_DB_PORT": str(selected),
               "DEVCORE_VERIFY_DB_ROLE": "new_you_test", "DEVCORE_VERIFY_DB_NAME": "new_you_test",
               "DEVCORE_VERIFY_DB_PASSWORD": "synthetic", "DEVCORE_VERIFY_DB_ID": allocation}
        with patch.dict(os.environ, env, clear=True):
            local_verification.database_environment(allocation, port=selected)
            self.assertEqual(os.environ["TEST_DATABASE_PORT"], str(selected))
            for wrong in (55438, admission.EIGHT_PORTS[1], 55434):
                with patch.dict(os.environ, DEVCORE_VERIFY_DB_PORT=str(wrong)), self.assertRaises(ValueError):
                    local_verification.database_environment(allocation, port=selected)
            with self.assertRaises(ValueError):
                local_verification.database_environment(allocation)
            with patch.dict(os.environ, DEVCORE_VERIFY_DB_PORT="55438"), self.assertRaises(ValueError):
                local_verification.database_environment(allocation, port=55438)

    def test_concurrent_observer_binds_generation_and_fails_closed_on_exit_or_swap(self):
        for case in ("pass", "early-exit", "swap", "missing-generation"):
            with self.subTest(case=case), TemporaryDirectory() as temp:
                path = Path(temp)/("exact-eight-launch-"+"a"*32+".json")
                process = Mock(pid=42)
                process.poll.return_value = 1 if case == "early-exit" else None
                samples = [self.sample(i) for i in range(122, 243, 5)] + [self.sample(243)]
                preflight = self.preflight(path)
                if case == "swap":
                    samples[3]["swap_out_bytes"] = 4096
                generation = Mock(return_value=self.generation)
                if case == "missing-generation":
                    generation.side_effect = admission.AdmissionError("could not bind generation")
                with (patch.object(admission, "sample", side_effect=samples),
                      patch.object(admission.time, "sleep"),
                      patch.object(admission, "process_identity", side_effect=lambda pid: self.engine if pid == 42 else self.handoff),
                      patch.object(admission, "engine_generation", generation)):
                    if case == "pass":
                        result = admission.observe_eight_engine(process, path, self.source, 17, True,
                                                               self.sample(0), self.sample(121), preflight=preflight, lease_binding=self.lease_binding)
                        self.assertEqual(result["generation"], self.generation)
                        self.assertEqual(len(result["samples"]), 25)
                    else:
                        with self.assertRaises(ValueError):
                            admission.observe_eight_engine(process, path, self.source, 17, True,
                                                         self.sample(0), self.sample(121), preflight=preflight, lease_binding=self.lease_binding)
                recorded = admission.private_json(path)
                self.assertEqual(recorded["status"], "accepted" if case == "pass" else "deferred")

    def test_adapter_requires_fresh_overlap_and_actual_lease_engine_generation(self):
        for case in ("pass", "missing-witness", "deferred", "wrong-engine", "stale", "swap-gap",
                     "missing-engine-screen", "wrong-window", "wrong-generation", "ownership-lost", "legacy-approval",
                     "slow-fsync", "late-owner", "changed-prelaunch", "wrong-common-operation"):
            with self.subTest(case=case), TemporaryDirectory() as temp:
                root = Path(temp)
                registry = root/"registry"; registry.mkdir(mode=0o700)
                run = registry/f"run-{self.generation}"; run.mkdir(mode=0o700)
                (run/"evidence").mkdir(mode=0o700)
                record = dict(self.row(complete=False), checkout="/fixture")
                self.write(run/"state.json", record)
                witness, proof = self.make_screen(root, run, record, start=False)
                approval = dict(exact_workers=8, four_or_two=False, engine_pin=admission.eight_pin(),
                                handoff=self.handoff, eight_witness=str(witness), fd=7, lease_binding=self.lease_binding,
                                first=self.sample(0), immediate=self.sample(121), checkout="/fixture",
                                preflight=str(root / ("parallel-preflight-"+"f"*32+".json")))
                request = dict(protocol=1, execution_profile=admission.eight_profile(), generation=self.generation,
                               source=self.source, seed=17, deep=True, evidence=str(run/"evidence"))
                current = self.sample(249 if case=="stale" else 244)
                if case == "legacy-approval":
                    approval.pop("exact_workers")
                if case == "missing-witness": witness.unlink()
                elif case == "deferred": proof["status"]="deferred"; self.write(witness, proof)
                elif case == "wrong-engine": proof["engine"]=self.handoff; self.write(witness, proof)
                elif case == "wrong-generation": proof["generation"]="f"*32; self.write(witness, proof)
                elif case == "wrong-common-operation": proof["lease_binding"]=dict(self.lease_binding, operation="f"*32); self.write(witness,proof)
                elif case == "swap-gap":
                    proof["samples"][0]["swap_out_bytes"]=4096; self.write(witness, proof)
                elif case == "missing-engine-screen": (run/"exact-profile-preflight.json").unlink()
                elif case == "wrong-window":
                    engine_screen=admission.private_json(run/"exact-profile-preflight.json")
                    for row in engine_screen["samples"]: row["observed_at"]-=20
                    self.write(run/"exact-profile-preflight.json", engine_screen)
                if case == "changed-prelaunch":
                    path = Path(approval["preflight"]); value=admission.private_json(path)
                    value["samples"][1]["available_bytes"]+=1; self.write(path, value)
                clock = [0, 21] if case=="missing-witness" else [244, 250] if case=="slow-fsync" else lambda:244
                with (patch.object(admission, "registry_directory", return_value=registry),
                      patch.object(admission, "handoff_directory", return_value=root),
                      patch.object(admission.time, "monotonic", side_effect=clock)):
                    if case == "pass":
                        admission.verify_eight_witness(approval, request, self.engine,
                                                       lease_identity=[1, 2], ownership_check=lambda:None, current=current)
                        admission.completed_eight_witness(witness, run, dict(record, state="completed", cleanup="clean"))
                    else:
                        ownership = (Mock(side_effect=admission.AdmissionError("ownership lost")) if case=="ownership-lost" else
                                     Mock(side_effect=[None, None, admission.AdmissionError("ownership lost")]) if case=="late-owner" else Mock())
                        with self.assertRaises((ValueError, FileNotFoundError)):
                            admission.verify_eight_witness(approval, request, self.engine,
                                                           lease_identity=[1, 2], ownership_check=ownership, current=current)
                self.assertEqual((run/"evidence/newyou-exact-eight-start.json").exists(), case in ("pass","slow-fsync","late-owner"))

    def test_exact_physical_cleanup_refuses_remaining_identity_or_occupied_port(self):
        row = self.row()
        for case in ("pass", "container", "port", "work", "admin", "engine", "tagged", "descendant", "pending", "owner"):
            with self.subTest(case=case), TemporaryDirectory() as directory:
                run = Path(directory)
                witness = run/"witness.json"
                self.write(witness, {"handoff":self.handoff,"lease_binding":self.lease_binding})
                self.make_process_proofs(run, row, cleanup=False)
                child = [self.engine[0], 43, "12"]
                record = run/"evidence/newyou-exact-eight-processes.json"
                if case == "descendant":
                    self.write(record, dict(admission.private_json(record), observed_descendants=[child]))
                probe = Mock()
                if case == "port": probe.bind.side_effect = OSError("occupied")
                if case == "work": (run/"work").mkdir()
                if case == "admin": (run/(row["allocations"][0]["name"]+".admin")).touch()
                def alive(identity):
                    if identity == self.handoff: return case != "owner"
                    return (case=="engine" and identity==self.engine) or (case=="descendant" and identity==child)
                with (patch.object(admission, "process_identity", return_value=self.handoff),
                      patch.object(admission, "process_is_alive", side_effect=alive),
                      patch.object(admission, "tagged_processes", return_value=[child] if case=="tagged" else []),
                      patch.object(admission, "require_clean_cache_publication",
                                   side_effect=ValueError("pending") if case=="pending" else None),
                      patch.object(local_verification.subprocess, "check_output",
                                   return_value="remaining-id" if case=="container" else "") as inspect,
                      patch.object(local_verification.socket, "socket", return_value=probe)):
                    if case == "pass":
                        local_verification.exact_physical_cleanup(run, row, witness)
                        self.assertEqual(inspect.call_count, 25)
                        self.assertEqual(probe.bind.call_count, 8)
                        local_verification.validate_cleanup_proof(run, row, witness)
                    else:
                        with self.assertRaises((ValueError, OSError)):
                            local_verification.exact_physical_cleanup(run, row, witness)
                        self.assertFalse((run/"evidence/newyou-exact-eight-cleanup.json").exists())

    def test_exact_receipt_rechecks_full_eight_independent_identities_and_fails_on_stale_fragments(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            registry = root/"registry"; registry.mkdir(mode=0o700)
            run = registry/f"run-{self.generation}"; run.mkdir(mode=0o700)
            evidence = run/"evidence"; evidence.mkdir(mode=0o700)
            record = self.row()
            checkout = root/"checkout"
            record["checkout"] = str(checkout)
            self.write(run/"state.json", record)
            witness, _ = self.make_screen(root, run, record)
            common = dict(protocol=1, source=self.source, generation=self.generation,
                          seed=17, deep=True, execution_profile=admission.eight_profile())
            request = dict(common, evidence=str(evidence))
            ids = [row["identity"] for row in record["allocations"]]
            files = [f"test/new_you/eight_{i}_test.exs" for i in range(8)]
            units = {file:"f"*40 for file in files}
            suites = {mode:dict(kind="suite", mode=mode, seed=17, max_cases=1) for mode in ("discover","execute")}
            declared = [dict(kind="declared", identity=[file, f"Exact{i}", f"test {i}", ""])
                        for i,file in enumerate(files)]
            shards = [[file] for file in files]
            def phase(name, req, result):
                dest = evidence/name
                dest.mkdir(mode=0o700)
                self.write(dest/"request.json", req)
                self.write(dest/"output.json", result)
            phase("describe", request, common)
            phase("discover", dict(request, allocation=ids[0]),
                  dict(common, allocation=ids[0], units=units, events=[*declared, suites["discover"]]))
            phase("gates", dict(request, allocation=ids[0]),
                  dict(common, allocation=ids[0], status="passed", base=self.base))
            for num,file in enumerate(files,1):
                allocation=ids[num-1]
                events=[declared[num-1], dict(kind="finished", identity=declared[num-1]["identity"], status="passed", us=1),
                        dict(kind="module", file=file, status="passed", us=2), suites["execute"]]
                fields=dict(shard=num, allocation=allocation, units=[file])
                phase(f"shard-{num}", dict(request, **fields), dict(common, **fields, status="executed", events=events))
            verdict=dict(common, base=self.base, status="complete", allocations=ids,
                         tests=8, durations_us={file:2 for file in files})
            phase("verify", dict(request, units=units, shards=shards, allocations=ids), verdict)
            plan=dict(source=self.source, shards=shards, allocations=[
                dict(row, creation="verified") for row in record["allocations"]])
            self.write(evidence/"plan.json", plan)
            def validate(current=verdict, *, verify_cleanup=True):
                return local_verification.validate_receipt(record, current, self.source, self.base, 17, True,
                     pin=admission.eight_pin(), exact_workers=8, run=run, witness=witness, verify_cleanup=verify_cleanup)
            with (patch.object(local_verification.ci, "fingerprint", return_value=units),
                  patch.object(local_verification, "exact_physical_cleanup") as cleanup):
                result=validate()
                self.assertEqual((result["workers"], result["tests"], result["devcore_release"]),
                                 (8, 8, admission.EIGHT_RELEASE))
                cleanup.assert_called_once()
                with self.assertRaisesRegex(ValueError,"exact-eight"):
                    local_verification.validate_receipt(record,verdict,self.source,self.base,17,True,
                        pin=admission.previous_eight_pin(),exact_workers=8,run=run,witness=witness)
                cleanup.assert_called_once()
                # Even a completed final verifying sample whose counter
                # stays within the baseline/hard bounds is impossible if a
                # preceding actual observation already had a higher count.
                runtime=evidence/"resources.json"
                original=runtime.read_bytes(); counters=json.loads(original)
                baseline=counters["baseline"]["swap_out"]
                running,verifying=counters["samples"]
                self.write(runtime,dict(counters,samples=[dict(running,swap_out=baseline+4096),
                                                         dict(verifying,swap_out=baseline+4096)]))
                local_verification.validate_exact_runtime_evidence(run,record)
                self.write(runtime,dict(counters,samples=[dict(running,swap_out=baseline+4096),
                                                         dict(verifying,swap_out=baseline)]))
                with self.assertRaisesRegex(ValueError,"swap-out counter decreased"):
                    local_verification.validate_exact_runtime_evidence(run,record)
                # Both PSI values must be real finite readings, including the
                # baseline. A temporary high but well-formed sample is valid
                # retained evidence (no consumer replay of pressure streaks).
                high_memory=["some avg10=0.0 avg60=0.0 total=0","full avg10=2.0 avg60=0.0 total=0"]
                high_io=["some avg10=0.0 avg60=0.0 total=0","full avg10=6.0 avg60=0.0 total=0"]
                transient=dict(running,io={"memory":high_memory,"io":high_io})
                self.write(runtime,dict(counters,samples=[transient,verifying]))
                local_verification.validate_exact_runtime_evidence(run,record)
                for bad_value in ("nan","-1","9"*400):
                    malformed_io=["some avg10=0.0 avg60=0.0 total=0",f"full avg10={bad_value} avg60=0.0 total=0"]
                    bad_sample=dict(running,io={"memory":high_memory,"io":malformed_io})
                    bad_baseline=dict(counters["baseline"],io={"memory":high_memory,"io":malformed_io})
                    for changed in (dict(counters,samples=[bad_sample,verifying]),dict(counters,baseline=bad_baseline)):
                        self.write(runtime,changed)
                        with self.assertRaisesRegex(ValueError,"pressure telemetry differs"):
                            local_verification.validate_exact_runtime_evidence(run,record)
                runtime.write_bytes(original)
                for name in ("resources.json","postgres.json"):
                    path=evidence/name; original=path.read_bytes();path.unlink()
                    with self.assertRaises((ValueError,FileNotFoundError)):validate()
                    path.write_bytes(original);path.chmod(0o600)
                stats=evidence/"postgres.json";old=stats.read_bytes();changed=json.loads(old);changed["rows"][0]="0|1|3";self.write(stats,changed)
                self.assertNotEqual(validate(verify_cleanup=False)["proof_manifest_sha256"],result["proof_manifest_sha256"])
                stats.write_bytes(old);stats.chmod(0o600)
                with self.assertRaises(ValueError):
                    local_verification.validate_receipt(record, verdict, self.source, self.base, 17, True)
                with self.assertRaises(ValueError):
                    validate(dict(verdict, tests=7))
                for filename, transform in (
                    ("plan.json", lambda data: dict(data, allocations=data["allocations"][:-1])),
                    ("shard-8/output.json", lambda data: dict(data, allocation=ids[0])),
                    ("discover/output.json", lambda data: dict(data, events=data["events"][1:])),
                    ("verify/request.json", lambda data: dict(data, seed=18)),
                    ("exact-profile-post-describe.json", lambda data: dict(data, current=dict(data["current"], disk_free=1))),
                    ("exact-profile-before-databases.json", lambda data: dict(data, current=dict(data["current"], load=23))),
                    ("newyou-exact-eight-cleanup.json", lambda data: dict(data, pending_cache_absent=False)),
                    ("resources.json", lambda data: dict(data, samples=[])),
                    ("resources.json", lambda data: dict(data, samples=[dict(data["samples"][0],cpus=8)])),
                    ("resources.json", lambda data: dict(data, samples=[dict(data["samples"][0],phase="admitted")])),
                    ("resources.json", lambda data: dict(data, samples=[dict(data["samples"][-1],available=0)])),
                    ("resources.json", lambda data: dict(data, samples=[dict(data["samples"][-1],disk_free=0)])),
                    ("resources.json", lambda data: dict(data, samples=[dict(data["samples"][-1],swap_out=data["baseline"]["swap_out"]+64*1024**2)])),
                    ("postgres.json", lambda data: dict(data, rows=data["rows"][:-1])),
                    ("postgres.json", lambda data: dict(data, rows=["not a counter"]*8))):
                    target=evidence/filename
                    original=target.read_bytes()
                    self.write(target, transform(json.loads(original)))
                    with self.subTest(filename=filename), self.assertRaises(ValueError):
                        validate()
                    target.write_bytes(original)
                self.assertEqual(cleanup.call_count, 2)
            with patch.object(admission, "registry_directory", return_value=registry):
                marker=f"Verification completed with 8 worker(s). Evidence: {run}"
                self.assertEqual(local_verification.evidence_directory(marker, checkout, exact_workers=8)[0], run)
                for log, exact in ((marker, None), (marker+"\n"+marker, 8),
                                   (marker.replace("8 worker","4 worker"), 8)):
                    with self.assertRaises(ValueError):
                        local_verification.evidence_directory(log, checkout, exact_workers=exact)
