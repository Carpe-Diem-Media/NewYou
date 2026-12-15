"""Plan and verify complete, independently discovered ExUnit execution."""

import argparse
from collections import Counter
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time

from tools import exunit_timing as timing

SHARDS = 8
CAPACITY = "Application CI / "
JOB_METADATA_RETRY_DELAYS = (2, 4, 8)
BOOTSTRAP = Path("tools/ci/exunit-bootstrap.json")
TEST_FILE = re.compile(r"test/(?:[\w.-]+/)*[\w.-]+_test\.exs", re.ASCII)
PAYSTACK_SCENARIOS = {
    "fast": ["diagnostic_migration", "exhausted", "legacy", "webhook_commit_failure",
             "webhook_first", "concurrent_confirmation", "restart_recovery",
             "temporary_verify_failures", "shared_verify_cooldown", "provider_identity_and_schema",
             "failure_evidence", "initialize_failure", "initialize_write_failure"],
    "worker": ["verify_worker_exit"],
    "postgres": ["unattended_recovery"],
    "repo-exit": ["unexpected_repo_exit"],
}
PAYSTACK_JOBS = {"fast": "Paystack fast proof", "worker": "Paystack worker recovery",
                 "postgres": "Paystack PostgreSQL recovery",
                 "repo-exit": "Paystack unexpected Repo recovery"}


def verify_paystack_scenarios(expected, observed):
    require(set(observed) == set(expected), "wrong Paystack proof lanes")
    for lane, names in expected.items():
        require(observed[lane] == names, f"{lane}: wrong scenario evidence or ordering")
    return True


def capture_paystack(directory, lane):
    require(lane in PAYSTACK_SCENARIOS, "invalid Paystack proof lane")
    binding = candidate()
    directory.mkdir()
    process = subprocess.Popen(["bash", "test/proof/well190_dev_checkout.sh", "--ci", lane],
                               stdout=subprocess.PIPE, text=True, bufsize=1, start_new_session=True)
    scenarios = []
    try:
        for line in process.stdout:
            print(line, end="", flush=True)
            if line.startswith("WELL226_SCENARIO "):
                match = re.fullmatch(r"WELL226_SCENARIO ([a-z_]+) ([0-9]+)\n", line)
                require(match is not None, "malformed scenario result")
                scenarios.append({"name": match[1], "milliseconds": int(match[2])})
        status = process.wait()
        require(status == 0, f"Paystack proof launcher exited with status {status}")
    finally:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            process.wait()
        process.stdout.close()
    verify_paystack_scenarios({lane: PAYSTACK_SCENARIOS[lane]},
                              {lane: [row["name"] for row in scenarios]})
    (directory / "job.json").write_text(json.dumps({**binding, "runner": os.environ["RUNNER_NAME"],
        "allocation": os.environ["CI_TEST_DATABASE_ID"], "cache_result": os.environ["CI_TEST_CACHE_RESULT"]}))
    (directory / "scenarios.json").write_text(json.dumps(scenarios))


WORKLOAD_JOB = "Integrated workload proof"
WORKLOAD_FILE = "test/new_you/commerce/integrated_workload_test.exs"
WORKLOAD_TEST = "test IW-01–04 signed replay overlaps a claim race and a reserved Verify interruption"


def verify_workload_events(path):
    declared, _, _ = observe(read_events(path), "execute", 288)
    expected = (WORKLOAD_FILE, "NewYou.Commerce.IntegratedWorkloadTest", WORKLOAD_TEST, "")
    require(declared[expected] == 1, "missing integrated workload execution")


def capture_workload(directory):
    binding = candidate()
    directory.mkdir()
    env = dict(os.environ, NEWYOU_CI_TEST_MODE="execute",
               NEWYOU_CI_TEST_EVENTS=str((directory / "events.jsonl").resolve()))
    env.pop("GH_TOKEN", None)
    subprocess.run(["bash", "test/proof/well288_workload.sh"], env=env, check=True)
    verify_workload_events(directory / "events.jsonl")
    (directory / "job.json").write_text(json.dumps({**binding, "runner": os.environ["RUNNER_NAME"],
        "allocation": os.environ["CI_TEST_DATABASE_ID"]}))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def github(*args):
    return json.loads(subprocess.check_output(["gh", "api", *args], timeout=45))


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def test_file(path):
    return isinstance(path, str) and TEST_FILE.fullmatch(path) and ".." not in Path(path).parts


def allocate(weights, count=SHARDS):
    """Assign longest files first with stable path and shard tie breaking."""
    require(len(weights) >= count > 0, "expected at least one file per shard")
    require(all(test_file(file) and type(weight) is int and weight > 0
                for file, weight in weights.items()), "invalid scheduling weights")
    shards = [[] for _ in range(count)]
    loads = [0] * count
    for file in sorted(weights, key=lambda file: (-weights[file], file)):
        index = min(range(count), key=lambda index: (loads[index], index))
        shards[index].append(file)
        loads[index] += weights[file]
    return [sorted(shard) for shard in shards], loads


def read_events(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def identity(row):
    file, module, name, parameter = row["identity"]
    require(test_file(file) and isinstance(module, str) and module
            and isinstance(name, str) and name
            and re.fullmatch(r"(?:[0-9a-f]{64})?", parameter), "invalid test identity")
    return file, module, name, parameter


def observe(rows, mode, seed):
    require(rows and rows[-1]["kind"] == "suite", "missing suite completion")
    suite = rows[-1]
    require(suite["mode"] == mode and suite["seed"] == seed
            and type(suite["max_cases"]) is int and suite["max_cases"] > 0,
            "wrong ExUnit mode, seed or scheduler settings")
    declared = Counter()
    finished = Counter()
    file_times = Counter()
    for row in rows[:-1]:
        kind = row["kind"]
        if kind == "declared":
            declared[identity(row)] += 1
            continue
        require(mode == "execute" and kind in {"finished", "module"},
                "unexpected event for ExUnit mode")
        require(row["status"] == "passed", f"unexpected ExUnit {row['status']} evidence")
        require(type(row["us"]) is int and row["us"] >= 0, "invalid ExUnit duration")
        if kind == "finished":
            finished[identity(row)] += 1
        else:
            require(test_file(row["file"]), "invalid timing file")
            file_times[row["file"]] += row["us"]
    require(declared and all(n == 1 for n in declared.values()), "empty or duplicate registration")
    if mode == "execute":
        require(finished == declared, "execution differs from declared test identities")
        require(set(file_times) == {key[0] for key in declared}, "incomplete module timings")
    return declared, file_times, suite


def observe_shard(rows, seed, expected, files, number):
    observed, durations, suite = observe(rows, "execute", seed)
    require(observed == Counter({key: count for key, count in expected.items() if key[0] in files}),
            f"shard {number}: executed identities differ from assignment")
    return observed, durations, suite


def candidate():
    sha = git("rev-parse", "HEAD")
    require(sha == os.environ["GITHUB_SHA"], "checkout differs from workflow candidate")
    base, head = git("rev-parse", "HEAD^1", "HEAD^2").splitlines()
    require(base == os.environ["CI_BASE"] and head == os.environ["CI_HEAD"],
            "checkout parents differ from PR base and head")
    return {"sha": sha, "tree": git("rev-parse", "HEAD^{tree}"), "base": base, "head": head,
            "repository": os.environ["GITHUB_REPOSITORY"], "pr": int(os.environ["CI_PR"]),
            "run": int(os.environ["GITHUB_RUN_ID"]),
            "attempt": int(os.environ["GITHUB_RUN_ATTEMPT"])}


def runner():
    return {
        "provider": os.environ["RUNNER_ENVIRONMENT"],
        "image": os.environ.get("ImageOS", "") + "-" + os.environ.get("ImageVersion", ""),
        "arch": os.environ["RUNNER_ARCH"],
        "cpus": len(os.sched_getaffinity(0)),
        "postgres": os.environ["CI_TEST_POSTGRES_VERSION"],
        "beam": subprocess.check_output(["elixir", "--version"], text=True).splitlines(),
    }


def compatibility(machine, max_cases):
    return {**machine, "max_cases": max_cases,
            "graph": hashlib.sha256(Path("mix.lock").read_bytes()).hexdigest()}


def capture(directory, mode, seed, files=()):
    require(not os.environ.get("MIX_TEST_PARTITION"), "unexpected partition environment")
    require(os.environ.get("MIX_ENV") == "test", "CI requires MIX_ENV=test")
    require(all(test_file(file) and Path(file).is_file() for file in files),
            "invalid shard files")
    directory.mkdir()
    envelope = {**candidate(), "seed": seed, "runner": os.environ["RUNNER_NAME"],
                "profile": runner(), "allocation": os.environ["CI_TEST_DATABASE_ID"],
                "cache_key": os.environ["CI_TEST_CACHE_KEY"],
                "cache_result": os.environ["CI_TEST_CACHE_RESULT"]}
    (directory / "job.json").write_text(json.dumps(envelope))
    args, env = event_command(directory / "events.jsonl", mode, seed, files)
    subprocess.run(["mix", *args], env=env, check=True,
                   stdout=sys.stderr if mode == "discover" else None)


def event_command(output, mode, seed, files=()):
    require(not os.environ.get("MIX_TEST_PARTITION"), "unexpected partition environment")
    env = dict(os.environ, NEWYOU_CI_TEST_MODE=mode,
               NEWYOU_CI_TEST_EVENTS=str(output))
    env.pop("GH_TOKEN", None)
    args = ["--seed", str(seed), "--formatter", "ExUnit.CLIFormatter",
            "--formatter", "NewYou.CIExUnitFormatter"]
    if mode == "discover":
        args.append("--dry-run")
    else:
        require(files, "empty shard")
    return ["test", *args, *files], env


def fingerprint(files):
    entries = {}
    for line in git("ls-tree", "-r", "HEAD", "test").splitlines():
        meta, path = line.split("\t", 1)
        mode, kind, sha = meta.split()
        if kind == "blob" and mode in {"100644", "100755"} and path in files:
            entries[path] = sha
    require(set(entries) == set(files), "untracked or unsupported registered test file")
    return entries


def plan(directory, seed):
    capture(directory, "discover", seed)
    declared, _, suite = observe(read_events(directory / "events.jsonl"), "discover", seed)
    meta = json.loads((directory / "job.json").read_text())
    files = fingerprint({key[0] for key in declared})
    profile = compatibility(meta["profile"], suite["max_cases"])
    snapshot, source = timing.trusted_snapshot(github, meta["repository"], meta["base"], profile)
    if snapshot is None:
        snapshot = timing.read_bootstrap(BOOTSTRAP)
        source = f"{snapshot['provenance']} ({source})" if snapshot else f"positive fallback ({source})"
    weights, counts = timing.weights(files, snapshot)
    shards, predicted = allocate(weights)
    manifest = {"seed": seed, "files": files, "identities": sorted(declared), "shards": shards,
                "predicted": predicted, "source": source, "weight_counts": counts,
                "timing_generated_at": snapshot["generated_at"] if snapshot else None,
                "profile": profile}
    (directory / "plan.json").write_text(json.dumps(manifest))
    matrix = {"include": [{"shard": n, "files": group}
                          for n, group in enumerate(shards, 1)]}
    print("matrix=" + json.dumps(matrix, separators=(",", ":")))


def timestamp(value):
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    return parsed if parsed.tzinfo is not None else None


def seconds(start, finish):
    start, finish = timestamp(start), timestamp(finish)
    if start is None or finish is None or finish < start:
        return None
    return (finish - start).total_seconds()


def phase_seconds(steps, name):
    step = steps.get(name, {})
    return seconds(step.get("started_at"), step.get("completed_at"))


def format_seconds(value):
    return "unavailable" if value is None else f"{value:.0f}"


def exact_attempt_jobs(api, binding):
    """Wait briefly for missing job fields using complete snapshots of one attempt."""
    endpoint = f"{api}/attempts/{binding['attempt']}/jobs?per_page=100"
    proof_jobs = {*PAYSTACK_JOBS.values(), WORKLOAD_JOB, "Discover application tests",
                  *(f"Test shard {n}" for n in range(1, SHARDS + 1))}
    required_jobs = proof_jobs | {"Static application checks", "DEV environment exclusion",
                                  "PROD environment exclusion"}
    expected = {"conclusion": "success", "run_id": binding["run"],
                "run_attempt": binding["attempt"], "head_sha": binding["head"]}
    for delay in (*JOB_METADATA_RETRY_DELAYS, None):
        jobs = unique(github(endpoint)["jobs"], "name")
        incomplete = []
        for name in sorted(required_jobs):
            job = jobs.get(CAPACITY + name, {})
            missing = []
            for field, value in expected.items():
                observed = job.get(field)
                if observed is None:
                    missing.append(field)
                else:
                    require(type(observed) is type(value) and observed == value,
                            f"{name}: failed or stale job ({field})")
            if name in proof_jobs:
                for field, valid in (
                    ("id", lambda value: type(value) is int and value > 0),
                    ("runner_name", lambda value: isinstance(value, str) and bool(value)),
                    ("started_at", lambda value: timestamp(value) is not None),
                    ("completed_at", lambda value: timestamp(value) is not None),
                ):
                    observed = job.get(field)
                    if observed is None:
                        missing.append(field)
                    else:
                        require(valid(observed), f"{name}: invalid job metadata ({field})")
                if job.get("started_at") is not None and job.get("completed_at") is not None:
                    require(seconds(job["started_at"], job["completed_at"]) is not None,
                            f"{name}: invalid job execution window")
            if missing:
                incomplete.append(f"{name} ({', '.join(missing)})")
        if not incomplete:
            return jobs
        # Never combine jobs across reads or accept a different attempt.
        require(delay is not None,
                "incomplete exact-attempt job metadata: " + "; ".join(incomplete))
        time.sleep(delay)


def verified_job(evidence, jobs, artifacts, name, key, binding):
    job = jobs.get(CAPACITY + name)
    rerun = f"Run all jobs together for complete evidence (attempt {binding['attempt']})."
    require(job is not None, f"{name}: missing job. {rerun}")
    require(job["conclusion"] == "success" and job["run_id"] == binding["run"]
            and job["run_attempt"] == binding["attempt"] and job["head_sha"] == binding["head"],
            f"{name}: missing, failed or stale job")
    artifact = artifacts.get(key)
    require(artifact is not None, f"{name}: missing artifact {key}. {rerun}")
    origin = artifact["workflow_run"]
    started = timestamp(job.get("started_at"))
    completed = timestamp(job.get("completed_at"))
    created = timestamp(artifact.get("created_at"))
    require(origin["id"] == binding["run"] and origin["head_sha"] == binding["head"]
            and origin["repository_id"] == int(os.environ["GITHUB_REPOSITORY_ID"])
            and origin["head_repository_id"] == int(os.environ["CI_HEAD_REPOSITORY"])
            and artifact.get("expired") is False
            and started is not None and completed is not None and created is not None
            and started <= created <= completed,
            f"{name}: artifact is stale or has the wrong origin")
    path = evidence / key
    metadata = path / "job.json"
    require(metadata.is_file(), f"{name}: missing downloaded metadata for {key}. {rerun}")
    env = json.loads(metadata.read_text())
    require(all(env.get(field) == value for field, value in binding.items())
            and env["runner"] == job["runner_name"], f"{name}: wrong execution binding")
    return path, job, env


def unique(rows, key):
    result = {row[key]: row for row in rows}
    require(len(result) == len(rows), f"duplicate {key} metadata")
    return result


def verify(directory, report):
    binding = candidate()
    repo, run, attempt = (binding[k] for k in ("repository", "run", "attempt"))
    api = f"repos/{repo}/actions/runs/{run}"
    jobs = exact_attempt_jobs(api, binding)
    artifacts = unique(github(f"{api}/artifacts?per_page=100")["artifacts"], "name")
    suffix = f"-attempt-{attempt}"
    expected_proof_artifacts = {f"paystack-proof-{lane}" + suffix for lane in PAYSTACK_JOBS}
    require({name for name in artifacts if name.startswith("paystack-proof-") and name.endswith(suffix)}
            == expected_proof_artifacts, "wrong Paystack artifact set")
    require({name for name in jobs if name.startswith(CAPACITY + "Paystack ")}
            == {CAPACITY + name for name in PAYSTACK_JOBS.values()}, "wrong Paystack job set")
    proof_results = {}
    proof_allocations = set()
    proof_timings = {}
    for lane, name in PAYSTACK_JOBS.items():
        path, job, env = verified_job(directory, jobs, artifacts, name,
                                      f"paystack-proof-{lane}" + suffix, binding)
        require(env["allocation"] not in proof_allocations, "reused Paystack database allocation")
        proof_allocations.add(env["allocation"])
        rows = json.loads((path / "scenarios.json").read_text())
        require(isinstance(rows, list) and all(isinstance(row, dict)
                and set(row) == {"name", "milliseconds"} and type(row["milliseconds"]) is int
                and row["milliseconds"] >= 0 for row in rows), "invalid Paystack scenario evidence")
        proof_results[lane] = [row["name"] for row in rows]
        steps = unique(job.get("steps") or [], "name")
        proof_timings[lane] = {"scenarios": rows, "cache_result": env["cache_result"],
                               "queue_seconds": seconds(job.get("created_at"), job["started_at"]),
                               "runner_seconds": seconds(job["started_at"], job["completed_at"]),
                               "prepare_seconds": phase_seconds(steps, "Prepare isolated test environment"),
                               "compile_seconds": phase_seconds(steps, "Compile DEV candidate"),
                               "proof_seconds": phase_seconds(steps, "Run isolated Paystack proof")}
    verify_paystack_scenarios(PAYSTACK_SCENARIOS, proof_results)
    path, _, env = verified_job(directory, jobs, artifacts, WORKLOAD_JOB,
                                "workload-proof" + suffix, binding)
    require(env["allocation"] not in proof_allocations, "reused workload database allocation")
    proof_allocations.add(env["allocation"])
    verify_workload_events(path / "events.jsonl")
    path, discovery, _ = verified_job(directory, jobs, artifacts, "Discover application tests",
                                      "application-evidence-plan" + suffix, binding)
    manifest = json.loads((path / "plan.json").read_text())
    seed = manifest["seed"]
    expected, _, _ = observe(read_events(path / "events.jsonl"), "discover", seed)
    require(expected == Counter(map(tuple, manifest["identities"])), "planner inventory drift")
    require(fingerprint({key[0] for key in expected}) == manifest["files"], "wrong file inventory")
    groups = manifest["shards"]
    require(len(groups) == SHARDS and all(groups)
            and Counter(file for group in groups for file in group) == Counter(manifest["files"].keys()),
            "assignment does not cover each declared file exactly once")
    require({name for name in jobs if name.startswith(CAPACITY + "Test shard ")}
            == {CAPACITY + f"Test shard {n}" for n in range(1, SHARDS + 1)}, "wrong shard job set")
    allocations = set(proof_allocations)
    union = Counter()
    micros = {}
    summaries = []
    profiles = []
    for n, files in enumerate(groups, 1):
        path, job, env = verified_job(directory, jobs, artifacts, f"Test shard {n}",
                                      f"application-evidence-{n}" + suffix, binding)
        require(env["seed"] == seed and env["allocation"] not in allocations,
                "wrong seed or reused database allocation")
        allocations.add(env["allocation"])
        observed, durations, suite = observe_shard(read_events(path / "events.jsonl"), seed, expected, files, n)
        union.update(observed)
        micros.update(durations)
        profiles.append(compatibility(env["profile"], suite["max_cases"]))
        steps = unique(job.get("steps") or [], "name")
        summaries.append({"shard": n, "job": job["id"],
                          "predicted_us": manifest["predicted"][n - 1],
                          "actual_us": sum(durations.values()),
                          "execution_us": suite["timings"]["run"],
                          "queue_seconds": seconds(job.get("created_at"), job["started_at"]),
                          "runner_seconds": seconds(job["started_at"], job["completed_at"]),
                          "prepare_seconds": phase_seconds(steps, "Prepare isolated test environment"),
                          "cache_key": env["cache_key"], "cache_result": env["cache_result"]})
    require(union == expected, "full execution differs from independent inventory")
    elapsed = [s["runner_seconds"] for s in summaries]
    result = {**binding, "version": 1, "verdict": "complete", "seed": seed, "tests": len(expected),
              "profile": profiles[0], "comparable": all(p == profiles[0] for p in profiles)
              and bool(profiles[0]["image"].split("-", 1)[-1]),
              "weights": manifest["weight_counts"], "timing_source": manifest["source"],
              "timing_generated_at": manifest["timing_generated_at"],
              "files": {file: {"blob": blob, "us": max(1, micros[file])}
                        for file, blob in manifest["files"].items()},
              "shards": summaries, "paystack": proof_timings,
              "fastest_seconds": min(elapsed), "slowest_seconds": max(elapsed),
              "runner_minutes": round(sum(elapsed) / 60, 2),
              "discovery_seconds": seconds(discovery["started_at"], discovery["completed_at"])}
    report.write_text(json.dumps(result, sort_keys=True))
    lines = [
        f"Complete coverage: {len(expected)} tests in {len(micros)} files.",
        f"Timing source: {manifest['source']}. Snapshot date: {manifest['timing_generated_at']}.",
        f"Scheduling files: {manifest['weight_counts']}.",
        f"Runner seconds: {min(elapsed):.0f}–{max(elapsed):.0f} "
        f"({max(elapsed) - min(elapsed):.0f}s spread). {result['runner_minutes']} runner-minutes.",
        "", "| Shard | Predicted s | File s | ExUnit s | Queue s | Setup s | Cache |",
        "| --- | ---: | ---: | ---: | ---: | ---: | --- |",
    ]
    lines.extend(f"| {s['shard']} | {s['predicted_us']/1e6:.1f} | {s['actual_us']/1e6:.1f} "
                 f"| {s['execution_us']/1e6:.1f} | {format_seconds(s['queue_seconds'])} "
                 f"| {format_seconds(s['prepare_seconds'])} | {s['cache_result']} |" for s in summaries)
    print("\n".join(lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("plan", "execute"):
        command = sub.add_parser(name)
        command.add_argument("directory", type=Path)
        command.add_argument("seed", type=int)
        if name == "execute":
            command.add_argument("files", type=json.loads)
    check = sub.add_parser("verify")
    check.add_argument("directory", type=Path)
    check.add_argument("report", type=Path)
    workload = sub.add_parser("workload")
    workload.add_argument("directory", type=Path)
    proof = sub.add_parser("paystack")
    proof.add_argument("directory", type=Path)
    proof.add_argument("lane", choices=PAYSTACK_SCENARIOS)
    args = parser.parse_args()
    if args.command == "plan":
        plan(args.directory, args.seed)
    elif args.command == "execute":
        capture(args.directory, "execute", args.seed, args.files)
    elif args.command == "workload":
        capture_workload(args.directory)
    elif args.command == "paystack":
        capture_paystack(args.directory, args.lane)
    else:
        verify(args.directory, args.report)


if __name__ == "__main__":
    main()
