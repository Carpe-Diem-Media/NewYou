"""Synthetic provider-only regression tests for the isolated queue consumer.

No network, GitHub mutation, shell, application compile, or database execution.
The CLI is exercised with a typed provider double, including actual ZIP bytes
and ordinary/Studio identity processing through the existing validators.
"""
from contextlib import redirect_stdout, redirect_stderr
import base64
from copy import deepcopy
from io import BytesIO, StringIO
import hashlib
import json
import unittest
from unittest.mock import patch
import zipfile

from tools import ci_attestation as native, exunit_ci as ci, merge_group_attestation as q
from tools import newyou_attest as accounts
from tests.test_studio_hosted_proof import events as studio_events

B, H, G, T, S, BLOB, L = (c * 40 for c in "abcdef1")
PILOT_PATH = "test/new_you/merge_queue_pilot_alpha_test.exs"
START = "2026-12-31T10:00:00Z"
END = "2026-12-31T10:10:00Z"
LANDED = "2026-12-31T10:11:00Z"
STAMP = "2026-12-31T10:05:00Z"
SCOPE_TIME = "2026-12-31T09:00:00Z"
APPROVAL_TIME = "2026-12-31T09:05:00Z"
RUN, ATTEMPT, PR, RULESET = 100, 1, 800, 200
QUEUE_ID = "Q_pilot"
USER = {"login": accounts.AGENT_LOGIN, "id": accounts.AGENT_ID}
REVIEWER = {"login": accounts.FOUNDER_LOGIN, "id": accounts.FOUNDER_ID}


def sample_policy():
    repo = {"id": q.REPO_ID, "full_name": q.REPO, "private": False,
            "visibility": "public", "default_branch": "main",
            "permissions": {"admin": True}}
    main, main_effective = FakeProvider.rules(24191860, "main")
    pilot, pilot_effective = FakeProvider.rules(RULESET, q.PILOT)
    return q.policy.capture(repo, {"name": "main", "protected": True}, main, main_effective,
                            {"name": q.PILOT, "protected": True}, pilot, pilot_effective,
                            QUEUE_ID, admin=True, actor=REVIEWER)


def member(policy_witness=None, **overrides):
    value = {"entry_id": "entry-a", "position": 1, "pr": PR, "source_head": H,
             "source_ref": "pilot/a", "source_tree": S, "base": B, "candidate": G, "tree": T,
             "author": USER["login"], "approval_review": 82, "scope_review": 81,
             "plane_decision": "deadbeef-1234-1234-1234-123456789abc",
             "path": PILOT_PATH, "blob": BLOB, **overrides}
    value.setdefault("scope_sha256", q.policy.digest(q.scope_expected(value, policy_witness or sample_policy())))
    return value


def pair(**overrides):
    witness = sample_policy()
    return {"kind": q.PAIR_KIND, "event": "merge_group", "repository": q.REPO,
            "repository_id": q.REPO_ID, "head_repository_id": q.REPO_ID,
            "sha": G, "head": G, "tree": T, "base": B, "event_base": B,
            "base_ref": q.PILOT, "group_ref": q.PREFIX + "pr-800-a", "run": RUN,
            "attempt": ATTEMPT, "queue_id": QUEUE_ID, "policy": witness,
            "entries": [member(witness)], **overrides}


def pack(values):
    out = BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name, value in values.items():
            if name.endswith(".jsonl"):
                raw = "\n".join(json.dumps(row) for row in value).encode()
            else:
                raw = json.dumps(value).encode()
            z.writestr(name, raw)
    return out.getvalue()


class FakeProvider:
    def __init__(self, rejected=False):
        self.pair = pair()
        self.outcome = "failure" if rejected else "success"
        self.repo = {"id": q.REPO_ID, "full_name": q.REPO, "private": False,
                     "visibility": "public", "default_branch": "main",
                     "permissions": {"admin": True}}
        self.pr = {"number": PR, "state": "open" if rejected else "closed",
                   "merged": not rejected, "merge_commit_sha": None if rejected else L,
                   "merged_at": None if rejected else LANDED, "draft": False,
                   "title": "WELL-571 TEST pilot", "body": "", "user": USER, "labels": [],
                   "changed_files": 1,
                   "base": {"repo": self.repo, "ref": q.PILOT},
                   "head": {"repo": self.repo, "ref": "pilot/a", "sha": H}}
        self.review_rows = [
            {"id": 81, "state": "COMMENTED", "commit_id": H, "user": REVIEWER,
             "body": json.dumps(q.scope_expected(member(), self.pair["policy"])), "submitted_at": SCOPE_TIME,
             "html_url": f"https://github.com/{q.REPO}/pull/{PR}#pullrequestreview-81"},
            {"id": 82, "state": "APPROVED", "commit_id": H, "user": REVIEWER,
             "body": "pilot approved", "submitted_at": APPROVAL_TIME,
             "html_url": f"https://github.com/{q.REPO}/pull/{PR}#pullrequestreview-82"},
        ]
        self.source_commit = self.commit_row(H, S, [B])
        self.source_commit["committer"] = USER
        self.source_commit["commit"]["verification"] = {"verified": True, "reason": "valid"}
        self.commits = {H: self.source_commit, G: self.commit_row(G, T, [B, H]),
                        L: self.commit_row(L, T, [B, H])}
        self.pr_files = [{"filename": PILOT_PATH, "status": "added", "sha": BLOB}]
        self.compare = {"files": self.pr_files, "merge_base_commit": {"sha": B}}
        self.files = {PILOT_PATH: BLOB,
                      **{f"test/new_you/ordinary_{i}_test.exs": f"{i:040x}" for i in range(2, 9)}}
        self.tree = {**self.files, ci.STUDIO_FILE: "9" * 40}
        self.nodes = [{"path": path, "sha": blob, "mode": "100644", "type": "blob"}
                      for path, blob in self.tree.items()]
        self.tip = {"name": q.PILOT, "protected": True, "commit": {"sha": B if rejected else L}}
        self.main = {"name": "main", "protected": True, "commit": {"sha": B}}
        self.queue_row = {"databaseId": q.REPO_ID, "nameWithOwner": q.REPO, "mainQueue": None,
                          "pilotQueue": {"id": QUEUE_ID, "configuration": deepcopy(q.GRAPH_CONFIG),
                                         "entries": {"totalCount": 0, "pageInfo": {"hasNextPage": False},
                                                     "nodes": []}},
                          "pullRequest": {"number": PR, "headRefOid": H, "baseRefName": q.PILOT,
                                          "isDraft": False, "state": "OPEN" if rejected else "MERGED",
                                          "isInMergeQueue": False, "mergeQueueEntry": None,
                                          "timelineItems": {"pageInfo": {"hasPreviousPage": False}, "nodes": [
                                              {"__typename": "AddedToMergeQueueEvent", "id": "add",
                                               "createdAt": "2026-12-31T09:10:00Z",
                                               "mergeQueue": {"id": QUEUE_ID}, "pullRequest": {"number": PR}},
                                              {"__typename": "RemovedFromMergeQueueEvent", "id": "remove",
                                               "createdAt": LANDED, "mergeQueue": {"id": QUEUE_ID},
                                               "pullRequest": {"number": PR}, "beforeCommit": {"oid": G},
                                               "reason": "required status check failed"},
                                          ]}}}
        self.main_rule, self.main_effective = self.rules(24191860, "main")
        self.rule, self.effective = self.rules(RULESET, q.PILOT)
        self.run = {"id": RUN, "head_sha": G, "head_branch": self.pair["group_ref"].removeprefix("refs/heads/"),
                    "event": "merge_group", "path": q.WORKFLOW, "status": "completed",
                    "conclusion": self.outcome, "run_attempt": ATTEMPT, "check_suite_id": 210,
                    "repository": self.repo, "head_repository": self.repo, "workflow_id": 19,
                    "created_at": START, "run_started_at": START}
        self.run_inventory = {"total_count": 1, "workflow_runs": [self.run]}
        names = ({q.ROUTE, q.FOUNDATION} if rejected else q.SUCCESS_JOBS | q.SKIPS)
        self.jobs = [self.job(name, 300 + i, rejected) for i, name in enumerate(sorted(names))]
        self.by_name = {j["name"]: j for j in self.jobs}
        self.required = self.by_name[q.FOUNDATION]
        self.check = {"id": self.required["id"], "head_sha": G, "name": q.FOUNDATION, "status": "completed",
                      "conclusion": self.outcome, "app": {"id": q.GITHUB_ACTIONS_APP}, "check_suite": {"id": 210}}
        self.artifacts = []
        self.archives = {}
        self.add_archive(f"queue-binding-{RUN}-{ATTEMPT}", {"binding.json": self.pair})
        if not rejected:
            self.add_archive(f"queue-integration-{RUN}-{ATTEMPT}", {"queue.json": {
                "binding": self.pair, "status": "verified", "current_base": B, "landed_prefix": []}})
            self.coverage()

    @staticmethod
    def commit_row(sha, tree, parents):
        return {"sha": sha, "commit": {"tree": {"sha": tree}}, "parents": [{"sha": v} for v in parents]}

    @staticmethod
    def rules(ruleset_id, branch):
        params = {"allowed_merge_methods": ["merge"], "required_approving_review_count": 1,
                  "require_code_owner_review": True, "dismiss_stale_reviews_on_push": True,
                  "require_last_push_approval": True, "required_review_thread_resolution": True}
        check = {"context": q.FOUNDATION}
        if branch == q.PILOT:
            check["integration_id"] = q.GITHUB_ACTIONS_APP
        rows = [{"type": "pull_request", "parameters": params},
                {"type": "required_status_checks", "parameters": {
                    "strict_required_status_checks_policy": branch == "main",
                    "do_not_enforce_on_create": False, "required_status_checks": [check]}},
                {"type": "non_fast_forward"}, {"type": "deletion"}]
        if branch == q.PILOT:
            rows.append({"type": "merge_queue", "parameters": deepcopy(q.QUEUE)})
        rule = {"id": ruleset_id, "node_id": f"rule:{ruleset_id}", "name": f"Protect {branch}",
                "source": q.REPO, "source_type": "Repository", "target": "branch",
                "created_at": "2026-12-30T08:00:00Z", "updated_at": "2026-12-31T08:00:00Z",
                "enforcement": "active", "bypass_actors": [], "current_user_can_bypass": "never",
                "conditions": {"ref_name": {
                    "include": ["~DEFAULT_BRANCH" if branch == "main" else f"refs/heads/{branch}"], "exclude": []}},
                "rules": rows}
        effective = [{**deepcopy(r), "ruleset_id": ruleset_id, "ruleset_source": q.REPO,
                      "ruleset_source_type": "Repository"} for r in rows]
        return rule, effective

    def job(self, name, number, rejected):
        conclusion = "skipped" if name in q.SKIPS else "failure" if name == q.FOUNDATION and rejected else "success"
        labels = {
            q.ROUTE: ["Bind current named refs to the immutable integration checkout", q.ROUTE_UPLOAD],
            q.FOUNDATION: ["Recheck named refs before reporting a current pair", q.FINAL_UPLOAD],
            ci.CAPACITY + "Static application checks": ["Run canonical static obligations",
                                                       "Verify actual pinned ExUnit event contract"],
            ci.CAPACITY + "DEV environment exclusion": ["Prove TEST fixtures are absent in DEV"],
            ci.CAPACITY + "PROD environment exclusion": ["Prove production checkout remains disabled"],
            ci.CAPACITY + "Integrated workload proof": ["Run isolated workload proof"],
            **{ci.CAPACITY + name: ["Run isolated Paystack proof"] for name in ci.PAYSTACK_JOBS.values()},
            q.PLAN: ["Discover independent inventory and schedule files", "Preserve declared inventory"],
            q.STUDIO: ["Run Studio in owned disposable TEST"],
            q.COVERAGE: ["Require complete and successful prerequisites", "Download same-attempt Studio evidence",
                         "Verify independent inventory and publish measurements"],
        }.get(name, ["Run complete assigned files"])
        return {"id": number, "name": name, "run_id": RUN, "run_attempt": ATTEMPT, "head_sha": G,
                "status": "completed", "conclusion": conclusion, "runner_group_name": "GitHub Actions",
                "runner_name": name, "labels": ["ubuntu-latest"], "started_at": START, "completed_at": END,
                "steps": [{"name": label, "status": "completed", "conclusion": conclusion} for label in labels]}

    def add_archive(self, name, values):
        raw = pack(values)
        ident = 1000 + len(self.artifacts)
        self.artifacts.append({"id": ident, "name": name, "size_in_bytes": len(raw),
                               "digest": "sha256:" + hashlib.sha256(raw).hexdigest(), "expired": False,
                               "created_at": STAMP, "workflow_run": {
                                   "id": RUN, "head_sha": G, "repository_id": q.REPO_ID,
                                   "head_repository_id": q.REPO_ID}})
        self.archives[ident] = raw

    def replace_archive(self, name, values):
        old = next(row for row in self.artifacts if row["name"] == name)
        raw = pack(values)
        old.update(size_in_bytes=len(raw), digest="sha256:" + hashlib.sha256(raw).hexdigest())
        self.archives[old["id"]] = raw

    def coverage(self):
        seed = 19
        identities = [[path, "Synthetic", "test inert", ""] for path in self.files]
        events = [{"kind": "declared", "identity": row} for row in identities]
        events.append({"kind": "suite", "mode": "discover", "seed": seed, "max_cases": 1})
        self.plan = {"seed": seed, "files": self.files, "identities": identities,
                     "shards": [[path] for path in self.files]}
        self.meta = {**self.pair, "runner": q.PLAN, "seed": seed, "allocation": "2"*64}
        self.events = events
        d, e = studio_events("discover"), studio_events("execute")
        inventory = ci.studio_inventory(d, e)
        self.studio_meta = {**self.pair, "runner": q.STUDIO, "seed": ci.STUDIO_SEED, "port": ci.STUDIO_PORT,
                            "file": ci.STUDIO_FILE, "blob": self.tree[ci.STUDIO_FILE],
                            "allocation": "3"*64, "container": "4"*64, "postgres_version": 180006,
                            "controls": ci.STUDIO_CONTROLS, "inventory_sha256": inventory}
        self.cleanup = {"allocation": "3"*64, "container": "4"*64, "port": ci.STUDIO_PORT,
                        "database_identity_verified": True, "owned_id_absent": True,
                        "allocation_label_absent": True, "owned_name_absent": True, "loopback_port_free": True}
        self.studio_bytes = {"job.json": self.studio_meta, "cleanup.json": self.cleanup,
                             "discover.jsonl": d, "execute.jsonl": e}
        self.report = {**self.pair, "version": 1, "verdict": "complete", "seed": seed,
                       "tests": len(identities), "files": {p: {"blob": b} for p, b in self.files.items()},
                       "shards": [{"shard": n, "job": self.by_name[ci.CAPACITY + f"Test shard {n}"]["id"]}
                                  for n in range(1, ci.SHARDS + 1)],
                       "paystack": {lane: {"scenarios": [{"name": name} for name in names]}
                                    for lane, names in ci.PAYSTACK_SCENARIOS.items()},
                       "studio": {"tests": 17, "file": ci.STUDIO_FILE, "blob": self.tree[ci.STUDIO_FILE],
                                  "seed": ci.STUDIO_SEED, "inventory_sha256": inventory,
                                  "allocation": "3"*64, "cleanup": True}}
        self.add_archive("application-evidence-plan-attempt-1",
                         {"job.json": self.meta, "plan.json": self.plan, "events.jsonl": self.events})
        self.add_archive("application-timings-attempt-1", {"report.json": self.report})
        self.add_archive("studio-proof-attempt-1", self.studio_bytes)

    def api(self, path):
        if path != "user":
            raise AssertionError(path)
        return deepcopy(REVIEWER)

    def queue(self, pr):
        if pr != PR:
            raise AssertionError(pr)
        return deepcopy(self.queue_row)

    def get(self, path):
        table = {
            "": self.repo, "branches/main": self.main, f"branches/{q.PILOT}": self.tip,
            "rulesets/24191860": self.main_rule, "rules/branches/main": self.main_effective,
            f"rulesets/{RULESET}": self.rule, f"rules/branches/{q.PILOT}": self.effective,
            f"contents/.github/CODEOWNERS?ref={q.PILOT}": {
                "encoding": "base64", "content": base64.b64encode(accounts.CODEOWNERS.encode()).decode()},
            f"actions/workflows/foundation-integrity.yml/runs?event=merge_group&head_sha={G}&per_page=100":
                self.run_inventory,
            f"actions/runs/{RUN}": self.run, f"actions/runs/{RUN}/attempts/1/jobs?per_page=100":
                {"total_count": len(self.jobs), "jobs": self.jobs},
            f"check-runs/{self.required['id']}": self.check,
            f"actions/runs/{RUN}/artifacts?per_page=100":
                {"total_count": len(self.artifacts), "artifacts": self.artifacts},
            f"pulls/{PR}": self.pr, f"compare/{B}...{G}": self.compare,
            **{f"commits/{sha}": row for sha, row in self.commits.items()},
            **{f"git/trees/{sha}?recursive=1": {"sha": sha, "truncated": False, "tree": self.nodes}
               for sha in (S, T)},
        }
        if path not in table:
            raise AssertionError(path)
        return deepcopy(table[path])

    def fresh_user(self):
        return self.api("user")

    def fresh(self, path):
        return self.get(path.removesuffix("?includes_parents=false"))

    def pages(self, path):
        return deepcopy({f"pulls/{PR}/reviews?per_page=100": self.review_rows,
                         f"pulls/{PR}/files?per_page=100": self.pr_files}[path])

    def logs(self, ident):
        return f"{START.removesuffix('Z')}.123Z [command]/usr/bin/git log -1 --format=%H\n{START.removesuffix('Z')}.124Z {G}\n"

    def archive(self, ident):
        return self.archives[ident]


class QueueConsumerTest(unittest.TestCase):
    def cli(self, provider, rejected=False, extra=()):
        args = ["rejected" if rejected else "result", "--run", str(RUN), "--group", G,
                "--ruleset", str(RULESET)]
        if rejected:
            args += ["--pr", str(PR)]
        with redirect_stdout(StringIO()) as out, redirect_stderr(StringIO()) as err:
            rc = q.main(args + list(extra), provider)
        return rc, out.getvalue(), err.getvalue()

    def test_actual_consumer_cli_verified_landed_tree_not_synthetic_sha(self):
        rc, out, error = self.cli(FakeProvider())
        self.assertEqual(rc, 0, error)
        proof = json.loads(out)
        self.assertEqual(proof["schema"], q.RESULT_KIND)
        self.assertEqual(proof["status"], "landed")
        self.assertEqual(proof["landed"][0]["merge_sha"], L)
        self.assertEqual(proof["landed"][0]["group_candidate"], G)
        self.assertEqual(proof["coverage"]["tests"], 8)
        self.assertEqual(proof["coverage"]["studio"], 17)
        self.assertEqual(proof["local"], "NOT_RUN")
        self.assertEqual(proof["human"], "NOT_CLAIMED")

    def test_actual_consumer_cli_failed_group_removed_without_landing(self):
        rc, out, error = self.cli(FakeProvider(rejected=True), rejected=True)
        self.assertEqual(rc, 0, error)
        proof = json.loads(out)
        self.assertEqual(proof["status"], "rejected")
        self.assertEqual(proof["removal_event"], "remove")
        self.assertNotIn("landed", proof)
        self.assertEqual(proof["pilot_tip"], B)

    def policy_cli(self, provider, extra=()):
        args = ["policy", "--ruleset", str(RULESET), "--pr", str(PR), "--head", H, *extra]
        with redirect_stdout(StringIO()) as out, redirect_stderr(StringIO()) as err:
            rc = q.main(args, provider)
        return rc, out.getvalue(), err.getvalue()

    def test_policy_cli_emits_actual_admin_shape_only_from_fresh_exact_reads(self):
        provider = FakeProvider(rejected=True)
        rc, out, err = self.policy_cli(provider)
        self.assertEqual(rc, 0, err)
        self.assertEqual(json.loads(out), provider.pair["policy"])
        self.assertNotIn("local", json.loads(out))
        for mutate in (
            lambda p: p.repo["permissions"].update(admin=False),
            lambda p: p.main_rule.pop("bypass_actors"),
            lambda p: p.rule.pop("current_user_can_bypass"),
            lambda p: p.rule.update(bypass_actors=[{"actor_id": 17}]),
            lambda p: p.rule.update(current_user_can_bypass="always"),
            lambda p: p.rule.pop("updated_at"),
            lambda p: p.pr.update(draft=True),
            lambda p: p.queue_row["pullRequest"].update(isInMergeQueue=True, mergeQueueEntry={"id": "queued"}),
        ):
            provider = FakeProvider(rejected=True)
            mutate(provider)
            self.assertEqual(self.policy_cli(provider)[0], 1)
        self.assertEqual(self.policy_cli(FakeProvider(), ("--run", "5"))[0], 1)
        # Verify the live provider adapter uses the shared authenticated
        # freshness path, not the ordinary get() or an anonymous cache.
        with patch.object(q.policy, "fresh_json", return_value={"ok": True}) as read:
            self.assertEqual(q.GitHub().fresh("rulesets/24191860?includes_parents=false"), {"ok": True})
            read.assert_called_once_with(f"repos/{q.REPO}/rulesets/24191860?includes_parents=false")

    def test_old_v1_missing_mixed_and_stale_policy_or_scope_never_qualify(self):
        cases = []
        old = pair(kind="merge-group-pair-v1")
        old.pop("policy")
        for e in old["entries"]:
            e.pop("scope_sha256")
        cases.append(old)
        cases.append(pair(policy={**sample_policy(), "queue_id": "different-queue"}))
        mixed = deepcopy(sample_policy())
        mixed["pilot"]["id"] = mixed["main"]["id"]
        mixed["pilot"]["admin_sha256"] = q.policy.digest({k: v for k, v in mixed["pilot"].items() if k != "admin_sha256"})
        cases.append(pair(policy=mixed))
        cases.append(pair(entries=[member(scope_sha256="1"*64)]))
        for candidate in cases:
            provider = FakeProvider()
            provider.replace_archive(f"queue-binding-{RUN}-{ATTEMPT}", {"binding.json": candidate})
            self.assertEqual(self.cli(provider)[0], 1)
        for mutate in (
            lambda p: p.rule.update(updated_at="2026-12-31T09:01:00Z"),
            lambda p: p.main_rule.update(updated_at="2026-12-31T09:01:00Z"),
            lambda p: p.rule.pop("bypass_actors"),
            lambda p: p.main_rule.pop("current_user_can_bypass"),
            lambda p: p.rule.update(bypass_actors=[{"actor_id": 1}]),
            lambda p: p.main_rule.update(current_user_can_bypass="always"),
            lambda p: p.review_rows[0].update(body=json.dumps({**q.scope_expected(member(), p.pair["policy"]),
                                                              "schema": "newyou-merge-queue-pilot-scope/v1"})),
            lambda p: p.review_rows[0].update(body=json.dumps({**q.scope_expected(member(), p.pair["policy"]),
                                                              "policy": {**p.pair["policy"], "queue_id": "wrong"}})),
        ):
            provider = FakeProvider()
            mutate(provider)
            self.assertEqual(self.cli(provider)[0], 1)
        # Even a well-formed, internally self-consistent policy with a
        # future provider revision cannot be attested by an earlier review.
        p = FakeProvider()
        witness = deepcopy(p.pair["policy"])
        witness["pilot"]["updated_at"] = q.policy.timestamp("2026-12-31T09:01:00Z")
        witness["pilot"]["admin_sha256"] = q.policy.digest(
            {k: v for k, v in witness["pilot"].items() if k != "admin_sha256"})
        entry = member(witness)
        p.review_rows[0]["body"] = json.dumps(q.scope_expected(entry, witness))
        with self.assertRaisesRegex(q.GateError, "chronology"):
            q.reviews(p, entry, p.pr, q.timestamp(START), witness)

    def test_final_live_admin_revision_changes_revoke_landed_or_rejected_proof(self):
        class ChangedAfterReviews(FakeProvider):
            calls = 0

            def fresh(self, path):
                if path.startswith("rulesets/24191860"):
                    self.calls += 1
                    if self.calls == 3:
                        self.main_rule["updated_at"] = "2026-12-31T10:12:00Z"
                return super().fresh(path)

        self.assertEqual(self.cli(ChangedAfterReviews())[0], 1)
        self.assertEqual(self.cli(ChangedAfterReviews(rejected=True), rejected=True)[0], 1)
        class StaleFresh(FakeProvider):
            def fresh(self, path):
                raise ValueError("stale provider policy response")
        self.assertEqual(self.cli(StaleFresh())[0], 1)

    def test_binding_rejects_wrong_typed_and_scope_identities(self):
        for change in ({"event": "pull_request"}, {"head": H}, {"repository_id": True},
                       {"base_ref": "main"}, {"group_ref": "refs/pull/800/merge"}, {"run": True},
                       {"attempt": True}, {"entries": [member(path="priv/repo/migrate.exs")]},
                       {"entries": [member(approval_review=True)]}, {"entries": [member(), member()]}):
            with self.subTest(change=change), self.assertRaises(q.GateError):
                q.binding(pair(**change), RUN, G)

    def test_final_receipt_cannot_backdate_landed_tail_or_change_binding(self):
        value = {"binding": pair(), "status": "verified", "current_base": B, "landed_prefix": []}
        self.assertEqual(q.final_receipt(value, pair()), value)
        for change in ({"landed_prefix": [G]}, {"current_base": H},
                       {"binding": pair(head=H)}, {"status": "success"}):
            with self.subTest(change=change), self.assertRaises(q.GateError):
                q.final_receipt({**value, **change}, pair())

    def test_actual_graphql_seconds_do_not_relax_rest_minute_policy(self):
        self.assertEqual(q.GRAPH_CONFIG["minimumEntriesToMergeWaitTime"], 60)
        self.assertEqual(q.GRAPH_CONFIG["checkResponseTimeout"], 2700)
        self.assertEqual(q.QUEUE["min_entries_to_merge_wait_minutes"], 1)
        self.assertEqual(q.QUEUE["check_response_timeout_minutes"], 45)
        for field, value in (("minimumEntriesToMergeWaitTime", 1), ("checkResponseTimeout", 45)):
            provider = FakeProvider()
            provider.queue_row["pilotQueue"]["configuration"][field] = value
            with self.subTest(field=field), self.assertRaisesRegex(q.GateError, "GraphQL queue configuration"):
                q.rule_snapshot(provider, RULESET, PR)

    def test_provider_required_and_rules_fail_closed(self):
        cases = [
            lambda p: p.check["app"].update(id=1),
            lambda p: p.run.update(event="pull_request"),
            lambda p: p.required.update(run_attempt=2),
            lambda p: p.queue_row.update(mainQueue={"id": "other"}),
            lambda p: p.queue_row.pop("mainQueue"),
            lambda p: p.run.update(run_started_at=STAMP),
            lambda p: (p.rule["rules"][0]["parameters"].update(require_extra_approval_for_unattributed_changes=True),
                       p.effective[0]["parameters"].update(require_extra_approval_for_unattributed_changes=True)),
            lambda p: p.rule.update(bypass_actors=[{"actor_id": 1}]),
            lambda p: p.effective[-1]["parameters"].update(max_entries_to_build=8),
            lambda p: p.effective.append({"type": "unknown", "ruleset_id": RULESET}),
            lambda p: p.effective[0].update(ruleset_id=999),
            lambda p: p.effective[0]["parameters"].update(require_extra_approval_for_unattributed_changes=True),
            lambda p: p.main_effective.append({"type": "merge_queue"}),
            lambda p: p.required.update(labels=["self-hosted", "ubuntu-latest"]),
            lambda p: p.by_name[q.PLAN].update(labels=["acer-newyou-pilot"]),
        ]
        for i, mutate in enumerate(cases):
            with self.subTest(case=i):
                p = FakeProvider()
                mutate(p)
                self.assertEqual(self.cli(p)[0], 1)

    def test_latest_exact_run_rejects_pending_and_superseded_attempts_before_or_after(self):
        p = FakeProvider()
        older = {**p.run, "id": RUN - 1, "created_at": SCOPE_TIME}
        p.run_inventory.update(total_count=2, workflow_runs=[p.run, older])
        self.assertEqual(self.cli(p)[0], 0)
        for change in (
            {"total_count": 101},
            {"total_count": 2},
            {"workflow_runs": [{**p.run, "run_attempt": 2}]},
            {"workflow_runs": [{**p.run, "head_sha": H}]},
            {"workflow_runs": [{**p.run, "event": "pull_request"}]},
            {"workflow_runs": [{**p.run, "repository": {"id": 1}}]},
            {"total_count": 2, "workflow_runs": [p.run, p.run]},
            {"total_count": 2, "workflow_runs": [
                {**p.run, "id": RUN + 1, "status": "in_progress", "conclusion": None,
                 "created_at": STAMP}, p.run]},
        ):
            with self.subTest(change=change):
                provider = FakeProvider()
                provider.run_inventory.update(change)
                self.assertEqual(self.cli(provider)[0], 1)
        # A new run after all artifact checks must still revoke the overall
        # result; an older complete proof cannot win a later race.
        class SupersededAtEnd(FakeProvider):
            calls = 0

            def get(self, path):
                if path.startswith("actions/workflows/"):
                    self.calls += 1
                    if self.calls == 3:
                        newer = {**self.run, "id": RUN + 1, "status": "queued",
                                 "conclusion": None, "created_at": STAMP}
                        self.run_inventory.update(total_count=2, workflow_runs=[newer, self.run])
                return super().get(path)

        self.assertEqual(self.cli(SupersededAtEnd())[0], 1)
        failed = FakeProvider(rejected=True)
        failed.run_inventory.update(workflow_runs=[{**failed.run, "run_attempt": 2}])
        self.assertEqual(self.cli(failed, rejected=True)[0], 1)

    def test_wrong_artifact_digest_mixed_member_or_scope_and_wrong_landed_tree_hold(self):
        cases = [
            lambda p: p.artifacts[0].update(digest="sha256:" + "0"*64),
            lambda p: p.artifacts[2]["workflow_run"].update(head_sha=H),
            lambda p: p.review_rows[0].update(body=json.dumps({**q.scope_expected(member(), p.pair["policy"]), "human": True})),
            lambda p: p.review_rows[1].update(state="DISMISSED"),
            lambda p: p.pr.update(draft=True),
            lambda p: p.pr.update(labels=[{"name": "DNM"}]),
            lambda p: p.pr_files[0].update(status="modified"),
            lambda p: p.nodes[0].update(mode="100755"),
            lambda p: p.commits[G]["parents"][0].update(sha="2"*40),
            lambda p: p.commits[L]["commit"]["tree"].update(sha="2"*40),
            lambda p: p.tip["commit"].update(sha=G),
        ]
        for i, mutate in enumerate(cases):
            with self.subTest(case=i):
                p = FakeProvider()
                mutate(p)
                rc, out, err = self.cli(p)
                self.assertEqual(rc, 1, out + err)
                self.assertEqual(out, "")

    def test_authenticated_report_must_cover_changed_test_and_studio_cleanup(self):
        p = FakeProvider()
        p.report["tests"] -= 1
        p.replace_archive("application-timings-attempt-1", {"report.json": p.report})
        self.assertEqual(self.cli(p)[0], 1)
        p = FakeProvider()
        p.cleanup["owned_id_absent"] = False
        p.replace_archive("studio-proof-attempt-1", p.studio_bytes)
        self.assertEqual(self.cli(p)[0], 1)

    def test_rejection_cannot_claim_manual_unbound_removal_or_landing(self):
        for i, mutate in enumerate((
                lambda p: p.queue_row["pullRequest"]["timelineItems"]["nodes"][-1]["beforeCommit"].update(oid=H),
                lambda p: p.queue_row["pullRequest"].update(isInMergeQueue=True, mergeQueueEntry={"id": "queued"}),
                lambda p: p.queue_row["pullRequest"]["timelineItems"]["pageInfo"].update(hasPreviousPage=True),
                lambda p: p.pr.update(merged=True, state="closed", merge_commit_sha=L),
                lambda p: p.tip["commit"].update(sha=L),
                lambda p: p.queue_row["pullRequest"]["timelineItems"]["nodes"][-1].update(createdAt=SCOPE_TIME))):
            with self.subTest(case=i):
                p = FakeProvider(rejected=True)
                mutate(p)
                self.assertEqual(self.cli(p, rejected=True)[0], 1)

    def test_group_spine_and_actual_two_member_merge_predecessors(self):
        h2, g2, t2, l2 = (c*40 for c in "2345")
        e2 = member(entry_id="entry-b", position=2, pr=PR+1, source_head=h2, source_ref="pilot/b",
                    base=G, candidate=g2, tree=t2, path="test/new_you/merge_queue_pilot_beta_test.exs")
        both = pair(sha=g2, head=g2, tree=t2, event_base=G, entries=[member(), e2])
        self.assertEqual(q.binding(both, RUN, g2), both)
        p = FakeProvider()
        p.commits[l2] = p.commit_row(l2, t2, [L, h2])
        prs = [p.pr, {**p.pr, "merge_commit_sha": l2}]
        gates = [{"completed_at": END}, {"completed_at": END}]
        result = q.landed(p, both["entries"], prs, gates, B)
        self.assertEqual([r["merge_sha"] for r in result], [L, l2])
        p.commits[l2]["parents"][0]["sha"] = G
        with self.assertRaises(q.GateError):
            q.landed(p, both["entries"], prs, gates, B)
        with self.assertRaises(q.GateError):
            q.binding({**both, "entries": [member(), {**e2, "base": B}]}, RUN, g2)


if __name__ == "__main__":
    unittest.main()
