"""Admission policy for NewYou's canonical opt-in parallel handoff."""

from collections import defaultdict, deque
from contextlib import contextmanager
import fcntl
import json
import math
import os
from pathlib import Path
import pwd
import re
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
# Guarded Kubuntu four-or-two only. These caps authorize cooling IO and
# bounded zero-swap memory variation, never launch during real reclaim pressure.
COEXISTENCE_MIN_AVAILABLE = 15 * 1024 ** 3
COEXISTENCE_MEMORY_SPREAD = 2 * 1024 ** 3
COEXISTENCE_IO_CAP = 3.0
# Only a complete guarded cooling witness may tolerate an early peak.
COEXISTENCE_EARLY_IO_CAP = 5.0
COEXISTENCE_MEMORY_CAP = 0.10
SETTLE_SECONDS = 30
# A historical burst below the stock runtime hard cap can justify waiting,
# not admission. The accepted window still has the original 16 MiB budget.
SETTLE_BURST_CEILING = 1024 * MIB
SETTLE_LATE_MEMORY_CAP = 0.50


class AdmissionError(ValueError):
    """The workstation cannot start an opt-in run."""


class SwapBudgetExceeded(AdmissionError):
    """Positive host swap-out exceeded the ordinary prelaunch budget."""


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
        error = SwapBudgetExceeded if delta > MAX_SWAP_OUT else AdmissionError
        raise error(f"parallel verification deferred: {delta / MIB:.2f} MiB host swap-out; limit 16 MiB")


def is_kubuntu_host():
    """Use the kernel hostname for the initial Kubuntu-only rollout."""
    return gethostname() == "jc-kubuntu"


def workload_limit(group):
    if is_kubuntu_host() and group in ("agent", "browser"):
        return MAX_INTERACTIVE_SPREAD
    return MAX_WORKLOAD_SPREAD


def complete_observation(samples, seconds):
    """Positive complete, bounded observations for new adaptive decisions only."""
    if len(samples) != seconds // SAMPLE_SECONDS + 1:
        return False
    scalar = lambda v: type(v) in (int, float) and math.isfinite(v) and v >= 0
    try:
        if any(not scalar(r["at"]) or type(r["available_bytes"]) is not int
               or r["available_bytes"] < 0 or type(r["swap_out_bytes"]) is not int
               or r["swap_out_bytes"] < 0
               or set(r["pss"]) != {"BEAM", "browser", "agent"}
               or any(type(v) is not int or v < 0 for v in r["pss"].values())
               or set(r["pressure"]) != set(PSI_LIMITS)
               or any(len(v) != 2 or not scalar(v[0]) or type(v[1]) is not int or v[1] < 0
                      for v in r["pressure"].values()) for r in samples):
            return False
        if samples[-1]["at"] - samples[0]["at"] < seconds:
            return False
        for previous, current in zip(samples, samples[1:]):
            if (not 0 < current["at"] - previous["at"] <= 2 * SAMPLE_SECONDS
                    or current["swap_out_bytes"] < previous["swap_out_bytes"]
                    or any(current["pressure"][k][1] < previous["pressure"][k][1] for k in PSI_LIMITS)):
                return False
    except (KeyError, TypeError, ValueError, IndexError, OverflowError):
        return False
    return True


def bounded_absolute_pressure(row):
    return (0 <= row["pressure"]["memory"][0] <= COEXISTENCE_MEMORY_CAP
            and 0 <= row["pressure"]["io"][0] <= COEXISTENCE_IO_CAP)


def low_pressure(row):
    return row["available_bytes"] >= COEXISTENCE_MIN_AVAILABLE and bounded_absolute_pressure(row)


def cooling_window(samples):
    """A complete, high-headroom window is required for the IO exception."""
    return (is_kubuntu_host() and complete_observation(samples, WINDOW_SECONDS)
            and all(low_pressure(row) for row in samples))


def bounded_transient_window(samples):
    """A complete high-headroom cooling witness, never a sustained pressure exception."""
    if not is_kubuntu_host() or not complete_observation(samples, WINDOW_SECONDS):
        return False
    middle = len(samples) // 2
    first, midpoint, last = samples[0], samples[middle], samples[-1]
    # Sample-count midpoint alone is insufficient when a scheduled sampler
    # catches up after a delay; prove substantial real time in both halves.
    minimum_half = WINDOW_SECONDS / 2 - SAMPLE_SECONDS
    if (midpoint["at"] - first["at"] < minimum_half or last["at"] - midpoint["at"] < minimum_half
            or not low_pressure(first)
            or not all(row["available_bytes"] >= COEXISTENCE_MIN_AVAILABLE
                       and row["pressure"]["memory"][0] <= COEXISTENCE_MEMORY_CAP
                       and row["pressure"]["io"][0] <= COEXISTENCE_EARLY_IO_CAP for row in samples)
            or not all(low_pressure(row) and row["swap_out_bytes"] == midpoint["swap_out_bytes"]
                       for row in samples[middle:])
            or not 0 <= last["swap_out_bytes"] - first["swap_out_bytes"] <= MAX_SWAP_OUT):
        return False
    deltas = [b["swap_out_bytes"] - a["swap_out_bytes"] for a, b in zip(samples, samples[1:])]
    if any(all(deltas[i:i+3]) for i in range(len(deltas)-2)):
        return False
    early, late = half_pressure(samples, "io")
    return 0 <= late < early <= COEXISTENCE_IO_CAP * 10000


def cooling_io_window(samples, *, transient=True):
    return cooling_window(samples) or (transient and bounded_transient_window(samples))


def expanded_memory_window(samples, *, transient=True):
    """Only complete high-headroom zero-swap or bounded cooling may use the 2 GiB bound."""
    if not (cooling_window(samples)
            and all(row["swap_out_bytes"] == samples[0]["swap_out_bytes"] for row in samples)
            or (transient and bounded_transient_window(samples))):
        return False
    available = [row["available_bytes"] for row in samples]
    return MAX_MEMORY_SPREAD < max(available) - min(available) <= COEXISTENCE_MEMORY_SPREAD


def high_headroom_extension_used(samples):
    """Bind any actual widened-window condition through both guarded launch points."""
    return (expanded_memory_window(samples)
            or (bounded_transient_window(samples)
                and any(not bounded_absolute_pressure(row) for row in samples)))


def check_spreads(samples, *, coexistence=False, transient=True):
    available = [row["available_bytes"] for row in samples]
    if (max(available) - min(available) > MAX_MEMORY_SPREAD
            and not (coexistence and expanded_memory_window(samples, transient=transient))):
        raise AdmissionError("parallel verification deferred: available memory changed during preflight")
    for group in samples[0]["pss"]:
        values = [row["pss"][group] for row in samples]
        if max(values) - min(values) > workload_limit(group):
            raise AdmissionError(f"parallel verification deferred: {group} memory changed during preflight")


def half_pressure(samples, resource):
    first, middle, last = samples[0], samples[len(samples) // 2], samples[-1]
    early = (middle["pressure"][resource][1] - first["pressure"][resource][1]) / (middle["at"] - first["at"])
    late = (last["pressure"][resource][1] - middle["pressure"][resource][1]) / (last["at"] - middle["at"])
    return early, late


def check_pressure(samples, *, coexistence=False, transient=True):
    for resource, (_, limit) in PSI_LIMITS.items():
        early, late = half_pressure(samples, resource)
        if min(early, late) < 0 or abs(early - late) / 10000 > limit:
            if (resource == "io" and coexistence and cooling_io_window(samples, transient=transient)
                    and 0 <= late < early <= COEXISTENCE_IO_CAP * 10000):
                continue
            raise AdmissionError(f"parallel verification deferred: {resource} PSI changed during preflight")


def check_window(samples, *, coexistence=False, transient=True):
    first, last = samples[0], samples[-1]
    if last["at"] - first["at"] < WINDOW_SECONDS:
        raise AdmissionError("parallel preflight did not observe 120 seconds")
    if coexistence and (not is_kubuntu_host() or not complete_observation(samples, WINDOW_SECONDS)):
        raise AdmissionError("guarded four-or-two preflight observation is incomplete or invalid")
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
    check_spreads(samples, coexistence=coexistence, transient=transient)
    if (coexistence and any(not bounded_absolute_pressure(row) for row in samples)
            and not (transient and bounded_transient_window(samples))):
        raise AdmissionError("guarded four-or-two absolute memory or IO PSI exceeds the prelaunch cap")
    check_pressure(samples, coexistence=coexistence, transient=transient)


def collect_observation(samples, seconds):
    samples.append(sample())
    started = samples[0]["at"]
    for offset in range(SAMPLE_SECONDS, seconds + 1, SAMPLE_SECONDS):
        time.sleep(max(0, started + offset - time.monotonic()))
        samples.append(sample())


def observe(samples, *, coexistence=False):
    collect_observation(samples, WINDOW_SECONDS)
    check_window(samples, coexistence=coexistence)


def settle_eligible(samples):
    """A known transient swap breach may permit one bounded *wait*, not launch."""
    if not is_kubuntu_host() or not complete_observation(samples, WINDOW_SECONDS):
        return False
    first, last = samples[0], samples[-1]
    if (not all(row["available_bytes"] >= COEXISTENCE_MIN_AVAILABLE for row in samples)
            or not MAX_SWAP_OUT < last["swap_out_bytes"] - first["swap_out_bytes"] < SETTLE_BURST_CEILING
            or not low_pressure(last)):
        return False
    deltas = [b["swap_out_bytes"] - a["swap_out_bytes"] for a, b in zip(samples, samples[1:])]
    if any(all(deltas[i:i+3]) for i in range(len(deltas)-2)):
        return False
    try:
        check_spreads(samples)
        early_cpu, late_cpu = half_pressure(samples, "cpu")
        _, late_memory = half_pressure(samples, "memory")
        _, late_io = half_pressure(samples, "io")
        return (abs(early_cpu - late_cpu) / 10000 <= PSI_LIMITS["cpu"][1]
                and late_memory / 10000 <= SETTLE_LATE_MEMORY_CAP and late_io / 10000 <= COEXISTENCE_IO_CAP)
    except (AdmissionError, KeyError, ValueError, ZeroDivisionError):
        return False


def check_settle_gap(previous, current):
    # No hidden swap or pressure discontinuity between observed stages.
    if not 0 <= current["at"] - previous["at"] <= SAMPLE_SECONDS:
        raise AdmissionError("guarded four-or-two settling observation gap is stale")
    if any(current["pressure"][key][1] < previous["pressure"][key][1] for key in PSI_LIMITS):
        raise AdmissionError("guarded four-or-two settling pressure counter moved backwards")
    check_change(previous, previous, current, coexistence=True, guarded_four=True)
    if not low_pressure(previous) or not low_pressure(current):
        raise AdmissionError("guarded four-or-two settling pressure is not low")


def observe_settle(previous, samples):
    collect_observation(samples, SETTLE_SECONDS)
    if (not complete_observation(samples, SETTLE_SECONDS)
            or any(not low_pressure(row) for row in samples)
            or any(row["swap_out_bytes"] != previous["swap_out_bytes"] for row in samples)):
        raise AdmissionError("guarded four-or-two settling did not observe complete zero-swap low-pressure headroom")
    check_settle_gap(previous, samples[0])
    check_spreads(samples)
    check_pressure(samples)


def check_recovered_window(settling, samples):
    """The failed window is not credit; launch only after a new qualifying window."""
    if not cooling_window(samples):
        raise AdmissionError("guarded four-or-two fresh window after settling lacks sustained low-pressure headroom")
    check_settle_gap(settling[-1], samples[0])
    check_window(samples, coexistence=True, transient=False)


def check_change(first, last, current, *, coexistence=False, guarded_four=False, high_headroom_extension=False):
    check_resources(first, current)
    if current["swap_out_bytes"] != last["swap_out_bytes"]:
        raise AdmissionError("parallel verification deferred: host swapped out after preflight")
    if abs(current["available_bytes"] - last["available_bytes"]) > MIB * 1024:
        raise AdmissionError("parallel verification deferred: available memory changed after preflight")
    if high_headroom_extension and (not guarded_four or not is_kubuntu_host()
                            or not low_pressure(last) or not low_pressure(current)):
        raise AdmissionError("guarded extended window lost high-headroom low-pressure launch conditions")
    for group, before in last["pss"].items():
        if abs(current["pss"][group] - before) > workload_limit(group):
            raise AdmissionError(f"parallel verification deferred: {group} memory changed after preflight")
    if guarded_four or coexistence:
        if (not is_kubuntu_host() or any(not bounded_absolute_pressure(row) for row in (first, last, current))
                or current["at"] < last["at"]
                or any(current["pressure"][key][1] < last["pressure"][key][1] for key in PSI_LIMITS)):
            raise AdmissionError("guarded four-or-two absolute PSI cap or pressure counter continuity failed")
    for resource, (_, limit) in PSI_LIMITS.items():
        if abs(current["pressure"][resource][0] - last["pressure"][resource][0]) > limit:
            if (resource == "io" and coexistence and is_kubuntu_host()
                    and all(low_pressure(row) for row in (first, last, current))
                    and 0 <= current["at"] - last["at"]
                    and all(current["pressure"][key][1] >= last["pressure"][key][1] for key in PSI_LIMITS)
                    and current["pressure"][resource][0] < last["pressure"][resource][0]):
                continue
            raise AdmissionError(f"parallel verification deferred: {resource} PSI changed after preflight")


def preflight_age(samples):
    if not samples:
        raise AdmissionError("parallel preflight has no samples")
    age = time.monotonic() - samples[-1]["at"]
    if age < 0:
        raise AdmissionError("parallel preflight clock moved backwards")
    return age


def recheck(samples, *, original_first=None, coexistence=False):
    current = sample()
    try:
        check_change(samples[0], samples[-1], current, coexistence=coexistence and cooling_io_window(samples),
                     guarded_four=coexistence, high_headroom_extension=coexistence and high_headroom_extension_used(samples))
        if original_first is not None:
            check_resources(original_first, current)
    except AdmissionError as exc:
        # sample() contains aggregate, bounded resource counters only. Preserve
        # this exact failed comparison without resampling or changing the guard.
        exc.rejected_sample = current
        raise
    return current


def check_execution_start(first, immediate, current, *, coexistence=False, guarded_four=False, high_headroom_extension=False):
    if not 0 <= current["at"] - immediate["at"] <= SAMPLE_SECONDS:
        raise AdmissionError("parallel preflight expired before preparation")
    check_change(first, immediate, current, coexistence=coexistence, guarded_four=guarded_four,
                 high_headroom_extension=high_headroom_extension)


def process_stat(pid):
    return Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()


def process_identity(pid):
    boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    return [boot, pid, process_stat(pid)[19]]


def bind_launch(fd, source, seed, deep, first, immediate, *, four_or_two=False, cooling_io=False, high_headroom_extension=False):
    if type(cooling_io) is not bool or (cooling_io and not (four_or_two and is_kubuntu_host())):
        raise AdmissionError("invalid cooling IO admission binding")
    record = dict(fd=fd, handoff=process_identity(os.getpid()), source=source, seed=seed,
                  deep=deep, first=first, immediate=immediate, four_or_two=four_or_two, cooling_io=cooling_io)
    if type(high_headroom_extension) is not bool or (high_headroom_extension and not (four_or_two and is_kubuntu_host()
                                                                     and low_pressure(immediate))):
        raise AdmissionError("invalid high-headroom extension admission binding")
    if high_headroom_extension:
        record["high_headroom_extension"] = True
    payload = json.dumps(record).encode()
    if os.pwrite(fd, payload, 0) != len(payload):
        raise AdmissionError("could not bind parallel preflight to DevCore")
    os.ftruncate(fd, len(payload))


class CapacityDeferred(AdmissionError):
    """DevCore reserved fewer workers than the selected policy permits."""


def authorize_execution_start(request):
    """Use DevCore's post-admission describe phase before any preparation."""
    lock = state_directory() / "parallel.lock"
    try:
        with lock.open() as descriptor:
            approval = json.load(descriptor)
            engine = os.getppid()
            handoff = int(process_stat(engine)[1])
            inherited = Path(f"/proc/{engine}/fd/{approval['fd']}")
            if (approval["handoff"] != process_identity(handoff)
                    or not os.path.samestat(os.fstat(descriptor.fileno()), inherited.stat())
                    or any(approval[key] != request[key] for key in ("source", "seed", "deep"))):
                raise AdmissionError("parallel preflight does not belong to this invocation")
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
    except (OSError, ValueError, TypeError, KeyError, IndexError) as exc:
        raise AdmissionError("parallel verification requires a bound canonical handoff preflight") from exc
    cooling_io = approval.get("cooling_io", False)
    if type(cooling_io) is not bool or (cooling_io and not (approval["four_or_two"] and is_kubuntu_host())):
        raise AdmissionError("invalid cooling IO launch evidence")
    high_headroom_extension = approval.get("high_headroom_extension", False)
    if type(high_headroom_extension) is not bool or (high_headroom_extension and not (approval["four_or_two"] and is_kubuntu_host())):
        raise AdmissionError("invalid high-headroom extension launch evidence")
    check_execution_start(approval["first"], approval["immediate"], sample(), coexistence=cooling_io,
                          guarded_four=approval["four_or_two"], high_headroom_extension=high_headroom_extension)
