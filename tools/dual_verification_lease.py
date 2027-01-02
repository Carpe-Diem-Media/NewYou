"""Private dual-four whole-operation custody (WELL-579).

The versioned whole-operation paging witness is pinned to the exact reviewed
compatible release for separately owner-authorized qualification. Pinning is
not activation or daily qualification. Never activate using a candidate
digest, caller assertion, raw Docker endpoint, copied legacy executable or
an alternate state root. Same-UID cooperating workflows, not isolation from a
malicious same-UID process, are the supported threat boundary.
"""
from contextlib import contextmanager, ExitStack
from dataclasses import dataclass
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import pwd
import re
import shutil
import socket
import sys
import stat
import subprocess
import tempfile
import time
from uuid import uuid4

from tools import full_verification_lease as legacy
from tools import parallel_admission as admission

GIB = 1024**3
MIB = 1024**2
MODE_SCHEMA = 2  # deliberately unsupported by every legacy full-lease caller.
MODE_KIND = "newyou-dual-four-v1"
LANE_SCHEMA = 2  # Mandatory whole-operation paging witness; old active readers fail closed.
LANES = {"dot": (55800, 55801, 55802, 55803), "shared": (55810, 55811, 55812, 55813)}
APP_MEMORY = {2: 4*GIB, 4: 11*GIB//2}
APP_CPU = {2: 4000, 4: 8000}
PG_MEMORY = 512*MIB
PG_CPU = 400
HOST_MEMORY = 8*GIB  # Includes future capped persistent DB service allowances.
HOST_CPU = 4000
DISK_FLOOR = 15*GIB
DUAL_PAGING_HIGH = 15*GIB
DUAL_PAGING_PRELAUNCH_MAX = 48*MIB
DUAL_PAGING_DIVISOR = 500
DUAL_PAGING_INTERVAL_MIN = 4.5
DUAL_PAGING_INTERVAL_MAX = 6.0
DUAL_PAGING_HARD_MAX = 64*MIB
CGROUP = Path("/sys/fs/cgroup")
ENGINE_SOURCE = "db68230fe2a4c4a76fb1d704a1c623e595a55765"
ENGINE_SOURCE_SHA256 = "7cdfabe56193a1db65efad87c1c8fe1ccff31282658c4bf8064e168c80734d59"
# Exact prior released bytes for historical clean evidence only. They never
# grant this consumer live mode, executable, recovery or activation authority.
HISTORICAL_RELEASE_V151 = {
    "version": "1.5.1",
    "release": "ffe5c9fc93f9c8019ac470db63221acf8a232598",
    "sha256": "becc8b582888a75f4ca0710ecab4e68d1fb4b34d410609cc5836cd4b64f6b82e",
}
# Signed v1.5.2 tag's peeled merged release commit and authenticated
# executable bytes, not the earlier reviewed source head. Roll back/archive
# the prior mode using its exact old consumer first. Cutover is separate.
APPROVED_RELEASE = {
    "version": "1.5.2",
    "release": "35344b66fa47db4528edb4bacc9f6c3495faadf1",
    "sha256": "7cdfabe56193a1db65efad87c1c8fe1ccff31282658c4bf8064e168c80734d59",
}
COMMON = "parallel.lock"
JOURNAL = "full-lease.json"
SUBDIR = "dual-four-v1"
HASH = re.compile(r"[0-9a-f]{64}")
SHA = re.compile(r"[0-9a-f]{40}|[0-9a-f]{64}")
TERMINAL = {"completed", "failed", "cancelled", "incomplete"}


def require(condition, message):
    legacy.require(condition, message)


def account_home():
    home=Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    require(Path.home().resolve()==home and os.environ.get("HOME")==str(home),
            "HOME does not match the canonical workstation account")
    return home


def state_root():
    account_home()
    return admission.state_directory()


def directory(path, *, create=False):
    if create:
        path.mkdir(mode=0o700, parents=False, exist_ok=True)
    info = path.lstat()
    require(stat.S_ISDIR(info.st_mode) and path.resolve() == path
            and info.st_uid == os.getuid() and info.st_mode & 0o077 == 0,
            "unsafe dual verification directory")
    return path


def read_bytes(path, *, missing=False, limit=2*1024*1024):
    info = legacy.strict_stat(path)
    if info is None and missing:
        return None
    require(info is not None and legacy.private_file(info), "unsafe dual verification record")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        require(os.path.samestat(info, os.fstat(stream.fileno())), "dual verification record changed")
        payload = stream.read(limit+1)
        final=os.fstat(stream.fileno())
        current=path.lstat()
        require(len(payload)<=limit and len(payload)==info.st_size==final.st_size==current.st_size
                and info.st_mtime_ns==final.st_mtime_ns==current.st_mtime_ns
                and os.path.samestat(info,final) and os.path.samestat(info,current),
                "oversized or changed dual verification record")
        return payload


def read_json(path, *, missing=False):
    payload = read_bytes(path, missing=missing)
    return None if payload is None else json.loads(payload, object_pairs_hook=legacy.unique)


def atomic_write(path, payload):
    prior = legacy.strict_stat(path)
    require(prior is None or legacy.private_file(prior), "unsafe existing dual record")
    fd, name = tempfile.mkstemp(prefix=".dual-", dir=path.parent)
    temporary = Path(name)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        temporary.replace(path)
        fsync_directory(path.parent)
    finally:
        temporary.unlink(missing_ok=True)


def evidence_sha256(path, *, limit=64*1024*1024):
    info=path.lstat()
    require(legacy.private_file(info) and info.st_size<=limit,"unsafe or oversized dual evidence")
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    checksum=hashlib.sha256()
    size=0
    with os.fdopen(fd,"rb") as stream:
        require(os.path.samestat(info,os.fstat(stream.fileno())),"dual evidence inode changed")
        while True:
            block=stream.read(1024*1024)
            if not block:break
            size+=len(block)
            require(size<=limit,"oversized dual evidence")
            checksum.update(block)
        final=os.fstat(stream.fileno())
    require(os.path.samestat(info,final) and os.path.samestat(info,path.lstat())
            and size==info.st_size==final.st_size and info.st_mtime_ns==final.st_mtime_ns,
            "dual evidence changed during digest")
    return checksum.hexdigest()


def evidence_json(path):
    directory(path.parent)
    payload=read_bytes(path,limit=16*1024*1024)
    return json.loads(payload,object_pairs_hook=legacy.unique),hashlib.sha256(payload).hexdigest()


def git_environment():
    env={key:value for key,value in os.environ.items() if not key.startswith("GIT_")}
    env.update(GIT_OPTIONAL_LOCKS="0",GIT_NO_REPLACE_OBJECTS="1",GIT_CONFIG_NOSYSTEM="1",GIT_CONFIG_GLOBAL="/dev/null")
    return env


def git_identity(work):
    values=subprocess.check_output(["/usr/bin/git","rev-parse","--show-toplevel","HEAD","HEAD^{tree}"],
                                   cwd=work,env=git_environment(),text=True,timeout=10).splitlines()
    require(len(values)==3 and values[0]==str(work) and all(SHA.fullmatch(v) for v in values[1:]),
            "effective actual Git checkout identity differs")
    return {"head":values[1],"tree":values[2]}


def require_scope_member(row,pid):
    owner=legacy.identity(pid)
    require(legacy.valid_identity(owner),"effective dual child process identity unavailable")
    scope=observe_scope(row)["scope"]
    path=Path(f"/proc/{pid}/cgroup")
    first=path.read_text().splitlines()
    members=[Path(line[3:]) for line in first if line.startswith("0::")]
    relative=Path(scope["relative"])
    require(len(members)==1 and members[0].is_absolute() and ".." not in members[0].parts
            and (members[0]==relative or relative in members[0].parents),
            "effective dual child escaped actual scoped capacity")
    scope_path(str(members[0]))
    require(legacy.identity(pid)==owner and path.read_text().splitlines()==first
            and observe_scope(row)["scope"]==scope,"effective dual scoped process changed")


def fsync_directory(path):
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def write_json(path, row):
    atomic_write(path, (json.dumps(row, sort_keys=True, separators=(",", ":"))+"\n").encode())


@contextmanager
def file_lock(path, *, shared=False, wait=0):
    """Never truncate or replace the existing common lock's physical inode."""
    directory(path.parent)
    fd = os.open(path, os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW|os.O_NONBLOCK, 0o600)
    try:
        info = os.fstat(fd)
        require(legacy.private_file(info) and os.path.samestat(info, path.lstat()),
                "unsafe dual verification lock")
        deadline=time.monotonic()+wait
        while True:
            try:
                fcntl.flock(fd, (fcntl.LOCK_SH if shared else fcntl.LOCK_EX)|fcntl.LOCK_NB)
                break
            except BlockingIOError as error:
                if time.monotonic()>=deadline:
                    raise admission.AdmissionError("dual verification lane or global authority is occupied") from error
                time.sleep(0.02)
        require(os.path.samestat(info, path.lstat()), "dual verification lock inode changed")
        yield fd
    finally:
        os.close(fd)


def held_descriptor(path, pid, fd, *, shared):
    """Nonmutating exact open-file-description proof, including lock kind."""
    require(type(fd) is int and fd >= 0 and type(pid) is int and pid > 0,
            "invalid dual inherited descriptor")
    info = path.lstat()
    endpoint = Path(f"/proc/{pid}/fd/{fd}")
    require(legacy.private_file(info) and os.path.samestat(info, endpoint.stat()),
            "dual inherited descriptor points at a different inode")
    mode = "READ" if shared else "WRITE"
    matches = []
    for line in Path(f"/proc/{pid}/fdinfo/{fd}").read_text().splitlines():
        fields = line.split()
        if len(fields) != 9 or fields[:1] != ["lock:"] or fields[2:5] != ["FLOCK", "ADVISORY", mode]:
            continue
        dev = fields[6].split(":")
        if len(dev) == 3 and fields[7:] == ["0", "EOF"] and (
            int(dev[0],16), int(dev[1],16), int(dev[2])) == (
                os.major(info.st_dev), os.minor(info.st_dev), info.st_ino):
            matches.append(fields)
    require(len(matches) == 1 and os.path.samestat(info, path.lstat())
            and os.path.samestat(info, endpoint.stat()), "dual inherited lease is not actually held")


def valid_pin(pin):
    return (isinstance(pin,dict) and set(pin)=={"version","release","sha256"}
            and pin["version"]=="1.5.2" and isinstance(pin["release"],str)
            and SHA.fullmatch(pin["release"]) and isinstance(pin["sha256"],str) and HASH.fullmatch(pin["sha256"]))


def approved_pin():
    require(valid_pin(APPROVED_RELEASE), "dual verification released qualification pin is not approved")
    return dict(APPROVED_RELEASE)


def executable(pin):
    require(pin == approved_pin(), "dual engine release is not the approved pin")
    home = account_home()
    chosen = shutil.which("devcore-project")
    path = home/".local/bin/devcore-project"
    require(chosen is not None and Path(chosen) == path and path.resolve() == path,
            "dual engine is absent or shadowed")
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
            and info.st_mode & 0o022 == 0 and info.st_nlink == 1, "unsafe dual engine file")
    with path.open("rb") as stream:
        require(os.path.samestat(info, os.fstat(stream.fileno()))
                and hashlib.file_digest(stream,"sha256").hexdigest() == pin["sha256"],
                "dual engine digest differs")
    # Only the exact approved released bytes may run even for this version
    # query; approval of a mutable tag name or a candidate version is insufficient.
    version = subprocess.check_output([str(path),"--version"],text=True,timeout=10).strip()
    require(version == "devcore-project "+pin["version"], "dual engine version differs")
    return str(path)


def mode_record(root, *, phases=("active",)):
    value = read_json(root/JOURNAL)
    require(isinstance(value,dict) and set(value)=={"schema","kind","mode","phase","pin",
            "legacy_sha256","common_identity"} and value["schema"]==MODE_SCHEMA
            and type(value["schema"]) is int and value["kind"]==MODE_KIND
            and legacy.identifier(value["mode"]) and value["phase"] in phases
            and valid_pin(value["pin"]) and value["pin"]==approved_pin()
            and (value["legacy_sha256"] is None or (isinstance(value["legacy_sha256"],str)
                 and HASH.fullmatch(value["legacy_sha256"])))
            and isinstance(value["common_identity"],list) and len(value["common_identity"])==2
            and all(type(v) is int and v>=0 for v in value["common_identity"]),
            "dual migration journal absent, invalid or not active")
    info=(root/COMMON).lstat()
    require(legacy.private_file(info) and value["common_identity"]==[info.st_dev,info.st_ino],
            "dual migration common lock inode changed")
    return value


def pool(lane, workers):
    require(lane in LANES and type(workers) is int and workers in (2,4), "invalid dual lane/count")
    return LANES[lane][:workers]


def scope_name(lane, lease):
    require(lane in LANES and legacy.identifier(lease),"invalid dual lane custody")
    return f"newyou-dual-{lane}-{lease}.scope"


def scope_path(relative, *, mount=CGROUP):
    rel=Path(relative)
    require(rel.is_absolute() and ".." not in rel.parts and len(rel.parts)>3
            and rel.parts[1:3]==("user.slice",f"user-{os.getuid()}.slice"), "unsafe dual scope path")
    leaf=mount/rel.relative_to("/")
    require(leaf.resolve()==leaf and (mount/"cgroup.controllers").is_file(), "canonical cgroup v2 unavailable")
    return leaf


def validate_scope(scope,lane,lease,workers):
    require(isinstance(scope,dict) and set(scope)=={"relative","device","inode","memory_max",
            "memory_high","cpu_milli","swap_max"}
            and isinstance(scope["relative"],str) and Path(scope["relative"]).name==scope_name(lane,lease)
            and all(type(scope[key]) is int and scope[key]>=0 for key in scope if key!="relative")
            and scope["inode"]>0 and scope["memory_max"]==APP_MEMORY[workers]
            and scope["memory_high"]==APP_MEMORY[workers]-512*MIB
            and scope["cpu_milli"]==APP_CPU[workers] and scope["swap_max"]==0,
            "actual dual application envelope differs")
    rel=Path(scope["relative"])
    require(rel.is_absolute() and ".." not in rel.parts and len(rel.parts)>3
            and rel.parts[1:3]==("user.slice",f"user-{os.getuid()}.slice"), "invalid owner scope path")


def observe_scope(row, *, proc=Path("/proc"), mount=CGROUP):
    owner=row["owner"]
    require(legacy.valid_identity(owner) and legacy.identity(owner[1])==owner,"dual supervisor identity unavailable")
    source=proc/str(owner[1])/"cgroup"
    first=source.read_text().splitlines()
    matches=[line[3:] for line in first if line.startswith("0::")]
    require(len(matches)==1,"actual dual application membership unavailable")
    relative=matches[0]
    leaf=scope_path(relative,mount=mount); info=leaf.stat()
    quota,period=(leaf/"cpu.max").read_text().split()
    require(quota.isdecimal() and period.isdecimal() and int(period)>0
            and int(quota)*1000%int(period)==0,"actual dual CPU limit unavailable")
    scope=dict(relative=relative,device=info.st_dev,inode=info.st_ino,
               memory_max=int((leaf/"memory.max").read_text()),memory_high=int((leaf/"memory.high").read_text()),
               cpu_milli=int(quota)*1000//int(period),swap_max=int((leaf/"memory.swap.max").read_text()))
    validate_scope(scope,row["lane"],row["lease"],row["requested"])
    require(row.get("scope") in (None,scope),"dual application scope rebound")
    before=int((leaf/"memory.current").read_text())
    stats=dict(line.split() for line in (leaf/"memory.stat").read_text().splitlines())
    after=int((leaf/"memory.current").read_text())
    events=dict(line.split() for line in (leaf/"memory.events").read_text().splitlines())
    anon=int(stats["anon"])
    require(0<=before<=scope["memory_max"] and 0<=after<=scope["memory_max"] and anon>=0
            and int((leaf/"memory.swap.current").read_text())==0
            and int(events["oom"])==int(events["oom_kill"])==0,"dual scope resource limits or prior OOM exceeded")
    require(legacy.identity(owner[1])==owner and source.read_text().splitlines()==first
            and os.path.samestat(info,leaf.stat()),"dual scope identity changed during observation")
    return dict(scope=scope,anon=min(before,after,anon),oom=int(events["oom"]),oom_kill=int(events["oom_kill"]))


def validate_row(row,mode,lane):
    require(isinstance(row,dict) and set(row)=={"schema","mode","lane","lease","owner","checkout","binding",
            "requested","scope","seed","deep","focus","operation","status","drained","fds","swap_witness"}
            and row["schema"]==LANE_SCHEMA and type(row["schema"]) is int and row["mode"]==mode["mode"]
            and row["lane"]==lane and lane in LANES and legacy.identifier(row["lease"])
            and legacy.valid_identity(row["owner"]) and row["status"] in ("active","quarantined","clean")
            and isinstance(row["checkout"],str) and Path(row["checkout"]).is_absolute()
            and str(Path(row["checkout"]))==row["checkout"] and type(row["requested"]) is int
            and row["requested"] in (2,4) and type(row["seed"]) is int and 0<=row["seed"]<=1_000_000
            and type(row["deep"]) is bool and type(row["drained"]) is bool
            and isinstance(row["fds"],list) and len(row["fds"])==2
            and row["fds"][0]!=row["fds"][1] and all(type(fd) is int and fd>=0 for fd in row["fds"]),
            "invalid dual lane journal")
    binding=row["binding"]
    require(isinstance(binding,dict) and set(binding)=={"head","tree","base","merge_base"}
            and all(isinstance(v,str) and SHA.fullmatch(v) for v in binding.values()),
            "invalid dual source binding")
    validate_scope(row["scope"],lane,row["lease"],row["requested"])
    validate_dual_paging(row["swap_witness"],aligned=True)
    require_dual_prelaunch_budget(row["swap_witness"])
    focus=row["focus"]
    require(isinstance(focus,list) and 0<len(focus)<=100 and all(isinstance(argv,list)
            and 0<len(argv)<=100 and all(isinstance(arg,str) and 0<len(arg)<=4096 and "\x00" not in arg for arg in argv)
            for argv in focus),"invalid scoped dual focused command binding")
    op=row["operation"]
    if op is not None:
        require(isinstance(op,dict) and set(op)=={"id","kind","phase","launch","generation"}
                and legacy.identifier(op["id"]) and op["kind"] in ("focused","engine")
                and op["phase"] in ("intent","not-submitted","launched","clean")
                and (op["phase"]!="not-submitted" or (op["launch"] is None and op["generation"] is None))
                and (op["launch"] is None or legacy.valid_identity(op["launch"]))
                and (op["generation"] is None or legacy.identifier(op["generation"]))
                and (op["kind"]=="engine" or op["generation"] is None),"invalid dual operation custody")
    require(row["status"]!="clean" or (row["drained"] and (op is None or op["phase"] in ("clean","not-submitted"))),
            "unclean terminal dual lane journal")
    return row


def row_path(root,lane):
    require(lane in LANES,"unknown dual lane")
    return root/SUBDIR/(lane+".json")


def read_row(root,mode,lane):
    value=read_json(row_path(root,lane),missing=True)
    return None if value is None else validate_row(value,mode,lane)


def write_row(root,mode,row):
    write_json(row_path(root,row["lane"]),validate_row(row,mode,row["lane"]))


def scope_absent(row):
    leaf=scope_path(row["scope"]["relative"])
    info=legacy.strict_stat(leaf)
    if info is not None:
        require([info.st_dev,info.st_ino]==[row["scope"]["device"],row["scope"]["inode"]]
                and dict(line.split() for line in (leaf/"cgroup.events").read_text().splitlines()).get("populated")=="0",
                "dual scope still populated or rebound")


def scope_only_supervisor(row):
    observation=observe_scope(row)
    leaf=scope_path(observation["scope"]["relative"])
    require(set((leaf/"cgroup.procs").read_text().split())=={str(row["owner"][1])},
            "whole dual application scope still has other processes")
    # Descendant subgroups are not permitted to retain markerless helpers.
    pending=[leaf]
    count=0
    while pending:
        path=pending.pop()
        for member in path.iterdir():
            metadata=member.lstat()
            require(not stat.S_ISLNK(metadata.st_mode),"unsafe application descendant scope")
            if stat.S_ISDIR(metadata.st_mode):
                count+=1
                require(count<=128 and member.resolve()==member,
                        "invalid or excessive application descendant scopes")
                require(dict(line.split() for line in (member/"cgroup.events").read_text().splitlines()).get("populated")=="0",
                        "whole dual descendant scope still populated")
                pending.append(member)
    require(observe_scope(row)["scope"]==observation["scope"],
            "whole dual scope custody changed")
    require(set((leaf/"cgroup.procs").read_text().split())=={str(row["owner"][1])},
            "whole dual scope process inventory changed")
    return True


def parent_limits(scope):
    leaf=scope_path(scope["relative"])
    memory=[]; cpu=[]
    for parent in leaf.parents:
        if parent==CGROUP:
            break
        require(CGROUP in parent.parents,"dual ancestor escaped canonical cgroup")
        for key in ("memory.max","memory.high"):
            value=(parent/key).read_text().strip()
            if value!="max":memory.append(int(value)-int((parent/"memory.current").read_text()))
        quota,period=(parent/"cpu.max").read_text().split()
        if quota!="max":cpu.append(int(quota)*1000//int(period))
    return (min(memory) if memory else None,min(cpu) if cpu else None)


def paging_bracket(frame):
    """Actual bounded raw host endpoints; bytes use the kernel's page size."""
    require(isinstance(frame,dict),"missing dual paging bracket")
    before,after=frame.get("swap_before"),frame.get("swap_out")
    start,before_end,after_start,end=(frame.get(k) for k in
        ("paging_before_at","paging_before_end_at","paging_after_at","observed_at"))
    available,pressure=frame.get("available"),frame.get("paging_pressure")
    size=os.sysconf("SC_PAGE_SIZE")
    require(type(size) is int and size>0
            and type(before) is int and type(after) is int and 0<=before<=after
            and before%size==after%size==0
            and type(available) is int and available>=0
            and all(type(value) in (int,float) for value in (start,before_end,after_start,end))
            and 0<=start<=before_end<=after_start<=end<float("inf")
            and end-start<=DUAL_PAGING_INTERVAL_MAX
            and isinstance(pressure,list) and len(pressure)==2
            and all(isinstance(pair,list) and len(pair)==2
                    and all(type(value) in (int,float) and 0<=value<float("inf") for value in pair)
                    for pair in pressure),"invalid dual paging bracket")
    high=available>=DUAL_PAGING_HIGH and all(mem<=1 and io<=5 for mem,io in pressure)
    return before,after,start,before_end,after_start,end,available,high


def same_consumer_witness(left,right):
    """Compare the exact frozen, typed consumer-origin witness, not aliases."""
    validate_dual_paging(left,aligned=True)
    validate_dual_paging(right,aligned=True)
    require_dual_prelaunch_budget(left)
    require_dual_prelaunch_budget(right)
    return all(type(left[k]) is type(right[k]) and left[k]==right[k] for k in left)


def worker_paging_bracket(witness,frame):
    """The actual engine owns continuity after its recorded launch.

    Check this measured bracket and the same original hard budget, not an
    inferred interval starting at the frozen pre-engine witness. The adapter
    cannot advance or reset the live owner record.
    """
    validate_dual_paging(witness,aligned=True)
    require_dual_prelaunch_budget(witness)
    before,after,start,_,_,_,_,high=paging_bracket(frame)
    require(start>=witness["last_at_end"] and before>=witness["last"]
            and 0<=after-witness["origin"]<DUAL_PAGING_HARD_MAX,
            "dual worker paging counter, clock or original budget differs")
    require(after==before or high,"dual worker paging outside healthy high headroom")


def validate_dual_paging(witness, *, aligned=False):
    keys={"schema","origin","last","last_at","last_at_end","interval_at","interval_at_end",
          "interval_swap","streak","minimum_available","all_high","last_high","page_size_bytes"}
    require(isinstance(witness,dict) and set(witness)==keys and type(witness["schema"]) is int
            and witness["schema"]==1
            and all(type(witness[k]) is int for k in ("origin","last","interval_swap","streak","minimum_available","page_size_bytes"))
            and 0 <= witness["origin"] <= witness["interval_swap"] <= witness["last"]
            and witness["last"]-witness["origin"] < DUAL_PAGING_HARD_MAX
            and 0 <= witness["streak"] < 3 and witness["minimum_available"] >= 0
            and witness["page_size_bytes"]==os.sysconf("SC_PAGE_SIZE") and witness["page_size_bytes"]>0
            and type(witness["all_high"]) is bool and type(witness["last_high"]) is bool
            and (not witness["all_high"] or witness["last_high"]
                 and witness["minimum_available"]>=DUAL_PAGING_HIGH)
            and (witness["streak"]==0 or witness["interval_swap"]>witness["origin"])
            and all(type(witness[k]) in (int,float) for k in ("last_at","last_at_end","interval_at","interval_at_end"))
            and 0 <= witness["interval_at"] <= witness["interval_at_end"] <= witness["last_at_end"] < float("inf")
            and witness["interval_at"] <= witness["last_at"] <= witness["last_at_end"]
            and (witness["interval_at_end"]<=witness["last_at"]
                 or (witness["interval_at"]==witness["last_at"]
                     and witness["interval_at_end"]==witness["last_at_end"]
                     and witness["interval_swap"]==witness["last"]))
            and witness["last_at"]-witness["interval_at_end"] < DUAL_PAGING_INTERVAL_MIN,
            "invalid bound dual paging witness")
    if aligned:
        require(all(witness[k]%witness["page_size_bytes"]==0 for k in ("origin","last","interval_swap")),
                "dual consumer paging counter is not an actual page byte multiple")
    return witness


def require_dual_prelaunch_budget(witness):
    cumulative = witness["last"]-witness["origin"]
    if cumulative:
        budget = min(DUAL_PAGING_PRELAUNCH_MAX,witness["minimum_available"]//DUAL_PAGING_DIVISOR)
        require(witness["all_high"] and witness["minimum_available"]>=DUAL_PAGING_HIGH,
                "dual admission paging outside healthy high headroom")
        require(cumulative <= budget, "dual admission relative cumulative swap-out limit exceeded")


def dual_paging_step(prior, frame, *, prelaunch):
    """Bound dual-only paging using observed monotonic brackets, not a guessed cause.

    Prelaunch retains one minimum uncredited effective headroom, one relative
    budget and one counter origin. Controlled setup may spend only the existing
    runtime hard budget; a later quiet low-headroom frame cannot invalidate a
    previously qualified burst, but cannot authorize additional paging.
    """
    before,after,start,before_end,after_start,end,available,high=paging_bracket(frame)
    initial = prior is None
    if initial:
        require(prelaunch, "dual paging requires original preflight origin")
        prior = {"schema": 1, "origin": before, "last": before, "last_at": start, "last_at_end": start,
                 "interval_at": start, "interval_at_end": start, "interval_swap": before, "streak": 0,
                 "minimum_available": available, "all_high": high, "last_high": high,
                 "page_size_bytes": os.sysconf("SC_PAGE_SIZE")}
    validate_dual_paging(prior,aligned=True)
    witness = dict(prior)
    witness["minimum_available"] = min(prior["minimum_available"], available)
    witness["all_high"] = prior["all_high"] and high
    previous_high = prior["last_high"]
    for index,(lo,hi,counter) in enumerate(((start,before_end,before),(after_start,end,after))):
        require(lo >= witness["last_at_end"] and counter >= witness["last"],
                "dual paging counter or clock moved backwards")
        if counter > witness["last"]:
            # The actual read can lie anywhere inside its measured bounds.
            # Use the earliest prior and latest current time, never a shorter
            # whole-frame gap that hides a delayed read.
            require(hi-witness["last_at"] <= DUAL_PAGING_INTERVAL_MAX,
                    "dual paging increased across unknown observation gap")
            if not prelaunch:
                require(previous_high and high, "dual setup paging outside healthy high headroom")
        elapsed_min = lo-witness["interval_at_end"]
        elapsed_max = hi-witness["interval_at"]
        positive = counter>witness["interval_swap"]
        if initial and index==0:
            witness["interval_at_end"] = hi
        elif elapsed_min >= DUAL_PAGING_INTERVAL_MIN:
            require(not positive or elapsed_max <= DUAL_PAGING_INTERVAL_MAX,
                    "dual paging interval was not completely observed")
            witness["streak"] = witness["streak"]+1 if positive else 0
            require(witness["streak"]<3, "dual admission observed sustained host paging")
            witness["interval_at"],witness["interval_at_end"],witness["interval_swap"] = lo,hi,counter
        else:
            require(not positive or witness["streak"]<2, "dual admission observed sustained host paging")
        witness["last"],witness["last_at"],witness["last_at_end"] = counter,lo,hi
        previous_high = high
    witness["last_high"] = high
    cumulative = after-witness["origin"]
    require(0 <= cumulative < DUAL_PAGING_HARD_MAX, "dual whole-operation cumulative swap-out limit exceeded")
    if prelaunch:
        require_dual_prelaunch_budget(witness)
    return validate_dual_paging(witness,aligned=True)



def dual_preflight_first_sample(prior, frame):
    """Replay the engine's first observed quiet preflight bracket only.

    Keep the whole-operation origin, minimum, high-headroom history and
    pending/streak evidence. Re-anchor only a wholly quiet bracket that did
    not already close a complete interval through the normal paging step.
    """
    validate_dual_paging(prior, aligned=True)
    witness = dual_paging_step(prior, frame, prelaunch=True)
    if (frame["swap_before"] == frame["swap_out"] == prior["last"] == prior["interval_swap"]
            and witness["interval_at"] == prior["interval_at"]
            and witness["interval_at_end"] == prior["interval_at_end"]
            and witness["streak"] == prior["streak"]):
        witness["interval_at"], witness["interval_at_end"] = witness["last_at"], witness["last_at_end"]
    return validate_dual_paging(witness, aligned=True)


def host_frame(root,row,peers):
    rows=[row,*peers]
    first=[observe_scope(item) for item in rows]
    affinity=[sorted(os.sched_getaffinity(item["owner"][1])) for item in rows]
    dirs=[Path(item["scope"]["relative"]) for item in first]
    require(len(set(dirs))==len(dirs) and len({p.parent for p in dirs})==1
            and all(value==affinity[0] for value in affinity), "dual scopes or effective affinity overlap/differ")
    def host():
        mem=re.search(r"(?m)^MemAvailable:\s+(\d+) kB$",Path("/proc/meminfo").read_text())
        swap_lo=time.monotonic()
        swap_raw=Path("/proc/vmstat").read_text()
        swap_hi=time.monotonic()
        swap=re.search(r"(?m)^pswpout (\d+)$",swap_raw)
        require(mem is not None and swap is not None,"host capacity unavailable")
        pressure={}
        for name in ("memory","io"):
            line=re.search(r"(?m)^full avg10=([0-9.]+) ",Path(f"/proc/pressure/{name}").read_text())
            require(line is not None,"host pressure unavailable")
            pressure[name]=float(line[1])
        size=os.sysconf("SC_PAGE_SIZE")
        require(type(size) is int and size>0,"actual host page size unavailable")
        return int(mem[1])*1024,int(swap[1])*size,pressure,swap_lo,swap_hi
    before=host(); parent1=parent_limits(first[0]["scope"])
    after=host(); parent2=parent_limits(first[0]["scope"])
    second=[observe_scope(item) for item in rows]
    require(all(x["scope"]==y["scope"] for x,y in zip(first,second))
            and affinity==[sorted(os.sched_getaffinity(item["owner"][1])) for item in rows]
            and parent1[1]==parent2[1],"dual capacity changed during reservation observation")
    available=min(before[0],after[0],*[v for v in (parent1[0],parent2[0]) if v is not None])
    cpus=min([1000*len(affinity[0]),*[v for v in (parent1[1],parent2[1]) if v is not None]])
    return dict(available=available,cpu_milli=cpus,anon_credit=sum(min(a["anon"],b["anon"]) for a,b in zip(first,second)),
                disk=shutil.disk_usage(root).free,
                pressure={name:max(before[2][name],after[2][name]) for name in before[2]},
                paging_before_at=before[3],paging_before_end_at=before[4],
                paging_after_at=after[3],observed_at=after[4],
                swap_before=before[1],swap_out=after[1],
                paging_pressure=[[value[2]["memory"],value[2]["io"]] for value in (before,after)])


def required_capacity(rows):
    return (HOST_MEMORY+sum(APP_MEMORY[row["requested"]]+PG_MEMORY*row["requested"] for row in rows),
            HOST_CPU+sum(APP_CPU[row["requested"]]+PG_CPU*row["requested"] for row in rows))


def _capacity_refusal_diagnostic(frame,need_memory,need_cpu):
    """Closed aggregate scalars from the same refused capacity frame.

    No new observation, peer identity, filesystem path or application data.
    The caller uses this only after the original predicate already refused.
    """
    maximum=(1<<63)-1
    available,credit,cpu,disk=(frame[k] for k in ("available","anon_credit","cpu_milli","disk"))
    require(type(available) is int and -maximum<=available<=maximum
            and all(type(v) is int and 0<=v<=maximum for v in (credit,cpu,disk,need_memory,need_cpu))
            and -maximum<=available+credit<=maximum,"unreportable dual capacity byte/cpu values")
    memory,io=(frame["pressure"][k] for k in ("memory","io"))
    require(all(type(v) in (int,float) and 0<=v<=100 for v in (memory,io)),
            "unreportable dual capacity pressure")
    bounds=[frame[k] for k in ("paging_before_at","paging_before_end_at","paging_after_at","observed_at")]
    require(all(type(v) in (int,float) and 0<=v<=10**12 for v in bounds)
            and bounds==sorted(bounds),"unreportable dual capacity counter bounds")
    checks=[]
    for name,actual,limit,comparison in (
            ("host_memory_reserve_bytes",available,HOST_MEMORY,">="),
            ("aggregate_memory_bytes",available+credit,need_memory,">="),
            ("effective_cpu_milli",cpu,need_cpu,">="),
            ("disk_free_bytes",disk,DISK_FLOOR,">="),
            ("memory_full_avg10_pct",memory,1,"<="),
            ("io_full_avg10_pct",io,5,"<=")):
        checks.append(dict(predicate=name,actual=actual,limit=limit,comparison=comparison,
                           passed=actual>=limit if comparison==">=" else actual<=limit))
    failures=[check["predicate"] for check in checks if not check["passed"]]
    require(failures,"dual capacity diagnostic does not describe a refusal")
    return dict(schema="newyou-dual-capacity-refusal/v1",first_failed=failures[0],
                failed=failures,checks=checks,aggregate_anon_credit_bytes=credit,
                paging_counter_read_bounds_monotonic_seconds=bounds)


def capacity(root,row,peers):
    need_memory,need_cpu=required_capacity([row,*peers])
    frame=host_frame(root,row,peers)
    if not (frame["available"]>=HOST_MEMORY and frame["available"]+frame["anon_credit"]>=need_memory
            and frame["cpu_milli"]>=need_cpu and frame["disk"]>=DISK_FLOOR
            and frame["pressure"]["memory"]<=1 and frame["pressure"]["io"]<=5):
        message="dual whole-operation capacity deferred before preparation"
        try:
            diagnostic=_capacity_refusal_diagnostic(frame,need_memory,need_cpu)
            # One complete typed suffix in the existing exception captured
            # by the private failure log. Diagnostic failure cannot replace
            # the original refusal, nor create any new admission authority.
            message+="; capacity_refusal="+json.dumps(diagnostic,sort_keys=True,separators=(",",":"),allow_nan=False)
        except Exception:
            pass
        require(False,message)
    return frame


def peers_for(root,mode,lane, *, own=None):
    peers=[]
    for other in LANES:
        row=read_row(root,mode,other)
        if row is None:
            require(own is None or other!=lane,"own dual reservation disappeared")
            continue
        if own is not None and other==lane:
            require(row==own and row["status"]=="active" and legacy.identity(row["owner"][1])==row["owner"],
                    "own current dual reservation changed")
            continue
        if row["status"]=="clean" and legacy.identity(row["owner"][1])!=row["owner"]:
            scope_absent(row)
            continue
        require(other!=lane and row["status"]=="active" and legacy.identity(row["owner"][1])==row["owner"],
                "dual lane or prior unresolved operation remains charged")
        held_descriptor(root/COMMON,row["owner"][1],row["fds"][0],shared=True)
        held_descriptor(root/SUBDIR/(other+".lock"),row["owner"][1],row["fds"][1],shared=False)
        peers.append(row)
    return peers


def recheck_capacity(root,mode,row, *, owner_update=False, engine_witness=None):
    """Atomic whole-operation accounting at every heavy transition.
    Both complete consumer reservations are charged, even a peer which has
    not launched its engine or allocated any PostgreSQL containers yet.
    """
    with file_lock(root/SUBDIR/"admission.lock",wait=1):
        require(mode_record(root)==mode,"dual migration changed before heavy work")
        held_descriptor(root/COMMON,row["owner"][1],row["fds"][0],shared=True)
        held_descriptor(root/SUBDIR/(row["lane"]+".lock"),row["owner"][1],row["fds"][1],shared=False)
        peers=peers_for(root,mode,row["lane"],own=row)
        require(all(peer["checkout"]!=row["checkout"] and peer["lease"]!=row["lease"] for peer in peers),
                "dual concurrent reservation overlaps")
        require(type(owner_update) is bool,"invalid dual paging custody route")
        op=row["operation"]
        if owner_update:
            require(engine_witness is None and row["owner"]==legacy.identity(os.getpid())
                    and op is not None and op["phase"]=="intent" and op["launch"] is None,
                    "only the actual lane owner may advance pre-engine paging witness")
        else:
            require(op is not None and op["kind"]=="engine" and op["phase"]=="launched"
                    and legacy.ancestor(row["owner"],os.getpid()) and legacy.ancestor(op["launch"],os.getpid())
                    and same_consumer_witness(engine_witness,row["swap_witness"]),
                    "worker paging witness is not the actual launched engine authority")
        frame=capacity(root,row,peers)
        if owner_update:
            updated=dict(row,swap_witness=dual_paging_step(row["swap_witness"],frame,prelaunch=True))
            write_row(root,mode,updated)
        else:
            worker_paging_bracket(row["swap_witness"],frame)
        return frame


def child_environment(source,operation):
    """Only the reviewed local toolchain/locale envelope crosses the exec.
    Full supervisor's GitHub read custody is not transferred to tests.
    """
    require(legacy.identifier(operation),"invalid dual operation environment")
    home=account_home()
    allowed=("USER","LOGNAME","PATH","LANG","LC_ALL","TERM","MISE_DATA_DIR","MISE_CONFIG_DIR",
             "MISE_CACHE_DIR","XDG_CACHE_HOME","XDG_CONFIG_HOME","XDG_DATA_HOME")
    env={key:source[key] for key in allowed if key in source}
    env.update(HOME=str(home),PYTHONDONTWRITEBYTECODE="1",GIT_OPTIONAL_LOCKS="0")
    env[legacy.TAG]=operation
    return env


@dataclass
class Lease:
    root:Path
    mode:dict
    row:dict
    fds:tuple
    success_expected:bool=False

    def load(self):
        value=read_row(self.root,self.mode,self.row["lane"])
        require(value is not None and value["lease"]==self.row["lease"] and value["owner"]==self.row["owner"],
                "dual journal candidate changed")
        self.row=value
        return value

    def begin(self,kind):
        row=self.load()
        require(row["status"]=="active" and kind in ("focused","engine")
                and (row["operation"] is None or row["operation"]["phase"]=="clean"),
                "prior dual operation is unresolved")
        row["operation"]=dict(id=uuid4().hex,kind=kind,phase="intent",launch=None,generation=None)
        write_row(self.root,self.mode,row)

    def record_launch(self,pid):
        row=self.load();op=row["operation"]
        require(op is not None and op["phase"]=="intent","invalid dual launch transition")
        actual=legacy.identity(pid)
        require(legacy.valid_identity(actual) and actual[0]==row["owner"][0]
                and legacy.ancestor(row["owner"],pid),"exact dual launch identity not observed")
        op.update(phase="launched",launch=actual)
        write_row(self.root,self.mode,row)

    def launch(self,argv, *, cwd,stdout,env=None):
        row=self.load()
        op=row["operation"]
        require(op is not None and op["phase"]=="intent","missing durable dual launch intent")
        # Only the still-live owning supervisor may record a proven
        # non-submission. All of these operations precede Popen; after a
        # Popen attempt any exception instead leaves durable uncertainty.
        try:
            require(isinstance(argv,list) and argv and all(isinstance(arg,str) for arg in argv),"invalid scoped command")
            recheck_capacity(self.root,self.mode,row,owner_update=True)
            env=child_environment(os.environ if env is None else env,op["id"])
            read_fd,write_fd=os.pipe()
        except Exception:
            current=self.load()
            require(current["status"]=="active" and current["owner"]==legacy.identity(os.getpid())
                    and current["operation"]==op and op["launch"] is None and op["generation"] is None,
                    "dual non-submission authority changed")
            held_descriptor(self.root/COMMON,current["owner"][1],current["fds"][0],shared=True)
            held_descriptor(self.root/SUBDIR/(current["lane"]+".lock"),current["owner"][1],current["fds"][1],shared=False)
            current["operation"]["phase"]="not-submitted"
            write_row(self.root,self.mode,current)
            raise
        child=None
        try:
            # Tiny tracked child blocks before exec; supervisor records its
            # exact PID/birth before any operation can enter the engine.
            child=subprocess.Popen([sys.executable,"-m","tools.dual_verification_lease",
                                     "_exec",str(read_fd),"--",*argv],cwd=cwd,stdout=stdout,
                                    stderr=subprocess.STDOUT,env=env,pass_fds=(*self.fds,read_fd))
            os.close(read_fd);read_fd=None
            self.record_launch(child.pid)
            require(os.write(write_fd,b"1")==1,"could not release exact dual launch gate")
            os.close(write_fd);write_fd=None
            # Preserve protected #556's managed-wait behavior: reap exited
            # adopted descendants during long-running direct child work,
            # never use an unreaped zombie as false active process custody.
            legacy.wait_managed(child)
            return child.wait()
        finally:
            if read_fd is not None:os.close(read_fd)
            if write_fd is not None:os.close(write_fd)
            # If the parent is interrupted after launch, inherited common
            # and lane locks plus durable quarantine survive. Never signal
            # or reap an unrelated PID to force progress.

    def expect_success(self):
        self.success_expected=True

    def complete(self,exit_code, *, engine_proof=None):
        row=self.load();op=row["operation"]
        require(type(exit_code) is int and exit_code==0 and op is not None and op["phase"]=="launched"
                and legacy.identity(op["launch"][1])!=op["launch"] and not legacy.surviving_children(),
                "dual command failed or descendants remain")
        if op["kind"]=="engine":
            require(isinstance(engine_proof,Path),"exact canonical engine receipt location required")
            generation=prove_engine_clean(row,engine_proof)
            require(legacy.identifier(generation) and op["generation"] in (None,generation),
                    "exact dual engine generation differs")
            op["generation"]=generation
        else:
            require(engine_proof is None,"focused command cannot claim canonical engine evidence")
        op["phase"]="clean"
        write_row(self.root,self.mode,row)

    def finish(self):
        row=self.load();op=row["operation"]
        try:
            drained=(not legacy.surviving_children()
                     and (op is None or op["phase"]=="not-submitted"
                          or (op["launch"] is not None and legacy.identity(op["launch"][1])!=op["launch"]))
                     and scope_only_supervisor(row))
        except (OSError,ValueError,KeyError,TypeError):
            drained=False
        row["drained"]=drained
        row["status"]="clean" if drained and (op is None or op["phase"] in ("clean","not-submitted")) else "quarantined"
        write_row(self.root,self.mode,row)
        return row["status"]=="clean"


@contextmanager
def acquire(lane,lease,requested,binding,checkout,seed,deep,focus):
    """Enter inside the exact bounded scope before any worktree writes or work."""
    require(lane in LANES and legacy.identifier(lease) and type(requested) is int and requested in (2,4),
            "invalid dual lane selection")
    require(admission.is_kubuntu_host(),"dual lane supported only on Kubuntu")
    root=directory(state_root())
    # Compiled approved release is checked before opening any file for write.
    mode_record(root)
    with ExitStack() as stack:
        common=stack.enter_context(file_lock(root/COMMON,shared=True))
        mode=mode_record(root)
        directory(root/SUBDIR)
        own=stack.enter_context(file_lock(root/SUBDIR/(lane+".lock")))
        install_fd=stack.enter_context(engine_operation_lock(shared=True))
        executable(mode["pin"])
        stack.enter_context(legacy.supervise_children())
        owner=legacy.identity(os.getpid())
        require(legacy.valid_identity(owner),"dual supervisor identity unavailable")
        row=dict(schema=LANE_SCHEMA,mode=mode["mode"],lane=lane,lease=lease,owner=owner,
                 checkout=str(Path(checkout).resolve()),binding=binding,requested=requested,scope=None,
                 seed=seed,deep=deep,focus=focus,operation=None,status="active",drained=False,fds=[common,own])
        row["scope"]=observe_scope(row)["scope"]
        held_descriptor(root/COMMON,os.getpid(),common,shared=True)
        held_descriptor(root/SUBDIR/(lane+".lock"),os.getpid(),own,shared=False)
        with file_lock(root/SUBDIR/"admission.lock",wait=1):
            require(mode_record(root)==mode,"dual migration changed")
            peers=peers_for(root,mode,lane)
            require(all(peer["checkout"]!=row["checkout"] and peer["lease"]!=lease for peer in peers),
                    "dual lane worktree or lease overlaps")
            frame=capacity(root,row,peers)
            row["swap_witness"]=dual_paging_step(None,frame,prelaunch=True)
            validate_row(row,mode,lane)
            # Atomic reservation before candidate preparation; the whole
            # requested cap remains charged until authoritative terminal drain.
            write_row(root,mode,row)
        value=Lease(root,mode,row,(common,own,install_fd))
        try:
            yield value
        finally:
            clean=value.finish()
            require(not value.success_expected or clean,"dual lane cleanup remains quarantined; no receipt")


def engine_registry_root():
    return state_root().parent/"devcore-verification-v1"


def engine_operation_lock_path():
    home=account_home()
    path=home/".local/bin"
    info=path.lstat()
    require(stat.S_ISDIR(info.st_mode) and path.resolve()==path and info.st_uid==os.getuid()
            and info.st_mode&0o022==0,"unsafe DevCore installation directory")
    return path/".devcore-project-operation.lock"


@contextmanager
def engine_operation_lock(*,shared):
    """Same install inode, held throughout outer preparation and cleanup."""
    target=engine_operation_lock_path()
    fd=os.open(target,os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW|os.O_NONBLOCK,0o600)
    try:
        lock_info=os.fstat(fd)
        require(legacy.private_file(lock_info) and os.path.samestat(lock_info,target.lstat()),
                "unsafe DevCore install lock")
        try:
            fcntl.flock(fd,(fcntl.LOCK_SH if shared else fcntl.LOCK_EX)|fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise admission.AdmissionError("DevCore installer or extended verification active") from error
        require(os.path.samestat(lock_info,target.lstat()),"DevCore operation lock rebound")
        yield fd
    finally:
        os.close(fd)


@contextmanager
def engine_quiescence_lock():
    """Same canonical installer and allocator inodes, never a second engine lock."""
    with engine_operation_lock(shared=False):
        registry=directory(engine_registry_root())
        with file_lock(registry/"admission.lock"):
            yield registry


def require_quiescent_legacy_registry(registry):
    """Require full old-safe shape, actual no owned verification containers.

    All extended profiles must have been archived under their own reviewed
    exact cleanup workflow before this migration/rollback. Do not modify or
    trigger old recovery, stop other jobs, or treat an empty row as success.
    """
    require(legacy.strict_stat(registry/"exact-profile-reservations.json") is None,
            "extended engine records require reviewed archival")
    paths=sorted(p for p in registry.iterdir() if p.name.startswith("run-"))
    for path in paths:
        legacy.canonical_run_record(path)
    require(legacy.docker_absent("label=io.devcore.verify.generation"),
            "canonical engine still owns verification containers")
    # Recheck ownership rows and inventory under actual canonical mutex.
    require(paths==sorted(p for p in registry.iterdir() if p.name.startswith("run-")),
            "canonical engine registry changed during migration")
    for path in paths:
        legacy.canonical_run_record(path)


def _mode_archive(root,mode_id):
    require(legacy.identifier(mode_id),"invalid dual migration identity")
    return root/SUBDIR/"history"/mode_id


def activate():
    """Explicit coordinated mode upgrade, requiring an approved released pin.

    Never install an executable or migrate a running legacy owner here.
    The old journal's original bytes are retained before the unsupported new
    schema becomes visible; after it becomes visible any interruption fails
    old and new workflows closed until reviewed rollback/recovery.
    """
    pin=approved_pin()
    require(admission.is_kubuntu_host(),"dual mode only supported on Kubuntu")
    root=directory(state_root())
    with file_lock(root/COMMON) as fd,engine_quiescence_lock() as registry:
        executable(pin)
        require_quiescent_legacy_registry(registry)
        original=read_bytes(root/JOURNAL,missing=True)
        prior=legacy.read(root)
        require(prior is None or (prior["status"]=="clean" and legacy.identity(prior["owner"][1])!=prior["owner"]
                and (prior["operation"] is None or (prior["operation"]["phase"]=="clean"
                     and prior["operation"].get("processes_drained") is True))),"legacy full lease must be terminal dead and drained")
        if prior is not None and prior["operation"] is not None:
            op=prior["operation"]
            if op["kind"]=="disposable":
                legacy.prove_absent(op)
            elif op["kind"]=="parallel":
                legacy.canonical_registry_clean(prior)
        sub=directory(root/SUBDIR,create=True)
        require(all(legacy.strict_stat(row_path(root,lane)) is None for lane in LANES),
                "prior dual lane evidence must be explicitly archived")
        history=directory(sub/"history",create=True)
        mode_id=uuid4().hex
        archive=directory(history/mode_id,create=True)
        if original is not None:
            atomic_write(archive/"legacy.json",original)
        legacy_sha=None if original is None else hashlib.sha256(original).hexdigest()
        info=os.fstat(fd)
        mode=dict(schema=MODE_SCHEMA,kind=MODE_KIND,mode=mode_id,phase="activating",
                  pin=pin,legacy_sha256=legacy_sha,common_identity=[info.st_dev,info.st_ino])
        # Unsupported schema is written onto the original journal under
        # its original EX lock inode before any supported new shared owner.
        write_json(root/JOURNAL,mode)
        fsync_directory(sub)
        require(mode_record(root,phases=("activating",))==mode,"dual migration identity changed")
        mode["phase"]="active"
        write_json(root/JOURNAL,mode)
        require(mode_record(root)==mode,"dual activation readback differs")
        return mode


def rollback():
    """Restore old journal only after genuine quiescence and stock pin readback.

    No installer, cleanup, process signal, or unverified recovery is performed.
    The separately governed upstream archival/rollback must have already
    restored the exact old supported executable and cleaned extended rows.
    """
    approved_pin()
    root=directory(state_root())
    with file_lock(root/COMMON),engine_quiescence_lock() as registry:
        mode=mode_record(root,phases=("active","activating","rolling-back"))
        # Verify old pin, never report rollback against a candidate binary.
        from tools import local_verification
        local_verification.executable()
        require_quiescent_legacy_registry(registry)
        archive=directory(_mode_archive(root,mode["mode"]))
        prior=read_bytes(archive/"legacy.json",missing=True)
        require((None if prior is None else hashlib.sha256(prior).hexdigest())==mode["legacy_sha256"],
                "original legacy lease archive differs")
        if prior is not None:
            require(legacy.validate(json.loads(prior,object_pairs_hook=legacy.unique))["status"]=="clean",
                    "original legacy archive was not terminal clean")
        # Mark rollback intent before preserving exact lane rows. This
        # marker intentionally blocks both legacy and dual acquisition.
        mode["phase"]="rolling-back"
        write_json(root/JOURNAL,mode)
        for lane in LANES:
            path=row_path(root,lane); previous=read_bytes(path,missing=True)
            destination=archive/(lane+".json")
            archived=read_bytes(destination,missing=True)
            if previous is None and archived is None:
                continue
            payload=previous if previous is not None else archived
            row=validate_row(json.loads(payload,object_pairs_hook=legacy.unique),mode,lane)
            require(row["status"]=="clean" and legacy.identity(row["owner"][1])!=row["owner"],
                    "dual lane remains active or quarantined")
            scope_absent(row)
            if archived is None:
                atomic_write(destination,payload)
            else:
                require(archived==payload,"dual rollback archive bytes differ")
            if previous is not None:
                path.unlink()
                fsync_directory(path.parent)
        write_json(archive/"mode-final.json",mode)
        # Engine locks and original common EX are still held. No mode
        # journal is dropped until both original byte and lane proof pass.
        require(mode_record(root,phases=("rolling-back",))==mode,"rollback marker changed")
        require_quiescent_legacy_registry(registry)
        if prior is None:
            (root/JOURNAL).unlink()
            fsync_directory(root)
        else:
            atomic_write(root/JOURNAL,prior)
        require(read_bytes(root/JOURNAL,missing=True)==prior,"restored legacy journal differs")


def engine_profile(row,workers):
    return dict(name="dual-four-"+row["lane"],lane=row["lane"],workers=workers,
                requested_workers=row["requested"],schedulers=2,ports=list(pool(row["lane"],workers)),
                lane_lease=row["lease"])


def valid_registry_allocations(state,profile, *, terminal=False, release_only=False):
    allocations=state.get("allocations")
    require(isinstance(allocations,list) and len(allocations)==profile["workers"]
            and [a.get("port") for a in allocations]==profile["ports"],"invalid dual canonical allocation order")
    ids=set(); labels=set()
    for allocation in allocations:
        port,aid,cid=(allocation.get(key) for key in ("port","identity","id"))
        require(type(port) is int and legacy.identifier(aid) and aid not in labels
                and allocation.get("name")==f"dc-verify-{state['generation']}-{port}"
                and "id" in allocation and (cid is None or (isinstance(cid,str) and HASH.fullmatch(cid) and cid not in ids))
                and (not terminal or (cid is not None and allocation.get("creation")=="absent")
                     or (release_only and allocation.get("creation") in ("absent","not-submitted")
                         and (allocation.get("creation")!="not-submitted" or cid is None))),
                "invalid dual canonical allocation identity or cleanup")
        labels.add(aid)
        if cid is not None:ids.add(cid)
    return allocations


FOCUS_PREFIX=["mise","exec","--","devcore-project","run","test","--","mix","test"]


def expected_focus_indices(row):
    return [index for index,argv in enumerate(row["focus"]) if argv[:len(FOCUS_PREFIX)]==FOCUS_PREFIX]


def registered_allocations(state):
    return [*state.get("focus_allocations",[]),*state["allocations"]]


def validate_focus_allocations(state,row, *, terminal=False,release_only=False):
    expected=expected_focus_indices(row)
    require(state.get("requested_focus_indices")==expected and
            all(type(index) is int for index in state["requested_focus_indices"]),"canonical focus inventory not bound to consumer")
    indices=state.get("focus_indices")
    focused=state.get("focus_allocations")
    if indices is None:
        require(focused is None and (not terminal or release_only),"canonical focused inventory is absent")
        return
    require(indices==expected and all(type(index) is int for index in indices) and isinstance(focused,list)
            and [item.get("focus_index") for item in focused]==expected,
            "canonical focused inventory differs")
    all_rows=registered_allocations(state)
    require(len({a["identity"] for a in all_rows})==len(all_rows)
            and len({a["id"] for a in all_rows if a["id"] is not None})==sum(a["id"] is not None for a in all_rows),
            "focused and canonical allocation identity overlaps")
    prior_clean=True
    for index,item in zip(expected,focused):
        require(type(item["focus_index"]) is int and state["allocations"]
                and type(item["port"]) is int and item["port"]==state["allocations"][0]["port"]
                and item["name"]==f"dc-verify-{state['generation']}-focus-{index}-{item['port']}"
                and legacy.identifier(item["identity"]) and "id" in item
                and (item["id"] is None or (isinstance(item["id"],str) and HASH.fullmatch(item["id"])))
                and item.get("creation") in ("not-submitted","uncertain","verified","absent")
                and type(item.get("focus_clean")) is bool
                and (item.get("focus_receipt_sha256") is None or (isinstance(item["focus_receipt_sha256"],str)
                     and HASH.fullmatch(item["focus_receipt_sha256"])))
                and (not item["focus_clean"] or (item["creation"]=="absent" and item["id"] is not None
                     and isinstance(item.get("pg_scope"),dict) and item["focus_receipt_sha256"] is not None))
                and (prior_clean or (item["creation"]=="not-submitted" and item["id"] is None)),
                "invalid exact separate focus allocation")
        prior_clean=item["focus_clean"]
    require(prior_clean or all(a["creation"]=="not-submitted" and a["id"] is None for a in state["allocations"]),
            "canonical allocations created before focus cleanup")
    if terminal and not release_only:
        require(all(a["focus_clean"] for a in focused),"missing successful focus cleanup")
    if terminal and release_only:
        require(all(a["creation"] in ("absent","not-submitted") for a in focused),"unreconciled focus allocation")


def validate_engine_record(state,row, *, generation=None, terminal=False, release_only=False):
    require(isinstance(state,dict) and legacy.identifier(state.get("generation"))
            and (generation is None or state["generation"]==generation)
            and state.get("owner")==row["operation"]["launch"]
            and state.get("checkout")==row["checkout"]
            and state.get("source")=={k:row["binding"][k] for k in ("head","tree")}
            and state.get("profile")=="dual-four-"+row["lane"] and state.get("lane")==row["lane"]
            and state.get("consumer_mode")==row["mode"] and state.get("engine_pin")==approved_pin()
            and same_consumer_witness(state.get("consumer_swap_witness"),row["swap_witness"])
            and state.get("lane_lease")==row["lease"] and state.get("scope")==row["scope"]
            and type(state.get("requested_workers")) is int and state["requested_workers"]==row["requested"]
            and type(state.get("schedulers")) is int and state["schedulers"]==2
            and type(state.get("seed")) is int and state["seed"]==row["seed"]
            and type(state.get("deep")) is bool and state["deep"]==row["deep"],
            "canonical engine evidence does not belong to this exact dual lease")
    count=len(state.get("allocations",[]))
    require((count in (2,4) or (release_only and terminal and count==0)) and count<=row["requested"],
            "unapproved dual worker count")
    if count:
        profile=engine_profile(row,count)
        valid_registry_allocations(state,profile,terminal=terminal,release_only=release_only)
    else:
        require(state.get("allocations")==[] and state.get("state")!="completed","invalid empty release-only record")
        profile={"ports":[]}
    validate_focus_allocations(state,row,terminal=terminal,release_only=release_only)
    if terminal:
        require((state.get("state")=="completed" or (release_only and state.get("state") in TERMINAL))
                and state.get("cleanup")=="clean" and legacy.identity(state["owner"][1])!=state["owner"],
                "dual canonical execution/cleanup incomplete")
    else:
        require(state.get("state") in ("preparing","running","verifying")
                and state.get("cleanup")=="pending" and legacy.identity(state["owner"][1])==state["owner"],
                "dual canonical engine is not the live expected owner")
    return profile


def adapter_authority(request,phase, *, effective_work=None):
    """Bind live adapter phase to actual common SH + lane EX, canonical row,
    recorded supervisor/launch and exact profile. No ambient marker grants it.
    """
    profile=request.get("execution_profile")
    require(isinstance(profile,dict) and profile.get("lane") in LANES,"missing dual adapter profile")
    lane=profile["lane"]; root=directory(state_root()); mode=mode_record(root)
    row=read_row(root,mode,lane); require(row is not None and row["status"]=="active","no active dual lease")
    op=row["operation"]
    require(op is not None and op["kind"]=="engine" and op["phase"]=="launched"
            and legacy.valid_identity(op["launch"]) and legacy.ancestor(row["owner"],os.getpid())
            and legacy.ancestor(op["launch"],os.getpid()),"adapter is outside exact dual engine ancestry")
    for pid in (row["owner"][1],op["launch"][1]):
        held_descriptor(root/COMMON,pid,row["fds"][0],shared=True)
        held_descriptor(root/SUBDIR/(lane+".lock"),pid,row["fds"][1],shared=False)
    generation=request.get("generation")
    require(legacy.identifier(generation) and op["generation"] in (None,generation),"unbound adapter generation")
    registry=directory(engine_registry_root()); run=directory(registry/("run-"+generation))
    require(request.get("evidence")==str(run/"evidence"),"adapter evidence directory differs")
    state=read_json(run/"state.json")
    expected=validate_engine_record(state,row,generation=generation)
    require(profile==expected and type(profile.get("workers")) is int
            and type(profile.get("requested_workers")) is int and type(profile.get("schedulers")) is int
            and isinstance(profile.get("ports"),list) and all(type(port) is int for port in profile["ports"])
            and request.get("source")==state["source"] and type(request.get("seed")) is int
            and request["seed"]==row["seed"] and type(request.get("deep")) is bool
            and request["deep"]==row["deep"],"wrong dual adapter invocation profile")
    require_scope_member(row,os.getpid())
    work=Path.cwd().resolve() if effective_work is None else Path(effective_work).resolve()
    require(work.parent==run/"work" and git_identity(work)==state["source"],"effective dual checkout source differs")
    if phase=="focus":
        index=request.get("focus_index")
        require(type(index) is int and work.name==f"focus-{index}","wrong focused workspace")
        selected=[a for a in state.get("focus_allocations",[]) if a["focus_index"]==index]
    elif phase=="shard":
        index=request.get("shard")
        require(type(index) is int and 1<=index<=len(state["allocations"])
                and work.name==f"worker-{index}","wrong exact worker ordinal")
        selected=[state["allocations"][index-1]]
    elif phase in ("discover","gates","app-control"):
        require(work.name=="control","wrong canonical control workspace")
        selected=[state["allocations"][0]]
    elif phase in ("describe","prepare","capacity","verify"):
        require(work.name=="control" and "allocation" not in request,"wrong no-database phase workspace")
        selected=[]
    else:
        raise admission.AdmissionError("unsupported dual adapter phase")
    if selected:
        require(len(selected)==1 and selected[0]["identity"]==request.get("allocation")
                and selected[0].get("creation")=="verified" and isinstance(selected[0].get("pg_scope"),dict)
                and not selected[0].get("cleanup_intent",False),
                "adapter claims wrong or unowned live allocation")
    # No state mutation by adapter/readers; only the supervisor owns journal
    # transitions. Every phase derives the same exact generation from launch
    # boot/PID/birth and the actual canonical record.
    require(read_row(root,mode,lane)==row and mode_record(root)==mode,"dual adapter authority changed")
    return row,state,expected


def prove_own_loopback_absent(row,port):
    """One already-authorized exact owned port, never a peer pool probe."""
    require(type(port) is int and port in pool(row["lane"],row["requested"]),
            "unexpected own dual reserved port")
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        probe.bind(("127.0.0.1",port));probe.listen(1)


def prove_focused_release_absent(row):
    """Additional absence proof for the automatic focused failure route.

    A focused command has no authorized canonical engine operation. Do not
    infer that merely from its dead application scope: require no registry
    record bound to its exact launch or lane lease, and check only its own
    requested reserved ports. An independently active peer's registry row
    is evidence of a different reservation, not a target for these checks.
    """
    op=row["operation"]
    require(op is not None and op["kind"]=="focused" and op["phase"]=="launched"
            and op["generation"] is None,"focused release has uncertain engine authority")
    registry=directory(engine_registry_root())
    for run in sorted(path for path in registry.iterdir() if path.name.startswith("run-")):
        directory(run)
        require(legacy.identifier(run.name.removeprefix("run-")),"unknown focused release registry identity")
        state=read_json(run/"state.json",missing=True)
        if state is None:
            # The engine publishes its private state before any allocation.
            require(not list(run.iterdir()),"unknown engine registry publication")
            continue
        require(isinstance(state,dict) and state.get("generation")==run.name.removeprefix("run-")
                and legacy.valid_identity(state.get("owner")),"unknown focused release engine custody")
        profile,other,lease=(state.get(k) for k in ("profile","lane","lane_lease"))
        if profile is None:
            require(other is None and lease is None,"unknown focused release stock custody")
        else:
            require(isinstance(profile,str) and isinstance(other,str) and other in LANES
                    and profile=="dual-four-"+other and legacy.identifier(lease),
                    "unknown focused release lane custody")
        require(state["owner"]!=op["launch"] and lease!=row["lease"],
                "focused operation has an exact canonical engine record")
    for port in pool(row["lane"],row["requested"]):
        prove_own_loopback_absent(row,port)


def prove_engine_clean(row,run, *, release_only=False):
    generation=run.name.removeprefix("run-")
    registry=directory(engine_registry_root())
    require(legacy.identifier(generation) and run.parent==registry and run.resolve()==run,
            "dual engine receipt is outside exact canonical registry")
    directory(run)
    state=read_json(run/"state.json")
    profile=validate_engine_record(state,row,generation=generation,terminal=True,release_only=release_only)
    require(legacy.strict_stat(run/"work") is None,"dual engine work still exists")
    # One specific generation only; an active peer remains untouched.
    for allocation in registered_allocations(state):
        cid,aid,name,port=(allocation[k] for k in ("id","identity","name","port"))
        require((cid is None or legacy.docker_absent("id="+cid))
                and legacy.docker_absent("name=^/"+name+"$")
                and legacy.docker_absent("label=io.devcore.verify.allocation="+aid),
                "dual engine allocation still owned")
        pg=allocation.get("pg_scope")
        if pg is None:
            require(release_only and (not allocation.get("start_intent",False)
                    or state["owner"][0]!=legacy.boot_identity()),
                    "missing actual potentially started PostgreSQL kernel custody")
        else:
            require(isinstance(cid,str) and isinstance(pg,dict)
                    and set(pg)=={"owner","relative","device","inode","oom","oom_kill"}
                    and isinstance(pg["relative"],str) and type(pg["device"]) is int and type(pg["inode"]) is int
                    and (release_only or pg["oom"]==pg["oom_kill"]==0)
                    and Path(pg["relative"]).name in (cid,"docker-"+cid+".scope"),
                    "missing actual PostgreSQL kernel custody")
            rel=Path(pg["relative"])
            require(rel.is_absolute() and ".." not in rel.parts,"invalid actual dual database scope")
            leaf=CGROUP/rel.relative_to("/")
            require(leaf.resolve()==leaf,"unsafe actual dual database scope")
            info=legacy.strict_stat(leaf)
            if info is not None:
                require([info.st_dev,info.st_ino]==[pg["device"],pg["inode"]]
                        and dict(line.split() for line in (leaf/"cgroup.events").read_text().splitlines()).get("populated")=="0",
                        "actual dual PostgreSQL scope still populated or rebound")
            require(legacy.valid_identity(pg["owner"]),"invalid exact PostgreSQL process identity")
            boot,pid,birth=pg["owner"]
            if boot==legacy.boot_identity():
                try:
                    fields=Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()
                except (FileNotFoundError,ProcessLookupError):
                    pass
                else:
                    require(fields[19]!=birth,"exact owned PostgreSQL process remains")
        # Only the exact occupied lane's recorded allocated pool is probed.
        require(port in profile["ports"],"unexpected dual allocation port")
        prove_own_loopback_absent(row,port)
    require(legacy.docker_absent("label=io.devcore.verify.generation="+generation),
            "dual engine generation still owns resources")
    require(read_json(run/"state.json")==state,"dual engine receipt changed during cleanup")
    return generation


def recover_lane(lane,lease_id, *, expected_row=None):
    """Release only one exact abandoned lane after authoritative process
    drain and exact engine cleanup. No success receipt, no peer cleanup,
    no raw operator assertion or unknown generation substitution.

    A failed outer-scope caller may supply its exact observed journal row.
    That narrower route requires a current-boot, drained, known failed
    operation and compares the entire row again under the real lane lock.
    """
    require(lane in LANES and legacy.identifier(lease_id),"invalid exact dual recovery target")
    root=directory(state_root())
    mode_record(root)
    with file_lock(root/COMMON,shared=True):
        mode=mode_record(root)
        with file_lock(root/SUBDIR/(lane+".lock")),engine_operation_lock(shared=True):
            row=read_row(root,mode,lane)
            require(row is not None and row["lease"]==lease_id and row["status"] in ("active","quarantined")
                    and legacy.identity(row["owner"][1])!=row["owner"],
                    "dual recovery is not the exact abandoned reservation")
            if expected_row is not None:
                op=row["operation"]
                require(row==expected_row and row["status"]=="quarantined" and row["drained"]
                        and row["owner"][0]==legacy.boot_identity()
                        and op is not None and op["phase"]=="launched"
                        and legacy.valid_identity(op["launch"]) and op["launch"][0]==row["owner"][0],
                        "exact failed outer scope recovery authority changed or is uncertain")
                executable(mode["pin"])
            require(row["drained"] or row["owner"][0]!=legacy.boot_identity(),
                    "same-boot unknown whole-operation drain remains quarantined")
            scope_absent(row)
            op=row["operation"]
            if op is not None and op["phase"]!="not-submitted":
                require(legacy.valid_identity(op["launch"]) and legacy.identity(op["launch"][1])!=op["launch"],
                        "exact dual operation launch is unavailable or still live")
                if op["kind"]=="engine":
                    registry=directory(engine_registry_root())
                    matches=[]
                    for run in sorted(path for path in registry.iterdir() if path.name.startswith("run-")):
                        directory(run)
                        state=read_json(run/"state.json",missing=True)
                        if state is None:
                            require(not list(run.iterdir()),"unknown engine registry publication")
                            continue
                        if state.get("owner")==op["launch"]:
                            require(run.name=="run-"+state.get("generation",""),"engine generation identity differs")
                            matches.append(run)
                    require(len(matches)==1,"exact abandoned dual generation missing or ambiguous")
                    generation=prove_engine_clean(row,matches[0],release_only=True)
                    require(op["generation"] in (None,generation),"abandoned generation differs")
                    op["generation"]=generation
                elif expected_row is not None:
                    # Preserve existing explicit manual focused recovery; the
                    # new automatic route requires additional owned absence.
                    prove_focused_release_absent(row)
                op["phase"]="clean"
            row["status"]="clean";row["drained"]=True
            with file_lock(root/SUBDIR/"admission.lock",wait=1):
                original=read_row(root,mode,lane)
                require(original is not None and original["lease"]==lease_id
                        and original["owner"]==row["owner"] and original["status"] in ("active","quarantined"),
                        "dual recovery target changed")
                if expected_row is not None:
                    require(original==expected_row and mode_record(root)==mode,
                            "exact failed outer scope recovery changed before release")
                scope_absent(row)
                write_row(root,mode,row)
                require(read_row(root,mode,lane)==row,"dual recovery release readback differs")
                return row



def cancelled_handoff_path(row):
    """Locate the original private handoff without rebinding its old source."""
    checkout=Path(row["checkout"])
    require(checkout.is_dir() and checkout.resolve()==checkout,
            "cancelled checkout is unavailable or rebound")
    path=Path(subprocess.check_output(["/usr/bin/git","rev-parse","--path-format=absolute",
                "--git-path","agent-handoff"],cwd=checkout,env=git_environment(),text=True,timeout=10).strip())
    require(path.is_absolute(),"cancelled handoff location unavailable")
    return directory(path)


def cancelled_before_allocation_evidence(row,generation,handoff):
    """Prove only the pinned engine's abandoned planned-to-cancelled prefix.

    No owner-side drain claim is inferred from a terminal engine alone. The
    independent exact scope, outer launcher, operation, registry and own
    resource proofs must all hold; any later engine state remains unknown.
    """
    op=row["operation"]
    boot=legacy.boot_identity()
    require(row["status"]=="quarantined" and not row["drained"] and row["owner"][0]==boot
            and legacy.identity(row["owner"][1])!=row["owner"] and op is not None
            and op["kind"]=="engine" and op["phase"]=="launched"
            and legacy.valid_identity(op["launch"]) and op["launch"][0]==boot
            and legacy.identity(op["launch"][1])!=op["launch"]
            and op["generation"] in (None,generation),"not an exact abandoned pre-allocation cancellation")
    scope_absent(row)
    launch_path=handoff/f'dual-launch-{row["lease"]}.json'
    launch_bytes=read_bytes(launch_path)
    launch=json.loads(launch_bytes,object_pairs_hook=legacy.unique)
    require(isinstance(launch,dict) and set(launch)=={"schema","mode","lease","lane","requested",
            "binding","checkout","owner","common_fd","handoff_fd"} and type(launch["schema"]) is int
            and launch["schema"]==1 and all(launch[key]==row[key] for key in
                ("mode","lease","lane","requested","binding","checkout"))
            and legacy.valid_identity(launch["owner"]) and launch["owner"][0]==boot
            and launch["owner"] not in (row["owner"],op["launch"])
            and legacy.identity(launch["owner"][1])!=launch["owner"]
            and all(type(launch[key]) is int and launch[key]>=0 for key in ("common_fd","handoff_fd"))
            and launch["common_fd"]!=launch["handoff_fd"],"original cancelled outer launch differs or is live")
    require(read_bytes(handoff/f'dual-pending-{row["lease"]}.json',missing=True) is None
            and read_bytes(handoff/"state.json",missing=True) is None,
            "cancelled operation has contradictory receipt evidence")
    registry=directory(engine_registry_root());matches=[]
    for run in sorted(path for path in registry.iterdir() if path.name.startswith("run-")):
        directory(run)
        require(legacy.identifier(run.name.removeprefix("run-")),"unknown engine registry identity")
        state=read_json(run/"state.json",missing=True)
        if state is None:
            require(not list(run.iterdir()),"unknown engine registry publication")
            continue
        require(isinstance(state,dict) and state.get("generation")==run.name.removeprefix("run-")
                and legacy.valid_identity(state.get("owner")),"unknown engine registry custody")
        if state["owner"]==op["launch"] or state.get("lane_lease")==row["lease"]:
            matches.append(run)
    run=registry/("run-"+generation)
    require(matches==[run],"cancelled generation missing or ambiguous")
    state_bytes=read_bytes(run/"state.json");state=json.loads(state_bytes,object_pairs_hook=legacy.unique)
    # Exact pinned v1.5.2 planned record plus cancellation fields; no waiting,
    # admission, setup, focused allocation, work or success receipt is allowed.
    require(set(state)=={"generation","owner","checkout","source","allocations","cleanup","profile",
            "lane","lane_lease","requested_workers","seed","deep","schedulers","scope","consumer_mode",
            "engine_pin","requested_focus_indices","consumer_swap_witness","state","transitions","failure"}
            and state["owner"]==op["launch"] and state["lane_lease"]==row["lease"]
            and state["state"]=="cancelled" and state["failure"]=="interrupted" and state["cleanup"]=="clean"
            and state["allocations"]==[],"engine cancellation did not precede allocation")
    transitions=state["transitions"]
    require(isinstance(transitions,list) and len(transitions)==2 and all(isinstance(item,list) and len(item)==2
            and type(item[1]) in (int,float) and math.isfinite(item[1]) and item[1]>0 for item in transitions)
            and [item[0] for item in transitions]==["planned","cancelled"]
            and transitions[0][1]<=transitions[1][1],"engine cancellation did not precede admission")
    require({path.name for path in run.iterdir()}=={"state.json","exact-profile-preflight.json"},
            "unexpected cancelled generation evidence")
    preflight_bytes=read_bytes(run/"exact-profile-preflight.json")
    preflight=json.loads(preflight_bytes,object_pairs_hook=legacy.unique)
    require(isinstance(preflight,dict) and set(preflight)=={"profile","requested","samples","paging"}
            and preflight["profile"]==state["profile"] and type(preflight["requested"]) is int
            and preflight["requested"]==row["requested"] and isinstance(preflight["samples"],list)
            and 0<=len(preflight["samples"])<=25,"cancelled preflight metadata differs")
    paging=validate_dual_paging(state["consumer_swap_witness"],aligned=True)
    for index,frame in enumerate(preflight["samples"]):
        paging=(dual_preflight_first_sample(paging,frame) if index==0 else dual_paging_step(paging,frame,prelaunch=True))
    require(same_consumer_witness(paging,preflight["paging"]),"cancelled preflight paging evidence differs")
    require(prove_engine_clean(row,run,release_only=True)==generation,"cancelled generation cleanup differs")
    require(not list(legacy.tagged(op["id"],owners=(row["owner"],op["launch"],launch["owner"]))),
            "exact cancelled operation process still present")
    for port in pool(row["lane"],row["requested"]):
        prove_own_loopback_absent(row,port)
    scope_absent(row)
    require(read_bytes(launch_path)==launch_bytes and read_bytes(run/"state.json")==state_bytes
            and read_bytes(run/"exact-profile-preflight.json")==preflight_bytes
            and {path.name for path in run.iterdir()}=={"state.json","exact-profile-preflight.json"}
            and read_bytes(handoff/f'dual-pending-{row["lease"]}.json',missing=True) is None
            and read_bytes(handoff/"state.json",missing=True) is None
            and legacy.identity(row["owner"][1])!=row["owner"]
            and legacy.identity(op["launch"][1])!=op["launch"]
            and legacy.identity(launch["owner"][1])!=launch["owner"],"cancelled custody changed during absence proof")
    return launch_bytes,state_bytes,preflight_bytes


def current_private_lock(path,fd):
    """The still-held descriptor must own the same private named inode."""
    opened=os.fstat(fd);named=path.lstat()
    return legacy.private_file(opened) and legacy.private_file(named) and os.path.samestat(opened,named)


def recover_cancelled_before_allocation(lane,lease_id,generation):
    """Explicit release-only recovery; retain ordinary unknown-drain denial.

    The original handoff lock precedes the own lane lock, as in launch. No
    other lane, engine record, checkout or success receipt is modified.
    """
    require(lane in LANES and legacy.identifier(lease_id) and legacy.identifier(generation),
            "invalid exact cancelled recovery target")
    root=directory(state_root());mode_record(root)
    common_lock=root/COMMON
    with file_lock(common_lock,shared=True) as common_fd:
        mode=mode_record(root);observed=read_row(root,mode,lane)
        require(observed is not None and observed["lease"]==lease_id,"cancelled recovery target differs")
        handoff=cancelled_handoff_path(observed)
        lane_lock=root/SUBDIR/(lane+".lock")
        engine_lock=engine_operation_lock_path()
        admission_lock=root/SUBDIR/"admission.lock"
        with file_lock(handoff/"lock") as handoff_fd,file_lock(lane_lock) as lane_fd,engine_operation_lock(shared=True) as engine_fd:
            row=read_row(root,mode,lane)
            require(row==observed and mode_record(root)==mode,"cancelled recovery target changed")
            executable(mode["pin"])
            proof=cancelled_before_allocation_evidence(row,generation,handoff)
            with file_lock(admission_lock,wait=1) as admission_fd:
                require(read_row(root,mode,lane)==row and mode_record(root)==mode
                        and cancelled_handoff_path(row)==handoff,"cancelled recovery authority changed")
                executable(mode["pin"])
                require(cancelled_before_allocation_evidence(row,generation,handoff)==proof
                        and read_row(root,mode,lane)==row and mode_record(root)==mode
                        and all(current_private_lock(path,fd) for path,fd in (
                            (common_lock,common_fd),(handoff/"lock",handoff_fd),(lane_lock,lane_fd),
                            (engine_lock,engine_fd),(admission_lock,admission_fd))),
                        "cancelled recovery evidence changed before release")
                row["operation"].update(phase="clean",generation=generation)
                row.update(status="clean",drained=True)
                write_row(root,mode,row)
                require(read_row(root,mode,lane)==row,"cancelled recovery release readback differs")
                return row

def gated_exec(arguments):
    require(len(arguments)>=3 and arguments[0].isdigit() and arguments[1]=="--",
            "invalid dual exec gate")
    fd=int(arguments[0])
    try:
        require(os.read(fd,1)==b"1","dual supervisor did not authorize execution")
    finally:
        os.close(fd)
    command=arguments[2:]
    require(command and command[0],"missing exact dual command")
    os.execvpe(command[0],command,os.environ)


def validate_app_context(lane,lease,generation,allocation,port):
    """Read-only second proof in actual Mise/BEAM execution context.
    A raw lane marker, locally invented ID or alternate HOME does not grant
    a reserved database. The existing DB marker/role check still runs.
    """
    require(lane in LANES and legacy.identifier(lease) and legacy.identifier(generation)
            and legacy.identifier(allocation) and type(port) is int and port in LANES[lane],
            "invalid application lane context")
    root=directory(state_root());mode=mode_record(root);row=read_row(root,mode,lane)
    require(row is not None and row["lease"]==lease and row["status"]=="active","wrong application lane lease")
    run=directory(engine_registry_root()/("run-"+generation))
    work=Path.cwd().resolve()
    require(work.parent==run/"work","effective application context outside engine workspace")
    record=read_json(run/"state.json")
    request=dict(execution_profile=engine_profile(row,len(record["allocations"])),source=record["source"],
                 seed=row["seed"],deep=row["deep"],generation=generation,evidence=str(run/"evidence"),
                 allocation=allocation)
    if work.name=="control":
        phase="app-control"
    elif re.fullmatch(r"worker-[1-4]",work.name):
        phase="shard";request["shard"]=int(work.name.removeprefix("worker-"))
    elif re.fullmatch(r"focus-[0-9]{1,2}",work.name):
        phase="focus";request["focus_index"]=int(work.name.removeprefix("focus-"))
    else:
        raise admission.AdmissionError("unexpected effective application workspace")
    _,state,profile=adapter_authority(request,phase,effective_work=work)
    require(port in profile["ports"] and sum(a["identity"]==allocation and a["port"]==port
            and a.get("creation")=="verified" and isinstance(a.get("pg_scope"),dict)
            and not a.get("cleanup_intent",False) for a in registered_allocations(state))==1,
            "application database is not exact owned live lane allocation")


def migrated_mode_present():
    # Preserve the established legacy entry point but do not permit a
    # HOME-split to hide an actual migrated passwd-account mode.
    root=admission.state_directory()
    value=read_json(root/JOURNAL,missing=True)
    if value is None or value.get("schema")==1:
        return False
    account_home()
    require(value.get("schema")==MODE_SCHEMA and value.get("kind")==MODE_KIND,
            "unsupported full-verification migration mode")
    # Deliberately fail closed on incomplete migration/release.
    mode_record(root)
    return True


def launch_scope(lane,requested,arguments,checkout,lease):
    require(lane in LANES and type(requested) is int and requested in (2,4)
            and legacy.identifier(lease),"invalid dual scope request")
    root=directory(state_root())
    mode_record(root)
    require(admission.is_kubuntu_host(),"dual scope supported only on Kubuntu")
    command=["systemd-run","--user","--scope","--quiet","--collect",
             "--unit="+scope_name(lane,lease),
             "--property=MemoryMax="+str(APP_MEMORY[requested]),
             "--property=MemoryHigh="+str(APP_MEMORY[requested]-512*MIB),
             "--property=MemorySwapMax=0","--property=CPUQuota="+str(APP_CPU[requested]//10)+"%",
             "--",sys.executable,*arguments,"--dual-scope-lease",lease]
    # Systemd starts the tiny capped supervisor; acquisition inside the
    # actual scope reserves the whole envelope before evidence or work.
    # No external DB, package prep or code is run by this outer launcher.
    return subprocess.call(command,cwd=checkout)


def main(argv=None):
    args=list(sys.argv[1:] if argv is None else argv)
    if args[:1]==["_exec"]:
        gated_exec(args[1:])
    elif args[:1]==["verify-app"] and len(args)==6:
        validate_app_context(*args[1:5],int(args[5]))
    elif args==["activate"]:
        activate()
    elif args==["rollback"]:
        rollback()
    elif args[:1]==["recover-lane"] and len(args)==3:
        recover_lane(args[1],args[2])
    elif args[:1]==["recover-cancelled-before-allocation"] and len(args)==4:
        recover_cancelled_before_allocation(*args[1:])
    else:
        raise admission.AdmissionError("unsupported dual verification helper invocation")


if __name__=="__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError):
        # No raw environment, credentials, private paths or command output.
        print("Dual verification authority unavailable",file=sys.stderr)
        raise SystemExit(1)
