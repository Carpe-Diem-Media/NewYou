"""Offline tests; all lease paths and process/engine proofs are synthetic."""
from copy import deepcopy
import hashlib
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import Mock, patch

from tools import dual_verification_lease as dual, full_verification_lease as legacy
from tools import local_verification

PIN={"version":"1.5.0","release":"a"*40,"sha256":"b"*64}
BOOT="01234567-89ab-cdef-0123-456789abcdef"
BINDING={"head":"c"*40,"tree":"d"*40,"base":"e"*40,"merge_base":"e"*40}


def row(lane="dot",requested=4,**extra):
    identifier=("1" if lane=="dot" else "2")*32
    scope={"relative":f"/user.slice/user-{os.getuid()}.slice/app.slice/{dual.scope_name(lane,identifier)}",
           "device":1,"inode":2 if lane=="dot" else 3,"memory_max":dual.APP_MEMORY[requested],
           "memory_high":dual.APP_MEMORY[requested]-dual.MIB*512,
           "cpu_milli":dual.APP_CPU[requested],"swap_max":0}
    value=dict(schema=1,mode="3"*32,lane=lane,lease=identifier,owner=[BOOT,123 if lane=="dot" else 124,"999"],
              checkout="/synthetic/"+lane,binding=BINDING.copy(),requested=requested,scope=scope,seed=17,
              deep=False,focus=[["python3","-m","unittest","tests.test_x"]],operation=None,
              status="active",drained=False,fds=[3,4])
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
                requested_workers=lease["requested"],schedulers=2,seed=lease["seed"],deep=lease["deep"],
                allocations=allocations,state="completed",cleanup="clean",requested_focus_indices=[],
                focus_indices=[],focus_allocations=[],cache="hit")


def synthetic_evidence(root,lease,record):
    run=root/("run-"+record["generation"]);run.mkdir(mode=0o700)
    evidence=run/"evidence";evidence.mkdir(mode=0o700)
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
    def test_approved_pin_is_exact_verified_published_release_not_source_commit(self):
        expected = {"version": "1.5.0",
                    "release": "38e58d9a2f029deafd9687c1fa834e72c0e2a970",
                    "sha256": "759287487120e45d37d3466b8998b71b75d5b60076550af4c086e65c2be66fe6"}
        self.assertEqual(dual.approved_pin(), expected)
        self.assertNotEqual(expected["release"], dual.ENGINE_SOURCE)
        supplied = dual.approved_pin()
        supplied["release"] = "0" * 40
        self.assertEqual(dual.approved_pin(), expected)

    def test_unapproved_or_malformed_pin_cannot_activate_or_launch(self):
        for value in (None, {}, dict(PIN, version="1.4.1"),
                      dict(PIN, release="v1.5.0"), dict(PIN, sha256="0" * 63),
                      dict(PIN, tag="v1.5.0")):
            with (self.subTest(value=value), patch.object(dual,"APPROVED_RELEASE",value),
                  patch.object(dual,"state_root") as root,
                  patch.object(dual,"executable") as execute, self.assertRaises(ValueError)):
                dual.activate()
            root.assert_not_called()
            execute.assert_not_called()

    def test_foreign_release_and_candidate_pin_refused_before_executable_lookup(self):
        approved = dual.approved_pin()
        for value in (dict(approved, release=dual.ENGINE_SOURCE),
                      dict(approved, version="1.4.1"),
                      dict(approved, sha256="0" * 64)):
            with (self.subTest(value=value), patch.object(dual,"account_home") as home,
                  patch.object(dual.subprocess,"check_output") as run, self.assertRaises(ValueError)):
                dual.executable(value)
            home.assert_not_called()
            run.assert_not_called()

    def test_exact_pin_rejects_shadow_and_wrong_bytes_before_version_query(self):
        pin = dual.approved_pin()
        with TemporaryDirectory() as temporary:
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
                  patch.object(dual,"scope_absent"),patch.object(dual,"engine_operation_lock",return_value=nullcontext())):
                with self.assertRaisesRegex(ValueError,"same-boot unknown"):
                    dual.recover_lane("dot",dot["lease"])
                dot["drained"]=True;dual.write_row(root,current,dot)
                dual.recover_lane("dot",dot["lease"])
                self.assertEqual(dual.read_row(root,current,"dot")["status"],"clean")
                self.assertEqual(dual.row_path(root,"shared").read_bytes(),before)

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
            dot=row("dot");peer=row("shared")
            dual.write_row(root,current,dot);dual.write_row(root,current,peer)
            measure=Mock(return_value={"accepted":True})
            with (patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",
                   side_effect=lambda pid:dot["owner"] if pid==dot["owner"][1] else peer["owner"]),
                  patch.object(dual,"held_descriptor"),patch.object(dual,"capacity",measure)):
                self.assertEqual(dual.recheck_capacity(root,current,dot),{"accepted":True})
                measure.assert_called_once_with(root,dot,[peer])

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
