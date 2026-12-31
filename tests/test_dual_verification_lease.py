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
                allocations=allocations,state="completed",cleanup="clean")


class DualLeaseTests(TestCase):
    def test_private_candidate_cannot_activate_or_launch(self):
        self.assertIsNone(dual.APPROVED_RELEASE)
        with patch.object(dual.subprocess,"call") as run, self.assertRaises(ValueError):
            dual.approved_pin()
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
        dot=row("dot")
        record=engine_record(dot)
        verdict=dict(protocol=1,status="complete",source=record["source"],base=BINDING["base"],
                generation=record["generation"],seed=17,deep=False,
                allocations=[a["identity"] for a in record["allocations"]],tests=100,
                execution_profile=dual.engine_profile(dot,2),focused=[])
        with patch.object(dual,"APPROVED_RELEASE",PIN),patch.object(legacy,"identity",return_value=None):
            self.assertEqual(local_verification.dual_receipt(record,verdict,dot)["tests"],100)
            peer=row("shared"); engine_record(peer)
            with self.assertRaises(ValueError):
                local_verification.dual_receipt(record,verdict,peer)
            for field,value in (("lane_lease","0"*32),("consumer_mode","0"*32),
                                ("owner",[BOOT,999,"888"]),("seed",18)):
                with self.subTest(field=field),self.assertRaises(ValueError):
                    local_verification.dual_receipt(dict(record,**{field:value}),verdict,dot)
            with self.assertRaises(ValueError):
                local_verification.dual_receipt(record,dict(verdict,execution_profile=dict(verdict["execution_profile"],workers=2.0)),dot)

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
