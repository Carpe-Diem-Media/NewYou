"""Temporary, non-required GitHub-hosted benchmark. Never produces a merge receipt."""
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
sys.path.insert(0, str(Path.cwd()))
from tools import exunit_ci as ci
from tools import exunit_timing as timing
SOURCE = "7b943d2a2870a813391a7119d4364b0e11bcf40d"
SEED = 319773
REGISTRY = "5fc80f8d38e0f49b751fdd5003b38c9806ad3654ff5332ac3f4b7b94c1e06a84"
tmp = Path(os.environ["RUNNER_TEMP"])
art = tmp / "bench-evidence"
width = int(os.environ["WIDTH"])
def check(value, msg):
    if not value:
        raise ValueError(msg)
def digest(b):
    return hashlib.sha256(b).hexdigest()
def clock_binding():
    return [SOURCE, SEED, REGISTRY, os.environ["GITHUB_RUN_ID"], os.environ["GITHUB_RUN_ATTEMPT"], width]
def run_exunit(mode, files=()):
    args, env = ci.event_command(art / "events.jsonl", mode, SEED, files)
    subprocess.run(["mix", *args], env=env, check=True)
    return ci.observe(ci.read_events(art / "events.jsonl"), mode, SEED)
def metrics():
    return {"cache":os.environ["CI_TEST_CACHE_RESULT"], "cache_key":os.environ["CI_TEST_CACHE_KEY"],
            "db":os.environ["CI_TEST_DATABASE_ID"], "runner":ci.runner()}
def save(obj):
    (art / "meta.json").write_text(json.dumps(obj))
def main(mode):
    check(width in (8, 12, 20) and ci.git("rev-parse","HEAD")==SOURCE, "wrong candidate or width")
    check(os.environ["RUNNER_ENVIRONMENT"]=="github-hosted", "nonstandard runner")
    art.mkdir()
    if mode=="discover":
        registry=tmp/"pinned-application-timing.json"
        check(digest(registry.read_bytes())==REGISTRY, "timing registry digest mismatch")
        snap=timing.validate(json.loads(registry.read_text()),timing.LIFETIME)
        check(snap["publisher"]=={"run":52516091613,"attempt":1,"sha":SOURCE}, "wrong registry source")
        expected,_,suite=run_exunit("discover")
        files=ci.fingerprint({a[0] for a in expected})
        weights,stats=timing.weights(files,snap)
        groups,loads=ci.allocate(weights,width)
        check(sorted(f for group in groups for f in group)==sorted(files), "file assignment mismatch")
        save(dict(binding=clock_binding(),metrics=metrics(),inventory=sorted(expected),files=files,groups=groups,loads=loads,
                  weight_stats=stats,runtime=ci.compatibility(ci.runner(),suite["max_cases"])))
        matrix={"include":[dict(shard=i+1,files=group) for i,group in enumerate(groups)]}
        with open(os.environ["GITHUB_OUTPUT"],"a") as out:
            print("matrix="+json.dumps(matrix,separators=(",",":")),file=out)
    elif mode=="shard":
        files=json.loads(os.environ["BENCH_FILES"])
        check(files and all(ci.test_file(f) and Path(f).is_file() for f in files), "invalid shard input")
        actual,_,suite=run_exunit("execute",files)
        save(dict(binding=clock_binding(),metrics=metrics(),shard=int(os.environ["NUMBER"]),files=files,
                  count=len(actual),runtime=ci.compatibility(ci.runner(),suite["max_cases"])))
    elif mode=="aggregate":
        root=tmp/"all-evidence"
        planroot=root/f"bench-{width}-plan"
        expected,_,suite=ci.observe(ci.read_events(planroot/"events.jsonl"),"discover",SEED)
        p=json.loads((planroot/"meta.json").read_text())
        check(clock_binding()==p["binding"] and p["inventory"]==[list(i) for i in sorted(expected)], "invalid plan binding or inventory")
        check(set(root.iterdir())=={planroot,*[root/f"bench-{width}-shard-{i}" for i in range(1,width+1)]}, "unexpected artifact set")
        total=Counter()
        allocations={p["metrics"]["db"]}
        caches=[p["metrics"]["cache"]]
        cache_keys={p["metrics"]["cache_key"]}
        for i,files in enumerate(p["groups"],1):
            d=root/f"bench-{width}-shard-{i}"
            m=json.loads((d/"meta.json").read_text())
            obs,_,_=ci.observe_shard(ci.read_events(d/"events.jsonl"),SEED,expected,files,i)
            check(clock_binding()==m["binding"] and m["files"]==files and m["shard"]==i and len(obs)==m["count"],"misbound evidence")
            check(m["metrics"]["db"] not in allocations,"shared test database")
            allocations.add(m["metrics"]["db"])
            caches.append(m["metrics"]["cache"]); cache_keys.add(m["metrics"]["cache_key"])
            check(m["runtime"]==p["runtime"],"runner image or machine profile changed")
            total.update(obs)
        check(total==expected and all(a==1 for a in total.values()),"suite not exactly once")
        report=dict(source=SOURCE, seed=SEED,width=width,tests=len(total),files=len(p["files"]),inventory_digest=digest(json.dumps(sorted(total)).encode()),
                    weights_digest=REGISTRY,cache_counts=dict(Counter(caches)),cache_keys=sorted(cache_keys),
                    runner=p["runtime"],note="Diagnostic only; not a Foundation or local merge receipt.")
        save(report); print(json.dumps(report,indent=2))
    elif mode=="paystack":
        lane=os.environ["PAYSTACK_PROOF_LANE"]
        proc=subprocess.run(["bash","test/proof/well190_dev_checkout.sh","--ci",lane],stdout=subprocess.PIPE,text=True,check=True)
        names=[]
        for line in proc.stdout.splitlines():
            if line.startswith("WELL226_SCENARIO "):
                matched=re.fullmatch(r"WELL226_SCENARIO ([a-z_]+) ([0-9]+)",line)
                check(matched,"malformed proof scenario")
                names.append(matched[1]); print(line)
        ci.verify_paystack_scenarios({lane:ci.PAYSTACK_SCENARIOS[lane]},{lane:names})
    elif mode=="workload":
        env=dict(os.environ,NEWYOU_CI_TEST_MODE="execute",NEWYOU_CI_TEST_EVENTS=str(art/"workload.jsonl"))
        subprocess.run(["bash","test/proof/well288_workload.sh"],env=env,check=True)
        ci.verify_workload_events(art/"workload.jsonl")
    else: raise ValueError(mode)
if __name__=="__main__":
    main(sys.argv[1])
