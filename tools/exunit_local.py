"""Run the opt-in NewYou local verification pilot on native, isolated workers."""

import argparse
from collections import Counter
from contextlib import contextmanager
import ctypes
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

from tools import exunit_ci as ci
from tools import exunit_timing as timing
from tools.ci import cache_manifest
from tools.foundation_integrity_routing import classify_deep_application_changes


PORTS = range(55434, 55438)
CACHE_ROOTS = (Path("deps"), Path("_build"))
MIX = ("mise", "exec", "--", "mix")
DOCKER = ("docker", "--host", "unix:///var/run/docker.sock")
DEBUG_TIMES = re.compile(r"<- Ran mix ([\w.]+) in (\d+)ms")
SHA = re.compile(r"[0-9a-f]{40}")
ALLOCATION = re.compile(r"[0-9a-f]{32}")
CANCELLED = False


def output(command, cwd=None):
    return subprocess.check_output(command, cwd=cwd, text=True, timeout=60).strip()


def git(root, *args):
    return output(("git", "-C", str(root), *args))


def checkout_identity(root):
    ci.require(not git(root, "status", "--porcelain=v1", "--untracked-files=all"),
               "pilot requires a clean committed checkout")
    head, tree = git(root, "rev-parse", "HEAD", "HEAD^{tree}").splitlines()
    return {"head": head, "tree": tree}


def candidate(root):
    source = checkout_identity(root)
    remote = git(root, "ls-remote", "origin", "refs/heads/main").split()
    ci.require(len(remote) == 2 and SHA.fullmatch(remote[0]), "cannot verify origin/main")
    base = remote[0]
    ci.require(git(root, "merge-base", base, source["head"]) == base,
               "update the candidate to current origin/main before running the pilot")
    return {**source, "base": base, "origin": git(root, "remote", "get-url", "origin")}


def validate_ports(ports):
    ci.require(len(ports) in {1, 2, 4} and len(set(ports)) == len(ports)
               and all(port in PORTS for port in ports),
               "select one, two or four distinct pilot ports in 55434–55437")
    return ports


def probe_ports(ports):
    for port in ports:
        with socket.socket() as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                probe.bind(("127.0.0.1", port))
            except OSError:
                raise ValueError(f"pilot port {port} is occupied") from None


def save(path, data):
    # Callers own the enclosing directory. Concurrent timing writers lock it below.
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as handle:
        pending = Path(handle.name)
        try:
            json.dump(data, handle, sort_keys=True, indent=2)
            handle.write("\n")
            handle.flush()
            os.replace(pending, path)
        finally:
            pending.unlink(missing_ok=True)


@contextmanager
def lock(path):
    with path.open("a") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError(f"pilot state is busy: {path.name}") from None
        yield


def read_timing(path, profile):
    try:
        data = timing.validate(json.loads(path.read_text()), timing.LIFETIME)
        return data if data["profile"] == profile and data["files"] else None
    except timing.RECOVERABLE:
        return None


def publish_timing(path, profile, files, durations):
    ci.require(files.keys() == durations.keys(), "incomplete local timing cohort")
    observations = {name: {"blob": blob, "us": max(durations[name], 1)}
                    for name, blob in files.items()}
    with lock(path.with_suffix(".lock")):
        snapshot = timing.snapshot(read_timing(path, profile), profile, observations,
                                   datetime.now(timezone.utc).isoformat(),
                                   "verified local disposable TEST pilot")
        save(path, snapshot)


def cache_digest(root):
    manifest = cache_manifest.snapshot(root, CACHE_ROOTS)
    for name, entry in manifest.items():
        if entry.startswith("link:"):
            target = Path(entry.removeprefix("link:"))
            ci.require(not target.is_absolute() and (root / name).resolve().is_relative_to(root),
                       "cache has a link outside its relocatable inputs")
    return manifest


def publish_cache_manifest(root):
    save(root / "manifest.json", cache_digest(root))


def validate_cache(root):
    ci.require(cache_digest(root) == json.loads((root / "manifest.json").read_text()),
               "compiled dependency cache contents differ from manifest")


def copy_cache(source, target):
    # Reflinks are optional. Never hard-link mutable Mix data between workers.
    subprocess.run(["cp", "-a", "--reflink=auto", *(str(source / name) for name in CACHE_ROOTS),
                    str(target)], check=True)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def cache_key(root, source, runtime):
    inputs = git(root, "ls-tree", "-r", source["head"], "--", ".tool-versions", "mix.lock",
                 "mix.exs", "config", ".gitmodules", "tools/exunit_local.py", "tools/ci/cache_manifest.py")
    native = output(("cc", "--version")).splitlines()[0]
    build_env = {key: os.environ.get(key) for key in
                 ("CC", "CXX", "CFLAGS", "CXXFLAGS", "CPPFLAGS", "LDFLAGS", "RUSTFLAGS")}
    return digest([platform.platform(), runtime, native, build_env, "test", inputs])


def isolated_checkout(root, destination, source):
    # Copy refs and use the source object store only for immutable Git objects.
    subprocess.run(["git", "clone", "--quiet", "--shared", "--no-checkout", str(root), str(destination)],
                   check=True)
    git(destination, "checkout", "--quiet", "--detach", source["head"])
    ci.require(checkout_identity(destination) == {key: source[key] for key in ("head", "tree")},
               "worker checkout differs from candidate")


def pilot_env(env, work, schedulers):
    # Keep host tool caches, but reject alternate writable Mix/build paths from the shell.
    env = {key: value for key, value in env.items()
           if not key.startswith(("MIX_", "TEST_DATABASE_", "DEV_DATABASE_", "PG", "P815_", "BASH_FUNC_"))
           and key not in {"ELIXIR_ERL_OPTIONS", "ERL_AFLAGS", "ERL_ZFLAGS", "ERL_LIBS",
                           "GITHUB_ACTIONS", "PHX_SERVER", "DATABASE_URL", "BASH_ENV",
                           "NEWYOU_DISPOSABLE_TEST_ID", "DESIGN_SYSTEM_BASE_SHA"}}
    temp = work / "tmp"
    temp.mkdir(exist_ok=True)
    return {**env, "MIX_ENV": "test", "TMPDIR": str(temp), "ERL_FLAGS": f"+S {schedulers}:{schedulers}"}


def read_fields(path):
    return dict(line.split("=", 1) for line in path.read_text().splitlines())


def stop_group(child):
    if child.poll() is None:
        try:
            os.killpg(child.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass


def orphan_children(workers=()):
    # Reap exited adopted descendants promptly. Their proof owners may still be
    # checking whether the original process group is gone. Popen owns the
    # individual exit statuses of our direct workers.
    remaining = []
    for value in Path("/proc/thread-self/children").read_text().split():
        pid = int(value)
        if pid not in workers:
            try:
                if os.waitpid(pid, os.WNOHANG)[0] == 0:
                    remaining.append(pid)
            except ChildProcessError:
                pass
    return remaining


def drain_orphans():
    children = orphan_children()
    for pid in children:
        try:
            with_pid = os.pidfd_open(pid)
        except ProcessLookupError:
            continue
        try:
            signal.pidfd_send_signal(with_pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        finally:
            os.close(with_pid)
    deadline = time.monotonic() + 5
    while orphan_children() and time.monotonic() < deadline:
        time.sleep(0.05)
    return not orphan_children()


def run_commands(commands, observe=None):
    children = []
    try:
        for name, args, cwd, env, logfile in commands:
            check_cancelled()
            with logfile.open("xb") as log:
                process = subprocess.Popen(args, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                           stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            children.append((name, process, logfile))
        pending = list(children)
        worker_pids = {process.pid for _, process, _ in children}
        while pending:
            check_cancelled()
            if observe is not None:
                observe()
                orphan_children(worker_pids)
            for item in pending[:]:
                name, child, logfile = item
                status = child.poll()
                if status is not None:
                    ci.require(status == 0, f"{name} exited {status}. See {logfile}")
                    pending.remove(item)
            if pending:
                time.sleep(0.05)
        check_cancelled()
        if observe is not None and orphan_children():
            raise ValueError("worker left an owned child process after exit")
    finally:
        for _, child, _ in children:
            stop_group(child)
        for _, child, _ in children:
            try:
                child.wait(timeout=20)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()
        if observe is not None and not drain_orphans():
            print("Owned child processes remain. Run diagnostics retained.", file=sys.stderr)


def prepare_cache(root, source, state, key, schedulers, evidence, cold, sample):
    cache = state / "cache"
    cache.mkdir(exist_ok=True)
    target = cache / key
    with lock(cache / (key + ".lock")):
        result = "cold" if cold else "miss"
        if target.is_dir() and not cold:
            try:
                validate_cache(target)
                return target, "hit"
            except timing.RECOVERABLE:
                # Preserve corrupted evidence and stop using it.
                target.rename(cache / (key + ".invalid-" + evidence.name))
                result = "invalidated"
        with tempfile.TemporaryDirectory(prefix="prepare-", dir=cache) as scratch:
            scratch = Path(scratch)
            workspace = scratch / "source"
            isolated_checkout(root, workspace, source)
            env = pilot_env(os.environ, workspace, schedulers)
            env["MIX_DEBUG"] = "1"
            run_commands([("dependency preparation",
                           [*MIX, "do", "deps.get", "--check-locked", "+", "deps.compile",
                            "--warnings-as-errors", "+", "assets.setup"],
                           workspace, env, evidence / "prepare.log")], sample)
            prepared = scratch / "prepared"
            prepared.mkdir()
            for name in CACHE_ROOTS:
                (workspace / name).rename(prepared / name)
            publish_cache_manifest(prepared)
            if cold and target.exists():
                prepared.rename(evidence / "cold-build")
                return evidence / "cold-build", result
            prepared.rename(target)
            return target, result


def command(source, work, evidence, port, schedulers, args, env, *, prepare=False):
    env = pilot_env(env, work, schedulers)
    env.update(NEWYOU_DISPOSABLE_TEST_EVIDENCE=str(evidence / "database"),
               NEWYOU_DISPOSABLE_TEST_PREPARE=str(prepare).lower(),
               DESIGN_SYSTEM_BASE_SHA=source["base"])
    if not prepare:
        env["MIX_DEBUG"] = "1"
    return (evidence.name, ["bash", "tools/disposable_test.sh", str(port), "--", "mix", *args],
            work, env, evidence / "worker.log")


def fresh_worker(root, source, scratch, cache, name):
    work = scratch / name
    isolated_checkout(root, work, source)
    copy_cache(cache, work)
    return work


def wrapper_evidence(path, port):
    location = path / "database"
    allocation = read_fields(location / "allocation.log")
    result = read_fields(location / "finished.log")
    mark = allocation["execution"]
    ci.require(result["status"] == "0" and ALLOCATION.fullmatch(mark)
               and allocation["name"] == f"newyou-test-{mark}"
               and allocation["port"] == str(port) and re.fullmatch(r"[0-9a-f]{64}", allocation["container"]),
               "missing or mismatched disposable worker cleanup evidence")
    rows = output((*DOCKER, "ps", "-aq", "--filter", f"label=io.newyou.disposable-test={mark}"))
    ci.require(not rows, "disposable worker database still exists after cleanup")
    stamp = read_fields(location / "timing.log")
    stats = (location / "postgres-stats.json").read_text().strip()
    phases = {}
    for task, ms in DEBUG_TIMES.findall((path / "worker.log").read_text(errors="replace")):
        phases[task] = phases.get(task, 0) + int(ms)
    return {"allocation": mark, "port": port, "mix_ms": phases,
            "postgres": json.loads(stats) if stats else None,
            "startup_seconds": float(stamp["ready"]) - float(stamp["started"]),
            "mix_seconds": float(stamp["mix_finished"]) - float(stamp["ready"]),
            "cleanup_seconds": float(result["finished"]) - float(stamp["mix_finished"])}


def resources():
    mem = {key: int(rest.split()[0]) for key, rest in
           (row.split(":", 1) for row in Path("/proc/meminfo").read_text().splitlines())}
    cpu = list(map(int, Path("/proc/stat").read_text().splitlines()[0].split()[1:9]))
    io = [row.split()[3:] for row in Path("/proc/diskstats").read_text().splitlines()
          if re.search(r"\s(?:nvme\d+n\d+|sd[a-z]+|vd[a-z]+)\s", row)]
    return {"load_1": os.getloadavg()[0], "ram_available_kib": mem["MemAvailable"],
            "swap_free_kib": mem["SwapFree"], "cpu_busy_ticks": sum(cpu) - cpu[3] - cpu[4],
            "cpu_total_ticks": sum(cpu), "io_wait_ticks": cpu[4],
            "disk_sectors_read": sum(int(row[2]) for row in io),
            "disk_sectors_written": sum(int(row[6]) for row in io)}


def pilot(root, state, evidence, source, args, started, admission_seconds):
    ports = validate_ports(args.ports)
    probe_ports(ports)
    subprocess.run(["devcore-project", "doctor"], cwd=root, check=True)
    output((*DOCKER, "version", "--format", "{{.Server.Version}}"))
    runtime = output(("mise", "exec", "--", "elixir", "--version"), root)
    cpus = len(os.sched_getaffinity(0))
    schedulers = max(1, min(6, cpus // len(ports)))
    profile = {"cpu": platform.processor(), "platform": platform.platform(), "cpus": cpus,
               "runtime": runtime.splitlines(), "workers": len(ports), "schedulers": schedulers,
               "postgres": "18.6", "graph": hashlib.sha256((root / "mix.lock").read_bytes()).hexdigest()}
    before = resources()
    print(f"Pilot {len(ports)} worker(s), {schedulers} schedulers each. Evidence: {evidence}", flush=True)
    save(evidence / "run.json", {"candidate": source, "seed": args.seed, "ports": ports,
                                 "profile": profile, "workstation_start": before})
    ram_floor = before["ram_available_kib"]
    swap_floor = before["swap_free_kib"]
    peak_load = before["load_1"]
    sampled = 0.0

    def sample():
        nonlocal sampled, ram_floor, swap_floor, peak_load
        now = time.monotonic()
        if now - sampled >= 1:
            row = resources()
            ram_floor = min(ram_floor, row["ram_available_kib"])
            swap_floor = min(swap_floor, row["swap_free_kib"])
            peak_load = max(peak_load, row["load_1"])
            sampled = now

    key = cache_key(root, source, runtime)
    prepare_started = time.monotonic()
    cache, hit = prepare_cache(root, source, state, key, schedulers, evidence, args.cold, sample)
    preparation = time.monotonic() - prepare_started
    print(f"Compiled dependency cache: {hit}. Running static checks and inventory discovery.", flush=True)
    timing_path = state / f"timing-{digest(profile)}.json"
    timing_source = read_timing(timing_path, profile)
    changed = git(root, "diff", "--name-only", "--no-renames", source["base"], source["head"]).splitlines()
    deep_required = args.deep or classify_deep_application_changes(changed)

    # Chromium puts a Unix socket below TMPDIR. It must remain short even when
    # the developer's home directory or XDG cache path is long.
    with tempfile.TemporaryDirectory(prefix="ny-local-", dir="/tmp") as scratch:
        scratch = Path(scratch)
        control = evidence / "control"
        control.mkdir()
        work = fresh_worker(root, source, scratch, cache, "control")
        discover, env = ci.event_command(control / "events.jsonl", "discover", args.seed)
        control_args = ["do", "check.static", "+"]
        if deep_required:
            control_args.extend(("check.deep", "+"))
        control_args.extend(discover)
        run_commands([command(source, work, control, ports[0], schedulers, control_args, env)], sample)
        control_result = wrapper_evidence(control, ports[0])
        ci.require(checkout_identity(work)["head"] == source["head"], "discovery checkout drifted")
        expected, _, _ = ci.observe(ci.read_events(control / "events.jsonl"), "discover", args.seed)
        files = ci.fingerprint({identity[0] for identity in expected})
        snapshot = timing_source or timing.read_bootstrap(root / ci.BOOTSTRAP)
        weights, counts = timing.weights(files, snapshot)
        groups, predicted = ci.allocate(weights, len(ports))
        save(evidence / "plan.json", {"candidate": source, "seed": args.seed, "cache_key": key,
                                      "identities": sorted(expected), "groups": groups,
                                      "predicted_us": predicted, "weight_counts": counts,
                                      "timing_source": (snapshot or {}).get("provenance", "positive fallback")})
        commands = []
        workers = []
        for number, (port, group) in enumerate(zip(ports, groups), 1):
            shard = evidence / f"shard-{number}"
            shard.mkdir()
            work = fresh_worker(root, source, scratch, cache, shard.name)
            ci.require(all((work / file).is_file() for file in group), "missing assigned test file")
            test, env = ci.event_command(shard / "events.jsonl", "execute", args.seed, group)
            commands.append(command(source, work, shard, port, schedulers, test, env, prepare=True))
            workers.append((work, shard, port))
        print(f"Discovered {len(expected)} identities in {len(files)} files. Starting shards.", flush=True)
        execution = time.monotonic()
        run_commands(commands, sample)
        execution = time.monotonic() - execution
        union, durations, allocations, summaries = Counter(), {}, {control_result["allocation"]}, []
        for number, (work, shard, port) in enumerate(workers, 1):
            ci.require(checkout_identity(work)["head"] == source["head"], f"shard {number} source drift")
            info = wrapper_evidence(shard, port)
            ci.require(info["allocation"] not in allocations, "reused disposable worker database")
            allocations.add(info["allocation"])
            rows = ci.read_events(shard / "events.jsonl")
            actual, shard_durations, suite = ci.observe_shard(rows, args.seed, expected, groups[number - 1], number)
            union.update(actual)
            durations.update(shard_durations)
            summaries.append({**info, "tests": len(actual), "exunit": suite["timings"],
                              "actual_file_us": sum(shard_durations.values())})
        ci.require(union == expected, "full execution differs from independent inventory")
    if cache.parent == evidence:
        shutil.rmtree(cache)
    summary = {"candidate": source, "seed": args.seed, "tests": len(union), "admission_seconds": admission_seconds,
               "counts": counts, "cache": hit, "preparation_seconds": preparation, "deep": deep_required,
               "control": control_result, "execution_seconds": execution, "shards": summaries,
               "ram_available_floor_kib": ram_floor, "swap_free_floor_kib": swap_floor,
               "peak_load_1": peak_load, "workstation_end": resources(), "wall_seconds": time.monotonic() - started}
    # Keep measured performance for a completed cohort even if the freshness
    # check rejects it. Only result.json represents successful pilot evidence.
    save(evidence / "measurements.json", summary)
    ci.require(candidate(root) == source, "candidate or origin/main changed during the pilot")
    check_cancelled()
    summary["wall_seconds"] = time.monotonic() - started
    save(evidence / "result.json", {**summary, "status": "verified-pilot"})
    try:
        publish_timing(timing_path, profile, files, durations)
    except (OSError, ValueError) as error:
        print(f"Pilot verified. Could not update advisory timings: {error}", file=sys.stderr)
    print(f"Verified {len(union)} tests in {summary['wall_seconds']:.1f}s. {evidence / 'result.json'}")


def interrupt(_signal, _frame):
    global CANCELLED
    CANCELLED = True


def check_cancelled():
    # Observe cancellation only after recording newly launched processes.
    if CANCELLED:
        raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ports", nargs="+", type=int, required=True, help="one, two or four explicit pilot ports")
    parser.add_argument("--seed", type=int, required=True, help="common ExUnit seed for the run")
    parser.add_argument("--cold", action="store_true", help="prepare fresh build inputs without deleting existing cache")
    parser.add_argument("--deep", action="store_true", help="also run the canonical deep check")
    args = parser.parse_args()
    os.umask(0o077)
    evidence = None
    started = time.monotonic()
    try:
        root = Path.cwd()
        ci.require(Path(git(root, "rev-parse", "--show-toplevel")) == root, "run from the checkout root")
        ci.require(0 <= args.seed <= 1_000_000, "seed must be between 0 and 1000000")
        ci.require(sys.platform == "linux", "pilot process ownership requires Linux")
        ci.require(ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) == 0, "cannot supervise owned descendants")
        source = candidate(root)
        state = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "newyou" / "exunit-local-v1"
        state.mkdir(mode=0o700, parents=True, exist_ok=True)
        ci.require(state.is_absolute() and state.resolve() == state and state.stat().st_uid == os.getuid()
                   and state.stat().st_mode & 0o077 == 0, "pilot state must be a private directory")
        # One pilot per checkout. Docker still owns the actual bind across checkouts.
        admission = time.monotonic()
        with lock(state / ("checkout-" + digest(str(root)) + ".lock")):
            evidence = Path(tempfile.mkdtemp(prefix="run-", dir=state))
            signal.signal(signal.SIGINT, interrupt)
            signal.signal(signal.SIGTERM, interrupt)
            pilot(root, state, evidence, source, args, started, time.monotonic() - admission)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, KeyboardInterrupt) as error:
        print(f"Local pilot failed: {error or type(error).__name__}", file=sys.stderr)
        if evidence:
            print(f"Diagnostics retained at {evidence}", file=sys.stderr)
        return 130 if isinstance(error, KeyboardInterrupt) else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
