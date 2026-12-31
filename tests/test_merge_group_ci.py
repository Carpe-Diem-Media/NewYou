"""Pure provider/commit-contract controls. These are not native queue evidence."""
import contextlib
import copy
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools import ci_pair, exunit_ci, merge_group_ci as q, newyou_attest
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
           "GITHUB_REPOSITORY": q.REPO, "GITHUB_REPOSITORY_ID": str(q.REPO_ID),
           "GITHUB_SHA": head, "GITHUB_REF": ref, "GITHUB_RUN_ID": "99", "GITHUB_RUN_ATTEMPT": "1"}
    return event, env, (head, tree, parents)


class Provider:
    def __init__(self, count=2):
        self.event, self.env, self.checked = context(count)
        self.refs = {"heads/" + q.PILOT: B, self.env["GITHUB_REF"].removeprefix("refs/"): self.checked[0]}
        self.queue_value = {"id": "queue-1", "configuration": dict(q.CONFIG),
                            "entries": {"totalCount": count, "pageInfo": {"hasNextPage": False}, "nodes": []}}
        self.prs, self.review_rows, self.commits = {}, {}, {}
        self.git_commits = {row[0]: row for row in NODES + SOURCES}
        self.changes = {}
        for i, (candidate, tree, (base, head)) in enumerate(NODES[:count]):
            number, path, blob = i + 1, PATHS[i], (L1, L2)[i]
            source_ref, source_tree = f"pilot-source-{number}", SOURCES[i][1]
            entry_id = f"entry-{number}"
            self.refs.update({f"heads/{source_ref}": head, f"pull/{number}/head": head})
            self.prs[number] = {"number": number, "state": "open", "draft": False, "merged": False,
                                "title": "Pilot inert test", "body": "Explicit TEST-only review scope", "labels": [],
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
                            "base_ref": q.PILOT, "path": path, "blob": blob}
            self.review_rows[number] = [
                self.review(number, head, 10 * number, "COMMENTED", json.dumps(scope_record)),
                self.review(number, head, 10 * number + 1, "APPROVED", "scoped pilot approval"),
            ]
            self.changes[candidate] = (path, blob)

    @staticmethod
    def review(number, head, rid, state, body):
        return {"id": rid, "user": dict(REVIEWER), "state": state, "commit_id": head, "body": body,
                "submitted_at": f"2026-12-30T10:00:{rid:02d}Z",
                "html_url": f"https://github.com/{q.REPO}/pull/{number}#pullrequestreview-{rid}"}

    def rules(self):
        pass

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
    def test_real_event_identity_and_cumulative_provider_order(self):
        for count in (1, 2):
            provider = Provider(count)
            binding = provider.bind()
            self.assertEqual(binding["kind"], q.KIND)
            self.assertEqual(binding["sha"], provider.checked[0])
            self.assertEqual(binding["head"], provider.checked[0])  # Actions head, not member head.
            self.assertNotIn("pr", binding)
            self.assertEqual(binding["base"], B)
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
        provider.prs[1]["merge_commit_sha"] = "f" * 40
        with self.assertRaisesRegex(ValueError, "actually merged"):
            provider.recheck(binding)

    def test_unknown_target_forged_or_changed_event_fails_closed(self):
        provider = Provider()
        cases = [
            ({"action": "destroyed"}, {}),
            ({"pull_request": {}}, {}),
            ({}, {"GITHUB_EVENT_NAME": "push"}),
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
            "config": lambda p: p.queue_value["configuration"].update(mergingStrategy="HEADGREEN"),
            "paginated": lambda p: p.queue_value["entries"]["pageInfo"].update(hasNextPage=True),
            "unknown-path": lambda p: p.changes.update({G2: ("lib/new_you/runtime.ex", L2)}),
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

    def test_actual_ci_pair_entrypoint_routes_group_without_faking_pr(self):
        provider = Provider()
        binding = provider.bind()
        with patch.dict(os.environ, provider.env, clear=True), patch.object(ci_pair, "event", return_value=provider.event), \
                patch.object(ci_pair, "checkout", return_value=provider.checked), \
                patch.object(q, "GitHub", return_value=provider), patch.object(q, "bind", return_value=binding) as bind, \
                patch("sys.argv", ["ci_pair", "bind"]), contextlib.redirect_stdout(io.StringIO()) as output:
            ci_pair.main()
            bind.assert_called_once()
            self.assertIn("pair=", output.getvalue())
            self.assertIn("head=" + G2, output.getvalue())
        env = {**provider.env, "CI_PAIR": json.dumps(binding)}
        with patch.dict(os.environ, env, clear=True), patch.object(ci_pair, "event", return_value=provider.event), \
                patch.object(ci_pair, "checkout", return_value=provider.checked):
            self.assertEqual(ci_pair.bound_checkout(), binding)
        self.assertTrue(ci_pair.group_hosted_context(env))
        self.assertFalse(ci_pair.group_hosted_context(dict(env, GITHUB_SHA=H2)))
        self.assertFalse(ci_pair.group_hosted_context(dict(env, GITHUB_EVENT_NAME="push")))
        studio_env = dict(env, RUNNER_ENVIRONMENT="github-hosted", GITHUB_JOB="studio", MIX_ENV="test",
                          TEST_DATABASE_HOST="127.0.0.1", TEST_DATABASE_PORT=str(exunit_ci.STUDIO_PORT),
                          TEST_DATABASE_USERNAME="new_you_test", TEST_DATABASE_NAME="new_you_test")
        self.assertEqual(studio_hosted_test.hosted_context(studio_env), "99:1")
        with self.assertRaises(ValueError):
            studio_hosted_test.hosted_context(dict(studio_env, CI_PAIR="{}"))

    def test_queue_receipt_cli_emits_distinct_verified_group_not_pr_receipt(self):
        provider = Provider()
        binding = provider.bind()
        expected = provider.recheck(binding)
        env = {**provider.env, "CI_PAIR": json.dumps(binding)}
        with patch.dict(os.environ, env, clear=True), patch.object(ci_pair, "event", return_value=provider.event), \
                patch.object(ci_pair, "checkout", return_value=provider.checked), \
                patch.object(q, "GitHub", return_value=provider), patch.object(q, "recheck", return_value=expected) as verify, \
                patch("sys.argv", ["ci_pair", "queue-receipt"]), contextlib.redirect_stdout(io.StringIO()) as output:
            ci_pair.main()
            verify.assert_called_once_with(binding, provider)
            self.assertEqual(json.loads(output.getvalue()), expected)

    def test_provider_rule_readback_requires_exact_bypass_free_protected_pilot(self):
        api = q.GitHub()
        rid = 123
        pull = {"allowed_merge_methods": ["merge"], "required_approving_review_count": 1,
                "require_code_owner_review": True, "dismiss_stale_reviews_on_push": True,
                "require_last_push_approval": True, "required_review_thread_resolution": True}
        rules = [{"type": "pull_request", "parameters": pull},
                 {"type": "required_status_checks", "parameters": {
                     "strict_required_status_checks_policy": False,
                     "required_status_checks": [{"context": "Foundation Integrity", "integration_id": 15368}]}},
                 {"type": "non_fast_forward"}, {"type": "deletion"},
                 {"type": "merge_queue", "parameters": dict(q.REST_CONFIG)}]
        configured = {"id": rid, "source": q.REPO, "source_type": "Repository", "target": "branch",
                      "enforcement": "active", "bypass_actors": [], "current_user_can_bypass": "never",
                      "conditions": {"ref_name": {"include": [f"refs/heads/{q.PILOT}"], "exclude": []}},
                      "rules": rules}
        effective = [{**row, "ruleset_id": rid, "ruleset_source": q.REPO,
                      "ruleset_source_type": "Repository"} for row in rules]
        def response(path):
            if "/rules/branches/" in path:
                return effective
            if f"/rulesets/{rid}" in path:
                return configured
            if "/git/ref/" in path:
                return {"ref": "refs/heads/" + q.PILOT, "object": {"type": "commit", "sha": B}}
            raise AssertionError(path)
        with patch.object(api, "api", side_effect=response), \
                patch.object(q.subprocess, "check_output", return_value=newyou_attest.CODEOWNERS):
            api.rules()
            configured["bypass_actors"] = [{"actor_id": 1}]
            with self.assertRaisesRegex(ValueError, "bypass-free"):
                api.rules()
            configured["bypass_actors"] = []
            configured["current_user_can_bypass"] = "always"
            with self.assertRaisesRegex(ValueError, "bypass-free"):
                api.rules()
            configured["current_user_can_bypass"] = "never"
            rules[-1]["parameters"]["max_entries_to_merge"] = 2
            with self.assertRaisesRegex(ValueError, "REST native queue configuration"):
                api.rules()
            rules[-1]["parameters"]["max_entries_to_merge"] = 1
            rules[1]["parameters"]["required_status_checks"][0]["integration_id"] = 1
            with self.assertRaisesRegex(ValueError, "producer"):
                api.rules()

    def test_artifact_origin_uses_actual_group_sha_not_member_head(self):
        provider = Provider()
        binding = provider.bind()
        stamp = "2026-12-30T12:00:00Z"
        job = {"conclusion": "success", "run_id": 99, "run_attempt": 1, "head_sha": G2,
               "runner_name": "runner", "started_at": stamp, "completed_at": stamp}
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
