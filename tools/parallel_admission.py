"""Admission policy for NewYou's canonical opt-in parallel handoff."""

from collections import defaultdict, deque
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import pwd
import re
import stat
import time

MIB = 1024 ** 2
MIN_AVAILABLE = 7 * 1024 ** 3
MAX_SWAP_OUT = 16 * MIB
WINDOW_SECONDS = 120
SAMPLE_SECONDS = 5
MAX_MEMORY_SPREAD = 1536 * MIB
MAX_WORKLOAD_SPREAD = 512 * MIB
PSI_LIMITS = {"cpu": ("some", 1.0), "memory": ("full", 0.10), "io": ("full", 0.50)}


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
    return dict(available_bytes=int(mem[1]) * 1024, swap_out_bytes=int(swap[1]) * os.sysconf("SC_PAGE_SIZE"),
                pressure=pressure, pss=workload_pss(proc), at=time.monotonic())


def check_resources(first, current):
    if current["available_bytes"] < MIN_AVAILABLE:
        raise AdmissionError(f'parallel verification deferred: {current["available_bytes"] / MIB:.0f} MiB available; need 7168 MiB')
    delta = current["swap_out_bytes"] - first["swap_out_bytes"]
    if not 0 <= delta <= MAX_SWAP_OUT:
        raise AdmissionError(f"parallel verification deferred: {delta / MIB:.2f} MiB host swap-out; limit 16 MiB")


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
        if max(values) - min(values) > MAX_WORKLOAD_SPREAD:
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


def recheck(samples):
    first, last = samples[0], samples[-1]
    current = sample()
    check_resources(first, current)
    if current["swap_out_bytes"] != last["swap_out_bytes"]:
        raise AdmissionError("parallel verification deferred: host swapped out after preflight")
    if abs(current["available_bytes"] - last["available_bytes"]) > MIB * 1024:
        raise AdmissionError("parallel verification deferred: available memory changed after preflight")
    for group, before in last["pss"].items():
        if abs(current["pss"][group] - before) > MAX_WORKLOAD_SPREAD:
            raise AdmissionError(f"parallel verification deferred: {group} memory changed after preflight")
    for resource, (_, limit) in PSI_LIMITS.items():
        if abs(current["pressure"][resource][0] - last["pressure"][resource][0]) > limit:
            raise AdmissionError(f"parallel verification deferred: {resource} PSI changed after preflight")
    return current
