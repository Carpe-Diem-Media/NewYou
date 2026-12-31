"""NewYou's DevCore protocol and local execution evidence validation."""

from collections import Counter
from contextlib import contextmanager
from dataclasses import dataclass
import hashlib
import json
import math
import os
import platform
import pwd
from pathlib import Path
import re
import shutil
import socket
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory

from tools import exunit_ci as ci
from tools import parallel_admission

ADAPTER = ".devcore/verify"
VERSION = "1.3.1"
RELEASE = "41765e14e55a37fea8d4ed2d0c52034f698df84d"
SHA256 = "7ec4597f8f4ddbc1c82a17f8bea43c8c71d97fae86931ee3b8d51b50e2009406"
TAILWIND_VERSION = "4.3.3"
TAILWIND_SHA256 = "dc61b3ac6b8c9ca874c0cc4c57b2409791a64c5540404ca5f5367360babc313a"
PROTOCOL = 1
REGISTRY = Path(".local/state/devcore-verification-v1")
PORTS = range(55434, 55438)
DATABASE = "new_you_test"
ALLOCATION = re.compile("[0-9a-f]{32}")


@dataclass(frozen=True)
class EngineSelection:
    path: str
    pin: dict


def legacy_pin():
    return dict(version=VERSION, release=RELEASE, sha256=SHA256)


def reviewed_pin(pin):
    ci.require(type(pin) is dict and pin in (legacy_pin(), *parallel_admission.reviewed_eight_pins())
               and all(type(value) is str for value in pin.values()),
               "unreviewed DevCore release identity")
    return pin


def require_legacy_compatible():
    # The older parser cannot safely consume extended records.  Do not begin
    # focused work on it while the upstream rollback barrier remains.
    registry = parallel_admission.registry_directory()
    marker = registry / "exact-profile-reservations.json"
    try:
        marker.lstat()
    except FileNotFoundError:
        pass
    else:
        raise ValueError("archive independently clean exact profiles before using legacy DevCore")
    try:
        registry.lstat()
    except FileNotFoundError:
        return
    parallel_admission.private_path(registry, directory=True)
    for run in registry.iterdir():
        if not run.name.startswith("run-"):
            continue
        ci.require(re.fullmatch(r"run-[0-9a-f]{32}", run.name) is not None, "malformed canonical verification registry row")
        parallel_admission.private_path(run, directory=True)
        try:
            row = parallel_admission.private_json(run / "state.json")
        except FileNotFoundError:
            ci.require(not list(run.iterdir()), "incomplete verification registry row")
            continue
        ci.require(row.get("profile") is None and all(type(a.get("port")) is int and a["port"] in PORTS
                   for a in row["allocations"]), "extended live verification records cannot use legacy DevCore")


def select_executable(*, exact_workers=None):
    ci.require(exact_workers is None or (type(exact_workers) is int and exact_workers == 8),
               "unsupported exact DevCore profile")
    path = shutil.which("devcore-project")
    target = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() / ".local/bin/devcore-project"
    ci.require(path is not None and Path(path).absolute() == target and target.resolve() == target,
               "reviewed user-local DevCore is missing or shadowed")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as handle:
        info = os.fstat(handle.fileno())
        ci.require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                   and info.st_nlink == 1 and info.st_mode & 0o022 == 0,
                   "installed DevCore executable is not privately controlled")
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
    pins = (legacy_pin(), *parallel_admission.reviewed_eight_pins())
    pin = next((value for value in pins if digest == value["sha256"]), None)
    ci.require(pin is not None, "installed DevCore digest differs from reviewed releases")
    ci.require(exact_workers is None or pin == parallel_admission.eight_pin(),
               f"exact-eight requires reviewed DevCore {parallel_admission.EIGHT_VERSION}; older releases cannot admit eight")
    version = subprocess.check_output([path, "--version"], text=True, timeout=10)
    ci.require(version.strip() == f"devcore-project {pin['version']}", "required DevCore version is unavailable")
    help_text = subprocess.check_output([path, "verify", "--help"], text=True, timeout=10)
    ci.require(help_text.startswith("usage: devcore-project verify "), "required DevCore capability is unavailable")
    if pin in parallel_admission.reviewed_eight_pins():
        ci.require("--exact-workers {8}" in help_text, "reviewed exact-eight capability is unavailable")
    else:
        require_legacy_compatible()
    return EngineSelection(path, pin)


def executable():
    """Compatibility helper for existing install checks."""
    return select_executable().path


def database_environment(allocation, *, port=None):
    ci.require(port is None or (type(port) is int and port in parallel_admission.EIGHT_PORTS),
               "unapproved exact-eight disposable database port")
    value = {name: os.environ.get("DEVCORE_VERIFY_DB_" + name)
             for name in ("HOST", "PORT", "ROLE", "NAME", "PASSWORD", "ID")}
    allowed_ports = set(map(str, PORTS)) if port is None else {str(port)}
    ci.require(value["HOST"] == "127.0.0.1" and value["PORT"] in allowed_ports
               and value["ROLE"] == value["NAME"] == DATABASE and value["PASSWORD"]
               and value["ID"] == allocation and ALLOCATION.fullmatch(allocation or ""),
               "invalid DevCore disposable database allocation")
    os.environ.update(TEST_DATABASE_HOST=value["HOST"], TEST_DATABASE_PORT=value["PORT"],
                      TEST_DATABASE_USERNAME=value["ROLE"], TEST_DATABASE_NAME=value["NAME"],
                      TEST_DATABASE_PASSWORD=value["PASSWORD"], NEWYOU_DISPOSABLE_TEST_ID=allocation)


def response(evidence, phase, *, exact=False):
    if exact:
        parallel_admission.private_path(evidence / phase, directory=True)
        return parallel_admission.private_json(evidence / phase / "output.json")
    return json.loads((evidence / phase / "output.json").read_text())


def verify_inventory(discovery, shards, allocations, units, results, source, generation, seed, *,
                     exact=False, deep=None):
    expected, _, _ = ci.observe(discovery, "discover", seed)
    counts = (8,) if exact else (1, 2, 4)
    ci.require({identity[0] for identity in expected} == set(units)
               and Counter(file for files in shards for file in files) == Counter(units.keys())
               and len(shards) == len(allocations) == len(results)
               and len(shards) in counts and all(shards)
               and len(set(allocations)) == len(allocations)
               and (not exact or all(ALLOCATION.fullmatch(a or "") for a in allocations)),
               "incorrect local inventory or allocation")
    observed = Counter()
    timings = {}
    for index, (files, allocation, result) in enumerate(zip(shards, allocations, results), 1):
        binding = dict(protocol=PROTOCOL, source=source, generation=generation, seed=seed,
                       shard=index, allocation=allocation, units=files, status="executed")
        if exact:
            binding.update(execution_profile=parallel_admission.eight_profile(), deep=deep)
        ci.require(all(result.get(key) == value and (not exact or type(result[key]) is type(value))
                       for key, value in binding.items()), "stale or mismatched shard evidence")
        completed, durations, _ = ci.observe_shard(result["events"], seed, expected, files, index)
        observed.update(completed)
        timings.update({file: max(1, duration) for file, duration in durations.items()})
    ci.require(observed == expected, "execution identities differ from independent inventory")
    return len(observed), timings


def exact_immutable_allocations(rows):
    return [{key: row[key] for key in ("identity", "id", "port", "name")} for row in rows]


def exact_request(evidence, phase, expected, **fields):
    parallel_admission.private_path(evidence / phase, directory=True)
    request = parallel_admission.private_json(evidence / phase / "request.json")
    expected = dict(expected, **fields)
    ci.require(set(request) == set(expected) and all(type(request[k]) is type(v) and request[k] == v
                                                     for k, v in expected.items()),
               "exact-eight request binding is stale or incomplete")
    ci.require(parallel_admission.request_profile(request) == parallel_admission.EXACT_EIGHT,
               "exact-eight request profile differs")
    return request


def validate_exact_runtime_evidence(run, record):
    """Seal actual pinned engine telemetry, not a per-worker utilization claim.

    The upstream files contain no standalone generation/source fields; they
    are written inside this validated private run's evidence directory and PG
    rows follow the exact ordered allocation plan. The manifest binds their
    bytes together with the canonical state, plan and per-phase envelopes.
    """
    evidence = run / "evidence"
    resources = parallel_admission.private_json(evidence / "resources.json")
    ci.require(type(resources) is dict and set(resources) == {"baseline", "samples", "profile"}
               and resources["profile"] == parallel_admission.EXACT_EIGHT
               and type(resources["samples"]) is list and resources["samples"],
               "exact-eight retained runtime telemetry missing or malformed")
    reference = record["admission"]
    previous_swap_out = None
    for index, sample in enumerate([resources["baseline"], *resources["samples"]]):
        ci.require(type(sample) is dict and all(sample.get(key) == reference[key]
                   and type(sample[key]) is type(reference[key]) for key in ("cpus", "affinity", "cpu_limits"))
                   and all(type(sample.get(key)) is int and sample[key] >= 0
                           for key in ("available", "swap_out", "swap_used", "disk_free", "iowait_ticks"))
                   and type(sample.get("load")) in (int, float) and math.isfinite(sample["load"]) and sample["load"] >= 0
                   and type(sample.get("cpu")) is list and len(sample["cpu"]) == 8
                   and all(type(n) is int and n >= 0 for n in sample["cpu"])
                   and sample["iowait_ticks"] == sample["cpu"][4]
                   and type(sample.get("io")) is dict and all(type(sample["io"].get(kind)) is list
                           and len(sample["io"][kind]) == 2 and all(isinstance(v,str) for v in sample["io"][kind])
                           for kind in ("memory", "io")),
                   "exact-eight retained runtime metric shape or affinity differs")
        # The pinned engine reads both actual full PSI values, including its
        # baseline. A transient valid value above an admission threshold is
        # not itself a runtime failure; do not infer a sustained streak.
        parallel_admission.engine_full_pressure(sample, "memory")
        parallel_admission.engine_full_pressure(sample, "io")
        if index:
            ci.require(type(sample.get("at")) in (int,float) and math.isfinite(sample["at"]) and sample["at"] >= 0
                       and sample.get("phase") in ("admitted","preparing","running","verifying")
                       and all(type(sample.get(k)) is int and sample[k] >= 0 for k in ("owned_processes","owned_rss_bytes")),
                       "exact-eight retained runtime sample lacks phase or process evidence")
            # Pinned engine hard bounds apply to observed runtime samples,
            # not the initial baseline or invented inter-sample values.
            ci.require(sample["available"] >= 8 * 1024**3 and sample["disk_free"] >= 5 * 1024**3
                       and 0 <= sample["swap_out"] - resources["baseline"]["swap_out"] < 64 * 1024**2,
                       "exact-eight retained sample contradicts pinned hard runtime bounds")
            # The reviewed 1.4.1 engine rejects a decrease at any actual
            # observation, even above the original baseline. Do not replay
            # its adaptive periodic streak or infer unobserved intervals.
            ci.require(sample["swap_out"] >= previous_swap_out,
                       "exact-eight retained swap-out counter decreased")
        previous_swap_out = sample["swap_out"]
    ci.require(resources["samples"][-1]["phase"] == "verifying",
               "exact-eight retained runtime telemetry lacks final verifying sample")
    postgres = parallel_admission.private_json(evidence / "postgres.json")
    ci.require(type(postgres) is dict and set(postgres) == {"units", "rows"}
               and postgres["units"] == ["backends", "blocks_read", "blocks_hit"]
               and type(postgres["rows"]) is list and len(postgres["rows"]) == len(record["allocations"]) == 8
               and all(isinstance(row,str) and re.fullmatch(r"[0-9]+\|[0-9]+\|[0-9]+", row) for row in postgres["rows"]),
               "exact-eight retained PostgreSQL observations differ from ordered allocations")


def exact_eight_proof(run, record, verdict, source, base, seed, deep):
    """Revalidate the retained independent coverage rather than trusting a count."""
    evidence = run / "evidence"
    parallel_admission.private_path(evidence, directory=True)
    generation = record["generation"]
    rows = parallel_admission.eight_allocations(record, source=source, generation=generation,
                                                seed=seed, deep=deep, creation="absent")
    ids = [row["identity"] for row in rows]
    common = dict(protocol=PROTOCOL, source=source, generation=generation, seed=seed, deep=deep,
                  execution_profile=parallel_admission.eight_profile())
    request = dict(common, evidence=str(evidence))
    exact_request(evidence, "describe", request)
    description = response(evidence, "describe", exact=True)
    ci.require(all(description.get(k) == v and type(description[k]) is type(v) for k, v in common.items()),
               "exact-eight descriptor did not acknowledge the invocation")
    ci.require(parallel_admission.request_profile(description) == parallel_admission.EXACT_EIGHT,
               "exact-eight descriptor profile changed")
    ci.require(record.get("cache") in ("hit", "cold", "miss"), "invalid exact-eight cache provenance")
    if record["cache"] != "hit":
        exact_request(evidence, "prepare", request)
        prepared = response(evidence, "prepare", exact=True)
        ci.require(all(prepared.get(k) == v and type(prepared[k]) is type(v)
                       for k, v in dict(common, status="prepared").items()),
                   "exact-eight preparation did not bind this invocation")
    else:
        ci.require(not (evidence / "prepare").exists() and not (evidence / "prepare").is_symlink(),
                   "unexpected preparation evidence on an exact-eight cache hit")
    exact_request(evidence, "discover", request, allocation=ids[0])
    exact_request(evidence, "gates", request, allocation=ids[0])
    discovery, gates = (response(evidence, phase, exact=True) for phase in ("discover", "gates"))
    for proof, expected in ((discovery, dict(common, allocation=ids[0])),
                            (gates, dict(common, allocation=ids[0], status="passed", base=base))):
        ci.require(all(proof.get(k) == v and type(proof[k]) is type(v) for k, v in expected.items()),
                   "exact-eight discovery or gate evidence differs")
    plan = parallel_admission.private_json(evidence / "plan.json")
    ci.require(plan.get("source") == source and len(plan.get("allocations", [])) == 8
               and exact_immutable_allocations(plan["allocations"]) == exact_immutable_allocations(rows)
               and all(a["creation"] == "verified" for a in plan["allocations"]),
               "exact-eight plan does not bind every actual disposable database")
    shards, units = plan["shards"], discovery["units"]
    ci.require(type(shards) is list and len(shards) == 8 and all(type(shard) is list and shard for shard in shards)
               and type(units) is dict and units and units == ci.fingerprint(set(units)),
               "exact-eight plan coverage or exact source fingerprint differs")
    results = []
    for number, (shard, identity) in enumerate(zip(shards, ids), 1):
        phase = f"shard-{number}"
        exact_request(evidence, phase, request, shard=number, allocation=identity, units=shard)
        results.append(response(evidence, phase, exact=True))
    exact_request(evidence, "verify", request, units=units, shards=shards, allocations=ids)
    count, durations = verify_inventory(discovery["events"], shards, ids, units, results,
                                        source, generation, seed, exact=True, deep=deep)
    ci.require(verdict.get("tests") == count and verdict.get("durations_us") == durations,
               "exact-eight verdict differs from independent coverage")
    for phase in ("before-execution", "post-describe", "before-databases"):
        proof = parallel_admission.private_json(evidence / f"exact-profile-{phase}.json")
        ci.require(proof.get("profile") == parallel_admission.EXACT_EIGHT and proof.get("requested") == 8
                   and proof.get("generation") == generation and proof.get("phase") == phase
                   and proof.get("accepted") is True and proof.get("admitted") == record.get("admission")
                   and proof["current"]["available"] >= parallel_admission.EIGHT_MIN_AVAILABLE
                   and proof["current"]["swap_out"] == record["admission"]["swap_out"],
                   "exact-eight capacity recheck evidence differs")
    validate_exact_runtime_evidence(run, record)
    return count


def exact_eight_manifest(run, record, witness):
    """Seal the bound retained coverage and admission bytes, not raw app logs."""
    evidence = run / "evidence"
    phases = ["describe", "discover", "gates", *(f"shard-{n}" for n in range(1, 9)), "verify"]
    if record["cache"] != "hit":
        phases.append("prepare")
    paths = [run / "state.json", run / "exact-profile-preflight.json", evidence / "plan.json",
             evidence / "newyou-exact-eight-start.json", evidence / "newyou-exact-eight-processes.json",
             evidence / "newyou-exact-eight-cleanup.json", evidence / "resources.json", evidence / "postgres.json",
             *(evidence / f"exact-profile-{name}.json" for name in
               ("before-execution", "post-describe", "before-databases")),
             *(evidence / phase / name for phase in phases for name in ("request.json", "output.json"))]
    manifest = {}
    for path in paths:
        parallel_admission.private_path(path)
        manifest[str(path.relative_to(run))] = hashlib.sha256(path.read_bytes()).hexdigest()
    parallel_admission.private_path(Path(witness))
    manifest["newyou-overlapping-observation"] = hashlib.sha256(Path(witness).read_bytes()).hexdigest()
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def exact_physical_cleanup(run, record, witness):
    """Independently check actual disposable resources before returning a receipt."""
    witness = parallel_admission.private_json(Path(witness))
    evidence = run / "evidence"
    process_proof = parallel_admission.private_json(evidence / "newyou-exact-eight-processes.json")
    expected = dict(generation=record["generation"], engine=record["owner"], handoff=witness["handoff"],
                    source=record["source"], lease_binding=witness["lease_binding"])
    ci.require(all(process_proof.get(key) == value for key, value in expected.items())
               and process_proof.get("status") == "exited" and process_proof.get("exit_code") == 0,
               "exact-eight engine termination is not bound")
    descendants = process_proof["observed_descendants"]
    ci.require(type(descendants) is list, "exact-eight descendant inventory is invalid")
    for identity in [record["owner"], witness["handoff"], *descendants]:
        parallel_admission.exact_process_identity(identity)
    ci.require(len({tuple(identity) for identity in descendants}) == len(descendants)
               and record["owner"] not in descendants and witness["handoff"] not in descendants
               and witness["handoff"] == parallel_admission.process_identity(os.getpid())
               and parallel_admission.process_is_alive(witness["handoff"])
               and not parallel_admission.process_is_alive(record["owner"])
               and not any(parallel_admission.process_is_alive(identity) for identity in descendants)
               and not list(parallel_admission.tagged_processes(record["generation"])),
               "exact-eight process cleanup or live owning handoff is not proven")
    parallel_admission.require_clean_cache_publication()
    for path in (run / "work", *(run / (row["name"] + ".admin") for row in record["allocations"])):
        try:
            path.lstat()
        except FileNotFoundError:
            continue
        raise ValueError("exact-eight private workspace or owned admin residue remains")
    ci.require(not any(path.name.endswith(".admin") for path in run.iterdir()),
               "unexpected private admin residue remains")
    def absent(selector):
        output = subprocess.check_output(
            ["docker", "--host", "unix:///var/run/docker.sock", "container", "ls", "-aq",
             "--no-trunc", "--filter", selector], text=True, timeout=20)
        ci.require(not output.strip(), "exact-eight Docker allocation remains")
    generation = record["generation"]
    absent(f"label=io.devcore.verify.generation={generation}")
    probes = []
    try:
        for row in record["allocations"]:
            absent(f"id={row['id']}")
            absent(f"label=io.devcore.verify.allocation={row['identity']}")
            absent(f"name=^/{row['name']}$")
            probe = socket.socket()
            probes.append(probe)
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            probe.bind(("127.0.0.1", row["port"]))
            probe.listen(1)
    finally:
        for probe in probes:
            probe.close()
    proof = dict(expected, status="absent", engine_exited=True, handoff_active=True,
                 observed_descendants=descendants, tagged_processes=[], work_absent=True,
                 admin_absent=True, pending_cache_absent=True,
                 allocations=exact_immutable_allocations(record["allocations"]))
    parallel_admission.save_private_observation(evidence / "newyou-exact-eight-cleanup.json", proof)


def validate_cleanup_proof(run, record, witness):
    """Replay the immutable physical readback, without probing another active lease."""
    observation = parallel_admission.private_json(Path(witness))
    evidence = run / "evidence"
    process = parallel_admission.private_json(evidence / "newyou-exact-eight-processes.json")
    proof = parallel_admission.private_json(evidence / "newyou-exact-eight-cleanup.json")
    identity = dict(generation=record["generation"], engine=record["owner"], handoff=observation["handoff"],
                    source=record["source"], lease_binding=observation["lease_binding"])
    expected = dict(identity, status="exited", exit_code=0)
    ci.require(all(process.get(key) == value and type(process[key]) is type(value) for key, value in expected.items()),
               "retained exact-eight termination differs")
    descendants = process["observed_descendants"]
    ci.require(type(descendants) is list, "retained exact-eight descendant inventory differs")
    for value in [record["owner"], observation["handoff"], *descendants]:
        parallel_admission.exact_process_identity(value)
    ci.require(len({tuple(value) for value in descendants}) == len(descendants)
               and not any(value in descendants for value in (record["owner"], observation["handoff"])),
               "retained exact-eight descendant identities differ")
    expected = dict(identity, status="absent", engine_exited=True, handoff_active=True,
                    observed_descendants=descendants, tagged_processes=[], work_absent=True, admin_absent=True,
                    pending_cache_absent=True, allocations=exact_immutable_allocations(record["allocations"]))
    ci.require(proof == expected and all(type(proof[key]) is type(value) for key, value in expected.items()),
               "retained exact-eight physical cleanup differs")


def validate_receipt(record, verdict, source, base, seed, deep, *, pin=None, exact_workers=None,
                     run=None, witness=None, verify_cleanup=True):
    pin = reviewed_pin(legacy_pin() if pin is None else pin)
    ci.require(record.get("source") == source, "DevCore candidate differs from handoff")
    ci.require(record.get("state") == "completed" and record.get("cleanup") == "clean",
               "DevCore execution or cleanup incomplete")
    generation = record.get("generation", "")
    allocations = record.get("allocations", [])
    if exact_workers is not None:
        ci.require(type(exact_workers) is int and exact_workers == 8 and pin == parallel_admission.eight_pin()
                   and run is not None and witness is not None,
                   "exact-eight receipt requires its reviewed release and retained evidence")
        parallel_admission.eight_allocations(record, source=source, generation=generation, seed=seed,
                                             deep=deep, creation="absent")
    else:
        ci.require(record.get("profile") is None and ALLOCATION.fullmatch(generation)
                   and len(allocations) in (1, 2, 4)
                   and len({row["port"] for row in allocations}) == len(allocations)
                   and len({row["identity"] for row in allocations}) == len(allocations)
                   and len({row["id"] for row in allocations}) == len(allocations)
                   and all(type(row["port"]) is int and row["port"] in PORTS and row["creation"] == "absent"
                           and ALLOCATION.fullmatch(row["identity"])
                           and re.fullmatch("[0-9a-f]{64}", row["id"]) for row in allocations),
                   "DevCore allocation evidence incomplete")
    expected = dict(protocol=PROTOCOL, status="complete", source=source, base=base,
                    generation=generation, seed=seed, deep=deep,
                    allocations=[row["identity"] for row in allocations])
    if exact_workers == 8:
        expected["execution_profile"] = parallel_admission.eight_profile()
    ci.require(all(verdict.get(key) == value and type(verdict[key]) is type(value)
                   for key, value in expected.items())
               and type(verdict.get("tests")) is int and verdict["tests"] > 0,
               "NewYou verification evidence missing or stale")
    receipt = {"generation": generation, "workers": len(allocations), "tests": verdict["tests"],
               "seed": seed, "deep": deep, "devcore_version": pin["version"],
               "devcore_release": pin["release"], "devcore_sha256": pin["sha256"]}
    if exact_workers == 8:
        run = Path(run)
        ci.require(run.name == f"run-{generation}" and parallel_admission.private_json(run / "state.json") == record,
                   "exact-eight receipt registry identity differs")
        ci.require(exact_eight_proof(run, record, verdict, source, base, seed, deep) == verdict["tests"],
                   "exact-eight independent inventory differs")
        parallel_admission.completed_eight_witness(Path(witness), run, record)
        if verify_cleanup:
            exact_physical_cleanup(run, record, witness)
        validate_cleanup_proof(run, record, witness)
        receipt.update(profile=parallel_admission.EXACT_EIGHT,
                       exact_worker_ports=list(parallel_admission.EIGHT_PORTS),
                       schedulers=2, witness=str(witness),
                       witness_sha256=hashlib.sha256(Path(witness).read_bytes()).hexdigest(),
                       verdict_sha256=hashlib.sha256((run / "evidence/verify/output.json").read_bytes()).hexdigest(),
                       registry_sha256=hashlib.sha256((run / "state.json").read_bytes()).hexdigest(),
                       proof_manifest_sha256=exact_eight_manifest(run, record, witness))
    return receipt


def evidence_directory(log, checkout, *, exact_workers=None):
    matches = re.findall(r"(?m)^Verification completed with ([0-9]+) worker\(s\)\. Evidence: (.+)$", log)
    ci.require(len(matches) == 1 and int(matches[0][0]) in ((8,) if exact_workers == 8 else (1, 2, 4)),
               "DevCore did not report one completed execution for the approved profile")
    count, location = matches[0]
    run = Path(location)
    registry = parallel_admission.registry_directory()
    ci.require(run.parent == registry and run.resolve() == run and
               re.fullmatch("run-[0-9a-f]{32}", run.name), "unexpected DevCore evidence location")
    for path in (registry, run, run / "evidence", run / "evidence/verify"):
        parallel_admission.private_path(path, directory=True)
    for path in (run / "state.json", run / "evidence/verify/output.json"):
        parallel_admission.private_path(path)
    record = parallel_admission.private_json(run / "state.json")
    ci.require(record.get("checkout") == str(checkout) and run.name == f"run-{record.get('generation')}"
               and len(record.get("allocations", [])) == int(count),
               "DevCore evidence belongs to a different invocation")
    return run, record


def validate_terminal_eight_lease(row, binding, checkout, observation):
    """Retain actual terminal-clean lease disposition, not an inferred receipt."""
    lease_binding = observation["lease_binding"]
    ci.require(parallel_admission.valid_lease_binding(lease_binding), "invalid exact-eight lease binding")
    expected = dict(schema=1, lease=lease_binding["lease"], owner=observation["handoff"], mode="parallel",
                    checkout=str(checkout), binding=binding, status="clean",
                    operation=dict(id=lease_binding["operation"], kind="parallel", phase="clean",
                                   launch=observation["engine"], processes_drained=True,
                                   profile=parallel_admission.EXACT_EIGHT, engine_pin=parallel_admission.eight_pin()))
    ci.require(row == expected and type(row.get("schema")) is int
               and type(row["operation"]["processes_drained"]) is bool,
               "exact-eight terminal common lease disposition missing or differs")
    return row


def validate_retained_eight_receipt(receipt, binding, log, checkout):
    """Finish/preview must replay the same immutable exact head, not relabel a receipt."""
    ci.require(type(receipt.get("seed")) is int and type(receipt.get("deep")) is bool,
               "invalid retained exact-eight seed or deep binding")
    pin = dict(version=receipt.get("devcore_version"), release=receipt.get("devcore_release"),
               sha256=receipt.get("devcore_sha256"))
    own = parallel_admission.handoff_directory(str(checkout))
    preflight = Path(receipt["preflight"])
    witness = Path(receipt["witness"])
    ci.require(log.parent == preflight.parent == witness.parent == own
               and re.fullmatch(r"local-[0-9]+\.log", log.name)
               and re.fullmatch(r"parallel-preflight-[0-9a-f]{32}\.json", preflight.name),
               "retained exact-eight evidence is outside its own handoff")
    parallel_admission.private_path(log)
    run, record = evidence_directory(log.read_text(), checkout, exact_workers=8)
    ci.require(str(run) == receipt.get("evidence"), "retained exact-eight generation differs")
    parallel_admission.private_path(preflight)
    ci.require(hashlib.sha256(preflight.read_bytes()).hexdigest() == receipt.get("preflight_sha256"),
               "retained exact-eight preflight changed")
    approval = parallel_admission.private_json(preflight)
    ci.require(approval.get("binding") == binding and approval.get("status") == "admitted"
               and approval.get("exact_eight_witness") == receipt["witness"]
               and approval.get("observer_generation") == record["generation"],
               "retained exact-eight preflight belongs to a different invocation")
    source = {key: binding[key] for key in ("head", "tree")}
    observation = parallel_admission.private_json(witness)
    ci.require(parallel_admission.prelaunch_observation(approval, source, observation["first"], observation["launch"])
               == observation["prelaunch"], "retained exact-eight prelaunch refresh differs from witness")
    verdict = response(run / "evidence", "verify", exact=True)
    # Physical absence was checked under the original lease.  Other authorized
    # future jobs may occupy these ports; replay immutable evidence, not a new
    # claim about current port availability (archive/rollback must wait for finish).
    actual = validate_receipt(record, verdict, source, binding["base"], receipt["seed"], receipt["deep"],
                              pin=pin, exact_workers=8, run=run, witness=receipt["witness"],
                              verify_cleanup=False)
    actual.update(evidence=str(run), preflight=str(preflight), preflight_sha256=receipt["preflight_sha256"],
                  terminal_lease=validate_terminal_eight_lease(receipt.get("terminal_lease"), binding, checkout, observation))
    ci.require(actual == receipt, "retained exact-eight receipt differs from verified evidence")
    return actual


def base():
    origin = Path(ci.git("remote", "get-url", "origin"))
    ci.require(origin.is_absolute() and origin.is_dir(), "DevCore checkout has no local candidate origin")
    return ci.git("-C", str(origin), "rev-parse", "refs/remotes/origin/main")


def reusable_tailwind(path):
    # Only an executable ordinary file matching the release pin is reusable.
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return False
    with os.fdopen(fd, "rb") as source:
        info = os.fstat(source.fileno())
        return (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                and bool(info.st_mode & stat.S_IXUSR)
                and hashlib.file_digest(source, "sha256").hexdigest() == TAILWIND_SHA256)


def install_tailwind(*, reuse=False):
    # Use the same HTTPS and digest checks as application-test-setup. The Hex
    # installer caps TLS depth at two and fails on the GitHub release chain.
    build = Path("_build")
    build.mkdir(exist_ok=True)
    target = build / f"tailwind-linux-x64-{TAILWIND_VERSION}"
    if reuse:
        ci.require(build.resolve() == Path.cwd() / build and build.stat().st_uid == os.getuid(),
                   "Tailwind build directory must be local and user-owned")
        if reusable_tailwind(target):
            return "reused"
    url = f"https://github.com/tailwindlabs/tailwindcss/releases/download/v{TAILWIND_VERSION}/tailwindcss-linux-x64"
    with TemporaryDirectory(dir=build) as tmp:
        binary = Path(tmp) / "tailwind"
        with binary.open("wb") as output:
            subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                            "--proto", "=https", "--proto-redir", "=https", url], stdout=output, check=True)
        with binary.open("rb") as source:
            ci.require(hashlib.file_digest(source, "sha256").hexdigest() == TAILWIND_SHA256,
                       "Tailwind release checksum mismatch")
        binary.chmod(0o755)
        binary.replace(target)
    return "installed"


def supports_serial_tailwind():
    return platform.system() == "Linux" and platform.machine() == "x86_64"


def prepare_serial_tailwind():
    """Pre-stage only the verified asset dependency; never touch a TEST database."""
    ci.require(supports_serial_tailwind(),
               "verified serial Tailwind setup requires the pinned Linux x64 release")
    status = install_tailwind(reuse=True)
    print(f"Tailwind {TAILWIND_VERSION}: {status} (digest verified)", flush=True)


def mix(args, env=None):
    # Proof fixtures can create synthetic Git commits. The private worker has
    # no access to the workstation signing agent, and makes no delivery commits.
    env = dict(os.environ if env is None else env, GIT_CONFIG_COUNT="1",
               GIT_CONFIG_KEY_0="commit.gpgsign", GIT_CONFIG_VALUE_0="false")
    subprocess.run(["mise", "exec", "--", "mix", *args], env=env, stdout=sys.stderr, check=True)


def events(mode, seed, units=()):
    output = Path(os.environ["TMPDIR"]) / "exunit-events.jsonl"
    args, env = ci.event_command(output, mode, seed, units)
    mix(args, env)
    return ci.read_events(output)


def adapter(phase, request):
    source, generation, seed, evidence = (request[k] for k in ("source", "generation", "seed", "evidence"))
    evidence = Path(evidence)
    ci.require(request.get("protocol") == PROTOCOL and os.environ.get("DEVCORE_VERIFY_GENERATION") == generation
               and request["source"] == dict(head=ci.git("rev-parse", "HEAD"), tree=ci.git("rev-parse", "HEAD^{tree}")),
               "wrong DevCore protocol or candidate")
    result = {"protocol": PROTOCOL}
    exact = parallel_admission.request_profile(request) == parallel_admission.EXACT_EIGHT
    allocation_rows = None
    if exact:
        state = {"describe": "preparing", "prepare": "preparing", "discover": "preparing",
                 "gates": "preparing", "shard": "running", "verify": "verifying"}.get(phase)
        ci.require(state is not None, "unsupported exact-eight adapter phase")
        creation = "not-submitted" if phase in ("describe", "prepare") else "verified"
        _, record, allocation_rows = parallel_admission.exact_run(request, state=state, creation=creation)
        ci.require(record["owner"] == parallel_admission.process_identity(os.getppid()),
                   "exact-eight adapter does not belong to the owning engine")
        parallel_admission.require_exact_adapter_peer(request)
        result.update(source=source, generation=generation, seed=seed, deep=request["deep"],
                      execution_profile=parallel_admission.eight_profile())
    if phase in ("discover", "gates", "shard"):
        if exact:
            if phase == "shard":
                index = request["shard"]
                ci.require(type(index) is int and 1 <= index <= 8, "invalid exact-eight shard")
                allocation = allocation_rows[index - 1]
            else:
                allocation = allocation_rows[0]
            ci.require(request["allocation"] == allocation["identity"], "exact-eight adapter allocation differs")
            database_environment(request["allocation"], port=allocation["port"])
        else:
            database_environment(request["allocation"])
    if phase == "describe":
        try:
            if exact:
                ci.require(select_executable(exact_workers=8).pin == parallel_admission.eight_pin(),
                           "exact-eight adapter executable differs")
            parallel_admission.authorize_execution_start(request)
        except parallel_admission.CapacityDeferred as error:
            print(error, file=sys.stderr)
            raise SystemExit(os.EX_TEMPFAIL) from error
        result.update(cache_paths=["deps", "_build"], cache_inputs=[ADAPTER,
                      "tools/local_verification.py", "assets"], role=DATABASE, database=DATABASE,
                      marker="newyou-disposable")
    elif phase == "prepare":
        install_tailwind()
        mix(["do", "deps.get", "--check-locked", "+", "deps.compile", "--warnings-as-errors", "+", "assets.setup"])
        result["status"] = "prepared"
    elif phase == "discover":
        mix(["assets.build"])
        rows = events("discover", seed)
        inventory, _, _ = ci.observe(rows, "discover", seed)
        result.update(events=rows, units=ci.fingerprint({test[0] for test in inventory}), seed=seed,
                      allocation=request["allocation"], source=source, generation=generation)
    elif phase == "gates":
        current_base = base()
        checks = ["do", "check.static"]
        if request["deep"]:
            checks.extend(("+", "check.deep"))
        mix(checks, {**os.environ, "DESIGN_SYSTEM_BASE_SHA": current_base})
        result.update(status="passed", base=current_base, deep=request["deep"], source=source,
                      generation=generation, allocation=request["allocation"])
    elif phase == "shard":
        mix(["assets.build"])
        units = request["units"]
        ci.require(all(ci.test_file(file) and Path(file).is_file() for file in units), "invalid shard files")
        rows = events("execute", seed, units)
        result.update({key: request[key] for key in ("source", "generation", "seed", "shard", "allocation", "units")})
        result.update(status="executed", events=rows)
    elif phase == "verify":
        units, shards, allocations = (request[k] for k in ("units", "shards", "allocations"))
        if exact:
            ci.require(allocations == [row["identity"] for row in allocation_rows] and len(shards) == 8,
                       "exact-eight verify allocations differ from the owned registry")
        discovery, gates = (response(evidence, name, exact=exact) for name in ("discover", "gates"))
        current_base = base()
        common = dict(protocol=PROTOCOL, source=source, generation=generation, allocation=allocations[0])
        if exact:
            common.update(seed=seed, deep=request["deep"], execution_profile=parallel_admission.eight_profile())
        for proof, expected in ((discovery, dict(common, seed=seed, units=units)),
                                (gates, dict(common, status="passed", base=current_base, deep=request["deep"]))):
            ci.require(all(proof.get(key) == value and (not exact or type(proof[key]) is type(value))
                           for key, value in expected.items()), "discovery or gate evidence is stale")
        results = [response(evidence, f"shard-{index}", exact=True) if exact
                   else response(evidence, f"shard-{index}") for index in range(1, len(shards) + 1)]
        count, durations = verify_inventory(discovery["events"], shards, allocations, units, results,
                                            source, generation, seed, exact=exact, deep=request["deep"] if exact else None)
        result.update(status="complete", source=source, base=current_base, generation=generation,
                      seed=seed, deep=request["deep"], allocations=allocations, tests=count,
                      durations_us=durations)
    else:
        raise ValueError("unsupported DevCore adapter phase")
    return result


@contextmanager
def short_browser_temp():
    """Keep Chromium socket paths short while DevCore owns the backing directory."""
    descriptor = os.open(os.environ["TMPDIR"], os.O_RDONLY | os.O_DIRECTORY)
    key = "NEWYOU_BROWSER_TMPDIR"
    try:
        os.environ[key] = f"/proc/{os.getpid()}/fd/{descriptor}"
        yield
    finally:
        os.environ.pop(key)
        os.close(descriptor)


def main():
    if sys.argv[1:] == ["check-install"]:
        selection = select_executable()
        print(f"DevCore {selection.pin['version']} verified at {selection.path}")
    elif sys.argv[1:] == ["prepare-serial-tailwind"]:
        prepare_serial_tailwind()
    else:
        with short_browser_temp():
            print(json.dumps(adapter(sys.argv[1], json.load(sys.stdin))))


if __name__ == "__main__":
    main()
