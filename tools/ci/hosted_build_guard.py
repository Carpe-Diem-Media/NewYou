#!/usr/bin/env python3
"""Bound hosted asset preparation and observe safe job-local process lineage.

The reported Mix lock PID is not proof of socket ownership. Attribute only
observed PID/birth pairs. Never remove, disable, signal or retry a lock holder.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile
import time

ASSET_TIMEOUT = 300
ASSET_KILL_GRACE = 10
STAGES = {
    "dependencies": ["bash", "tools/ci/prepare_cached_dependencies.sh"],
    "unused-locks": ["mix", "deps.unlock", "--check-unused"],
    "assets": ["timeout", "--verbose", "--signal=TERM", f"--kill-after={ASSET_KILL_GRACE}s",
               f"{ASSET_TIMEOUT}s", "mix", "assets.build"],
}
ORDER = tuple(STAGES)
LOCK_WAIT = re.compile(rb"Waiting for lock on the build directory \(held by process ([1-9][0-9]{0,9})\)")
TIMEOUT_SIGNAL = re.compile(rb"timeout: sending signal (?:TERM|KILL) to command")
MAX_PROCESSES = 4096
MAX_TRACKED = 1024
MAX_STATE_BYTES = 1024 * 1024
PROCESS_FAMILIES = frozenset({
    "beam.smp", "beam", "erl_child_setup", "epmd", "mix", "elixir", "erl",
    "bash", "sh", "timeout", "python3", "make", "gmake", "cc", "gcc", "git", "node",
})
PROC_STATES = frozenset("RSDZTtXxKWPIN")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def parse_stat(data, pid):
    """Read only bounded Linux PID metadata; never expose arbitrary process names."""
    require(isinstance(data, bytes) and len(data) <= 8192, "unbounded process stat")
    prefix, sep, tail = data.rpartition(b") ")
    expected = f"{pid} (".encode()
    require(sep and prefix.startswith(expected), "invalid process stat identity")
    fields = tail.split()
    require(len(fields) >= 20, "incomplete process stat")
    family = prefix[len(expected):].decode("ascii", errors="replace")
    state = fields[0].decode("ascii", errors="replace")
    record = {
        "pid": pid, "ppid": int(fields[1]), "pgrp": int(fields[2]),
        "session": int(fields[3]), "birth": int(fields[19]),
        "family": family if family in PROCESS_FAMILIES else "other",
        "process_state": state if state in PROC_STATES else "unknown",
    }
    require(all(record[k] >= 0 for k in ("ppid", "pgrp", "session")) and record["birth"] > 0,
            "invalid process stat values")
    return record


def process(pid, proc=Path("/proc")):
    try:
        require(type(pid) is int and 0 < pid < 2**31, "invalid observed PID")
        with (proc / str(pid) / "stat").open("rb") as handle:
            return parse_stat(handle.read(8193), pid)
    except (OSError, ValueError, OverflowError):
        return None


def identity(row):
    return row["pid"], row["birth"]


def stable_process(pid, proc=Path("/proc")):
    left, right = process(pid, proc), process(pid, proc)
    # Parent/identity must be stable across the bounded observation.
    if left is not None and right is not None and all(
        left[k] == right[k] for k in ("pid", "birth", "ppid", "pgrp", "session", "family")
    ):
        return right
    return None


def descendants(launcher, proc=Path("/proc")):
    """One bounded positive ancestry snapshot; no claim about unobserved processes."""
    root = stable_process(launcher, proc)
    if root is None:
        return {}, False
    rows = {}
    scanned = 0
    incomplete = False
    try:
        with os.scandir(proc) as entries:
            for entry in entries:
                if not entry.name.isdecimal():
                    continue
                scanned += 1
                if scanned > MAX_PROCESSES:
                    incomplete = True
                    break
                candidate = process(int(entry.name), proc)
                if candidate is not None:
                    rows[candidate["pid"]] = candidate
    except OSError:
        return {identity(root): root}, False
    owned = {launcher: root}
    while True:
        added = False
        for candidate in rows.values():
            parent = owned.get(candidate["ppid"])
            if candidate["pid"] in owned or parent is None or candidate["birth"] < parent["birth"]:
                continue
            if len(owned) >= MAX_TRACKED:
                return {identity(row): row for row in owned.values()}, False
            latest = stable_process(candidate["pid"], proc)
            if latest is None or identity(latest) != identity(candidate) or latest["ppid"] != parent["pid"]:
                continue
            # Positive stable parent identity must still be present.
            current_parent = stable_process(parent["pid"], proc)
            if current_parent is None or identity(current_parent) != identity(parent):
                continue
            owned[latest["pid"]] = latest
            added = True
        if not added:
            break
    return {identity(row): row for row in owned.values()}, not incomplete


def holder_observation(pid, launcher, earlier, current, elapsed, phase, proc=Path("/proc")):
    current_row = stable_process(pid, proc)
    result = {"reported_pid": pid, "phase": phase, "elapsed_ms": round(elapsed * 1000),
              "classification": "unavailable_or_changed", "socket_owner_proven": False}
    if current_row is None:
        return result
    key = identity(current_row)
    if key in current:
        if pid == launcher or (current_row["ppid"] == launcher and current_row["family"] == "beam.smp"):
            label = "current_stage_launcher_or_possible_self_lock"
        else:
            label = "current_stage_observed_descendant"
    elif key in earlier:
        label = "earlier_setup_observed_descendant"
    else:
        label = "unknown_or_reused_pid"
    result.update(classification=label, process=current_row)
    return result


class Markers:
    """Scan output chunks without collecting arbitrary diagnostic strings."""
    def __init__(self):
        self.tail = b""
        self.reported = set()
        self.timeout_signal = False

    def feed(self, chunk):
        data = self.tail + chunk
        self.tail = data[-160:]
        self.timeout_signal |= TIMEOUT_SIGNAL.search(data) is not None
        new = []
        for match in LOCK_WAIT.finditer(data):
            pid = int(match[1])
            if pid not in self.reported and len(self.reported) < 16:
                self.reported.add(pid)
                new.append(pid)
        return new


def outcome(code, timeout_signal, elapsed):
    if timeout_signal and elapsed >= ASSET_TIMEOUT - 1 and code in (124, 137):
        return "asset_timeout"
    if code == 0:
        return "success"
    if code == 124:
        return "nonzero_124_without_observed_timeout"
    if code in (-9, 137):
        return "killed_without_observed_timeout"
    return "nonzero"


def emit(record):
    print("NEWYOU_CI_BUILD_GUARD " + json.dumps(record, sort_keys=True, separators=(",", ":")), flush=True)


def supervise(stage, command, earlier, *, proc=Path("/proc"),
              clock=time.monotonic, sleep=time.sleep, spawn=subprocess.Popen,
              output=None, report=emit):
    """Run the actual command and preserve its exit. Only timeout supervises its own child group.

    A regular temporary output file cannot keep this observer waiting for EOF
    because an orphan inherited a pipe. Stream the original job output while the
    launched process runs. No arbitrary command is admitted by the CLI.
    """
    output = sys.stdout.buffer if output is None else output
    tracked = {}
    complete = True
    markers = Markers()
    start = clock()
    cancelled = None
    old_handlers = {}

    def request_cancel(signum, _frame):
        nonlocal cancelled
        cancelled = signum

    for signum in (signal.SIGTERM, signal.SIGINT):
        old_handlers[signum] = signal.signal(signum, request_cancel)
    try:
        return run_observed(stage, command, earlier, proc, clock, sleep, spawn, output, report,
                            tracked, complete, markers, start, lambda: cancelled)
    finally:
        for signum, handler in old_handlers.items():
            signal.signal(signum, handler)


def stop_own_group(child):
    """On operator cancellation, stop only the live process group we launched.

    An unreaped living direct child's PID cannot be reused. Never target the
    reported lock-holder PID. GNU timeout handles its own ordinary deadline.
    """
    if child.poll() is not None:
        return
    for sig in (signal.SIGTERM, signal.SIGKILL):
        if child.poll() is not None:
            return
        try:
            require(os.getpgid(child.pid) == child.pid, "owned launch group changed")
            os.killpg(child.pid, sig)
        except ProcessLookupError:
            return
        try:
            child.wait(timeout=10)
            return
        except subprocess.TimeoutExpired:
            if sig == signal.SIGKILL:
                raise ValueError("owned launch did not terminate")


def run_observed(stage, command, earlier, proc, clock, sleep, spawn, output, report,
                 tracked, complete, markers, start, cancelled):
    with tempfile.TemporaryFile(mode="w+b") as log:
        child = spawn(command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        offset = 0
        next_scan = 0.0

        def scan():
            nonlocal complete
            observed, enough = descendants(child.pid, proc)
            for key, row in observed.items():
                if key not in tracked and len(tracked) >= MAX_TRACKED:
                    complete = False
                    continue
                tracked[key] = row
            complete &= enough

        def drain(max_chunks=None, *, terminal_size=None):
            nonlocal offset
            chunks = 0
            while ((max_chunks is None or chunks < max_chunks)
                   and (terminal_size is None or offset < terminal_size)):
                count = 65536 if terminal_size is None else min(65536, terminal_size - offset)
                chunk = os.pread(log.fileno(), count, offset)
                if not chunk:
                    require(terminal_size is None or offset == terminal_size,
                            "terminal command output shortened during readback")
                    return
                chunks += 1
                offset += len(chunk)
                output.write(chunk)
                output.flush()
                for pid in markers.feed(chunk):
                    if stage == "assets":
                        scan()
                        report(holder_observation(pid, child.pid, earlier, tracked,
                                                  clock() - start, "first_lock_wait", proc))

        def drain_terminal():
            # Freeze byte count after our direct child exits. Preserve every
            # completed byte, but never wait for EOF or a later orphan append.
            size = os.fstat(log.fileno()).st_size
            require(size >= offset, "terminal command output was shortened")
            drain(terminal_size=size)

        try:
            while True:
                signum = cancelled()
                if signum:
                    stop_own_group(child)
                    rc = -signum
                    drain_terminal()
                    break
                now = clock()
                if now >= next_scan:
                    scan()
                    next_scan = now + 1
                drain(16)
                rc = child.poll()
                if rc is not None:
                    # Never wait for an unrelated/orphan writer to close an fd.
                    drain_terminal()
                    break
                sleep(0.25)
        except BaseException:
            stop_own_group(child)
            raise

        elapsed = clock() - start
        disposition = outcome(rc, markers.timeout_signal, elapsed)
        if stage == "assets" and rc != 0:
            for pid in sorted(markers.reported):
                report(holder_observation(pid, child.pid, earlier, tracked, elapsed,
                                          "terminal_nonzero", proc))
        report({"stage": stage, "outcome": disposition, "exit": rc, "elapsed_ms": round(elapsed * 1000),
                "observed_descendants": len(tracked), "observed_scan_within_budget": complete,
                "lock_wait_observed": bool(markers.reported)})
        return rc, list(tracked.values())


def job_binding():
    # A job-private record only; no values from credentials or app configuration.
    require(os.environ.get("GITHUB_ACTIONS") == "true", "hosted CI invocation required")
    binding = {key: os.environ.get(key, "") for key in ("GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT", "GITHUB_JOB")}
    require(all(0 < len(v) <= 256 and re.fullmatch(r"[A-Za-z0-9_.-]+", v) for v in binding.values()),
            "invalid job binding")
    return binding


def validate_directory(path, runner_temp):
    root, directory = runner_temp.resolve(strict=True), path.resolve(strict=True)
    require(directory.parent == root and directory == path.absolute(), "guard state is not a direct private job temp directory")
    meta = directory.stat(follow_symlinks=False)
    require(stat.S_ISDIR(meta.st_mode) and meta.st_uid == os.getuid() and not meta.st_mode & 0o077,
            "unsafe private job guard directory")
    return directory


def load_state(directory, binding, stage):
    path = directory / "process-observations.json"
    if stage == "dependencies":
        require(not path.exists() and not path.is_symlink(), "prior guard state cannot be reused")
        return {"schema": 1, "job": binding, "stages": []}
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC), "rb") as handle:
        meta = os.fstat(handle.fileno())
        require(stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid()
                and not meta.st_mode & 0o077 and meta.st_nlink == 1 and meta.st_size <= MAX_STATE_BYTES,
                "unsafe earlier observation file")
        raw = handle.read(MAX_STATE_BYTES + 1)
    value = json.loads(raw)
    require(isinstance(value, dict) and set(value) == {"schema", "job", "stages"}
            and value["schema"] == 1 and value["job"] == binding
            and isinstance(value["stages"], list)
            and [x.get("name") for x in value["stages"]] == list(ORDER[:ORDER.index(stage)]),
            "earlier process observations are not from this exact job/stage sequence")
    for recorded in value["stages"]:
        require(set(recorded) == {"name", "observed"}
                and isinstance(recorded["observed"], list) and len(recorded["observed"]) <= MAX_TRACKED,
                "invalid earlier process observations")
        for row in recorded["observed"]:
            require(isinstance(row, dict) and set(row) == {"pid", "ppid", "pgrp", "session", "birth", "family", "process_state"}
                    and all(type(row[k]) is int and row[k] >= 0 for k in ("pid", "ppid", "pgrp", "session", "birth"))
                    and row["pid"] > 0 and row["birth"] > 0
                    and row["family"] in PROCESS_FAMILIES | {"other"}
                    and row["process_state"] in PROC_STATES | {"unknown"},
                    "invalid earlier process identity")
    return value


def save_state(directory, value):
    data = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    require(len(data) <= MAX_STATE_BYTES, "unbounded process observation receipt")
    with tempfile.NamedTemporaryFile(dir=directory, prefix=".observations-", delete=False) as handle:
        name = Path(handle.name)
        handle.write(data)
    try:
        os.replace(name, directory / "process-observations.json")
    finally:
        name.unlink(missing_ok=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=ORDER)
    parser.add_argument("--state-dir", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        binding = job_binding()
        directory = validate_directory(args.state_dir, Path(os.environ["RUNNER_TEMP"]))
        state = load_state(directory, binding, args.stage)
        earlier = {identity(row) for stage in state["stages"] for row in stage["observed"]}
        rc, observed = supervise(args.stage, STAGES[args.stage], earlier)
        if rc == 0:
            state["stages"].append({"name": args.stage, "observed": observed})
            save_state(directory, state)
        return rc if rc >= 0 else 128 - rc
    except (OSError, ValueError, TypeError, KeyError, AttributeError, OverflowError):
        emit({"stage": args.stage, "outcome": "guard_state_or_observation_unavailable"})
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
