"""Pure synthetic protocol fixtures, not actual installed App or queue evidence."""
import copy
from datetime import datetime, timezone
import json
import unittest

from tools import merge_group_broker_contract as b, merge_group_ci as q, merge_group_policy as p
from tests.test_merge_group_ci import Provider, B, G1, G2, NODES
from tests.test_merge_group_policy import fixture, public_fixture


APP = {"id": 9999, "installation_id": 7777, "slug": "synthetic-pilot-authority",
       "repository_id": p.REPO_ID}
START = "2026-12-30T10:01:00Z"
ADMITTED = "2026-12-30T10:01:03Z"
NOW1 = datetime(2026, 12, 30, 10, 1, 10, tzinfo=timezone.utc)
NOW2 = datetime(2026, 12, 30, 10, 1, 50, tzinfo=timezone.utc)


def broker_data():
    data = fixture()
    check = {"context": p.BROKER_CHECK, "integration_id": APP["id"]}
    for rows in (data["pilot_rule"]["rules"], data["pilot_effective"]):
        next(r for r in rows if r["type"] == "required_status_checks")["parameters"][
            "required_status_checks"].append(dict(check))
    return data


def candidate():
    provider = Provider()
    data = broker_data()
    cert = p.capture_broker(**data, authority_app_id=APP["id"], admin=True, actor=p.ADMIN,
                            native_configuration={"queue_id":data["queue_id"],"configuration":q.CONFIG})
    visible = p.capture_broker(**public_fixture(data), authority_app_id=APP["id"])
    for reviews in provider.review_rows.values():
        scope = json.loads(reviews[0]["body"])
        scope.update(schema=b.SCOPE_KIND, policy=copy.deepcopy(cert))
        reviews[0]["body"] = json.dumps(scope)
    pairs = [q.member_evidence_with_policy(node, row, provider, b.when(START), visible, b.SCOPE_KIND,
                                          lambda w, o: p.verify_broker_policy(w, o, APP["id"]),
                                          provider.change, provider.read_commit)
             for node, row in zip(q.merge_spine(B, NODES[1], provider.read_commit),
                                  q.queue_entries(provider.queue()))]
    event = b.event_from_actual(provider.event, provider.env, provider.checked, START)
    binding = {k:v for k,v in q.event_identity(provider.event, provider.env, provider.checked).items()
               if k != "kind"}
    binding.update(kind=b.PAIR_KIND, base=B, queue_id="queue-1", entries=[r for r,_ in pairs], policy=cert)
    return provider, event, b.validate_broker_binding(binding, APP["id"])


def pending(binding, event, seq=1, at="2026-12-30T10:01:08Z", prefix=None):
    prefix = prefix or []
    receipt = {"binding": binding, "status": "verified",
               "current_base": prefix[-1] if prefix else binding["base"], "landed_prefix": prefix}
    witness = b.make_authority(APP, binding, receipt, seq, ADMITTED, at)
    return {"id": 101, "name": b.CHECK_NAME, "head_sha": binding["sha"],
            "app": {"id": APP["id"], "slug": APP["slug"]},
            "status": "in_progress", "conclusion": None, "completed_at": None,
            "started_at": "2026-12-30T10:01:05Z", "external_id": b.external_id(binding),
            "output": {"title": b.CHECK_TITLE, "summary": json.dumps(witness)}}


class BrokerContractTest(unittest.TestCase):
    def test_broker_policy_requires_both_exact_producers_not_legacy_single_check(self):
        data = broker_data()
        witness = p.capture_broker(**data, authority_app_id=APP["id"], admin=True, actor=p.ADMIN,
                            native_configuration={"queue_id":data["queue_id"],"configuration":q.CONFIG})
        public = p.capture_broker(**public_fixture(data), authority_app_id=APP["id"])
        self.assertEqual(p.verify_broker_policy(witness, public, APP["id"]), witness)
        with self.assertRaises(ValueError):
            p.capture_broker(**fixture(), authority_app_id=APP["id"])
        with self.assertRaises(ValueError):
            p.capture(**data)
        with self.assertRaises(ValueError):
            p.validate_policy(witness)
        with self.assertRaises(ValueError):
            p.capture_broker(**data, authority_app_id=15368)
        with self.assertRaises(ValueError):
            p.capture_broker(**data, authority_app_id=88)

    def test_full_founder_graph_configuration_exact_revision_separate_from_public_rest(self):
        data=broker_data()
        full={"queue_id":data["queue_id"],"configuration":copy.deepcopy(q.CONFIG)}
        cert=p.capture_broker(**data,authority_app_id=APP["id"],admin=True,actor=p.ADMIN,
                              native_configuration=full)
        observed=p.capture_broker(**public_fixture(data),authority_app_id=APP["id"])
        self.assertEqual(cert["schema"],p.BROKER_ADMIN_KIND)
        self.assertEqual(cert["native_configuration"]["configuration"],q.CONFIG)
        self.assertEqual(cert["rest_configuration"],p.REST_CONFIG)
        self.assertEqual(observed["rest_configuration"],p.REST_CONFIG)
        self.assertNotIn("native_configuration",observed)
        self.assertEqual(cert["native_configuration"]["pilot_rule_revision"],observed["pilot"]["updated_at"])
        self.assertEqual(p.verify_broker_policy(cert,observed,APP["id"]),cert)
        with self.assertRaises(ValueError):
            p.capture_broker(**data,authority_app_id=APP["id"],admin=True,actor=p.ADMIN)
        with self.assertRaises(ValueError):
            p.capture_broker(**public_fixture(data),authority_app_id=APP["id"],native_configuration=full)
        for bad in ({"queue_id":"elsewhere","configuration":q.CONFIG},
                    {"queue_id":data["queue_id"],"configuration":{**q.CONFIG,"checkResponseTimeout":45}}):
            with self.assertRaises(ValueError):
                p.capture_broker(**data,authority_app_id=APP["id"],admin=True,actor=p.ADMIN,native_configuration=bad)
        for mutate in (
            lambda a:a.update(schema="newyou-pilot-broker-admin-policy/v1"),
            lambda a:a.pop("native_configuration"),
            lambda a:a["native_configuration"].update(pilot_rule_revision="2026-12-30T09:00:00.000000+00:00"),
            lambda a:a["native_configuration"].update(pilot_projection_sha256="0"*64),
            lambda a:a["rest_configuration"].update(check_response_timeout_minutes=2700),
        ):
            altered=copy.deepcopy(cert);mutate(altered)
            with self.assertRaises(ValueError):
                p.verify_broker_policy(altered,observed,APP["id"])

    def test_genuine_event_artifact_shape_and_provider_identity(self):
        provider, event, binding = candidate()
        self.assertEqual(b.verify_event(event, provider.run_record, provider.checked), event)
        provider.run_record["status"] = "queued"
        with self.assertRaisesRegex(ValueError, "authenticated assigned job"):
            b.verify_event(event, provider.run_record, provider.checked)
        active = q.active_job_observation(provider.run_record, provider, q.ROUTE_JOB)
        self.assertEqual(b.verify_event(event, provider.run_record, provider.checked, active, q.ROUTE_JOB), event)
        wrong = copy.deepcopy(active); wrong["check"]["app"]["id"] = 333
        with self.assertRaises(ValueError):
            b.verify_event(event, provider.run_record, provider.checked, wrong, q.ROUTE_JOB)
        provider.run_record["status"] = "in_progress"
        self.assertEqual(b.match_event(binding, event, APP), binding)
        for altered in ({**event, "kind": "merge-group-pair-v3"}, {**event, "action": "opened"},
                        {**event, "parents": [B, G2]}, {**event, "run": 100},
                        {**event, "tree": "a"*40}, {**event, "base_ref": "main"}):
            with self.subTest(altered=altered), self.assertRaises(ValueError):
                b.verify_event(altered, provider.run_record, provider.checked)

    def test_actual_app_in_progress_check_binds_exact_immutable_admission(self):
        _, event, binding = candidate()
        check = pending(binding,event)
        proof = b.select_pending({"total_count":1,"check_runs":[check]}, APP, event, NOW1)
        self.assertEqual(proof["authority"]["binding"], binding)
        self.assertEqual(proof["check_id"], 101)
        cases = (
            lambda c: c.update(status="completed", conclusion="success"),
            lambda c: c["app"].update(id=15368),
            lambda c: c["app"].update(slug="wrong"),
            lambda c: c.update(head_sha="e"*40),
            lambda c: c.update(external_id="wrong"),
            lambda c: c.update(name="Foundation Integrity"),
            lambda c: c["output"].update(summary="{}"),
        )
        for mutate in cases:
            changed=copy.deepcopy(check); mutate(changed)
            with self.subTest(mutation=mutate), self.assertRaises(ValueError):
                b.verify_pending(changed, APP, event, NOW1)
        for listing in ({"total_count":0,"check_runs":[]},
                        {"total_count":2,"check_runs":[check,check]},
                        {"total_count":2,"check_runs":[check]}):
            with self.assertRaises(ValueError):
                b.select_pending(listing,APP,event,NOW1)

    def test_stale_or_forged_observed_membership_is_not_green(self):
        _, event, binding = candidate()
        for at, now in (("2026-12-30T10:01:08Z", datetime(2026,12,30,10,2,20,tzinfo=timezone.utc)),
                        ("2026-12-30T10:03:00Z", NOW1)):
            with self.assertRaisesRegex(ValueError,"stale"):
                b.verify_pending(pending(binding,event,at=at),APP,event,now)
        with self.assertRaisesRegex(ValueError,"timestamps"):
            b.verify_pending(pending(binding,event,at="2026-12-30T09:59:00Z"),APP,event,NOW1)
        check=pending(binding,event)
        for mutation in (
            lambda w: w.update(binding_sha256="f"*64),
            lambda w: w["binding"].update(run=100),
            lambda w: w["observation"].update(active_entries=[]),
            lambda w: w["observation"].update(policy_sha256="b"*64),
            lambda w: w["observation"].update(landed_prefix=[G2]),
            lambda w: w["app"].update(installation_id=88),
        ):
            bad=copy.deepcopy(check)
            witness=json.loads(bad["output"]["summary"]);mutation(witness)
            # Even recomputing the visible hash cannot create correct underlying scope or membership.
            witness["observation_sha256"]=p.digest(witness["observation"])
            bad["output"]["summary"]=json.dumps(witness)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                b.verify_pending(bad,APP,event,NOW1)

    def test_final_foundation_requires_same_check_and_monotone_valid_prefix(self):
        _,event,binding=candidate()
        old=b.verify_pending(pending(binding,event),APP,event,NOW1)
        newer=b.verify_pending(pending(binding,event,seq=2,at="2026-12-30T10:01:45Z",prefix=[G1]),APP,event,NOW2)
        self.assertEqual(b.recheck_pending(old,newer),newer)
        with self.assertRaises(ValueError):
            b.recheck_pending(newer,old)
        with self.assertRaises(ValueError):
            b.recheck_pending(old,{**newer,"check_id":102})
        same_seq=b.verify_pending(pending(binding,event,seq=1,at="2026-12-30T10:01:45Z",prefix=[G1]),APP,event,NOW2)
        with self.assertRaisesRegex(ValueError,"edited"):
            b.recheck_pending(old,same_seq)

    def test_completion_requires_full_actual_foundation_proof_before_app_success(self):
        provider,event,binding=candidate()
        initial=b.verify_pending(pending(binding,event),APP,event,NOW1)
        final=b.verify_pending(pending(binding,event,seq=2,at="2026-12-30T10:01:45Z",prefix=[G1]),APP,event,NOW2)
        receipt={"binding":binding,"status":"verified","current_base":G1,"landed_prefix":[G1],"broker":final}
        run={**provider.run_record,"status":"completed","conclusion":"success",
             "updated_at":"2026-12-30T10:01:50Z"}
        check={"id":80,"name":"Foundation Integrity","head_sha":G2,"app":{"id":15368},
               "check_suite":{"id":run["check_suite_id"]},"status":"completed","conclusion":"success",
               "completed_at":"2026-12-30T10:01:49Z"}
        coverage={"verdict":"complete","binding_sha256":p.digest(binding),"run":binding["run"],
                  "attempt":binding["attempt"],"ordinary_tests":2076,"studio_tests":17,"coverage_sha256":"a"*64}
        now3=datetime(2026,12,30,10,1,55,tzinfo=timezone.utc)
        current=b.verify_pending(pending(binding,event,seq=3,at="2026-12-30T10:01:52Z",prefix=[G1]),APP,event,now3)
        result=b.authorize_completion(initial,receipt,run,check,coverage,current,
                                      expected_app=APP,event=event,now=now3)
        self.assertEqual(result["status"],"eligible_after_independent_live_verification")
        for run_change,check_change,cov_change in (
            ({"status":"in_progress","conclusion":None},{},{}),
            ({"run_attempt":2},{},{}),
            ({"id":100},{},{}),
            ({"run_started_at":"2026-12-30T10:01:02Z"},{},{}),
            ({},{"app":{"id":APP["id"]}},{}),
            ({},{"conclusion":"failure"},{}),
            ({},{"completed_at":"2026-12-30T10:03:00Z"},{}),
            ({},{},{"studio_tests":0}),
            ({},{},{"binding_sha256":"f"*64}),
        ):
            with self.subTest(run=run_change,check=check_change,coverage=cov_change),self.assertRaises(ValueError):
                b.authorize_completion(initial,receipt,{**run,**run_change},{**check,**check_change},
                                       {**coverage,**cov_change},current,expected_app=APP,event=event,now=now3)
        tampered=copy.deepcopy(receipt)
        tampered["broker"]["authority"]["observation"]["active_entries"]=[]
        with self.assertRaises(ValueError):
            b.authorize_completion(initial,tampered,run,check,coverage,current,expected_app=APP,event=event,now=now3)
        pre=b.verify_pending(pending(binding,event,seq=3,at="2026-12-30T10:01:47Z",prefix=[G1]),APP,event,now3)
        between=b.verify_pending(pending(binding,event,seq=3,at="2026-12-30T10:01:49Z",prefix=[G1]),APP,event,now3)
        for replay in (final, pre, between):
            with self.assertRaisesRegex(ValueError,"post-Foundation"):
                b.authorize_completion(initial,receipt,run,check,coverage,replay,
                                       expected_app=APP,event=event,now=now3)
        with self.assertRaisesRegex(ValueError,"stale"):
            b.authorize_completion(initial,receipt,run,check,coverage,current,
                                   expected_app=APP,event=event,
                                   now=datetime(2026,12,30,10,3,0,tzinfo=timezone.utc))
        with self.assertRaisesRegex(ValueError,"exact Foundation"):
            b.authorize_completion(initial,receipt,{**run,"head_branch":"different"},check,coverage,current,
                                   expected_app=APP,event=event,now=now3)


if __name__=="__main__":
    unittest.main()
