"""Pure provider/check lifecycle regressions; no actual App/key/API/action."""
from copy import deepcopy
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from io import BytesIO
from tools import merge_group_app_selection as selection_cli

from tools import merge_group_broker as b, merge_group_broker_contract as contract
from tools import merge_group_attestation as e, merge_group_policy as p, exunit_ci as ci
from tests.test_merge_group_broker_contract import APP, candidate, broker_data
from tests.test_merge_group_ci import B, G1, G2, H1, H2, T1, T2, S1, S2, L1, L2, PATHS
from tests.test_merge_group_policy import public_fixture
from tests.test_merge_group_attestation import pack
from tests.test_studio_hosted_proof import events as studio_events


class Clock:
    def __init__(self):
        self.value = datetime(2026, 12, 30, 10, 1, 10, tzinfo=timezone.utc)

    def __call__(self):
        return self.value

    def advance(self, seconds):
        self.value += timedelta(seconds=seconds)


class Fake:
    """Actual collector exercises typed REST/GraphQL/artifact mocks, not a fake pass."""

    def __init__(self):
        self.core, self.event, self.binding = candidate()
        self.identity = deepcopy(APP)
        self.clock = Clock()
        self.rule_data = public_fixture(broker_data())
        self.check_rows = []
        self.writes = []
        self.ambiguous_create = self.ambiguous_update = self.ambiguous_success = False
        self.hide_created = False
        self.late_check = None
        self.base_tree = "c"*40
        self.core.git_commits[B] = (B, self.base_tree, [])
        self.ordinary = {f"test/new_you/broker_ordinary_{i}_test.exs": f"{i:040x}" for i in range(11, 17)}
        base = {**self.ordinary, ci.STUDIO_FILE: "d"*40}
        alpha, beta = {PATHS[0]: L1}, {PATHS[1]: L2}
        self.trees = {self.base_tree: base, S1: {**base, **alpha}, S2: {**base, **beta},
                      T1: {**base, **alpha}, T2: {**base, **alpha, **beta}}
        self.fileset = {**self.ordinary, **alpha, **beta}
        self.archives = {}
        self.artifacts = []
        self.jobs = {e.ROUTE: self.job(e.ROUTE, 300, False)}
        self.artifact("queue-event-99-1", {"event.json": self.event}, "2026-12-30T10:01:05Z")

    def job(self, name, ident, terminal):
        steps = {
            e.ROUTE: ["Bind current named refs to the immutable integration checkout",
                      b.ROUTE_UPLOAD, e.ROUTE_UPLOAD],
            e.FOUNDATION: ["Recheck named refs before reporting a current pair", e.FINAL_UPLOAD],
            ci.CAPACITY + "Static application checks": ["Run canonical static obligations",
                                                       "Verify actual pinned ExUnit event contract"],
            ci.CAPACITY + "DEV environment exclusion": ["Prove TEST fixtures are absent in DEV"],
            ci.CAPACITY + "PROD environment exclusion": ["Prove production checkout remains disabled"],
            ci.CAPACITY + "Integrated workload proof": ["Run isolated workload proof"],
            **{ci.CAPACITY + n: ["Run isolated Paystack proof"] for n in ci.PAYSTACK_JOBS.values()},
            e.PLAN: ["Discover independent inventory and schedule files", "Preserve declared inventory"],
            e.STUDIO: ["Run Studio in owned disposable TEST"],
            e.COVERAGE: ["Require complete and successful prerequisites", "Download same-attempt Studio evidence",
                         "Verify independent inventory and publish measurements"],
        }.get(name, ["Run complete assigned files"])
        return {"id": ident, "name": name, "run_id": 99, "run_attempt": 1, "head_sha": G2,
                "status": "completed" if terminal else "in_progress",
                "conclusion": ("skipped" if name in e.SKIPS else "success") if terminal else None,
                "runner_group_name": "GitHub Actions", "runner_name": name, "labels": ["ubuntu-latest"],
                "started_at": "2026-12-30T10:01:02Z",
                "completed_at": "2026-12-30T10:02:00Z" if terminal else None,
                "steps": [{"name": n, "status": "completed", "conclusion": "success"} for n in steps]}

    def artifact(self, name, values, stamp="2026-12-30T10:01:58Z"):
        raw = pack(values)
        ident = 900 + len(self.artifacts)
        self.archives[ident] = raw
        self.artifacts.append({"id": ident, "name": name, "size_in_bytes": len(raw),
                               "digest": "sha256:" + hashlib.sha256(raw).hexdigest(),
                               "expired": False, "created_at": stamp,
                               "workflow_run": {"id": 99, "head_sha": G2,
                                   "head_branch": self.core.run_record["head_branch"],
                                   "repository_id": b.REPO_ID, "head_repository_id": b.REPO_ID}})

    def finalize_foundation(self, final_proof):
        self.core.run_record.update(status="completed", conclusion="success", updated_at="2026-12-30T10:02:00Z")
        self.core.run_listing["workflow_runs"] = [deepcopy(self.core.run_record)]
        for i, name in enumerate(sorted(e.SUCCESS_JOBS | e.SKIPS)):
            self.jobs[name] = self.job(name, 100 + i, True)
        # The actual final artifact carries the SAME pending check proof as
        # the worker's pre-completion observation, not the later App read.
        observed = final_proof["authority"]["observation"]
        self.artifact("queue-binding-99-1", {"binding.json": self.binding})
        self.artifact("queue-integration-99-1", {"queue.json": {
            "binding": self.binding, "status": "verified",
            "current_base": observed["current_base"], "landed_prefix": observed["landed_prefix"],
            "broker": final_proof}})
        seed = 42
        ident = [[path, "Synthetic", "test inert", ""] for path in self.fileset]
        files = list(self.fileset)
        plan = {"seed": seed, "files": self.fileset, "identities": ident,
                "shards": [[path] for path in files]}
        discovery = [{"kind": "declared", "identity": row} for row in ident]
        discovery.append({"kind": "suite", "mode": "discover", "seed": seed, "max_cases": 1})
        meta = {**self.binding, "runner": e.PLAN, "seed": seed, "allocation": "2"*64}
        d, x = studio_events("discover"), studio_events("execute")
        inv = ci.studio_inventory(d, x)
        studio_blob = self.trees[T2][ci.STUDIO_FILE]
        sm = {**self.binding, "runner": e.STUDIO, "seed": ci.STUDIO_SEED,
              "file": ci.STUDIO_FILE, "blob": studio_blob, "allocation": "3"*64, "container": "4"*64,
              "postgres_version": 180006, "port": ci.STUDIO_PORT, "inventory_sha256": inv,
              "controls": ci.STUDIO_CONTROLS}
        cleanup = {"allocation": "3"*64, "container": "4"*64, "port": ci.STUDIO_PORT,
                   "database_identity_verified": True, "owned_id_absent": True,
                   "allocation_label_absent": True, "owned_name_absent": True, "loopback_port_free": True}
        report = {**self.binding, "version": 1, "verdict": "complete", "seed": seed, "tests": len(ident),
                  "files": {path: {"blob": blob} for path, blob in self.fileset.items()},
                  "shards": [{"shard": i, "job": self.jobs[ci.CAPACITY + f"Test shard {i}"]["id"]}
                             for i in range(1, 9)],
                  "paystack": {lane: {"scenarios": [{"name": name} for name in names]}
                               for lane, names in ci.PAYSTACK_SCENARIOS.items()},
                  "studio": {"tests": 17, "file": ci.STUDIO_FILE, "blob": studio_blob,
                             "seed": ci.STUDIO_SEED, "inventory_sha256": inv,
                             "allocation": "3"*64, "cleanup": True}}
        self.artifact("application-evidence-plan-attempt-1",
                      {"plan.json": plan, "job.json": meta, "events.jsonl": discovery})
        self.artifact("application-timings-attempt-1", {"report.json": report})
        self.artifact("studio-proof-attempt-1", {"job.json": sm, "cleanup.json": cleanup,
                                                 "discover.jsonl": d, "execute.jsonl": x})
        for n, path in enumerate(files, 1):
            row = ident[n-1]
            execution = [{"kind": "declared", "identity": row},
                         {"kind": "finished", "identity": row, "status": "passed", "us": 1},
                         {"kind": "module", "file": path, "status": "passed", "us": 1},
                         {"kind": "suite", "mode": "execute", "seed": seed, "max_cases": 1}]
            self.artifact(f"application-evidence-{n}-attempt-1",
                          {"job.json": {**self.binding, "runner": ci.CAPACITY + f"Test shard {n}"},
                           "events.jsonl": execution})
        self.clock.value = datetime(2026, 12, 30, 10, 2, 10, tzinfo=timezone.utc)

    def replace_artifact(self, name, payload):
        a = next(v for v in self.artifacts if v["name"] == name)
        raw = pack(payload)
        self.archives[a["id"]] = raw
        a.update(size_in_bytes=len(raw), digest="sha256:" + hashlib.sha256(raw).hexdigest())

    def run(self, run):
        return deepcopy(self.core.run_record)

    def runs(self, group):
        return deepcopy(self.core.run_listing)

    def ref(self, name):
        return self.core.ref(name)

    def commit(self, sha):
        _, tree, parents = self.core.git_commits[sha]
        record = deepcopy(self.core.commits.get(sha, {"sha": sha, "commit": {"tree": {"sha": tree}}}))
        record["parents"] = [{"sha": v} for v in parents]
        return record

    def pr(self, number):
        return deepcopy(self.core.pr(number))

    def reviews(self, number):
        return deepcopy(self.core.reviews(number))

    def files(self, number):
        return deepcopy(self.core.files(number))

    def queue(self):
        full=deepcopy(self.core.queue())
        return {"id":full["id"],"entries":full["entries"]}

    def rules(self, queue_id, app_id):
        return p.capture_broker(**{**self.rule_data, "queue_id": queue_id}, authority_app_id=app_id)

    def get(self, path):
        if path.startswith("git/trees/"):
            tree = path.split("/")[2].split("?")[0]
            return {"sha": tree, "truncated": False,
                    "tree": [{"path": k, "type": "blob", "mode": "100644", "sha": v}
                             for k, v in self.trees[tree].items()]}
        if path.startswith("actions/workflows/"):
            return self.runs(G2)
        if path == "actions/runs/99":
            return self.run(99)
        if path.startswith("actions/runs/99/attempts/1/jobs"):
            return {"total_count": len(self.jobs), "jobs": deepcopy(list(self.jobs.values()))}
        if path.startswith("actions/runs/99/artifacts"):
            return {"total_count": len(self.artifacts), "artifacts": deepcopy(self.artifacts)}
        if path.startswith("check-runs/"):
            ident = int(path.split("/")[1]); job = next(row for row in self.jobs.values() if row["id"] == ident)
            return {"id": ident, "name": job["name"], "head_sha": G2, "app": {"id": 15368},
                    "check_suite": {"id": 44}, "status": job["status"], "conclusion": job["conclusion"],
                    "started_at": job["started_at"], "completed_at": job["completed_at"]}
        raise AssertionError(path)

    def active_jobs(self, run, attempt):
        return self.get(f"actions/runs/{run}/attempts/{attempt}/jobs?per_page=100")

    def active_job_check(self, ident):
        return self.get(f"check-runs/{ident}")

    def logs(self, ident):
        return f"2026-12-30T10:01:00.000Z [command]/usr/bin/git log -1 --format=%H\n2026-12-30T10:01:00.001Z {G2}\n"

    def archive(self, ident):
        return self.archives[ident]

    def checks(self, group):
        return deepcopy(self.check_rows)

    def create_check(self, payload):
        self.writes.append(("create", deepcopy(payload)))
        row = {**deepcopy(payload), "id": 101, "conclusion": None, "completed_at": None,
               "app": {"id": APP["id"], "slug": APP["slug"],
                       "owner": {"login": b.ORG, "id": b.ORG_ID, "type": "Organization"}}}
        if self.hide_created:
            self.late_check = row
            raise ValueError("mocked delayed ambiguous create result")
        self.check_rows.append(row)
        if self.ambiguous_create:
            self.ambiguous_create = False
            raise ValueError("ambiguous mocked create result")
        return deepcopy(row)

    def update_check(self, ident, payload):
        require = unittest.TestCase().assertEqual
        require(ident, 101)
        self.writes.append(("update", deepcopy(payload)))
        self.check_rows[0].update(deepcopy(payload))
        if self.ambiguous_update or self.ambiguous_success and payload.get("conclusion") == "success":
            self.ambiguous_update = self.ambiguous_success = False
            raise ValueError("ambiguous mocked update result")
        return deepcopy(self.check_rows[0])


class BrokerTest(unittest.TestCase):
    def open_custody(self, api):
        if not hasattr(api, "state_root"):
            temp = tempfile.TemporaryDirectory()
            self.addCleanup(temp.cleanup)
            api.state_root = Path(temp.name) / "canonical"
        with patch.object(b, "canonical_state_root", return_value=api.state_root):
            ctx = b.single_writer(api.state_root, APP, G2)
            api.custody = ctx.__enter__()
        owned = api.custody
        def close():
            if owned.active:
                ctx.__exit__(None, None, None)
        api.close_custody = close
        self.addCleanup(close)
        return api

    def start(self, api=None):
        api = self.open_custody(api or Fake())
        pinned, event = b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(event, api.event)
        self.assertEqual(pinned["authority"]["binding"], api.binding)
        self.assertEqual(api.check_rows[0]["status"], "in_progress")
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)
        return api, pinned, event

    def ready_final(self, api, pinned, event):
        api.clock.advance(20)
        final = b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        api.finalize_foundation(final)
        return final

    def first_failure_file(self, api):
        return api.state_root / f"authority-{APP['id']}-{G2}.json.first-failure.json"

    def test_first_failure_exact_guard_and_last_verified_proof_preserved(self):
        api, pinned, event = self.start()
        api.clock.advance(2)
        last = b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        api.clock.advance(2)
        message = "whole native authority collection exceeded freshness budget"
        with patch.object(b, "live_observation", side_effect=ValueError(message)):
            with self.assertRaisesRegex(ValueError, "freshness budget"):
                b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        file = self.first_failure_file(api)
        raw = file.read_bytes(); record = json.loads(raw)
        self.assertEqual(record["schema"], b.FAILURE_DIAGNOSTIC_SCHEMA)
        self.assertEqual(record["stage"], "heartbeat_observation")
        self.assertEqual(record["category"], "observation_freshness")
        self.assertEqual(record["known_guard_sha256"], hashlib.sha256(message.encode()).hexdigest())
        self.assertEqual((record["group"], record["run"], record["attempt"], record["check_id"]), (G2, 99, 1, last["check_id"]))
        self.assertEqual(record["last_verified_sequence"], last["authority"]["observation"]["sequence"])
        self.assertEqual(record["last_verified_observed_at"], last["authority"]["observation"]["observed_at"])
        self.assertNotIn(message.encode(), raw)
        self.assertEqual(api.check_rows[0]["conclusion"], "failure")
        self.assertEqual(file.stat().st_mode & 0o777, 0o600)
        # Nested catch, restart/late diagnosis cannot replace first witness.
        b.note_failure(api.custody, "watch_heartbeat", ValueError("private unrelated text"), 99, event=event, proof=last, clock=api.clock)
        self.assertEqual(file.read_bytes(), raw)
        with self.assertRaises(ValueError):
            b.watch(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(file.read_bytes(), raw)
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)

    def test_first_failure_unknown_untrusted_message_not_persisted(self):
        api, pinned, event = self.start()
        marker = "synthetic-sensitive-provider-payload-not-a-known-guard"
        with patch.object(b, "witnessed_event", side_effect=ValueError(marker)):
            with self.assertRaises(ValueError):
                b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        raw = self.first_failure_file(api).read_bytes(); record = json.loads(raw)
        self.assertEqual(record["stage"], "heartbeat_event")
        self.assertEqual(record["category"], "unclassified_value")
        self.assertIsNone(record["known_guard_sha256"])
        self.assertNotIn(marker.encode(), raw)
        self.assertNotIn(hashlib.sha256(marker.encode()).hexdigest().encode(), raw)
        self.assertEqual(api.check_rows[0]["conclusion"], "failure")

    def test_diagnostic_disk_error_does_not_suppress_exact_revocation(self):
        api, pinned, event = self.start()
        import contextlib, io
        marker = "synthetic private disk error"
        err = io.StringIO()
        with patch.object(api.custody, "record_failure", side_effect=OSError(marker)), \
                patch.object(b, "live_observation", side_effect=ValueError("actual native queue changed")), \
                contextlib.redirect_stderr(err):
            with self.assertRaisesRegex(ValueError, "actual native queue changed"):
                b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertNotIn(marker, err.getvalue())
        self.assertIn("diagnostic unavailable", err.getvalue())
        self.assertFalse(self.first_failure_file(api).exists())
        self.assertEqual(api.check_rows[0]["conclusion"], "failure")

    def test_diagnostic_disk_and_stderr_failure_do_not_suppress_exact_revocation(self):
        api, pinned, event = self.start()
        with patch.object(api.custody, "record_failure", side_effect=OSError("synthetic disk failure")), \
                patch.object(b, "live_observation", side_effect=ValueError("actual native queue changed")), \
                patch("sys.stderr.write", side_effect=BrokenPipeError("synthetic stderr failure")):
            with self.assertRaisesRegex(ValueError, "actual native queue changed"):
                b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertFalse(self.first_failure_file(api).exists())
        self.assertEqual(api.check_rows[0]["id"], pinned["check_id"])
        self.assertEqual(api.check_rows[0]["conclusion"], "failure")
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)

    def test_first_failure_before_creation_no_invented_check_or_sequence(self):
        api = self.open_custody(Fake())
        with patch.object(b, "witnessed_event", side_effect=ValueError("genuine event artifact bytes differ")):
            with self.assertRaises(ValueError):
                b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        record = json.loads(self.first_failure_file(api).read_bytes())
        self.assertEqual(record["stage"], "begin_event")
        self.assertEqual(record["category"], "event_artifact")
        self.assertEqual(record["group"], G2)
        self.assertEqual(record["run"], 99)
        self.assertIsNone(record["attempt"])
        self.assertIsNone(record["check_id"])
        self.assertIsNone(record["last_verified_sequence"])
        self.assertEqual(api.writes, [])

    def test_first_failure_invalid_optional_proof_does_not_invent_observation(self):
        api, pinned, event = self.start()
        invalid = deepcopy(pinned); invalid["check_id"] = 999
        b.note_failure(api.custody, "heartbeat_event", ValueError("actual event changed while refreshing authority"),
                       99, event=event, proof=invalid, clock=api.clock)
        record = json.loads(self.first_failure_file(api).read_bytes())
        self.assertEqual(record["check_id"], pinned["check_id"])
        self.assertIsNone(record["last_verified_sequence"])
        self.assertIsNone(record["last_verified_observed_at"])
        self.assertEqual(record["category"], "event_artifact")

    def test_broker_queued_aggregate_with_actual_assigned_route_and_missing_job_hold(self):
        api = Fake()
        api.core.run_record["status"] = "queued"
        # The other run endpoint can report in_progress for the same attempt;
        # the provider job/check proof, not an optimistic status, is decisive.
        api, pinned, event = self.start(api)
        api.core.run_listing["workflow_runs"][0]["status"] = "queued"
        api.clock.advance(1)
        refreshed = b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertEqual(refreshed["check_id"], pinned["check_id"])
        api.jobs[e.ROUTE]["status"] = "queued"
        with self.assertRaises(ValueError):
            b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)
        self.assertNotEqual(api.check_rows[0].get("conclusion"), "success")

    def test_typed_actual_membership_only_query_never_fabricates_configuration(self):
        api=Fake()
        queue=api.queue()
        self.assertEqual(len(b.q.membership_entries(queue)),2)
        self.assertNotIn("configuration",queue)
        self.assertNotIn("configuration",b.q.MEMBERSHIP_QUERY)
        class MockTransport:
            def __init__(self,value):self.value=value;self.query=None
            def raw(self,*args,**kwargs):
                self.query=args
                return b.compact(self.value).encode()
        doc={"data":{"repository":{"databaseId":b.REPO_ID,"nameWithOwner":b.REPO,"mainQueue":None,
                                   "mergeQueue":queue}}}
        transport=MockTransport(doc)
        native=b.Provider(transport,APP,api.clock()+timedelta(hours=1),api.clock)
        self.assertEqual(native.queue(),queue)
        self.assertIn("query="+b.q.MEMBERSHIP_QUERY,transport.query)
        # Empty current queue proves complete emptiness, not populated
        # member fields; later allocation must satisfy all row guards.
        empty={"id":queue["id"],"entries":{"totalCount":0,"pageInfo":{"hasNextPage":False},"nodes":[]}}
        doc["data"]["repository"]["mergeQueue"]=empty
        self.assertEqual(native.queue(),empty)
        with self.assertRaises(ValueError):
            b.q.membership_entries(empty)
        for change in (
            lambda v:v.update(errors=[{"type":"FORBIDDEN"}]),
            lambda v:v["data"]["repository"]["mergeQueue"].update(configuration=b.q.CONFIG),
            lambda v:v["data"]["repository"]["mergeQueue"]["entries"].update(totalCount=4),
            lambda v:v["data"]["repository"]["mergeQueue"]["entries"]["pageInfo"].update(hasNextPage=True),
            lambda v:v["data"]["repository"]["mergeQueue"]["entries"]["nodes"][0]["pullRequest"].pop("reviewDecision"),
            lambda v:v["data"]["repository"]["mergeQueue"]["entries"]["nodes"][0].pop("headCommit"),
        ):
            changed={"data":{"repository":{"databaseId":b.REPO_ID,"nameWithOwner":b.REPO,"mainQueue":None,
                                          "mergeQueue":deepcopy(queue)}}}
            change(changed);transport.value=changed
            with self.assertRaises(ValueError):
                native.queue()

    def test_actual_collector_and_two_member_lifecycle_same_check(self):
        api, pinned, event = self.start()
        self.assertEqual([r["pr"] for r in pinned["authority"]["binding"]["entries"]], [1, 2])
        # The first actual native member may land only as exact ordered prefix.
        api.core.land_first()
        final = self.ready_final(api, pinned, event)
        self.assertEqual(final["authority"]["observation"]["landed_prefix"], [G1])
        result = b.finish(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertEqual(result["status"], "actual_authority_completed")
        self.assertEqual(result["check_id"], 101)
        detail = json.loads(api.check_rows[0]["output"]["summary"])
        self.assertEqual(detail["schema"], b.FINAL_SCHEMA)
        self.assertEqual(detail["foundation"]["coverage"]["ordinary_tests"], 8)
        self.assertEqual(detail["foundation"]["coverage"]["studio_tests"], 17)
        self.assertGreater(detail["authority"]["observation"]["sequence"], final["authority"]["observation"]["sequence"])
        self.assertEqual([v.get("conclusion") for _, v in api.writes].count("success"), 1)
        prior = len(api.writes)
        # Readback is idempotent, never a new write or claim of live membership.
        repeated = b.watch(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(repeated["status"], "already_completed_readback_only")
        self.assertEqual(len(api.writes), prior)

    def test_ambiguous_create_refresh_and_success_reconcile_without_repeat(self):
        api = Fake(); api.ambiguous_create = True
        api, pinned, event = self.start(api)
        api.ambiguous_update = True
        self.ready_final(api, pinned, event)
        api.ambiguous_success = True
        result = b.finish(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertEqual(result["status"], "actual_authority_completed")
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)
        self.assertEqual(sum(v.get("conclusion") == "success" for _, v in api.writes), 1)

    def test_wrong_producer_or_event_never_posts_authority(self):
        for mutate in (
            lambda a: a.replace_artifact("queue-event-99-1", {"event.json": {**a.event, "base_ref": "main"}}),
            lambda a: a.jobs[e.ROUTE].update(labels=["self-hosted"]),
            lambda a: a.artifacts[0].update(digest="sha256:"+"0"*64),
            lambda a: a.core.queue_value["entries"]["nodes"][1]["headCommit"].update(oid=H1),
            lambda a: a.trees[T2].update({"lib/unauthorized.ex": "e"*40}),
            lambda a: a.core.prs[2].update(draft=True),
            lambda a: a.core.review_rows[2][0].update(body="{}"),
        ):
            with self.subTest(mutation=mutate):
                api=self.open_custody(Fake()); mutate(api)
                with self.assertRaises((ValueError, KeyError)):
                    b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
                self.assertEqual(api.writes, [])
        api, pinned, event = self.start()
        api.check_rows[0]["app"]["id"] = 15368
        prior=len(api.writes)
        with self.assertRaises(ValueError):
            b.heartbeat(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertEqual(len(api.writes), prior)

    def test_live_membership_review_revision_and_attempt_revocations_remain_non_green(self):
        for mutate in (
            lambda a: a.core.prs[2].update(title="DO NOT MERGE"),
            lambda a: a.core.queue_value["entries"]["nodes"][1]["headCommit"].update(oid=H2),
            lambda a: a.rule_data["pilot_rule"].update(updated_at="2026-12-30T10:01:11Z"),
            lambda a: next(r for r in a.rule_data["pilot_rule"]["rules"] if r["type"]=="merge_queue")["parameters"].update(check_response_timeout_minutes=46),
            lambda a: a.core.run_record.update(run_attempt=2),
            lambda a: a.core.review_rows[2].append(a.core.review(2,H2,22,"CHANGES_REQUESTED","hold")),
            lambda a: a.core.refs.update({"heads/" + b.PILOT: G2}),
        ):
            with self.subTest(mutation=mutate):
                api,pinned,event=self.start(); api.clock.advance(20);mutate(api)
                with self.assertRaises((ValueError, KeyError)):
                    b.heartbeat(api,APP,event,pinned,clock=api.clock, custody=api.custody)
                self.assertEqual(api.check_rows[0]["conclusion"],"failure")
                self.assertFalse(any(v.get("conclusion")=="success" for _,v in api.writes))

    def test_bad_actual_foundation_or_raw_pilot_execution_never_green(self):
        for mutate in (
            lambda a: a.jobs[e.FOUNDATION].update(conclusion="failure"),
            lambda a: a.artifacts[-1].update(digest="sha256:"+"0"*64),
            lambda a: a.core.run_record.update(conclusion="failure"),
            lambda a: a.rule_data["main_rule"].update(updated_at="2026-12-30T10:01:59Z"),
            lambda a: a.core.prs[2].update(title="DNM"),
        ):
            api,pinned,event=self.start(); self.ready_final(api,pinned,event)
            mutate(api)
            with self.subTest(mutation=mutate):
                # The artifact digest mutation may refer to an unrelated last
                # shard, so it is still a provider artifact inventory drift
                # only when the required app/aggregate evidence refers to it.
                if api.artifacts[-1]["digest"] == "sha256:"+"0"*64:
                    member_art=next(a for a in api.artifacts if a["name"]=="application-evidence-7-attempt-1")
                    member_art["digest"]="sha256:"+"0"*64
                with self.assertRaises((ValueError, KeyError)):
                    b.finish(api,APP,event,pinned,clock=api.clock, custody=api.custody)
                self.assertEqual(api.check_rows[0]["conclusion"],"failure")
                self.assertFalse(any(v.get("conclusion")=="success" for _,v in api.writes))

    def test_repeat_begin_and_terminal_replay_never_create_or_green_again(self):
        api,pinned,event=self.start()
        api.clock.advance(5)
        initial,event2=b.begin(api,APP,99,G2,clock=api.clock, custody=api.custody)
        self.assertEqual(initial,pinned)
        self.assertEqual(event2,event)
        self.assertEqual(sum(k=="create" for k,_ in api.writes),1)
        self.ready_final(api,pinned,event)
        b.finish(api,APP,event,pinned,clock=api.clock, custody=api.custody)
        prior=len(api.writes)
        self.assertEqual(b.finish(api,APP,event,pinned,clock=api.clock, custody=api.custody)["status"],
                         "already_completed_readback_only")
        self.assertEqual(len(api.writes),prior)
        api.core.run_record["run_attempt"]=2
        api.core.run_listing["workflow_runs"]=[deepcopy(api.core.run_record)]
        with self.assertRaises(ValueError):
            b.watch(api,APP,99,G2,clock=api.clock, custody=api.custody)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertEqual(sum(v.get("conclusion")=="success" for _,v in api.writes),1)

    def test_existing_green_while_still_queued_is_revoked_on_policy_change(self):
        api,pinned,event=self.start()
        self.ready_final(api,pinned,event)
        b.finish(api,APP,event,pinned,clock=api.clock, custody=api.custody)
        api.rule_data["pilot_rule"].update(updated_at="2026-12-30T10:02:11Z")
        with self.assertRaises(ValueError):
            b.watch(api,APP,99,G2,clock=api.clock, custody=api.custody)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertEqual(sum(v.get("conclusion")=="success" for _,v in api.writes),1)

    def test_duplicate_check_or_final_membership_race_fails_closed(self):
        api,pinned,event=self.start()
        api.check_rows.append(deepcopy(api.check_rows[0]))
        before=len(api.writes)
        with self.assertRaises(ValueError):
            b.heartbeat(api,APP,event,pinned,clock=api.clock, custody=api.custody)
        self.assertEqual(len(api.writes),before)
        api,pinned,event=self.start()
        self.ready_final(api,pinned,event)
        original=b.live_observation
        calls=0
        def changed_after_completion_observation(*args,**kwargs):
            nonlocal calls
            calls+=1
            if calls==2:
                api.core.queue_value["entries"]["nodes"][1]["headCommit"].update(oid=H2)
            return original(*args,**kwargs)
        with patch.object(b,"live_observation",side_effect=changed_after_completion_observation):
            with self.assertRaises(ValueError):
                b.finish(api,APP,event,pinned,clock=api.clock, custody=api.custody)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertFalse(any(v.get("conclusion")=="success" for _,v in api.writes))

    def test_canonical_root_concurrency_and_disappeared_known_check_fail_closed(self):
        api, pinned, event = self.start()
        with patch.object(b, "canonical_state_root", return_value=api.state_root):
            with self.assertRaisesRegex(ValueError, "another private broker"):
                with b.single_writer(api.state_root, APP, G2):
                    self.fail("concurrent lock acquired")
            with self.assertRaisesRegex(ValueError, "alternate private authority"):
                with b.single_writer(api.state_root.parent / "different", APP, G2):
                    self.fail("alternate lock acquired")
        self.assertEqual(api.custody.read()["state"], "known")
        self.assertEqual(api.custody.read()["check_id"], pinned["check_id"])
        api.close_custody()
        self.open_custody(api)
        api.check_rows.clear()
        with self.assertRaisesRegex(ValueError, "missing authority"):
            b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(sum(k == "create" for k, _ in api.writes), 1)
        self.assertEqual(api.custody.read()["state"], "known")

    def test_ambiguous_delayed_create_never_reposts_or_greens_after_restart(self):
        api = self.open_custody(Fake())
        api.hide_created = True
        with self.assertRaises(ValueError):
            b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        intent = api.custody.read()
        self.assertEqual(intent["state"], "create_intent")
        self.assertIsNone(intent["check_id"])
        api.close_custody()
        self.open_custody(api)
        # Actual provider immediately absent even on a fresh invocation.
        with self.assertRaisesRegex(ValueError, "creation uncertain"):
            b.watch(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(api.custody.read(), intent)
        # A genuinely matching late provider check becomes visible.
        api.check_rows.append(api.late_check)
        with self.assertRaisesRegex(ValueError, "creation uncertain"):
            b.watch(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        held = api.custody.read()
        self.assertEqual(held["state"], "late_readback_held")
        self.assertEqual(held["check_id"], 101)
        api.close_custody()
        self.open_custody(api)
        with self.assertRaises(ValueError):
            b.watch(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(api.custody.read(), held)
        self.assertEqual([kind for kind, _ in api.writes], ["create"])
        self.assertEqual(api.check_rows[0]["status"], "in_progress")

    def test_unmanaged_check_and_durable_intent_never_auto_adopt(self):
        first, pinned, event = self.start()
        second = self.open_custody(Fake())
        second.check_rows = deepcopy(first.check_rows)
        with self.assertRaisesRegex(ValueError, "unmanaged"):
            b.watch(second, APP, 99, G2, clock=second.clock, custody=second.custody)
        self.assertIsNone(second.custody.read())
        self.assertEqual(second.writes, [])
        # Corrupt owner journal is not absence and cannot authorize POST.
        with (second.state_root / second.custody.name).open("w") as stream:
            stream.write("{}")
        with self.assertRaises(ValueError):
            b.begin(second, APP, 99, G2, clock=second.clock, custody=second.custody)
        self.assertEqual(second.writes, [])

    def test_whole_snapshot_age_bound_and_oldest_timestamp(self):
        api = self.open_custody(Fake())
        original = api.pr
        calls = 0
        def slow(number):
            nonlocal calls
            calls += 1
            # Leave first collector healthy; slow actual fresh authority read.
            if calls == 3:
                api.clock.advance(b.MAX_AUTHORITY_READ_SECONDS + 1)
            return original(number)
        with patch.object(api, "pr", side_effect=slow):
            with self.assertRaisesRegex(ValueError, "collection exceeded"):
                b.begin(api, APP, 99, G2, clock=api.clock, custody=api.custody)
        self.assertEqual(api.writes, [])
        self.assertIsNone(api.custody.read())
        api = Fake()
        before = b.iso(api.clock())
        original = api.pr
        def brief(number):
            api.clock.advance(1)
            return original(number)
        with patch.object(api, "pr", side_effect=brief):
            _, observed = b.live_observation(api, api.binding, APP, False, api.clock)
        self.assertEqual(observed, before)
        self.assertGreater(api.clock(), b.when(observed))
        with self.assertRaisesRegex(ValueError, "collection exceeded"):
            b.live_observation(api, api.binding, APP, False, api.clock,
                               monotonic=iter([1, b.MAX_AUTHORITY_READ_SECONDS + 2]).__next__)

    def test_late_founder_hold_after_full_member_read_blocks_success(self):
        api, pinned, event = self.start()
        self.ready_final(api, pinned, event)
        original = api.pr
        reads = 0
        def late(number):
            nonlocal reads
            if number == 2:
                reads += 1
                if reads == 4:
                    api.core.prs[2]["title"] = "DO NOT MERGE"
            return original(number)
        with patch.object(api, "pr", side_effect=late):
            with self.assertRaises(ValueError):
                b.finish(api, APP, event, pinned, clock=api.clock, custody=api.custody)
        self.assertGreaterEqual(reads, 4)
        self.assertFalse(any(v.get("conclusion") == "success" for _, v in api.writes))
        self.assertEqual(api.check_rows[0]["conclusion"], "failure")

    def test_private_app_enrollment_mints_only_exact_repo_minimum_permissions(self):
        calls=[]
        org={"login": b.ORG, "id": b.ORG_ID, "type": "Organization"}
        install={"id":APP["installation_id"],"app_id":APP["id"],"app_slug":APP["slug"],
                 "target_id":b.ORG_ID,"target_type":"Organization","repository_selection":"selected",
                 "suspended_at":None,"account":org,"permissions":b.PERMISSIONS,
                 "updated_at":"2026-12-30T10:00:00Z"}
        app={"id":APP["id"],"slug":APP["slug"],"owner":org,"permissions":b.PERMISSIONS}
        clock=Clock()
        record={"schema":b.INSTALLATION_SCHEMA,"app":deepcopy(APP),
                "organization":{"login":b.ORG,"id":b.ORG_ID},
                "observer":{"login":b.accounts.FOUNDER_LOGIN,"id":b.accounts.FOUNDER_ID},
                "source":"authenticated_owner_installation_settings","repository_selection":"selected",
                "selected_repositories":[{"id":b.REPO_ID,"full_name":b.REPO}],
                "permissions":deepcopy(b.PERMISSIONS),
                "installation_updated_at":b.policy.timestamp(install["updated_at"]),
                "observed_at":b.iso(clock()-timedelta(seconds=5)), "evidence_sha256":"e"*64}
        selection={"receipt":record,"pr":1,"review":90}
        pr=Fake().pr(1)
        review={"id":90,"user":{"id":b.accounts.FOUNDER_ID,"login":b.accounts.FOUNDER_LOGIN},
                "state":"COMMENTED","commit_id":pr["head"]["sha"],
                "html_url":f"https://github.com/{b.REPO}/pull/1#pullrequestreview-90",
                "submitted_at":b.iso(clock()-timedelta(seconds=1)),
                "body":b.compact({"schema":b.INSTALLATION_ATTEST,"ticket":"WELL-571",
                         "decision":"exact_selected_newyou_only","receipt_sha256":b.policy.digest(record)})}
        class MockTransport:
            def __init__(self, token):
                self.token=token  # fake local fixture only
            def raw(self,*args,**kwargs):
                if args[-1] == f"repos/{b.REPO}/pulls/1/reviews?per_page=100":
                    return b.compact([[review]]).encode()
                raise AssertionError(args)
            def json(self,path,*,method="GET",payload=None):
                calls.append((path,method,deepcopy(payload)))
                if path=="app":return deepcopy(app)
                if path in (f"app/installations/{APP['installation_id']}",f"repos/{b.REPO}/installation"):
                    return deepcopy(install)
                if path.endswith("/access_tokens"):
                    return {"token":"synthetic-installation-token-not-real","permissions":deepcopy(b.PERMISSIONS),
                            "expires_at":b.iso(clock()+timedelta(minutes=60))}
                if path=="installation/repositories?per_page=100":
                    return {"total_count":1,"repositories":[{"id":b.REPO_ID,"full_name":b.REPO}]}
                if path==f"repos/{b.REPO}/pulls/1":
                    return deepcopy(pr)
                raise AssertionError(path)
        api=b.enroll(APP,"unused synthetic path",selection=selection,jwt=lambda *_:"synthetic-jwt-not-real-credential",
                     jwt_transport=lambda token,identity:MockTransport(token),transport=MockTransport,clock=clock)
        self.assertEqual(api.identity,APP)
        posts=[c for c in calls if c[1]=="POST"]
        self.assertEqual(posts,[(f"app/installations/{APP['installation_id']}/access_tokens","POST",
                                 {"repository_ids":[b.REPO_ID],"permissions":b.PERMISSIONS})])
        for mutate in (
            lambda v: v["selected_repositories"].append({"id":999,"full_name":"other"}),
            lambda v: v.update(installation_updated_at=b.iso(clock()-timedelta(seconds=99))),
            lambda v: v.update(observed_at=b.iso(clock()-timedelta(seconds=301))),
            lambda v: v.update(observer={"login":"other","id":1}),
        ):
            bad=deepcopy(selection); mutate(bad["receipt"]); calls.clear()
            with self.assertRaises(ValueError):
                b.enroll(APP,"unused",selection=bad,jwt=lambda *_:"synthetic-jwt-not-real-credential",
                         jwt_transport=lambda token,identity:MockTransport(token),transport=MockTransport,clock=clock)
            self.assertFalse(any(c[1]=="POST" for c in calls))
        prior_review=deepcopy(review)
        for change in ({"user":{"id":1,"login":"other"}}, {"body":"{}"}, {"state":"DISMISSED"}):
            review.clear(); review.update({**prior_review,**change})
            with self.assertRaises(ValueError):
                b.enroll(APP,"unused",selection=selection,jwt=lambda *_:"synthetic-jwt-not-real-credential",
                         jwt_transport=lambda token,identity:MockTransport(token),transport=MockTransport,clock=clock)
        review.clear(); review.update(prior_review)
        install["repository_selection"]="all"
        calls.clear()
        with self.assertRaises(ValueError):
            b.enroll(APP,"unused",selection=selection,jwt=lambda *_:"synthetic-jwt-not-real-credential",jwt_transport=lambda token,identity:MockTransport(token),transport=MockTransport,clock=clock)
        self.assertFalse(any(c[1]=="POST" for c in calls))
        install["repository_selection"]="selected"
        app["permissions"]={**b.PERMISSIONS,"administration":"write"}
        with self.assertRaises(ValueError):
            b.enroll(APP,"unused",selection=selection,jwt=lambda *_:"synthetic-jwt-not-real-credential",jwt_transport=lambda token,identity:MockTransport(token),transport=MockTransport,clock=clock)


class MetadataApiFixture:
    def __init__(self):
        self.clock=Clock()
        self.calls=[]
        self.n=0
        org={"login":b.ORG,"id":b.ORG_ID,"type":"Organization"}
        self.app={"id":APP["id"],"slug":APP["slug"],"owner":org,"permissions":deepcopy(b.PERMISSIONS)}
        self.install={"id":APP["installation_id"],"app_id":APP["id"],"app_slug":APP["slug"],
                      "target_id":b.ORG_ID,"target_type":"Organization","repository_selection":"selected",
                      "suspended_at":None,"account":org,"permissions":deepcopy(b.PERMISSIONS),
                      "updated_at":b.iso(self.clock()-timedelta(seconds=120))}
        self.grant={"token":"synthetic-metadata-token-never-real","permissions":{"metadata":"read"},
                    "expires_at":b.iso(self.clock()+timedelta(minutes=60))}
        self.repo_list={"total_count":1,"repositories":[{"id":b.REPO_ID,"full_name":b.REPO,"owner":{"id":b.ORG_ID}}]}
        self.link=None
        self.change_revision=False
        self.revoke_status=204
        self.token_request_id_missing=False
        self.revocation_request_id_missing=False
        self.revoked=False

    def meta(self,status=200,link=None):
        self.n+=1
        self.clock.advance(1)
        return {"status":status,"request_id":f"synthetic-request-{self.n}","link":link}

    def request(self,path,*,method="GET",payload=None):
        self.calls.append((path,method,deepcopy(payload)))
        if path=="app":return deepcopy(self.app),self.meta()
        if path.endswith("/access_tokens"):
            meta=self.meta(201)
            if self.token_request_id_missing:meta["request_id"]=None
            return deepcopy(self.grant),meta
        if path.startswith("app/installations/") or path==f"repos/{b.REPO}/installation":
            value=deepcopy(self.install)
            if self.change_revision and self.n>4:
                value["updated_at"]=b.iso(self.clock())
            return value,self.meta()
        raise AssertionError(path)

    def inventory(self):
        self.calls.append("inventory")
        return deepcopy(self.repo_list),self.meta(link=self.link)

    def revoke(self):
        self.calls.append("revoke")
        self.revoked=True
        meta=self.meta(self.revoke_status)
        if self.revocation_request_id_missing:meta["request_id"]=None
        return meta

    def qualify(self):
        return b.qualify_metadata_selection(APP,"unused",
            jwt=lambda *_:"synthetic-jwt-not-real",
            jwt_transport=lambda *args:self,metadata_transport=lambda *args:self,clock=self.clock)


class MetadataInventoryTest(unittest.TestCase):
    def test_actual_contract_complete_no_filter_metadata_only_and_revoke(self):
        provider=MetadataApiFixture()
        record=provider.qualify()
        self.assertEqual(record["schema"],b.INSTALLATION_METADATA_SCHEMA)
        self.assertEqual(record["source"],b.METADATA_SOURCE)
        self.assertNotIn("observer",record)
        self.assertEqual(record["required_reviewer"],{"login":b.accounts.FOUNDER_LOGIN,"id":b.accounts.FOUNDER_ID})
        evidence=record["metadata_inventory"]
        self.assertEqual(evidence["selected_repositories"],[{"id":b.REPO_ID,"full_name":b.REPO}])
        self.assertEqual(evidence["inventory_token_permissions"],{"metadata":"read"})
        self.assertIs(evidence["caller_repository_filter"],False)
        self.assertEqual(evidence["revocation_http_status"],204)
        self.assertIs(evidence["metadata_token_revoked"],True)
        self.assertEqual(evidence["installation_revision_before"],evidence["installation_revision_after"])
        self.assertEqual(provider.calls[-1],"revoke")
        self.assertEqual([x for x in provider.calls if isinstance(x,tuple) and x[1]=="POST"],
                         [(f"app/installations/{APP['installation_id']}/access_tokens","POST",
                           {"permissions":{"metadata":"read"}})])
        self.assertEqual(b.policy.digest(evidence),record["evidence_sha256"])
        proof={"receipt":record,"pr":1,"review":90}
        self.assertEqual(b.validate_selection_receipt(proof,APP,provider.install,provider.clock),record)
        # Retention is owner-private and no overwrite. No credentials in record.
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"selection.json"
            selection_cli.retain(record,path)
            self.assertEqual(json.loads(path.read_text()),record)
            self.assertEqual(path.stat().st_mode&0o777,0o600)
            with self.assertRaises(FileExistsError):
                selection_cli.retain(record,path)

    def test_unexpected_token_scope_incomplete_inventory_revision_and_revoke_fail_closed(self):
        for mutate in (
            lambda a:a.grant.update(permissions={"metadata":"read","checks":"write"}),
            lambda a:a.repo_list.update(total_count=2),
            lambda a:a.repo_list["repositories"][0].update(id=1),
            lambda a:setattr(a,"link",'<next>; rel="next"'),
            lambda a:setattr(a,"link","<ambiguous>; rel=next"),
            lambda a:setattr(a,"link",'<other>; rel="last"'),
            lambda a:setattr(a,"change_revision",True),
            lambda a:setattr(a,"revoke_status",200),
            lambda a:setattr(a,"token_request_id_missing",True),
            lambda a:setattr(a,"revocation_request_id_missing",True),
            lambda a:a.grant.update(expires_at=b.iso(a.clock()+timedelta(hours=4))),
        ):
            with self.subTest(mutation=mutate):
                api=MetadataApiFixture();mutate(api)
                with self.assertRaises(ValueError):
                    api.qualify()
                self.assertTrue(api.revoked)
        api=MetadataApiFixture();api.grant["permissions"]={"metadata":"read","checks":"write"}
        with self.assertRaises(ValueError):
            api.qualify()
        self.assertNotIn("inventory",api.calls)
        api=MetadataApiFixture();api.token_request_id_missing=True
        with self.assertRaisesRegex(ValueError,"metadata token request identity absent"):
            api.qualify()
        self.assertTrue(api.revoked)
        self.assertNotIn("inventory",api.calls)

    def test_metadata_provenance_exact_freshness_and_founder_certificate(self):
        fixture=MetadataApiFixture()
        receipt=fixture.qualify()
        proof={"receipt":receipt,"pr":1,"review":90}
        for mutate in (
            lambda a:a["metadata_inventory"].update(caller_repository_filter=True),
            lambda a:a["metadata_inventory"].update(metadata_token_revoked=False),
            lambda a:a["metadata_inventory"].update(revocation_http_status=200),
            lambda a:a["metadata_inventory"].update(installation_revision_after=b.iso(fixture.clock())),
            lambda a:a["metadata_inventory"].update(token_expires_at=b.iso(fixture.clock()-timedelta(seconds=1))),
            lambda a:a["metadata_inventory"].update(source="authenticated_owner_installation_settings"),
            lambda a:a["metadata_inventory"]["provider_request_ids"].update(revocation="synthetic-request-1"),
            lambda a:a.update(evidence_sha256="0"*64),
        ):
            changed=deepcopy(proof);mutate(changed["receipt"])
            # Even a coherently rehashed altered nested receipt fails actual
            # typed bounds, or the exact enclosing evidence mismatch.
            with self.subTest(mutation=mutate):
                with self.assertRaises(ValueError):
                    b.validate_selection_receipt(changed,APP,fixture.install,fixture.clock)
        fixture.clock.advance(301)
        with self.assertRaises(ValueError):
            b.validate_selection_receipt(proof,APP,fixture.install,fixture.clock)
        fixture=MetadataApiFixture();receipt=fixture.qualify()
        proof={"receipt":receipt,"pr":1,"review":90}
        pr=Fake().pr(1)
        fixture.clock.advance(2)
        review={"id":90,"user":{"id":b.accounts.FOUNDER_ID,"login":b.accounts.FOUNDER_LOGIN},
                "state":"COMMENTED","commit_id":pr["head"]["sha"],
                "html_url":f"https://github.com/{b.REPO}/pull/1#pullrequestreview-90",
                "submitted_at":b.iso(fixture.clock()),
                "body":b.compact({"schema":b.INSTALLATION_METADATA_ATTEST,"ticket":"WELL-571",
                    "decision":"exact_selected_newyou_only","source":b.METADATA_SOURCE,
                    "receipt_sha256":b.policy.digest(receipt)})}
        class Reader:
            def pr(self,number):return deepcopy(pr)
            def reviews(self,number):return [deepcopy(review)]
        b.authenticate_selection_receipt(Reader(),proof,receipt,fixture.clock)
        old=deepcopy(review)
        for change in (
            {"body":b.compact({"schema":b.INSTALLATION_ATTEST,"ticket":"WELL-571",
                               "decision":"exact_selected_newyou_only","receipt_sha256":b.policy.digest(receipt)})},
            {"submitted_at":receipt["metadata_inventory"]["inventory_observed_at"]},
            {"user":{"id":1,"login":"other"}}
        ):
            review.clear();review.update({**old,**change})
            with self.assertRaises(ValueError):
                b.authenticate_selection_receipt(Reader(),proof,receipt,fixture.clock)

    @patch.dict(os.environ,{},clear=True)
    def test_fixed_bearer_transport_closed_paths_payload_and_no_redirect(self):
        auth_calls=[]
        class Response:
            status=200
            headers={"X-GitHub-Request-Id":"synthetic-response"}
            def __enter__(self):return self
            def __exit__(self,*args):pass
            def read(self,n):return b'{"ok":true}'
        class Opener:
            def open(self,req,timeout):
                auth_calls.append(req)
                return Response()
        jwt=b.JwtTransport("synthetic-jwt-not-real-credential",APP,Opener())
        with patch.dict(os.environ,{"GITHUB_ACTIONS":"true"}):
            with self.assertRaisesRegex(ValueError,"forbidden in hosted workflow"):
                jwt.json("app")
        self.assertEqual(auth_calls,[])
        self.assertEqual(jwt.json("app"),{"ok":True})
        self.assertEqual(auth_calls[0].full_url,"https://api.github.com/app")
        self.assertEqual(auth_calls[0].get_header("Authorization"),"Bearer synthetic-jwt-not-real-credential")
        for path,method,payload in (
            ("https://example.invalid","GET",None),
            (f"app/installations/{APP['installation_id']}/access_tokens","POST",{}),
            (f"app/installations/{APP['installation_id']}/access_tokens","POST",
             {"permissions":{"metadata":"read","checks":"write"}}),
            ("installation/token","DELETE",None),
        ):
            with self.assertRaises(ValueError):
                jwt.request(path,method=method,payload=payload)
        self.assertEqual(len(auth_calls),1)
        self.assertIsNone(b.NoProviderRedirect().redirect_request(None,None,302,None,None,"https://example.invalid"))
        class Denied:
            def open(self,req,timeout):
                raise HTTPError(req.full_url,401,"synthetic-sensitive-error",{},BytesIO(b""))
        with self.assertRaisesRegex(ValueError,"private Bearer provider request unavailable"):
            b.JwtTransport("synthetic-jwt-not-real-credential",APP,Denied()).json("app")
        # A 201 with a readable synthetic own bearer but missing Request-ID
        # must preserve the bearer for cleanup, not leak/discard it silently.
        revoked=[]
        class Grant(Response):
            status=201
            headers={}
            def read(self,n):return b'{"token":"synthetic-issued-never-real"}'
        class GrantOpener:
            def open(self,req,timeout):return Grant()
        class Revoker:
            def __init__(self,token):
                self.token=token
            def revoke(self):
                revoked.append(self.token=="synthetic-issued-never-real")
                return {"status":204}
        jwt=b.JwtTransport("synthetic-jwt-not-real-credential",APP,GrantOpener(),Revoker)
        path=f"app/installations/{APP['installation_id']}/access_tokens"
        response,meta=jwt.request(path,method="POST",payload={"permissions":{"metadata":"read"}})
        self.assertIsNone(meta["request_id"])
        self.assertEqual(response["token"],"synthetic-issued-never-real")
        with self.assertRaisesRegex(ValueError,"issued token request identity absent"):
            jwt.json(path,method="POST",payload={"repository_ids":[b.REPO_ID],"permissions":b.PERMISSIONS})
        self.assertEqual(revoked,[True])


if __name__ == "__main__":
    unittest.main()
