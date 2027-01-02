"""Offline tests; all lease paths and process/engine proofs are synthetic."""
from copy import deepcopy
import hashlib
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import MagicMock, Mock, call, patch

from tools import dual_verification_lease as dual, full_verification_lease as legacy
from tools import local_verification

# Synthetic lane/engine/evidence records use exact released pin metadata only.
# All executable/host operations remain mocked or confined to private fixtures.
PIN={"version":"1.5.2","release":"35344b66fa47db4528edb4bacc9f6c3495faadf1",
     "sha256":"7cdfabe56193a1db65efad87c1c8fe1ccff31282658c4bf8064e168c80734d59"}
PRIOR_PIN={"version":"1.5.1","release":"ffe5c9fc93f9c8019ac470db63221acf8a232598",
           "sha256":"becc8b582888a75f4ca0710ecab4e68d1fb4b34d410609cc5836cd4b64f6b82e"}
OLD_PIN={"version":"1.5.0","release":"38e58d9a2f029deafd9687c1fa834e72c0e2a970",
         "sha256":"759287487120e45d37d3466b8998b71b75d5b60076550af4c086e65c2be66fe6"}
PAGE=os.sysconf("SC_PAGE_SIZE")
ORIGIN=1000*PAGE


def paging_frame(scope, at, *, before=ORIGIN, after=None, available=23*dual.GIB, pressure=None, phase=None):
    frame=dict(swap_before=before,swap_out=before if after is None else after,
               paging_before_at=float(at),paging_before_end_at=float(at)+0.002,
               paging_after_at=float(at)+0.008,observed_at=float(at)+0.01,available=available,
               paging_pressure=[[0,0],[0,0]] if pressure is None else pressure,
               scope_observation=dict(scope=deepcopy(scope),anon=0,current=0,swap=0,oom=0,oom_kill=0),
               cpus=24,affinity=list(range(24)),cpu_limits=[["max","100000"]],disk_free=40*dual.GIB)
    if phase is not None:frame["phase"]=phase
    return frame


def initial_witness(scope):
    return dual.dual_paging_step(None,paging_frame(scope,1),prelaunch=True)


def observed_quiet_anchor_prefix(scope):
    # Actual failed-prefix read bounds, relative to its interval start; host
    # counter is normalized to a synthetic origin, and scope/identity/CPU/disk
    # fixture fields are synthetic. This is not a complete real admission.
    prior=dict(schema=1,origin=ORIGIN,last=ORIGIN,last_at=3.455960798,last_at_end=3.456008680,
               interval_at=0.0,interval_at_end=0.000067441,interval_swap=ORIGIN,streak=0,
               minimum_available=24883159040,all_high=True,last_high=True,page_size_bytes=PAGE)
    first=dict(paging_frame(scope,3.616166170,available=24898826240,pressure=[[0,.04],[0,.04]]),
               paging_before_end_at=3.616241452,paging_after_at=3.617121724,observed_at=3.617176886)
    second=dict(paging_frame(scope,8.616087516,before=ORIGIN+PAGE,available=24991113216,
                             pressure=[[0,.02],[0,.02]]),
                paging_before_end_at=8.616144817,paging_after_at=8.616875925,observed_at=8.616926097)
    return prior,first,second
BOOT="01234567-89ab-cdef-0123-456789abcdef"
BINDING={"head":"c"*40,"tree":"d"*40,"base":"e"*40,"merge_base":"e"*40}


def row(lane="dot",requested=4,**extra):
    identifier=("1" if lane=="dot" else "2")*32
    scope={"relative":f"/user.slice/user-{os.getuid()}.slice/app.slice/{dual.scope_name(lane,identifier)}",
           "device":1,"inode":2 if lane=="dot" else 3,"memory_max":dual.APP_MEMORY[requested],
           "memory_high":dual.APP_MEMORY[requested]-dual.MIB*512,
           "cpu_milli":dual.APP_CPU[requested],"swap_max":0}
    value=dict(schema=dual.LANE_SCHEMA,mode="3"*32,lane=lane,lease=identifier,owner=[BOOT,123 if lane=="dot" else 124,"999"],
              checkout="/synthetic/"+lane,binding=BINDING.copy(),requested=requested,scope=scope,seed=17,
              deep=False,focus=[["python3","-m","unittest","tests.test_x"]],operation=None,
              status="active",drained=False,fds=[3,4],swap_witness=initial_witness(scope))
    return dict(value,**extra)


def mode(root):
    path=root/dual.COMMON
    info=path.stat()
    return dict(schema=2,kind=dual.MODE_KIND,mode="3"*32,phase="active",pin=PIN,
                legacy_sha256=None,common_identity=[info.st_dev,info.st_ino])


def engine_record(lease,workers=2,generation="7"*32):
    launch=[BOOT,321,"888"]
    lease["operation"]=dict(id="8"*32,kind="engine",phase="launched",launch=launch,generation=None)
    allocations=[]
    for index,port in enumerate(dual.pool(lease["lane"],workers)):
        cid=f"{index+1:064x}"
        allocations.append(dict(port=port,identity=f"{index+1:032x}",id=cid,
                creation="absent",name=f"dc-verify-{generation}-{port}",
                pg_scope=dict(owner=[BOOT,500+index,"9"],relative="/system.slice/docker-"+cid+".scope",
                              device=1,inode=100+index,oom=0,oom_kill=0)))
    return dict(generation=generation,owner=launch,checkout=lease["checkout"],
                source={k:lease["binding"][k] for k in ("head","tree")},
                profile="dual-four-"+lease["lane"],lane=lease["lane"],consumer_mode=lease["mode"],
                engine_pin=PIN,lane_lease=lease["lease"],scope=lease["scope"],
                consumer_swap_witness=deepcopy(lease["swap_witness"]),
                requested_workers=lease["requested"],schedulers=2,seed=lease["seed"],deep=lease["deep"],
                allocations=allocations,state="completed",cleanup="clean",requested_focus_indices=[],
                focus_indices=[],focus_allocations=[],cache="hit")


def synthetic_paging_evidence(run,evidence,lease,record, *, benign_observations=False,
                              preflight_samples=None,quiet_first=True):
    scope=lease["scope"]
    witness=deepcopy(lease["swap_witness"])
    samples=([paging_frame(scope,5+5*i) for i in range(25)]
             if preflight_samples is None else preflight_samples)
    for i,frame in enumerate(samples):
        witness=(dual.dual_preflight_first_sample(witness,frame) if quiet_first and i==0
                 else dual.dual_paging_step(witness,frame,prelaunch=True))
    dual.write_json(run/"exact-profile-preflight.json",dict(profile=record["profile"],requested=lease["requested"],
                    samples=samples,paging=witness))
    counter=witness["last"]
    points=[]
    if benign_observations:
        frame=dict(paging_frame(scope,125.2,before=counter,available=7*dual.GIB),disk_free=10*dual.GIB)
        prior=witness
        witness=dual.dual_paging_step(witness,frame,prelaunch=True)
        points.append(dict(current=frame,paging_before=prior,paging_after=witness,accepted=False))
    admitted=paging_frame(scope,125.5,before=counter)
    prior=witness
    witness=dual.dual_paging_step(witness,admitted,prelaunch=True)
    points.append(dict(current=admitted,paging_before=prior,paging_after=witness,accepted=True))
    dual.write_json(run/"exact-profile-admission-points.json",dict(profile=record["profile"],generation=record["generation"],points=points))
    record["admission"]=dict(admitted,paging=witness)
    baseline=paging_frame(scope,126,before=counter)
    if benign_observations:
        baseline.update(available=7*dual.GIB,disk_free=10*dual.GIB,paging_pressure=[[1.1,5.1],[0,0]])
    prior=witness
    witness=dual.dual_paging_step(witness,baseline,prelaunch=True)
    dual.write_json(evidence/"exact-profile-execution-baseline.json",dict(profile=record["profile"],generation=record["generation"],
                    phase="execution-baseline",accepted=True,current=baseline,paging_before=prior,paging=witness))
    prelaunch=witness
    frames=[]
    stages=[("before-execution","admitted"),("post-describe","preparing"),
            *[(f"before-focus-{i}","preparing") for i in dual.expected_focus_indices(lease)],
            ("before-databases","preparing")]
    at=127
    for name,phase in stages:
        frame=paging_frame(scope,at,before=counter)
        witness=dual.dual_paging_step(witness,frame,prelaunch=False)
        dual.write_json(evidence/f"exact-profile-{name}.json",dict(profile=record["profile"],
                        generation=record["generation"],phase=name,accepted=True,current=frame,paging=witness))
        frame=paging_frame(scope,at+0.2,before=counter,phase=phase)
        frames.append(frame);witness=dual.dual_paging_step(witness,frame,prelaunch=False)
        at+=1
    frames.extend([paging_frame(scope,at,before=counter,phase="running"),paging_frame(scope,at+1,before=counter,phase="verifying")])
    dual.write_json(evidence/"resources.json",dict(profile=record["profile"],baseline=baseline,samples=frames,
                    prelaunch_paging=prelaunch,admission_paging=witness,paging_origin_bytes=lease["swap_witness"]["origin"]))


def synthetic_evidence(root,lease,record, *, benign_observations=False):
    run=root/("run-"+record["generation"]);run.mkdir(mode=0o700)
    evidence=run/"evidence";evidence.mkdir(mode=0o700)
    synthetic_paging_evidence(run,evidence,lease,record,benign_observations=benign_observations)
    dual.write_json(run/"state.json",record)
    profile=dual.engine_profile(lease,len(record["allocations"]))
    common=local_verification.common_request(record,profile,evidence)
    ack={key:value for key,value in common.items() if key!="evidence"}
    def phase(name,request,response):
        target=evidence/name;target.mkdir(mode=0o700)
        dual.write_json(target/"request.json",dict(common,**request))
        dual.write_json(target/"output.json",dict(ack,**response))
        dual.atomic_write(target/"diagnostic.log",b"synthetic\n")
    phase("describe",{},dict(focus_indices=[]))
    phase("capacity-before-canonical-db",dict(stage="before-canonical-db"),dict(status="accepted"))
    files=["test/one_test.exs","test/two_test.exs"]
    units={file:("a" if index==0 else "b")*40 for index,file in enumerate(files)}
    identities=[[file,"Module","test case",""] for file in files]
    declared=[dict(kind="declared",identity=i) for i in identities]
    suite=dict(kind="suite",mode="discover",seed=17,max_cases=4)
    ids=[a["identity"] for a in record["allocations"]]
    phase("discover",dict(allocation=ids[0]),dict(allocation=ids[0],units=units,events=[*declared,suite]))
    phase("gates",dict(allocation=ids[0]),dict(allocation=ids[0],base=lease["binding"]["base"],status="passed"))
    shards=[[file] for file in files]
    weights={file:10 for file in files}
    dual.write_json(evidence/"plan.json",dict(source=record["source"],shards=shards,weights_us=weights,
                     allocations=[dict(a,creation="verified") for a in record["allocations"]]))
    for index,(file,identity,declaration,aid) in enumerate(zip(files,identities,declared,ids),1):
        request=dict(shard=index,allocation=aid,units=[file])
        events=[declaration,dict(kind="finished",identity=identity,status="passed",us=1),
                dict(kind="module",file=file,status="passed",us=2),dict(suite,mode="execute")]
        phase(f"shard-{index}",request,dict(request,status="executed",events=events))
    verify_request=dict(units=units,shards=shards,allocations=ids,focus_allocations=[])
    verdict=dict(status="complete",base=lease["binding"]["base"],allocations=ids,tests=2,
                 durations_us={file:2 for file in files},focused=[])
    phase("verify",verify_request,verdict)
    return run,dict(ack,**verdict)


class DualLeaseTests(TestCase):
    def test_exact_compatible_published_pin_and_incompatible_prior_release(self):
        expected={"version":"1.5.2", "release":"35344b66fa47db4528edb4bacc9f6c3495faadf1",
                  "sha256":"7cdfabe56193a1db65efad87c1c8fe1ccff31282658c4bf8064e168c80734d59"}
        self.assertEqual(dual.approved_pin(),expected)
        self.assertNotEqual(expected["release"],dual.ENGINE_SOURCE)
        supplied=dual.approved_pin()
        supplied["release"]="0"*40
        self.assertEqual(dual.approved_pin(),expected)
        self.assertEqual(dual.HISTORICAL_RELEASE_V151,PRIOR_PIN)
        self.assertEqual(local_verification.QUIET_PREFLIGHT_ANCHOR_RELEASE,expected)
        self.assertEqual(local_verification.VERSION,"1.3.1")
        for prior in (OLD_PIN,PRIOR_PIN):
            self.assertFalse(dual.valid_pin(prior))
            with patch.object(dual,"APPROVED_RELEASE",prior),self.assertRaises(ValueError):
                dual.approved_pin()

    def test_unapproved_or_malformed_pin_cannot_activate_or_launch(self):
        for value in (None, {}, OLD_PIN, PRIOR_PIN, dict(PIN, version="1.4.1"),
                      dict(PIN, release="v1.5.2"), dict(PIN, sha256="0" * 63),
                      dict(PIN, tag="v1.5.0")):
            with (self.subTest(value=value), patch.object(dual,"APPROVED_RELEASE",value),
                  patch.object(dual,"state_root") as root,
                  patch.object(dual,"executable") as execute, self.assertRaises(ValueError)):
                dual.activate()
            root.assert_not_called()
            execute.assert_not_called()

    def test_foreign_release_and_candidate_pin_refused_before_executable_lookup(self):
        approved = PIN
        for value in (dict(approved, release=dual.ENGINE_SOURCE), OLD_PIN, PRIOR_PIN,
                      dict(approved, version="1.4.1"),
                      dict(approved, sha256="0" * 64)):
            with (self.subTest(value=value), patch.object(dual,"APPROVED_RELEASE",PIN),
                  patch.object(dual,"account_home") as home,
                  patch.object(dual.subprocess,"check_output") as run, self.assertRaises(ValueError)):
                dual.executable(value)
            home.assert_not_called()
            run.assert_not_called()

    def test_exact_pin_rejects_shadow_and_wrong_bytes_before_version_query(self):
        pin = PIN
        with TemporaryDirectory() as temporary,patch.object(dual,"APPROVED_RELEASE",PIN):
            home = Path(temporary)
            path = home/".local/bin/devcore-project"
            path.parent.mkdir(parents=True)
            path.write_bytes(b"synthetic wrong executable")
            path.chmod(0o700)
            with (patch.object(dual,"account_home",return_value=home),
                  patch.object(dual.shutil,"which",return_value=str(home/"other")),
                  patch.object(dual.subprocess,"check_output") as run):
                with self.assertRaisesRegex(ValueError,"absent or shadowed"):
                    dual.executable(pin)
                run.assert_not_called()
            with (patch.object(dual,"account_home",return_value=home),
                  patch.object(dual.shutil,"which",return_value=str(path)),
                  patch.object(dual.subprocess,"check_output") as run):
                with self.assertRaisesRegex(ValueError,"digest differs"):
                    dual.executable(pin)
                run.assert_not_called()

    def test_healthy_measured_outer_paging_uses_original_relative_budget(self):
        scope=row()["scope"]
        for mib in (22,26):
            with self.subTest(mib=mib):
                prior=initial_witness(scope)
                value=ORIGIN+mib*dual.MIB
                witness=dual.dual_paging_step(prior,paging_frame(scope,6,before=value),prelaunch=True)
                self.assertEqual(witness["origin"],ORIGIN)
                self.assertEqual(witness["last"],value)
                self.assertEqual(witness["streak"],1)
                settled=dual.dual_paging_step(witness,paging_frame(scope,11,before=value),prelaunch=True)
                self.assertEqual(settled["streak"],0)
                self.assertEqual(settled["origin"],ORIGIN)
        budget=min(dual.DUAL_PAGING_PRELAUNCH_MAX,23*dual.GIB//dual.DUAL_PAGING_DIVISOR)//PAGE*PAGE
        prior=initial_witness(scope)
        self.assertEqual(dual.dual_paging_step(prior,paging_frame(scope,6,before=ORIGIN+budget),prelaunch=True)["last"],ORIGIN+budget)
        with self.assertRaisesRegex(ValueError,"relative cumulative"):
            dual.dual_paging_step(prior,paging_frame(scope,6,before=ORIGIN+budget+PAGE),prelaunch=True)

    def test_outer_paging_refuses_low_pressure_unknown_gap_streak_and_counter_rollback(self):
        scope=row()["scope"];prior=initial_witness(scope)
        cases=[(paging_frame(scope,6,before=ORIGIN+PAGE,available=14*dual.GIB),"healthy high headroom"),
               (paging_frame(scope,6,before=ORIGIN+PAGE,pressure=[[1.01,0],[0,0]]),"healthy high headroom"),
               (paging_frame(scope,6,before=ORIGIN+PAGE,pressure=[[0,0],[0,5.01]]),"healthy high headroom"),
               (paging_frame(scope,9,before=ORIGIN+PAGE),"unknown observation gap"),
               (paging_frame(scope,6,before=ORIGIN-PAGE),"counter or clock moved backwards"),
               (paging_frame(scope,0,before=ORIGIN),"counter or clock moved backwards"),
               (paging_frame(scope,6,before=ORIGIN+1),"invalid dual paging bracket")]
        for frame,reason in cases:
            with self.subTest(reason=reason),self.assertRaisesRegex(ValueError,reason):
                dual.dual_paging_step(prior,frame,prelaunch=True)
        one=dual.dual_paging_step(prior,paging_frame(scope,6,before=ORIGIN+PAGE),prelaunch=True)
        two=dual.dual_paging_step(one,paging_frame(scope,11,before=ORIGIN+2*PAGE),prelaunch=True)
        with self.assertRaisesRegex(ValueError,"sustained host paging"):
            dual.dual_paging_step(two,paging_frame(scope,16,before=ORIGIN+3*PAGE),prelaunch=True)
        quiet_gap=dual.dual_paging_step(two,paging_frame(scope,28,before=ORIGIN+2*PAGE),prelaunch=True)
        self.assertEqual(quiet_gap["streak"],0)
        self.assertEqual(quiet_gap["origin"],ORIGIN)

    def test_actual_counter_read_bounds_do_not_hide_delayed_positive_or_partial_anchor(self):
        scope=row()["scope"]
        prior=initial_witness(scope)
        delay=dict(paging_frame(scope,6,before=ORIGIN+PAGE),paging_before_end_at=7.02,
                   paging_after_at=7.025,observed_at=7.03)
        with self.assertRaisesRegex(ValueError,"unknown observation gap"):
            dual.dual_paging_step(prior,delay,prelaunch=True)
        # A just-closed anchor and last read can be the same actual nonzero
        # read; partial overlap between different alleged reads is invalid.
        anchor=dual.dual_paging_step(prior,paging_frame(scope,6,before=ORIGIN+PAGE),prelaunch=True)
        self.assertTrue(dual.validate_dual_paging(anchor,aligned=True))
        forged=dict(anchor,interval_at=anchor["last_at"]-0.01,
                    interval_at_end=anchor["last_at"]+0.0001)
        with self.assertRaisesRegex(ValueError,"invalid bound dual paging witness"):
            dual.validate_dual_paging(forged,aligned=True)
        # A delayed second read must not treat its *start* as measured
        # completion. This bracket spans longer than the accepted bound.
        with self.assertRaisesRegex(ValueError,"invalid dual paging bracket"):
            dual.dual_paging_step(prior,dict(paging_frame(scope,6),paging_after_at=6.005,
                                           observed_at=12.001,swap_out=ORIGIN+PAGE),prelaunch=True)

    def test_first_engine_preflight_quiet_anchor_fixes_actual_prefix_without_budget_reset(self):
        scope=row()["scope"]
        prior,first,second=observed_quiet_anchor_prefix(scope)
        unchanged=deepcopy(prior)
        old=dual.dual_paging_step(prior,first,prelaunch=True)
        with self.assertRaisesRegex(ValueError,"interval was not completely observed"):
            dual.dual_paging_step(old,second,prelaunch=True)
        aligned=dual.dual_preflight_first_sample(prior,first)
        self.assertEqual(prior,unchanged)
        self.assertEqual(aligned["interval_at"],first["paging_after_at"])
        self.assertEqual(aligned["interval_at_end"],first["observed_at"])
        for key in set(aligned)-{"interval_at","interval_at_end"}:
            self.assertEqual(aligned[key],old[key],key)
        next_frame=dual.dual_paging_step(aligned,second,prelaunch=True)
        self.assertEqual(next_frame["last"]-next_frame["origin"],PAGE)
        self.assertEqual(next_frame["streak"],1)
        # A wholly quiet low-headroom bracket still preserves the normal
        # measured minimum and all-high history, never starts a new budget.
        quiet_low=dict(first,available=14*dual.GIB)
        low=dual.dual_preflight_first_sample(prior,quiet_low)
        self.assertEqual(low["minimum_available"],14*dual.GIB)
        self.assertFalse(low["all_high"])
        self.assertEqual(low["origin"],ORIGIN)

    def test_first_anchor_preserves_pending_positive_completed_interval_and_streak(self):
        scope=row()["scope"]
        prior,first,second=observed_quiet_anchor_prefix(scope)
        positive=dict(first,swap_before=ORIGIN+PAGE,swap_out=ORIGIN+PAGE)
        pending=dict(prior,last=ORIGIN+PAGE)
        for previous,frame in ((prior,positive),(pending,positive)):
            normal=dual.dual_paging_step(previous,frame,prelaunch=True)
            self.assertEqual(dual.dual_preflight_first_sample(previous,frame),normal)
            self.assertEqual(normal["interval_at"],previous["interval_at"])
            with self.assertRaisesRegex(ValueError,"interval was not completely observed"):
                dual.dual_paging_step(normal,dict(second,swap_before=ORIGIN+2*PAGE,
                                                   swap_out=ORIGIN+2*PAGE),prelaunch=True)
        # If the normal first step already closed a genuine quiet interval,
        # do not overwrite its measured read bounds with the later endpoint.
        initial=initial_witness(scope)
        complete=paging_frame(scope,6)
        self.assertEqual(dual.dual_preflight_first_sample(initial,complete),
                         dual.dual_paging_step(initial,complete,prelaunch=True))
        one=dual.dual_paging_step(initial,paging_frame(scope,6,before=ORIGIN+PAGE),prelaunch=True)
        two=dual.dual_paging_step(one,paging_frame(scope,11,before=ORIGIN+2*PAGE),prelaunch=True)
        quiet=dual.dual_preflight_first_sample(two,paging_frame(scope,12,before=ORIGIN+2*PAGE))
        self.assertEqual(quiet["streak"],2)
        self.assertEqual(quiet["origin"],ORIGIN)
        self.assertEqual(quiet["interval_swap"],ORIGIN+2*PAGE)
        with self.assertRaisesRegex(ValueError,"sustained host paging"):
            dual.dual_paging_step(quiet,paging_frame(scope,17,before=ORIGIN+3*PAGE),prelaunch=True)

    def test_first_anchor_refuses_true_positive_gap_rollback_hard_cap_and_unhealthy_paging(self):
        scope=row()["scope"]
        prior,first,_=observed_quiet_anchor_prefix(scope)
        aligned=dual.dual_preflight_first_sample(prior,first)
        for previous,frame,reason in (
            (prior,paging_frame(scope,10,before=ORIGIN+PAGE),"unknown observation gap"),
            (prior,dict(first,swap_before=ORIGIN-PAGE,swap_out=ORIGIN-PAGE),"moved backwards"),
            (prior,paging_frame(scope,3,before=ORIGIN),"moved backwards"),
            (prior,dict(first,swap_before=ORIGIN+64*dual.MIB,swap_out=ORIGIN+64*dual.MIB),"whole-operation cumulative"),
            (prior,dict(first,swap_before=ORIGIN+PAGE,swap_out=ORIGIN+PAGE,
                        paging_pressure=[[1.1,0],[0,0]]),"healthy high headroom"),
            (prior,dict(first,swap_before=ORIGIN+PAGE,swap_out=ORIGIN+PAGE,
                        available=14*dual.GIB),"healthy high headroom"),
        ):
            with self.subTest(reason=reason),self.assertRaisesRegex(ValueError,reason):
                dual.dual_preflight_first_sample(previous,frame)
        # No first-anchor rule is available to subsequent frames, whether
        # the previous sample was quiet or positive.
        with self.assertRaisesRegex(ValueError,"unknown observation gap"):
            dual.dual_paging_step(aligned,paging_frame(scope,10,before=ORIGIN+PAGE),prelaunch=True)
        with self.assertRaises(ValueError):
            dual.dual_preflight_first_sample(None,first)

    def test_exact_v152_replays_only_first_anchor_and_v151_historical_keeps_original_semantics(self):
        dot=row()
        scope=dot["scope"]
        prior,first,second=observed_quiet_anchor_prefix(scope)
        dot["swap_witness"]=prior
        record=engine_record(dot)
        samples=[first,second]+[paging_frame(scope,second["paging_before_at"]+5*i,
                    before=ORIGIN+PAGE,available=24991113216) for i in range(1,24)]
        self.assertEqual(len(samples),25)
        with TemporaryDirectory() as temporary:
            run=Path(temporary)
            evidence=run/"evidence";evidence.mkdir(mode=0o700)
            synthetic_paging_evidence(run,evidence,dot,record,preflight_samples=samples,quiet_first=True)
            pre=run/"exact-profile-preflight.json"
            with patch.object(dual,"approved_pin",return_value=PRIOR_PIN):
                with self.assertRaisesRegex(ValueError,"not the approved engine pin"):
                    local_verification.replay_dual_paging(run,evidence,dot,record,{})
            for wrong in (PRIOR_PIN,dict(PIN,sha256="0"*64),dict(PIN,release=dual.ENGINE_SOURCE)):
                with self.assertRaisesRegex(ValueError,"not from the approved first-anchor engine pin"):
                    local_verification.replay_dual_paging(run,evidence,dot,dict(record,engine_pin=wrong),{})
            hashes={}
            with patch.object(dual,"dual_preflight_first_sample",wraps=dual.dual_preflight_first_sample) as align:
                receipt=local_verification.replay_dual_paging(run,evidence,dot,record,hashes)
                align.assert_called_once_with(prior,first)
            self.assertEqual(receipt["preflight_samples"],25)
            self.assertEqual(receipt["origin_bytes"],ORIGIN)
            self.assertEqual(receipt["cumulative_bytes"],PAGE)
            self.assertIn("exact-profile-preflight.json",hashes)
            # Re-labeling new evidence with an old pin cannot make the old
            # meter silently adopt the first-anchor semantics.
            old=deepcopy(record);old["engine_pin"]=PRIOR_PIN
            oldrow=deepcopy(dot);oldrow.update(status="clean",drained=True)
            oldrow["operation"].update(phase="clean",generation=old["generation"])
            with self.assertRaisesRegex(ValueError,"interval was not completely observed"):
                local_verification.replay_dual_paging(run,evidence,oldrow,old,{},historical=True)
            original=dual.read_json(pre)
            for index,change,reason in (
                (0,{"paging_pressure":[[1.1,0],[0,0]]},"accepted capacity pressure"),
                (3,{"paging_before_at":20.0,"paging_before_end_at":20.002,
                    "paging_after_at":20.008,"observed_at":20.01},"cadence differs"),
                (3,{"swap_before":ORIGIN,"swap_out":ORIGIN},"moved backwards"),
                (3,{"swap_before":ORIGIN+64*dual.MIB,"swap_out":ORIGIN+64*dual.MIB},"whole-operation cumulative"),
            ):
                bad=deepcopy(original);bad["samples"][index].update(change);dual.write_json(pre,bad)
                with self.subTest(reason=reason),self.assertRaisesRegex(ValueError,reason):
                    local_verification.replay_dual_paging(run,evidence,dot,record,{})
                dual.write_json(pre,original)
        # Genuine old-format synthetic retained evidence remains analyzable
        # only through the explicit completed-clean historical route. It
        # cannot enter the new current receipt path or activate the old pin.
        oldrow=row();oldrecord=engine_record(oldrow);oldrecord["engine_pin"]=PRIOR_PIN
        oldrow.update(status="clean",drained=True)
        oldrow["operation"].update(phase="clean",generation=oldrecord["generation"])
        with TemporaryDirectory() as temporary:
            run=Path(temporary);evidence=run/"evidence";evidence.mkdir(mode=0o700)
            synthetic_paging_evidence(run,evidence,oldrow,oldrecord,quiet_first=False)
            with self.assertRaisesRegex(ValueError,"not from the approved first-anchor engine pin"):
                local_verification.replay_dual_paging(run,evidence,oldrow,oldrecord,{})
            with patch.object(dual,"dual_preflight_first_sample",side_effect=AssertionError("old replay re-anchored")):
                receipt=local_verification.replay_dual_paging(run,evidence,oldrow,oldrecord,{},historical=True)
            self.assertEqual(receipt["preflight_samples"],25)
            self.assertEqual(receipt["cumulative_bytes"],0)
            cases=[
                (dict(oldrow,status="active",drained=False),oldrecord),
                (dict(oldrow,status="quarantined"),oldrecord),
                (dict(oldrow,drained=False),oldrecord),
                (oldrow,dict(oldrecord,state="failed")),
                (oldrow,dict(oldrecord,cleanup="pending")),
                (oldrow,dict(oldrecord,engine_pin=PIN)),
                (oldrow,dict(oldrecord,engine_pin=dict(PRIOR_PIN,sha256="0"*64))),
                (oldrow,dict(oldrecord,lane_lease="0"*32)),
                (oldrow,dict(oldrecord,generation="0"*32)),
            ]
            before=(run/"exact-profile-preflight.json").read_bytes()
            for rr,engine in cases:
                with self.subTest(status=rr["status"],state=engine["state"]),self.assertRaises(ValueError):
                    local_verification.replay_dual_paging(run,evidence,rr,engine,{},historical=True)
            self.assertEqual((run/"exact-profile-preflight.json").read_bytes(),before)

    def test_worker_bracket_uses_frozen_origin_without_reset_or_invented_setup_gap(self):
        scope=row()["scope"];prior=initial_witness(scope)
        # The engine owns actual continuity after launch, so a late worker
        # point does not pretend that its frozen pre-engine timestamp is a
        # periodic observation. Only its actual short bracket can permit a
        # healthy incremental page, still within the one original hard cap.
        worker=paging_frame(scope,128,before=ORIGIN+PAGE,after=ORIGIN+2*PAGE)
        dual.worker_paging_bracket(prior,worker)
        self.assertEqual(prior["origin"],ORIGIN)
        self.assertEqual(prior["last"],ORIGIN)
        for frame in (dict(worker,available=14*dual.GIB),
                      dict(worker,paging_pressure=[[0,5.1],[0,0]]),
                      dict(worker,swap_out=ORIGIN+64*dual.MIB),
                      dict(worker,swap_before=ORIGIN-PAGE),
                      dict(worker,observed_at=135.0)):
            with self.subTest(frame=frame),self.assertRaises(ValueError):
                dual.worker_paging_bracket(prior,frame)

    def test_active_lane_row_requires_complete_typed_actual_paging_witness(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            current=mode(root);dot=row()
            self.assertEqual(dual.validate_row(dot,current,"dot"),dot)
            for bad in ({k:v for k,v in dot.items() if k!="swap_witness"},
                        dict(dot,schema=1),dict(dot,swap_witness=None),
                        dict(dot,swap_witness=dict(dot["swap_witness"],page_size_bytes=PAGE+1)),
                        dict(dot,swap_witness=dict(dot["swap_witness"],last=ORIGIN+1)),
                        dict(dot,swap_witness=dict(dot["swap_witness"],last=ORIGIN+64*dual.MIB)),
                        dict(dot,swap_witness=dict(dot["swap_witness"],all_high=1)),
                        dict(dot,swap_witness=dict(dot["swap_witness"],extra=True)),
                        dict(dot,swap_witness=dict(dot["swap_witness"],last_at=float("nan")))):
                with self.subTest(bad=bad),self.assertRaises(ValueError):dual.validate_row(bad,current,"dot")

    def test_acquire_binds_first_actual_measured_origin_before_any_owner_work(self):
        from contextlib import nullcontext
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot");owner=[BOOT,os.getpid(),"999"]
            scope=dot["scope"];frame=paging_frame(scope,1,after=ORIGIN+PAGE)
            def capacity_at_entry(actual_root,actual_row,peers):
                self.assertEqual(actual_root,root)
                self.assertEqual(actual_row["owner"],owner)
                self.assertEqual(peers,[])
                self.assertFalse(dual.row_path(root,"dot").exists())
                return frame
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(dual.admission,"is_kubuntu_host",return_value=True),
                  patch.object(legacy,"identity",return_value=owner),
                  patch.object(dual,"executable",return_value="/synthetic/engine"),
                  patch.object(dual,"engine_operation_lock",return_value=nullcontext(9)),
                  patch.object(legacy,"supervise_children",return_value=nullcontext()),
                  patch.object(dual,"observe_scope",return_value={"scope":scope}),
                  patch.object(dual,"held_descriptor"),patch.object(legacy,"surviving_children",return_value=[]),
                  patch.object(dual,"scope_only_supervisor",return_value=True),
                  patch.object(dual,"capacity",side_effect=capacity_at_entry)):
                with dual.acquire("dot",dot["lease"],dot["requested"],BINDING,Path(dot["checkout"]),
                                  dot["seed"],dot["deep"],dot["focus"]) as lease:
                    actual=lease.load()
                    self.assertEqual(actual["schema"],dual.LANE_SCHEMA)
                    self.assertEqual(actual["swap_witness"]["origin"],ORIGIN)
                    self.assertEqual(actual["swap_witness"]["last"],ORIGIN+PAGE)
                    self.assertEqual(actual["swap_witness"]["last_at_end"],frame["observed_at"])
                    self.assertEqual(actual,dual.read_row(root,current,"dot"))
                self.assertEqual(dual.read_row(root,current,"dot")["status"],"clean")

    def test_actual_owner_only_updates_witness_and_worker_never_mutates_frozen_row(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot",operation=dict(id="a"*32,kind="engine",phase="intent",launch=None,generation=None))
            peer=row("shared");dual.write_row(root,current,dot);dual.write_row(root,current,peer)
            frame=paging_frame(dot["scope"],2,after=ORIGIN+PAGE)
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",
                   side_effect=lambda pid:dot["owner"] if pid==dot["owner"][1] else peer["owner"]),
                  patch.object(dual,"held_descriptor"),patch.object(dual,"capacity") as measure,
                  self.assertRaisesRegex(ValueError,"actual lane owner")):
                dual.recheck_capacity(root,current,dot,owner_update=True)
            measure.assert_not_called()
            self.assertEqual(dual.read_row(root,current,"dot"),dot)
            dot["operation"].update(phase="launched",launch=[BOOT,321,"888"])
            dual.write_row(root,current,dot);raw=dual.row_path(root,"dot").read_bytes();peer_raw=dual.row_path(root,"shared").read_bytes()
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",
                   side_effect=lambda pid:dot["owner"] if pid==dot["owner"][1] else peer["owner"]),
                  patch.object(legacy,"ancestor",return_value=True),patch.object(dual,"held_descriptor"),
                  patch.object(dual,"capacity",return_value=frame) as measure):
                for false in (None,dict(dot["swap_witness"],last_at=2.0),dict(dot["swap_witness"],origin=ORIGIN-PAGE)):
                    with self.assertRaises(ValueError):dual.recheck_capacity(root,current,dot,engine_witness=false)
                measure.assert_not_called()
                dual.recheck_capacity(root,current,dot,engine_witness=dot["swap_witness"])
                self.assertEqual(dual.row_path(root,"dot").read_bytes(),raw)
                self.assertEqual(dual.row_path(root,"shared").read_bytes(),peer_raw)

    def test_retained_paging_receipt_rejects_partial_foreign_clock_budget_and_phase_proofs(self):
        dot=row();record=engine_record(dot)
        with TemporaryDirectory() as temporary:
            root=Path(temporary);run,verdict=synthetic_evidence(root,dot,record)
            evidence=run/"evidence";pre=run/"exact-profile-preflight.json"
            stage=evidence/"exact-profile-before-databases.json";resources=evidence/"resources.json"
            admission=run/"exact-profile-admission-points.json";baseline=evidence/"exact-profile-execution-baseline.json"
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"engine_registry_root",return_value=root),patch.object(local_verification,"retained_unit_blobs")):
                receipt=local_verification.dual_receipt(record,verdict,dot,run)
                self.assertEqual(receipt["consumer_swap_witness"],dot["swap_witness"])
                self.assertEqual(receipt["paging"]["origin_bytes"],ORIGIN)
                self.assertEqual(receipt["paging"]["preflight_samples"],25)
                self.assertIn("resources.json",receipt["artifact_sha256"])
                mutations=[(pre,lambda d:d["samples"].pop()),
                           (pre,lambda d:d["samples"][3].update(observed_at=11.0)),
                           (pre,lambda d:d["paging"].update(origin=ORIGIN-PAGE)),
                           (admission,lambda d:d["points"].pop()),
                           (admission,lambda d:d["points"][0]["paging_before"].update(origin=ORIGIN-PAGE)),
                           (admission,lambda d:d["points"][0].update(accepted=False)),
                           (baseline,lambda d:d.update(accepted=False)),
                           (baseline,lambda d:d["paging"].update(origin=ORIGIN-PAGE)),
                           (stage,lambda d:d.update(accepted=False)),
                           (stage,lambda d:d.update(generation="0"*32)),
                           (stage,lambda d:d["paging"].update(last=ORIGIN+PAGE)),
                           (resources,lambda d:d.update(paging_origin_bytes=ORIGIN+PAGE)),
                           (resources,lambda d:d["samples"][-1].update(swap_out=ORIGIN+64*dual.MIB)),
                           (resources,lambda d:d["samples"].reverse()),
                           (resources,lambda d:d["admission_paging"].update(last=ORIGIN+PAGE))]
                for path,mutate in mutations:
                    original=dual.read_json(path);bad=deepcopy(original);mutate(bad)
                    dual.write_json(path,bad)
                    with self.subTest(file=path.name),self.assertRaises((ValueError,KeyError)):
                        local_verification.dual_receipt(record,verdict,dot,run)
                    dual.write_json(path,original)
                original=dual.read_json(pre);pre.unlink()
                with self.assertRaises((OSError,ValueError)):local_verification.dual_receipt(record,verdict,dot,run)
                dual.write_json(pre,original)
                wrong=deepcopy(dot);wrong["swap_witness"]["origin"]=ORIGIN-PAGE
                with self.assertRaises(ValueError):local_verification.dual_receipt(record,verdict,wrong,run)

    def test_unaccepted_poll_and_baseline_are_observations_not_capacity_permission(self):
        dot=row();record=engine_record(dot)
        with TemporaryDirectory() as temporary:
            root=Path(temporary);run,verdict=synthetic_evidence(root,dot,record,benign_observations=True)
            stage=run/"evidence/exact-profile-before-execution.json"
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"engine_registry_root",return_value=root),patch.object(local_verification,"retained_unit_blobs")):
                receipt=local_verification.dual_receipt(record,verdict,dot,run)
                self.assertEqual(receipt["paging"]["origin_bytes"],ORIGIN)
                self.assertEqual(receipt["paging"]["cumulative_bytes"],0)
                original=dual.read_json(stage)
                for change in ({"available":7*dual.GIB},{"disk_free":14*dual.GIB},
                               {"paging_pressure":[[1.1,0],[0,0]]}):
                    bad=deepcopy(original);bad["current"].update(change);dual.write_json(stage,bad)
                    with self.subTest(change=change),self.assertRaisesRegex(ValueError,"accepted capacity"):
                        local_verification.dual_receipt(record,verdict,dot,run)
                    dual.write_json(stage,original)
                extra=run/"evidence/exact-profile-before-focus-99.json"
                dual.write_json(extra,original)
                with self.assertRaisesRegex(ValueError,"setup stage inventory"):
                    local_verification.dual_receipt(record,verdict,dot,run)

    def test_same_common_inode_shared_but_per_lane_exclusive(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary); sub=root/dual.SUBDIR;sub.mkdir(mode=0o700)
            with dual.file_lock(root/dual.COMMON,shared=True) as fd1:
                inode=(root/dual.COMMON).stat().st_ino
                with dual.file_lock(root/dual.COMMON,shared=True) as fd2:
                    dual.held_descriptor(root/dual.COMMON,os.getpid(),fd1,shared=True)
                    dual.held_descriptor(root/dual.COMMON,os.getpid(),fd2,shared=True)
                    with self.assertRaises(ValueError):
                        with dual.file_lock(root/dual.COMMON):pass
                    with dual.file_lock(sub/"dot.lock") as dot,dual.file_lock(sub/"shared.lock") as shared:
                        dual.held_descriptor(sub/"dot.lock",os.getpid(),dot,shared=False)
                        with self.assertRaises(ValueError):
                            dual.held_descriptor(sub/"dot.lock",os.getpid(),shared,shared=False)
                        with self.assertRaises(ValueError):
                            with dual.file_lock(sub/"dot.lock"):pass
                self.assertEqual((root/dual.COMMON).stat().st_ino,inode)

    def test_unsupported_journal_blocks_legacy_and_preserves_old_bytes(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            value=mode(root)
            dual.write_json(root/dual.JOURNAL,value)
            with patch.object(dual,"APPROVED_RELEASE",PIN):
                self.assertEqual(dual.mode_record(root),value)
                with self.assertRaises(ValueError):legacy.read(root)
                for phase in ("activating","rolling-back"):
                    dual.write_json(root/dual.JOURNAL,dict(value,phase=phase))
                    with self.assertRaises(ValueError):dual.mode_record(root)

    def test_capacity_charges_peer_and_early_preparation(self):
        dot=row("dot",4);shared=row("shared",4)
        self.assertEqual(dual.required_capacity([dot,shared]),(23*dual.GIB,23200))
        self.assertEqual(dual.required_capacity([row("dot",2),row("shared",2)]),(18*dual.GIB,13600))
        good=dict(available=20*dual.GIB,anon_credit=3*dual.GIB,cpu_milli=24000,disk=15*dual.GIB,
                  pressure={"memory":0,"io":0})
        with patch.object(dual,"host_frame",return_value=good):
            self.assertEqual(dual.capacity(Path("/mock"),dot,[shared]),good)
        with (patch.object(dual,"host_frame",return_value=dict(good,anon_credit=2*dual.GIB)),
              self.assertRaisesRegex(ValueError,"deferred before preparation")):
            dual.capacity(Path("/mock"),dot,[shared])

    def test_capacity_refusal_reports_only_exact_same_frame_predicate_scalars(self):
        import json
        from tools import parallel_admission as admission
        dot=row("dot",4);peer=row("shared",2);root=Path("/synthetic")
        need_memory,need_cpu=dual.required_capacity([dot,peer])
        good=dict(available=need_memory,anon_credit=0,cpu_milli=need_cpu,disk=dual.DISK_FLOOR,
                  pressure={"memory":1.0,"io":5.0},paging_before_at=101.0,paging_before_end_at=101.01,
                  paging_after_at=101.02,observed_at=101.03,unrelated="synthetic-private-never-serialized",
                  peer_identity="synthetic-peer-never-serialized")
        # The exact original equality boundaries pass; the diagnostic has no
        # pass-path authority, and no second observation is made.
        before=deepcopy(good)
        with (patch.object(dual,"host_frame",return_value=good) as observed,
              patch.object(dual,"_capacity_refusal_diagnostic",side_effect=AssertionError("pass path")) as diag):
            self.assertIs(dual.capacity(root,dot,[peer]),good)
            observed.assert_called_once_with(root,dot,[peer]);diag.assert_not_called()
        self.assertEqual(good,before)
        cases=(
            ("host_memory_reserve_bytes",dict(available=dual.HOST_MEMORY-1,anon_credit=need_memory-dual.HOST_MEMORY+1)),
            ("host_memory_reserve_bytes",dict(available=-4096,anon_credit=need_memory+4096)),
            ("aggregate_memory_bytes",dict(available=need_memory-1)),
            ("effective_cpu_milli",dict(cpu_milli=need_cpu-1)),
            ("disk_free_bytes",dict(disk=dual.DISK_FLOOR-1)),
            ("memory_full_avg10_pct",dict(pressure={"memory":1.01,"io":5})),
            ("io_full_avg10_pct",dict(pressure={"memory":1,"io":5.01})),
        )
        order=["host_memory_reserve_bytes","aggregate_memory_bytes","effective_cpu_milli","disk_free_bytes",
               "memory_full_avg10_pct","io_full_avg10_pct"]
        message="dual whole-operation capacity deferred before preparation"
        for first,updates in cases:
            with self.subTest(first=first,updates=updates):
                frame=dict(deepcopy(good),**updates);snapshot=deepcopy(frame)
                with patch.object(dual,"host_frame",return_value=frame) as observed:
                    with self.assertRaises(admission.AdmissionError) as result:
                        dual.capacity(root,dot,[peer])
                    observed.assert_called_once_with(root,dot,[peer])
                self.assertEqual(frame,snapshot)
                prefix,encoded=str(result.exception).split("; capacity_refusal=",1)
                self.assertEqual(prefix,message)
                self.assertNotIn("synthetic-private",encoded);self.assertNotIn("synthetic-peer",encoded)
                value=json.loads(encoded)
                self.assertEqual(set(value),{"schema","first_failed","failed","checks","aggregate_anon_credit_bytes",
                                             "paging_counter_read_bounds_monotonic_seconds"})
                self.assertEqual(value["schema"],"newyou-dual-capacity-refusal/v1")
                self.assertEqual(value["first_failed"],first)
                self.assertEqual(value["failed"],[first])
                self.assertEqual(value["aggregate_anon_credit_bytes"],frame["anon_credit"])
                self.assertEqual(value["paging_counter_read_bounds_monotonic_seconds"],[101.,101.01,101.02,101.03])
                actual=[frame["available"],frame["available"]+frame["anon_credit"],frame["cpu_milli"],frame["disk"],
                        frame["pressure"]["memory"],frame["pressure"]["io"]]
                limits=[dual.HOST_MEMORY,need_memory,need_cpu,dual.DISK_FLOOR,1,5]
                self.assertEqual(value["checks"],[
                    dict(predicate=name,actual=number,limit=limit,comparison=">=" if i<4 else "<=",
                         passed=name!=first)
                    for i,(name,number,limit) in enumerate(zip(order,actual,limits))])
        # Same observation, several failures: deterministic original
        # short-circuit ordering and the rest of the failed predicates.
        many=dict(good,available=dual.HOST_MEMORY-1,cpu_milli=need_cpu-1,disk=dual.DISK_FLOOR-1,
                  pressure={"memory":1.01,"io":5.01})
        with patch.object(dual,"host_frame",return_value=many) as observed:
            with self.assertRaises(admission.AdmissionError) as result:
                dual.capacity(root,dot,[peer])
            observed.assert_called_once_with(root,dot,[peer])
        details=json.loads(str(result.exception).split("; capacity_refusal=",1)[1])
        self.assertEqual(details["failed"],order);self.assertEqual(details["first_failed"],order[0])
        self.assertTrue(all(check["passed"] is False for check in details["checks"]))

    def test_capacity_diagnostic_unavailable_never_masks_or_changes_original_refusal(self):
        from tools import parallel_admission as admission
        root=Path("/synthetic");dot=row("dot",4);need_memory,need_cpu=dual.required_capacity([dot])
        message="dual whole-operation capacity deferred before preparation"
        frame=dict(available=need_memory-1,anon_credit=0,cpu_milli=need_cpu,disk=dual.DISK_FLOOR,
                   pressure={"memory":0.0,"io":0.0},paging_before_at=101.0,paging_before_end_at=101.01,
                   paging_after_at=101.02,observed_at=101.03)
        unknown=dict(frame);unknown.pop("paging_before_at")
        reversed_bounds=dict(frame,observed_at=100.0)
        malformed_pressure=dict(frame,pressure={"memory":float("nan"),"io":0.0})
        short_circuited=dict(available=0)  # The unchanged original predicate refuses at its first clause.
        for bad in (unknown,reversed_bounds,malformed_pressure,short_circuited):
            with self.subTest(bad=bad),patch.object(dual,"host_frame",return_value=bad) as observed:
                with self.assertRaises(admission.AdmissionError) as result:
                    dual.capacity(root,dot,[])
                self.assertEqual(str(result.exception),message)
                observed.assert_called_once_with(root,dot,[])
        with (patch.object(dual,"host_frame",return_value=frame) as observed,
              patch.object(dual,"_capacity_refusal_diagnostic",side_effect=OSError("synthetic diagnostic"))):
            with self.assertRaises(admission.AdmissionError) as result:
                dual.capacity(root,dot,[])
            self.assertEqual(str(result.exception),message)
            observed.assert_called_once_with(root,dot,[])
        with (patch.object(dual,"host_frame",return_value=frame) as observed,
              patch.object(dual.json,"dumps",side_effect=OSError("synthetic serialization"))):
            with self.assertRaises(admission.AdmissionError) as result:
                dual.capacity(root,dot,[])
            self.assertEqual(str(result.exception),message)
            observed.assert_called_once_with(root,dot,[])
        # An original malformed frame which would raise before the predicate
        # completes is not converted into a diagnostic refusal or a success.
        malformed=dict(frame,available=need_memory);malformed.pop("pressure")
        with (patch.object(dual,"host_frame",return_value=malformed) as observed,
              patch.object(dual,"_capacity_refusal_diagnostic") as diag):
            with self.assertRaises(KeyError):
                dual.capacity(root,dot,[])
            observed.assert_called_once_with(root,dot,[]);diag.assert_not_called()

    def test_wrong_lane_profile_or_snapshot_cannot_reuse_same_source_seed(self):
        dot=row("dot");record=engine_record(dot)
        with TemporaryDirectory() as temporary:
            root=Path(temporary);run,verdict=synthetic_evidence(root,dot,record)
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"engine_registry_root",return_value=root),
                  patch.object(local_verification,"retained_unit_blobs")):
                actual=local_verification.dual_receipt(record,verdict,dot,run)
                self.assertEqual(actual["tests"],2)
                peer=row("shared");engine_record(peer)
                with self.assertRaises(ValueError):
                    local_verification.dual_receipt(record,verdict,peer,run)
                for field,value in (("lane_lease","0"*32),("consumer_mode","0"*32),
                                    ("owner",[BOOT,999,"888"]),("seed",18)):
                    with self.subTest(field=field),self.assertRaises(ValueError):
                        local_verification.dual_receipt(dict(record,**{field:value}),verdict,dot,run)
                with self.assertRaises(ValueError):
                    local_verification.dual_receipt(record,dict(verdict,execution_profile=dict(verdict["execution_profile"],workers=2.0)),dot,run)

    def test_retained_replay_rejects_missing_swapped_or_corrupted_events_and_requests(self):
        dot=row("dot");record=engine_record(dot)
        with TemporaryDirectory() as temporary:
            root=Path(temporary);run,verdict=synthetic_evidence(root,dot,record)
            output=run/"evidence/shard-1/output.json";original=dual.read_json(output)
            request=run/"evidence/shard-1/request.json";original_request=dual.read_json(request)
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"engine_registry_root",return_value=root),
                  patch.object(local_verification,"retained_unit_blobs")):
                good=local_verification.dual_receipt(record,verdict,dot,run)
                self.assertIn("shard-1/output.json",good["artifact_sha256"])
                bad=deepcopy(original);bad["events"].pop(1)
                dual.write_json(output,bad)
                with self.assertRaises(ValueError):local_verification.dual_receipt(record,verdict,dot,run)
                dual.write_json(output,original)
                bad=deepcopy(original);bad["allocation"]=record["allocations"][1]["identity"]
                dual.write_json(output,bad)
                with self.assertRaises(ValueError):local_verification.dual_receipt(record,verdict,dot,run)
                dual.write_json(output,original)
                for ordinal in (True,1.0):
                    dual.write_json(output,dict(original,shard=ordinal))
                    with self.assertRaisesRegex(ValueError,"ordinal type"):
                        local_verification.dual_receipt(record,verdict,dot,run)
                dual.write_json(output,original)
                dual.write_json(request,dict(original_request,shard=2))
                with self.assertRaises(ValueError):local_verification.dual_receipt(record,verdict,dot,run)
                dual.write_json(request,original_request)
                output.unlink()
                with self.assertRaises((ValueError,OSError)):local_verification.dual_receipt(record,verdict,dot,run)

    def test_dual_initial_evidence_reads_reject_nonregular_symlink_and_oversized_records(self):
        dot=row("dot");record=engine_record(dot)
        with TemporaryDirectory() as temporary:
            root=Path(temporary);run,verdict=synthetic_evidence(root,dot,record)
            log=f"Verification completed with 2 worker(s). Evidence: {run}\n"
            with patch.object(dual,"engine_registry_root",return_value=root):
                self.assertEqual(local_verification.dual_evidence_directory(log,Path(dot["checkout"])),
                                 (run,record,verdict))
                files=(run/"state.json",run/"evidence/verify/output.json",run/"evidence/discover/output.json")
                for path in files:
                    original=path.read_bytes()
                    foreign=root/"foreign.json";foreign.write_bytes(original);foreign.chmod(0o600)
                    def read():
                        if path==files[2]:
                            return local_verification.dual_response(run/"evidence","discover")
                        return local_verification.dual_evidence_directory(log,Path(dot["checkout"]))
                    for kind in ("symlink","fifo","oversized"):
                        with self.subTest(path=path.name,kind=kind):
                            path.unlink()
                            if kind=="symlink":path.symlink_to(foreign)
                            elif kind=="fifo":os.mkfifo(path,0o600)
                            else:
                                path.touch(mode=0o600)
                                with path.open("wb") as output:output.truncate(16*1024*1024+1)
                            with self.assertRaises((ValueError,OSError)):read()
                            path.unlink();dual.atomic_write(path,original)
                    foreign.unlink()
                # Live verify must likewise use the strict reader before any
                # discovery/shard processing, not the legacy raw JSON path.
                path=files[2];path.unlink();os.mkfifo(path,0o600)
                profile=dual.engine_profile(dot,2)
                req=dict(local_verification.common_request(record,profile,run/"evidence"),
                         units={},shards=[],allocations=["synthetic"])
                with (patch.dict(os.environ,{"DEVCORE_VERIFY_GENERATION":record["generation"]}),
                      patch.object(dual,"adapter_authority",return_value=(dot,record,profile)),
                      patch.object(local_verification,"response") as raw,
                      patch.object(local_verification,"verify_inventory") as replay,
                      self.assertRaises((ValueError,OSError))):
                    local_verification.adapter("verify",req)
                raw.assert_not_called();replay.assert_not_called()

    def test_prelaunch_defer_is_known_non_submission_but_attempted_launch_is_not(self):
        from contextlib import nullcontext
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot");peer=row("shared")
            dual.write_row(root,current,dot);dual.write_row(root,current,peer)
            peer_bytes=dual.row_path(root,"shared").read_bytes()
            journal_bytes=(root/dual.JOURNAL).read_bytes()
            with (patch.object(legacy,"identity",return_value=dot["owner"]),
                  patch.object(dual,"held_descriptor"),patch.object(legacy,"surviving_children",return_value=[]),
                  patch.object(dual,"scope_only_supervisor",return_value=True) as drained,
                  patch.object(dual,"child_environment",return_value={}),
                  patch.object(dual.subprocess,"Popen") as launch):
                for stage in ("capacity","pipe"):
                    dual.write_row(root,current,dot)
                    value=dual.Lease(root,current,dot,(3,4))
                    value.begin("engine")
                    with (patch.object(dual,"recheck_capacity",side_effect=ValueError("deferred") if stage=="capacity" else None),
                          patch.object(dual.os,"pipe",side_effect=OSError("pipe unavailable")),
                          self.assertRaises((ValueError,OSError))):
                        value.launch(["/synthetic/engine"],cwd=Path("/synthetic"),stdout=None)
                    launch.assert_not_called()
                    self.assertEqual(value.load()["operation"]["phase"],"not-submitted")
                    self.assertIsNone(value.load()["operation"]["launch"])
                    self.assertIsNone(value.load()["operation"]["generation"])
                    self.assertTrue(value.finish())
                    self.assertEqual(value.load()["status"],"clean")
                    with self.assertRaises(ValueError):value.complete(0)
                self.assertTrue(drained.called)
                # If exact outer scope drain cannot be proven the recorded
                # non-submission is not sufficient to release the lane.
                dual.write_row(root,current,dot)
                value=dual.Lease(root,current,dot,(3,4));value.begin("engine")
                with patch.object(dual,"recheck_capacity",side_effect=ValueError("deferred")),self.assertRaises(ValueError):
                    value.launch(["/synthetic/engine"],cwd=Path("/synthetic"),stdout=None)
                drained.return_value=False
                self.assertFalse(value.finish())
                non_submission=value.load()
                self.assertEqual(non_submission["status"],"quarantined")
                # A Popen attempt, even one which raises, is not a proof
                # of non-submission; leave the original intent unresolved.
                dual.write_row(root,current,dot)
                value=dual.Lease(root,current,dot,(3,4));value.begin("engine")
                drained.return_value=True;launch.side_effect=OSError("launch uncertain")
                with patch.object(dual,"recheck_capacity"),self.assertRaises(OSError):
                    value.launch(["/synthetic/engine"],cwd=Path("/synthetic"),stdout=None)
                launch.assert_called_once()
                self.assertEqual(value.load()["operation"]["phase"],"intent")
                self.assertFalse(value.finish())
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",return_value=None),patch.object(legacy,"boot_identity",return_value=BOOT),
                  patch.object(dual,"scope_absent"),patch.object(dual,"engine_operation_lock",return_value=nullcontext()),
                  patch.object(dual,"prove_engine_clean") as engine):
                with self.assertRaisesRegex(ValueError,"same-boot unknown"):
                    dual.recover_lane("dot",dot["lease"])
                dual.write_row(root,current,non_submission)
                with self.assertRaisesRegex(ValueError,"same-boot unknown"):
                    dual.recover_lane("dot",dot["lease"])
                with patch.object(legacy,"boot_identity",return_value="different-boot"):
                    dual.recover_lane("dot",dot["lease"])
                self.assertEqual(dual.read_row(root,current,"dot")["operation"]["phase"],"not-submitted")
                self.assertEqual(dual.read_row(root,current,"dot")["status"],"clean")
                engine.assert_not_called()
            self.assertEqual(dual.row_path(root,"shared").read_bytes(),peer_bytes)
            self.assertEqual((root/dual.JOURNAL).read_bytes(),journal_bytes)

    def test_failed_lane_quarantine_does_not_touch_peer_or_original_journal(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            sub=root/dual.SUBDIR;sub.mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot");other=row("shared")
            dual.write_row(root,current,dot);dual.write_row(root,current,other)
            peer_bytes=dual.row_path(root,"shared").read_bytes()
            journal_bytes=(root/dual.JOURNAL).read_bytes()
            value=dual.Lease(root,current,dot,(3,4))
            value.begin("engine")
            with patch.object(legacy,"surviving_children",return_value=[]):
                self.assertFalse(value.finish())
            self.assertEqual(dual.read_row(root,current,"dot")["status"],"quarantined")
            self.assertEqual(dual.row_path(root,"shared").read_bytes(),peer_bytes)
            self.assertEqual((root/dual.JOURNAL).read_bytes(),journal_bytes)

    def test_early_launch_requires_actual_observed_identity(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            (root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dot=row("dot")
            dual.write_row(root,current,dot);value=dual.Lease(root,current,dot,(3,4))
            value.begin("engine")
            with patch.object(legacy,"identity",return_value=None),self.assertRaises(ValueError):
                value.record_launch(456)
            self.assertEqual(value.load()["operation"]["phase"],"intent")
            with patch.object(legacy,"identity",return_value=[BOOT,456,"111"]),patch.object(legacy,"ancestor",return_value=True):
                value.record_launch(456)
            self.assertEqual(value.load()["operation"]["launch"],[BOOT,456,"111"])

    def test_reserved_ports_are_not_accepted_by_legacy_serial(self):
        for port in (*dual.LANES["dot"],*dual.LANES["shared"],55820,55821):
            self.assertFalse(legacy.valid_disposable_port(port))
        self.assertTrue(legacy.valid_disposable_port(55434))

    def test_dual_database_environment_binds_exact_owned_allocation(self):
        dot=row("dot");record=engine_record(dot);record["allocations"][0]["creation"]="verified"
        profile=dual.engine_profile(dot,2);aid=record["allocations"][0]["identity"]
        env={"DEVCORE_VERIFY_DB_HOST":"127.0.0.1","DEVCORE_VERIFY_DB_PORT":"55800",
             "DEVCORE_VERIFY_DB_ROLE":"new_you_test","DEVCORE_VERIFY_DB_NAME":"new_you_test",
             "DEVCORE_VERIFY_DB_PASSWORD":"synthetic","DEVCORE_VERIFY_DB_ID":aid}
        with patch.dict(os.environ,env,clear=True):
            with self.assertRaises(ValueError):local_verification.database_environment(aid)
            local_verification.database_environment(aid,dual_binding=(dot,record,profile))
            self.assertEqual(os.environ["NEWYOU_EXECUTION_LANE"],"dot")
        with patch.dict(os.environ,dict(env,DEVCORE_VERIFY_DB_PORT="55810"),clear=True),self.assertRaises(ValueError):
            local_verification.database_environment(aid,dual_binding=(dot,record,profile))

    def test_synthetic_activation_and_rollback_retain_exact_old_bytes_under_common_inode(self):
        from contextlib import contextmanager
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            original=dict(schema=1,mode="serial",lease="a"*32,owner=[BOOT,123,"9"],
                          checkout="/synthetic",binding=BINDING,status="clean",operation=None)
            legacy.save(root,original)
            before=(root/dual.JOURNAL).read_bytes();inode=(root/dual.COMMON).stat().st_ino
            @contextmanager
            def mocked_engine():
                with self.assertRaises(ValueError):
                    with dual.file_lock(root/dual.COMMON,shared=True):
                        self.fail("mode transition must hold original EX")
                yield root
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(dual.admission,"is_kubuntu_host",return_value=True),
                  patch.object(dual,"engine_quiescence_lock",mocked_engine),
                  patch.object(dual,"require_quiescent_legacy_registry"),
                  patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"executable",return_value="/synthetic/engine"),
                  patch.object(local_verification,"executable",return_value="/synthetic/old")):
                activated=dual.activate()
                self.assertEqual(activated["phase"],"active")
                self.assertEqual((root/dual.COMMON).stat().st_ino,inode)
                archive=root/dual.SUBDIR/"history"/activated["mode"]/"legacy.json"
                self.assertEqual(archive.read_bytes(),before)
                with self.assertRaises(ValueError):legacy.read(root)
                dual.rollback()
                self.assertEqual((root/dual.JOURNAL).read_bytes(),before)
                self.assertEqual((root/dual.COMMON).stat().st_ino,inode)
                self.assertEqual(archive.read_bytes(),before)

    def test_v151_to_v152_quiescent_archive_roundtrip_and_cross_pin_denials(self):
        from contextlib import contextmanager
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            original=dict(schema=1,mode="serial",lease="a"*32,owner=[BOOT,123,"9"],
                          checkout="/synthetic",binding=BINDING,status="clean",operation=None)
            legacy.save(root,original)
            legacy_bytes=(root/dual.JOURNAL).read_bytes()
            inode=(root/dual.COMMON).stat().st_ino
            @contextmanager
            def mocked_engine():
                with self.assertRaises(ValueError):
                    with dual.file_lock(root/dual.COMMON,shared=True):
                        self.fail("mode transition must hold original EX")
                yield root
            # Test-only simulation of the unchanged prior consumer handler:
            # actual migration must execute the preserved exact v1.5.1 source
            # with its reviewed stock rollback, never patch the live gate.
            def old_contract():
                return patch.multiple(dual,APPROVED_RELEASE=PRIOR_PIN,
                                      valid_pin=lambda value:value==PRIOR_PIN)
            with (patch.object(dual,"state_root",return_value=root),
                  patch.object(dual.admission,"is_kubuntu_host",return_value=True),
                  patch.object(dual,"engine_quiescence_lock",mocked_engine),
                  patch.object(dual,"require_quiescent_legacy_registry"),
                  patch.object(legacy,"identity",return_value=None),
                  patch.object(dual,"executable",return_value="/synthetic/engine"),
                  patch.object(local_verification,"executable",return_value="/synthetic/stock"),
                  patch.object(dual,"scope_absent")):
                with old_contract():
                    oldmode=dual.activate()
                    for lane in dual.LANES:
                        dual.write_row(root,oldmode,row(lane,mode=oldmode["mode"],status="clean",drained=True))
                self.assertEqual(oldmode["pin"],PRIOR_PIN)
                old_journal=(root/dual.JOURNAL).read_bytes()
                old_rows={lane:dual.row_path(root,lane).read_bytes() for lane in dual.LANES}
                for operation in (lambda:dual.mode_record(root),dual.activate,dual.rollback,
                                  lambda:dual.recover_lane("dot","1"*32)):
                    with self.assertRaises(ValueError):operation()
                    self.assertEqual((root/dual.JOURNAL).read_bytes(),old_journal)
                    self.assertEqual({lane:dual.row_path(root,lane).read_bytes() for lane in dual.LANES},old_rows)
                with old_contract():
                    dual.rollback()
                old_archive=dual._mode_archive(root,oldmode["mode"])
                previous_bytes={p.name:p.read_bytes() for p in old_archive.iterdir()}
                self.assertEqual(previous_bytes["legacy.json"],legacy_bytes)
                for lane in dual.LANES:self.assertEqual(previous_bytes[lane+".json"],old_rows[lane])
                self.assertEqual((root/dual.JOURNAL).read_bytes(),legacy_bytes)
                self.assertEqual((root/dual.COMMON).stat().st_ino,inode)
                newmode=dual.activate()
                self.assertEqual(newmode["pin"],PIN)
                self.assertNotEqual(newmode["mode"],oldmode["mode"])
                for lane in dual.LANES:
                    dual.write_row(root,newmode,row(lane,mode=newmode["mode"],status="clean",drained=True))
                new_rows={lane:dual.row_path(root,lane).read_bytes() for lane in dual.LANES}
                # Old consumer cannot adopt the new live mode even when clean.
                with old_contract(),self.assertRaises(ValueError):
                    dual.mode_record(root)
                dual.rollback()
                newarchive=dual._mode_archive(root,newmode["mode"])
                self.assertEqual((newarchive/"legacy.json").read_bytes(),legacy_bytes)
                for lane in dual.LANES:self.assertEqual((newarchive/(lane+".json")).read_bytes(),new_rows[lane])
                self.assertEqual({p.name:p.read_bytes() for p in old_archive.iterdir()},previous_bytes)
                self.assertEqual((root/dual.JOURNAL).read_bytes(),legacy_bytes)
                self.assertEqual((root/dual.COMMON).stat().st_ino,inode)
                self.assertTrue(all(not dual.row_path(root,lane).exists() for lane in dual.LANES))

    def test_release_only_recovery_never_clears_same_boot_unknown_drain_or_peer(self):
        from contextlib import nullcontext
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot",status="quarantined",
                    operation=dict(id="a"*32,kind="focused",phase="launched",launch=[BOOT,321,"1"],generation=None))
            other=row("shared")
            dual.write_row(root,current,dot);dual.write_row(root,current,other)
            before=dual.row_path(root,"shared").read_bytes()
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",return_value=None),patch.object(legacy,"boot_identity",return_value=BOOT),
                  patch.object(dual,"scope_absent"),patch.object(dual,"engine_operation_lock",return_value=nullcontext()),
                  patch.object(dual,"prove_focused_release_absent") as automatic):
                with self.assertRaisesRegex(ValueError,"same-boot unknown"):
                    dual.recover_lane("dot",dot["lease"])
                dot["drained"]=True;dual.write_row(root,current,dot)
                dual.recover_lane("dot",dot["lease"])
                automatic.assert_not_called()
                self.assertEqual(dual.read_row(root,current,"dot")["status"],"clean")
                self.assertEqual(dual.row_path(root,"shared").read_bytes(),before)

    def test_explicit_preallocation_cancellation_release_and_fail_closed_controls(self):
        """Pinned planned/cancelled receipt, real fixture locks, no actual host mutation."""
        from contextlib import nullcontext
        cases=("valid","wrong-lease","wrong-generation","live-owner","live-child","live-outer",
               "different-boot","focused-operation","unknown-launch","already-drained","not-quarantined",
               "wrong-pin","populated-scope","tagged-process","occupied-port","docker-present",
               "wrong-source","wrong-lease-record","wrong-generation-owner","ambiguous-owner","ambiguous-lease",
               "malformed-registry","unpublished-registry","later-transition","wrong-terminal","bad-time",
               "allocation","focus-allocation","work","extra-evidence","bad-preflight","bad-paging",
               "missing-launch","wrong-launch","pending-receipt","canonical-receipt","evidence-rebound","launch-rebound","row-rebound","mode-rebound","lock-rebound","common-rebound","engine-rebound","lane-rebound","admission-rebound","lock-permissions")
        for case in cases:
            with self.subTest(case=case),TemporaryDirectory() as temporary:
                root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
                (root/dual.SUBDIR).mkdir(mode=0o700);current=mode(root);dual.write_json(root/dual.JOURNAL,current)
                registry=root/"engine";registry.mkdir(mode=0o700)
                handoff=root/"handoff";handoff.mkdir(mode=0o700);(handoff/"lock").touch(mode=0o600)
                engine_lock=root/"engine.lock";engine_lock.touch(mode=0o600)
                port_checks=[]
                dot=row("dot",status="quarantined",focus=[["mise","exec","--","devcore-project","run","test","--","mix","test","test/example_test.exs"]])
                state=engine_record(dot);generation=state["generation"]
                state.update(allocations=[],state="cancelled",cleanup="clean",failure="interrupted",
                             requested_focus_indices=[0],transitions=[["planned",100.0],["cancelled",110.0]])
                for name in ("focus_indices","focus_allocations","cache"):state.pop(name)
                run=registry/("run-"+generation);run.mkdir(mode=0o700)
                sample=paging_frame(dot["scope"],5)
                preflight=dict(profile=state["profile"],requested=dot["requested"],samples=[sample],
                               paging=dual.dual_preflight_first_sample(dot["swap_witness"],sample))
                launch=dict(schema=1,mode=dot["mode"],lease=dot["lease"],lane="dot",requested=dot["requested"],
                            binding=dot["binding"],checkout=dot["checkout"],owner=[BOOT,222,"999"],common_fd=4,handoff_fd=5)
                launch_path=handoff/f'dual-launch-{dot["lease"]}.json'
                if case=="focused-operation":dot["operation"]["kind"]="focused"
                elif case=="unknown-launch":dot["operation"].update(phase="intent",launch=None)
                elif case=="already-drained":dot["drained"]=True
                elif case=="not-quarantined":dot["status"]="active"
                elif case=="wrong-source":state["source"]["head"]="a"*40
                elif case=="wrong-lease-record":state["lane_lease"]="c"*32
                elif case=="wrong-generation-owner":state["owner"]=[BOOT,333,"888"]
                elif case=="later-transition":state["transitions"].insert(1,["waiting",105.0])
                elif case=="wrong-terminal":state["state"]="failed"
                elif case=="bad-time":state["transitions"][1][1]=99.0
                elif case=="allocation":state["allocations"]=[{"synthetic":True}]
                elif case=="focus-allocation":state["focus_allocations"]=[]
                elif case=="work":(run/"work").mkdir(mode=0o700)
                elif case=="extra-evidence":dual.write_json(run/"unexpected.json",{})
                elif case=="bad-preflight":preflight["requested"]=2
                elif case=="bad-paging":preflight["paging"]=dot["swap_witness"]
                elif case=="wrong-launch":launch["binding"]=dict(BINDING,head="a"*40)
                elif case=="pending-receipt":dual.write_json(handoff/f'dual-pending-{dot["lease"]}.json',{})
                elif case=="canonical-receipt":dual.write_json(handoff/"state.json",{})
                if case in ("ambiguous-owner","ambiguous-lease","malformed-registry","unpublished-registry"):
                    other_run=registry/("run-"+"9"*32);other_run.mkdir(mode=0o700)
                    other=deepcopy(state);other["generation"]="9"*32
                    if case=="ambiguous-owner":other["lane_lease"]="c"*32
                    elif case=="ambiguous-lease":other["owner"]=[BOOT,333,"888"]
                    elif case=="malformed-registry":other["owner"]=None
                    if case=="unpublished-registry":dual.write_json(other_run/"unknown.json",{})
                    else:dual.write_json(other_run/"state.json",other)
                dual.write_json(run/"state.json",state);dual.write_json(run/"exact-profile-preflight.json",preflight)
                if case!="missing-launch":dual.write_json(launch_path,launch)
                dual.write_row(root,current,dot);dual.write_row(root,current,row("shared"))
                peer=dual.row_path(root,"shared").read_bytes();original=dual.row_path(root,"dot").read_bytes()
                original_engine=(run/"state.json").read_bytes();original_preflight=(run/"exact-profile-preflight.json").read_bytes()
                def identity(pid):
                    for key,owner in (("live-owner",dot["owner"]),("live-child",[BOOT,321,"888"]),("live-outer",launch["owner"])):
                        if case==key and pid==owner[1]:return owner
                    return None
                def port_absence(value,port):
                    port_checks.append(port)
                    if case=="occupied-port":raise OSError("owned port occupied")
                    if case=="evidence-rebound":
                        # Equivalent JSON data with different bytes; the proof
                        # must not accept the late replacement.
                        (run/"state.json").write_bytes(original_engine+b" ")
                    if case=="launch-rebound":launch_path.write_bytes(launch_path.read_bytes()+b" ")
                    if case=="row-rebound":dual.write_row(root,current,dict(dot,seed=18))
                    if case=="mode-rebound":dual.write_json(root/dual.JOURNAL,dict(current,mode="a"*32))
                    if len(port_checks)==8:
                        rebound={"lock-rebound":handoff/"lock","common-rebound":root/dual.COMMON,
                                 "engine-rebound":engine_lock,"lane-rebound":root/dual.SUBDIR/"dot.lock",
                                 "admission-rebound":root/dual.SUBDIR/"admission.lock"}.get(case)
                        if rebound is not None:
                            rebound.rename(rebound.with_suffix(".old"));rebound.touch(mode=0o600)
                        if case=="lock-permissions":(handoff/"lock").chmod(0o644)

                with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                      patch.object(dual,"engine_registry_root",return_value=registry),
                      patch.object(dual,"cancelled_handoff_path",return_value=handoff),
                      patch.object(legacy,"identity",side_effect=identity),
                      patch.object(legacy,"boot_identity",return_value="12345678-1234-1234-1234-123456789abc" if case=="different-boot" else BOOT),
                      patch.object(dual,"engine_operation_lock_path",return_value=engine_lock),
                      patch.object(dual,"executable",side_effect=ValueError("pin") if case=="wrong-pin" else None),
                      patch.object(dual,"scope_absent",side_effect=ValueError("scope") if case=="populated-scope" else None),
                      patch.object(legacy,"docker_absent",return_value=case!="docker-present") as docker,
                      patch.object(legacy,"tagged",return_value=[42] if case=="tagged-process" else []),
                      patch.object(dual,"prove_own_loopback_absent",side_effect=port_absence) as ports):
                    if case=="valid":
                        # Existing ordinary entry point remains intentionally
                        # unable to release this same undrained journal row.
                        with self.assertRaisesRegex(ValueError,"same-boot unknown"):
                            dual.recover_lane("dot",dot["lease"])
                        result=dual.recover_cancelled_before_allocation("dot",dot["lease"],generation)
                        expected=deepcopy(dot);expected.update(status="clean",drained=True)
                        expected["operation"].update(phase="clean",generation=generation)
                        self.assertEqual(result,expected);self.assertEqual(dual.read_row(root,current,"dot"),expected)
                        self.assertEqual([entry.args[1] for entry in ports.call_args_list],list(dual.pool("dot",4))*2)
                        self.assertTrue(all(entry.args[0]["lease"]==dot["lease"] and entry.args[0]["lane"]=="dot"
                                            for entry in ports.call_args_list))
                        self.assertEqual(docker.call_args_list,[call("label=io.devcore.verify.generation="+generation)]*2)
                    else:
                        with self.assertRaises((ValueError,OSError,TypeError,KeyError)):
                            dual.recover_cancelled_before_allocation("dot","8"*32 if case=="wrong-lease" else dot["lease"],
                                                                    "b"*32 if case=="wrong-generation" else generation)
                        if case=="row-rebound":self.assertEqual(dual.read_row(root,current,"dot"),dict(dot,seed=18))
                        else:self.assertEqual(dual.row_path(root,"dot").read_bytes(),original)
                self.assertEqual(dual.row_path(root,"shared").read_bytes(),peer)
                if case!="evidence-rebound":self.assertEqual((run/"state.json").read_bytes(),original_engine)
                self.assertEqual((run/"exact-profile-preflight.json").read_bytes(),original_preflight)

    def test_dual_child_environment_never_carries_supervisor_credentials_or_legacy_db_authority(self):
        source={"HOME":"/wrong","PATH":"/bin","LANG":"C","GH_TOKEN":"synthetic",
                "SSH_AUTH_SOCK":"/synthetic/socket","TEST_DATABASE_PASSWORD":"synthetic",
                "NEWYOU_DOT_DB_RECORD":"/synthetic/record","NEWYOU_CAMPAIGN_RECORD":"/synthetic/campaign",
                "PAYSTACK_SECRET_KEY":"synthetic",legacy.FD:"9",legacy.LEASE:"x",
                "NEWYOU_EXECUTION_LANE":"shared","PYTHONPATH":"/synthetic/module"}
        with patch.object(dual,"account_home",return_value=Path("/approved-home")):
            env=dual.child_environment(source,"a"*32)
        self.assertEqual(env,{"HOME":"/approved-home","PATH":"/bin","LANG":"C",
                              "PYTHONDONTWRITEBYTECODE":"1","GIT_OPTIONAL_LOCKS":"0",legacy.TAG:"a"*32})

    def test_focus_event_replay_allows_only_selected_file_line_exclusions(self):
        file="test/line_test.exs"
        a=[file,"LineModule","test a",""];b=[file,"LineModule","test b",""]
        suite=dict(kind="suite",mode="execute",seed=17,max_cases=4)
        rows=[dict(kind="declared",identity=a),dict(kind="declared",identity=b),
              dict(kind="finished",identity=a,status="passed",us=1),
              dict(kind="finished",identity=b,status="excluded",us=0),
              dict(kind="module",file=file,status="passed",us=2),suite]
        self.assertEqual(local_verification.observe_focus(rows,[file+":7"],17),(1,1))
        for bad,targets in ((rows,[file]),(rows[:-2]+[suite],[file+":7"]),
                            ([*rows[:3],dict(rows[3],status="skipped"),*rows[4:]],[file+":7"]),
                            ([*rows[:3],dict(rows[3],status="failed"),*rows[4:]],[file+":7"]),
                            ([*rows[:2],dict(rows[2],status="excluded"),*rows[3:]],[file+":7"])):
            with self.assertRaises(ValueError):local_verification.observe_focus(bad,targets,17)

    def test_whole_recheck_charges_other_lane_even_before_engine(self):
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot",operation=dict(id="a"*32,kind="focused",phase="intent",launch=None,generation=None));peer=row("shared")
            dual.write_row(root,current,dot);dual.write_row(root,current,peer)
            frame=paging_frame(dot["scope"],2,after=ORIGIN+PAGE)
            measure=Mock(return_value=frame)
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",
                   side_effect=lambda pid:dot["owner"] if pid in (dot["owner"][1],os.getpid()) else peer["owner"]),
                  patch.object(dual,"held_descriptor"),patch.object(dual,"capacity",measure)):
                self.assertEqual(dual.recheck_capacity(root,current,dot,owner_update=True),frame)
                measure.assert_called_once_with(root,dot,[peer])
                actual=dual.read_row(root,current,"dot")
                self.assertEqual(actual["swap_witness"]["origin"],dot["swap_witness"]["origin"])
                self.assertEqual(actual["swap_witness"]["last"],ORIGIN+PAGE)
                self.assertEqual(dual.read_row(root,current,"shared"),peer)

    def test_effective_canonical_adapter_phase_rejects_wrong_worker_ordinal(self):
        dot=row("dot");record=engine_record(dot);record.update(state="running",cleanup="pending")
        for allocation in record["allocations"]:allocation["creation"]="verified"
        with TemporaryDirectory() as tmp:
            root=Path(tmp);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current);dual.write_row(root,current,dot)
            registry=root/"registry";registry.mkdir(mode=0o700)
            run=registry/("run-"+record["generation"]);run.mkdir(mode=0o700)
            work=run/"work";work.mkdir(mode=0o700)
            (work/"worker-1").mkdir(mode=0o700);(work/"worker-2").mkdir(mode=0o700)
            dual.write_json(run/"state.json",record)
            req=dict(execution_profile=dual.engine_profile(dot,2),source=record["source"],seed=17,deep=False,
                     generation=record["generation"],evidence=str(run/"evidence"),
                     shard=1,allocation=record["allocations"][0]["identity"])
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(dual,"engine_registry_root",return_value=registry),
                  patch.object(legacy,"identity",side_effect=lambda pid:record["owner"] if pid==record["owner"][1] else dot["owner"]),
                  patch.object(legacy,"ancestor",return_value=True),patch.object(dual,"held_descriptor"),
                  patch.object(dual,"require_scope_member") as member,
                  patch.object(dual,"git_identity",return_value=record["source"])):
                self.assertEqual(dual.adapter_authority(req,"shard",effective_work=work/"worker-1")[1],record)
                member.assert_called_once()
                with self.assertRaisesRegex(ValueError,"wrong exact worker ordinal"):
                    dual.adapter_authority(req,"shard",effective_work=work/"worker-2")
                with self.assertRaisesRegex(ValueError,"wrong or unowned"):
                    dual.adapter_authority(dict(req,allocation=record["allocations"][1]["identity"]),"shard",
                                           effective_work=work/"worker-1")
                with patch.object(dual.Path,"cwd",return_value=work/"worker-1"):
                    dual.validate_app_context("dot",dot["lease"],record["generation"],
                                              record["allocations"][0]["identity"],record["allocations"][0]["port"])
                    with self.assertRaises(ValueError):
                        dual.validate_app_context("dot",dot["lease"],record["generation"],
                                                  record["allocations"][1]["identity"],record["allocations"][1]["port"])

    def test_actual_focus_phase_cannot_claim_canonical_allocation(self):
        dot=row("dot",focus=[[*dual.FOCUS_PREFIX,"test/line_test.exs:7"]])
        record=engine_record(dot);record.update(state="preparing",cleanup="pending",
                                                 requested_focus_indices=[0],focus_indices=[0])
        for allocation in record["allocations"]:
            allocation.update(id=None,creation="not-submitted");allocation.pop("pg_scope")
        focus_id="a"*64
        focus=dict(focus_index=0,port=55800,identity="a"*32,id=focus_id,creation="verified",focus_clean=False,
                   focus_receipt_sha256=None,name=f"dc-verify-{record['generation']}-focus-0-55800",
                   pg_scope=dict(owner=[BOOT,900,"9"],relative="/system.slice/docker-"+focus_id+".scope",
                                 device=1,inode=900,oom=0,oom_kill=0))
        record["focus_allocations"]=[focus]
        with TemporaryDirectory() as tmp:
            root=Path(tmp);(root/dual.COMMON).touch(mode=0o600);(root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current);dual.write_row(root,current,dot)
            registry=root/"registry";registry.mkdir(mode=0o700);run=registry/("run-"+record["generation"]);run.mkdir(mode=0o700)
            work=run/"work";work.mkdir(mode=0o700);(work/"focus-0").mkdir(mode=0o700)
            dual.write_json(run/"state.json",record)
            req=dict(execution_profile=dual.engine_profile(dot,2),source=record["source"],seed=17,deep=False,
                     generation=record["generation"],evidence=str(run/"evidence"),focus_index=0,allocation=focus["identity"])
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(dual,"engine_registry_root",return_value=registry),
                  patch.object(legacy,"identity",side_effect=lambda pid:record["owner"] if pid==record["owner"][1] else dot["owner"]),
                  patch.object(legacy,"ancestor",return_value=True),patch.object(dual,"held_descriptor"),
                  patch.object(dual,"require_scope_member"),patch.object(dual,"git_identity",return_value=record["source"])):
                self.assertEqual(dual.adapter_authority(req,"focus",effective_work=work/"focus-0")[1],record)
                with self.assertRaises(ValueError):
                    dual.adapter_authority(dict(req,allocation=record["allocations"][0]["identity"]),"focus",
                                           effective_work=work/"focus-0")

    def test_outer_launcher_never_publishes_before_scope_exit_proof(self):
        from tests.test_agent_handoff import gate
        with TemporaryDirectory() as tmp:
            root=Path(tmp);(root/dual.COMMON).touch(mode=0o600)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            evidence=root/"handoff";state_path=evidence/"state.json"
            outer=[BOOT,os.getpid(),"123"];inner=[BOOT,987654,"456"]
            def launch(lane,workers,arguments,checkout,lease):
                self.assertFalse(state_path.exists())
                snapshot=row(lane,workers,lease=lease,owner=inner,status="clean",drained=True,
                             operation=dict(id="8"*32,kind="engine",phase="clean",launch=[BOOT,98,"2"],generation="7"*32))
                dual.write_json(evidence/f"dual-pending-{lease}.json",dict(binding=BINDING,local=[],dual_lease=snapshot))
                return 0
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",side_effect=lambda pid:outer if pid==os.getpid() else None),
                  patch.object(dual,"launch_scope",side_effect=launch),patch.object(gate,"ROOT",Path("/synthetic/dot")),
                  patch.object(gate,"worktree",return_value=(BINDING,[])),patch.object(gate,"verify_base"),
                  patch.object(dual,"scope_absent",side_effect=ValueError("scope still populated")),
                  patch.object(gate,"require_dual_local") as gate_check):
                with self.assertRaisesRegex(ValueError,"scope still populated"):
                    gate.launch_dual_local(state_path,BINDING,"dot",4)
                self.assertFalse(state_path.exists())
                gate_check.assert_not_called()
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",side_effect=lambda pid:outer if pid==os.getpid() else None),
                  patch.object(dual,"launch_scope",side_effect=launch),patch.object(gate,"ROOT",Path("/synthetic/dot")),
                  patch.object(gate,"worktree",return_value=(BINDING,[])),patch.object(gate,"verify_base"),
                  patch.object(dual,"scope_absent",side_effect=lambda *_:self.assertFalse(state_path.exists())),
                  patch.object(gate,"require_dual_local",side_effect=lambda *_:self.assertFalse(state_path.exists()))):
                self.assertEqual(gate.launch_dual_local(state_path,BINDING,"dot",4),0)
                self.assertTrue(dual.read_json(state_path)["dual_outer"]["scope_absent"])

    def test_failed_outer_scope_releases_exact_terminal_engine_or_focused_failure_only(self):
        from contextlib import nullcontext
        from tests.test_agent_handoff import gate
        cases={
            "engine":("release-only",True,True),
            "focused":("release-only",True,True),
            "focused-launch-record":("unverified",True,False),
            "focused-lease-record":("unverified",True,False),
            "focused-unknown-registry":("unverified",True,False),
            "focused-malformed-registry":("unverified",True,False),
            "focused-unknown-profile":("unverified",True,False),
            "focused-empty-profile":("unverified",True,False),
            "focused-stock-with-lane":("unverified",True,False),
            "focused-dual-wrong-lane":("unverified",True,False),
            "focused-occupied-port":("unverified",True,False),
            "already-clean":("no-release-needed",False,True),
            "no-row":("no-current-owned-reservation",False,False),
            "wrong-uuid":("no-current-owned-reservation",False,False),
            "wrong-source":("unverified",False,False),
            "unknown-drain":("unverified",False,False),
            "unknown-launch":("unverified",False,False),
            "no-operation":("unverified",False,False),
            "different-boot":("unverified",False,False),
            "live-owner":("unverified",False,False),
            "live-launch":("unverified",False,False),
            "populated-scope":("unverified",True,False),
            "missing-generation":("unverified",True,False),
            "ambiguous-generation":("unverified",True,False),
            "physical-absence-failed":("unverified",True,False),
            "wrong-installed-pin":("unverified",True,False),
            "contradictory-pending":("unverified",False,False),
            "failed-diagnostic-write":(None,False,False),
            "release-diagnostic-write":(None,True,True),
            "signaled":(None,False,False),
            "unknown-exit":(None,False,False),
        }
        for case,(disposition,recovery_attempt,clean) in cases.items():
            with self.subTest(case=case),TemporaryDirectory() as temporary:
                root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
                (root/dual.SUBDIR).mkdir(mode=0o700)
                current=mode(root);dual.write_json(root/dual.JOURNAL,current)
                registry=root/"registry";registry.mkdir(mode=0o700)
                directory=root/"handoff";state_path=directory/"state.json"
                lease="1"*32;outer=[BOOT,os.getpid(),"123"]
                inner=[BOOT,987654,"321"]
                other=row("shared");dual.write_row(root,current,other)
                other_bytes=dual.read_bytes(dual.row_path(root,"shared"))
                mode_bytes=dual.read_bytes(root/dual.JOURNAL)
                observed={}
                def launched(lane,workers,args,checkout,requested_lease):
                    self.assertEqual((lane,workers,requested_lease),("dot",4,lease))
                    self.assertFalse(state_path.exists())
                    if case=="unknown-exit":
                        raise OSError("indeterminate scope launch")
                    if case=="no-row":
                        return 7
                    dot=row("dot",owner=inner,status="quarantined",drained=True)
                    record=engine_record(dot)
                    record.update(state="failed",allocations=[])
                    if case.startswith("focused"):
                        dot["operation"]=dict(id="8"*32,kind="focused",phase="launched",
                                              launch=record["owner"],generation=None)
                        if case in ("focused-launch-record","focused-lease-record"):
                            # Matching either exact launch or exact lease is
                            # sufficient to forbid the automatic release.
                            foreign=dict(record)
                            if case=="focused-launch-record":
                                foreign["lane_lease"]="4"*32
                            else:
                                foreign["owner"]=[BOOT,876,"44"]
                            run=registry/("run-"+foreign["generation"]);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",foreign)
                            observed["record"]=(run/"state.json",dual.read_bytes(run/"state.json"))
                        elif case=="focused-unknown-registry":
                            run=registry/("run-"+"7"*32);run.mkdir(mode=0o700)
                            dual.atomic_write(run/"unexpected",b"unknown")
                        elif case=="focused-malformed-registry":
                            run=registry/("run-"+"7"*32);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",dict(record,lane_lease=None))
                        elif case in ("focused-unknown-profile","focused-empty-profile","focused-stock-with-lane",
                                      "focused-dual-wrong-lane"):
                            # Distinct launch/lease: only the closed profile
                            # discriminator, not an owned match, denies this.
                            foreign=dict(record,owner=[BOOT,876,"44"],lane_lease=None,lane=None,
                                         profile="unrecognized" if case=="focused-unknown-profile" else "")
                            if case=="focused-stock-with-lane":
                                foreign.update(profile=None,lane="shared",lane_lease="2"*32)
                            elif case=="focused-dual-wrong-lane":
                                foreign.update(profile="dual-four-dot",lane="shared",lane_lease="2"*32)
                            run=registry/("run-"+foreign["generation"]);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",foreign)
                        elif case=="focused":
                            # A genuine other-lane live row has a different
                            # lease and launch; never touch its resources.
                            peer_record=engine_record(deepcopy(other),generation="9"*32)
                            peer_record.update(owner=[BOOT,654,"44"],state="running",cleanup="pending")
                            run=registry/("run-"+peer_record["generation"]);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",peer_record)
                            observed["record"]=(run/"state.json",dual.read_bytes(run/"state.json"))
                            # Genuine historical stock records have no lane,
                            # lease or non-null profile; they may coexist.
                            for generation,explicit_profile in (("b"*32,False),("c"*32,True)):
                                stock=dict(generation=generation,owner=[BOOT,777,"5"],
                                           checkout="/synthetic/stock",source=record["source"],
                                           state="failed",cleanup="clean",allocations=[])
                                if explicit_profile:stock["profile"]=None
                                run=registry/("run-"+generation);run.mkdir(mode=0o700)
                                dual.write_json(run/"state.json",stock)
                            # Canonical state is published before allocations;
                            # an empty private planned directory is not a row.
                            (registry/("run-"+"a"*32)).mkdir(mode=0o700)
                    else:
                        if case!="missing-generation":
                            run=registry/("run-"+record["generation"]);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",record)
                            observed["record"]=(run/"state.json",dual.read_bytes(run/"state.json"))
                        if case=="ambiguous-generation":
                            duplicate=dict(record,generation="9"*32)
                            run=registry/("run-"+duplicate["generation"]);run.mkdir(mode=0o700)
                            dual.write_json(run/"state.json",duplicate)
                    if case=="already-clean":
                        dot["status"]="clean";dot["operation"]["phase"]="clean"
                    elif case=="wrong-uuid":
                        dot["lease"]="4"*32
                        dot["scope"]["relative"]=str(Path(dot["scope"]["relative"]).parent/
                                                       dual.scope_name("dot",dot["lease"]))
                    elif case=="wrong-source":
                        dot["binding"]=dict(BINDING,head="a"*40)
                    elif case=="unknown-drain":
                        dot["drained"]=False
                    elif case=="unknown-launch":
                        dot["operation"].update(phase="intent",launch=None)
                    elif case=="no-operation":
                        dot["operation"]=None
                    elif case=="different-boot":
                        dot["owner"]=["12345678-1234-1234-1234-123456789abc",inner[1],inner[2]]
                    elif case=="contradictory-pending":
                        dual.write_json(directory/f"dual-pending-{lease}.json",{"synthetic":True})
                    dual.write_row(root,current,dot)
                    observed["row"]=dual.read_bytes(dual.row_path(root,"dot"))
                    return -15 if case=="signaled" else 7
                def identity(pid):
                    if pid==os.getpid():return outer
                    if case=="live-owner" and pid==inner[1]:return inner
                    if case=="live-launch" and pid==321:return [BOOT,321,"888"]
                    return None
                original_write=dual.write_json
                probe=MagicMock()
                if case=="focused-occupied-port":
                    probe.bind.side_effect=OSError("exact own port occupied")
                sock=MagicMock()
                sock.__enter__.return_value=probe
                def write(path,value):
                    if ((case=="failed-diagnostic-write" and path.name.startswith("dual-failed-"))
                            or (case=="release-diagnostic-write" and path.name.startswith("dual-release-"))):
                        raise OSError("unavailable private diagnostic")
                    return original_write(path,value)
                with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                      patch.object(dual,"engine_registry_root",return_value=registry),
                      patch.object(legacy,"identity",side_effect=identity),
                      patch.object(legacy,"boot_identity",return_value=BOOT),
                      patch.object(dual,"scope_absent",side_effect=ValueError("scope still populated") if
                                   case=="populated-scope" else None),
                      patch.object(dual,"engine_operation_lock",return_value=nullcontext()),
                      patch.object(dual,"executable",return_value="/synthetic/engine",
                                   side_effect=ValueError("wrong installed pin") if case=="wrong-installed-pin" else None),
                      patch.object(legacy,"docker_absent",return_value=case!="physical-absence-failed") as absent,
                      patch.object(dual.socket,"socket",return_value=sock) as socket_factory,
                      patch.object(dual,"recover_lane",wraps=dual.recover_lane) as recovery,
                      patch.object(dual,"write_json",side_effect=write),
                      patch.object(dual,"launch_scope",side_effect=launched) as scope,
                      patch.object(gate,"uuid4",return_value=Mock(hex=lease)),
                      patch.object(gate,"ROOT",Path("/synthetic/dot")),
                      patch.object(gate,"require_dual_local") as success):
                    if case=="unknown-exit":
                        with self.assertRaisesRegex(OSError,"indeterminate scope launch"):
                            gate.launch_dual_local(state_path,BINDING,"dot",4)
                    else:
                        with self.assertRaisesRegex(ValueError,"dual scope deferred or failed; no canonical receipt"):
                            gate.launch_dual_local(state_path,BINDING,"dot",4)
                    scope.assert_called_once();success.assert_not_called()
                    self.assertEqual(recovery.call_count,int(recovery_attempt))
                    if recovery_attempt:
                        self.assertEqual(recovery.call_args.args,("dot",lease))
                        self.assertEqual(recovery.call_args.kwargs["expected_row"]["lease"],lease)
                    if case in ("engine","physical-absence-failed","release-diagnostic-write"):
                        absent.assert_called_once_with("label=io.devcore.verify.generation="+"7"*32)
                    else:
                        absent.assert_not_called()
                    if case=="focused":
                        self.assertEqual(probe.bind.call_args_list,
                                         [call(("127.0.0.1",port)) for port in dual.pool("dot",4)])
                        self.assertEqual(socket_factory.call_count,4)
                    elif case=="focused-occupied-port":
                        probe.bind.assert_called_once_with(("127.0.0.1",55800))
                        socket_factory.assert_called_once()
                    else:
                        socket_factory.assert_not_called()
                fail=directory/f"dual-failed-{lease}.json"
                result=directory/f"dual-release-{lease}.json"
                if case in ("failed-diagnostic-write","signaled","unknown-exit"):
                    self.assertFalse(fail.exists())
                else:
                    self.assertEqual(dual.read_json(fail)["scope_exit_code"],7)
                if disposition is None:
                    self.assertFalse(result.exists())
                else:
                    proof=dual.read_json(result)
                    self.assertEqual(proof["disposition"],disposition)
                    self.assertEqual(proof["failure_sha256"],hashlib.sha256(dual.read_bytes(fail)).hexdigest())
                    self.assertNotIn("local",proof)
                    if disposition=="release-only":
                        self.assertEqual(proof["operation"]["kind"],case)
                        self.assertEqual(proof["operation"]["generation"],"7"*32 if case=="engine" else None)
                if "row" in observed:
                    kept=dual.read_row(root,current,"dot")
                    if clean:
                        self.assertEqual(kept["status"],"clean")
                        self.assertTrue(kept["drained"])
                        self.assertEqual(kept["operation"]["phase"],"clean")
                    else:
                        self.assertEqual(dual.read_bytes(dual.row_path(root,"dot")),observed["row"])
                if "record" in observed:
                    path,content=observed["record"];self.assertEqual(dual.read_bytes(path),content)
                self.assertEqual(dual.read_bytes(dual.row_path(root,"shared")),other_bytes)
                self.assertEqual(dual.read_bytes(root/dual.JOURNAL),mode_bytes)
                self.assertFalse(state_path.exists())
                pending=directory/f"dual-pending-{lease}.json"
                self.assertEqual(pending.exists(),case=="contradictory-pending")

    def test_automatic_focused_absence_never_probes_unrequested_or_peer_port(self):
        with TemporaryDirectory() as temporary:
            registry=Path(temporary)
            focused=row("shared",2,status="quarantined",drained=True,
                        operation=dict(id="8"*32,kind="focused",phase="launched",
                                       launch=[BOOT,321,"8"],generation=None))
            sock=MagicMock();probe=sock.__enter__.return_value
            with (patch.object(dual,"engine_registry_root",return_value=registry),
                  patch.object(dual.socket,"socket",return_value=sock) as factory,
                  patch.object(legacy,"docker_absent") as docker):
                dual.prove_focused_release_absent(focused)
                self.assertEqual(probe.bind.call_args_list,
                                 [call(("127.0.0.1",55810)),call(("127.0.0.1",55811))])
                for port in (55800,55812,55434,5432):
                    with self.assertRaisesRegex(ValueError,"unexpected own dual reserved port"):
                        dual.prove_own_loopback_absent(focused,port)
                self.assertEqual(factory.call_count,2)
                docker.assert_not_called()

    def test_failed_outer_scope_recovery_rejects_same_lease_snapshot_rebound(self):
        from contextlib import nullcontext
        with TemporaryDirectory() as temporary:
            root=Path(temporary);(root/dual.COMMON).touch(mode=0o600)
            (root/dual.SUBDIR).mkdir(mode=0o700)
            current=mode(root);dual.write_json(root/dual.JOURNAL,current)
            dot=row("dot",status="quarantined",drained=True,
                    operation=dict(id="8"*32,kind="focused",phase="launched",
                                   launch=[BOOT,321,"8"],generation=None))
            rebound=dict(dot,seed=18)
            dual.write_row(root,current,rebound)
            before=dual.read_bytes(dual.row_path(root,"dot"))
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",return_value=None),patch.object(legacy,"boot_identity",return_value=BOOT),
                  patch.object(dual,"engine_operation_lock",return_value=nullcontext()),
                  patch.object(dual,"executable") as executable,
                  patch.object(dual,"scope_absent") as scope,
                  patch.object(dual,"prove_focused_release_absent") as focused_absence):
                with self.assertRaisesRegex(ValueError,"recovery authority changed or is uncertain"):
                    dual.recover_lane("dot",dot["lease"],expected_row=dot)
                executable.assert_not_called();scope.assert_not_called();focused_absence.assert_not_called()
            self.assertEqual(dual.read_bytes(dual.row_path(root,"dot")),before)
            # Even a same-lease change after the initial exact lock-bound
            # check cannot be silently released by the final journal write.
            dual.write_row(root,current,dot)
            observed=[]
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(dual,"state_root",return_value=root),
                  patch.object(legacy,"identity",return_value=None),patch.object(legacy,"boot_identity",return_value=BOOT),
                  patch.object(dual,"engine_operation_lock",return_value=nullcontext()),
                  patch.object(dual,"executable",return_value="/synthetic/engine"),
                  patch.object(dual,"scope_absent",side_effect=lambda _:dual.write_row(root,current,rebound)),
                  patch.object(dual,"prove_focused_release_absent",side_effect=lambda value:observed.append(deepcopy(value))) as focused_absence):
                with self.assertRaisesRegex(ValueError,"recovery changed before release"):
                    dual.recover_lane("dot",dot["lease"],expected_row=dot)
                focused_absence.assert_called_once()
                self.assertEqual(observed,[dot])
            self.assertEqual(dual.read_bytes(dual.row_path(root,"dot")),before)

    def test_existing_t3_four_or_two_maps_to_shared_only_after_real_mode(self):
        from tests.test_agent_handoff import gate
        from types import SimpleNamespace
        args=SimpleNamespace(dual_lane=None,dual_scope_lease=None,verification="parallel",approve_parallel=True,
                             disposable_port=None,workers=None,four_or_two=True)
        self.assertIsNone(gate.dual_selection(args,False))
        self.assertEqual(gate.dual_selection(args,True),("shared",4))
        args.four_or_two=False;args.workers=2
        self.assertEqual(gate.dual_selection(args,True),("shared",2))
        args.dual_lane="dot";args.workers=None
        self.assertEqual(gate.dual_selection(args,True),("dot",4))
        with self.assertRaises(ValueError):gate.dual_selection(args,False)
        args.verification="serial"
        with self.assertRaises(ValueError):gate.dual_selection(args,True)

    def test_dual_gated_wait_preserves_landed_managed_adoption_reaping(self):
        dot=row("dot")
        op=dict(id="8"*32,kind="engine",phase="intent",launch=None,generation=None)
        dot["operation"]=op
        value=dual.Lease(Path("/synthetic"),{},dot,(3,4))
        child=Mock(pid=789);child.wait.return_value=0
        with (patch.object(value,"load",return_value=dot),patch.object(value,"record_launch") as record,
              patch.object(dual,"recheck_capacity"),patch.object(dual,"child_environment",return_value={}),
              patch.object(dual.subprocess,"Popen",return_value=child),
              patch.object(dual.os,"pipe",return_value=(1000,1001)),patch.object(dual.os,"close"),
              patch.object(dual.os,"write",return_value=1),patch.object(legacy,"wait_managed") as managed):
            self.assertEqual(value.launch(["/synthetic/worker"],cwd=Path("/synthetic"),stdout=None),0)
            record.assert_called_once_with(789)
            managed.assert_called_once_with(child)
            child.wait.assert_called_once()

    def test_retained_focus_event_artifact_digest_and_summary_replay_are_both_required(self):
        target="test/new_you/local_config_test.exs:24"
        dot=row("dot",focus=[[*dual.FOCUS_PREFIX,target]])
        record=engine_record(dot)
        cid="a"*64
        focus=dict(focus_index=0,port=55800,identity="a"*32,id=cid,creation="absent",focus_clean=True,
                   name=f"dc-verify-{record['generation']}-focus-0-55800",
                   pg_scope=dict(owner=[BOOT,900,"9"],relative="/system.slice/docker-"+cid+".scope",
                                 device=1,inode=900,oom=0,oom_kill=0))
        record.update(requested_focus_indices=[0],focus_indices=[0],focus_allocations=[focus])
        with TemporaryDirectory() as tmp:
            evidence=Path(tmp);profile=dual.engine_profile(dot,2)
            common=local_verification.common_request(record,profile,evidence)
            ack={k:v for k,v in common.items() if k!="evidence"}
            def phase(name,request,response):
                directory=evidence/name;directory.mkdir(mode=0o700)
                dual.write_json(directory/"request.json",dict(common,**request))
                dual.write_json(directory/"output.json",dict(ack,**response))
                dual.atomic_write(directory/"diagnostic.log",b"synthetic")
            for stage in ("before-focus-0","before-focus-db-0"):
                phase("capacity-"+stage,{"stage":stage},{"status":"accepted"})
            file=target.split(":")[0];identity=[file,"Config","test x",""]
            events=[dict(kind="declared",identity=identity),dict(kind="finished",identity=identity,status="passed",us=1),
                    dict(kind="module",file=file,status="passed",us=2),
                    dict(kind="suite",mode="execute",seed=17,max_cases=4)]
            summary=dict(index=0,command=dot["focus"][0],seed=17,tests=1,excluded=0,status="passed")
            phase("focus-0",dict(focus_index=0,allocation=focus["identity"]),
                  dict(status="passed",focus_index=0,allocation=focus["identity"],focused=summary,focus_events=events))
            path=evidence/"focus-0/output.json";focus["focus_receipt_sha256"]=dual.evidence_sha256(path)
            self.assertEqual(local_verification.replay_focus(dot,record,profile,evidence,{}),[summary])
            bad=dual.read_json(path);bad["focused"]["tests"]=99;dual.write_json(path,bad)
            with self.assertRaises(ValueError):local_verification.replay_focus(dot,record,profile,evidence,{})
            focus["focus_receipt_sha256"]=dual.evidence_sha256(path)
            with self.assertRaisesRegex(ValueError,"summary differs"):
                local_verification.replay_focus(dot,record,profile,evidence,{})

    def test_mixed_explicit_two_four_capacity_differs_from_requested_four_fallback(self):
        explicit=dual.required_capacity([row("dot",4),row("shared",2)])
        self.assertEqual(explicit,(20*dual.GIB+dual.GIB//2,18400))
        # The consumer cannot shrink the actual whole-operation reservation
        # merely because the engine later selected two of requested four.
        self.assertEqual(dual.required_capacity([row("dot",4),row("shared",4)]),(23*dual.GIB,23200))
