"""Admission policy for NewYou's canonical opt-in parallel handoff."""

from collections import defaultdict, deque
from contextlib import contextmanager
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import pwd
import re
import subprocess
from socket import gethostname
import stat
import time

MIB = 1024 ** 2
MIN_AVAILABLE = 7 * 1024 ** 3
MAX_SWAP_OUT = 16 * MIB
WINDOW_SECONDS = 120
SAMPLE_SECONDS = 5
# A long focused stage must not leave most of the last measured window stale.
MAX_PRELAUNCH_WINDOW_AGE_SECONDS = WINDOW_SECONDS // 2
ADMISSION_WAIT_SECONDS = 1
MAX_MEMORY_SPREAD = 1536 * MIB
MAX_WORKLOAD_SPREAD = 512 * MIB
MAX_INTERACTIVE_SPREAD = 1024 * MIB
PSI_LIMITS = {"cpu": ("some", 1.0), "memory": ("full", 0.10), "io": ("full", 0.50)}

# Historical expanded-format release: ordinary execution and recorded exact
# recovery only, never a new exact-eight launch under the successor policy.
EIGHT_PREVIOUS_VERSION = "1.4.0"
EIGHT_PREVIOUS_RELEASE = "da319b73fb19bb43d2b70e63ff35fda7795f1a07"
EIGHT_PREVIOUS_SHA256 = "0b9c7971fa488032dfecaf9de2c3a63dc89f4d3b802019b5fadaa98a5e5dc3b8"
# Explicit exact-eight qualification only. Independently verified published
# WELL-570 v1.4.1 tag, source, executable and manifest bind this release.
# Installation and activation remain separately governed; the pinned bytes,
# not a mutable tag/latest URL, are the runtime identity.
EIGHT_VERSION = "1.4.1"
EIGHT_RELEASE = "2b2883049279d913c38e6e7d1bbfe0d138b80b54"
EIGHT_SHA256 = "ec3f58c2653a1a43ec5f11ef9fa993510c4d67f03c06256e65ab3efd9b78ba4e"
EXACT_EIGHT = "exact-eight"
EIGHT_PORTS = (55680, 55681, 55682, 55683, 55684, 55685, 55686, 55687)
EIGHT_MIN_AVAILABLE = 19 * 1024 ** 3
EIGHT_MIN_DISK = 15 * 1024 ** 3
EIGHT_WITNESS_WAIT_SECONDS = 20
PROTECTED_PORTS = frozenset((5432, 55432, 55433, 55438, *range(4220, 4241)))
ALLOCATION = re.compile(r"[0-9a-f]{32}")


def eight_pin():
    """The single approved pin for a new exact-eight request."""
    return dict(version=EIGHT_VERSION, release=EIGHT_RELEASE, sha256=EIGHT_SHA256)


def previous_eight_pin():
    return dict(version=EIGHT_PREVIOUS_VERSION, release=EIGHT_PREVIOUS_RELEASE, sha256=EIGHT_PREVIOUS_SHA256)


def reviewed_eight_pins():
    """Expanded-format pins for ordinary execution and historical recovery."""
    return (previous_eight_pin(), eight_pin())


def eight_profile():
    return dict(name=EXACT_EIGHT, workers=8, schedulers=2, ports=list(EIGHT_PORTS))


class AdmissionError(ValueError):
    """The workstation cannot start an opt-in run."""


def state_directory():
    home = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    return home / ".local/state/newyou-verification-v1"


@contextmanager
def exclusive():
    root = state_directory()
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = root.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or root.resolve() != root:
        raise AdmissionError("NewYou parallel lock directory must be private and user-owned")
    fd = os.open(root / "parallel.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_nlink != 1:
            raise AdmissionError("NewYou parallel lock must be a private, user-owned file")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise AdmissionError("another NewYou parallel handoff is active") from exc
        os.ftruncate(fd, 0)
        yield fd
    finally:
        # DevCore inherits the descriptor, so a dead handoff does not unlock a live engine.
        os.close(fd)


def workload_pss(proc):
    groups = defaultdict(int)
    for pid in proc.glob("[0-9]*"):
        try:
            comm = (pid / "comm").read_text().strip()
            if comm == "beam.smp":
                group = "BEAM"
            elif re.search(r"chrome|chromium", comm):
                group = "browser"
            elif re.search(r"codex|claude|t3code|cursor|code", comm):
                group = "agent"
            else:
                continue
            match = re.search(r"(?m)^Pss:[ \t]+(\d+) kB$", (pid / "smaps_rollup").read_text())
            if match:
                groups[group] += int(match[1]) * 1024
        except OSError:
            # Short-lived or other-user processes may not have readable rollups.
            continue
    return {group: groups[group] for group in ("BEAM", "browser", "agent")}


def cgroup_headroom(proc):
    """Limit host headroom by each visible cgroup v2 memory boundary."""
    membership = next((line[3:] for line in (proc / "self/cgroup").read_text().splitlines()
                       if line.startswith("0::")), None)
    path = Path(membership or "")
    if not path.is_absolute() or ".." in path.parts:
        raise AdmissionError("effective cgroup v2 membership is unavailable")
    for line in (proc / "self/mountinfo").read_text().splitlines():
        fields, _, filesystem = line.partition(" - ")
        if filesystem.startswith("cgroup2 ") and fields.split()[3] == "/":
            mount = Path(re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), fields.split()[4]))
            leaf = mount / path.relative_to("/")
            if leaf.is_dir():
                break
    else:
        raise AdmissionError("effective cgroup v2 hierarchy is unavailable")

    headroom = None
    for group in (leaf, *leaf.parents):
        if group == mount:
            break  # The v2 root has no memory controller limits.
        limits = []
        for name in ("memory.max", "memory.high"):
            try:
                value = (group / name).read_text().strip()
            except FileNotFoundError:
                continue  # A level without a memory controller inherits ancestor limits.
            if value != "max":
                limits.append(int(value))
        if limits:
            available = max(0, min(limits) - int((group / "memory.current").read_text()))
            headroom = available if headroom is None else min(available, headroom)
    return headroom


def sample(proc=Path("/proc")):
    mem = re.search(r"(?m)^MemAvailable:[ \t]+(\d+) kB$", (proc / "meminfo").read_text())
    swap = re.search(r"(?m)^pswpout (\d+)$", (proc / "vmstat").read_text())
    if not mem or not swap:
        raise AdmissionError("Linux memory or swap telemetry is unavailable")
    pressure = {}
    for resource, (scope, _) in PSI_LIMITS.items():
        line = re.search(rf"(?m)^{scope} avg10=([\d.]+).* total=(\d+)$",
                         (proc / "pressure" / resource).read_text())
        if not line:
            raise AdmissionError(f"Linux {resource} PSI is unavailable")
        pressure[resource] = (float(line[1]), int(line[2]))
    host_available = int(mem[1]) * 1024
    cgroup_available = cgroup_headroom(proc)
    available = host_available if cgroup_available is None else min(host_available, cgroup_available)
    return dict(available_bytes=available, host_available_bytes=host_available,
                cgroup_available_bytes=cgroup_available, swap_out_bytes=int(swap[1]) * os.sysconf("SC_PAGE_SIZE"),
                pressure=pressure, pss=workload_pss(proc), at=time.monotonic())


def check_resources(first, current):
    if current["available_bytes"] < MIN_AVAILABLE:
        raise AdmissionError(f'parallel verification deferred: {current["available_bytes"] / MIB:.0f} MiB available; need 7168 MiB')
    delta = current["swap_out_bytes"] - first["swap_out_bytes"]
    if not 0 <= delta <= MAX_SWAP_OUT:
        raise AdmissionError(f"parallel verification deferred: {delta / MIB:.2f} MiB host swap-out; limit 16 MiB")


def is_kubuntu_host():
    """Use the kernel hostname for the initial Kubuntu-only rollout."""
    return gethostname() == "jc-kubuntu"


def workload_limit(group):
    if is_kubuntu_host() and group in ("agent", "browser"):
        return MAX_INTERACTIVE_SPREAD
    return MAX_WORKLOAD_SPREAD


def check_window(samples):
    first, last = samples[0], samples[-1]
    if last["at"] - first["at"] < WINDOW_SECONDS:
        raise AdmissionError("parallel preflight did not observe 120 seconds")
    increments = deque(maxlen=3)
    previous = first
    for current in samples:
        check_resources(first, current)
        delta = current["swap_out_bytes"] - previous["swap_out_bytes"]
        if delta < 0:
            raise AdmissionError("parallel swap counter moved backwards")
        increments.append(delta)
        if len(increments) == 3 and all(increments):
            raise AdmissionError("parallel verification deferred: sustained host swap-out")
        previous = current
    available = [row["available_bytes"] for row in samples]
    if max(available) - min(available) > MAX_MEMORY_SPREAD:
        raise AdmissionError("parallel verification deferred: available memory changed during preflight")
    for group in first["pss"]:
        values = [row["pss"][group] for row in samples]
        if max(values) - min(values) > workload_limit(group):
            raise AdmissionError(f"parallel verification deferred: {group} memory changed during preflight")
    middle = samples[len(samples) // 2]
    for resource, (_, limit) in PSI_LIMITS.items():
        early = (middle["pressure"][resource][1] - first["pressure"][resource][1]) / (middle["at"] - first["at"])
        late = (last["pressure"][resource][1] - middle["pressure"][resource][1]) / (last["at"] - middle["at"])
        if min(early, late) < 0 or abs(early - late) / 10000 > limit:
            raise AdmissionError(f"parallel verification deferred: {resource} PSI changed during preflight")


def observe(samples):
    samples.append(sample())
    started = samples[0]["at"]
    for offset in range(SAMPLE_SECONDS, WINDOW_SECONDS + 1, SAMPLE_SECONDS):
        time.sleep(max(0, started + offset - time.monotonic()))
        samples.append(sample())
    check_window(samples)


def check_change(first, last, current):
    check_resources(first, current)
    if current["swap_out_bytes"] != last["swap_out_bytes"]:
        raise AdmissionError("parallel verification deferred: host swapped out after preflight")
    if abs(current["available_bytes"] - last["available_bytes"]) > MIB * 1024:
        raise AdmissionError("parallel verification deferred: available memory changed after preflight")
    for group, before in last["pss"].items():
        if abs(current["pss"][group] - before) > workload_limit(group):
            raise AdmissionError(f"parallel verification deferred: {group} memory changed after preflight")
    for resource, (_, limit) in PSI_LIMITS.items():
        if abs(current["pressure"][resource][0] - last["pressure"][resource][0]) > limit:
            raise AdmissionError(f"parallel verification deferred: {resource} PSI changed after preflight")


def preflight_age(samples):
    if not samples:
        raise AdmissionError("parallel preflight has no samples")
    age = time.monotonic() - samples[-1]["at"]
    if age < 0:
        raise AdmissionError("parallel preflight clock moved backwards")
    return age


def recheck(samples, *, original_first=None):
    current = sample()
    try:
        check_change(samples[0], samples[-1], current)
        if original_first is not None:
            check_resources(original_first, current)
    except AdmissionError as exc:
        # sample() contains aggregate, bounded resource counters only. Preserve
        # this exact failed comparison without resampling or changing the guard.
        exc.rejected_sample = current
        raise
    return current


def check_execution_start(first, immediate, current):
    if not 0 <= current["at"] - immediate["at"] <= SAMPLE_SECONDS:
        raise AdmissionError("parallel preflight expired before preparation")
    check_change(first, immediate, current)


def process_stat(pid):
    return Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()


def process_identity(pid):
    boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    return [boot, pid, process_stat(pid)[19]]


def owned_process_identity(pid, *, boot=None):
    """Same-UID, boot- and birth-bound non-zombie identity."""
    path = Path(f"/proc/{pid}")
    try:
        if path.stat().st_uid != os.getuid():
            return None
        fields = process_stat(pid)
        if fields[0] != "Z":
            return [boot or Path("/proc/sys/kernel/random/boot_id").read_text().strip(), pid, fields[19]]
    except (FileNotFoundError, ProcessLookupError):
        pass
    return None


def exact_process_identity(value):
    if (type(value) is not list or len(value) != 3
            or not isinstance(value[0], str) or not re.fullmatch(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", value[0])
            or type(value[1]) is not int or value[1] <= 0
            or not isinstance(value[2], str) or not value[2].isdecimal()):
        raise AdmissionError("invalid exact process identity")
    return value


def process_is_alive(identity):
    boot, pid, _birth = exact_process_identity(identity)
    return boot == Path("/proc/sys/kernel/random/boot_id").read_text().strip() and owned_process_identity(pid) == identity


def owned_descendants(owner):
    """Observe descendants by exact parentage; retain no foreign argv/environment."""
    owner = exact_process_identity(owner)
    if not process_is_alive(owner):
        return []
    parentage = {}
    for entry in Path("/proc").glob("[0-9]*"):
        if not entry.name.isdecimal():
            continue
        pid = int(entry.name)
        identity = owned_process_identity(pid, boot=owner[0])
        if identity is None:
            continue
        try:
            fields = process_stat(pid)
            if identity[2] == fields[19]:
                parentage[pid] = (int(fields[1]), identity)
        except (FileNotFoundError, ProcessLookupError):
            continue
    parents, seen = {owner[1]}, {owner[1]}
    children = []
    while parents:
        current = {pid for pid, (parent, _) in parentage.items() if parent in parents and pid not in seen}
        children.extend(parentage[pid][1] for pid in sorted(current))
        seen.update(current)
        parents = current
    return children


def tagged_processes(generation):
    """Check the exact engine generation tag only; never retain process environment."""
    if not ALLOCATION.fullmatch(generation):
        raise AdmissionError("invalid generation for physical process readback")
    marker = f"DEVCORE_VERIFY_GENERATION={generation}".encode()
    boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    for entry in Path("/proc").glob("[0-9]*"):
        if not entry.name.isdecimal():
            continue
        pid = int(entry.name)
        identity = owned_process_identity(pid, boot=boot)
        if identity is None:
            continue
        try:
            matched = marker in (entry / "environ").read_bytes().split(b"\0")
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            # Same readable ownership model as the pinned engine. Known
            # descendants are checked independently even without a readable tag.
            continue
        if matched and owned_process_identity(pid, boot=boot) == identity:
            yield identity


def require_clean_cache_publication():
    """An unowned pending cache publication is unresolved, never removed here."""
    cache = registry_directory() / "cache"
    try:
        cache.lstat()
    except FileNotFoundError:
        return
    private_path(cache, directory=True)
    if any(path.name.startswith(".pending-") for path in cache.iterdir()):
        raise AdmissionError("unresolved pending cache publication; no exact-eight receipt or new run")


def valid_lease_binding(value):
    return type(value) is dict and set(value) == {"lease", "operation"} and all(
        isinstance(v, str) and re.fullmatch(r"[0-9a-f]{32}", v) for v in value.values())


def bind_launch(fd, source, seed, deep, first, immediate, *, four_or_two=False,
                exact_workers=None, witness=None, engine_pin=None, checkout=None, preflight=None, lease_binding=None):
    record = dict(fd=fd, handoff=process_identity(os.getpid()), source=source, seed=seed,
                  deep=deep, first=first, immediate=immediate, four_or_two=four_or_two)
    if engine_pin is not None:
        record["engine_pin"] = engine_pin
    if lease_binding is not None:
        if not valid_lease_binding(lease_binding):
            raise AdmissionError("invalid durable common lease binding")
        record["lease_binding"] = lease_binding
    if exact_workers is not None:
        if (type(exact_workers) is not int or exact_workers != 8 or four_or_two or engine_pin != eight_pin()
                or not valid_lease_binding(lease_binding)):
            raise AdmissionError("invalid exact-eight launch selection")
        checkout = Path(checkout)
        if not checkout.is_absolute() or checkout.resolve() != checkout:
            raise AdmissionError("exact-eight checkout path is not canonical")
        record.update(exact_workers=8, eight_witness=str(witness_path(witness)), checkout=str(checkout),
                      preflight=str(preflight_path(Path(preflight))))
    elif witness is not None:
        raise AdmissionError("observation witness requires an explicit exact-eight profile")
    payload = json.dumps(record).encode()
    if os.pwrite(fd, payload, 0) != len(payload):
        raise AdmissionError("could not bind parallel preflight to DevCore")
    os.ftruncate(fd, len(payload))



def request_profile(request):
    """An old request has no profile; an explicit/malformed profile is not old."""
    if "execution_profile" not in request:
        return None
    value = request["execution_profile"]
    if (type(value) is not dict or value != eight_profile()
            or type(value.get("workers")) is not int
            or type(value.get("schedulers")) is not int
            or type(value.get("ports")) is not list
            or any(type(port) is not int for port in value["ports"])):
        raise AdmissionError("unrecognized or malformed exact verification profile")
    return EXACT_EIGHT


def registry_directory():
    return Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() / ".local/state/devcore-verification-v1"


def private_path(path, *, directory=False):
    """Read only canonical, private, locally owned evidence, never a link."""
    info = path.lstat()
    valid_type = stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode) and info.st_nlink == 1
    if not valid_type or path.resolve() != path or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise AdmissionError("verification evidence is not private and owned")
    return info


def private_json(path):
    private_path(path)
    def unique(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise AdmissionError("duplicate field in verification evidence")
        return result
    return json.loads(path.read_text(), object_pairs_hook=unique)


def eight_allocations(record, *, source, generation, seed, deep, creation=None):
    """Exact profile, ordered ports and complete unique allocation identity."""
    if (type(source) is not dict or set(source) != {"head", "tree"}
            or any(not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha) for sha in source.values())
            or record.get("profile") != EXACT_EIGHT or record.get("source") != source
            or record.get("generation") != generation or not ALLOCATION.fullmatch(generation or "")
            or type(record.get("seed")) is not int or record["seed"] != seed
            or type(record.get("deep")) is not bool or record["deep"] is not deep
            or type(record.get("schedulers")) is not int or record["schedulers"] != 2):
        raise AdmissionError("exact-eight candidate, seed, deep or scheduler binding differs")
    rows = record.get("allocations")
    if type(rows) is not list or len(rows) != 8 or any(type(row) is not dict for row in rows):
        raise AdmissionError("exact-eight requires exactly eight allocations")
    if (tuple(row.get("port") for row in rows) != EIGHT_PORTS
            or any(type(row["port"]) is not int or row["port"] in PROTECTED_PORTS
                   or not ALLOCATION.fullmatch(row.get("identity") or "")
                   or row.get("name") != f"dc-verify-{generation}-{row['port']}"
                   for row in rows)
            or len({row["identity"] for row in rows}) != 8):
        raise AdmissionError("exact-eight allocation identities or ports differ")
    if creation is not None:
        if any(row.get("creation") != creation for row in rows):
            raise AdmissionError("exact-eight allocation lifecycle differs")
        if creation == "not-submitted":
            if any(row.get("id") is not None for row in rows):
                raise AdmissionError("exact-eight allocation was prematurely created")
        elif (any(not re.fullmatch(r"[0-9a-f]{64}", row.get("id") or "") for row in rows)
              or len({row["id"] for row in rows}) != 8):
            raise AdmissionError("exact-eight container identities missing or duplicated")
    return rows


def exact_run(request, *, state=None, creation=None):
    if request_profile(request) != EXACT_EIGHT:
        raise AdmissionError("explicit exact-eight request required")
    generation = request["generation"]
    run = registry_directory() / f"run-{generation}"
    evidence = Path(request["evidence"])
    if not ALLOCATION.fullmatch(generation or "") or evidence != run / "evidence":
        raise AdmissionError("unexpected exact-eight evidence directory")
    for path in (registry_directory(), run, evidence):
        private_path(path, directory=True)
    record = private_json(run / "state.json")
    if state is not None and record.get("state") != state:
        raise AdmissionError("unexpected exact-eight execution phase")
    rows = eight_allocations(record, source=request["source"], generation=generation,
                             seed=request["seed"], deep=request["deep"], creation=creation)
    return run, record, rows


def require_eight_times(rows, field):
    if (type(rows) is not list or len(rows) != WINDOW_SECONDS // SAMPLE_SECONDS + 1
            or any(type(row.get(field)) not in (int, float) or not math.isfinite(row[field]) for row in rows)
            or any(not 0 < b[field] - a[field] <= 2 * SAMPLE_SECONDS for a, b in zip(rows, rows[1:]))):
        raise AdmissionError("exact-eight observation sample cadence differs")


def check_eight_window(samples, first=None, launch=None):
    """Keep the existing PSS/PSI gates and apply higher exact-profile headroom."""
    require_eight_times(samples, "at")
    check_window(samples)
    reference = samples[0] if launch is None else launch
    original = samples[0] if first is None else first
    if launch is not None:
        if not 0 <= samples[0]["at"] - launch["at"] <= SAMPLE_SECONDS:
            raise AdmissionError("exact-eight concurrent screen did not start with the launch")
        check_change(original, launch, samples[0])
    for row in samples:
        check_resources(original, row)
        if row["available_bytes"] < EIGHT_MIN_AVAILABLE or row["swap_out_bytes"] != reference["swap_out_bytes"]:
            raise AdmissionError("exact-eight requires 19 GiB available and zero swap-out across its screen")


def check_eight_immediate(first, last, current):
    check_change(first, last, current)
    if current["available_bytes"] < EIGHT_MIN_AVAILABLE:
        raise AdmissionError("exact-eight requires at least 19 GiB available")


def preflight_path(path):
    if (not path.is_absolute() or not re.fullmatch(r"parallel-preflight-[0-9a-f]{32}\.json", path.name)
            or path.resolve() != path):
        raise AdmissionError("invalid exact-eight prelaunch evidence path")
    private_path(path.parent, directory=True)
    return path


def prelaunch_observation(value, source, first, immediate):
    """Replay original and optional single aged refresh from retained data."""
    # Original live telemetry uses tuples; the private on-disk JSON uses lists.
    first, immediate = json.loads(json.dumps([first, immediate]))
    if (type(value) is not dict or value.get("status") not in ("engine-observing", "admitted")
            or any(value.get("binding", {}).get(key) != sha for key, sha in source.items())
            or value.get("immediate") != immediate):
        raise AdmissionError("exact-eight prelaunch binding differs")
    samples = value["samples"]
    check_eight_window(samples)
    initial = value.get("initial_samples")
    refresh = value.get("refresh")
    if initial is None:
        if refresh is not None or samples[0] != first:
            raise AdmissionError("unexpected exact-eight aged refresh")
    else:
        check_eight_window(initial)
        if (type(refresh) is not dict or refresh.get("reason") != "aged after focused verification"
                or refresh.get("limit_seconds") != MAX_PRELAUNCH_WINDOW_AGE_SECONDS
                or type(refresh.get("age_seconds")) not in (int, float)
                or type(refresh.get("post_refresh_age_seconds")) not in (int, float)
                or not MAX_PRELAUNCH_WINDOW_AGE_SECONDS < refresh["age_seconds"] <= samples[0]["at"] - initial[-1]["at"]
                or not 0 <= refresh["post_refresh_age_seconds"] <= MAX_PRELAUNCH_WINDOW_AGE_SECONDS
                or initial[0] != first or initial[-1]["swap_out_bytes"] != samples[0]["swap_out_bytes"]):
            raise AdmissionError("invalid exact-eight aged refresh or swap gap")
        for row in samples:
            check_resources(first, row)
            check_resources(initial[-1], row)
    if not 0 <= immediate["at"] - samples[-1]["at"] <= MAX_PRELAUNCH_WINDOW_AGE_SECONDS:
        raise AdmissionError("retained exact-eight prelaunch sample expired")
    check_eight_immediate(first, samples[-1], immediate)
    return {key: value[key] for key in ("binding", "samples", "immediate", "initial_samples", "refresh") if key in value}


def engine_full_pressure(metrics, resource):
    """Read the actual retained full avg10 PSI, without an admission limit."""
    io = metrics.get("io")
    rows = io.get(resource) if type(io) is dict else None
    if type(rows) is not list or len(rows) != 2 or any(type(row) is not str for row in rows):
        raise AdmissionError("retained exact-eight pressure telemetry differs")
    full = [row for row in rows if row.startswith("full ")]
    fields = full[0].split()[1:] if len(full) == 1 else []
    if any("=" not in field for field in fields):
        raise AdmissionError("retained exact-eight pressure telemetry differs")
    values = [field.split("=", 1)[1] for field in fields if field.startswith("avg10=")]
    if len(values) != 1 or not re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", values[0]):
        raise AdmissionError("retained exact-eight pressure telemetry differs")
    value = float(values[0])
    if not math.isfinite(value) or value < 0:
        raise AdmissionError("retained exact-eight pressure telemetry differs")
    return value


def engine_metric(metrics, reference=None):
    """Re-evaluate the pinned upstream admission arithmetic on retained samples."""
    cpus, affinity, limits = (metrics[name] for name in ("cpus", "affinity", "cpu_limits"))
    if (type(cpus) is not int or cpus < 18 or type(affinity) is not list
            or any(type(cpu) is not int or cpu < 0 for cpu in affinity)
            or sorted(set(affinity)) != affinity or len(affinity) < cpus or type(limits) is not list):
        raise AdmissionError("retained exact-eight CPU capacity differs")
    for quota in limits:
        if (type(quota) is not list or len(quota) != 2 or any(type(n) is not str for n in quota)
                or not re.fullmatch(r"[1-9][0-9]*", quota[1])
                or (quota[0] != "max" and (not re.fullmatch(r"[1-9][0-9]*", quota[0])
                    or cpus > int(quota[0]) // int(quota[1])))):
            raise AdmissionError("retained exact-eight effective quota differs")
    available, disk, swap, load = (metrics[name] for name in ("available", "disk_free", "swap_out", "load"))
    if (any(type(n) is not int for n in (available, disk, swap)) or swap < 0
            or available < EIGHT_MIN_AVAILABLE or disk < EIGHT_MIN_DISK
            or type(load) not in (int, float) or not math.isfinite(load) or load < 0
            or min((available - 3 * 1024**3) // (2 * 1024**3), int(cpus - max(2, load)) // 2) < 8):
        raise AdmissionError("retained exact-eight memory, disk or load capacity differs")
    for resource, limit in (("memory", 1), ("io", 5)):
        if engine_full_pressure(metrics, resource) > limit:
            raise AdmissionError("retained exact-eight pressure exceeds the admission threshold")
    if reference is not None and (any(metrics[name] != reference[name] for name in
                                     ("cpus", "affinity", "cpu_limits", "swap_out"))
                                  or abs(available - reference["available"]) > 1024**3):
        raise AdmissionError("retained exact-eight admission or capacity checkpoint changed")


def require_fresh_ack(observed, ownership_check):
    # The final check runs AFTER fsync/rename and ownership is validated again.
    owned_at = time.monotonic()
    if not 0 <= owned_at - observed["at"] <= SAMPLE_SECONDS:
        raise CapacityDeferred("exact-eight acknowledgement expired during durable publication")
    ownership_check()
    if not 0 <= time.monotonic() - observed["at"] <= SAMPLE_SECONDS:
        raise CapacityDeferred("exact-eight acknowledgement expired during ownership readback")


def witness_path(path):
    if (not path.is_absolute() or not re.fullmatch(r"exact-eight-launch-[0-9a-f]{32}\.json", path.name)
            or path.resolve() != path):
        raise AdmissionError("invalid exact-eight observation evidence path")
    private_path(path.parent, directory=True)
    return path


def save_private_observation(path, value):
    """Publish a single immutable, private observation, never partial JSON."""
    private_path(path.parent, directory=True)
    if path.exists() or path.is_symlink():
        raise AdmissionError("exact-eight observation already published")
    pending = path.with_suffix(".tmp")
    fd = os.open(pending, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        with os.fdopen(fd, "w") as output:
            json.dump(value, output, sort_keys=True)
            output.write("\n")
            output.flush()
            os.fsync(output.fileno())
        pending.replace(path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        pending.unlink(missing_ok=True)



def save_eight_witness(path, value):
    save_private_observation(witness_path(path), value)


def engine_generation(engine, source, seed, deep):
    """Find the sole live generation belonging to the exact launched process."""
    registry = registry_directory()
    private_path(registry, directory=True)
    matches = []
    for run in registry.iterdir():
        if not re.fullmatch(r"run-[0-9a-f]{32}", run.name):
            continue
        private_path(run, directory=True)
        try:
            record = private_json(run / "state.json")
        except FileNotFoundError:
            if list(run.iterdir()):
                raise AdmissionError("incomplete verification registry row")
            continue
        if record.get("owner") == engine:
            if (record.get("source") != source or record.get("profile") != EXACT_EIGHT
                    or record.get("generation") != run.name.removeprefix("run-")
                    or type(record.get("seed")) is not int or record["seed"] != seed
                    or type(record.get("deep")) is not bool or record["deep"] is not deep
                    or record.get("state") not in ("planned", "waiting", "admitted", "preparing")):
                raise AdmissionError("exact-eight engine generation differs")
            matches.append(record["generation"])
    if len(matches) != 1:
        raise AdmissionError("could not bind exact-eight observer to one active generation")
    return matches[0]


def observe_eight_engine(process, path, source, seed, deep, first, launch, *, preflight, lease_binding, cancellation=lambda: False):
    """One concurrent consumer screen while the pinned engine screens itself."""
    samples = []
    handoff = process_identity(os.getpid())
    engine = None
    if not valid_lease_binding(lease_binding):
        raise AdmissionError("exact-eight observer requires the durable common lease binding")
    proof = dict(source=source, seed=seed, deep=deep, execution_profile=eight_profile(),
                 engine_pin=eight_pin(), handoff=handoff, launch=launch, first=first, lease_binding=lease_binding)
    try:
        proof["prelaunch"] = prelaunch_observation(preflight, source, first, launch)
        engine = process_identity(process.pid)
        proof["engine"] = engine
        started = None
        for offset in range(0, WINDOW_SECONDS + 1, SAMPLE_SECONDS):
            if cancellation():
                raise KeyboardInterrupt
            if process.poll() is not None:
                raise AdmissionError("exact-eight engine exited before the concurrent screen completed")
            if started is not None:
                time.sleep(max(0, started + offset - time.monotonic()))
            if cancellation():
                raise KeyboardInterrupt
            if process.poll() is not None:
                raise AdmissionError("exact-eight engine exited before the concurrent screen completed")
            current = sample()
            samples.append(current)
            if started is None:
                started = current["at"]
                if not 0 <= started - launch["at"] <= SAMPLE_SECONDS:
                    raise AdmissionError("exact-eight concurrent screen did not start with the launch")
                check_change(first, launch, current)
            check_resources(first, current)
            if current["available_bytes"] < EIGHT_MIN_AVAILABLE or current["swap_out_bytes"] != launch["swap_out_bytes"]:
                raise CapacityDeferred("exact-eight concurrent screen lost memory headroom or observed swap-out")
        check_eight_window(samples, first, launch)
        immediate = recheck(samples, original_first=first)
        check_eight_immediate(first, samples[-1], immediate)
        if cancellation():
            raise KeyboardInterrupt
        if process.poll() is not None or process_identity(process.pid) != engine:
            raise AdmissionError("exact-eight engine exited or changed before acknowledgement")
        generation = engine_generation(engine, source, seed, deep)
        proof.update(status="accepted", samples=samples, immediate=immediate, generation=generation)
        save_eight_witness(path, proof)
        return proof
    except (AdmissionError, OSError, ValueError, KeyError, TypeError, KeyboardInterrupt) as error:
        proof.update(status="deferred", samples=samples, reason=str(error) if isinstance(error, ValueError)
                     else type(error).__name__)
        if not path.exists() and not path.is_symlink():
            save_eight_witness(path, proof)
        raise


def validate_engine_screen(run, record, witness):
    """Replay actual retained capacity checks; engine checkpoints lack timestamps."""
    samples = witness["samples"]
    prelaunch = witness["prelaunch"]
    prelaunch_observation(dict(prelaunch, status="engine-observing"), witness["source"],
                          witness["first"], witness["launch"])
    check_eight_window(samples, witness["first"], witness["launch"])
    check_execution_start(witness["first"], samples[-1], witness["immediate"])
    check_eight_immediate(witness["first"], samples[-1], witness["immediate"])
    engine_window = private_json(run / "exact-profile-preflight.json")
    observations = engine_window["samples"]
    require_eight_times(observations, "observed_at")
    if (engine_window.get("profile") != EXACT_EIGHT or engine_window.get("requested") != 8
            or observations[-1]["observed_at"] - observations[0]["observed_at"] < WINDOW_SECONDS - 0.1
            or abs(samples[0]["at"] - observations[0]["observed_at"]) > SAMPLE_SECONDS
            or abs(samples[-1]["at"] - observations[-1]["observed_at"]) > SAMPLE_SECONDS):
        raise AdmissionError("engine and consumer exact-eight screens do not overlap")
    first, last = observations[0], observations[-1]
    for row in observations:
        engine_metric(row)
        if any(row[name] != first[name] for name in ("cpus", "affinity", "cpu_limits", "swap_out")):
            raise AdmissionError("retained exact-eight stable CPU or swap observation differs")
    available = [row["available"] for row in observations]
    if max(available) - min(available) > MAX_MEMORY_SPREAD or first["swap_out"] != witness["launch"]["swap_out_bytes"]:
        raise AdmissionError("retained exact-eight memory spread or swap observation differs")
    admitted = record["admission"]
    engine_metric(admitted, last)
    # Admission references the last screen, and each ordered phase references
    # that exact admitted metric.  There are no saved monotonic timestamps on
    # these upstream rows; the pinned engine enforces its actual freshness.
    for phase in ("before-execution", "post-describe", "before-databases"):
        path = run / "evidence" / f"exact-profile-{phase}.json"
        # Only before-execution exists while describe is authorizing.
        if record["state"] == "preparing" and phase != "before-execution":
            continue
        proof = private_json(path)
        if (proof.get("profile") != EXACT_EIGHT or proof.get("requested") != 8
                or proof.get("generation") != record["generation"] or proof.get("phase") != phase
                or proof.get("accepted") is not True or proof.get("admitted") != admitted):
            raise AdmissionError("exact-eight capacity recheck evidence differs")
        engine_metric(proof["current"], admitted)


def handoff_directory(checkout):
    directory = Path(subprocess.check_output(
        ["git", "-C", checkout, "rev-parse", "--path-format=absolute", "--git-path", "agent-handoff"],
        text=True, timeout=10).strip())
    if not directory.is_absolute() or directory.resolve() != directory:
        raise AdmissionError("exact-eight handoff evidence directory differs")
    private_path(directory, directory=True)
    return directory


def verify_eight_witness(approval, request, engine, *, lease_identity, ownership_check, current=None):
    """Bind both real 120s screens and reject stale/failed observer evidence."""
    run, record, _ = exact_run(request, state="preparing", creation="not-submitted")
    if (approval.get("exact_workers") != 8 or type(approval.get("exact_workers")) is not int
            or approval.get("engine_pin") != eight_pin() or approval.get("four_or_two")
            or record.get("owner") != engine or record.get("checkout") != approval.get("checkout")
            or not valid_lease_binding(approval.get("lease_binding"))):
        raise AdmissionError("exact-eight profile, engine or lease binding differs")
    path = witness_path(Path(approval["eight_witness"]))
    if path.parent != handoff_directory(record["checkout"]):
        raise AdmissionError("exact-eight witness is outside the owning handoff")
    deadline = time.monotonic() + EIGHT_WITNESS_WAIT_SECONDS
    while True:
        try:
            witness = private_json(path)
            break
        except FileNotFoundError:
            if time.monotonic() >= deadline:
                raise CapacityDeferred("exact-eight concurrent screen acknowledgement timed out")
            time.sleep(0.1)
    expected = dict(source=request["source"], generation=request["generation"], seed=request["seed"],
                    deep=request["deep"], execution_profile=eight_profile(), engine_pin=eight_pin(),
                    engine=engine, handoff=approval["handoff"], first=approval["first"],
                    launch=approval["immediate"], lease_binding=approval["lease_binding"])
    if witness.get("status") != "accepted":
        raise CapacityDeferred("exact-eight concurrent screen did not pass")
    if any(type(witness.get(k)) is not type(v) or witness[k] != v for k, v in expected.items()):
        raise AdmissionError("exact-eight observer belongs to another invocation")
    preflight = preflight_path(Path(approval["preflight"]))
    if preflight.parent != path.parent:
        raise AdmissionError("exact-eight prelaunch is outside owning handoff")
    snapshot = private_json(preflight)
    if (snapshot.get("status") != "engine-observing" or snapshot.get("exact_eight_witness") != str(path)
            or prelaunch_observation(snapshot, request["source"], approval["first"], approval["immediate"])
                != witness["prelaunch"]):
        raise AdmissionError("exact-eight prelaunch witness differs")
    validate_engine_screen(run, record, witness)
    ownership_check()
    now = sample() if current is None else current
    check_execution_start(approval["first"], witness["immediate"], now)
    check_eight_immediate(approval["first"], witness["immediate"], now)
    ownership_check()
    save_private_observation(run / "evidence" / "newyou-exact-eight-start.json",
                             dict(generation=request["generation"], source=request["source"],
                                  seed=request["seed"], deep=request["deep"],
                                  execution_profile=eight_profile(), engine_pin=eight_pin(),
                                  handoff=approval["handoff"], engine=engine, fd=approval["fd"],
                                  lease_identity=lease_identity, lease_binding=approval["lease_binding"], observed=now,
                                  witness_sha256=hashlib.sha256(path.read_bytes()).hexdigest()))
    require_fresh_ack(now, ownership_check)
    return witness


def completed_eight_witness(path, run, record):
    """Re-read the accepted observer and the actual adapter execution-start sample."""
    if record.get("state") != "completed" or record.get("cleanup") != "clean":
        raise AdmissionError("exact-eight execution did not complete cleanly")
    path = witness_path(path)
    witness = private_json(path)
    expected = dict(generation=record["generation"], source=record["source"], seed=record["seed"],
                    deep=record["deep"], execution_profile=eight_profile(), engine_pin=eight_pin(),
                    engine=record["owner"])
    if (witness.get("status") != "accepted"
            or any(type(witness.get(k)) is not type(v) or witness[k] != v for k, v in expected.items())):
        raise AdmissionError("retained exact-eight observer is stale")
    validate_engine_screen(run, record, witness)
    start = private_json(run / "evidence" / "newyou-exact-eight-start.json")
    if not valid_lease_binding(witness.get("lease_binding")):
        raise AdmissionError("retained exact-eight common lease binding differs")
    expected.update(handoff=witness["handoff"], lease_binding=witness["lease_binding"],
                    witness_sha256=hashlib.sha256(path.read_bytes()).hexdigest())
    if (any(type(start.get(k)) is not type(v) or start[k] != v for k, v in expected.items())
            or type(start.get("fd")) is not int or start["fd"] < 3
            or type(start.get("lease_identity")) is not list or len(start["lease_identity"]) != 2
            or any(type(n) is not int or n < 0 for n in start["lease_identity"])):
        raise AdmissionError("retained exact-eight execution-start identity differs")
    check_execution_start(witness["first"], witness["immediate"], start["observed"])
    check_eight_immediate(witness["first"], witness["immediate"], start["observed"])
    return witness


class CapacityDeferred(AdmissionError):
    """DevCore reserved fewer workers than the selected policy permits."""


def require_exact_adapter_peer(request):
    from tools import full_verification_lease
    lock = state_directory() / "parallel.lock"
    with lock.open() as descriptor:
        approval = json.load(descriptor)
        engine = process_identity(os.getppid())
        run, record, _ = exact_run(request)
        if (approval.get("exact_workers") != 8 or approval.get("engine_pin") != eight_pin()
                or approval.get("checkout") != record.get("checkout") or record.get("owner") != engine
                or any(approval.get(key) != request.get(key) for key in ("source", "seed", "deep"))):
            raise AdmissionError("exact-eight adapter peer differs from the admitted invocation")
        identity = full_verification_lease.require_exact_eight_peer(approval, request, engine)
        if identity != [os.fstat(descriptor.fileno()).st_dev, os.fstat(descriptor.fileno()).st_ino]:
            raise AdmissionError("exact-eight adapter lock identity differs")
        return approval, engine, identity


def authorize_execution_start(request):
    """Use DevCore's post-admission describe phase before any preparation."""
    lock = state_directory() / "parallel.lock"
    try:
        with lock.open() as descriptor:
            approval = json.load(descriptor)
            engine = os.getppid()
            engine_identity = process_identity(engine)
            inherited = Path(f"/proc/{engine}/fd/{approval['fd']}")
            def ownership_check():
                handoff = int(process_stat(engine)[1])
                if (os.getppid() != engine or process_identity(engine) != engine_identity
                        or approval["handoff"] != process_identity(handoff)
                        or not os.path.samestat(os.fstat(descriptor.fileno()), inherited.stat())
                        or any(approval[key] != request[key] for key in ("source", "seed", "deep"))):
                    raise AdmissionError("parallel preflight does not belong to this invocation")
            ownership_check()
            profile = request_profile(request)
            if profile == EXACT_EIGHT:
                def exact_ownership_check():
                    ownership_check()
                    live, actual_engine, lock_identity = require_exact_adapter_peer(request)
                    if live != approval or actual_engine != engine_identity:
                        raise AdmissionError("exact-eight common operation changed during acknowledgement")
                    return lock_identity
                lock_identity = exact_ownership_check()
                verify_eight_witness(approval, request, engine_identity,
                                     lease_identity=lock_identity,
                                     ownership_check=exact_ownership_check)
                return
            if approval.get("exact_workers") is not None:
                raise AdmissionError("exact-eight launch cannot admit an ordinary profile")
            if approval["four_or_two"]:
                # DevCore treats --workers as a ceiling. Inspect the actual reservation
                # during describe, before cache preparation or database creation.
                state = json.loads((Path(request["evidence"]).parent / "state.json").read_text())
                allocations = state["allocations"]
                if (state["generation"] != request["generation"] or state["source"] != request["source"]
                        or state["state"] != "preparing" or not isinstance(allocations, list)
                        or len(allocations) not in (1, 2, 4)):
                    raise AdmissionError("invalid admission for four-or-two verification")
                if len(allocations) == 1:
                    raise CapacityDeferred("parallel verification deferred: fewer than two workers available")
    except AdmissionError:
        raise
    except (OSError, ValueError, TypeError, KeyError, IndexError, subprocess.SubprocessError) as exc:
        raise AdmissionError("parallel verification requires a bound canonical handoff preflight") from exc
    check_execution_start(approval["first"], approval["immediate"], sample())
