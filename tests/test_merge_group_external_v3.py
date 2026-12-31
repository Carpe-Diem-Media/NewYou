"""Pure exact external v3 operator fixtures, no actual provider mutations."""
from contextlib import redirect_stdout, redirect_stderr
from copy import deepcopy
from datetime import datetime, timezone, timedelta
from io import StringIO
import json
import unittest
from unittest.mock import patch
from urllib.parse import urlencode

from tools import merge_group_attestation as q, merge_group_broker as broker
from tools import merge_group_broker_contract as contract, exunit_ci as ci
from tests.test_merge_group_attestation import (
    FakeProvider, B, H, G, T, S, L, BLOB, PILOT_PATH, START, END, LANDED, STAMP,
    RUN, PR, RULESET, QUEUE_ID, REVIEWER, member,
)
from tests.test_merge_group_broker_contract import APP

BASE_TREE = "7" * 40
DECISION = "deadbeef-1234-1234-1234-123456789abc"
APP_ARGS = ["--app-id", str(APP["id"]), "--installation-id", str(APP["installation_id"]),
            "--app-slug", APP["slug"]]
APP_QUERY = urlencode({"check_name": contract.CHECK_NAME, "filter": "all", "per_page": 100})
FOUNDATION_QUERY = urlencode({"check_name": q.FOUNDATION, "filter": "all", "per_page": 100})
CLOCK = datetime(2027, 1, 1, tzinfo=timezone.utc)


class V3Provider(FakeProvider):
    def __init__(self, rejected=False, ordinary=False):
        super().__init__(rejected=rejected)
        self.ordinary = ordinary
        self.config = {"name": q.APP_VAR, "value": json.dumps(APP), "updated_at": START}
        for rows in (self.rule["rules"], self.effective):
            next(r for r in rows if r["type"] == "required_status_checks")["parameters"][
                "required_status_checks"].append({"context": contract.CHECK_NAME, "integration_id": APP["id"]})
        self.cert = q.policy.capture_broker(self.repo, self.main, self.main_rule, self.main_effective,
            self.tip, self.rule, self.effective, QUEUE_ID, authority_app_id=APP["id"], admin=True, actor=REVIEWER,
            native_configuration={"queue_id":QUEUE_ID,"configuration":self.queue_row["pilotQueue"]["configuration"]})
        self.commits[B] = self.commit_row(B, BASE_TREE, [])
        entry = member(self.cert)
        entry["scope_sha256"] = q.policy.digest(q.scope_expected(entry, self.cert, APP))
        self.review_rows[0]["body"] = json.dumps(q.scope_expected(entry, self.cert, APP))
        self.record_member = entry
        self.pr["merge_commit_sha"] = G if ordinary else self.pr["merge_commit_sha"]
        self.run["updated_at"] = END
        self.check["completed_at"] = END
        self.artifacts = []
        self.archives = {}
        self.app_rows = []
        self.foundation_head_rows = []
        self.foundation_preview_rows = []
        if ordinary:
            self.pr.update(state="open", merged=False, merged_at=None, merge_commit_sha=G)
            self.tip["commit"]["sha"] = B
            self.queue_row["pullRequest"].update(state="OPEN")
            self.run.update(event="pull_request",head_sha=H,head_branch="pilot/a",
                            pull_requests=[{"number":PR}])
            for j in self.jobs:
                j["head_sha"]=H
            self.check["head_sha"]=H
            self.foundation_head_rows=[self.check]
            self.pair = {"kind":"integration-pair-v1","repository":q.REPO,"pr":PR,
                         "repository_id":q.REPO_ID,"head_repository_id":q.REPO_ID,
                         "head_repository":q.REPO,"base_ref":q.PILOT,"head_ref":"pilot/a",
                         "base":B,"head":H,"sha":G,"tree":T,"event_base":B,"run":RUN,"attempt":1}
            self.coverage()
            self.raw_shard()
            # Current approval fixture for separately authorized prequeue.
            self.review_rows[0]["submitted_at"] = "2026-12-31T10:10:01Z"
            self.review_rows[1]["submitted_at"] = "2026-12-31T10:10:02Z"
        else:
            self.pair.update(kind=contract.PAIR_KIND, policy=self.cert, entries=[entry])
            self.by_name[q.ROUTE]["steps"].append(
                {"name":broker.ROUTE_UPLOAD,"status":"completed","conclusion":"success"})
            self.event = {"schema":contract.EVENT_KIND,"action":"checks_requested","event":"merge_group",
                          "repository":q.REPO,"repository_id":q.REPO_ID,"head_repository_id":q.REPO_ID,
                          "sha":G,"head":G,"tree":T,"event_base":B,"base_ref":q.PILOT,
                          "group_ref":self.pair["group_ref"],"run":RUN,"attempt":1,
                          "parents":[B,H],"run_started_at":q.policy.timestamp(START)}
            self.add_archive(f"queue-event-{RUN}-1",{"event.json":self.event})
            self.artifacts[-1]["created_at"]="2026-12-31T10:00:03Z"
            self.add_archive(f"queue-binding-{RUN}-1",{"binding.json":self.pair})
            short = {"binding":self.pair,"status":"verified","current_base":B,"landed_prefix":[]}
            admitted="2026-12-31T10:00:05Z"
            early=contract.make_authority(APP,self.pair,short,11,admitted,"2026-12-31T10:09:55Z")
            early_proof={"check_id":600,"external_id":contract.external_id(self.pair),"authority":early}
            late=contract.make_authority(APP,self.pair,short,12,admitted,"2026-12-31T10:10:10Z")
            current={"check_id":600,"external_id":contract.external_id(self.pair),"authority":late}
            completion="2026-12-31T10:10:20Z"
            if rejected:
                doc={"schema":broker.FAILURE_SCHEMA,"authority":late,
                     "reason":"actual_authority_unverified_or_superseded","completed_at":q.policy.timestamp(completion)}
            else:
                final={**short,"broker":early_proof}
                self.add_archive(f"queue-integration-{RUN}-1",{"queue.json":final})
                self.artifacts[-1]["created_at"]="2026-12-31T10:09:56Z"
                self.coverage()
                self.raw_shard()
                artifact_entries={a["name"]:a for a in self.artifacts}
                coverage=q.verify_coverage(self,self.pair,self.run,self.by_name,artifact_entries)
                proofs=[{"id":a["id"],"sha256":a["digest"][7:]} for a in self.artifacts[:3]]
                proofs.extend(coverage.pop("artifacts"))
                proofs.extend(q.raw_member_coverage(self,self.pair,self.run,self.by_name,
                                                   artifact_entries,[entry]))
                norm={"verdict":"complete","binding_sha256":q.policy.digest(self.pair),
                      "run":RUN,"attempt":1,"ordinary_tests":coverage["tests"],"studio_tests":coverage["studio"],
                      "coverage_sha256":q.policy.digest({"coverage":coverage,"artifacts":proofs})}
                decision=contract.authorize_completion(early_proof,final,self.run,self.check,norm,current,
                    expected_app=APP,event=self.event,now=q.timestamp(completion))
                doc={"schema":broker.FINAL_SCHEMA,"authority":late,"completion":decision,
                     "foundation":{"run":RUN,"attempt":1,"check_id":self.check["id"],"coverage":norm,"artifacts":proofs},
                     "completed_at":q.policy.timestamp(completion)}
            self.app_rows=[{"id":600,"name":contract.CHECK_NAME,"head_sha":G,"status":"completed",
                            "conclusion":"failure" if rejected else "success","started_at":"2026-12-31T10:00:06Z",
                            "completed_at":completion,"external_id":contract.external_id(self.pair),
                            "app":{"id":APP["id"],"slug":APP["slug"],"owner":{"login":broker.ORG,"id":broker.ORG_ID,
                                                                                 "type":"Organization"}},
                            "output":broker.output_for(doc)}]

    def add_archive(self,name,values):
        super().add_archive(name,values)
        self.artifacts[-1]["workflow_run"].update(head_sha=self.run["head_sha"],head_branch=self.run["head_branch"])

    def raw_shard(self):
        identity=self.plan["identities"][0]
        n=next(i for i,paths in enumerate(self.plan["shards"],1) if PILOT_PATH in paths)
        execution=[{"kind":"declared","identity":identity},
                   {"kind":"finished","identity":identity,"status":"passed","us":1},
                   {"kind":"module","file":PILOT_PATH,"status":"passed","us":1},
                   {"kind":"suite","mode":"execute","seed":self.plan["seed"],"max_cases":1}]
        self.add_archive(f"application-evidence-{n}-attempt-1",
                         {"job.json":{**self.pair,"runner":ci.CAPACITY+f"Test shard {n}"},
                          "events.jsonl":execution})

    def get(self,path):
        if path==f"actions/variables/{q.APP_VAR}":return deepcopy(self.config)
        if path==f"git/trees/{BASE_TREE}?recursive=1":
            return {"sha":BASE_TREE,"truncated":False,"tree":[deepcopy(r) for r in self.nodes if r["path"]!=PILOT_PATH]}
        if path==f"commits/{G}/check-runs?{APP_QUERY}":
            return {"total_count":len(self.app_rows),"check_runs":deepcopy(self.app_rows)}
        if path=="check-runs/600":return deepcopy(self.app_rows[0])
        if path==f"check-runs/{self.by_name[q.ROUTE]['id']}":
            return {"id":self.by_name[q.ROUTE]["id"],"head_sha":self.run["head_sha"],"name":q.ROUTE,
                    "app":{"id":q.GITHUB_ACTIONS_APP},"check_suite":{"id":210}}
        if self.ordinary:
            if path==f"commits/{H}/check-runs?{FOUNDATION_QUERY}":
                return {"total_count":len(self.foundation_head_rows),"check_runs":deepcopy(self.foundation_head_rows)}
            if path==f"commits/{G}/check-runs?{FOUNDATION_QUERY}":
                return {"total_count":len(self.foundation_preview_rows),"check_runs":deepcopy(self.foundation_preview_rows)}
            if path==f"actions/workflows/foundation-integrity.yml/runs?event=pull_request&head_sha={H}&per_page=100":
                return deepcopy(self.run_inventory)
            if path.startswith("git/ref/"):
                ref=path.removeprefix("git/ref/")
                sha={"heads/"+q.PILOT:B,"heads/pilot/a":H,f"pull/{PR}/head":H,f"pull/{PR}/merge":G}[ref]
                return {"ref":"refs/"+ref,"object":{"type":"commit","sha":sha}}
        return super().get(path)


class ExternalV3Test(unittest.TestCase):
    def cli(self,provider,mode="result",extra=()):
        args=[mode,"--ruleset",str(RULESET),*APP_ARGS]
        if mode=="prequal":
            args+=["--pr",str(PR),"--head",H,"--run",str(RUN),"--plane-decision",DECISION]
        else:
            args+=["--run",str(RUN),"--group",G]
            if mode=="rejected":args+=["--pr",str(PR)]
        actual=broker.authenticate_event
        with patch.object(broker,"authenticate_event",side_effect=lambda api,r: actual(api,r,clock=lambda:CLOCK)):
            with redirect_stdout(StringIO()) as out, redirect_stderr(StringIO()) as err:
                rc=q.main([*args,*extra],provider)
        return rc,out.getvalue(),err.getvalue()

    def test_actual_v3_result_independent_both_terminal_checks_then_exact_landing(self):
        api=V3Provider()
        rc,out,err=self.cli(api)
        self.assertEqual(rc,0,err)
        data=json.loads(out)
        self.assertEqual(data["schema"],q.BROKER_RESULT_KIND)
        self.assertEqual(data["status"],"landed")
        self.assertEqual(data["landed"][0]["merge_sha"],L)
        self.assertEqual(data["authority"]["check_id"],600)
        self.assertEqual(data["authority"]["current_base"],B)
        self.assertEqual(data["authority"]["landed_prefix"],[])
        self.assertEqual(data["coverage"]["tests"],8)
        self.assertEqual(data["human"],"NOT_CLAIMED")

    def test_actual_v3_negative_requires_terminal_app_failure_and_ejection(self):
        api=V3Provider(rejected=True)
        rc,out,err=self.cli(api,"rejected")
        self.assertEqual(rc,0,err)
        self.assertEqual(json.loads(out)["authority"]["conclusion"],"failure")
        self.assertEqual(json.loads(out)["negative_chronology"],"both_required_checks_non_green_before_removal")
        for value in ("success",None):
            api=V3Provider(rejected=True);api.app_rows[0]["conclusion"]=value
            self.assertEqual(self.cli(api,"rejected")[0],1)

    def test_foundation_first_ejection_distinguishes_later_app_non_green(self):
        api=V3Provider(rejected=True)
        removal=api.queue_row["pullRequest"]["timelineItems"]["nodes"][-1]
        # Actual Foundation failed at 10:10:00; the provider ejects at
        # 10:10:05; the independently authenticated App failure is 10:10:20.
        removal["createdAt"]="2026-12-31T10:10:05Z"
        rc,out,err=self.cli(api,"rejected")
        self.assertEqual(rc,0,err)
        result=json.loads(out)
        self.assertEqual(result["negative_chronology"],
                         "foundation_failure_before_removal_app_failure_confirmed_after")
        self.assertEqual(result["authority"]["conclusion"],"failure")
        removal["createdAt"]="2026-12-31T10:09:59Z"
        self.assertEqual(self.cli(api,"rejected")[0],1)

    def test_cumulative_app_later_prefix_rejects_same_tree_alternate_prior_merge(self):
        from tests.test_merge_group_broker_contract import candidate, pending
        from tests.test_merge_group_ci import G1, B as ROOT
        _,event,binding=candidate()
        # Foundation's final observation can correctly have no landed
        # prefix; the App independently observed G1 during later completion.
        f=pending(binding,event,seq=11,at="2026-12-30T10:01:25Z")
        a=pending(binding,event,seq=12,at="2026-12-30T10:01:50Z",prefix=[G1])
        def proof(row):
            return {"check_id":row["id"],"external_id":row["external_id"],
                    "authority":json.loads(row["output"]["summary"])}
        early,late=proof(f),proof(a)
        contract.recheck_pending(early,late)  # valid monotone observed prefix
        foundation=early["authority"]["observation"]
        terminal=late["authority"]["observation"]
        provider=FakeProvider()
        first,second=binding["entries"]
        l1,l2="8"*40,"9"*40
        # Both actual merge commits have exact TEST trees/ordered parents;
        # L1 is nonetheless not the G1 SHA actually observed by the App.
        provider.commits[l1]=provider.commit_row(l1,first["tree"],[ROOT,first["source_head"]])
        provider.commits[l2]=provider.commit_row(l2,second["tree"],[l1,second["source_head"]])
        prs=[{"state":"closed","merged":True,"merge_commit_sha":sha,"merged_at":LANDED} for sha in (l1,l2)]
        result=q.landed(provider,binding["entries"],prs,[{"completed_at":END}]*2,ROOT)
        q.verify_observed_landed_prefix(result,ROOT,foundation)  # old Foundation-only blind spot
        with self.assertRaisesRegex(q.GateError,"prefix differs"):
            q.verify_observed_landed_prefix(result,ROOT,foundation,terminal)
        # When the observed native G1 really is the preceding actual merge,
        # both authenticated observations pass, even if the tail SHA differs.
        provider.commits[G1]=provider.commit_row(G1,first["tree"],[ROOT,first["source_head"]])
        provider.commits[l2]=provider.commit_row(l2,second["tree"],[G1,second["source_head"]])
        prs[0]["merge_commit_sha"]=G1
        result=q.landed(provider,binding["entries"],prs,[{"completed_at":END}]*2,ROOT)
        q.verify_observed_landed_prefix(result,ROOT,foundation,terminal)
        with self.assertRaisesRegex(q.GateError,"prefix differs"):
            q.verify_observed_landed_prefix(result,ROOT,foundation,{**terminal,"current_base":ROOT})

    def test_v3_actual_app_scope_raw_receipt_and_chronology_fail_closed(self):
        for mutate in (
            lambda a:a.config.update(value=json.dumps({**APP,"id":100})),
            lambda a:a.queue_row["pilotQueue"]["configuration"].update(checkResponseTimeout=45),
            lambda a:a.app_rows[0]["app"].update(id=15368),
            lambda a:a.app_rows.append(deepcopy(a.app_rows[0])),
            lambda a:a.app_rows[0].update(head_sha=H),
            lambda a:a.app_rows[0].update(completed_at=START),
            lambda a:a.pr.update(merged_at="2026-12-31T10:10:15Z"),
            lambda a:a.artifacts[-1].update(digest="sha256:"+"0"*64),
            lambda a:a.review_rows[0].update(body="{}"),
        ):
            with self.subTest(mutation=mutate):
                api=V3Provider();mutate(api)
                self.assertEqual(self.cli(api)[0],1)

    def test_ordinary_prequalification_actual_h_required_check_and_p_raw_checkout(self):
        api=V3Provider(ordinary=True)
        rc,out,err=self.cli(api,"prequal")
        self.assertEqual(rc,0,err)
        result=json.loads(out)
        self.assertEqual(result["binding"]["kind"],"integration-pair-v1")
        self.assertEqual(result["binding"]["head"],H)
        self.assertEqual(result["binding"]["sha"],G)
        self.assertEqual(result["scope"]["schema"],contract.SCOPE_KIND)
        self.assertEqual(result["scope"]["policy"],api.cert)
        self.assertEqual(result["authority"],"DRAFT_ONLY_INDEPENDENT_APPROVAL_REQUIRED")
        for mutate in (
            lambda a:a.foundation_preview_rows.append(deepcopy(a.check)),
            lambda a:a.foundation_head_rows.clear(),
            lambda a:a.pr.update(title="DO NOT MERGE"),
            lambda a:a.queue_row["pullRequest"].update(isInMergeQueue=True),
            lambda a:a.artifacts[-1].update(digest="sha256:"+"0"*64),
        ):
            api=V3Provider(ordinary=True);mutate(api)
            self.assertEqual(self.cli(api,"prequal")[0],1)


if __name__ == "__main__":
    unittest.main()
