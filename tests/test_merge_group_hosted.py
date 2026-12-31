"""Synthetic hosted provider controls; no actual App or native queue assertion."""
from copy import deepcopy
import contextlib
import io
import json
import os
import unittest
from unittest.mock import patch, Mock

from tools import ci_pair, exunit_ci, merge_group_hosted as h, merge_group_broker_contract as b, merge_group_policy as p
from tools.ci import studio_hosted_test
from tests.test_merge_group_broker_contract import APP, NOW1, candidate, pending, broker_data
from tests.test_merge_group_ci import B, G1, G2, H1, H2
from tests.test_merge_group_policy import public_fixture


def cohort():
    provider, event, binding = candidate()
    env = {**provider.env, h.APP_ENV: json.dumps(APP)}
    provider.env = env
    for sha, tree, parents in provider.git_commits.values():
        if sha not in provider.commits:
            provider.commits[sha] = {"sha": sha, "commit": {"tree": {"sha": tree}}}
        provider.commits[sha]["parents"] = [{"sha": parent} for parent in parents]
    provider.queue_id = Mock(return_value="queue-1")
    visible = p.capture_broker(**public_fixture(broker_data()), authority_app_id=APP["id"])
    provider.broker_rules = Mock(return_value=visible)
    # The ordinary hosted provider MUST NOT query full native membership.
    provider.queue = Mock(side_effect=AssertionError("full GraphQL membership forbidden in runner"))
    check = pending(binding, event)
    provider.checks = Mock(return_value={"total_count": 1, "check_runs": [check]})
    initial = b.verify_pending(check, APP, event, NOW1)
    return provider, event, binding, initial


def verify(provider, event, binding, initial):
    return h.recheck(binding, initial, provider, APP, event, clock=lambda: NOW1,
                     read_commit=provider.read_commit, change=provider.change)


class HostedBrokerTest(unittest.TestCase):
    def test_early_event_is_identity_only_requires_config_no_check_or_members(self):
        provider, event, binding, initial = cohort()
        self.assertEqual(h.genuine_event(provider.event, provider.env, provider.checked, provider,
                                             provider.read_commit), event)
        provider.checks.assert_not_called()
        provider.queue.assert_not_called()
        self.assertNotIn("entries", event)
        provider.run_record["status"] = "queued"
        provider.run_listing["workflow_runs"][0]["status"] = "queued"
        self.assertEqual(h.genuine_event(provider.event, provider.env, provider.checked, provider,
                                         provider.read_commit), event)
        with self.assertRaises(ValueError):
            h.genuine_event(provider.event, {**provider.env, "GITHUB_JOB":"wrong"}, provider.checked,
                            provider, provider.read_commit)
        with self.assertRaises(ValueError):
            h.genuine_event(provider.event, {**provider.env, "GITHUB_JOB":"foundation-integrity"},
                            provider.checked, provider, provider.read_commit)
        provider.run_record["status"] = "in_progress"
        provider.run_listing["workflow_runs"][0]["status"] = "in_progress"
        for bad in ("", "{}", json.dumps({**APP, "id": 15368}), json.dumps({**APP, "repository_id": 3})):
            with self.assertRaises((ValueError, KeyError)):
                h.genuine_event(provider.event, {**provider.env, h.APP_ENV: bad}, provider.checked,
                                provider, provider.read_commit)
        wrong = deepcopy(provider.event)
        wrong["merge_group"]["base_ref"] = "refs/heads/main"
        with self.assertRaises(ValueError):
            h.genuine_event(wrong, provider.env, provider.checked, provider, provider.read_commit)
        provider.commits[G2]["parents"] = [{"sha": B}, {"sha": H1}]
        with self.assertRaises(ValueError):
            h.genuine_event(provider.event, provider.env, provider.checked, provider, provider.read_commit)

    def test_bounded_wait_only_absent_check_then_exact_pending_never_needs_success(self):
        provider, event, binding, initial = cohort()
        actual_check = provider.checks.return_value
        provider.checks.side_effect = [{"total_count": 0, "check_runs": []}, actual_check]
        elapsed = [0]
        proof = h.wait_for_authority(provider, APP, event, clock=lambda: NOW1,
                                     monotonic=lambda: elapsed[0], sleep=lambda n: elapsed.__setitem__(0, elapsed[0]+n))
        self.assertEqual(proof, initial)
        self.assertEqual(elapsed[0], h.POLL_SECONDS)
        provider.checks.side_effect = None
        provider.checks.return_value = {"total_count": 0, "check_runs": []}
        with patch.object(h, "WAIT_SECONDS", 10):
            with self.assertRaisesRegex(ValueError, "bounded wait"):
                h.wait_for_authority(provider, APP, event, clock=lambda: NOW1,
                                     monotonic=lambda: elapsed[0], sleep=lambda n: elapsed.__setitem__(0, elapsed[0]+n))
        self.assertEqual(elapsed[0], 15)
        provider.checks.return_value = actual_check
        with self.assertRaisesRegex(ValueError, "bounded wait"):
            h.wait_for_authority(provider, APP, event, clock=lambda: NOW1,
                                 monotonic=iter([0, h.WAIT_SECONDS + 1]).__next__)
        for change in (
            lambda r: r.update(status="completed", conclusion="success"),
            lambda r: r["app"].update(id=15368),
            lambda r: r.update(started_at="2026-12-30T09:59:00Z"),
            lambda r: r["output"].update(summary="{}"),
        ):
            row = deepcopy(actual_check["check_runs"][0])
            change(row)
            provider.checks.return_value = {"total_count": 1, "check_runs": [row]}
            with self.assertRaises(ValueError):
                h.wait_for_authority(provider, APP, event, clock=lambda: NOW1)
        provider.checks.return_value = {"total_count": 2, "check_runs": actual_check["check_runs"]}
        with self.assertRaises(ValueError):
            h.wait_for_authority(provider, APP, event, clock=lambda: NOW1)
        provider.queue.assert_not_called()

    def test_recheck_exact_rest_source_and_same_authority_without_full_graphql(self):
        provider, event, binding, initial = cohort()
        result = verify(provider, event, binding, initial)
        self.assertEqual(result, {"binding": binding, "status": "verified", "current_base": B,
                                  "landed_prefix": [], "broker": initial})
        self.assertGreaterEqual(provider.checks.call_count, 2)
        self.assertGreaterEqual(provider.broker_rules.call_count, 2)
        provider.queue.assert_not_called()

    def test_current_authority_allows_only_actual_landed_prefix_and_fresh_bound_check(self):
        provider, event, binding, initial = cohort()
        # Keep complete signed source evidence, as in the real isolated pilot.
        provider.refs["heads/" + h.q.PILOT] = G1
        provider.prs[1].update(state="closed", merged=True, merge_commit_sha=G1)
        next_check = pending(binding, event, seq=2, at="2026-12-30T10:01:09Z", prefix=[G1])
        provider.checks.return_value = {"total_count": 1, "check_runs": [next_check]}
        result = verify(provider, event, binding, initial)
        self.assertEqual(result["current_base"], G1)
        self.assertEqual(result["landed_prefix"], [G1])
        self.assertEqual(result["broker"]["check_id"], initial["check_id"])
        provider.prs[1]["merge_commit_sha"] = G2
        with self.assertRaises(ValueError):
            verify(provider, event, binding, initial)

    def test_independent_source_hold_ref_inventory_rule_and_supersession_fail_even_with_pending_app(self):
        cases = (
            lambda v: v.prs[2].update(draft=True),
            lambda v: v.prs[1].update(title="Do not merge"),
            lambda v: v.prs[2].update(changed_files=2),
            lambda v: v.commits[H1]["commit"]["verification"].update(verified=False),
            lambda v: v.refs.update({"heads/pilot-source-2": H1}),
            lambda v: v.refs.update({"heads/" + h.q.PILOT: H1}),
            lambda v: v.queue_id.configure_mock(return_value="replacement"),
            lambda v: v.broker_rules.return_value["pilot"].update(projection_sha256="f"*64),
            lambda v: v.review_rows[2].append(v.review(2, H2, 22, "CHANGES_REQUESTED", "late hold")),
            lambda v: v.run_record.update(run_attempt=2),
            lambda v: v.commits[G1]["parents"].reverse(),
        )
        for mutate in cases:
            provider, event, binding, initial = cohort()
            mutate(provider)
            with self.subTest(mutate=mutate), self.assertRaises((ValueError, KeyError)):
                verify(provider, event, binding, initial)

    def test_late_wrong_replaced_stale_or_edited_app_check_cannot_report_green(self):
        for mutate in (
            lambda r: r.update(id=777),
            lambda r: r.update(conclusion="failure", status="completed"),
            lambda r: r["app"].update(slug="wrong"),
            lambda r: r["output"].update(summary=json.dumps({**json.loads(r["output"]["summary"]),
                         "observation_sha256": "f"*64})),
        ):
            provider, event, binding, initial = cohort()
            first = provider.checks.return_value
            late = deepcopy(first)
            mutate(late["check_runs"][0])
            provider.checks.side_effect = [first, late]
            with self.assertRaises(ValueError):
                verify(provider, event, binding, initial)
        provider, event, binding, initial = cohort()
        elapsed = iter([0, b.TTL_SECONDS+1])
        with self.assertRaisesRegex(ValueError, "freshness budget"):
            h.recheck(binding, initial, provider, APP, event, clock=lambda: NOW1,
                      monotonic=lambda: next(elapsed), read_commit=provider.read_commit, change=provider.change)

    def test_ci_pair_actual_entrypoints_use_v3_binding_and_initial_witness_for_final(self):
        provider, event, binding, initial = cohort()
        env = {**provider.env, "CI_PAIR": json.dumps(binding), "CI_QUEUE_AUTHORITY": json.dumps(initial)}
        with patch.dict(os.environ, env, clear=True), patch.object(ci_pair, "event", return_value=provider.event), \
                patch.object(ci_pair, "checkout", return_value=provider.checked), \
                patch.object(h, "HostedProvider", return_value=provider), \
                patch.object(h, "genuine_event", return_value=event) as early, \
                patch.object(h, "bind", return_value=(binding, initial)) as bind, \
                patch.object(h, "recheck", return_value=verify(provider, event, binding, initial)) as check:
            for stage in ("queue-event", "bind", "queue-receipt"):
                with patch("sys.argv", ["ci_pair", stage]), contextlib.redirect_stdout(io.StringIO()) as output:
                    ci_pair.main()
                    if stage == "queue-event":
                        self.assertEqual(json.loads(output.getvalue()), event)
                    elif stage == "bind":
                        vals = dict(line.split("=", 1) for line in output.getvalue().strip().splitlines())
                        self.assertEqual(json.loads(vals["pair"]), binding)
                        self.assertEqual(json.loads(vals["authority"]), initial)
                        self.assertEqual(vals["head"], G2)
                    else:
                        self.assertEqual(json.loads(output.getvalue())["broker"], initial)
            self.assertEqual(early.call_count, 2)
            bind.assert_called_once()
            check.assert_called_once()
            self.assertEqual(ci_pair.bound_checkout(), binding)
        self.assertTrue(ci_pair.group_hosted_context(env))
        for bad in ({**env, h.APP_ENV:"{}"}, {**env, "GITHUB_REF":"refs/heads/main"},
                    {**env, "GITHUB_EVENT_NAME":"push"}, {**env, "GITHUB_RUN_ATTEMPT":"2"}):
            self.assertFalse(ci_pair.group_hosted_context(bad))
        studio = {**env, "GITHUB_JOB":"studio", "MIX_ENV":"test", "TEST_DATABASE_HOST":"127.0.0.1",
                  "TEST_DATABASE_PORT":str(exunit_ci.STUDIO_PORT), "TEST_DATABASE_USERNAME":"new_you_test",
                  "TEST_DATABASE_NAME":"new_you_test"}
        self.assertEqual(studio_hosted_test.hosted_context(studio), "99:1")
        with self.assertRaises(ValueError):
            studio_hosted_test.hosted_context({**studio, h.APP_ENV: "{}"})

    def test_default_token_never_queries_full_queue_and_identity_has_exact_real_repo(self):
        provider = h.HostedProvider()
        with self.assertRaisesRegex(ValueError, "does not establish complete"):
            provider.queue()
        good = {"data":{"repository":{"databaseId":h.q.REPO_ID, "nameWithOwner":h.q.REPO,
                                          "mainQueue":None, "mergeQueue":{"id":"native"}}}}
        for value in (good, {**good,"errors":[{"type":"FORBIDDEN"}]},
                      {"data":{"repository":{**good["data"]["repository"],"mainQueue":{"id":"active"}}}}):
            with patch.object(h.subprocess, "check_output", return_value=json.dumps(value)) as api:
                if value == good:
                    self.assertEqual(provider.queue_id(), "native")
                    self.assertNotIn("entries", " ".join(api.call_args.args[0]))
                else:
                    with self.assertRaises(ValueError):
                        provider.queue_id()
