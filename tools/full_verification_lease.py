"""One cooperative full-verification lease; durable intent is not a success receipt.

The existing parallel.lock inode remains the only cross-worktree lock. A
private journal survives loss of its descriptor holders. Recovery verifies
absence, never removes a container or terminates a process.
"""
from contextlib import contextmanager
import ctypes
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

from tools import local_verification, parallel_admission as admission

JOURNAL = "full-lease.json"
FD = "NEWYOU_FULL_LEASE_FD"
LEASE = "NEWYOU_FULL_LEASE_ID"
EXEC = "NEWYOU_FULL_LEASE_EXECUTION"
TAG = "NEWYOU_FULL_OPERATION"
MODES = {"serial", "parallel", "direct-disposable"}
KINDS = {"asset", "focused", "shared", "parallel", "disposable"}
PHASES = {"launch-intent", "wrapper-started", "create-uncertain", "known-id", "clean"}
PROTECTED_DISPOSABLE_PORTS = frozenset({5432, 55432, 55433, 55438, *admission.EIGHT_PORTS})
STOCK_PARALLEL_PORTS = frozenset(range(55434, 55438))
BOOT_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")


def require(condition, message):
    if not condition:
        raise admission.AdmissionError(message)


def valid_disposable_port(port):
    return type(port) is int and 1024 <= port <= 65535 and port not in PROTECTED_DISPOSABLE_PORTS


def require_disposable_port(port):
    require(valid_disposable_port(port), "select an unreserved serial disposable TEST port")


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


def boot_identity():
    boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    require(BOOT_ID.fullmatch(boot) is not None, "current verification boot identity unavailable")
    return boot


def identity(pid):
    try:
        proc = Path(f"/proc/{pid}")
        if proc.stat().st_uid != os.getuid():
            return None
        fields = (proc / "stat").read_text().rpartition(")")[2].split()
        if fields[0] != "Z":
            return [boot_identity(), pid, fields[19]]
    except (FileNotFoundError, ProcessLookupError):
        pass
    return None


def valid_identity(value):
    return (isinstance(value, list) and len(value) == 3 and isinstance(value[0], str)
            and BOOT_ID.fullmatch(value[0]) is not None and type(value[1]) is int and value[1] > 0 and isinstance(value[2], str)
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
                and op.get("phase") in PHASES
                and (op.get("launch") is None or valid_identity(op["launch"]))
                and type(op.get("processes_drained", False)) is bool, "invalid verification operation")
        if "launch_disposition" in op:
            require(op["kind"] == "parallel" and op["launch_disposition"] == "not-submitted"
                    and op["launch"] is None and op["phase"] == "clean" and op["processes_drained"] is True,
                    "invalid unsubmitted parallel disposition")
        if op["kind"] == "parallel" and ("profile" in op or "engine_pin" in op):
            require(op.get("profile") in (None, admission.EXACT_EIGHT), "unsupported common lease profile")
            pin = local_verification.reviewed_pin(op.get("engine_pin"))
            # Historical already-recorded expanded operations remain readable.
            # New begin/peer/witness gates still require only the current pin.
            require(op.get("profile") is None or pin in admission.reviewed_eight_pins(), "unreviewed exact-eight lease pin")
        if op["kind"] == "disposable":
            require(identifier(op.get("execution")) and valid_disposable_port(op.get("port"))
                    and op.get("name") == "newyou-test-" + op["execution"]
                    and (op.get("container") is None or (isinstance(op["container"], str)
                         and re.fullmatch(r"[0-9a-f]{64}", op["container"])))
                    and (op.get("wrapper") is None or valid_identity(op["wrapper"])),
                    "invalid disposable verification operation")
    require(row["status"] != "clean" or op is None or op["phase"] == "clean", "unclean terminal lease")
    return row


def precheck_journal(root):
    """Read-only sanity guard before an acquire/recovery could modify the lock.

    Revalidate the actual journal under the exclusive lock as usual; this
    early check is only to reject a malformed/protected record without work.
    """
    info = strict_stat(root)
    if info is not None:
        require(stat.S_ISDIR(info.st_mode) and root.resolve() == root and info.st_uid == os.getuid()
                and info.st_mode & 0o077 == 0, "unsafe full-verification directory")
    return read(root)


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
    # Linux fdinfo describes locks belonging to this descriptor's actual
    # open file description. Never call flock on it to "verify" an existing
    # lock: that could acquire a new lock after the original owner releases.
    locks = []
    for line in Path(f"/proc/self/fdinfo/{fd}").read_text().splitlines():
        fields = line.split()
        if len(fields) != 9 or fields[:1] != ["lock:"]:
            continue
        if fields[2:5] != ["FLOCK", "ADVISORY", "WRITE"] or fields[7:] != ["0", "EOF"]:
            continue
        device = fields[6].split(":")
        if len(device) == 3 and (int(device[0], 16), int(device[1], 16), int(device[2])) == (
                os.major(info.st_dev), os.minor(info.st_dev), info.st_ino):
            locks.append(fields)
    require(len(locks) == 1 and os.path.samestat(info, path.lstat())
            and os.path.samestat(info, os.fstat(fd)), "descriptor is not the existing held full-verification lease")


def held_peer_fd(root, peer, fd):
    """Read only the exact live engine's inherited lock identity."""
    require(valid_identity(peer) and identity(peer[1]) == peer and type(fd) is int and fd >= 3,
            "invalid verification peer identity")
    private_root = root.lstat()
    require(stat.S_ISDIR(private_root.st_mode) and root.resolve() == root and private_root.st_uid == os.getuid()
            and private_root.st_mode & 0o077 == 0, "unsafe full-verification directory")
    path = root / "parallel.lock"
    info = path.lstat()
    inherited = Path(f"/proc/{peer[1]}/fd/{fd}")
    require(private_file(info) and os.path.samestat(info, inherited.stat()), "wrong inherited verification peer descriptor")
    matches = []
    for line in Path(f"/proc/{peer[1]}/fdinfo/{fd}").read_text().splitlines():
        fields = line.split()
        if len(fields) == 9 and fields[:1] == ["lock:"] and fields[2:5] == ["FLOCK", "ADVISORY", "WRITE"] and fields[7:] == ["0", "EOF"]:
            dev = fields[6].split(":")
            if len(dev) == 3 and (int(dev[0],16), int(dev[1],16), int(dev[2])) == (os.major(info.st_dev), os.minor(info.st_dev), info.st_ino):
                matches.append(fields)
    require(len(matches) == 1 and identity(peer[1]) == peer and os.path.samestat(info, inherited.stat())
            and os.path.samestat(info, path.lstat()), "verification peer does not hold the existing common lease")
    return [info.st_dev, info.st_ino]


def require_exact_eight_peer(approval, request, engine):
    """Exact-eight adapter authority is the active, durable common operation."""
    root = admission.state_directory()
    row = read(root)
    require(row is not None and row["status"] == "active" and row["mode"] == "parallel"
            and row["owner"] == approval["handoff"] and identity(row["owner"][1]) == row["owner"]
            and row["checkout"] == approval["checkout"] and ancestor(row["owner"], engine[1])
            and {key: row["binding"][key] for key in ("head", "tree")} == request["source"],
            "exact-eight adapter common lease owner/source differs")
    op = row["operation"]
    require(op is not None and op["kind"] == "parallel" and op["phase"] == "launch-intent"
            and op.get("profile") == admission.EXACT_EIGHT and op.get("engine_pin") == admission.eight_pin()
            and op.get("launch") == engine and approval.get("lease_binding") == {"lease": row["lease"], "operation": op["id"]},
            "exact-eight adapter common lease operation/launch differs")
    lock_identity = held_peer_fd(root, engine, approval["fd"])
    require(read(root) == row and identity(row["owner"][1]) == row["owner"], "exact-eight common lease changed during peer proof")
    return lock_identity


def tagged(operation, owners=()):
    marker = f"{TAG}={operation}".encode()
    for proc in Path("/proc").iterdir():
        if not proc.name.isdecimal():
            continue
        pid = int(proc.name)
        try:
            if identity(pid) is not None and marker in (proc / "environ").read_bytes().split(b"\0"):
                yield pid
        except (FileNotFoundError, ProcessLookupError):
            continue
        except PermissionError as error:
            # The operation's known identity/ancestry is not optional proof.
            # Other unrelated unreadable process environments are not evidence
            # of absence; live-child proof or reviewed recovery is separate.
            if any(pid == owner[1] or ancestor(owner, pid) for owner in owners if owner is not None):
                raise admission.AdmissionError("known operation process is unreadable") from error


def child_pids():
    return [int(value) for value in Path("/proc/thread-self/children").read_text().split()]


def surviving_children():
    """The dedicated lease owner is a subreaper; reap only our exited children."""
    # Reaping one exiting parent can expose a previously unseen adopted
    # child. A single snapshot is insufficient. Return as soon as any live
    # child is seen, or require a fresh empty snapshot after reaping.
    for _ in range(64):
        pids = child_pids()
        if not pids:
            return []
        survivors = []
        for pid in pids:
            try:
                if os.waitpid(pid, os.WNOHANG)[0] == 0:
                    survivors.append(pid)
            except ChildProcessError as error:
                raise admission.AdmissionError("verification child identity changed during reconciliation") from error
        if survivors:
            return survivors
    raise admission.AdmissionError("verification child reconciliation did not stabilize")


@contextmanager
def supervise_children():
    """Catch descendants even if they drop inherited descriptors or env tags."""
    require(not child_pids(), "full verification requires a dedicated command supervisor")
    libc = ctypes.CDLL(None, use_errno=True)
    old = ctypes.c_int()
    require(libc.prctl(37, ctypes.byref(old), 0, 0, 0) == 0 and
            libc.prctl(36, 1, 0, 0, 0) == 0, "Linux child supervision unavailable")
    try:
        yield
    finally:
        require(libc.prctl(36, old.value, 0, 0, 0) == 0, "cannot restore child supervision state")


class Lease:
    def __init__(self, root, fd, row):
        self.root, self.fd, self.row = root, fd, row
        self.success_expected = False
        self._pending_parallel_launch = None

    def expect_success(self):
        row = self.load()
        require(row["operation"] is None or row["operation"].get("launch_disposition") is None,
                "unsubmitted verification cannot produce a success receipt")
        self.success_expected = True

    def load(self):
        row = read(self.root)
        require(row is not None and row["lease"] == self.row["lease"] and row["owner"] == self.row["owner"],
                "full-verification lease journal changed")
        self.row = row
        return row

    def begin(self, kind, *, execution=None, port=None, profile=None, engine_pin=None, operation_id=None):
        row = self.load()
        require(row["status"] == "active" and (row["operation"] is None or row["operation"]["phase"] == "clean"),
                "previous full-verification operation is unresolved")
        require(operation_id is None or kind == "parallel" and identifier(operation_id), "invalid planned parallel operation")
        op = dict(id=operation_id or uuid4().hex, kind=kind, phase="launch-intent", launch=None, processes_drained=False)
        require(profile is None or kind == "parallel" and profile == admission.EXACT_EIGHT
                and engine_pin == admission.eight_pin(), "unsupported common lease profile")
        if kind == "parallel" and engine_pin is not None:
            op.update(profile=profile, engine_pin=local_verification.reviewed_pin(engine_pin))
        if kind == "disposable":
            op.update(execution=execution, name="newyou-test-" + execution, port=port, container=None, wrapper=None)
        row["operation"] = op
        save(self.root, row)
        self._pending_parallel_launch = op["id"] if kind == "parallel" else None
        return op

    def parallel_launch_attempted(self, operation_id):
        """One-shot local boundary immediately before invoking Popen."""
        require(self._pending_parallel_launch == operation_id, "parallel launch was not prepared or already attempted")
        self._pending_parallel_launch = None

    def record_launch(self, pid):
        """Bind the actual spawned ordinary/parallel PID and birth when observable.

        Intent already exists before Popen. An exited-before-observation or
        interrupted launch remains unknown, never proof of absence.
        Disposable wrapper claims bind its own exact identity instead; do not
        race its journal transitions with a second writer.
        """
        row = self.load()
        op = row["operation"]
        require(op is not None and op["kind"] != "disposable" and op["phase"] == "launch-intent"
                and op["launch"] is None, "invalid verification launch binding")
        self._pending_parallel_launch = None
        launch = identity(pid)
        if launch is not None:
            require(valid_identity(launch) and launch[1] == pid and launch[0] == row["owner"][0],
                    "invalid verification launch identity")
            op["launch"] = launch
            save(self.root, row)

    def planned_parallel_environment(self, operation_id):
        """Prepare child environment before writing durable engine launch intent."""
        row = self.load()
        require(identifier(operation_id) and row["status"] == "active" and row["mode"] == "parallel"
                and row["owner"] == identity(os.getpid())
                and (row["operation"] is None or row["operation"]["phase"] == "clean"),
                "invalid planned parallel operation environment")
        env = dict(os.environ)
        for key in (FD, LEASE, EXEC):
            env.pop(key, None)
        env[TAG] = operation_id
        return env

    def parallel_not_started(self, operation_id):
        """Certify a latched cancellation before Popen, by the live owner only.

        The caller uses this only on the explicitly uncalled launch branch.
        Neither launch exception, unknown owner, recovery nor an empty later
        process scan can turn an attempted launch into this disposition.
        """
        held_fd(self.root, self.fd)
        row = self.load()
        op = row.get("operation")
        require(self._pending_parallel_launch == operation_id and row["status"] == "active" and row["mode"] == "parallel"
                and row["owner"] == identity(os.getpid()) and op is not None
                and op["id"] == operation_id and op["kind"] == "parallel"
                and op["phase"] == "launch-intent" and op["launch"] is None
                and not surviving_children() and not list(tagged(operation_id, (row["owner"],))),
                "parallel not-submitted disposition lacks live-owner no-launch proof")
        op.update(phase="clean", launch_disposition="not-submitted", processes_drained=True)
        # The still-held OFD remains the exclusion boundary. Persist both
        # clean dispositions atomically so a crash before context finish
        # cannot strand an affirmatively unsubmitted operation.
        row["status"] = "clean"
        save(self.root, row)
        self._pending_parallel_launch = None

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

    def complete(self, *, disposable=False, exit_code=0):
        require(type(exit_code) is int and exit_code == 0, "failed or interrupted command requires reconciliation")
        require(not surviving_children(), "owned verification descendants remain")
        row = self.load()
        op = row["operation"]
        require(op is not None and op.get("launch_disposition") is None,
                "unsubmitted or missing verification operation cannot complete successfully")
        require(op.get("launch") is None or identity(op["launch"][1]) != op["launch"],
                "owned launch remains live")
        if disposable:
            require(op["kind"] == "disposable" and op["phase"] == "clean", "disposable cleanup not proven in full lease")
            require(not list(tagged(op["id"], (row["owner"], op.get("wrapper")))), "owned disposable subprocess still remains")
        else:
            require(op["kind"] != "disposable", "disposable cleanup requires wrapper evidence")
            require(not list(tagged(op["id"], (row["owner"], op.get("wrapper")))), "owned verification subprocess still remains")
            op["phase"] = "clean"
        save(self.root, row)

    def finish(self):
        row = self.load()
        op = row["operation"]
        def revoke_unsubmitted():
            # This should be unreachable after an affirmatively uncalled
            # launch. If final readback discovers unexpected residue or is
            # uncertain, do not let the earlier clean disposition survive.
            if op is not None and op.get("launch_disposition") == "not-submitted":
                op.pop("launch_disposition")
                op.update(phase="launch-intent", processes_drained=False)
                row["status"] = "quarantined"

        try:
            drained = not surviving_children() and (op is None or (
                (op.get("launch") is None or identity(op["launch"][1]) != op["launch"])
                and not list(tagged(op["id"], (row["owner"], op.get("wrapper"), op.get("launch"))))))
        except (OSError, ValueError):
            if op is not None and op.get("launch_disposition") == "not-submitted":
                revoke_unsubmitted()
                save(self.root, row)
            raise
        if not drained:
            revoke_unsubmitted()
        if op is not None:
            # Only the still-live dedicated supervisor may record authoritative
            # descendant drain. A dead owner's later empty tag scan cannot.
            op["processes_drained"] = drained
        clean = drained and (op is None or op["phase"] == "clean")
        require(not self.success_expected or op is None or op.get("launch_disposition") is None,
                "unsubmitted verification cannot produce a success receipt")
        row["status"] = "clean" if clean else "quarantined"
        save(self.root, row)
        return clean


@contextmanager
def acquire(mode, binding=None, checkout=None):
    require(mode in MODES, "invalid full-verification mode")
    root = admission.state_directory()
    precheck_journal(root)
    with admission.exclusive() as fd, supervise_children():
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
            clean = lease.finish()
            require(not lease.success_expected or clean, "verification cleanup remains quarantined; no success receipt")


def require_ordinary_shared(checkout):
    """The reviewed legacy shared TEST path execs the requested command.

    Managed slot mode has a separate authoritative supervision/release
    contract, and nesting may reuse someone else's retained job. Until a
    consumer binds that receipt, do not admit managed or alternate-config
    shared work into this full-verification lease.
    """
    require(not any(key.startswith("DEVCORE_SLOT_") for key in os.environ),
            "managed nested shared TEST is not a full-verification backend; select disposable or ordinary TEST")
    config = checkout / ".devcore/project.conf"
    supplied = os.environ.get("DEVCORE_PROJECT_CONF", "")
    if supplied:
        chosen = Path(supplied)
        if not chosen.is_absolute():
            chosen = checkout / chosen
        require(chosen.resolve(strict=True) == config and not chosen.is_symlink(),
                "alternate shared TEST project configuration is unsupported for full verification")
    info = config.lstat()
    require(stat.S_ISREG(info.st_mode) and config.resolve() == config and info.st_uid == os.getuid(),
            "ordinary shared TEST project configuration is unavailable")
    for line in config.read_text().splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        key, value = stripped.split("=", 1)
        require(key.strip() != "SLOT_POOL" or not value.strip(),
                "managed shared TEST is not a full-verification backend; select disposable or ordinary TEST")



def guarded_shared_command(argv):
    """Run the same backend only after checking the actual Mise environment."""
    expected = ["mise", "exec", "--", "devcore-project", "run", "test", "--", "mix"]
    if argv[:len(expected)] != expected:
        return argv
    return [*argv[:3], "python3", "-m", "tools.full_verification_lease", "ordinary-shared", "--", *argv[3:]]


def ordinary_shared(argv):
    require(argv[:5] == ["devcore-project", "run", "test", "--", "mix"] and len(argv) > 5,
            "unsupported ordinary shared TEST command")
    # This internal helper is not a new standalone shared entrypoint.
    # It must still hold the same live parent's actual descriptor/operation.
    root = admission.state_directory()
    try:
        fd = int(os.environ[FD])
        held_fd(root, fd)
        row = read(root)
        op = row.get("operation") if row is not None else None
        require(fd >= 3 and row is not None and row["status"] == "active"
                and row["mode"] in ("serial", "parallel") and row["lease"] == os.environ[LEASE]
                and row["checkout"] == str(Path.cwd().resolve())
                and op is not None and op["kind"] in ("shared", "focused")
                and op["phase"] == "launch-intent" and op["id"] == os.environ[TAG]
                and ancestor(row["owner"], os.getpid()), "ordinary shared command has no live full-verification lease")
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise admission.AdmissionError("ordinary shared command has no live full-verification lease") from error
    # This process is already inside Mise's environment. Reject its actual
    # effective overrides immediately before exec, without a shell reparse.
    require_ordinary_shared(Path.cwd().resolve())
    # Reuse the existing pinned release/path/digest/capability contract in
    # the actual Mise environment. Do not search PATH again after validation.
    try:
        checked = local_verification.select_executable().path
        approved = Path(checked)
        require(approved.is_absolute() and approved.resolve(strict=True) == approved,
                "reviewed user-local DevCore executable changed")
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        raise admission.AdmissionError("reviewed DevCore executable is missing, shadowed or incompatible") from error
    os.environ.pop(FD, None)
    os.environ.pop(LEASE, None)
    os.execv(str(approved), [str(approved), *argv[1:]])


def targeted_test(args):
    """An explicit relative test file, with a small known option grammar."""
    files = 0
    i = 0
    while i < len(args):
        value = args[i]
        if re.fullmatch(r"test/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+_test\.exs(?::[1-9][0-9]*)*", value):
            if ".." in Path(value.split(":", 1)[0]).parts:
                return False
            files += 1
        elif value in ("--seed", "--timeout", "--max-cases"):
            i += 1
            if i >= len(args) or not re.fullmatch(r"[0-9]+", args[i]):
                return False
        elif value not in ("--trace", "--warnings-as-errors"):
            return False
        i += 1
    return files > 0


def broad_tasks(argv):
    """Classify actual task boundaries; ambiguous test scopes are coordinated."""
    if not argv or argv[0] != "mix" or len(argv) < 2:
        return False
    if argv[1] == "test":
        return not targeted_test(argv[2:])
    # Mix do accepts option-leading/umbrella task syntax, and its grammar
    # can reinterpret apparent argument boundaries. Treat every compound
    # invocation as coordinated; only explicit single-task focus is exempt.
    return argv[1] in {"do", "check", "check.deep"}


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
    require_disposable_port(port)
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
    require_disposable_port(op.get("port"))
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
    require_disposable_port(port)
    require(broad_tasks(argv), "only documented broad disposable tasks require a direct full lease")
    execution = handoff or uuid4().hex
    with acquire("direct-disposable") as lease:
        local_verification.select_executable()  # same installed pin / legacy barrier before full work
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
        if child.returncode == 0 and not cancelled:
            lease.complete(disposable=True, exit_code=0)
            lease.expect_success()
        if cancelled:
            return 130
        return child.returncode if child.returncode >= 0 else 128 - child.returncode


def canonical_run_record(run):
    """Strict read-only reviewed registry parser, including historical stock rows."""
    info = run.lstat()
    require(re.fullmatch(r"run-[0-9a-f]{32}", run.name) is not None
            and stat.S_ISDIR(info.st_mode) and run.resolve() == run
            and info.st_uid == os.getuid() and info.st_mode & 0o077 == 0,
            "unsafe DevCore run record")
    path = run / "state.json"
    metadata = strict_stat(path)
    if metadata is None:
        # Stock creates the private directory before its first atomic record.
        # No DB request can occur before that record. Empty prepublication
        # directories are not evidence of a particular matching generation.
        require(not list(run.iterdir()), "unknown DevCore run record")
        return None
    require(private_file(metadata), "unsafe DevCore run metadata")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "r") as stream:
        require(os.path.samestat(metadata, os.fstat(stream.fileno())), "DevCore metadata changed")
        state = json.load(stream, object_pairs_hook=unique)
    require(isinstance(state, dict), "invalid canonical DevCore run metadata")
    generation, owner, checkout, source, allocations = (state.get(key) for key in
        ("generation", "owner", "checkout", "source", "allocations"))
    require(identifier(generation) and run.name == "run-" + generation
            and valid_identity(owner)
            and isinstance(checkout, str) and Path(checkout).is_absolute() and str(Path(checkout)) == checkout
            and isinstance(source, dict) and set(source) == {"head", "tree"}
            and all(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{40}", value) for value in source.values())
            and state.get("cleanup") == "clean" and state.get("state") in ("completed", "failed", "cancelled", "incomplete")
            and identity(owner[1]) != owner and isinstance(allocations, list),
            "canonical DevCore verification must be reconciled before lease recovery")
    profile = state.get("profile")
    require(profile in (None, admission.EXACT_EIGHT), "unreviewed canonical profile")
    exact = profile == admission.EXACT_EIGHT
    require(len(allocations) in ((0, 8) if exact else (0, 1, 2, 4)), "invalid canonical allocation count")
    if exact:
        require(state["state"] != "completed" or (len(allocations) == 8
                and all(isinstance(a, dict) and isinstance(a.get("id"), str)
                        and re.fullmatch(r"[0-9a-f]{64}",a["id"]) and a.get("creation") == "absent" for a in allocations)),
                "completed exact-eight generation lacks complete terminal allocation identities")
        require(type(state.get("seed")) is int and 0 <= state["seed"] <= 1_000_000
                and type(state.get("deep")) is bool and state.get("schedulers") == 2
                and (not allocations or [a.get("port") for a in allocations if isinstance(a, dict)] == list(admission.EIGHT_PORTS)),
                "invalid exact-eight registry profile")
    pool = set(admission.EIGHT_PORTS) if exact else STOCK_PARALLEL_PORTS
    ports, labels, ids = set(), set(), set()
    for allocation in allocations:
        require(isinstance(allocation, dict), "invalid canonical allocation")
        port, aid, name, cid = (allocation.get(key) for key in ("port", "identity", "name", "id"))
        require("id" in allocation and type(port) is int and port in pool and port not in ports
                and identifier(aid) and aid not in labels and name == f"dc-verify-{generation}-{port}"
                and (cid is None or (isinstance(cid, str) and re.fullmatch(r"[0-9a-f]{64}", cid) and cid not in ids))
                and ((not exact and "creation" not in allocation) or allocation.get("creation") in ("absent", "not-submitted"))
                and (allocation.get("creation") != "not-submitted" or cid is None),
                "unsupported, malformed or duplicate canonical allocation")
        ports.add(port)
        labels.add(aid)
        if cid is not None:
            ids.add(cid)
    return state


def canonical_registry_clean(lease_row):
    # Exact generation provenance must survive a failed launch. A same-head
    # historical run is not evidence of this operation, even after reboot.
    launch = lease_row["operation"].get("launch")
    require(valid_identity(launch),
            "canonical launch identity unavailable; cannot establish exact generation ownership")
    root = admission.state_directory().parent / "devcore-verification-v1"
    info = strict_stat(root)
    require(info is not None and stat.S_ISDIR(info.st_mode) and root.resolve() == root
            and info.st_uid == os.getuid() and info.st_mode & 0o077 == 0,
            "missing or unsafe canonical DevCore registry")
    runs = sorted(path for path in root.iterdir() if path.name.startswith("run-"))
    source = {key: lease_row["binding"][key] for key in ("head", "tree")}
    matched = []
    for run in runs:
        state = canonical_run_record(run)
        if state is None:
            continue
        same_source = state["checkout"] == lease_row["checkout"] and state["source"] == source
        # Pinned stock verify execs its engine in the launcher PID. Its
        # recorded exact boot/PID/birth must bind this generation and source.
        if state["owner"] == launch:
            require(same_source, "canonical launch owner binds a different candidate")
            matched.append((run, state))
    # A missing/ambiguous registry row is not permission to clear unknown work.
    require(len(matched) == 1, "exact canonical DevCore generation is missing or ambiguous")
    run, state = matched[0]
    op = lease_row["operation"]
    require(state.get("profile") == op.get("profile"), "canonical registry profile differs from durable launch")
    if op.get("profile") == admission.EXACT_EIGHT:
        require(op.get("engine_pin") in admission.reviewed_eight_pins(), "unreviewed exact-eight recovery pin")
        admission.require_clean_cache_publication()
        require(strict_stat(run / "work") is None and not any(path.name.endswith(".admin") for path in run.iterdir()),
                "exact-eight recovery private workspace/admin residue remains")
    generation = state["generation"]
    # Old clean historical rows may omit the creation field. They are not
    # accepted as the selected current generation's physical drain proof.
    require(all(a.get("creation") in ("absent", "not-submitted") for a in state["allocations"]),
            "unresolved canonical allocation")
    # Validate the entire registry before making any Docker/socket query, and
    # never probe a port outside its validated reviewed allocation pool.
    for allocation in state["allocations"]:
        port, aid, name, cid = (allocation[key] for key in ("port", "identity", "name", "id"))
        require((cid is None or docker_absent("id=" + cid)) and docker_absent("name=^/" + name + "$")
                and docker_absent("label=io.devcore.verify.allocation=" + aid), "canonical allocation still present")
        with socket.socket() as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            probe.bind(("127.0.0.1", port))
            probe.listen(1)
    require(docker_absent("label=io.devcore.verify.generation=" + generation), "canonical generation still present")
    require(canonical_run_record(run) == state
            and sorted(path for path in root.iterdir() if path.name.startswith("run-")) == runs,
            "canonical registry changed during recovery")


def require_process_drain(row, op):
    # Same-boot unknown descendants may have dropped both their markers and
    # OFD before the supervisor died. Neither a DB inventory nor an evidence
    # string reconstructs that process ancestry. A distinct boot rules out
    # that process population; a durable live-owner drain is the other path.
    require(op.get("processes_drained") is True or boot_identity() != row["owner"][0],
            f'{op["kind"]} launch lacks authoritative same-boot process drain proof')


def recover(expected, *, reviewed_drained, evidence_ref):
    """Explicit absence-only recovery after separate operator reconciliation.

    No Docker removal, shared DB operation or process signal. A zero current
    inventory alone does not prove an interrupted Docker create cannot arrive.
    """
    require(reviewed_drained == expected and identifier(expected) and isinstance(evidence_ref, str)
            and 1 <= len(evidence_ref.strip()) <= 500 and "\n" not in evidence_ref,
            "exact reviewed drained lease and evidence reference required")
    root = admission.state_directory()
    previous = precheck_journal(root)
    require(previous is not None and previous["lease"] == expected and previous["status"] != "clean",
            "lease is missing or no longer the reviewed lease")
    with admission.exclusive():
        row = read(root)
        require(row is not None and row["lease"] == expected and row["status"] != "clean"
                and identity(row["owner"][1]) != row["owner"], "lease is active, missing or no longer the reviewed lease")
        op = row["operation"]
        if op is not None:
            require(not list(tagged(op["id"], (row["owner"], op.get("wrapper"), op.get("launch"))))
                    and (op.get("launch") is None or identity(op["launch"][1]) != op["launch"]),
                    "owned verification operation remains live")
            require_process_drain(row, op)
            if op["kind"] == "disposable":
                require(op.get("wrapper") is None or identity(op["wrapper"][1]) != op["wrapper"], "wrapper remains live")
                prove_absent(op)
            elif op["kind"] == "parallel":
                # Canonical registry cleanup alone does not prove markerless
                # descendants after a same-boot supervisor/engine death.
                # Recovery is not a new exact request. Inspect the actual
                # reviewed executable (including its expanded-format help
                # when applicable), then require the original recorded pin.
                # A version change is not authority to recover an old launch.
                selection = local_verification.select_executable()
                require(op.get("engine_pin") is None or selection.pin == op["engine_pin"],
                        "installed DevCore differs from the recorded recovery launcher pin")
                canonical_registry_clean(row)
            # The reviewed assertion also attests to underlying backend drain;
            # never claim custody of shared TEST or synthesize a DevCore receipt.
            op["phase"] = "clean"
        row["status"] = "clean"
        row["recovered"] = {"reviewed_drained": expected, "evidence": evidence_ref}
        save(root, row)


def main(argv):
    try:
        if argv[0] == "ordinary-shared" and len(argv) > 2 and argv[1] == "--":
            ordinary_shared(argv[2:])
            return 0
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
