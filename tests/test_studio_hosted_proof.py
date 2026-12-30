"""Source/contract controls for the separate hosted Studio proof. No Docker runs."""
from copy import deepcopy
import json
import re
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import exunit_ci as ci
from tools.ci import studio_hosted_test as fixture


def events(mode):
    identities = sorted(ci.studio_identities())
    rows = [{"kind": "declared", "identity": list(row)} for row in identities]
    if mode == "execute":
        rows.extend({"kind": "finished", "identity": list(row), "status": "passed", "us": 12}
                    for row in identities)
        rows.append({"kind": "module", "file": ci.STUDIO_FILE, "status": "passed", "us": 200})
    rows.append({"kind": "suite", "mode": mode, "seed": ci.STUDIO_SEED, "max_cases": 1})
    return rows


class StudioHostedProofTests(unittest.TestCase):
    def test_source_inventory_matches_exact_named_accepted_proof(self):
        source = Path(ci.STUDIO_FILE).read_text()
        names = re.findall(r'^    test "([^"]+)" do$', source, re.MULTILINE)
        self.assertEqual(tuple(names), ci.STUDIO_NAMES)
        self.assertEqual(len(ci.studio_identities()), 17)

    def test_source_bytes_and_exact_checkout_are_both_required(self):
        binding = {"tree": "a"*40, "head": "b"*40, "run": 10, "attempt": 2}
        with (patch.object(ci, "candidate", return_value=binding),
              patch.object(ci, "fingerprint", return_value={ci.STUDIO_FILE: "c"*40}),
              patch.object(ci, "git", return_value="c"*40)):
            self.assertEqual(ci.exact_studio_source(binding), "c"*40)
            with patch.object(ci, "git", return_value="d"*40), self.assertRaisesRegex(ValueError, "tracked blob"):
                ci.exact_studio_source(binding)
            with patch.object(ci, "candidate", return_value={**binding,"attempt": 3}), self.assertRaisesRegex(ValueError, "checkout changed"):
                ci.exact_studio_source(binding)

    def test_discovery_and_execution_cannot_omit_rename_duplicate_skip_or_fail(self):
        a, b = events("discover"), events("execute")
        self.assertEqual(len(ci.studio_inventory(a, b)), 64)
        for case in ("missing", "duplicate", "rename", "skip", "fail", "wrong-seed", "empty"):
            x, y = deepcopy(a), deepcopy(b)
            if case == "missing":
                y.pop(17)
            elif case == "duplicate":
                x.insert(0, deepcopy(x[0]))
            elif case == "rename":
                x[0]["identity"][2] = "test replacement"
            elif case == "skip":
                y[17]["status"] = "skipped"
            elif case == "fail":
                y[17]["status"] = "failed"
            elif case == "wrong-seed":
                y[-1]["seed"] += 1
            else:
                x = x[-1:]
            with self.subTest(case=case), self.assertRaises(ValueError):
                ci.studio_inventory(x, y)

    def test_actual_fixture_contract_and_cleanup_replay(self):
        a, b = events("discover"), events("execute")
        evidence = {"seed": ci.STUDIO_SEED, "port": ci.STUDIO_PORT, "postgres_version": 180006,
                    "file": ci.STUDIO_FILE, "blob": "3"*40, "allocation": "1"*64,
                    "container": "2"*64, "controls": ci.STUDIO_CONTROLS,
                    "inventory_sha256": ci.studio_inventory(a, b)}
        cleanup = {"allocation": evidence["allocation"], "container": evidence["container"],
                   "port": ci.STUDIO_PORT, "database_identity_verified": True, "owned_id_absent": True, "allocation_label_absent": True,
                   "owned_name_absent": True, "loopback_port_free": True}
        with TemporaryDirectory() as temp:
            path = Path(temp)
            (path/"discover.jsonl").write_text("\n".join(map(json.dumps, a)))
            (path/"execute.jsonl").write_text("\n".join(map(json.dumps, b)))
            (path/"cleanup.json").write_text(json.dumps(cleanup))
            with patch.object(ci, "fingerprint", return_value={ci.STUDIO_FILE: evidence["blob"]}):
                self.assertEqual(ci.verify_studio(path, evidence, set())["tests"], 17)
                for field, changed in (("port", 55433), ("postgres_version", 180005),
                    ("blob", "4"*40), ("inventory_sha256", "0"*64), ("controls", {}), ("seed", True)):
                    with self.subTest(field=field), self.assertRaises(ValueError):
                        ci.verify_studio(path, {**evidence, field: changed}, set())
                with self.assertRaisesRegex(ValueError, "reuses"):
                    ci.verify_studio(path, evidence, {evidence["allocation"]})
                for field in ("owned_id_absent", "allocation_label_absent", "owned_name_absent", "loopback_port_free"):
                    (path/"cleanup.json").write_text(json.dumps({**cleanup, field: 1}))
                    with self.assertRaisesRegex(ValueError, "cleanup"):
                        ci.verify_studio(path, evidence, set())

    def test_job_context_rejects_retained_or_locally_spoofed_configuration(self):
        env = {"GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted", "GITHUB_EVENT_NAME": "pull_request",
               "GITHUB_JOB": "studio", "MIX_ENV": "test", "TEST_DATABASE_HOST": "127.0.0.1",
               "TEST_DATABASE_PORT": str(ci.STUDIO_PORT), "TEST_DATABASE_USERNAME": "new_you_test",
               "TEST_DATABASE_NAME": "new_you_test", "GITHUB_RUN_ID": "10", "GITHUB_RUN_ATTEMPT": "2"}
        self.assertEqual(fixture.hosted_context(env), "10:2")
        cases = {"RUNNER_ENVIRONMENT": "self-hosted", "GITHUB_EVENT_NAME": "push", "GITHUB_JOB": "shards",
                 "TEST_DATABASE_PORT": "55433", "TEST_DATABASE_HOST": "foreign-host", "TEST_DATABASE_PASSWORD": "retained",
                 "P815_JOB_DATABASE": "marker", "NEWYOU_DISPOSABLE_TEST_ID": "a"*32, "MIX_ENV": "prod"}
        for key, changed in cases.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                fixture.hosted_context({**env, key: changed})

    def test_owned_container_exact_id_name_label_and_job_required_before_cleanup(self):
        container = "a"*64
        allocation = "b"*32
        name = "newyou-hosted-studio-" + allocation
        job = "10:2"
        row = {"Id": container, "Name": "/" + name, "Config": {"Image": fixture.IMAGE,
              "Labels": {fixture.ALLOCATION_LABEL: allocation, fixture.JOB_LABEL: job}}}
        with patch.object(fixture, "docker", return_value=json.dumps([row])):
            self.assertEqual(fixture.inspect_owned(container, name, allocation, job), row)
        for change in ("id", "name", "label", "job", "image"):
            bad = deepcopy(row)
            if change == "id":
                bad["Id"] = "c"*64
            elif change == "name":
                bad["Name"] = "/foreign"
            elif change == "label":
                bad["Config"]["Labels"][fixture.ALLOCATION_LABEL] = "c"*32
            elif change == "job":
                bad["Config"]["Labels"][fixture.JOB_LABEL] = "10:3"
            else:
                bad["Config"]["Image"] = "postgres:other"
            with self.subTest(change=change), patch.object(fixture, "docker", return_value=json.dumps([bad])):
                with self.assertRaisesRegex(ValueError, "ownership changed"):
                    fixture.inspect_owned(container, name, allocation, job)
        with patch.object(fixture, "ids", side_effect=[[], [], []]) as inspect, patch.object(fixture, "port_free") as port:
            fixture.absence(container, name, allocation)
            self.assertEqual(inspect.call_count, 3)
            port.assert_called_once()
        with patch.object(fixture, "ids", return_value=[container]), patch.object(fixture, "port_free") as port:
            with self.assertRaisesRegex(ValueError, "allocation remains"):
                fixture.absence(container, name, allocation)
            port.assert_not_called()


    def test_one_allocation_failure_or_unknown_cleanup_never_publishes_success(self):
        from types import SimpleNamespace
        import subprocess
        container = "a"*64
        allocation = "b"*32
        for case in ("pass", "test-failure", "cleanup-failure", "uncertain-create", "foreign-owner"):
            with self.subTest(case=case), TemporaryDirectory() as temp:
                target = Path(temp) / "evidence"
                removed = []

                def docker(*args, **_options):
                    if args[0] == "create":
                        if case == "uncertain-create":
                            raise subprocess.TimeoutExpired("docker create", 120)
                        return container
                    if args[0] == "port":
                        return f"127.0.0.1:{ci.STUDIO_PORT}"
                    if args[0] == "rm":
                        removed.append(args[-1])
                    return ""

                def child(args, **_options):
                    if args[0] == "docker":
                        return SimpleNamespace(returncode=0)
                    if case == "test-failure":
                        raise subprocess.CalledProcessError(1, args)
                    target.mkdir()
                    (target / "job.json").write_text(json.dumps({
                        "allocation": fixture.sha(allocation), "container": fixture.sha(container),
                    }))
                    return SimpleNamespace(returncode=0)

                with (patch.object(fixture, "hosted_context", return_value="10:2"),
                      patch.object(ci, "candidate", return_value={"run": 10, "attempt": 2}),
                      patch.object(fixture, "port_free"),
                      patch.object(fixture, "ids", return_value=[]),
                      patch.object(fixture.secrets, "token_hex", side_effect=[allocation, "c"*48, "d"*48]),
                      patch.object(fixture, "docker", side_effect=docker),
                      patch.object(fixture, "inspect_owned", side_effect=ValueError("foreign")
                                   if case == "foreign-owner" else lambda *_: {"State": {"Running": True}}),
                      patch.object(fixture, "command", return_value="t"),
                      patch.object(fixture, "absence", side_effect=ValueError("cleanup remains")
                                   if case == "cleanup-failure" else None),
                      patch.object(fixture.subprocess, "run", side_effect=child),
                      patch.dict(fixture.os.environ, {"RUNNER_TEMP": temp}),
                      patch("builtins.print")):
                    if case == "pass":
                        fixture.run(target)
                        result = json.loads((target / "cleanup.json").read_text())
                        self.assertTrue(result["database_identity_verified"])
                        self.assertEqual(result["allocation"], fixture.sha(allocation))
                        self.assertEqual(removed, [container])
                    else:
                        with self.assertRaises((ValueError, subprocess.SubprocessError)):
                            fixture.run(target)
                        self.assertFalse((target / "cleanup.json").exists())
                        self.assertEqual(removed, [] if case in ("uncertain-create", "foreign-owner") else [container])

    def test_protected_port_and_metadata_are_distinct_from_ordinary_ci(self):
        workflow = Path(".github/workflows/application-ci.yml").read_text()
        self.assertIn("name: Studio committed-state proof", workflow)
        self.assertIn('TEST_DATABASE_PORT: "56569"', workflow)
        self.assertIn('TEST_DATABASE_PORT: "55433"', workflow)
        self.assertIn('name: studio-proof-attempt-${{ github.run_attempt }}', workflow)
        self.assertIn("STUDIO: ${{ needs.studio.result }}", workflow)
        self.assertIn('"$STUDIO" != success', workflow)


if __name__ == "__main__":
    unittest.main()
