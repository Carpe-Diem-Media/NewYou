"""One cooperative full-verification lease; durable intent is not a success receipt.

The existing parallel.lock inode remains the only cross-worktree lock. A
private journal survives loss of its descriptor holders. Recovery verifies
absence, never removes a container or terminates a process.
"""
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import signal
import socket
import stat
import subprocess
import sys
import tempfile
from uuid import uuid4

from tools import parallel_admission as admission

JOURNAL = "full-lease.json"
FD = "NEWYOU_FULL_LEASE_FD"
LEASE = "NEWYOU_FULL_LEASE_ID"
EXEC = "NEWYOU_FULL_LEASE_EXECUTION"
TAG = "NEWYOU_FULL_OPERATION"
MODES = {"serial", "parallel", "direct-disposable"}
KINDS = {"asset", "focused", "shared", "parallel", "disposable"}
PHASES = {"launch-intent", "wrapper-started", "create-uncertain", "known-id", "clean"}


def require(condition, message):
    if not condition:
        raise admission.AdmissionError(message)


def identifier(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{32}", value) is not None


def strict_stat(path):
    try:
        return path.lstat()
    except FileNotFoundError:
        return None


def private_file(info):
    return (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
            and info.st_mode & 0o077 == 0 and info.st_nlink == 1)


def unique(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs), "duplicate full-verification journal key")
    return result


def identity(pid):
    try:
        proc = Path(f"/proc/{pid}")
        if proc.stat().st_uid != os.getuid():
            return None
        fields = (proc / "stat").read_text().rpartition(")")[2].split()
        if fields[0] != "Z":
            return [Path("/proc/sys/kernel/random/boot_id").read_text().strip(), pid, fields[19]]
    except (FileNotFoundError, ProcessLookupError):
        pass
    return None


def valid_identity(value):
    return (isinstance(value, list) and len(value) == 3 and isinstance(value[0], str)
            and type(value[1]) is int and value[1] > 0 and isinstance(value[2], str)
            and value[2].isdigit())


def ancestor(owner, pid):
    seen = set()
    while pid > 1 and pid not in seen:
        seen.add(pid)
        if identity(pid) == owner:
            return True
        try:
            pid = int((Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split())[1])
        except (FileNotFoundError, ProcessLookupError):
            return False
    return False


def validate(row):
    require(isinstance(row, dict) and row.get("schema") == 1 and identifier(row.get("lease"))
            and valid_identity(row.get("owner")) and row.get("mode") in MODES
            and isinstance(row.get("checkout"), str) and Path(row["checkout"]).is_absolute()
            and row.get("status") in ("active", "clean", "quarantined"),
            "invalid full-verification journal")
    binding = row.get("binding")
    if row["mode"] == "direct-disposable":
        require(binding is None, "direct diagnostic must not claim candidate binding")
    else:
        require(isinstance(binding, dict) and set(binding) == {"head", "tree", "base", "merge_base"}
                and all(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", value)
                        for value in binding.values()), "invalid lease candidate binding")
    op = row.get("operation")
    if op is not None:
        require(isinstance(op, dict) and identifier(op.get("id")) and op.get("kind") in KINDS
                and op.get("phase") in PHASES, "invalid verification operation")
        if op["kind"] == "disposable":
            require(identifier(op.get("execution")) and type(op.get("port")) is int
                    and 1024 <= op["port"] <= 65535 and op.get("name") == "newyou-test-" + op["execution"]
                    and (op.get("container") is None or (isinstance(op["container"], str)
                         and re.fullmatch(r"[0-9a-f]{64}", op["container"])))
                    and (op.get("wrapper") is None or valid_identity(op["wrapper"])),
                    "invalid disposable verification operation")
    require(row["status"] != "clean" or op is None or op["phase"] == "clean", "unclean terminal lease")
    return row


def read(root):
    path = root / JOURNAL
    info = strict_stat(path)
    if info is None:
        return None
    require(private_file(info), "unsafe full-verification journal")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "r") as stream:
        require(os.path.samestat(info, os.fstat(stream.fileno())), "full-verification journal changed")
        return validate(json.load(stream, object_pairs_hook=unique))


def save(root, row):
    validate(row)
    previous = strict_stat(root / JOURNAL)
    require(previous is None or private_file(previous), "unsafe full-verification journal")
    fd, name = tempfile.mkstemp(prefix=".full-lease-", dir=root)
    temporary = Path(name)
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(row, stream, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        temporary.replace(root / JOURNAL)
        directory = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        temporary.unlink(missing_ok=True)


def held_fd(root, fd):
    """Verify an existing inherited open-file-description lock, not just inode."""
    path = root / "parallel.lock"
    directory = root.lstat()
    require(stat.S_ISDIR(directory.st_mode) and root.resolve() == root and directory.st_uid == os.getuid()
            and directory.st_mode & 0o077 == 0, "unsafe full-verification directory")
    info = path.lstat()
    require(private_file(info) and os.path.samestat(info, os.fstat(fd)), "wrong full-verification descriptor")
    probe = os.open(path, os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        require(os.path.samestat(info, os.fstat(probe)), "full-verification lock inode changed")
        try:
            fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            pass
        else:
            raise admission.AdmissionError("full-verification descriptor was not already locked")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise admission.AdmissionError("descriptor is not the held full-verification lease") from error
    finally:
        # Never unlock the inherited OFD; only close this independently opened probe.
        os.close(probe)


def tagged(operation):
    marker = f"{TAG}={operation}".encode()
    for proc in Path("/proc").iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            pid = int(proc.name)
            if identity(pid) is not None and marker in (proc / "environ").read_bytes().split(b"\0"):
                yield pid
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue


class Lease:
    def __init__(self, root, fd, row):
        self.root, self.fd, self.row = root, fd, row

    def load(self):
        row = read(self.root)
        require(row is not None and row["lease"] == self.row["lease"] and row["owner"] == self.row["owner"],
                "full-verification lease journal changed")
        self.row = row
        return row

    def begin(self, kind, *, execution=None, port=None):
        row = self.load()
        require(row["status"] == "active" and (row["operation"] is None or row["operation"]["phase"] == "clean"),
                "previous full-verification operation is unresolved")
        op = dict(id=uuid4().hex, kind=kind, phase="launch-intent")
        if kind == "disposable":
            op.update(execution=execution, name="newyou-test-" + execution, port=port, container=None, wrapper=None)
        row["operation"] = op
        save(self.root, row)
        return op

    def environment(self, *, disposable=False):
        env = dict(os.environ)
        # No ambient nested authority is accepted for non-wrapper commands.
        for key in (FD, LEASE, EXEC):
            env.pop(key, None)
        op = self.row["operation"]
        env[TAG] = op["id"]
        if disposable:
            env.update({FD: str(self.fd), LEASE: self.row["lease"], EXEC: op["execution"]})
        return env

    def complete(self, *, disposable=False):
        row = self.load()
        op = row["operation"]
        require(op is not None, "no verification operation recorded")
        if disposable:
            require(op["kind"] == "disposable" and op["phase"] == "clean", "disposable cleanup not proven in full lease")
            require(not list(tagged(op["id"])), "owned disposable subprocess still remains")
        else:
            require(op["kind"] != "disposable", "disposable cleanup requires wrapper evidence")
            require(not list(tagged(op["id"])), "owned verification subprocess still remains")
            op["phase"] = "clean"
        save(self.root, row)

    def finish(self):
        row = self.load()
        op = row["operation"]
        clean = op is None or (op["phase"] == "clean" and not list(tagged(op["id"])))
        row["status"] = "clean" if clean else "quarantined"
        save(self.root, row)


@contextmanager
def acquire(mode, binding=None, checkout=None):
    require(mode in MODES, "invalid full-verification mode")
    root = admission.state_directory()
    with admission.exclusive() as fd:
        previous = read(root)
        require(previous is None or previous["status"] == "clean", "full-verification quarantine; reconcile exact prior operation before continuing")
        owner = identity(os.getpid())
        require(valid_identity(owner), "full-verification process identity unavailable")
        row = dict(schema=1, mode=mode, lease=uuid4().hex, owner=owner,
                   checkout=str(Path(checkout or Path.cwd()).resolve()), binding=binding,
                   status="active", operation=None)
        save(root, row)
        lease = Lease(root, fd, row)
        try:
            yield lease
        finally:
            lease.finish()


def broad_tasks(argv):
    """Classify exact Mix task boundaries, not arbitrary argument substrings."""
    if not argv or argv[0] != "mix" or len(argv) < 2:
        return False
    tasks = [argv[1]]
    if argv[1] == "do":
        tasks = [argv[2].removesuffix(",")] if len(argv) > 2 else []
        tasks += [argv[i+1].removesuffix(",") for i, value in enumerate(argv[2:-1], 2) if value == "+" or value.endswith(",")]
    return bool(set(tasks) & {"check", "check.deep"})


def nested(root, execution, port):
    """Validate the real caller's inherited FD, lease/operation and wrapper identity."""
    try:
        fd = int(os.environ[FD])
        require(fd >= 3 and os.environ[EXEC] == execution, "unbound nested verification operation")
        held_fd(root, fd)
        row = read(root)
        require(row is not None and row["status"] == "active" and row["mode"] in ("serial", "direct-disposable")
                and row["lease"] == os.environ[LEASE] and row["checkout"] == str(Path.cwd().resolve()),
                "invalid nested verification lease")
        op = row["operation"]
        require(op is not None and op["kind"] == "disposable" and op["execution"] == execution
                and op["port"] == port, "nested wrapper not bound to this disposable operation")
        caller = identity(os.getppid())
        require(valid_identity(caller), "wrapper process identity unavailable")
        return row, op, caller
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise admission.AdmissionError("invalid inherited full-verification lease") from error


def transition(action, execution, port, container=None):
    root = admission.state_directory()
    row, op, caller = nested(root, execution, port)
    if action == "claim":
        require(op["phase"] == "launch-intent" and op["wrapper"] is None and ancestor(row["owner"], caller[1]),
                "nested wrapper has no live lease ancestor")
        if row["mode"] == "serial":
            head, tree = subprocess.check_output(["git", "rev-parse", "HEAD", "HEAD^{tree}"],
                                                 text=True, timeout=20).splitlines()
            require(head == row["binding"]["head"] and tree == row["binding"]["tree"]
                    and not subprocess.check_output(["git", "status", "--porcelain"], text=True, timeout=20).strip(),
                    "nested disposable candidate changed")
        op.update(phase="wrapper-started", wrapper=caller)
    else:
        require(caller == op["wrapper"], "disposable journal writer is not the claimed wrapper")
        if action == "creating":
            require(op["phase"] == "wrapper-started", "invalid database creation transition")
            op["phase"] = "create-uncertain"
        elif action == "known":
            require(op["phase"] == "create-uncertain" and isinstance(container, str)
                    and re.fullmatch(r"[0-9a-f]{64}", container), "invalid known database identity")
            op.update(phase="known-id", container=container)
        elif action == "clean":
            require(op["phase"] in ("wrapper-started", "known-id"), "unresolved Docker create cannot be marked clean")
            if op["phase"] == "known-id":
                prove_absent(op)
            op["phase"] = "clean"
        else:
            raise admission.AdmissionError("unknown disposable lease transition")
    save(root, row)


def docker_absent(selector):
    result = subprocess.check_output(["docker", "--host", "unix:///var/run/docker.sock", "ps", "-aq", "--no-trunc", "--filter", selector],
                                     text=True, timeout=20)
    return not result.strip()


def prove_absent(op):
    exact = op.get("container")
    require((exact is None or docker_absent("id=" + exact))
            and docker_absent("name=^/" + op["name"] + "$")
            and docker_absent("label=io.newyou.disposable-test=" + op["execution"]),
            "disposable ownership still present or unverifiable")
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        probe.bind(("127.0.0.1", op["port"]))
        probe.listen(1)


def direct(port, handoff, argv):
    require(broad_tasks(argv), "only documented broad disposable tasks require a direct full lease")
    execution = handoff or uuid4().hex
    with acquire("direct-disposable") as lease:
        lease.begin("disposable", execution=execution, port=port)
        command = ["bash", "tools/disposable_test.sh", str(port)]
        if handoff:
            command += ["--handoff-id", handoff]
        cancelled = False
        def cancel(_signum, _frame):
            nonlocal cancelled
            cancelled = True
        old_int = signal.signal(signal.SIGINT, cancel)
        try:
            old_term = signal.signal(signal.SIGTERM, cancel)
            try:
                with subprocess.Popen([*command, "--", *argv], env=lease.environment(disposable=True),
                                      pass_fds=(lease.fd,), start_new_session=True) as child:
                    while not cancelled:
                        try:
                            child.wait(timeout=0.1)
                            break
                        except subprocess.TimeoutExpired:
                            continue
                    if cancelled and child.returncode is None:
                        try:
                            os.killpg(child.pid, signal.SIGTERM)
                        except ProcessLookupError:
                            pass
                        child.wait()
            finally:
                signal.signal(signal.SIGTERM, old_term)
        finally:
            signal.signal(signal.SIGINT, old_int)
        if child.returncode == 0:
            lease.complete(disposable=True)
        if cancelled:
            return 130
        return child.returncode if child.returncode >= 0 else 128 - child.returncode


def canonical_registry_clean(lease_row):
    root = admission.state_directory().parent / "devcore-verification-v1"
    info = strict_stat(root)
    if info is None:
        return
    require(stat.S_ISDIR(info.st_mode) and root.resolve() == root and info.st_uid == os.getuid()
            and info.st_mode & 0o077 == 0, "unsafe canonical DevCore registry")
    for run in root.iterdir():
        if not run.name.startswith("run-"):
            continue
        require(re.fullmatch(r"run-[0-9a-f]{32}", run.name) and run.is_dir() and not run.is_symlink(),
                "unsafe DevCore run record")
        metadata = strict_stat(run / "state.json")
        if metadata is None:
            require(not list(run.iterdir()), "unknown DevCore run record")
            continue
        require(private_file(metadata), "unsafe DevCore run metadata")
        state = json.loads((run / "state.json").read_text(), object_pairs_hook=unique)
        require(state.get("cleanup") == "clean" and valid_identity(state.get("owner"))
                and identity(state["owner"][1]) != state["owner"],
                "canonical DevCore verification must be reconciled before lease recovery")
        source = {key: lease_row["binding"][key] for key in ("head", "tree")}
        if state.get("checkout") != lease_row["checkout"] or state.get("source") != source:
            continue
        generation = state.get("generation")
        require(identifier(generation) and run.name == "run-" + generation, "invalid canonical DevCore generation")
        for allocation in state["allocations"]:
            port, aid, name = allocation["port"], allocation["identity"], allocation["name"]
            cid = allocation["id"]
            require(type(port) is int and identifier(aid) and name == f"dc-verify-{generation}-{port}"
                    and (cid is None or isinstance(cid, str) and re.fullmatch(r"[0-9a-f]{64}", cid))
                    and allocation.get("creation") in ("absent", "not-submitted"), "unresolved canonical allocation")
            require((cid is None or docker_absent("id=" + cid)) and docker_absent("name=^/" + name + "$")
                    and docker_absent("label=io.devcore.verify.allocation=" + aid), "canonical allocation still present")
            with socket.socket() as probe:
                probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                probe.bind(("127.0.0.1", port))
                probe.listen(1)
        require(docker_absent("label=io.devcore.verify.generation=" + generation), "canonical generation still present")


def recover(expected, *, reviewed_drained, evidence_ref):
    """Explicit absence-only recovery after separate operator reconciliation.

    No Docker removal, shared DB operation or process signal. A zero current
    inventory alone does not prove an interrupted Docker create cannot arrive.
    """
    require(reviewed_drained == expected and identifier(expected) and isinstance(evidence_ref, str)
            and 1 <= len(evidence_ref.strip()) <= 500 and "\n" not in evidence_ref,
            "exact reviewed drained lease and evidence reference required")
    root = admission.state_directory()
    with admission.exclusive():
        row = read(root)
        require(row is not None and row["lease"] == expected and row["status"] != "clean"
                and identity(row["owner"][1]) != row["owner"], "lease is active, missing or no longer the reviewed lease")
        op = row["operation"]
        if op is not None:
            require(not list(tagged(op["id"])), "owned verification operation remains live")
            if op["kind"] == "disposable":
                require(op.get("wrapper") is None or identity(op["wrapper"][1]) != op["wrapper"], "wrapper remains live")
                prove_absent(op)
            elif op["kind"] == "parallel":
                canonical_registry_clean(row)
            # Other backends require reviewed identity/process/registry reconciliation
            # before the operator supplies the exact confirmation. Never claim custody
            # of a shared TEST DB or synthesize an upstream DevCore receipt.
            op["phase"] = "clean"
        row["status"] = "clean"
        row["recovered"] = {"reviewed_drained": expected, "evidence": evidence_ref}
        save(root, row)


def main(argv):
    try:
        if argv[0] == "direct" and argv[3] == "--":
            return direct(int(argv[1]), argv[2], argv[4:])
        if argv[0] == "recover" and len(argv) == 6 and argv[2] == "--reviewed-drained" and argv[4] == "--evidence":
            recover(argv[1], reviewed_drained=argv[3], evidence_ref=argv[5])
            return 0
        if argv[0] in ("claim", "creating", "known", "clean") and len(argv) in (3, 4):
            transition(argv[0], argv[1], int(argv[2]), argv[3] if len(argv) == 4 else None)
            return 0
        raise admission.AdmissionError("invalid full-verification lease command")
    except (OSError, ValueError, KeyError, TypeError, IndexError, subprocess.SubprocessError) as error:
        # No environment values or child diagnostics in errors.
        reason = str(error) if isinstance(error, admission.AdmissionError) else type(error).__name__
        print(f"Full verification blocked: {reason}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
