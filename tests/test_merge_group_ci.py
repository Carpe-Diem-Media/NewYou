"""Pure provider/commit-contract controls. These are not native queue evidence."""
import contextlib
from collections import Counter
import copy
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools import ci_pair, exunit_ci, merge_group_ci as q, merge_group_policy as policy, newyou_attest
from tests.test_merge_group_policy import fixture, public_fixture
from tools.ci import studio_hosted_test
from tools import foundation_integrity_routing as routing

B, G1, G2, H1, H2 = (c * 40 for c in "12345")
T1, T2, S1, S2, L1, L2 = (c * 40 for c in "6789ab")
REF = f"refs/heads/gh-readonly-queue/{q.PILOT}/pr-2-inert"
UUID = "12345678-1234-1234-1234-123456789abc"
REPOSITORY = {"id": q.REPO_ID, "full_name": q.REPO}
AUTHOR = {"login": newyou_attest.AGENT_LOGIN, "id": newyou_attest.AGENT_ID}
REVIEWER = {"login": newyou_attest.FOUNDER_LOGIN, "id": newyou_attest.FOUNDER_ID}
NODES = [(G1, T1, [B, H1]), (G2, T2, [G1, H2])]
SOURCES = [(H1, S1, [B]), (H2, S2, [B])]
PATHS = ["test/new_you/merge_queue_pilot_alpha_test.exs", "test/new_you/merge_queue_pilot_beta_test.exs"]


def context(count=2):
    head, tree, parents = NODES[count - 1]
    ref = REF if count == 2 else REF.replace("pr-2", "pr-1")
    event = {"action": "checks_requested", "repository": dict(REPOSITORY),
             "merge_group": {"head_sha": head, "head_ref": ref, "base_sha": parents[0],
                             "base_ref": f"refs/heads/{q.PILOT}", "head_commit": {"id": head, "tree_id": tree}}}
    env = {"GITHUB_EVENT_NAME": "merge_group", "GITHUB_ACTIONS": "true",
           "RUNNER_ENVIRONMENT": "github-hosted",
           "GITHUB_REPOSITORY": q.REPO, "GITHUB_REPOSITORY_ID": str(q.REPO_ID),
           "GITHUB_SHA": head, "GITHUB_REF": ref, "GITHUB_RUN_ID": "99", "GITHUB_RUN_ATTEMPT": "1",
           "GITHUB_JOB": "route"}
    return event, env, (head, tree, parents)


class Provider:
    def __init__(self, count=2):
        self.event, self.env, self.checked = context(count)
        self.refs = {"heads/" + q.PILOT: B, self.env["GITHUB_REF"].removeprefix("refs/"): self.checked[0]}
        self.queue_value = {"id": "queue-1", "configuration": dict(q.CONFIG),
                            "entries": {"totalCount": count, "pageInfo": {"hasNextPage": False}, "nodes": []}}
        admin_data = fixture()
        self.certified = policy.capture(**admin_data, admin=True, actor=policy.ADMIN)
        self.rule_data = public_fixture(admin_data)
        self.prs, self.review_rows, self.commits = {}, {}, {}
        self.git_commits = {row[0]: row for row in NODES + SOURCES}
        self.changes, self.source_files = {}, {}
        self.run_record = {"id": 99, "run_attempt": 1, "event": "merge_group",
                           "head_sha": self.checked[0], "status": "in_progress", "conclusion": None,
                           "head_branch": self.env["GITHUB_REF"].removeprefix("refs/heads/"),
                           "path": ".github/workflows/foundation-integrity.yml", "workflow_id": 33,
                           "check_suite_id": 44, "created_at": "2026-12-30T10:00:59Z",
                           "repository": dict(REPOSITORY), "head_repository": dict(REPOSITORY),
                           "run_started_at": "2026-12-30T10:01:00Z"}
        self.run_listing = {"total_count": 1, "workflow_runs": [dict(self.run_record)]}
        self.active_job_rows = {"total_count": 1, "jobs": [{
            "id": 300, "name": q.ROUTE_JOB, "run_id": 99, "run_attempt": 1, "head_sha": self.checked[0],
            "status": "in_progress", "conclusion": None, "started_at": "2026-12-30T10:01:01Z",
            "completed_at": None, "runner_group_name": "GitHub Actions", "runner_name": "assigned hosted runner",
            "labels": ["ubuntu-latest"]}]}
        self.active_check = {"id": 300, "name": q.ROUTE_JOB, "head_sha": self.checked[0],
                             "status": "in_progress", "conclusion": None,
                             "started_at": "2026-12-30T10:01:01Z", "completed_at": None,
                             "app": {"id": 15368}, "check_suite": {"id": 44}}
        for i, (candidate, tree, (base, head)) in enumerate(NODES[:count]):
            number, path, blob = i + 1, PATHS[i], (L1, L2)[i]
            source_ref, source_tree = f"pilot-source-{number}", SOURCES[i][1]
            entry_id = f"entry-{number}"
            self.refs.update({f"heads/{source_ref}": head, f"pull/{number}/head": head})
            self.prs[number] = {"number": number, "state": "open", "draft": False, "merged": False,
                                "title": "Pilot inert test", "body": "Explicit TEST-only review scope", "labels": [],
                                "changed_files": 1,
                                "head": {"sha": head, "ref": source_ref, "repo": dict(REPOSITORY)},
                                "base": {"sha": B, "ref": q.PILOT, "repo": dict(REPOSITORY)},
                                "user": dict(AUTHOR)}
            self.queue_value["entries"]["nodes"].append({
                "id": entry_id, "position": number, "state": "AWAITING_CHECKS",
                "baseCommit": {"oid": base}, "headCommit": {"oid": candidate},
                "pullRequest": {"number": number, "isDraft": False, "isInMergeQueue": True,
                                "reviewDecision": "APPROVED", "headRefOid": head,
                                "headRefName": source_ref, "baseRefName": q.PILOT,
                                "mergeQueueEntry": {"id": entry_id}},
            })
            self.commits[head] = {"sha": head, "committer": dict(AUTHOR),
                                  "commit": {"tree": {"sha": source_tree},
                                             "verification": {"verified": True, "reason": "valid"}}}
            scope_record = {"schema": q.SCOPE, "ticket": "WELL-571", "plane_decision": UUID,
                            "decision": "eligible", "local_required": False, "manual_required": False,
                            "rights_required": False, "hold": False, "pr": number, "head": head,
                            "base_ref": q.PILOT, "path": path, "blob": blob, "policy": copy.deepcopy(self.certified)}
            self.review_rows[number] = [
                self.review(number, head, 10 * number, "COMMENTED", json.dumps(scope_record)),
                self.review(number, head, 10 * number + 1, "APPROVED", "scoped pilot approval"),
            ]
            self.changes[candidate] = (path, blob)
            self.source_files[number] = [{"filename": path, "status": "added", "sha": blob}]

    @staticmethod
    def review(number, head, rid, state, body):
        return {"id": rid, "user": dict(REVIEWER), "state": state, "commit_id": head, "body": body,
                "submitted_at": f"2026-12-30T10:00:{rid:02d}Z",
                "html_url": f"https://github.com/{q.REPO}/pull/{number}#pullrequestreview-{rid}"}

    def rules(self, queue_id):
        return policy.capture(**{**self.rule_data, "queue_id": queue_id})

    def ref(self, ref):
        return self.refs[ref]

    def queue(self):
        return self.queue_value

    def pr(self, number):
        return self.prs[number]

    def reviews(self, number):
        return self.review_rows[number]

    def commit(self, sha):
        return self.commits[sha]

    def files(self, number):
        return self.source_files[number]

    def run(self, ident):
        return self.run_record

    def runs(self, group):
        return self.run_listing

    def active_jobs(self, run, attempt):
        return self.active_job_rows

    def active_job_check(self, ident):
        return self.active_check

    def read_commit(self, sha):
        return self.git_commits[sha]

    def change(self, node):
        return self.changes[node["candidate"]]

    def bind(self):
        return q.bind(self.event, self.env, self.checked, self, self.read_commit, self.change)

    def recheck(self, binding):
        return q.recheck(binding, self, self.read_commit, self.change)

    def land_first(self):
        self.refs["heads/" + q.PILOT] = G1
        self.prs[1].update(state="closed", merged=True, merge_commit_sha=G1)
        self.queue_value["entries"]["nodes"].pop(0)
        self.queue_value["entries"]["totalCount"] = 1
        self.queue_value["entries"]["nodes"][0]["position"] = 1


class MergeGroupContractTest(unittest.TestCase):
    def test_queued_aggregate_requires_authentic_exact_active_attempt_job(self):
        provider = Provider()
        identity = q.event_identity(provider.event, provider.env, provider.checked)
        provider.run_record["status"] = "queued"
        # Independent run/list status can straddle a real executing job.
        self.assertEqual(q.run_context(identity, provider, required_job=q.ROUTE_JOB),
                         q.provider_time(provider.run_record["run_started_at"]))
        provider.run_listing["workflow_runs"][0]["status"] = "queued"
        self.assertEqual(q.run_context(identity, provider),
                         q.provider_time(provider.run_record["run_started_at"]))
        self.assertEqual(provider.bind()["sha"], provider.checked[0])
        cases = (
            lambda v: v.active_job_rows.update(total_count=0, jobs=[]),
            lambda v: v.active_job_rows.update(total_count=2),
            lambda v: v.active_job_rows["jobs"][0].update(name="other job"),
            lambda v: v.active_job_rows["jobs"][0].update(run_id=98),
            lambda v: v.active_job_rows["jobs"][0].update(run_attempt=2),
            lambda v: v.active_job_rows["jobs"][0].update(run_attempt=True),
            lambda v: v.active_job_rows["jobs"][0].update(head_sha=H1),
            lambda v: v.active_job_rows["jobs"][0].update(status="queued"),
            lambda v: v.active_job_rows["jobs"][0].update(status="completed", conclusion="success"),
            lambda v: v.active_job_rows["jobs"][0].update(runner_name=""),
            lambda v: v.active_job_rows["jobs"][0].update(labels=["self-hosted"]),
            lambda v: v.active_check.update(id=301),
            lambda v: v.active_check.update(head_sha=H2),
            lambda v: v.active_check.update(status="completed", conclusion="success"),
            lambda v: v.active_check.update(app={"id": 9999}),
            lambda v: v.active_check.update(app=None),
            lambda v: v.run_record.update(head_branch="main"),
            lambda v: v.run_record.update(event="pull_request"),
            lambda v: v.active_check.update(check_suite={"id": 45}),
            lambda v: v.active_check.update(started_at="2026-12-30T10:00:00Z"),
            lambda v: v.run_record.update(status="completed", conclusion="success"),
            lambda v: v.run_listing["workflow_runs"][0].update(status="completed", conclusion="success"),
            lambda v: v.run_listing["workflow_runs"][0].update(run_attempt=2),
        )
        for mutate in cases:
            v = Provider()
            v.run_record["status"] = "queued"
            mutate(v)
            with self.subTest(mutate=mutate), self.assertRaises(ValueError):
                q.run_context(identity, v, required_job=q.ROUTE_JOB)
        v = Provider(); v.run_record["status"] = "queued"
        with patch.object(v, "active_jobs", side_effect=ValueError("provider unavailable")):
            with self.assertRaisesRegex(ValueError, "provider unavailable"):
                q.run_context(identity, v, required_job=q.ROUTE_JOB)
        # The pure contract never treats queued alone as active.
        with self.assertRaisesRegex(ValueError, "authenticated assigned job"):
            q.verify_active_phase(v.run_record)

    def test_real_event_identity_and_cumulative_provider_order(self):
        for count in (1, 2):
            provider = Provider(count)
            binding = provider.bind()
            self.assertEqual(binding["kind"], q.KIND)
            self.assertEqual(binding["sha"], provider.checked[0])
            self.assertEqual(binding["head"], provider.checked[0])  # Actions head, not member head.
            self.assertNotIn("pr", binding)
            self.assertEqual(binding["base"], B)
            self.assertEqual(binding["policy"], provider.certified)
            self.assertTrue(all(len(m["scope_sha256"]) == 64 for m in binding["entries"]))
            self.assertEqual([m["pr"] for m in binding["entries"]], list(range(1, count + 1)))
            self.assertEqual([m["source_head"] for m in binding["entries"]], [H1, H2][:count])
            self.assertEqual(binding["event_base"], B if count == 1 else G1)
            self.assertEqual(provider.recheck(binding)["landed_prefix"], [])
            self.assertEqual(q.pinned(provider.event, provider.env, provider.checked, json.dumps(binding)), binding)

    def test_only_verified_landed_prefix_can_advance_base(self):
        provider = Provider()
        binding = provider.bind()
        provider.land_first()
        receipt = provider.recheck(binding)
        self.assertEqual(receipt["current_base"], G1)
        self.assertEqual(receipt["landed_prefix"], [G1])
        self.assertEqual(receipt["binding"], binding)
        provider.source_files[1].append({"filename": PATHS[1], "status": "added", "sha": L2})
        with self.assertRaisesRegex(ValueError, "source PR"):
            provider.recheck(binding)
        provider.source_files[1].pop()
        provider.prs[1]["merge_commit_sha"] = "f" * 40
        with self.assertRaisesRegex(ValueError, "actually merged"):
            provider.recheck(binding)

    def test_unknown_target_forged_or_changed_event_fails_closed(self):
        provider = Provider()
        cases = [
            ({"action": "destroyed"}, {}),
            ({"pull_request": {}}, {}),
            ({}, {"GITHUB_EVENT_NAME": "push"}),
            ({}, {"GITHUB_ACTIONS": "false"}),
            ({}, {"RUNNER_ENVIRONMENT": "self-hosted"}),
            ({}, {"GITHUB_SHA": H2}),
            ({}, {"GITHUB_REF": "refs/heads/main"}),
            ({}, {"GITHUB_REPOSITORY_ID": "1"}),
        ]
        for payload, env in cases:
            with self.subTest(payload=payload, env=env), self.assertRaises(ValueError):
                q.event_identity({**provider.event, **payload}, {**provider.env, **env}, provider.checked)
        for field, value in (("head_sha", H2), ("base_sha", B), ("base_ref", "refs/heads/main"),
                             ("head_commit", {"id": G2, "tree_id": S2})):
            bad = copy.deepcopy(provider.event)
            bad["merge_group"][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                q.event_identity(bad, provider.env, provider.checked)
        with self.assertRaisesRegex(ValueError, "two-parent"):
            q.event_identity(provider.event, provider.env, (G2, T2, [G1]))

    def test_queue_membership_churn_source_review_scope_and_configuration_fail(self):
        cases = {
            "removed": lambda p: p.queue_value["entries"]["nodes"].pop(0),
            "wrong-base": lambda p: p.queue_value["entries"]["nodes"][1]["baseCommit"].update(oid=B),
            "wrong-group": lambda p: p.queue_value["entries"]["nodes"][1]["headCommit"].update(oid=H2),
            "queued": lambda p: p.queue_value["entries"]["nodes"][1].update(state="QUEUED"),
            "failed": lambda p: p.queue_value["entries"]["nodes"][1].update(state="UNMERGEABLE"),
            "locked": lambda p: p.queue_value["entries"]["nodes"][1].update(state="LOCKED"),
            "wrong-head": lambda p: p.queue_value["entries"]["nodes"][1]["pullRequest"].update(headRefOid=H1),
            "draft": lambda p: p.prs[2].update(draft=True),
            "dnm": lambda p: p.prs[2].update(title="DO NOT MERGE"),
            "source-moved": lambda p: p.refs.update({"heads/pilot-source-2": H1}),
            "group-moved": lambda p: p.refs.update({REF.removeprefix("refs/"): G1}),
            "not-signed": lambda p: p.commits[H2]["commit"]["verification"].update(verified=False),
            "wrong-approval": lambda p: p.review_rows[2][-1].update(commit_id=H1),
            "scope-held": lambda p: p.review_rows[2][0].update(
                body=json.dumps({**json.loads(p.review_rows[2][0]["body"]), "local_required": True})),
            "scope-withdrawn": lambda p: p.review_rows[2].append(
                p.review(2, H2, 22, "COMMENTED", '{"schema":"newyou-merge-queue-pilot-scope/v1"}')),
            "old-scope-schema": lambda p: p.review_rows[2][0].update(
                body=json.dumps({**json.loads(p.review_rows[2][0]["body"]), "schema": "newyou-merge-queue-pilot-scope/v1"})),
            "scope-body-edited-same-review-id": lambda p: p.review_rows[2][0].update(
                body=json.dumps({**json.loads(p.review_rows[2][0]["body"]),
                                 "plane_decision": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"})),
            "same-config-new-provider-revision": lambda p: p.rule_data["pilot_rule"].update(
                updated_at="2026-12-30T07:00:00.169Z"),
            "visible-bypass-contradicts-witness": lambda p: p.rule_data["main_rule"].update(
                bypass_actors=[{"actor_id": 1}]),
            "config": lambda p: p.queue_value["configuration"].update(mergingStrategy="HEADGREEN"),
            "paginated": lambda p: p.queue_value["entries"]["pageInfo"].update(hasNextPage=True),
            "unknown-path": lambda p: p.changes.update({G2: ("lib/new_you/runtime.ex", L2)}),
            "source-contains-already-integrated-file": lambda p: p.source_files[2].append(
                {"filename": PATHS[0], "status": "added", "sha": L1}),
            "source-listed-count": lambda p: p.prs[2].update(changed_files=2),
            "source-missing": lambda p: p.source_files[2].clear(),
            "source-different-blob": lambda p: p.source_files[2][0].update(sha=L1),
            "source-not-added": lambda p: p.source_files[2][0].update(status="modified"),
            "source-rename": lambda p: p.source_files[2][0].update(previous_filename=PATHS[0]),
            "wrong-run": lambda p: p.run_record.update(run_attempt=2),
            "superseded-run": lambda p: p.run_listing.update(
                total_count=2, workflow_runs=[{**p.run_record, "id": 100}, p.run_record]),
            "missing-listing": lambda p: p.run_listing.update(total_count=2),
            "late-approval": lambda p: (p.run_record.update(run_started_at="2026-12-30T10:00:20Z"),
                                        p.run_listing["workflow_runs"][0].update(run_started_at="2026-12-30T10:00:20Z")),
            "intervening-hold-even-if-reapproved": lambda p: p.review_rows[2].extend([
                p.review(2, H2, 22, "CHANGES_REQUESTED", "Hold"),
                p.review(2, H2, 23, "APPROVED", "Old scope cannot be reused")]),
        }
        for name, mutate in cases.items():
            with self.subTest(name=name):
                provider = Provider()
                binding = provider.bind()
                mutate(provider)
                with self.assertRaises((ValueError, KeyError)):
                    provider.recheck(binding)

    def test_binding_cannot_be_reused_for_another_attempt_or_fake_pr(self):
        provider = Provider()
        binding = provider.bind()
        for changed in (dict(binding, kind="integration-pair-v1"),
                        dict(binding, pr=2), dict(binding, attempt=2), dict(binding, head=H2)):
            with self.assertRaises(ValueError):
                q.pinned(provider.event, provider.env, provider.checked, json.dumps(changed))
        with self.assertRaises(ValueError):
            q.pinned(provider.event, dict(provider.env, GITHUB_RUN_ATTEMPT="2"),
                     provider.checked, json.dumps(binding))

    def test_legacy_v2_native_context_cannot_authorize_new_hosted_group(self):
        from tests.test_merge_group_broker_contract import APP
        provider = Provider()
        v2 = provider.bind()
        env = {**provider.env, "CI_PAIR": json.dumps(v2),
               "NEWYOU_QUEUE_AUTHORITY_APP": json.dumps(APP)}
        with patch.dict(os.environ, env, clear=True), patch.object(ci_pair, "event", return_value=provider.event), \
                patch.object(ci_pair, "checkout", return_value=provider.checked):
            with self.assertRaises(ValueError):
                ci_pair.bound_checkout()
        self.assertFalse(ci_pair.group_hosted_context(env))
        self.assertFalse(ci_pair.group_hosted_context(dict(env, GITHUB_EVENT_NAME="push")))

    def test_provider_rule_readback_returns_only_visible_observation_and_fails_closed(self):
        api = q.GitHub()
        data = public_fixture()
        def response(path):
            endpoints = {
                f"repos/{q.REPO}": "repo",
                f"repos/{q.REPO}/branches/main": "main_branch",
                f"repos/{q.REPO}/rules/branches/main": "main_effective",
                f"repos/{q.REPO}/rulesets/24191860?includes_parents=true": "main_rule",
                f"repos/{q.REPO}/branches/{q.PILOT}": "pilot_branch",
                f"repos/{q.REPO}/rules/branches/{q.PILOT}": "pilot_effective",
                f"repos/{q.REPO}/rulesets/123?includes_parents=true": "pilot_rule",
            }
            if path in endpoints:
                return data[endpoints[path]]
            raise AssertionError(path)
        with patch.object(api, "fresh", side_effect=response), patch.object(api, "ref", return_value=B), \
                patch.object(q.subprocess, "check_output", return_value=newyou_attest.CODEOWNERS):
            observed = api.rules("queue-1")
            self.assertEqual(observed, policy.capture(**data))
            self.assertNotIn("admin", observed)
            self.assertNotIn("bypass_actors", observed["pilot"])
            for key, value in (("bypass_actors", [{"actor_id": 1}]), ("current_user_can_bypass", "always")):
                data["pilot_rule"][key] = value
                with self.assertRaisesRegex(ValueError, "contradictory"):
                    api.rules("queue-1")
                del data["pilot_rule"][key]
            for kind, value in (("pilot", 2), ("main", 1)):
                if kind == "pilot":
                    data["pilot_rule"]["rules"][-1]["parameters"]["max_entries_to_merge"] = value
                    with self.assertRaisesRegex(ValueError, "effective protection parameters"):
                        api.rules("queue-1")
                    data["pilot_rule"]["rules"][-1]["parameters"]["max_entries_to_merge"] = 1
                else:
                    data["main_rule"]["rules"][1]["parameters"]["required_status_checks"][0]["integration_id"] = value
                    with self.assertRaisesRegex(ValueError, "effective protection parameters"):
                        api.rules("queue-1")
                    del data["main_rule"]["rules"][1]["parameters"]["required_status_checks"][0]["integration_id"]
            data["pilot_effective"].append({"type": "creation", "ruleset_id": 123,
                 "ruleset_source": q.REPO, "ruleset_source_type": "Repository"})
            with self.assertRaisesRegex(ValueError, "unexpected exact protection set"):
                api.rules("queue-1")

    def test_v2_scope_must_be_current_shared_and_authentically_admin_certified(self):
        for mutation in (
            lambda r: r.pop("policy"),
            lambda r: r["policy"]["admin"].update(id=1),
            lambda r: r["policy"]["pilot"].update(bypass_actors=[{"actor_id": 99}]),
            lambda r: r["policy"]["pilot"].update(effective_sha256="f"*64),
        ):
            provider = Provider()
            stale = json.loads(provider.review_rows[2][0]["body"])
            mutation(stale)
            provider.review_rows[2][0]["body"] = json.dumps(stale)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                provider.bind()
        provider = Provider()
        binding = provider.bind()
        old = {**binding, "kind": "merge-group-pair-v1"}
        with self.assertRaises(ValueError):
            q.validate_binding(old)

    def test_final_live_policy_read_cannot_reuse_earlier_public_revision(self):
        provider = Provider()
        binding = provider.bind()
        public = provider.rules("queue-1")
        drift = copy.deepcopy(provider.rule_data)
        drift["pilot_rule"]["updated_at"] = "2026-12-30T07:00:00.169Z"
        with patch.object(provider, "rules", side_effect=[public, policy.capture(**drift)]):
            with self.assertRaisesRegex(ValueError, "stale"):
                provider.recheck(binding)

    def test_native_pilot_requires_each_exact_source_blob_and_registered_identity(self):
        binding = Provider().bind()
        files = {PATHS[0]: L1, PATHS[1]: L2}
        identities = Counter({(PATHS[0], "Module1", "test one"): 1,
                              (PATHS[1], "Module2", "test two"): 1})
        exunit_ci.require_pilot_inventory(binding, files, identities)
        exunit_ci.require_pilot_inventory({"kind": "integration-pair-v1"}, {}, Counter())
        for changed_files, changed_ids in (
            ({PATHS[0]: L1}, identities),
            ({PATHS[0]: L1, PATHS[1]: L1}, identities),
            (files, Counter({(PATHS[0], "Module1", "test one"): 1})),
            (files, Counter({(PATHS[0], "Module1", "test one"): 1,
                             (PATHS[1], "Module2", "test two"): 0})),
        ):
            with self.subTest(files=changed_files, identities=changed_ids), self.assertRaisesRegex(
                    ValueError, "native pilot member missing"):
                exunit_ci.require_pilot_inventory(binding, changed_files, changed_ids)
        # The actual required discovery and execution verifier both call the helper.
        import inspect
        self.assertIn("require_pilot_inventory(meta, files, declared)", inspect.getsource(exunit_ci.plan))
        self.assertIn('require_pilot_inventory(binding, manifest["files"], expected)', inspect.getsource(exunit_ci.verify))
        self.assertIn('require_pilot_inventory(binding, manifest["files"], union)', inspect.getsource(exunit_ci.verify))

    def test_live_graphql_queue_seconds_and_rest_minutes_are_distinct(self):
        self.assertEqual(q.CONFIG["minimumEntriesToMergeWaitTime"], 60)
        self.assertEqual(q.CONFIG["checkResponseTimeout"], 2700)
        self.assertEqual(q.REST_CONFIG["min_entries_to_merge_wait_minutes"], 1)
        self.assertEqual(q.REST_CONFIG["check_response_timeout_minutes"], 45)
        provider = Provider()
        binding = provider.bind()
        for field, wrong in (("minimumEntriesToMergeWaitTime", 1), ("checkResponseTimeout", 45)):
            with self.subTest(field=field):
                original = provider.queue_value["configuration"][field]
                provider.queue_value["configuration"][field] = wrong
                with self.assertRaisesRegex(ValueError, "queue configuration"):
                    provider.recheck(binding)
                provider.queue_value["configuration"][field] = original

    def test_graphql_must_positively_show_main_queue_absent(self):
        api = q.GitHub()
        queue = Provider().queue_value
        repo = {"databaseId": q.REPO_ID, "nameWithOwner": q.REPO, "mainQueue": None,
                "mergeQueue": queue}
        with patch.object(api, "api", return_value={"data": {"repository": repo}}):
            self.assertEqual(api.queue(), queue)
            repo["mainQueue"] = {"id": "forbidden"}
            with self.assertRaisesRegex(ValueError, "main queue is active"):
                api.queue()
            del repo["mainQueue"]
            with self.assertRaisesRegex(ValueError, "main queue is active"):
                api.queue()

    def test_required_application_jobs_use_actual_fixed_github_hosted_selection(self):
        binding = Provider().bind()
        names = sorted({*exunit_ci.PAYSTACK_JOBS.values(), exunit_ci.WORKLOAD_JOB, exunit_ci.STUDIO_JOB,
                        "Discover application tests", "Static application checks",
                        "DEV environment exclusion", "PROD environment exclusion",
                        *(f"Test shard {n}" for n in range(1, exunit_ci.SHARDS + 1))})
        stamp = "2026-12-30T12:00:00Z"
        jobs = [{"id": i+1, "name": exunit_ci.CAPACITY + name, "conclusion": "success",
                 "run_id": binding["run"], "run_attempt": binding["attempt"], "head_sha": G2,
                 "runner_group_name": "GitHub Actions", "runner_name": "runner",
                 "labels": ["ubuntu-latest"], "started_at": stamp, "completed_at": stamp}
                for i, name in enumerate(names)]
        with patch.object(exunit_ci, "github", return_value={"jobs": jobs}), patch("time.sleep"):
            self.assertEqual(len(exunit_ci.exact_attempt_jobs("api", binding)), len(jobs))
            jobs[0]["runner_group_name"] = "User runner"
            with self.assertRaisesRegex(ValueError, "runner_group_name"):
                exunit_ci.exact_attempt_jobs("api", binding)
            jobs[0]["runner_group_name"] = "GitHub Actions"
            jobs[0]["labels"] = ["self-hosted"]
            with self.assertRaisesRegex(ValueError, "labels"):
                exunit_ci.exact_attempt_jobs("api", binding)
            jobs[0]["labels"] = ["ubuntu-latest"]
            del jobs[0]["labels"]
            with self.assertRaisesRegex(ValueError, "incomplete exact-attempt job metadata"):
                exunit_ci.exact_attempt_jobs("api", binding)

    def test_artifact_origin_uses_actual_group_sha_not_member_head(self):
        provider = Provider()
        binding = provider.bind()
        stamp = "2026-12-30T12:00:00Z"
        job = {"conclusion": "success", "run_id": 99, "run_attempt": 1, "head_sha": G2,
               "runner_name": "runner", "runner_group_name": "GitHub Actions", "labels": ["ubuntu-latest"],
               "started_at": stamp, "completed_at": stamp}
        artifact = {"workflow_run": {"id": 99, "head_sha": G2, "repository_id": q.REPO_ID,
                                    "head_repository_id": q.REPO_ID}, "created_at": stamp, "expired": False}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "proof"
            path.mkdir()
            (path / "job.json").write_text(json.dumps({**binding, "runner": "runner"}))
            env = {"GITHUB_REPOSITORY_ID": str(q.REPO_ID), "CI_HEAD_REPOSITORY": str(q.REPO_ID)}
            with patch.dict(os.environ, env, clear=True):
                exunit_ci.verified_job(Path(tmp), {"Application CI / test": job},
                                     {"proof": artifact}, "test", "proof", binding)
                bad = copy.deepcopy(artifact)
                bad["workflow_run"]["head_sha"] = H2
                with self.assertRaisesRegex(ValueError, "origin"):
                    exunit_ci.verified_job(Path(tmp), {"Application CI / test": job},
                                         {"proof": bad}, "test", "proof", binding)


class MergeGroupGitRangeTest(unittest.TestCase):
    def test_cumulative_range_uses_actual_ancestry_and_rejects_unknown_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            old = os.getcwd()
            try:
                os.chdir(tmp)
                def git(*args):
                    return subprocess.check_output(["git", *args], text=True, stderr=subprocess.DEVNULL).strip()
                git("init")
                git("config", "user.email", "pilot@invalid.test")
                git("config", "user.name", "Synthetic fixture")
                git("config", "commit.gpgsign", "false")
                git("config", "core.hooksPath", "/dev/null")
                Path("README.md").write_text("base")
                git("add", ".")
                git("commit", "-m", "base")
                base = git("rev-parse", "HEAD")
                Path(PATHS[0]).parent.mkdir(parents=True)
                Path(PATHS[0]).write_text("inert test one")
                git("add", ".")
                git("commit", "-m", "one")
                first = git("rev-parse", "HEAD")
                Path(PATHS[1]).write_text("inert test two")
                git("add", ".")
                git("commit", "-m", "two")
                second = git("rev-parse", "HEAD")
                self.assertEqual(set(routing._changed_paths("merge_group", base, second, tmp)), set(PATHS))
                self.assertEqual(routing.classify_event("merge_group", base, second, tmp),
                                 {"application_changes": True})
                node = {"base": first, "candidate": second, "source_head": second}
                self.assertEqual(q.pilot_change(node)[0], PATHS[1])
                with self.assertRaises(ValueError):
                    q.pilot_change(dict(node, base=base))
                with self.assertRaises(routing.RoutingError):
                    routing.classify_event("merge_group", second, first, tmp)
                with self.assertRaises(routing.RoutingError):
                    routing.classify_event("merge_group", base, second, tmp, pr_number=2)
                Path("unclassified-pilot.binary").write_text("not routed")
                git("add", ".")
                git("commit", "-m", "unknown")
                with self.assertRaises(routing.RoutingError):
                    routing.classify_event("merge_group", base, git("rev-parse", "HEAD"), tmp)
            finally:
                os.chdir(old)


if __name__ == "__main__":
    unittest.main()
