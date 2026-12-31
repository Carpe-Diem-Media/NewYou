"""NewYou's DevCore protocol and local execution evidence validation."""

from collections import Counter
from contextlib import contextmanager
import hashlib
import json
import os
import platform
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory

from tools import exunit_ci as ci
from tools import parallel_admission, dual_verification_lease as dual

ADAPTER = ".devcore/verify"
VERSION = "1.3.1"
RELEASE = "41765e14e55a37fea8d4ed2d0c52034f698df84d"
SHA256 = "7ec4597f8f4ddbc1c82a17f8bea43c8c71d97fae86931ee3b8d51b50e2009406"
TAILWIND_VERSION = "4.3.3"
TAILWIND_SHA256 = "dc61b3ac6b8c9ca874c0cc4c57b2409791a64c5540404ca5f5367360babc313a"
PROTOCOL = 1
REGISTRY = Path(".local/state/devcore-verification-v1")
PORTS = range(55434, 55438)
DATABASE = "new_you_test"
ALLOCATION = re.compile("[0-9a-f]{32}")


def executable():
    path = shutil.which("devcore-project")
    ci.require(path is not None and Path(path).resolve() == Path.home() / ".local/bin/devcore-project",
               "reviewed user-local DevCore is missing or shadowed")
    with open(path, "rb") as handle:
        ci.require(hashlib.file_digest(handle, "sha256").hexdigest() == SHA256,
                   f"installed DevCore digest differs from reviewed v{VERSION}")
    version = subprocess.check_output([path, "--version"], text=True, timeout=10)
    ci.require(version.strip() == f"devcore-project {VERSION}", "required DevCore version is unavailable")
    help_text = subprocess.check_output([path, "verify", "--help"], text=True, timeout=10)
    ci.require(help_text.startswith("usage: devcore-project verify "), "required DevCore capability is unavailable")
    return path


def database_environment(allocation, *, dual_binding=None):
    value = {name: os.environ.get("DEVCORE_VERIFY_DB_" + name)
             for name in ("HOST", "PORT", "ROLE", "NAME", "PASSWORD", "ID")}
    ports=PORTS
    if dual_binding is not None:
        row,state,profile=dual_binding
        expected=[a for a in dual.registered_allocations(state) if a["identity"]==allocation]
        ci.require(len(expected)==1 and expected[0].get("creation")=="verified"
                   and isinstance(expected[0].get("pg_scope"),dict) and not expected[0].get("cleanup_intent",False)
                   and value["PORT"]==str(expected[0]["port"]),
                   "dual database endpoint is not the exact owned live allocation")
        ports=profile["ports"]
    ci.require(value["HOST"] == "127.0.0.1" and value["PORT"] in set(map(str, ports))
               and value["ROLE"] == value["NAME"] == DATABASE and value["PASSWORD"]
               and value["ID"] == allocation and ALLOCATION.fullmatch(allocation or ""),
               "invalid DevCore disposable database allocation")
    os.environ.update(TEST_DATABASE_HOST=value["HOST"], TEST_DATABASE_PORT=value["PORT"],
                      TEST_DATABASE_USERNAME=value["ROLE"], TEST_DATABASE_NAME=value["NAME"],
                      TEST_DATABASE_PASSWORD=value["PASSWORD"], NEWYOU_DISPOSABLE_TEST_ID=allocation)
    if dual_binding is not None:
        ci.require(not any(os.environ.get(key) for key in ("NEWYOU_DOT_DB_RECORD","NEWYOU_DOT_DB_RECORD_SHA256",
                   "NEWYOU_CAMPAIGN_BINDING","PHX_SERVER","NEW_YOU_PORT")),
                   "dual canonical database cannot share persistent/campaign/server context")
        os.environ.update(NEWYOU_EXECUTION_LANE=row["lane"],NEWYOU_DUAL_LANE_LEASE=row["lease"],
                          NEWYOU_DUAL_GENERATION=state["generation"])
    else:
        ci.require(not any(os.environ.get(key) for key in
                   ("NEWYOU_EXECUTION_LANE","NEWYOU_DUAL_LANE_LEASE","NEWYOU_DUAL_GENERATION")),
                   "ordinary database cannot use a dual marker")


def response(evidence, phase):
    return json.loads((evidence / phase / "output.json").read_text())


def dual_response(evidence, phase):
    """Read a dual phase only through bounded, private exact evidence."""
    dual.directory(evidence)
    return dual.evidence_json(evidence / phase / "output.json")[0]


def dual_evidence(run):
    registry=dual.directory(dual.engine_registry_root())
    ci.require(isinstance(run,Path) and run.parent==registry and run.resolve()==run
               and re.fullmatch("run-[0-9a-f]{32}",run.name),"unexpected exact dual evidence location")
    dual.directory(run)
    record,_=dual.evidence_json(run/"state.json")
    ci.require(isinstance(record,dict) and run.name=="run-"+str(record.get("generation")),
               "dual evidence generation differs")
    return record,dual_response(run/"evidence","verify")


def require_dual_ordinals(results):
    ci.require(all(isinstance(result,dict) and type(result.get("shard")) is int for result in results),
               "invalid retained dual shard ordinal type")


def verify_inventory(discovery, shards, allocations, units, results, source, generation, seed):
    expected, _, _ = ci.observe(discovery, "discover", seed)
    ci.require({identity[0] for identity in expected} == set(units)
               and Counter(file for files in shards for file in files) == Counter(units.keys())
               and len(shards) == len(allocations) == len(results)
               and len(shards) in (1, 2, 4) and all(shards)
               and len(set(allocations)) == len(allocations), "incorrect local inventory or allocation")
    observed = Counter()
    timings = {}
    for index, (files, allocation, result) in enumerate(zip(shards, allocations, results), 1):
        binding = dict(protocol=PROTOCOL, source=source, generation=generation, seed=seed,
                       shard=index, allocation=allocation, units=files, status="executed")
        ci.require(all(result.get(key) == value for key, value in binding.items()),
                   "stale or mismatched shard evidence")
        completed, durations, _ = ci.observe_shard(result["events"], seed, expected, files, index)
        observed.update(completed)
        timings.update({file: max(1, duration) for file, duration in durations.items()})
    ci.require(observed == expected, "execution identities differ from independent inventory")
    return len(observed), timings


def validate_receipt(record, verdict, source, base, seed, deep):
    ci.require(record.get("source") == source, "DevCore candidate differs from handoff")
    ci.require(record.get("state") == "completed" and record.get("cleanup") == "clean",
               "DevCore execution or cleanup incomplete")
    generation = record.get("generation", "")
    allocations = record.get("allocations", [])
    ci.require(ALLOCATION.fullmatch(generation) and len(allocations) in (1, 2, 4)
               and len({row["port"] for row in allocations}) == len(allocations)
               and len({row["identity"] for row in allocations}) == len(allocations)
               and len({row["id"] for row in allocations}) == len(allocations)
               and all(row["port"] in PORTS and row["creation"] == "absent"
                       and ALLOCATION.fullmatch(row["identity"])
                       and re.fullmatch("[0-9a-f]{64}", row["id"]) for row in allocations),
               "DevCore allocation evidence incomplete")
    expected = dict(protocol=PROTOCOL, status="complete", source=source, base=base,
                    generation=generation, seed=seed, deep=deep,
                    allocations=[row["identity"] for row in allocations])
    ci.require(all(verdict.get(key) == value for key, value in expected.items())
               and type(verdict.get("tests")) is int and verdict["tests"] > 0,
               "NewYou verification evidence missing or stale")
    return {"generation": generation, "workers": len(allocations), "tests": verdict["tests"],
            "seed": seed, "deep": deep, "devcore_release": RELEASE, "devcore_sha256": SHA256}


def retained_unit_blobs(checkout,source,units):
    work=Path(checkout)
    ci.require(work.resolve()==work and dual.git_identity(work)==source,"retained dual source checkout differs")
    entries={}
    lines=subprocess.check_output(["/usr/bin/git","ls-tree","-r",source["head"],"--","test"],cwd=work,
                                  env=dual.git_environment(),text=True,timeout=20).splitlines()
    for line in lines:
        meta,path=line.split("\t",1)
        mode,kind,blob=meta.split()
        if path in units and kind=="blob" and mode in ("100644","100755"):
            entries[path]=blob
    ci.require(entries==units,"retained dual discovered file blobs differ from actual source")


def retained_paging_frame(frame,row,admission=None, *, floor="setup"):
    """Replay raw bracket and custody; only accepted capacity gates prove capacity.

    Failed admission polls and the initial execution observation are measured
    paging points, not permissions for heavy work. The separate accepted
    before-execution gate must still prove raw reserve, disk and pressure.
    """
    before,after,start,_,_,end,available,_=dual.paging_bracket(frame)
    scope=frame.get("scope_observation")
    ci.require(isinstance(scope,dict) and ci.ci_pair.same_json(scope.get("scope"),row["scope"])
               and all(type(scope.get(k)) is int and scope[k]==0 for k in ("swap","oom","oom_kill"))
               and type(scope.get("current")) is int and 0<=scope["current"]<=row["scope"]["memory_max"]
               and type(scope.get("anon")) is int and 0<=scope["anon"]<=row["scope"]["memory_max"]
               and type(frame.get("disk_free")) is int and frame["disk_free"]>=0
               and type(frame.get("cpus")) is int and frame["cpus"]>0
               and isinstance(frame.get("affinity"),list) and frame["affinity"]
               and isinstance(frame.get("cpu_limits"),list),"retained dual resource scope or metrics differ")
    ci.require(floor in ("observation","setup","runtime"),"unknown retained capacity gate")
    if floor!="observation":
        ci.require(available>=dual.HOST_MEMORY
                   and frame["disk_free"] >= (5*dual.GIB if floor=="runtime" else dual.DISK_FLOOR),
                   "retained dual accepted capacity hard reserve differs")
    if floor=="setup":
        ci.require(all(mem<=1 and io<=5 for mem,io in frame["paging_pressure"]),
                   "retained dual accepted capacity pressure differs")
    if admission is not None:
        ci.require(all(ci.ci_pair.same_json(frame[k],admission[k]) for k in ("cpus","affinity","cpu_limits")),
                   "retained dual CPU quota or affinity changed")
    return before,after,start,end



# The first-anchor semantics belong only to this exact released executable.
# This is not a version-only check and never admits a historical live mode.
QUIET_PREFLIGHT_ANCHOR_RELEASE = {
    "version": "1.5.2",
    "release": "35344b66fa47db4528edb4bacc9f6c3495faadf1",
    "sha256": "7cdfabe56193a1db65efad87c1c8fe1ccff31282658c4bf8064e168c80734d59",
}


def quiet_preflight_anchor(row,record, *, historical=False):
    """Select the exact meter; old clean evidence can be inspected only explicitly.

    Historical replay is paging analysis of the retained archive, not a
    current canonical receipt, owner/engine authorization or physical cleanup.
    """
    ci.require(type(historical) is bool,"unknown retained paging replay route")
    if historical:
        ci.require(ci.ci_pair.same_json(record.get("engine_pin"),dual.HISTORICAL_RELEASE_V151)
                   and record.get("state")=="completed" and record.get("cleanup")=="clean"
                   and row.get("status")=="clean" and row.get("drained") is True,
                   "historical paging replay requires exact v1.5.1 completed clean custody")
        dual.validate_row(row,{"mode":row["mode"]},row["lane"])
        op=row["operation"]
        ci.require(dual.legacy.identifier(row["mode"]) and isinstance(op,dict)
                   and op["kind"]=="engine" and op["phase"]=="clean"
                   and op["generation"]==record.get("generation") and dual.legacy.identifier(op["generation"])
                   and dual.legacy.valid_identity(op["launch"]) and op["launch"]==record.get("owner")
                   and record.get("checkout")==row["checkout"]
                   and record.get("source")=={k:row["binding"][k] for k in ("head","tree")}
                   and record.get("profile")=="dual-four-"+row["lane"]
                   and record.get("lane")==row["lane"] and record.get("consumer_mode")==row["mode"]
                   and record.get("lane_lease")==row["lease"]
                   and ci.ci_pair.same_json(record.get("scope"),row["scope"])
                   and ci.ci_pair.same_json(record.get("seed"),row["seed"])
                   and ci.ci_pair.same_json(record.get("deep"),row["deep"])
                   and ci.ci_pair.same_json(record.get("requested_workers"),row["requested"]),
                   "historical paging replay is not bound to its exact clean archived lane")
        return False
    ci.require(ci.ci_pair.same_json(QUIET_PREFLIGHT_ANCHOR_RELEASE,dual.approved_pin()),
               "quiet first-preflight anchor release is not the approved engine pin")
    ci.require(ci.ci_pair.same_json(record.get("engine_pin"),QUIET_PREFLIGHT_ANCHOR_RELEASE),
               "retained paging evidence is not from the approved first-anchor engine pin")
    return True


def replay_dual_paging(run,evidence,row,record,hashes, *, historical=False):
    """Bind whole-operation origin, complete preflight and actual setup frames.

    Runtime resource frames remain the signed engine's measured evidence;
    independently verify raw counter/clock/whole hard cap and scope invariants.
    Do not claim to infer the engine's forced-vs-periodic scheduling from logs.
    """
    quiet_first=quiet_preflight_anchor(row,record,historical=historical)
    origin=row["swap_witness"]
    dual.validate_dual_paging(origin,aligned=True)
    dual.require_dual_prelaunch_budget(origin)
    ci.require(dual.same_consumer_witness(origin,record.get("consumer_swap_witness")),
               "retained dual whole-operation consumer origin differs")
    preflight,sha=dual.evidence_json(run/"exact-profile-preflight.json")
    hashes["exact-profile-preflight.json"]=sha
    ci.require(isinstance(preflight,dict) and set(preflight)=={"profile","requested","samples","paging"}
               and preflight["profile"]==record["profile"] and type(preflight["requested"]) is int
               and preflight["requested"]==row["requested"] and isinstance(preflight["samples"],list)
               and len(preflight["samples"])==25,"retained dual preflight incomplete")
    samples=preflight["samples"]
    current=origin
    for i,frame in enumerate(samples):
        retained_paging_frame(frame,row,samples[0])
        if i:
            ci.require(4.5<=frame["paging_after_at"]-samples[i-1]["observed_at"]
                       and frame["observed_at"]-samples[i-1]["paging_after_at"]<=6.0,
                       "retained dual preflight cadence differs")
        current=(dual.dual_preflight_first_sample(current,frame) if quiet_first and i==0
                 else dual.dual_paging_step(current,frame,prelaunch=True))
    ci.require(119.9<=samples[-1]["paging_after_at"]-samples[0]["observed_at"]
               and samples[-1]["observed_at"]-samples[0]["paging_after_at"]<=125
               and dual.same_consumer_witness(current,preflight["paging"]),
               "retained dual preflight witness differs")
    admission_points,sha=dual.evidence_json(run/"exact-profile-admission-points.json")
    hashes["exact-profile-admission-points.json"]=sha
    ci.require(isinstance(admission_points,dict) and set(admission_points)=={"profile","generation","points"}
               and admission_points["profile"]==record["profile"]
               and admission_points["generation"]==record["generation"]
               and isinstance(admission_points["points"],list) and 1<=len(admission_points["points"])<=32,
               "retained dual atomic admission observations missing or foreign")
    admitted=None
    for index,point in enumerate(admission_points["points"]):
        ci.require(isinstance(point,dict) and set(point)=={"current","paging_before","paging_after","accepted"}
                   and type(point["accepted"]) is bool
                   and point["accepted"]==(index==len(admission_points["points"])-1)
                   and dual.same_consumer_witness(current,point["paging_before"]),
                   "retained dual atomic admission point changed or reset history")
        frame=point["current"]
        _,_,_,end=retained_paging_frame(frame,row,samples[0],
                                        floor="setup" if point["accepted"] else "observation")
        ci.require(end-samples[-1]["paging_after_at"]<=5,"retained dual admission window expired")
        current=dual.dual_paging_step(current,frame,prelaunch=True)
        ci.require(dual.same_consumer_witness(current,point["paging_after"]),
                   "retained dual atomic admission point witness differs")
        if point["accepted"]:admitted=dict(frame,paging=current)
    ci.require(ci.ci_pair.same_json(admitted,record.get("admission")),
               "retained dual admitted capacity endpoint differs from actual registry")
    admitted_paging=current
    resources,sha=dual.evidence_json(evidence/"resources.json")
    hashes["resources.json"]=sha
    ci.require(isinstance(resources,dict) and set(resources)=={"profile","baseline","samples",
               "prelaunch_paging","admission_paging","paging_origin_bytes"}
               and resources["profile"]==record["profile"] and type(resources["paging_origin_bytes"]) is int
               and resources["paging_origin_bytes"]==origin["origin"]
               and isinstance(resources["samples"],list) and resources["samples"],
               "retained dual resource origin or evidence missing")
    baseline=resources["baseline"]
    point,sha=dual.evidence_json(evidence/"exact-profile-execution-baseline.json")
    hashes["exact-profile-execution-baseline.json"]=sha
    ci.require(isinstance(point,dict) and set(point)=={"profile","generation","phase","accepted","current","paging_before","paging"}
               and point["profile"]==record["profile"] and point["generation"]==record["generation"]
               and point["phase"]=="execution-baseline" and point["accepted"] is True
               and ci.ci_pair.same_json(point["current"],baseline)
               and dual.same_consumer_witness(admitted_paging,point["paging_before"]),
               "retained dual first execution point differs or is incomplete")
    retained_paging_frame(baseline,row,floor="observation")
    current=dual.dual_paging_step(admitted_paging,baseline,prelaunch=True)
    ci.require(dual.same_consumer_witness(current,resources["prelaunch_paging"])
               and dual.same_consumer_witness(current,point["paging"]),
               "retained dual execution baseline reset the original paging budget")
    stages=["before-execution","post-describe",
            *[f"before-focus-{i}" for i in dual.expected_focus_indices(row)],"before-databases"]
    ci.require({p.name for p in evidence.glob("exact-profile-*.json")}==
               {"exact-profile-execution-baseline.json",*(f"exact-profile-{name}.json" for name in stages)},
               "retained dual setup stage inventory differs")
    timeline=[]
    last_stage=baseline["observed_at"]
    for name in stages:
        path=evidence/f"exact-profile-{name}.json"
        stage,sha=dual.evidence_json(path);hashes[path.name]=sha
        ci.require(isinstance(stage,dict) and set(stage)=={"profile","generation","phase","accepted","current","paging"}
                   and stage["profile"]==record["profile"] and stage["generation"]==record["generation"]
                   and stage["phase"]==name and stage["accepted"] is True,
                   "retained dual setup capacity stage missing or foreign")
        frame=stage["current"]
        _,_,start,end=retained_paging_frame(frame,row,admitted)
        ci.require(start>=last_stage,"retained dual setup stage order differs")
        last_stage=end
        timeline.append((start,frame,stage["paging"],True))
    phases={"admitted":0,"preparing":1,"running":2,"verifying":3}
    prior_phase=0
    last_sample=baseline["observed_at"]
    seen=set()
    for frame in resources["samples"]:
        phase=frame.get("phase") if isinstance(frame,dict) else None
        ci.require(phase in phases and phases[phase]>=prior_phase,"retained dual runtime phase order differs")
        prior_phase=phases[phase];seen.add(phase)
        _,_,start,end=retained_paging_frame(frame,row,admitted,floor="runtime")
        ci.require(start>=last_sample,"retained dual runtime samples reordered")
        last_sample=end
        timeline.append((start,frame,None,phase in ("admitted","preparing")))
    ci.require({"running","verifying"}<=seen,"retained dual canonical runtime evidence incomplete")
    last_counter=baseline["swap_out"];last_time=baseline["observed_at"]
    finished_setup=False
    for _,frame,witness,setup in sorted(timeline,key=lambda item:item[0]):
        before,after,start,_,_,end,_,_=dual.paging_bracket(frame)
        ci.require(start>=last_time and before>=last_counter
                   and 0<=after-origin["origin"]<dual.DUAL_PAGING_HARD_MAX,
                   "retained dual runtime counter, clock or original hard budget differs")
        if setup:
            ci.require(not finished_setup,"retained dual setup after canonical execution")
            current=dual.dual_paging_step(current,frame,prelaunch=False)
            if witness is not None:
                dual.validate_dual_paging(witness,aligned=True)
                ci.require(ci.ci_pair.same_json(current,witness),"retained dual setup paging witness differs")
        else:
            finished_setup=True
        last_counter,last_time=after,end
    final_setup=dual.validate_dual_paging(resources["admission_paging"],aligned=True)
    ci.require(ci.ci_pair.same_json(current,final_setup),"retained dual setup witness was reset or incomplete")
    return {"origin_bytes":origin["origin"],"last_bytes":last_counter,
            "cumulative_bytes":last_counter-origin["origin"],"preflight_samples":len(samples),
            "resource_samples":len(resources["samples"]),"setup_stages":stages}


def dual_receipt(record,verdict,row,run):
    """Reconstruct the exact completed receipt from retained private source
    artifacts, not from a mutable positive summary. Hash every consumed file.
    """
    registry=dual.directory(dual.engine_registry_root())
    ci.require(isinstance(run,Path) and run.parent==registry and run.resolve()==run
               and run.name=="run-"+str(record.get("generation")),"unexpected exact dual evidence location")
    dual.directory(run)
    actual,state_sha=dual.evidence_json(run/"state.json")
    ci.require(ci.ci_pair.same_json(actual,record),"canonical dual registry changed")
    profile=dual.validate_engine_record(actual,row,terminal=True)
    source=actual["source"];generation=actual["generation"];seed=row["seed"]
    evidence=dual.directory(run/"evidence")
    hashes={"state.json":state_sha}
    paging=replay_dual_paging(run,evidence,row,actual,hashes)
    common=common_request(actual,profile,evidence)
    described=phase_artifacts(evidence,"describe",common,hashes)
    ci.require(described.get("focus_indices")==dual.expected_focus_indices(row)
               and all(type(index) is int for index in described["focus_indices"]),
               "retained descriptor omitted exact focused inventory")
    ci.require(actual.get("cache") in ("hit","miss","cold"),"missing exact cache disposition")
    if actual["cache"]!="hit":
        prepared=phase_artifacts(evidence,"prepare",common,hashes)
        ci.require(prepared.get("status")=="prepared","retained preparation failed")
    else:
        ci.require(dual.legacy.strict_stat(evidence/"prepare") is None,"unexpected cache-hit preparation artifact")
    focused=replay_focus(row,actual,profile,evidence,hashes)
    capacity=phase_artifacts(evidence,"capacity-before-canonical-db",dict(common,stage="before-canonical-db"),hashes)
    ci.require(capacity.get("status")=="accepted","canonical whole-operation capacity evidence missing")
    plan,plan_sha=dual.evidence_json(evidence/"plan.json")
    hashes["plan.json"]=plan_sha
    ci.require(isinstance(plan,dict) and set(plan)=={"source","shards","weights_us","allocations"}
               and plan["source"]==source,"wrong retained canonical plan")
    allocations=actual["allocations"]
    keys=("identity","id","port","name","pg_scope","start_intent")
    ci.require(isinstance(plan["allocations"],list) and len(plan["allocations"])==len(allocations)
               and all(p.get("creation")=="verified" and all(p.get(k)==a.get(k) for k in keys)
                       for p,a in zip(plan["allocations"],allocations)),"canonical allocation plan differs")
    ids=[a["identity"] for a in allocations]
    discovery=phase_artifacts(evidence,"discover",dict(common,allocation=ids[0]),hashes)
    ci.require(discovery.get("allocation")==ids[0],"retained discovery allocation differs")
    units=discovery.get("units")
    ci.require(isinstance(units,dict) and units and all(ci.test_file(file) and isinstance(blob,str)
               and re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}",blob) for file,blob in units.items()),
               "invalid retained discovered units")
    retained_unit_blobs(row["checkout"],source,units)
    shards=plan["shards"];weights=plan["weights_us"]
    ci.require(isinstance(weights,dict) and set(weights)==set(units)
               and all(type(value) is int and value>0 for value in weights.values())
               and isinstance(shards,list) and len(shards)==profile["workers"]
               and all(isinstance(shard,list) and all(ci.test_file(file) for file in shard)
                       for shard in shards)
               and ci.allocate(weights,profile["workers"])[0]==shards,
               "retained canonical test plan/shard assignment differs")
    gates=phase_artifacts(evidence,"gates",dict(common,allocation=ids[0]),hashes)
    ci.require(gates.get("status")=="passed" and gates.get("base")==row["binding"]["base"]
               and gates.get("allocation")==ids[0] and "focused" not in gates,"retained canonical gates differ")
    results=[phase_artifacts(evidence,f"shard-{index}",dict(common,shard=index,allocation=aid,units=files),hashes)
             for index,(aid,files) in enumerate(zip(ids,shards),1)]
    require_dual_ordinals(results)
    count,durations=verify_inventory(discovery["events"],shards,ids,units,results,source,generation,seed)
    ci.require(all(type(proof["events"][-1].get("seed")) is int for proof in [discovery,*results]),
               "invalid retained ExUnit suite seed type")
    request=dict(common,units=units,shards=shards,allocations=ids,focus_allocations=focus_request_rows(actual))
    verified=phase_artifacts(evidence,"verify",request,hashes)
    ci.require(ci.ci_pair.same_json(verified,verdict) and verified.get("status")=="complete"
               and verified.get("base")==row["binding"]["base"] and verified.get("allocations")==ids
               and type(verified.get("tests")) is int and verified["tests"]==count and count>0
               and ci.ci_pair.same_json(verified.get("durations_us"),durations) and ci.ci_pair.same_json(verified.get("focused"),focused),
               "canonical verdict differs from exact retained identity/coverage replay")
    return dict(generation=generation,workers=profile["workers"],tests=count,seed=seed,deep=row["deep"],
                devcore_release=actual["engine_pin"]["release"],devcore_sha256=actual["engine_pin"]["sha256"],
                execution_profile=profile,consumer_mode=actual["consumer_mode"],
                consumer_swap_witness=actual["consumer_swap_witness"],paging=paging,focused=focused,
                artifact_sha256=hashes)



def dual_evidence_directory(log,checkout):
    matches=re.findall(r"(?m)^Verification completed with [24] worker\(s\)\. Evidence: (.+)$",log)
    ci.require(len(matches)==1,"DevCore did not report exactly one completed dual execution")
    run=Path(matches[0])
    record,verdict=dual_evidence(run)
    ci.require(record.get("checkout")==str(checkout),"dual evidence belongs to a different invocation")
    return run,record,verdict


def evidence_directory(log, checkout):
    matches = re.findall(r"(?m)^Verification completed with [124] worker\(s\)\. Evidence: (.+)$", log)
    ci.require(len(matches) == 1, "DevCore did not report one completed execution")
    run = Path(matches[0])
    registry = Path.home().resolve() / REGISTRY
    ci.require(run.parent == registry and run.resolve() == run and
               re.fullmatch("run-[0-9a-f]{32}", run.name), "unexpected DevCore evidence location")
    for path in (run, run / "evidence", run / "state.json", run / "evidence/verify",
                 run / "evidence/verify/output.json"):
        info = path.lstat()
        ci.require(not path.is_symlink() and info.st_uid == os.getuid()
                   and info.st_mode & 0o077 == 0, "DevCore evidence is not private")
    record = json.loads((run / "state.json").read_text())
    ci.require(record.get("checkout") == str(checkout) and run.name == f"run-{record.get('generation')}",
               "DevCore evidence belongs to a different invocation")
    return run, record


def base():
    origin = Path(ci.git("remote", "get-url", "origin"))
    ci.require(origin.is_absolute() and origin.is_dir(), "DevCore checkout has no local candidate origin")
    return ci.git("-C", str(origin), "rev-parse", "refs/remotes/origin/main")


def reusable_tailwind(path):
    # Only an executable ordinary file matching the release pin is reusable.
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return False
    with os.fdopen(fd, "rb") as source:
        info = os.fstat(source.fileno())
        return (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                and bool(info.st_mode & stat.S_IXUSR)
                and hashlib.file_digest(source, "sha256").hexdigest() == TAILWIND_SHA256)


def install_tailwind(*, reuse=False):
    # Use the same HTTPS and digest checks as application-test-setup. The Hex
    # installer caps TLS depth at two and fails on the GitHub release chain.
    build = Path("_build")
    build.mkdir(exist_ok=True)
    target = build / f"tailwind-linux-x64-{TAILWIND_VERSION}"
    if reuse:
        ci.require(build.resolve() == Path.cwd() / build and build.stat().st_uid == os.getuid(),
                   "Tailwind build directory must be local and user-owned")
        if reusable_tailwind(target):
            return "reused"
    url = f"https://github.com/tailwindlabs/tailwindcss/releases/download/v{TAILWIND_VERSION}/tailwindcss-linux-x64"
    with TemporaryDirectory(dir=build) as tmp:
        binary = Path(tmp) / "tailwind"
        with binary.open("wb") as output:
            subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                            "--proto", "=https", "--proto-redir", "=https", url], stdout=output, check=True)
        with binary.open("rb") as source:
            ci.require(hashlib.file_digest(source, "sha256").hexdigest() == TAILWIND_SHA256,
                       "Tailwind release checksum mismatch")
        binary.chmod(0o755)
        binary.replace(target)
    return "installed"


def supports_serial_tailwind():
    return platform.system() == "Linux" and platform.machine() == "x86_64"


def prepare_serial_tailwind():
    """Pre-stage only the verified asset dependency; never touch a TEST database."""
    ci.require(supports_serial_tailwind(),
               "verified serial Tailwind setup requires the pinned Linux x64 release")
    status = install_tailwind(reuse=True)
    print(f"Tailwind {TAILWIND_VERSION}: {status} (digest verified)", flush=True)


def mix(args, env=None):
    # Proof fixtures can create synthetic Git commits. The private worker has
    # no access to the workstation signing agent, and makes no delivery commits.
    env = dict(os.environ if env is None else env, GIT_CONFIG_COUNT="1",
               GIT_CONFIG_KEY_0="commit.gpgsign", GIT_CONFIG_VALUE_0="false")
    subprocess.run(["mise", "exec", "--", "mix", *args], env=env, stdout=sys.stderr, check=True)


def events(mode, seed, units=()):
    output = Path(os.environ["TMPDIR"]) / "exunit-events.jsonl"
    args, env = ci.event_command(output, mode, seed, units)
    mix(args, env)
    return ci.read_events(output)


DUAL_FOCUSED_PREFIX=["mise","exec","--","devcore-project","run","test","--","mix","test"]


def dual_mix_focus(row):
    scoped=[]
    for index,argv in enumerate(row["focus"]):
        if argv[:len(DUAL_FOCUSED_PREFIX)]!=DUAL_FOCUSED_PREFIX:
            continue
        targets=argv[len(DUAL_FOCUSED_PREFIX):]
        ci.require(targets and all(re.fullmatch(r"test/[^\s:]+_test\.exs(?::[1-9][0-9]*)*",target)
                   and Path(target.split(":",1)[0]).resolve().is_relative_to(Path("test").resolve())
                   and Path(target.split(":",1)[0]).is_file() for target in targets),
                   "invalid dual ticket-focused Mix target")
        scoped.append((index,argv,targets))
    return scoped


def observe_focus(rows,targets,seed):
    """Replay actual ExUnit declared/run identities, including only explicit
    file:line selection exclusions. Never infer coverage from CLI wording.
    """
    files={target.split(":",1)[0] for target in targets}
    unrestricted={target for target in targets if ":" not in target}
    filtered=files-unrestricted
    ci.require(rows and rows[-1].get("kind")=="suite" and rows[-1].get("mode")=="execute"
               and type(rows[-1].get("seed")) is int and rows[-1]["seed"]==seed
               and type(rows[-1].get("max_cases")) is int and rows[-1]["max_cases"]>0,
               "missing scoped ExUnit completion or wrong seed")
    declared=Counter();finished=Counter();passed=Counter();excluded=Counter();modules=set()
    for event in rows[:-1]:
        kind=event.get("kind")
        if kind=="declared":
            key=ci.identity(event)
            ci.require(key[0] in files,"wrong declared focused file")
            declared[key]+=1
            continue
        ci.require(kind in ("finished","module") and type(event.get("us")) is int and event["us"]>=0,
                   "invalid focused ExUnit event")
        file=ci.identity(event)[0] if kind=="finished" else event.get("file")
        status=event.get("status")
        ci.require(file in files and (status=="passed" or (status=="excluded" and file in filtered)),
                   "failed, skipped, invalid or unintended excluded focused test")
        if kind=="finished":
            key=ci.identity(event);finished[key]+=1
            (passed if status=="passed" else excluded)[file]+=1
        else:
            modules.add(file)
    ci.require(declared and all(value==1 for value in declared.values()) and finished==declared
               and {key[0] for key in declared}==files and set(passed)==files and modules==files,
               "incomplete or duplicate focused identities, empty selected file or unfinished module")
    return sum(passed.values()),sum(excluded.values())


def execute_dual_focus(row,index,seed):
    selected=[value for value in dual_mix_focus(row) if value[0]==index]
    ci.require(len(selected)==1,"missing exact focused command")
    _,argv,targets=selected[0]
    output=Path(os.environ["TMPDIR"])/"focused-exunit-events.jsonl"
    args,env=ci.event_command(output,"execute",seed,targets)
    mix(args,env)
    payload=dual.read_bytes(output,limit=16*1024*1024)
    rows=[json.loads(line,object_pairs_hook=dual.legacy.unique) for line in payload.splitlines()]
    count,excluded=observe_focus(rows,targets,seed)
    return dict(index=index,command=argv,seed=seed,tests=count,excluded=excluded,status="passed"),rows


def validate_dual_focus(row,receipts):
    expected=dual_mix_focus(row)
    ci.require(isinstance(receipts,list) and len(receipts)==len(expected),
               "dual ticket-focused inventory differs")
    for receipt,(index,argv,targets) in zip(receipts,expected):
        ci.require(isinstance(receipt,dict) and set(receipt)=={"index","command","seed","tests","excluded","status"}
                   and type(receipt["index"]) is int and receipt["index"]==index and receipt["command"]==argv
                   and receipt["status"]=="passed" and type(receipt["tests"]) is int and receipt["tests"]>0
                   and type(receipt["seed"]) is int and receipt["seed"]==row["seed"]
                   and type(receipt["excluded"]) is int and receipt["excluded"]>=0
                   and (receipt["excluded"]==0 or any(":" in target for target in targets)),
                   "dual focused result missing or differs")
    return receipts


def same_fields(observed,expected,message):
    ci.require(isinstance(observed,dict) and all(ci.ci_pair.same_json(observed.get(key),value) and type(observed.get(key)) is type(value)
               for key,value in expected.items()),message)


def exact_profile_ack(observed,common):
    same_fields(observed,common,"wrong exact dual phase attribution")
    profile=observed["execution_profile"]
    ci.require(set(profile)==set(common["execution_profile"])
               and all(type(profile[key]) is type(value) for key,value in common["execution_profile"].items())
               and all(type(port) is int for port in profile["ports"]),"invalid typed dual profile")


def phase_artifacts(evidence,name,request,hashes):
    directory=dual.directory(evidence/name)
    expected,request_sha=dual.evidence_json(directory/"request.json")
    ci.require(set(expected)==set(request),"dual phase request fields differ")
    same_fields(expected,request,"dual exact phase request differs")
    exact_profile_ack(expected,{key:request[key] for key in ("protocol","source","generation","seed","deep","execution_profile")})
    output,output_sha=dual.evidence_json(directory/"output.json")
    exact_profile_ack(output,{key:request[key] for key in ("protocol","source","generation","seed","deep","execution_profile")})
    hashes[name+"/request.json"]=request_sha
    hashes[name+"/output.json"]=output_sha
    hashes[name+"/diagnostic.log"]=dual.evidence_sha256(directory/"diagnostic.log")
    return output


def common_request(state,profile,evidence):
    return dict(protocol=PROTOCOL,source=state["source"],generation=state["generation"],seed=state["seed"],
                deep=state["deep"],evidence=str(evidence),execution_profile=profile)


def focus_request_rows(state):
    return [dict(index=a["focus_index"],identity=a["identity"],receipt_sha256=a["focus_receipt_sha256"])
            for a in state["focus_allocations"]]


def replay_focus(row,state,profile,evidence,hashes):
    expected=dual_mix_focus(row)
    common=common_request(state,profile,evidence)
    receipts=[]
    for allocation,(index,argv,targets) in zip(state["focus_allocations"],expected):
        for stage in (f"before-focus-{index}",f"before-focus-db-{index}"):
            capacity=phase_artifacts(evidence,"capacity-"+stage,dict(common,stage=stage),hashes)
            ci.require(capacity.get("status")=="accepted","focus whole-operation capacity evidence missing")
        name=f"focus-{index}"
        observed=phase_artifacts(evidence,name,dict(common,focus_index=index,allocation=allocation["identity"]),hashes)
        ci.require(allocation["focus_clean"] is True and allocation["creation"]=="absent"
                   and hashes[name+"/output.json"]==allocation["focus_receipt_sha256"]
                   and observed.get("status")=="passed" and type(observed.get("focus_index")) is int
                   and observed["focus_index"]==index and observed.get("allocation")==allocation["identity"],
                   "focus allocation cleanup, digest or attribution differs")
        count,excluded=observe_focus(observed["focus_events"],targets,row["seed"])
        summary=dict(index=index,command=argv,seed=row["seed"],tests=count,excluded=excluded,status="passed")
        ci.require(ci.ci_pair.same_json(observed.get("focused"),summary),"focused execution summary differs from retained events")
        receipts.append(summary)
    return validate_dual_focus(row,receipts)



def adapter(phase, request):
    source, generation, seed, evidence = (request[k] for k in ("source", "generation", "seed", "evidence"))
    evidence = Path(evidence)
    ci.require(type(request.get("protocol")) is int and request["protocol"]==PROTOCOL
               and os.environ.get("DEVCORE_VERIFY_GENERATION")==generation,
               "wrong DevCore protocol or generation")
    result={"protocol":PROTOCOL}
    dual_binding=None
    if "execution_profile" in request:
        dual_binding=dual.adapter_authority(request,phase)
        dual_row,dual_state,profile=dual_binding
        if phase!="verify":
            root=dual.state_root()
            dual.recheck_capacity(root,dual.mode_record(root),dual_row,
                                  engine_witness=dual_state["consumer_swap_witness"])
        result.update(execution_profile=profile,source=source,generation=generation,seed=seed,deep=request["deep"])
    else:
        ci.require(request["source"]==dict(head=ci.git("rev-parse","HEAD"),tree=ci.git("rev-parse","HEAD^{tree}")),
                   "wrong ordinary DevCore candidate")
    if phase in ("discover","gates","shard","focus"):
        ci.require(phase!="focus" or dual_binding is not None,"focus allocation requires dual mode")
        database_environment(request["allocation"],dual_binding=dual_binding)
    if phase == "describe":
        if dual_binding is None:
            try:
                parallel_admission.authorize_execution_start(request)
            except parallel_admission.CapacityDeferred as error:
                print(error, file=sys.stderr)
                raise SystemExit(os.EX_TEMPFAIL) from error
        inputs=[ADAPTER,"tools/local_verification.py","assets"]
        if dual_binding is not None:
            inputs.append("tools/dual_verification_lease.py")
            result["focus_indices"]=dual.expected_focus_indices(dual_row)
        result.update(cache_paths=["deps", "_build"], cache_inputs=inputs, role=DATABASE, database=DATABASE,
                      marker="newyou-disposable")
    elif phase == "prepare":
        install_tailwind()
        mix(["do", "deps.get", "--check-locked", "+", "deps.compile", "--warnings-as-errors", "+", "assets.setup"])
        result["status"] = "prepared"
    elif phase=="capacity":
        ci.require(dual_binding is not None and (request.get("stage")=="before-canonical-db"
                   or re.fullmatch(r"before-focus(?:-db)?-[0-9]{1,2}",request.get("stage",""))),
                   "invalid exact whole-operation capacity stage")
        result.update(status="accepted")
    elif phase=="focus":
        mix(["assets.build"])
        summary,focus_events=execute_dual_focus(dual_row,request["focus_index"],seed)
        result.update(status="passed",focus_index=request["focus_index"],allocation=request["allocation"],
                      focused=summary,focus_events=focus_events)
    elif phase == "discover":
        mix(["assets.build"])
        rows = events("discover", seed)
        inventory, _, _ = ci.observe(rows, "discover", seed)
        result.update(events=rows, units=ci.fingerprint({test[0] for test in inventory}), seed=seed,
                      allocation=request["allocation"], source=source, generation=generation)
    elif phase == "gates":
        current_base = base()
        if dual_binding is not None:
            ci.require(current_base==dual_row["binding"]["base"],"dual canonical gates base differs")
            ci.require(all(item["focus_clean"] for item in dual_state["focus_allocations"]),
                       "canonical gates before isolated focus cleanup")
        checks = ["do", "check.static"]
        if request["deep"]:
            checks.extend(("+", "check.deep"))
        mix(checks, {**os.environ, "DESIGN_SYSTEM_BASE_SHA": current_base})
        result.update(status="passed", base=current_base, deep=request["deep"], source=source,
                      generation=generation, allocation=request["allocation"])
    elif phase == "shard":
        mix(["assets.build"])
        units = request["units"]
        ci.require(all(ci.test_file(file) and Path(file).is_file() for file in units), "invalid shard files")
        rows = events("execute", seed, units)
        result.update({key: request[key] for key in ("source", "generation", "seed", "shard", "allocation", "units")})
        result.update(status="executed", events=rows)
    elif phase == "verify":
        units, shards, allocations = (request[k] for k in ("units", "shards", "allocations"))
        read_response=dual_response if dual_binding is not None else response
        discovery, gates = (read_response(evidence, name) for name in ("discover", "gates"))
        current_base = base()
        common = dict(protocol=PROTOCOL, source=source, generation=generation, allocation=allocations[0])
        for proof, expected in ((discovery, dict(common, seed=seed, units=units)),
                                (gates, dict(common, status="passed", base=current_base, deep=request["deep"]))):
            ci.require(all(proof.get(key) == value for key, value in expected.items()),
                       "discovery or gate evidence is stale")
        results = [read_response(evidence, f"shard-{index}") for index in range(1, len(shards) + 1)]
        if dual_binding is not None:
            require_dual_ordinals(results)
            ci.require(current_base==dual_row["binding"]["base"],"dual verify base differs")
            for observed in (discovery,gates,*results):
                expected={"source":source,"generation":generation,"seed":seed,"deep":request["deep"],
                          "execution_profile":profile}
                ci.require(all(observed.get(key)==value and type(observed.get(key)) is type(value)
                               for key,value in expected.items()),"wrong dual phase attribution")
            ci.require("focused" not in gates and request.get("focus_allocations")==focus_request_rows(dual_state),
                       "canonical gates attempted focused result or focus allocation binding differs")
            result["focused"]=replay_focus(dual_row,dual_state,profile,evidence,{})
        count, durations = verify_inventory(discovery["events"], shards, allocations, units, results,
                                            source, generation, seed)
        result.update(status="complete", source=source, base=current_base, generation=generation,
                      seed=seed, deep=request["deep"], allocations=allocations, tests=count,
                      durations_us=durations)
    else:
        raise ValueError("unsupported DevCore adapter phase")
    return result


@contextmanager
def short_browser_temp():
    """Keep Chromium socket paths short while DevCore owns the backing directory."""
    descriptor = os.open(os.environ["TMPDIR"], os.O_RDONLY | os.O_DIRECTORY)
    key = "NEWYOU_BROWSER_TMPDIR"
    try:
        os.environ[key] = f"/proc/{os.getpid()}/fd/{descriptor}"
        yield
    finally:
        os.environ.pop(key)
        os.close(descriptor)


def main():
    if sys.argv[1:] == ["check-install"]:
        print(f"DevCore {VERSION} verified at {executable()}")
    elif sys.argv[1:] == ["prepare-serial-tailwind"]:
        prepare_serial_tailwind()
    else:
        with short_browser_temp():
            print(json.dumps(adapter(sys.argv[1], json.load(sys.stdin))))


if __name__ == "__main__":
    main()
