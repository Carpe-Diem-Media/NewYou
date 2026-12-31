"""Private isolated pilot ordinary source-H App check.

Distinct from the actual native merge_group G admission. This operator
qualifies exactly one current ordinary source, tested preview and authenticated
prior scope/approval before allowing the App's own required ordinary check
to become green. It never enqueues, merges, changes protections or certifies
main, never treats an ordinary check as a group receipt, never writes a
check on the preview commit. Actual provider H semantics must be qualified
by the isolated pilot before this is used.
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import timedelta
import os
from pathlib import Path
import re
import stat
import sys
import time

from tools import merge_group_broker as broker, merge_group_attestation as external
from tools import merge_group_broker_contract as contract, merge_group_ci as q, merge_group_policy as policy

BEGIN = "newyou-queue-ordinary-prequeue-begin/v1"
FINAL = "newyou-queue-ordinary-prequeue-final/v1"
FAIL = "newyou-queue-ordinary-prequeue-failure/v1"
JOURNAL = "newyou-queue-ordinary-prequeue-custody/v1"
PREFIX = "newyou-queue-prequalification/v1:"
TITLE = "WELL-571 ordinary source-H prequalification"
NAME = contract.CHECK_NAME
ALLOWED_PRIOR = 1
TTL = 60
require, same = broker.require, broker.same


def digest(value):
    return policy.digest(value)


def date(value):
    return broker.when(value)


def external_id(admission):
    return PREFIX + digest(admission)


def proof_shape(doc, app, head):
    require(isinstance(doc, dict) and set(doc) == {
        "schema", "app", "admission", "admission_sha256", "observed_at"}
        and doc["schema"] == BEGIN and same(doc["app"], app)
        and doc["admission_sha256"] == digest(doc["admission"])
        and policy.timestamp(doc["observed_at"]) == doc["observed_at"],
        "wrong exact ordinary prequeue begin witness")
    contract.app_config(app)
    a = doc["admission"]
    require(isinstance(a, dict) and set(a) == {
        "binding", "member", "policy", "queue_id", "prior", "scope_review",
        "approval_review", "scope_sha256", "plane_decision", "foundation", "coverage", "artifacts"}
        and a["binding"]["kind"] == "integration-pair-v1"
        and a["binding"]["base_ref"] == q.PILOT and a["binding"]["head"] == head
        and a["binding"]["repository_id"] == a["binding"]["head_repository_id"] == q.REPO_ID
        and a["binding"]["repository"] == a["binding"]["head_repository"] == q.REPO
        and a["member"]["pr"] == a["binding"]["pr"] and a["member"]["source_head"] == head
        and a["foundation"]["head_sha"] == head and a["foundation"]["app"]["id"] == broker.ACTIONS_APP
        and a["foundation"]["status"] == "completed" and a["foundation"]["conclusion"] == "success"
        and policy.validate_broker_policy(a["policy"], app["id"])["queue_id"] == a["queue_id"]
        and isinstance(a["prior"], list) and len(a["prior"]) <= ALLOWED_PRIOR
        and q.positive(a["scope_review"]) and q.positive(a["approval_review"])
        and a["scope_review"] < a["approval_review"]
        and policy.SHA256.fullmatch(a["scope_sha256"])
        and q.valid_uuid(a["plane_decision"]),
        "wrong ordinary exact prequeue admission shape")
    pair, member, coverage = a["binding"], a["member"], a["coverage"]
    require(set(pair) == {"kind","repository","pr","sha","tree","base","head","event_base",
                         "repository_id","head_repository_id","base_ref","head_repository","head_ref","run","attempt"}
            and all(q.valid_sha(pair[k]) for k in ("sha","tree","base","head","event_base"))
            and pair["event_base"] == pair["base"] and pair["head"] != pair["sha"]
            and pair["base"] != pair["head"] and q.ref_name(pair["head_ref"])
            and all(q.positive(pair[k]) for k in ("pr","run","attempt"))
            and set(member) == {"pr","source_head","path","blob"}
            and q.PILOT_PATH.fullmatch(member["path"]) and q.valid_sha(member["blob"])
            and a["foundation"]["name"] == external.FOUNDATION
            and q.positive(a["foundation"]["id"]) and q.positive(a["foundation"]["check_suite"]["id"])
            and set(coverage) == {"tests","files","shards","studio"}
            and all(q.positive(coverage[k]) for k in ("tests","files","shards"))
            and type(coverage["studio"]) is int and coverage["studio"] == 17
            and isinstance(a["artifacts"],list) and len(a["artifacts"]) >= 4
            and all(set(row) == {"id","sha256"} and q.positive(row["id"])
                    and policy.SHA256.fullmatch(row["sha256"]) for row in a["artifacts"])
            and len({row["id"] for row in a["artifacts"]}) == len(a["artifacts"]),
            "ordinary exact source binding/coverage identity differs")
    for prior in a["prior"]:
        external.member_binding(prior)
        require(prior["pr"] != pair["pr"] and prior["base"] == pair["base"],
                "ordinary prior is not disjoint current pilot predecessor")
    return a


def output(doc):
    raw = broker.compact(doc)
    require(len(raw.encode()) <= broker.MAX_SUMMARY, "ordinary prequeue witness exceeds size bound")
    return {"title": TITLE, "summary": raw}


def owned(row, app, head):
    broker.exact_check_owner(row, app, head)
    data = row.get("output", {})
    require(data.get("title") == TITLE and isinstance(data.get("summary"), str)
            and 0 < len(data["summary"].encode()) <= broker.MAX_SUMMARY,
            "ordinary prequeue check has wrong protocol")
    doc = q.strict_json(data["summary"])
    if doc.get("schema") == BEGIN:
        initial = doc
        require(row["status"] == "in_progress" and row.get("conclusion") is None
                and row.get("completed_at") is None, "ordinary prequeue pending status differs")
    elif doc.get("schema") in (FINAL, FAIL):
        initial = doc["begin"]
        conclusion = "success" if doc["schema"] == FINAL else "failure"
        keys = {"schema", "begin", "completed_at"} | ({"verified_at"} if conclusion == "success" else {"reason"})
        require(set(doc) == keys and row["status"] == "completed" and row["conclusion"] == conclusion
                and abs((date(row["completed_at"]) - date(doc["completed_at"])).total_seconds()) <= 2
                and policy.timestamp(doc["completed_at"]) == doc["completed_at"],
                "ordinary prequeue terminal witness/status differs")
        if conclusion == "success":
            require(policy.timestamp(doc["verified_at"]) == doc["verified_at"]
                    and date(initial["observed_at"]) <= date(doc["verified_at"]) <= date(doc["completed_at"])
                    and (date(doc["completed_at"]) - date(doc["verified_at"])).total_seconds() <= TTL,
                    "ordinary prequeue final observation stale")
        else:
            require(doc["reason"] == "ordinary_prequalification_unverified_or_superseded",
                    "wrong ordinary prequeue failure disposition")
    else:
        raise ValueError("not an ordinary source-H prequeue witness")
    a = proof_shape(initial, app, head)
    require(row.get("external_id") == external_id(a)
            and (date(row["started_at"])-date(initial["observed_at"])).total_seconds() >= -2,
            "ordinary prequeue check external identity or start differs")
    return initial, doc


def validate_write_payload(payload, create):
    """Explicitly separate ordinary check write schema from native G broker."""
    keys = {"name", "status", "external_id", "output"}
    require(isinstance(payload, dict) and payload.get("name") == NAME
            and isinstance(payload.get("external_id"), str) and payload["external_id"].startswith(PREFIX)
            and re.fullmatch(r"[0-9a-f]{64}", payload["external_id"][len(PREFIX):])
            and payload.get("output", {}).get("title") == TITLE,
            "wrong dedicated ordinary check write")
    document = q.strict_json(payload["output"]["summary"])
    if create:
        require(set(payload) == keys | {"head_sha", "started_at", "details_url"}
                and payload["status"] == "in_progress" and q.valid_sha(payload["head_sha"])
                and document.get("schema") == BEGIN,
                "ordinary source-H check may only begin pending")
        admission = proof_shape(document, document["app"], payload["head_sha"])
    else:
        require(set(payload) == keys | {"conclusion","completed_at"}
                and payload["status"] == "completed"
                and payload["conclusion"] in ("success","failure")
                and document.get("schema") == (FINAL if payload["conclusion"] == "success" else FAIL),
                "wrong ordinary terminal check update")
        initial = document["begin"]
        admission = proof_shape(initial, initial["app"], initial["admission"]["binding"]["head"])
    require(payload["external_id"] == external_id(admission), "ordinary prequeue write external ID differs")


class Journal(broker.Custody):
    """Same canonical App+SHA lock/journal namespace, no ordinary↔G fallback."""
    def read(self):
        self.validate()
        try:
            fd = os.open(self.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=self.directory)
        except FileNotFoundError:
            return None
        with os.fdopen(fd,"rb") as stream:
            meta = os.fstat(stream.fileno())
            require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                    and not meta.st_mode & 0o077 and meta.st_nlink == 1
                    and 0 < meta.st_size <= 16384,"unsafe ordinary prequeue custody journal")
            raw = stream.read(16385)
        require(len(raw) == meta.st_size,"ordinary prequeue journal changed")
        value = q.strict_json(raw.decode())
        require(isinstance(value, dict) and set(value) == {
            "schema","app","head","run","admission_sha256","initial_sha256","state","check_id"}
            and value["schema"] == JOURNAL and same(value["app"],self.identity)
            and value["head"] == self.group and q.positive(value["run"])
            and all(policy.SHA256.fullmatch(value[k]) for k in ("admission_sha256","initial_sha256"))
            and ((value["state"] == "create_intent" and value["check_id"] is None)
                 or (value["state"] in ("known","late_readback_held") and q.positive(value["check_id"]))),
            "wrong or mixed ordinary prequeue custody")
        return value

    def intent(self, initial):
        value={"schema":JOURNAL,"app":self.identity,"head":self.group,
               "run":initial["admission"]["binding"]["run"],"admission_sha256":initial["admission_sha256"],
               "initial_sha256":digest(initial),"state":"create_intent","check_id":None}
        self.store(value,None)
        return value

    def match(self,row,record,initial_only=False):
        initial,doc=owned(row,self.identity,self.group)
        require(record["run"] == initial["admission"]["binding"]["run"]
                and record["admission_sha256"] == initial["admission_sha256"]
                and record["initial_sha256"] == digest(initial)
                and (record["check_id"] is None or row["id"] == record["check_id"])
                and (not initial_only or doc["schema"] == BEGIN),
                "ordinary prequeue check is not bound to exact durable creation")
        return initial,doc

    def confirm(self,row,record):
        self.match(row,record,True)
        self.store({**record,"state":"known","check_id":row["id"]},record)

    def prior(self,row,run):
        record=self.read()
        if record is None:
            require(row is None,"unmanaged source-H App check cannot be adopted")
            return None
        require(record["run"] == run,"ordinary source-H already reserved for a different run")
        if record["state"] == "create_intent":
            if row is not None:
                self.match(row,record,True)
                self.store({**record,"state":"late_readback_held","check_id":row["id"]},record)
            raise ValueError("ordinary prior creation uncertain; no repost or completion")
        require(record["state"] == "known" and row is not None,
                "ordinary prior held or missing authority cannot be recreated")
        return self.match(row,record)

    def known(self,row):
        record=self.read()
        require(record is not None and record["state"] == "known","ordinary prequeue mutation lacks confirmed custody")
        return self.match(row,record)


@contextmanager
def custody(app, head, root=None):
    root = broker.canonical_state_root() if root is None else root
    with broker.single_writer(root,app,head) as lock:
        journal=Journal(lock.root,lock.directory,lock.lock,app,head,lock.lock_name)
        try:
            yield journal
        finally:
            journal.active=False


def prior_queue(api, app, target_pr, base, observed, start, queue):
    """At most one exact already queued, independently scoped pilot member."""
    require(isinstance(queue,dict) and q.text(queue.get("id"))
            and same(queue.get("configuration"),q.CONFIG),"ordinary current pilot queue configuration differs")
    c=queue["entries"]
    require(isinstance(c["nodes"],list) and type(c["totalCount"]) is int
            and c["totalCount"] == len(c["nodes"]) <= ALLOWED_PRIOR
            and c["pageInfo"]["hasNextPage"] is False,"ordinary prequeue queue admission is not empty or allowed singleton")
    if not c["nodes"]:
        return []
    actual=q.queue_entries(queue)[0]
    pr=actual["pullRequest"]
    require(pr["number"] != target_pr,"ordinary target is already queued")
    candidate=actual["headCommit"]["oid"]
    _,tree,parents=broker.commit_tuple(api,candidate)
    source=pr["headRefOid"]
    require(parents == [base,source],"existing allowed prior member is not exact current native spine")
    row,_=q.member_evidence_with_policy(
        {"candidate":candidate,"tree":tree,"base":base,"source_head":source},actual,api,start,observed,
        contract.SCOPE_KIND,lambda w,o:policy.verify_broker_policy(w,o,app["id"]),
        change=lambda node:broker.pilot_delta(api,node),commit_tree=lambda sha:broker.commit_tuple(api,sha))
    return [row]


def current_authority(api,app,qual,clock=broker.now_utc,monotonic=time.monotonic):
    started,mono=clock(),monotonic()
    p,pair,member=external.ordinary_source(api,qual["binding"]["pr"],qual["binding"]["head"])
    require(api.checks(pair["sha"]) == [], "ordinary preview already has ambiguous authority context")
    require(same(pair,{k:v for k,v in qual["binding"].items() if k not in ("run","attempt")})
            and same(member,qual["member"]),"ordinary current exact B/H/P/T or test source changed")
    record=api.get(f"actions/runs/{qual['record']['id']}")
    external.latest_pr_run(api,pair["pr"],pair["head"],record)
    require(same(record,qual["record"])
            and same(api.get(f"check-runs/{qual['foundation']['id']}"),qual["foundation"]),
            "ordinary latest exact Foundation changed")
    native=api.queue()
    observed=api.rules(native["id"],app["id"])
    prior=prior_queue(api,app,pair["pr"],pair["base"],observed,started,native)
    # Scope/approval follows the verified ordinary Foundation on H.
    reviews=api.reviews(pair["pr"])
    approval=q.ci_attestation.verify_native_review(p,reviews)
    scope,plane,scope_sha,cert=q.scope_review_with_policy(
        p,reviews,{"source_head":pair["head"]},member["path"],member["blob"],approval,started,observed,
        contract.SCOPE_KIND,lambda w,o:policy.verify_broker_policy(w,o,app["id"]))
    scope_row=next(row for row in reviews if row["id"] == scope)
    require(date(qual["foundation"]["completed_at"]) <= date(scope_row["submitted_at"]),
            "ordinary scope must follow actual exact Foundation success")
    # Actual current source, scope, queue and rule reread, after expensive
    # verification. A future G is independently verified under a new context.
    queue2=api.queue()
    policy2=api.rules(queue2["id"],app["id"])
    require(same(native,queue2) and same(observed,policy2),
            "ordinary prequeue live membership or policy changed")
    p2,pair2,m2=external.ordinary_source(api,pair["pr"],pair["head"])
    require(same(pair,pair2) and same(member,m2) and same(p,p2)
            and same(reviews,api.reviews(pair["pr"])),
            "ordinary prequeue source or independent scope/approval changed")
    external.latest_pr_run(api,pair["pr"],pair["head"],record)
    require(same(api.get(f"check-runs/{qual['foundation']['id']}"),qual["foundation"])
            and api.checks(pair["sha"]) == [],
            "ordinary actual required source-H check or preview authority context changed")
    external.ordinary_foundation_context(api,qual["foundation"],pair["head"],pair["sha"])
    broker.snapshot_age(started,mono,clock,monotonic)
    admission={"binding":qual["binding"],"member":member,"policy":cert,"queue_id":native["id"],"prior":prior,
               "scope_review":scope,"approval_review":approval["id"],"scope_sha256":scope_sha,
               "plane_decision":plane,"foundation":qual["foundation"],"coverage":qual["coverage"],
               "artifacts":qual["artifacts"]}
    return admission,broker.iso(started)


def freshness(at,clock):
    require(0 <= (clock()-date(at)).total_seconds() <= TTL,"ordinary prequeue observation stale")


def sole(api,app,head,optional=False):
    rows=api.checks(head)
    require(isinstance(rows,list) and len(rows)<=1,"ordinary check inventory ambiguous")
    if not rows:
        require(optional,"ordinary App authority check missing")
        return None
    broker.exact_check_owner(rows[0],app,head)
    # Only the same ordinary protocol can enter this lifecycle.
    owned(rows[0],app,head)
    return rows[0]


def fail(api,app,head,journal,clock):
    row=sole(api,app,head)
    initial,previous=journal.known(row)
    if row["status"]=="completed" and row["conclusion"]=="failure":
        return
    stamp=broker.iso(clock())
    doc={"schema":FAIL,"begin":initial,"reason":"ordinary_prequalification_unverified_or_superseded",
         "completed_at":stamp}
    payload={"name":NAME,"status":"completed","conclusion":"failure","external_id":row["external_id"],
             "completed_at":stamp,"output":output(doc)}
    try:
        api.update_prequeue_check(row["id"],payload)
    except (OSError,ValueError):
        pass
    actual=sole(api,app,head)
    _,confirmed=journal.known(actual)
    require(actual["id"]==row["id"] and same(confirmed,doc)
            and actual["conclusion"]=="failure","ordinary stale authority revocation not verified; hold operator")


def qualify(api,app,pr,head,run,journal,clock=broker.now_utc):
    """One exact source-H App check; no actual queue mutation."""
    broker.validate_app(app)
    existing=sole(api,app,head,optional=True)
    # Never rerun the ordinary operator on a target already in the native
    # queue; the genuine group operator independently verifies that phase.
    native=api.queue()
    entries=native["entries"]
    require(isinstance(entries["nodes"],list) and type(entries["totalCount"]) is int
            and entries["totalCount"] == len(entries["nodes"])
            and entries["pageInfo"]["hasNextPage"] is False
            and not any(row.get("pullRequest",{}).get("number")==pr for row in entries["nodes"]),
            "ordinary target already queued or membership unknown; do not modify source check")
    try:
        prior=journal.prior(existing,run)
        qual=external.ordinary_evidence(api,pr,head,run)
        admission,stamp=current_authority(api,app,qual,clock)
        if prior is None:
            initial={"schema":BEGIN,"app":app,"admission":admission,
                     "admission_sha256":digest(admission),"observed_at":stamp}
            proof_shape(initial,app,head)
            intent=journal.intent(initial)
            require(sole(api,app,head,True) is None,"ordinary check appeared after durable creation intent")
            freshness(stamp,clock)
            journal.validate()
            payload={"name":NAME,"status":"in_progress","head_sha":head,"started_at":broker.iso(clock()),
                     "external_id":external_id(admission),
                     "details_url":f"https://github.com/{q.REPO}/actions/runs/{run}","output":output(initial)}
            try:
                sent=api.create_prequeue_check(payload)
            except (OSError,ValueError):
                sent=sole(api,app,head)
            row=sole(api,app,head)
            require(row["id"]==sent["id"] and same(owned(row,app,head)[0],initial),
                    "ordinary pending provider response differs")
            journal.confirm(row,intent)
        else:
            initial,doc=prior
            require(same(initial["admission"],admission),"ordinary known check is stale; review new exact source")
            row=existing
            if row["status"]=="completed":
                require(row["conclusion"]=="success" and doc["schema"]==FINAL,
                        "ordinary previous check terminal non-green; no retry")
                return {"status":"already_completed_readback_only","check_id":row["id"],"head":head,
                        "admission_sha256":digest(admission)}
        # Post-intent/actual check recheck of the ordinary source and review.
        latest,verified=current_authority(api,app,qual,clock)
        require(same(latest,admission),"ordinary source or current scope changed before green")
        row=sole(api,app,head)
        proof,doc=journal.known(row)
        require(same(proof,initial) and row["status"]=="in_progress",
                "ordinary actual pending check changed before green")
        external.ordinary_foundation_context(api,qual["foundation"],head,qual["binding"]["sha"])
        freshness(verified,clock)
        stamp2=broker.iso(clock())
        final={"schema":FINAL,"begin":initial,"verified_at":verified,"completed_at":stamp2}
        payload={"name":NAME,"status":"completed","conclusion":"success","external_id":row["external_id"],
                 "completed_at":stamp2,"output":output(final)}
        try:
            api.update_prequeue_check(row["id"],payload)
        except (OSError,ValueError):
            pass
        actual=sole(api,app,head)
        _,confirmed=journal.known(actual)
        require(actual["id"]==row["id"] and same(final,confirmed) and actual["conclusion"]=="success",
                "actual ordinary prequeue completion not confirmed")
        return {"status":"ordinary_prequalification_completed","check_id":actual["id"],"head":head,
                "admission_sha256":digest(admission)}
    except Exception:
        # Unknown creation remains held; never mutate an unconfirmed check.
        record=journal.read()
        if record is not None and record["state"]=="known":
            fail(api,app,head,journal,clock)
        raise


def main(argv=None,provider=None):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-id",type=int,required=True)
    parser.add_argument("--installation-id",type=int,required=True)
    parser.add_argument("--app-slug",required=True)
    parser.add_argument("--pr",type=int,required=True)
    parser.add_argument("--head",required=True)
    parser.add_argument("--run",type=int,required=True)
    parser.add_argument("--key-file",type=Path,required=True)
    parser.add_argument("--installation-selection-proof",type=Path,required=True)
    args=parser.parse_args(argv)
    try:
        app=broker.app_identity(args.app_id,args.installation_id,args.app_slug)
        require(q.positive(args.pr) and q.positive(args.run) and q.valid_sha(args.head),"wrong exact ordinary selector")
        require(not os.environ.get("GITHUB_ACTIONS") and not os.environ.get("RUNNER_ENVIRONMENT"),
                "private prequeue App operator forbidden in hosted jobs")
        with custody(app,args.head) as journal:
            api=provider or broker.enroll(app,args.key_file,
                selection=broker.read_private_selection(args.installation_selection_proof))
            require(same(api.identity,app),"actual dedicated App identity differs")
            result=qualify(api,app,args.pr,args.head,args.run,journal)
        print(broker.compact(result))
        return 0
    except Exception:
        print("WELL-571 ordinary prequeue HOLD: exact current qualification or check unavailable; do not enqueue.",
              file=sys.stderr)
        return 1


if __name__=="__main__":
    raise SystemExit(main())
