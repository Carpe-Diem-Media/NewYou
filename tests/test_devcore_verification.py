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

    def cooling_samples(self):
        # Synthetic relative counters matching #513's first observed shape;
        # no host process data or private trace is embedded.
        rows = self.samples()
        for row in rows:
            t = row["at"]
            row["available_bytes"] = 23 * 1024**3
            row["pressure"]["io"] = (2.27 if t <= 60 else 1.50,
                                      min(t, 60) * 19170 + max(t-60, 0) * 12550)
            row["swap_out_bytes"] = 258048 if t >= 90 else 0
        return rows

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_guarded_four_allows_only_low_pressure_cooling_io_window(self, _host):
        rows = self.cooling_samples()
        with self.assertRaisesRegex(admission.AdmissionError, "io PSI changed"):
            admission.check_window(rows)
        admission.check_window(rows, coexistence=True)
        self.assertTrue(admission.cooling_window(rows))
        for mutation in (
            lambda r: r[10].update(available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1),
            lambda r: r[10]["pressure"].update(io=(3.01, r[10]["pressure"]["io"][1])),
            lambda r: r[10]["pressure"].update(memory=(0.11, r[10]["pressure"]["memory"][1])),
            lambda r: r[-1]["pressure"].update(io=(1.5, r[11]["pressure"]["io"][1])),
            lambda r: r[10].update(at=r[9]["at"]),
        ):
            rows = self.cooling_samples()
            mutation(rows)
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(rows, coexistence=True)
        rows = self.cooling_samples()
        for row in rows:
            t = row["at"]
            row["pressure"]["io"] = (0.75 if t <= 60 else 2.27,
                                      min(t, 60) * 12550 + max(t-60, 0) * 19170)
        with self.assertRaisesRegex(admission.AdmissionError, "io PSI changed"):
            admission.check_window(rows, coexistence=True)
        with patch.object(admission, "gethostname", return_value="acer-server"):
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(self.cooling_samples(), coexistence=True)

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_cooling_rechecks_remain_bound_to_high_headroom_zero_gap_and_actual_direction(self, _host):
        rows = self.cooling_samples()
        last = rows[-1]
        current = dict(last, at=121, pressure=dict(last["pressure"], io=(0.6, last["pressure"]["io"][1]+1000)))
        with patch.object(admission, "sample", return_value=current):
            with self.assertRaisesRegex(admission.AdmissionError, "io PSI changed"):
                admission.recheck(rows)
            self.assertEqual(admission.recheck(rows, coexistence=True), current)
        admission.check_execution_start(rows[0], last, current, coexistence=True)
        for changed in (
            dict(current, swap_out_bytes=current["swap_out_bytes"]+4096),
            dict(current, available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1),
            dict(current, pressure=dict(current["pressure"], io=(2.2, last["pressure"]["io"][1]+1))),
            dict(current, pressure=dict(current["pressure"], memory=(0.11, last["pressure"]["memory"][1]))),
            dict(current, pressure=dict(current["pressure"], io=(0.6, last["pressure"]["io"][1]-1))),
            dict(current, at=126),
        ):
            with self.assertRaises(admission.AdmissionError):
                admission.check_execution_start(rows[0], last, changed, coexistence=True)

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_guarded_four_rejects_steady_high_absolute_psi_and_low_effective_cgroup_headroom(self, _host):
        for key, high in (("memory", 0.11), ("io", 3.01)):
            rows = self.samples()
            for row in rows:
                row["available_bytes"] = 23 * 1024**3
                row["pressure"][key] = (high, row["pressure"][key][1])
            admission.check_window(rows)  # Legacy ordinary stability is unchanged.
            with self.assertRaisesRegex(admission.AdmissionError, "absolute"):
                admission.check_window(rows, coexistence=True)
        rows = self.cooling_samples()
        for row in rows:
            row["host_available_bytes"] = 23 * 1024**3
            row["cgroup_available_bytes"] = 14 * 1024**3
            row["available_bytes"] = row["cgroup_available_bytes"]
        with self.assertRaisesRegex(admission.AdmissionError, "io PSI changed"):
            admission.check_window(rows, coexistence=True)
        rows = self.cooling_samples()
        last = dict(rows[-1], pressure=dict(rows[-1]["pressure"], io=(2.99, rows[-1]["pressure"]["io"][1])))
        current = dict(last, at=last["at"]+1, pressure=dict(last["pressure"], io=(3.01,last["pressure"]["io"][1]+1)))
        admission.check_change(rows[0], last, current)  # Small drift, legacy accepts.
        with self.assertRaisesRegex(admission.AdmissionError, "absolute"):
            admission.check_execution_start(rows[0], last, current, guarded_four=True)

    def memory_spread_window(self, spread=2*1024**3, floor=15*1024**3):
        rows = self.samples()
        for row in rows:
            row["available_bytes"] = floor
            row["host_available_bytes"] = 23*1024**3
            row["cgroup_available_bytes"] = floor
        rows[12].update(available_bytes=floor+spread, cgroup_available_bytes=floor+spread)
        return rows

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_guarded_memory_spread_only_complete_high_effective_zero_swap_window(self, _host):
        for spread in (admission.MAX_MEMORY_SPREAD+1, int(1.984*1024**3), 2*1024**3):
            rows = self.memory_spread_window(spread)
            with self.assertRaisesRegex(admission.AdmissionError, "available memory changed"):
                admission.check_window(rows)
            self.assertTrue(admission.expanded_memory_window(rows))
            admission.check_window(rows, coexistence=True)
        rows = self.memory_spread_window(admission.MAX_MEMORY_SPREAD)
        self.assertFalse(admission.expanded_memory_window(rows))
        admission.check_window(rows)
        for rows in (self.memory_spread_window(2*1024**3+1),
                     self.memory_spread_window(floor=15*1024**3-1)):
            self.assertFalse(admission.expanded_memory_window(rows))
            with self.assertRaisesRegex(admission.AdmissionError, "available memory changed"):
                admission.check_window(rows, coexistence=True)
        for change in (
            lambda r: r[-1].update(swap_out_bytes=4096),
            lambda r: r[12]["pressure"].update(memory=(0.11, r[12]["pressure"]["memory"][1])),
            lambda r: r[12]["pressure"].update(io=(3.01, r[12]["pressure"]["io"][1])),
            lambda r: r[12].update(at=r[11]["at"]),
        ):
            rows = self.memory_spread_window()
            change(rows)
            self.assertFalse(admission.expanded_memory_window(rows))
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(rows, coexistence=True)
        rows = self.memory_spread_window()
        rows[12]["pss"]["BEAM"] = admission.MAX_WORKLOAD_SPREAD+1
        with self.assertRaisesRegex(admission.AdmissionError, "BEAM memory changed"):
            admission.check_window(rows, coexistence=True)
        rejected = self.transient_window()
        rejected[12]["available_bytes"] += 2*1024**3
        self.assertFalse(admission.settle_eligible(rejected))
        with patch.object(admission, "gethostname", return_value="acer-server"):
            self.assertFalse(admission.expanded_memory_window(self.memory_spread_window()))

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_expanded_memory_window_requires_headroom_at_both_points_and_old_edge_limit(self, _host):
        rows = self.memory_spread_window()
        last = rows[-1]
        now = dict(last, at=121)
        with patch.object(admission, "sample", return_value=now):
            self.assertEqual(admission.recheck(rows, coexistence=True), now)
        admission.check_execution_start(rows[0], last, now, guarded_four=True, high_headroom_extension=True)
        lost = dict(now, available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1)
        # The ordinary 1 GiB edge still accepts this small drop; expanded
        # admission must retain its actual high-headroom witness.
        admission.check_execution_start(rows[0], last, lost, guarded_four=True)
        with patch.object(admission, "sample", return_value=lost):
            with self.assertRaisesRegex(admission.AdmissionError, "lost high-headroom"):
                admission.recheck(rows, coexistence=True)
        with self.assertRaisesRegex(admission.AdmissionError, "lost high-headroom"):
            admission.check_execution_start(rows[0], last, lost, guarded_four=True, high_headroom_extension=True)
        for rejected in (dict(now, available_bytes=last["available_bytes"]+1024**3+1),
                         dict(now, swap_out_bytes=4096),
                         dict(now, pressure=dict(now["pressure"], io=(3.01, now["pressure"]["io"][1])))):
            with self.assertRaises(admission.AdmissionError):
                admission.check_execution_start(rows[0], last, rejected, guarded_four=True, high_headroom_extension=True)

    def bounded_cooling_trace(self, spread=int(1.826*1024**3), floor=20*1024**3,
                              early_rate=9500, late_rate=2000, swap=5*admission.MIB):
        # Synthetic relative shape of the real no-launch trace, not copied
        # hardware/process/time data. All swap increments end before midpoint.
        rows = self.memory_spread_window(spread, floor)
        for i, row in enumerate(rows):
            t = row["at"]
            row["pressure"]["io"] = (3.87 if i == 7 else (3.04 if i == 8 else 0.2),
                                     min(t,60)*early_rate + max(t-60,0)*late_rate)
            row["swap_out_bytes"] = (4096 if i >= 4 else 0) + (4096 if i >= 6 else 0)
            if i >= 10:
                row["swap_out_bytes"] = swap
        return rows

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_complete_bounded_cooling_preserves_original_swap_and_memory_limits(self, _host):
        rows = self.bounded_cooling_trace()
        self.assertTrue(admission.bounded_transient_window(rows))
        self.assertTrue(admission.expanded_memory_window(rows))
        self.assertTrue(admission.high_headroom_extension_used(rows))
        admission.check_window(rows, coexistence=True)
        with self.assertRaises(admission.AdmissionError):
            admission.check_window(rows)
        with self.assertRaises(admission.AdmissionError):
            admission.check_window(rows, coexistence=True, transient=False)
        # Exact inclusive boundaries; higher values fail even on cooling.
        exact = self.bounded_cooling_trace(spread=2*1024**3, floor=15*1024**3,
                                           early_rate=30000, swap=admission.MAX_SWAP_OUT)
        for index, level in ((0, 3.0), (7, 5.0), (12, 3.0)):
            exact[index]["pressure"]["io"] = (level, exact[index]["pressure"]["io"][1])
        admission.check_window(exact, coexistence=True)
        # Counts and total duration alone do not prove a substantial cooling
        # period when the scheduled sampler catches up after delayed samples.
        uneven = self.bounded_cooling_trace()
        for i, row in enumerate(uneven):
            row["at"] = min(i,12)*7 + max(i-12,0)*3
        self.assertTrue(admission.complete_observation(uneven, admission.WINDOW_SECONDS))
        self.assertFalse(admission.bounded_transient_window(uneven))
        with self.assertRaises(admission.AdmissionError):
            admission.check_window(uneven, coexistence=True)
        for mutation in (
            lambda r: r[0]["pressure"].update(io=(3.01,r[0]["pressure"]["io"][1])),
            lambda r: r[7]["pressure"].update(io=(5.01,r[7]["pressure"]["io"][1])),
            lambda r: r[12]["pressure"].update(io=(3.01,r[12]["pressure"]["io"][1])),
            lambda r: r[7]["pressure"].update(memory=(0.11,r[7]["pressure"]["memory"][1])),
            lambda r: r[7].update(available_bytes=15*1024**3-1,cgroup_available_bytes=15*1024**3-1),
            lambda r: r[14].update(at=r[13]["at"]),
            lambda r: r[7]["pressure"].update(io=(float("nan"),r[7]["pressure"]["io"][1])),
            lambda r: r[7].update(at=r[6]["at"]+11),
            lambda r: r[7]["pressure"].update(io=(2,0)),
            lambda r: r.pop(4),
        ):
            rows = self.bounded_cooling_trace()
            mutation(rows)
            self.assertFalse(admission.bounded_transient_window(rows))
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(rows, coexistence=True)
        for rows in (self.bounded_cooling_trace(spread=2*1024**3+1),
                     self.bounded_cooling_trace(swap=admission.MAX_SWAP_OUT+4096),
                     self.bounded_cooling_trace(early_rate=30001),
                     self.bounded_cooling_trace(early_rate=2000, late_rate=2000),
                     self.bounded_cooling_trace(early_rate=1000, late_rate=2000)):
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(rows, coexistence=True)
        rows = self.bounded_cooling_trace()
        for row in rows[13:]:
            row["swap_out_bytes"] += 4096
        self.assertFalse(admission.bounded_transient_window(rows))
        with self.assertRaises(admission.AdmissionError):
            admission.check_window(rows, coexistence=True)
        rows = self.bounded_cooling_trace()
        for i, row in enumerate(rows[1:4],1):
            row["swap_out_bytes"] = i*4096
        rows[4]["swap_out_bytes"] = 4*4096
        rows[5]["swap_out_bytes"] = 4*4096
        for row in rows[6:10]:
            row["swap_out_bytes"] = 5*4096
        self.assertFalse(admission.bounded_transient_window(rows))
        with self.assertRaisesRegex(admission.AdmissionError, "sustained"):
            admission.check_window(rows, coexistence=True)
        rows = self.bounded_cooling_trace()
        rows[7]["pss"]["BEAM"] = admission.MAX_WORKLOAD_SPREAD+1
        with self.assertRaisesRegex(admission.AdmissionError, "BEAM memory changed"):
            admission.check_window(rows, coexistence=True)
        rows = self.bounded_cooling_trace()
        for row in rows:
            row["pressure"]["io"] = (4, row["pressure"]["io"][1])
        self.assertFalse(admission.bounded_transient_window(rows))
        with self.assertRaises(admission.AdmissionError):
            admission.check_window(rows, coexistence=True)

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_early_peak_alone_requires_high_headroom_witness_at_immediate_and_adapter(self, _host):
        rows = self.bounded_cooling_trace(spread=admission.MAX_MEMORY_SPREAD, floor=15*1024**3)
        admission.check_window(rows, coexistence=True)
        self.assertFalse(admission.expanded_memory_window(rows))
        self.assertTrue(admission.high_headroom_extension_used(rows))
        good = dict(rows[-1], at=121)
        with patch.object(admission, "sample", return_value=good):
            self.assertEqual(admission.recheck(rows, coexistence=True), good)
        lost = dict(good, available_bytes=15*1024**3-1)
        with patch.object(admission, "sample", return_value=lost):
            with self.assertRaisesRegex(admission.AdmissionError, "lost high-headroom"):
                admission.recheck(rows, coexistence=True)
        with self.assertRaisesRegex(admission.AdmissionError, "lost high-headroom"):
            admission.check_execution_start(rows[0], rows[-1], lost, guarded_four=True, high_headroom_extension=True)
        with patch.object(admission, "gethostname", return_value="dell-server"):
            self.assertFalse(admission.bounded_transient_window(rows))
            with self.assertRaises(admission.AdmissionError):
                admission.check_window(rows, coexistence=True)
        # Original all-low zero-swap steady route keeps its exact old behavior.
        rows = self.memory_spread_window()
        self.assertFalse(admission.bounded_transient_window(rows))
        self.assertTrue(admission.expanded_memory_window(rows))
        admission.check_window(rows, coexistence=True, transient=False)

    def transient_window(self):
        # Real-pressure #513 second attempt shape: large actual swap-out.
        rows = self.samples()
        for i, row in enumerate(rows):
            t = row["at"]
            row["available_bytes"] = 23 * 1024**3
            row["pressure"]["memory"] = (1.01 if i == 16 else 0.02,
                                          min(t,60)*10 + max(t-60,0)*3490)
            row["pressure"]["io"] = (13.96 if i == 11 else 0.57,
                                      min(t,60)*43840 + max(t-60,0)*6830)
            row["swap_out_bytes"] = sum(value*admission.MIB for index,value in
                                        ((16,529),(17,57),(20,1),(21,3)) if i>=index)
        return rows

    def quiet_after(self, last, seconds):
        rows = []
        for i in range(0, seconds+1, admission.SAMPLE_SECONDS):
            row = dict(last, at=last["at"]+1+i,
                       pressure={k:(0.01, v[1]+(i+1)*100) for k,v in last["pressure"].items()})
            rows.append(row)
        return rows

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_large_transient_swap_is_never_accepted_but_can_only_wait_for_fresh_quiet_window(self, _host):
        prior = self.transient_window()
        with self.assertRaises(admission.SwapBudgetExceeded):
            admission.check_window(prior, coexistence=True)
        self.assertTrue(admission.settle_eligible(prior))
        quiet = self.quiet_after(prior[-1], admission.SETTLE_SECONDS)
        seen = []
        with patch.object(admission, "collect_observation", side_effect=lambda r, _: r.extend(quiet)):
            admission.observe_settle(prior[-1], seen)
        self.assertEqual(seen, quiet)
        fresh = self.quiet_after(quiet[-1], admission.WINDOW_SECONDS)
        admission.check_recovered_window(quiet, fresh)
        quiet[3]["available_bytes"] += 2*1024**3
        with patch.object(admission, "collect_observation", side_effect=lambda r, _: r.extend(quiet)):
            with self.assertRaisesRegex(admission.AdmissionError, "available memory changed"):
                admission.observe_settle(prior[-1], [])
        quiet[3]["available_bytes"] -= 2*1024**3
        # The independent new window still has exactly the ordinary swap cap.
        fresh[-1]["swap_out_bytes"] += admission.MAX_SWAP_OUT + 1
        with self.assertRaises(admission.SwapBudgetExceeded):
            admission.check_recovered_window(quiet, fresh)

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_settling_eligibility_rejects_sustained_hard_or_ambiguous_history(self, _host):
        for mutation in (
            lambda r: r[8].update(available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1),
            lambda r: r[18].update(swap_out_bytes=r[17]["swap_out_bytes"]+1),  # third consecutive
            lambda r: r[-1].update(swap_out_bytes=admission.SETTLE_BURST_CEILING),
            lambda r: r[-1]["pressure"].update(memory=(0.5,r[-1]["pressure"]["memory"][1])),
            lambda r: r[-1]["pressure"].update(io=(4,r[-1]["pressure"]["io"][1])),
            lambda r: r[19].update(swap_out_bytes=0),
            lambda r: r[10].update(at=r[9]["at"]),
            lambda r: r[-1]["pressure"].update(io=(0.01,0)),
            lambda r: r[12]["pss"].update(BEAM=admission.MAX_WORKLOAD_SPREAD+1),
            lambda r: r.pop(5),
        ):
            rows = self.transient_window()
            # PSS is mutable per row as in real samples.
            mutation(rows)
            self.assertFalse(admission.settle_eligible(rows))
        with patch.object(admission, "gethostname", return_value="dell-server"):
            self.assertFalse(admission.settle_eligible(self.transient_window()))

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_settle_never_accepts_new_swap_pressure_or_missed_gap(self, _host):
        last = self.transient_window()[-1]
        for mutation in (
            lambda r: r[3].update(swap_out_bytes=r[3]["swap_out_bytes"]+4096),
            lambda r: r[3]["pressure"].update(io=(3.1,r[3]["pressure"]["io"][1])),
            lambda r: r[3].update(available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1),
            lambda r: r.pop(),
            lambda r: r[0].update(at=last["at"]+10),
        ):
            quiet = self.quiet_after(last, admission.SETTLE_SECONDS)
            mutation(quiet)
            with patch.object(admission, "collect_observation", side_effect=lambda r, _: r.extend(quiet)):
                with self.assertRaises(admission.AdmissionError):
                    admission.observe_settle(last, [])
        quiet = self.quiet_after(last, admission.SETTLE_SECONDS)
        fresh = self.quiet_after(quiet[-1], admission.WINDOW_SECONDS)
        for row in fresh:
            row["swap_out_bytes"] += 4096
        with self.assertRaisesRegex(admission.AdmissionError, "swapped out after preflight"):
            admission.check_recovered_window(quiet, fresh)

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
              patch.object(admission, "gethostname", return_value="jc-kubuntu"),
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

    @patch.object(admission, "gethostname", return_value="jc-kubuntu")
    def test_adapter_cooling_authority_requires_same_explicit_four_profile_and_low_actual_pressure(self, _host):
        first = self.cooling_samples()[0]
        immediate = self.cooling_samples()[-1]
        current = dict(immediate, at=121,
                       pressure=dict(immediate["pressure"], io=(0.5, immediate["pressure"]["io"][1]+100)))
        with (TemporaryDirectory() as directory,
              patch.object(admission, "state_directory", return_value=Path(directory)),
              admission.exclusive() as fd):
            request = dict(generation="trial", source={"head": "h", "tree": "t"}, seed=17,
                           deep=False, evidence=str(Path(directory)/"evidence"))
            identity = admission.process_identity(os.getpid())
            record = dict(generation="trial", source=request["source"], state="preparing", allocations=[{}]*4)
            (Path(directory)/"state.json").write_text(json.dumps(record))
            with self.assertRaisesRegex(admission.AdmissionError, "invalid cooling"):
                admission.bind_launch(fd, request["source"], 17, False, first, immediate,
                                      cooling_io=True)
            admission.bind_launch(fd, request["source"], 17, False, first, immediate,
                                  four_or_two=True, cooling_io=True)
            with patch.object(admission.os, "getppid", return_value=os.getpid()), \
                 patch.object(admission, "process_stat", return_value=["S", os.getpid(), *range(18)]), \
                 patch.object(admission, "process_identity", return_value=identity), \
                 patch.object(admission, "sample", return_value=current) as position:
                admission.authorize_execution_start(request)
                position.return_value = dict(current, pressure=dict(current["pressure"],
                    io=(2.3, current["pressure"]["io"][1])))
                with self.assertRaisesRegex(admission.AdmissionError, "io PSI changed"):
                    admission.authorize_execution_start(request)
                position.return_value = dict(current, swap_out_bytes=current["swap_out_bytes"]+4096)
                with self.assertRaisesRegex(admission.AdmissionError, "swapped out"):
                    admission.authorize_execution_start(request)
                expanded = self.memory_spread_window()
                start, immediate = expanded[0], expanded[-1]
                with self.assertRaisesRegex(admission.AdmissionError, "invalid high-headroom extension"):
                    admission.bind_launch(fd, request["source"], 17, False, start, immediate,
                                          high_headroom_extension=True)
                for invalid in (1, "true"):
                    with self.assertRaisesRegex(admission.AdmissionError, "invalid high-headroom extension"):
                        admission.bind_launch(fd, request["source"], 17, False, start, immediate,
                                              four_or_two=True, high_headroom_extension=invalid)
                with patch.object(admission, "gethostname", return_value="acer-server"):
                    with self.assertRaisesRegex(admission.AdmissionError, "invalid high-headroom extension"):
                        admission.bind_launch(fd, request["source"], 17, False, start, immediate,
                                              four_or_two=True, high_headroom_extension=True)
                admission.bind_launch(fd, request["source"], 17, False, start, immediate,
                                      four_or_two=True, high_headroom_extension=True)
                position.return_value = dict(immediate, at=121)
                admission.authorize_execution_start(request)
                position.return_value = dict(immediate, at=121,
                    available_bytes=admission.COEXISTENCE_MIN_AVAILABLE-1)
                with self.assertRaisesRegex(admission.AdmissionError, "lost high-headroom"):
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
