"""Pure ordinary source-H check lifecycle; no actual provider/credentials."""
from copy import deepcopy
from contextlib import redirect_stdout, redirect_stderr
from io import StringIO
import json
from datetime import timedelta
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tools import merge_group_prequeue as p, merge_group_broker as b
from tools import merge_group_policy as policy, merge_group_broker_contract as contract
from tests.test_merge_group_attestation import FakeProvider
from tests.test_merge_group_external_v3 import V3Provider, APP, H, G, PR, RUN, CLOCK, APP_ARGS, RULESET, APP_QUERY, FOUNDATION_QUERY
from tests.test_merge_group_broker import Clock


class Provider(V3Provider):
    def __init__(self):
        super().__init__(ordinary=True)
        self.identity=APP
        self.check_rows=[]
        self.preview_authority=[]
        self.writes=[]
        self.hide=False
        self.late=None
        self.clock=Clock()
        self.clock.value=CLOCK

    def queue(self):
        full=deepcopy(self.queue_row["pilotQueue"])
        return {"id":full["id"],"entries":full["entries"]}

    def run(self,number):
        return self.get(f"actions/runs/{number}")

    def rules(self,queue_id,app_id):
        if isinstance(app_id,str):
            return FakeProvider.rules(queue_id,app_id)
        visible={}
        for row in ("main_rule","rule"):
            value=deepcopy(getattr(self,row))
            value.pop("bypass_actors",None);value.pop("current_user_can_bypass",None)
            visible[row]=value
        return policy.capture_broker(self.repo,self.main,visible["main_rule"],self.main_effective,
            self.tip,visible["rule"],self.effective,queue_id,authority_app_id=app_id)

    def reviews(self,pr):
        return self.pages(f"pulls/{pr}/reviews?per_page=100")

    def checks(self,head):
        return deepcopy(self.check_rows if head==H else self.preview_authority)

    def create_prequeue_check(self,payload):
        p.validate_write_payload(payload,True)
        self.writes.append(("create",deepcopy(payload)))
        row={**deepcopy(payload),"id":700,"conclusion":None,"completed_at":None,
             "app":{"id":APP["id"],"slug":APP["slug"],"owner":{"login":b.ORG,"id":b.ORG_ID,"type":"Organization"}}}
        if self.hide:
            self.late=row
            raise ValueError("synthetic delayed create")
        self.check_rows.append(row)
        return deepcopy(row)

    def update_prequeue_check(self,ident,payload):
        p.validate_write_payload(payload,False)
        assert ident==700
        self.writes.append(("update",deepcopy(payload)))
        self.check_rows[0].update(deepcopy(payload))
        return deepcopy(self.check_rows[0])


class OrdinaryPrequeueTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)/"canonical"
        self.patch=patch.object(b,"canonical_state_root",return_value=self.root)
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def qualify(self,api):
        with p.custody(APP,H,self.root) as journal:
            return p.qualify(api,APP,PR,H,RUN,journal,clock=api.clock)

    def test_actual_ordinary_pending_then_terminal_same_h_source_check(self):
        api=Provider()
        result=self.qualify(api)
        self.assertEqual(result["status"],"ordinary_prequalification_completed")
        self.assertEqual(api.check_rows[0]["head_sha"],H)
        self.assertEqual(api.check_rows[0]["conclusion"],"success")
        self.assertEqual([k for k,_ in api.writes],["create","update"])
        initial,terminal=p.owned(api.check_rows[0],APP,H)
        self.assertEqual(terminal["schema"],p.FINAL)
        self.assertEqual(initial["admission"]["binding"]["sha"],G)
        self.assertEqual(initial["admission"]["binding"]["kind"],"integration-pair-v1")
        self.assertEqual(self.qualify(api)["status"],"already_completed_readback_only")
        self.assertEqual(len(api.writes),2)
        # Group verifier must never accept an ordinary H check/witness.
        with self.assertRaises(ValueError):
            b.owned_authority(api.check_rows[0],APP,H)

    def test_independent_admin_ready_cli_requires_current_terminal_source_h_and_scope(self):
        api=Provider();self.qualify(api)
        class AdminRead:
            def __init__(self,api):self.api=api
            def __getattr__(self,key):return getattr(self.api,key)
            def queue(self,pr):return deepcopy(self.api.queue_row)
            def get(self,path):
                if path==f"commits/{H}/check-runs?{APP_QUERY}":
                    return {"total_count":len(self.api.check_rows),"check_runs":deepcopy(self.api.check_rows)}
                if path==f"commits/{G}/check-runs?{APP_QUERY}":
                    return {"total_count":len(self.api.preview_authority),"check_runs":deepcopy(self.api.preview_authority)}
                if path=="check-runs/700":return deepcopy(self.api.check_rows[0])
                return self.api.get(path)
            def fresh(self,path):return self.get(path.removesuffix("?includes_parents=false"))
        def ready():
            args=["prequeue-ready","--ruleset",str(RULESET),"--pr",str(PR),"--head",H,
                  "--run",str(RUN),*APP_ARGS]
            with redirect_stdout(StringIO()) as out,redirect_stderr(StringIO()) as err:
                rc=p.external.main(args,AdminRead(api))
            return rc,out.getvalue(),err.getvalue()
        rc,out,err=ready()
        self.assertEqual(rc,0,err)
        self.assertEqual(json.loads(out)["status"],"exact_ordinary_ready_for_separate_native_enqueue")
        self.assertEqual(json.loads(out)["authority_check"],700)
        self.assertEqual(len(api.writes),2)
        original=api.get
        reads=0
        def late_foundation(path):
            nonlocal reads
            if path==f"commits/{G}/check-runs?{FOUNDATION_QUERY}":
                reads+=1
                if reads==3:
                    api.foundation_preview_rows.append(deepcopy(api.check))
            return original(path)
        with patch.object(api,"get",side_effect=late_foundation):
            self.assertEqual(ready()[0],1)
        self.assertEqual(reads,3)
        self.assertEqual(len(api.writes),2)
        api.foundation_preview_rows=[]
        api.preview_authority=[deepcopy(api.check_rows[0])]
        self.assertEqual(ready()[0],1)
        api.preview_authority=[]
        api.review_rows[1]["state"]="DISMISSED"
        self.assertEqual(ready()[0],1)
        self.assertEqual(len(api.writes),2)

    def test_unknown_delayed_create_stays_held_across_fresh_invocations(self):
        api=Provider();api.hide=True
        with self.assertRaises(ValueError):
            self.qualify(api)
        self.assertEqual([k for k,_ in api.writes],["create"])
        with self.assertRaisesRegex(ValueError,"creation uncertain"):
            self.qualify(api)
        api.check_rows.append(api.late)
        with self.assertRaisesRegex(ValueError,"creation uncertain"):
            self.qualify(api)
        with self.assertRaises(ValueError):
            self.qualify(api)
        self.assertEqual(len(api.writes),1)
        self.assertEqual(api.check_rows[0]["status"],"in_progress")

    def test_wrong_source_required_check_scope_or_policy_never_posts(self):
        for mutate in (
            lambda a:a.foundation_head_rows.clear(),
            lambda a:a.foundation_preview_rows.append(deepcopy(a.check)),
            lambda a:a.preview_authority.append({}),
            lambda a:a.pr.update(title="DO NOT MERGE"),
            lambda a:a.review_rows[0].update(body="{}"),
            lambda a:a.review_rows[1].update(state="DISMISSED"),
            lambda a:a.review_rows[0].update(submitted_at="2026-12-31T10:09:59Z"),
            lambda a:a.rule.update(updated_at="2026-12-31T11:00:00Z"),
            lambda a:a.queue_row["pilotQueue"]["entries"].update(totalCount=2,nodes=[{},{}]),
        ):
            with self.subTest(mutation=mutate):
                api=Provider();mutate(api)
                with self.assertRaises((ValueError,KeyError)):
                    self.qualify(api)
                self.assertEqual(api.writes,[])

    def test_actual_allowed_single_native_predecessor_binding(self):
        from tests.test_merge_group_broker import Fake
        from tests.test_merge_group_ci import B
        api=Fake()
        queue=api.queue()
        queue["entries"]["nodes"]=queue["entries"]["nodes"][:1]
        queue["entries"]["totalCount"]=1
        observed=api.rules(queue["id"],APP["id"])
        prior=p.prior_queue(api,APP,2,B,observed,api.clock(),queue)
        self.assertEqual(prior,[api.binding["entries"][0]])
        with self.assertRaises(ValueError):
            p.prior_queue(api,APP,1,B,observed,api.clock(),queue)

    def test_fresh_late_hold_rejects_and_revokes_same_pending_check(self):
        api=Provider()
        original=api.create_prequeue_check
        def create(payload):
            row=original(payload)
            api.pr["title"]="DO NOT MERGE"
            return row
        with patch.object(api,"create_prequeue_check",side_effect=create):
            with self.assertRaises(ValueError):
                self.qualify(api)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertFalse(any(v.get("conclusion")=="success" for _,v in api.writes))

    def test_late_competing_foundation_context_blocks_terminal_ordinary_green(self):
        api=Provider()
        original=api.create_prequeue_check
        def create(payload):
            row=original(payload)
            # Initial source-H Foundation was unique. A late competing P
            # context must fail final checks, not permit a stale H green.
            api.foundation_preview_rows.append(deepcopy(api.check))
            return row
        with patch.object(api,"create_prequeue_check",side_effect=create):
            with self.assertRaisesRegex(ValueError,"required-check commit ambiguous"):
                self.qualify(api)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertFalse(any(v.get("conclusion")=="success" for _,v in api.writes))

    def test_stale_previously_green_current_scope_revokes_without_repost(self):
        api=Provider()
        self.qualify(api)
        api.pr.update(title="DNM")
        with self.assertRaises(ValueError):
            self.qualify(api)
        self.assertEqual(api.check_rows[0]["conclusion"],"failure")
        self.assertEqual(sum(k=="create" for k,_ in api.writes),1)
        self.assertEqual(sum(v.get("conclusion")=="success" for _,v in api.writes),1)


if __name__ == "__main__":
    unittest.main()
