"""Exercise the production verifier with the real pinned ExUnit event manager."""

from collections import Counter
from contextlib import redirect_stdout
from datetime import datetime, timezone
from io import StringIO
import json
import os
from pathlib import Path
import shlex
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import exunit_ci as ci


class ExUnitEventTests(unittest.TestCase):
    def test_missing_same_attempt_evidence_explains_full_rerun(self):
        binding = {"run": 1, "attempt": 3, "head": "head"}
        jobs = {ci.CAPACITY + "Test shard 3": {
            "conclusion": "success", "run_id": 1, "run_attempt": 3, "head_sha": "head"
        }}
        key = "application-evidence-3-attempt-3"
        with self.assertRaisesRegex(ValueError, f"missing artifact {key}.*all jobs"):
            ci.verified_job(Path("."), jobs, {"application-evidence-3-attempt-2": {}},
                            "Test shard 3", key, binding)

    def events(self, mode, profile, exit_code, names="only"):
        with TemporaryDirectory() as directory:
            output = Path(directory) / "events.jsonl"
            command = shlex.split(os.environ.get("CI_EVENT_ELIXIR", "elixir"))
            result = subprocess.run(
                [*command, "-r", "test/support/ci_exunit_formatter.ex",
                 "tools/ci/fixtures/exunit_events.exs"],
                env=dict(os.environ, NEWYOU_CI_TEST_MODE=mode, NEWYOU_CI_TEST_EVENTS=str(output),
                         NEWYOU_FIXTURE_PROFILE=profile, NEWYOU_FIXTURE_NAMES=names),
                capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(result.returncode, exit_code, result.stdout + result.stderr)
            self.assertTrue(output.exists(), result.stdout + result.stderr)
            return ci.read_events(output)

    def test_dry_run_declares_without_execution_and_real_run_covers_generated_parameters(self):
        plan = self.events("discover", "pass", 0)
        execution = self.events("execute", "pass", 0)
        expected, _, _ = ci.observe(plan, "discover", 17)
        actual, timings, _ = ci.observe(execution, "execute", 17)
        self.assertFalse(any(row["kind"] == "finished" for row in plan))
        self.assertEqual(expected, actual)
        self.assertEqual(len(actual), 6)
        self.assertEqual(len({key[3] for key in actual}), 2)
        self.assertGreater(sum(timings.values()), 0)
        completed = next(row for row in execution if row["kind"] == "finished")
        execution.remove(completed)
        with self.assertRaisesRegex(ValueError, "execution differs"):
            ci.observe(execution, "execute", 17)

    def test_partial_filters_and_skips_survive_module_finished(self):
        expected, _, _ = ci.observe(self.events("discover", "filtered", 0), "discover", 17)
        execution = self.events("execute", "filtered", 0)
        self.assertEqual(len(expected), 8)
        outcomes = Counter(row["status"] for row in execution if row["kind"] == "finished")
        self.assertEqual(outcomes, {"passed": 4, "excluded": 2, "skipped": 2})
        with self.assertRaisesRegex(ValueError, "ExUnit (excluded|skipped)"):
            ci.observe(execution, "execute", 17)

    def test_invalid_setup_is_an_outcome_and_cannot_certify(self):
        execution = self.events("execute", "invalid", 2)
        self.assertTrue(any(row.get("status") == "invalid" for row in execution))
        with self.assertRaisesRegex(ValueError, "ExUnit (failed|invalid)"):
            ci.observe(execution, "execute", 17)


    def test_complete_verifier_separates_optional_timing_from_required_evidence(self):
        names = [f"case{n}" for n in range(1, 9)]
        declared = self.events("discover", "pass", 0, ",".join(names))
        completed = self.events("execute", "pass", 0, ",".join(names))
        expected, _, _ = ci.observe(declared, "discover", 17)
        files = {key[0]: "a" * 40 for key in expected}
        groups, predicted = ci.allocate({file: 1 for file in files})
        # Produce the real routed schema and let the production artifact verifier
        # rebuild the same binding from the pinned receipt and checkout.
        advertised, base, head, merge, tree = (ch * 40 for ch in "abcde")
        repo = {"id": 2, "full_name": "owner/project"}
        event = {"number": 3, "pull_request": {"number": 3,
                 "base": {"repo": repo, "ref": "stack/parent", "sha": advertised},
                 "head": {"repo": repo, "ref": "stack/child", "sha": head}}}
        checkout = (merge, tree, [base, head])
        run_env = dict(GITHUB_SHA=merge, GITHUB_REPOSITORY=repo["full_name"], GITHUB_REPOSITORY_ID="2",
                       GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/pull/3/merge",
                       GITHUB_RUN_ID="1", GITHUB_RUN_ATTEMPT="2", CI_HEAD_REPOSITORY="2")
        binding = ci.ci_pair.snapshot(event, run_env, checkout)
        jobs, artifacts = [], []

        with TemporaryDirectory() as directory:
            root = Path(directory)
            stamp = "2026-11-24T10:00:00Z"

            def job(name, evidence=None, rows=None):
                jobs.append({"name": ci.CAPACITY + name, "id": len(jobs) + 1,
                             "conclusion": "success", "head_sha": head, "run_id": 1,
                             "run_attempt": 2, "runner_name": name, "created_at": stamp,
                             "started_at": stamp, "completed_at": stamp,
                             "steps": [{"name": "Prepare isolated test environment",
                                        "started_at": stamp, "completed_at": stamp}]})
                if evidence is None:
                    return
                path = root / f"{evidence}-attempt-2"
                path.mkdir()
                artifacts.append({"name": path.name, "expired": False, "created_at": stamp,
                                  "workflow_run": {"id": 1, "head_sha": head,
                                                   "repository_id": 2, "head_repository_id": 2}})
                env = {**binding, "runner": name, "seed": 17, "allocation": name,
                       "profile": {"image": "ubuntu-v1"}, "cache_key": "", "cache_result": "cold"}
                (path / "job.json").write_text(json.dumps(env))
                (path / "events.jsonl").write_text("\n".join(map(json.dumps, rows)))
                return path

            discovery = job("Discover application tests", "application-evidence-plan", declared)
            (discovery / "plan.json").write_text(json.dumps({
                "files": files, "shards": groups, "predicted": predicted, "seed": 17,
                "identities": sorted(expected), "weight_counts": {}, "source": "fixture",
                "timing_generated_at": None,
            }))
            job("Static application checks")
            job("DEV environment exclusion")
            job("PROD environment exclusion")
            for lane, name in ci.PAYSTACK_JOBS.items():
                proof = job(name, f"paystack-proof-{lane}", [])
                jobs[-1]['steps'].extend([
                    {'name': step, 'started_at': stamp, 'completed_at': stamp}
                    for step in ('Compile DEV candidate', 'Run isolated Paystack proof')])
                (proof / "scenarios.json").write_text(json.dumps([
                    {"name": scenario, "milliseconds": 1}
                    for scenario in ci.PAYSTACK_SCENARIOS[lane]]))
            workload_identity = [ci.WORKLOAD_FILE, "NewYou.Commerce.IntegratedWorkloadTest",
                                 ci.WORKLOAD_TEST, ""]
            workload_rows = [
                {"kind": "declared", "identity": workload_identity},
                {"kind": "finished", "identity": workload_identity, "status": "passed", "us": 1},
                {"kind": "module", "file": ci.WORKLOAD_FILE, "status": "passed", "us": 1},
                {"kind": "suite", "mode": "execute", "seed": 288, "max_cases": 1},
            ]
            workload = job(ci.WORKLOAD_JOB, "workload-proof", workload_rows)
            studio = job(ci.STUDIO_JOB, "studio-proof", [])
            identities = sorted(ci.studio_identities())
            studio_discover = [{"kind": "declared", "identity": row} for row in identities]
            studio_execute = [*studio_discover,
                *({"kind": "finished", "identity": row, "status": "passed", "us": 1} for row in identities),
                {"kind": "module", "status": "passed", "file": ci.STUDIO_FILE, "us": 17}]
            studio_discover.append({"kind": "suite", "mode": "discover", "seed": ci.STUDIO_SEED, "max_cases": 1})
            studio_execute.append({"kind": "suite", "mode": "execute", "seed": ci.STUDIO_SEED, "max_cases": 1})
            for name, rows in (("discover.jsonl", studio_discover), ("execute.jsonl", studio_execute)):
                (studio / name).write_text("\n".join(map(json.dumps, rows)))
            studio_meta = json.loads((studio / "job.json").read_text())
            studio_blob = "c" * 40
            studio_meta.update(seed=ci.STUDIO_SEED, allocation="1"*64, container="2"*64,
                port=ci.STUDIO_PORT, postgres_version=180006, file=ci.STUDIO_FILE, blob=studio_blob,
                controls=ci.STUDIO_CONTROLS,
                inventory_sha256=ci.studio_inventory(studio_discover, studio_execute))
            (studio / "job.json").write_text(json.dumps(studio_meta))
            studio_cleanup = {"allocation": studio_meta["allocation"], "container": studio_meta["container"],
                 "port": ci.STUDIO_PORT, "database_identity_verified": True, "owned_id_absent": True, "allocation_label_absent": True,
                 "owned_name_absent": True, "loopback_port_free": True}
            (studio / "cleanup.json").write_text(json.dumps(studio_cleanup))
            for index, group in enumerate(groups, 1):
                subset = [row for row in completed[:-1]
                          if (row["identity"][0] if "identity" in row else row["file"]) in group]
                job(f"Test shard {index}", f"application-evidence-{index}", [*subset, completed[-1]])
            report = root / "report.json"
            def verify(*job_snapshots):
                responses = [{"jobs": rows} for rows in job_snapshots or (jobs,)]
                responses.append({"artifacts": artifacts})
                output = StringIO()
                with (patch.object(ci.ci_pair, "event", return_value=event),
                      patch.object(ci.ci_pair, "checkout", return_value=checkout),
                      patch.object(ci, "fingerprint", side_effect=lambda paths: {ci.STUDIO_FILE: studio_blob}
                                   if set(paths) == {ci.STUDIO_FILE} else files),
                      patch.object(ci, "github", side_effect=responses) as api,
                      patch("time.sleep") as wait,
                      patch.dict(os.environ, {**run_env, "CI_PAIR": json.dumps(binding)}),
                      redirect_stdout(output)):
                    ci.verify(root, report)
                return json.loads(report.read_text()), output.getvalue(), api, wait

            complete, _, _, wait = verify()
            self.assertEqual(complete["tests"], 48)
            self.assertEqual(complete["studio"]["tests"], 17)
            self.assertNotIn(ci.STUDIO_FILE, complete["files"])
            studio_artifact = next(row for row in artifacts if row["name"] == "studio-proof-attempt-2")
            artifacts.remove(studio_artifact)
            with self.assertRaisesRegex(ValueError, "wrong Studio artifact set"):
                verify()
            artifacts.append(studio_artifact)
            studio_job = next(row for row in jobs if row["name"] == ci.CAPACITY + ci.STUDIO_JOB)
            with self.assertRaisesRegex(ValueError, "incomplete exact-attempt job metadata"):
                verify(*([[row for row in jobs if row is not studio_job]] * 4))
            for field, changed in (("run", True), ("attempt", 1), ("head", "stale")):
                (studio / "job.json").write_text(json.dumps({**studio_meta, field: changed}))
                with self.assertRaisesRegex(ValueError, "wrong execution binding"):
                    verify()
            (studio / "job.json").write_text(json.dumps(studio_meta))
            (studio / "cleanup.json").write_text(json.dumps({**studio_cleanup, "loopback_port_free": False}))
            with self.assertRaisesRegex(ValueError, "Studio disposable cleanup"):
                verify()
            (studio / "cleanup.json").write_text(json.dumps(studio_cleanup))
            wait.assert_not_called()

            # Each downloaded lane must refer to the very same routed pair.
            metadata = root / "application-evidence-1-attempt-2/job.json"
            original_shard = json.loads(metadata.read_text())
            for field, value in (("run", True), ("kind", "draft-source-only"), ("tree", "different-tree")):
                with self.subTest(field=field):
                    metadata.write_text(json.dumps({**original_shard, field: value}))
                    with self.assertRaisesRegex(ValueError, "wrong execution binding"):
                        verify()
            metadata.write_text(json.dumps(original_shard))

            workload_artifact = next(row for row in artifacts if row["name"] == "workload-proof-attempt-2")
            artifacts.remove(workload_artifact)
            with self.assertRaisesRegex(ValueError, "missing artifact workload-proof"):
                verify()
            artifacts.append(workload_artifact)
            metadata = workload / "job.json"
            original = metadata.read_text()
            stale = json.loads(original)
            stale["attempt"] = 1
            metadata.write_text(json.dumps(stale))
            with self.assertRaisesRegex(ValueError, "wrong execution binding"):
                verify()
            metadata.write_text(original)
            events = workload / "events.jsonl"
            original = events.read_text()
            events.write_text("\n".join(map(json.dumps, workload_rows[2:])))
            with self.assertRaises(ValueError):
                verify()
            events.write_text(original)
            ordinary = [dict(row) for row in workload_rows]
            ordinary_identity = [ci.WORKLOAD_FILE, "NewYou.Commerce.IntegratedWorkloadTest",
                                 "test ordinary metric", ""]
            ordinary[0] = {"kind": "declared", "identity": ordinary_identity}
            ordinary[1] = {"kind": "finished", "identity": ordinary_identity,
                           "status": "passed", "us": 1}
            events.write_text("\n".join(map(json.dumps, ordinary)))
            with self.assertRaisesRegex(ValueError, "missing integrated workload execution"):
                verify()
            events.write_text(original)

            proof_job = next(row for row in jobs if row["name"] == ci.CAPACITY + ci.PAYSTACK_JOBS["worker"])
            proof_steps = {step["name"]: step for step in proof_job["steps"]}
            proof_steps["Run isolated Paystack proof"]["completed_at"] = None
            self.assertIsNone(verify()[0]["paystack"]["worker"]["proof_seconds"])
            proof_steps["Prepare isolated test environment"].pop("completed_at")
            proof_steps["Compile DEV candidate"]["completed_at"] = "2026-11-24T10:00:12Z"

            postgres = next(row for row in jobs if row["name"] == ci.CAPACITY + ci.PAYSTACK_JOBS["postgres"])
            postgres["steps"][0]["completed_at"] = "not a timestamp"
            first_shard = next(row for row in jobs if row["name"] == ci.CAPACITY + "Test shard 1")
            first_shard["steps"][0]["completed_at"] = "2026-11-24T09:59:59Z"
            first_shard.pop("created_at")
            second_shard = next(row for row in jobs if row["name"] == ci.CAPACITY + "Test shard 2")
            second_shard.pop("steps")

            partial, summary, _, wait = verify()
            wait.assert_not_called()
            self.assertEqual(partial["verdict"], "complete")
            self.assertEqual(partial["tests"], complete["tests"])
            self.assertIsNone(partial["paystack"]["worker"]["proof_seconds"])
            self.assertIsNone(partial["paystack"]["worker"]["prepare_seconds"])
            self.assertEqual(partial["paystack"]["worker"]["compile_seconds"], 12)
            self.assertIsNone(partial["paystack"]["postgres"]["prepare_seconds"])
            self.assertIsNone(partial["shards"][0]["prepare_seconds"])
            self.assertIsNone(partial["shards"][0]["queue_seconds"])
            self.assertIsNone(partial["shards"][1]["prepare_seconds"])
            self.assertEqual(partial["shards"][2]["prepare_seconds"], 0)
            self.assertIn("| unavailable | unavailable | cold |", summary)
            self.assertIn("Complete coverage: 48 tests", summary)
            snapshot = ci.timing.observe_success(
                None, partial, {"sha": "main", "run": 3, "attempt": 1},
                datetime.now(timezone.utc).isoformat(),
            )
            self.assertEqual(snapshot["files"], {
                path: {"blob": row["blob"], "samples": [row["us"]]}
                for path, row in complete["files"].items()
            })

            incomplete_worker = {**proof_job, "conclusion": None, "completed_at": None}
            first_read = [row for row in jobs if row is not proof_job]
            second_read = [*first_read, incomplete_worker]
            retried, _, api, wait = verify(first_read, second_read, jobs)
            self.assertEqual(retried, partial)
            self.assertEqual([call.args[0] for call in api.call_args_list[:3]],
                             ["repos/owner/project/actions/runs/1/attempts/2/jobs?per_page=100"] * 3)
            self.assertEqual(wait.call_count, 2)
            with self.assertRaisesRegex(ValueError, "incomplete exact-attempt job metadata"):
                verify(*([second_read] * 4))

            # Each failure changes only one otherwise valid proof input.
            artifact = next(row for row in artifacts if row["name"] == "paystack-proof-worker-attempt-2")
            for field, value in [
                ("conclusion", "cancelled"), ("run_attempt", 1), ("head_sha", "stale"),
                ("run_id", 99), ("started_at", "not a timestamp"),
                ("completed_at", "2026-11-24T09:59:59Z"),
            ]:
                with self.subTest(field=field, value=value):
                    original = proof_job[field]
                    proof_job[field] = value
                    with self.assertRaisesRegex(ValueError, "job (metadata|execution window)|failed or stale job"):
                        verify()
                    proof_job[field] = original
            with self.assertRaisesRegex(ValueError, "duplicate name metadata"):
                verify([*jobs, proof_job])

            artifacts.remove(artifact)
            with self.assertRaisesRegex(ValueError, "wrong Paystack artifact set"):
                verify()
            artifacts.append(artifact)
            for invalid in (None, "not a timestamp", "2026-11-24T09:59:59Z", "2026-11-24T10:00:01Z"):
                with self.subTest(created_at=invalid):
                    original = artifact["created_at"]
                    artifact["created_at"] = invalid
                    with self.assertRaisesRegex(ValueError, "artifact.*wrong origin"):
                        verify()
                    artifact["created_at"] = original

            proof_path = root / "paystack-proof-worker-attempt-2"
            metadata_path = proof_path / "job.json"
            original_metadata = metadata_path.read_text()
            for key, value in [("attempt", 1), ("sha", "other-candidate"), ("runner", "other-runner")]:
                with self.subTest(key=key):
                    metadata = json.loads(original_metadata)
                    metadata[key] = value
                    metadata_path.write_text(json.dumps(metadata))
                    with self.assertRaisesRegex(ValueError, "wrong execution binding"):
                        verify()
            metadata_path.write_text(original_metadata)

            scenarios = proof_path / "scenarios.json"
            original_scenarios = scenarios.read_text()
            scenarios.write_text("[]")
            with self.assertRaisesRegex(ValueError, "wrong scenario evidence or ordering"):
                verify()
            scenarios.write_text(original_scenarios)

            shard = root / "application-evidence-8-attempt-2/events.jsonl"
            rows = ci.read_events(shard)
            rows.remove(next(row for row in rows if row["kind"] == "finished"))
            shard.write_text("\n".join(map(json.dumps, rows)))
            with self.assertRaisesRegex(ValueError, "execution differs"):
                verify()



if __name__ == "__main__":
    unittest.main()
