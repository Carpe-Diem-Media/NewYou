"""WELL-442: exact integration snapshots, including an ordinary parent branch advance."""
from contextlib import chdir, redirect_stderr, redirect_stdout
from copy import deepcopy
import io
import json
import os
import subprocess
import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch

from tools import ci_pair, exunit_ci

REPO = "Carpe-Diem-Media/NewYou"
OLD, BASE, HEAD, MERGE, TREE = (ch * 40 for ch in "01234")
CHECKOUT = (MERGE, TREE, [BASE, HEAD])
ENV = dict(GITHUB_SHA=MERGE, GITHUB_REPOSITORY=REPO, GITHUB_REPOSITORY_ID="10",
           GITHUB_EVENT_NAME="pull_request", GITHUB_REF="refs/pull/461/merge",
           GITHUB_RUN_ID="22", GITHUB_RUN_ATTEMPT="1")
EVENT = {"number": 461, "pull_request": {
    "number": 461, "base": {"ref": "stack/parent", "repo": {"id": 10, "full_name": REPO}, "sha": OLD},
    "head": {"ref": "stack/child", "repo": {"id": 10, "full_name": REPO}, "sha": HEAD}}}
REFS = {(REPO, "heads/stack/parent"): BASE, (REPO, "heads/stack/child"): HEAD,
        (REPO, "pull/461/head"): HEAD, (REPO, "pull/461/merge"): MERGE}


class CurrentPairTest(unittest.TestCase):
    def stage(self, stage, refs, live=None, **env):
        output = io.StringIO()
        with (patch.dict(os.environ, {**ENV, **env}), patch.object(ci_pair, "event", return_value=EVENT),
              patch.object(ci_pair, "checkout", return_value=CHECKOUT),
              patch.object(ci_pair, "read_pr",
                           return_value=live if live is not None else {**EVENT["pull_request"], "state": "open"}),
              patch.object(ci_pair, "read_ref", side_effect=lambda repo, ref: refs[repo, ref]),
              patch("sys.argv", ["ci_pair", stage]), redirect_stdout(output), redirect_stderr(io.StringIO())):
            ci_pair.main()
        return dict(line.split("=", 1) for line in output.getvalue().splitlines())

    def test_route_shard_and_aggregate_use_one_current_pair_not_historical_pr_base(self):
        routed = self.stage("bind", REFS)
        self.assertEqual(routed["base"], BASE)
        with (patch.dict(os.environ, {**ENV, "CI_PAIR": routed["pair"]}),
              patch.object(ci_pair, "event", return_value=EVENT),
              patch.object(ci_pair, "checkout", return_value=CHECKOUT)):
            receipt = exunit_ci.candidate()
        self.assertEqual(receipt, json.loads(routed["pair"]))
        self.assertEqual((receipt["base"], receipt["head"], receipt["tree"]), (BASE, HEAD, TREE))
        self.assertEqual(receipt["event_base"], OLD)
        self.assertEqual(receipt["kind"], "integration-pair-v1")
        self.assertEqual(self.stage("recheck", REFS, CI_PAIR=routed["pair"]), {})

    def test_exact_pilot_pr_prequalification_requires_actual_github_hosted_context(self):
        event = deepcopy(EVENT)
        event["pull_request"]["base"]["ref"] = "well-571-merge-queue-pilot"
        hosted = dict(ENV, GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted")
        self.assertEqual(ci_pair.snapshot(event, hosted, CHECKOUT)["kind"], "integration-pair-v1")
        for bad in (ENV, dict(hosted, GITHUB_ACTIONS="false"),
                    dict(hosted, RUNNER_ENVIRONMENT="self-hosted")):
            with self.assertRaisesRegex(ValueError, "pilot PR prequalification"):
                ci_pair.snapshot(event, bad, CHECKOUT)
        self.assertEqual(ci_pair.snapshot(EVENT, ENV, CHECKOUT)["kind"], "integration-pair-v1")

    def test_live_ref_drift_before_or_after_route_never_rebinds_this_attempt(self):
        saved = self.stage("bind", REFS)["pair"]
        for key in REFS:
            altered = {**REFS, key: OLD}
            for stage in ("bind", "recheck"):
                with self.subTest(ref=key, stage=stage), self.assertRaisesRegex(ValueError, "stale"):
                    self.stage(stage, altered, CI_PAIR=saved)
        missing = dict(REFS)
        del missing[REPO, "pull/461/merge"]
        with self.assertRaises(KeyError):
            self.stage("recheck", missing, CI_PAIR=saved)

    def test_live_open_pr_identity_is_checked_even_when_all_four_refs_still_match(self):
        saved = self.stage("bind", REFS)["pair"]
        for label in ("closed", "number", "base ref", "head ref", "base repo", "head repo", "head sha"):
            live = {"state": "open", **deepcopy(EVENT["pull_request"])}
            if label == "closed":
                live["state"] = "closed"
            elif label == "number":
                live["number"] += 1
            elif label.endswith("ref"):
                live[label.split()[0]]["ref"] += "-same-tip"
            elif label.endswith("repo"):
                live[label.split()[0]]["repo"]["id"] += 1
            else:
                live["head"]["sha"] = OLD
            for stage in ("bind", "recheck"):
                with self.subTest(change=label, stage=stage), self.assertRaisesRegex(ValueError, "PR identity"):
                    self.stage(stage, REFS, live=live, CI_PAIR=saved)

    def test_head_checkout_wrong_second_parent_and_extra_parent_are_not_integration(self):
        for cand in [(HEAD, TREE, [BASE]), (MERGE, TREE, [BASE, OLD]), (MERGE, TREE, [BASE, HEAD, OLD])]:
            with self.subTest(cand=cand), self.assertRaisesRegex(ValueError, "two-parent workflow"):
                ci_pair.snapshot(EVENT, ENV, cand)

    def test_pinned_schema_and_attempt_required_without_relabelling_old_proof(self):
        saved = json.loads(self.stage("bind", REFS)["pair"])
        for prior in [dict(saved, base=OLD), dict(saved, attempt=2), dict(saved, kind="draft-source-only"),
                      {k: v for k, v in saved.items() if k != "kind"}, dict(saved, tree=HEAD),
                      dict(saved, attempt=True)]:
            with self.subTest(prior=prior), self.assertRaisesRegex(ValueError, "pinned integration receipt"):
                self.stage("recheck", REFS, CI_PAIR=json.dumps(prior))

    def test_checkout_reads_order_and_tree_from_a_real_two_parent_commit(self):
        # Build a temporary ordinary Git history without depending on developer
        # credentials, system hooks, networking, or this checkout's history.
        with tempfile.TemporaryDirectory() as directory, chdir(directory):
            env = {**os.environ, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
                   "GIT_AUTHOR_NAME": "Fixture", "GIT_COMMITTER_NAME": "Fixture",
                   "GIT_AUTHOR_EMAIL": "fixture@example.invalid", "GIT_COMMITTER_EMAIL": "fixture@example.invalid"}
            def git(*args):
                return subprocess.check_output(["git", *args], env=env, input="", text=True).strip()
            git("init", "-q")
            tree = git("mktree")
            common = git("commit-tree", tree, "-m", "common")
            base = git("commit-tree", tree, "-p", common, "-m", "parent")
            head = git("commit-tree", tree, "-p", common, "-m", "draft")
            merge = git("commit-tree", tree, "-p", base, "-p", head, "-m", "integration")
            git("update-ref", "HEAD", merge)
            self.assertEqual(ci_pair.checkout(), (merge, tree, [base, head]))

    def test_matching_protected_main_event_and_current_refs(self):
        msg = deepcopy(EVENT)
        msg["pull_request"]["base"].update(ref="main", sha=BASE)
        saved = ci_pair.snapshot(msg, ENV, CHECKOUT)
        ci_pair.check_refs(saved, lambda repo, ref: BASE if ref == "heads/main" else REFS[repo, ref])
        ci_pair.match_pinned(saved, json.dumps(saved))

    def test_live_pr_metadata_is_read_at_the_exact_repository_and_pull_number(self):
        live = {"state": "open", **EVENT["pull_request"]}
        with patch("subprocess.check_output", return_value=json.dumps(live)) as get:
            self.assertEqual(ci_pair.read_pr(REPO, 461), live)
            get.assert_called_once_with(["gh", "api", "repos/Carpe-Diem-Media/NewYou/pulls/461"],
                                        text=True, timeout=30)

    def test_named_ref_reads_exact_commit_and_does_not_match_similar_prefix(self):
        expected = {"ref": "refs/heads/stack/parent", "object": {"type": "commit", "sha": BASE}}
        with patch("subprocess.check_output", return_value=json.dumps(expected)) as get:
            self.assertEqual(ci_pair.read_ref(REPO, "heads/stack/parent"), BASE)
            get.assert_called_once_with(["gh", "api", "repos/Carpe-Diem-Media/NewYou/git/ref/heads/stack/parent"],
                                        text=True, timeout=30)
        with patch("subprocess.check_output", return_value=json.dumps(dict(expected, ref="refs/heads/stack/parent-old"))):
            with self.assertRaisesRegex(ValueError, "unexpected Git reference"):
                ci_pair.read_ref(REPO, "heads/stack/parent")

    def test_required_route_propagates_candidate_and_rechecks_before_success(self):
        root = Path(__file__).resolve().parents[1] / ".github/workflows"
        foundation = (root / "foundation-integrity.yml").read_text()
        application = (root / "application-ci.yml").read_text()
        self.assertIn("BASE_SHA: ${{ steps.binding.outputs.base }}", foundation)
        self.assertIn("pair: ${{ needs.route.outputs.pair }}", foundation)
        self.assertIn("CI_PAIR: ${{ inputs.pair }}", application)
        self.assertIn("DESIGN_SYSTEM_BASE_SHA: ${{ fromJSON(inputs.pair).base }}", application)
        smoke = foundation.split("  foundation-smoke:\n", 1)[1].split("  application-ci:\n", 1)[0]
        self.assertNotIn("needs:", smoke.partition("    steps:")[0])
        self.assertIn('needs-parser --integration-checkout --metadata-json "$GITHUB_EVENT_PATH"', smoke)
        self.assertIn("continue-on-error: true", smoke.split("Capture informational PR knowledge snapshot", 1)[1])
        aggregate = foundation.split("  foundation-integrity:\n", 1)[1]
        self.assertLess(aggregate.index("tools.ci_pair recheck"), aggregate.index("Require Smoke and routed"))
        self.assertIn("CI_PAIR: ${{ needs.route.outputs.pair }}", aggregate)
