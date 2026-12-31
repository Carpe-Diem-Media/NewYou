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

from tools import ci_pair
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


STUDIO_JOB = "Studio committed-state proof"
STUDIO_FILE = "test/new_you/programmes/studio_proof_test.exs"
STUDIO_MODULE = "NewYou.StudioProof"
STUDIO_PORT = 56569
STUDIO_SEED = 569
# Explicit accepted S2-S5 identities, not merely a matching test count.
STUDIO_NAMES = (
    "S4: setup is stable and does not permit anonymous reads or writes",
    "S2: an unused decision binds its original approver and expires before issuance",
    "S2: no earlier pending decision survives another approver's assignment and narrowing",
    "S2: matching actor with alternate operation or target cannot approve, issue, revoke or replay",
    "S5: a sustained Audit outage preserves known E1 rejections and leaves uncertainty open",
    "S5: a missing denial outcome is recoverable without repeating either protected operation",
    "S5: manager provisioning binds the requested scope before assignment and on denial",
    "S3/S5: withdrawal, lost acknowledgement, independent reissue and single recovery",
    "S4: PostgreSQL orders the owner write and revocation in both directions",
    "S4: manager scope and Programme state change under a blocked request",
    "S3: losing structural eligibility bars access but never prevents narrowing",
    "S4/S5: final boundary denies elapsed assignment, elevation or disabled entry",
    "S2/S3: superseded decisions, self approval, self revocation and lost management scope",
    "S3: every protected operation requires its own current staff authority",
    "S3: no staff privilege from another session, inactive MFA, old step-up or stale session",
    "S4: actual lock wait crosses the grant and step-up boundaries",
    "S2: approval alone cannot author and assignment is scoped to one Programme",
)
STUDIO_CONTROLS = {
    "wrong_marker_rejected": True, "protected_port_rejected": True, "marker_absent_disabled": True,
}


def studio_identities():
    return Counter((STUDIO_FILE, STUDIO_MODULE, f"test {name}", "") for name in STUDIO_NAMES)


def studio_inventory(discovery, execution):
    expected = studio_identities()
    declared, _, _ = observe(discovery, "discover", STUDIO_SEED)
    executed, _, _ = observe(execution, "execute", STUDIO_SEED)
    require(declared == executed == expected and len(expected) == 17,
            "Studio proof did not discover and pass every expected committed-state identity exactly once")
    return hashlib.sha256(json.dumps(sorted(expected), separators=(",", ":")).encode()).hexdigest()


def studio_controls():
    # The child sees its verified, dedicated fixture only. LocalConfig remains
    # the production TEST boundary; we exercise it, not another marker parser.
    marker = os.environ["NEWYOU_DISPOSABLE_TEST_ID"]
    command = ["mix", "run", "--no-compile", "--no-start", "-e"]
    unexpected = 'raise "Studio negative control accepted"'
    invalid_marker = "0" * 32 if marker != "0" * 32 else "1" * 32
    for change in ({"NEWYOU_DISPOSABLE_TEST_ID": invalid_marker}, {"TEST_DATABASE_PORT": "55433"}):
        result = subprocess.run([*command, "NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test)); " + unexpected],
                                env={**os.environ, **change}, text=True, capture_output=True, timeout=60)
        require(result.returncode != 0
                and "Disposable TEST database identity could not be verified" in result.stderr + result.stdout
                and "Studio negative control accepted" not in result.stderr + result.stdout,
                "Studio negative database-identity control did not reject")
    subprocess.run([*command, """
      :ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
      Application.put_env(:new_you, :studio_proof_enabled, true)
      true = NewYou.Identity.Studio.enabled?()
      System.delete_env("NEWYOU_DISPOSABLE_TEST_ID")
      false = NewYou.Identity.Studio.enabled?()
    """], check=True, timeout=60)
    return dict(STUDIO_CONTROLS)


def exact_studio_source(binding):
    require(ci_pair.same_json(candidate(), binding), "Studio integration checkout changed")
    blob = fingerprint([STUDIO_FILE])[STUDIO_FILE]
    require(git("hash-object", "--no-filters", "--", STUDIO_FILE) == blob, "Studio executed source differs from the exact tracked blob")
    return blob


def capture_studio(directory):
    binding = candidate()
    marker = os.environ.get("NEWYOU_DISPOSABLE_TEST_ID", "")
    allocation = os.environ.get("CI_STUDIO_ALLOCATION", "")
    container = os.environ.get("CI_STUDIO_CONTAINER", "")
    require(os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and (os.environ.get("GITHUB_EVENT_NAME") == "pull_request"
                 or ci_pair.group_hosted_context(os.environ))
            and os.environ.get("GITHUB_JOB") == "studio" and os.environ.get("MIX_ENV") == "test"
            and os.environ.get("TEST_DATABASE_PORT") == str(STUDIO_PORT)
            and os.environ.get("TEST_DATABASE_HOST") == "127.0.0.1"
            and os.environ.get("TEST_DATABASE_USERNAME") == os.environ.get("TEST_DATABASE_NAME") == "new_you_test"
            and not os.environ.get("P815_JOB_DATABASE") and not os.environ.get("MIX_TEST_PARTITION")
            and re.fullmatch(r"[0-9a-f]{32}", marker)
            and allocation == hashlib.sha256(marker.encode()).hexdigest()
            and re.fullmatch(r"[0-9a-f]{64}", container), "Studio requires its genuinely provisioned hosted allocation")
    blob = exact_studio_source(binding)
    directory.mkdir()
    discovery, execution = directory / "discover.jsonl", directory / "execute.jsonl"
    args, env = event_command(discovery.resolve(), "discover", STUDIO_SEED, [STUDIO_FILE])
    subprocess.run(["mix", *args], env=env, check=True)
    declared, _, _ = observe(read_events(discovery), "discover", STUDIO_SEED)
    require(declared == studio_identities(), "Studio discovery differs from its accepted inventory")
    controls = studio_controls()
    args, env = event_command(execution.resolve(), "execute", STUDIO_SEED, [STUDIO_FILE])
    subprocess.run(["mix", *args], env=env, check=True)
    inventory = studio_inventory(read_events(discovery), read_events(execution))
    require(exact_studio_source(binding) == blob, "Studio source changed during actual execution")
    (directory / "job.json").write_text(json.dumps({
        **binding, "runner": os.environ["RUNNER_NAME"], "seed": STUDIO_SEED, "allocation": allocation,
        "container": container, "port": STUDIO_PORT, "postgres_version": 180006,
        "file": STUDIO_FILE, "blob": blob, "inventory_sha256": inventory, "controls": controls,
    }, sort_keys=True))


def verify_studio(path, evidence, existing_allocations):
    inventory = studio_inventory(read_events(path / "discover.jsonl"), read_events(path / "execute.jsonl"))
    expected_blob = fingerprint([STUDIO_FILE])[STUDIO_FILE]
    require(type(evidence.get("seed")) is int and evidence["seed"] == STUDIO_SEED
            and type(evidence.get("port")) is int and evidence["port"] == STUDIO_PORT
            and type(evidence.get("postgres_version")) is int and evidence["postgres_version"] == 180006
            and evidence.get("file") == STUDIO_FILE and evidence.get("blob") == expected_blob
            and evidence.get("inventory_sha256") == inventory
            and ci_pair.same_json(evidence.get("controls"), STUDIO_CONTROLS)
            and isinstance(evidence.get("allocation"), str) and re.fullmatch(r"[0-9a-f]{64}", evidence["allocation"])
            and isinstance(evidence.get("container"), str) and re.fullmatch(r"[0-9a-f]{64}", evidence["container"])
            and evidence["allocation"] not in existing_allocations,
            "Studio receipt is stale, invalid or reuses another database allocation")
    cleanup = json.loads((path / "cleanup.json").read_text())
    expected_cleanup = {
        "allocation": evidence["allocation"], "container": evidence["container"], "port": STUDIO_PORT,
        "database_identity_verified": True,
        "owned_id_absent": True, "allocation_label_absent": True, "owned_name_absent": True,
        "loopback_port_free": True,
    }
    require(ci_pair.same_json(cleanup, expected_cleanup), "Studio disposable cleanup was not independently completed")
    return {"tests": 17, "file": STUDIO_FILE, "blob": expected_blob, "seed": STUDIO_SEED,
            "inventory_sha256": inventory, "allocation": evidence["allocation"], "cleanup": True}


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
    return ci_pair.bound_checkout()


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


def require_pilot_inventory(binding, files, identities):
    """Each admitted pilot member must actually declare and execute a test."""
    if binding.get("kind") not in ("merge-group-pair-v2", "merge-group-pair-v3"):
        return
    for entry in binding["entries"]:
        require(files.get(entry["path"]) == entry["blob"]
                and any(identity[0] == entry["path"] and count == 1
                        for identity, count in identities.items()),
                "native pilot member missing exact discovered test file/blob/identity")


def plan(directory, seed):
    capture(directory, "discover", seed)
    declared, _, suite = observe(read_events(directory / "events.jsonl"), "discover", seed)
    meta = json.loads((directory / "job.json").read_text())
    files = fingerprint({key[0] for key in declared})
    require_pilot_inventory(meta, files, declared)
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
    proof_jobs = {*PAYSTACK_JOBS.values(), WORKLOAD_JOB, STUDIO_JOB, "Discover application tests",
                  *(f"Test shard {n}" for n in range(1, SHARDS + 1))}
    required_jobs = proof_jobs | {"Static application checks", "DEV environment exclusion",
                                  "PROD environment exclusion"}
    expected = {"conclusion": "success", "run_id": binding["run"],
                "run_attempt": binding["attempt"], "head_sha": binding["head"]}
    if binding.get("kind") in ("merge-group-pair-v2", "merge-group-pair-v3"):
        expected.update(runner_group_name="GitHub Actions", labels=["ubuntu-latest"])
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
    if binding.get("kind") in ("merge-group-pair-v2", "merge-group-pair-v3"):
        require(job.get("runner_group_name") == "GitHub Actions"
                and job.get("labels") == ["ubuntu-latest"], f"{name}: pilot runner differs")
    artifact = artifacts.get(key)
    require(artifact is not None, f"{name}: missing artifact {key}. {rerun}")
    origin = artifact["workflow_run"]
    started = timestamp(job.get("started_at"))
    completed = timestamp(job.get("completed_at"))
    created = timestamp(artifact.get("created_at"))
    require(origin["id"] == binding["run"] and origin["head_sha"] == binding["head"]
            and origin["repository_id"] == binding["repository_id"] == int(os.environ["GITHUB_REPOSITORY_ID"])
            and origin["head_repository_id"] == binding["head_repository_id"] == int(os.environ["CI_HEAD_REPOSITORY"])
            and artifact.get("expired") is False
            and started is not None and completed is not None and created is not None
            and started <= created <= completed,
            f"{name}: artifact is stale or has the wrong origin")
    path = evidence / key
    metadata = path / "job.json"
    require(metadata.is_file(), f"{name}: missing downloaded metadata for {key}. {rerun}")
    env = json.loads(metadata.read_text())
    witnessed = {field: env[field] for field in binding if field in env}
    require(ci_pair.same_json(witnessed, binding)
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
    studio_artifact = "studio-proof" + suffix
    require({name for name in artifacts if name.startswith("studio-proof-") and name.endswith(suffix)}
            == {studio_artifact}, "wrong Studio artifact set")
    path, _, env = verified_job(directory, jobs, artifacts, STUDIO_JOB, studio_artifact, binding)
    studio = verify_studio(path, env, proof_allocations)
    proof_allocations.add(studio["allocation"])
    path, discovery, discovery_env = verified_job(directory, jobs, artifacts, "Discover application tests",
                                      "application-evidence-plan" + suffix, binding)
    manifest = json.loads((path / "plan.json").read_text())
    seed = manifest["seed"]
    expected, _, _ = observe(read_events(path / "events.jsonl"), "discover", seed)
    require(expected == Counter(map(tuple, manifest["identities"])), "planner inventory drift")
    require(all(identity[0] != STUDIO_FILE for identity in expected),
            "ordinary hosted discovery must retain the marker-free Studio boundary")
    require(discovery_env["allocation"] not in proof_allocations, "reused discovery database allocation")
    proof_allocations.add(discovery_env["allocation"])
    require(fingerprint({key[0] for key in expected}) == manifest["files"], "wrong file inventory")
    require_pilot_inventory(binding, manifest["files"], expected)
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
    require_pilot_inventory(binding, manifest["files"], union)
    elapsed = [s["runner_seconds"] for s in summaries]
    result = {**binding, "version": 1, "verdict": "complete", "seed": seed, "tests": len(expected),
              "profile": profiles[0], "comparable": all(p == profiles[0] for p in profiles)
              and bool(profiles[0]["image"].split("-", 1)[-1]),
              "weights": manifest["weight_counts"], "timing_source": manifest["source"],
              "timing_generated_at": manifest["timing_generated_at"],
              "files": {file: {"blob": blob, "us": max(1, micros[file])}
                        for file, blob in manifest["files"].items()},
              "shards": summaries, "paystack": proof_timings, "studio": studio,
              "fastest_seconds": min(elapsed), "slowest_seconds": max(elapsed),
              "runner_minutes": round(sum(elapsed) / 60, 2),
              "discovery_seconds": seconds(discovery["started_at"], discovery["completed_at"])}
    report.write_text(json.dumps(result, sort_keys=True))
    lines = [
        f"Complete coverage: {len(expected)} tests in {len(micros)} files.",
        "Studio committed-state proof: 17 separately verified identities (owned disposable TEST).",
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
    studio = sub.add_parser("studio")
    studio.add_argument("directory", type=Path)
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
    elif args.command == "studio":
        capture_studio(args.directory)
    elif args.command == "workload":
        capture_workload(args.directory)
    elif args.command == "paystack":
        capture_paystack(args.directory, args.lane)
    else:
        verify(args.directory, args.report)


if __name__ == "__main__":
    main()
