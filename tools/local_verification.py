"""NewYou's DevCore protocol and local execution evidence validation."""

from collections import Counter
from contextlib import contextmanager
import hashlib
import json
import os
import platform
from pathlib import Path
import re
import shutil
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


def executable():
    path = shutil.which("devcore-project")
    ci.require(path is not None and Path(path).resolve() == Path.home() / ".local/bin/devcore-project",
               "reviewed user-local DevCore is missing or shadowed")
    with open(path, "rb") as handle:
        ci.require(hashlib.file_digest(handle, "sha256").hexdigest() == SHA256,
                   f"installed DevCore digest differs from reviewed v{VERSION}")
    version = subprocess.check_output([path, "--version"], text=True, timeout=10)
    ci.require(version.strip() == f"devcore-project {VERSION}", "required DevCore version is unavailable")
    help_text = subprocess.check_output([path, "verify", "--help"], text=True, timeout=10)
    ci.require(help_text.startswith("usage: devcore-project verify "), "required DevCore capability is unavailable")
    return path


def database_environment(allocation):
    value = {name: os.environ.get("DEVCORE_VERIFY_DB_" + name)
             for name in ("HOST", "PORT", "ROLE", "NAME", "PASSWORD", "ID")}
    ci.require(value["HOST"] == "127.0.0.1" and value["PORT"] in set(map(str, PORTS))
               and value["ROLE"] == value["NAME"] == DATABASE and value["PASSWORD"]
               and value["ID"] == allocation and ALLOCATION.fullmatch(allocation or ""),
               "invalid DevCore disposable database allocation")
    os.environ.update(TEST_DATABASE_HOST=value["HOST"], TEST_DATABASE_PORT=value["PORT"],
                      TEST_DATABASE_USERNAME=value["ROLE"], TEST_DATABASE_NAME=value["NAME"],
                      TEST_DATABASE_PASSWORD=value["PASSWORD"], NEWYOU_DISPOSABLE_TEST_ID=allocation)


def response(evidence, phase):
    return json.loads((evidence / phase / "output.json").read_text())


def verify_inventory(discovery, shards, allocations, units, results, source, generation, seed):
    expected, _, _ = ci.observe(discovery, "discover", seed)
    ci.require({identity[0] for identity in expected} == set(units)
               and Counter(file for files in shards for file in files) == Counter(units.keys())
               and len(shards) == len(allocations) == len(results)
               and len(shards) in (1, 2, 4) and all(shards)
               and len(set(allocations)) == len(allocations), "incorrect local inventory or allocation")
    observed = Counter()
    timings = {}
    for index, (files, allocation, result) in enumerate(zip(shards, allocations, results), 1):
        binding = dict(protocol=PROTOCOL, source=source, generation=generation, seed=seed,
                       shard=index, allocation=allocation, units=files, status="executed")
        ci.require(all(result.get(key) == value for key, value in binding.items()),
                   "stale or mismatched shard evidence")
        completed, durations, _ = ci.observe_shard(result["events"], seed, expected, files, index)
        observed.update(completed)
        timings.update({file: max(1, duration) for file, duration in durations.items()})
    ci.require(observed == expected, "execution identities differ from independent inventory")
    return len(observed), timings


def validate_receipt(record, verdict, source, base, seed, deep):
    ci.require(record.get("source") == source, "DevCore candidate differs from handoff")
    ci.require(record.get("state") == "completed" and record.get("cleanup") == "clean",
               "DevCore execution or cleanup incomplete")
    generation = record.get("generation", "")
    allocations = record.get("allocations", [])
    ci.require(ALLOCATION.fullmatch(generation) and len(allocations) in (1, 2, 4)
               and len({row["port"] for row in allocations}) == len(allocations)
               and len({row["identity"] for row in allocations}) == len(allocations)
               and len({row["id"] for row in allocations}) == len(allocations)
               and all(row["port"] in PORTS and row["creation"] == "absent"
                       and ALLOCATION.fullmatch(row["identity"])
                       and re.fullmatch("[0-9a-f]{64}", row["id"]) for row in allocations),
               "DevCore allocation evidence incomplete")
    expected = dict(protocol=PROTOCOL, status="complete", source=source, base=base,
                    generation=generation, seed=seed, deep=deep,
                    allocations=[row["identity"] for row in allocations])
    ci.require(all(verdict.get(key) == value for key, value in expected.items())
               and type(verdict.get("tests")) is int and verdict["tests"] > 0,
               "NewYou verification evidence missing or stale")
    return {"generation": generation, "workers": len(allocations), "tests": verdict["tests"],
            "seed": seed, "deep": deep, "devcore_release": RELEASE, "devcore_sha256": SHA256}


def evidence_directory(log, checkout):
    matches = re.findall(r"(?m)^Verification completed with [124] worker\(s\)\. Evidence: (.+)$", log)
    ci.require(len(matches) == 1, "DevCore did not report one completed execution")
    run = Path(matches[0])
    registry = Path.home().resolve() / REGISTRY
    ci.require(run.parent == registry and run.resolve() == run and
               re.fullmatch("run-[0-9a-f]{32}", run.name), "unexpected DevCore evidence location")
    for path in (run, run / "evidence", run / "state.json", run / "evidence/verify",
                 run / "evidence/verify/output.json"):
        info = path.lstat()
        ci.require(not path.is_symlink() and info.st_uid == os.getuid()
                   and info.st_mode & 0o077 == 0, "DevCore evidence is not private")
    record = json.loads((run / "state.json").read_text())
    ci.require(record.get("checkout") == str(checkout) and run.name == f"run-{record.get('generation')}",
               "DevCore evidence belongs to a different invocation")
    return run, record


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
    if phase in ("discover", "gates", "shard"):
        database_environment(request["allocation"])
    if phase == "describe":
        try:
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
        discovery, gates = (response(evidence, name) for name in ("discover", "gates"))
        current_base = base()
        common = dict(protocol=PROTOCOL, source=source, generation=generation, allocation=allocations[0])
        for proof, expected in ((discovery, dict(common, seed=seed, units=units)),
                                (gates, dict(common, status="passed", base=current_base, deep=request["deep"]))):
            ci.require(all(proof.get(key) == value for key, value in expected.items()),
                       "discovery or gate evidence is stale")
        results = [response(evidence, f"shard-{index}") for index in range(1, len(shards) + 1)]
        count, durations = verify_inventory(discovery["events"], shards, allocations, units, results,
                                            source, generation, seed)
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
        print(f"DevCore {VERSION} verified at {executable()}")
    elif sys.argv[1:] == ["prepare-serial-tailwind"]:
        prepare_serial_tailwind()
    else:
        with short_browser_temp():
            print(json.dumps(adapter(sys.argv[1], json.load(sys.stdin))))


if __name__ == "__main__":
    main()
