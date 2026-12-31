"""One genuine job-local Studio committed-state TEST allocation (WELL-569)."""

import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import signal
import socket
import subprocess
import sys
import tempfile
import time

from tools import exunit_ci as ci

DOCKER = ("docker", "--host", "unix:///var/run/docker.sock")
IMAGE = "postgres:18.6-alpine"
ALLOCATION_LABEL = "io.newyou.studio-hosted-allocation"
JOB_LABEL = "io.newyou.studio-hosted-job"
HEX64 = re.compile(r"[0-9a-f]{64}")


def require(condition, message):
    ci.require(condition, message)


def sha(value):
    return hashlib.sha256(value.encode()).hexdigest()


def command(args, *, timeout=30, env=None, data=None):
    # Never include raw subprocess diagnostics, credential values or SQL in an error.
    result = subprocess.run(args, input=data, capture_output=True, text=True, env=env, timeout=timeout)
    require(result.returncode == 0, f"{args[0]} command failed (exit {result.returncode})")
    return result.stdout.strip()


def docker(*args, timeout=30, data=None):
    return command((*DOCKER, *args), timeout=timeout, data=data)


def hosted_context(env):
    require(env.get("GITHUB_ACTIONS") == "true" and env.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and (env.get("GITHUB_EVENT_NAME") == "pull_request" or ci.ci_pair.group_hosted_context(env))
            and env.get("GITHUB_JOB") == "studio"
            and env.get("MIX_ENV") == "test", "Studio requires the dedicated genuine hosted integration job")
    require(env.get("TEST_DATABASE_HOST") == "127.0.0.1"
            and env.get("TEST_DATABASE_PORT") == str(ci.STUDIO_PORT)
            and env.get("TEST_DATABASE_USERNAME") == env.get("TEST_DATABASE_NAME") == "new_you_test"
            and not any(env.get(key) for key in ("P815_JOB_DATABASE", "NEWYOU_DISPOSABLE_TEST_ID",
                                                "TEST_DATABASE_PASSWORD", "MIX_TEST_PARTITION")),
            "Studio requires a fresh dedicated loopback allocation, not a retained or P815 database")
    require(all(re.fullmatch(r"[1-9][0-9]*", env.get(key, "")) for key in
                ("GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT")), "Studio job identity unavailable")
    return f"{env['GITHUB_RUN_ID']}:{env['GITHUB_RUN_ATTEMPT']}"


def inspect_owned(container, name, allocation, job):
    require(bool(HEX64.fullmatch(container)), "invalid Studio container ID")
    rows = json.loads(docker("container", "inspect", container))
    require(type(rows) is list and len(rows) == 1, "Studio container identity unavailable")
    info = rows[0]
    labels = info["Config"]["Labels"] or {}
    require(info["Id"] == container and info["Name"] == "/" + name
            and labels.get(ALLOCATION_LABEL) == allocation and labels.get(JOB_LABEL) == job
            and info["Config"]["Image"] == IMAGE, "Studio container ownership changed")
    return info


def ids(selector):
    rows = docker("container", "ls", "-aq", "--no-trunc", "--filter", selector).splitlines()
    require(all(HEX64.fullmatch(row) for row in rows), "invalid Studio inventory")
    return rows


def port_free():
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        probe.bind(("127.0.0.1", ci.STUDIO_PORT))
        probe.listen(1)


def absence(container, name, allocation):
    require(not ids(f"id={container}")
            and not ids(f"label={ALLOCATION_LABEL}={allocation}")
            and not ids(f"name=^/{name}$"), "owned Studio allocation remains")
    port_free()


def run(directory):
    job = hosted_context(os.environ)
    binding = ci.candidate()
    require(f"{binding['run']}:{binding['attempt']}" == job, "Studio job and exact checkout differ")
    require(not directory.exists() and not directory.is_symlink(), "Studio artifact directory already exists")
    allocation = secrets.token_hex(16)
    name = f"newyou-hosted-studio-{allocation}"
    admin = secrets.token_hex(24)
    password = secrets.token_hex(24)
    # GitHub masks are emitted before any child handles these synthetic credentials.
    for value in (allocation, admin, password):
        print(f"::add-mask::{value}", flush=True)
    allocation_sha = sha(allocation)
    port_free()
    require(not ids(f"label={ALLOCATION_LABEL}={allocation}") and not ids(f"name=^/{name}$"),
            "Studio allocation already exists")
    container = None
    create_submitted = False
    success = False
    cleanup_checked = False
    with tempfile.TemporaryDirectory(prefix="newyou-studio-", dir=os.environ["RUNNER_TEMP"]) as temp:
        secret = Path(temp) / "admin-password"
        secret.write_text(admin + "\n")
        secret.chmod(0o600)
        try:
            create_submitted = True
            container = docker("create", "--pull=missing", "--name", name,
                               "--label", f"{ALLOCATION_LABEL}={allocation}",
                               "--label", f"{JOB_LABEL}={job}", "--publish",
                               f"127.0.0.1:{ci.STUDIO_PORT}:5432", "--tmpfs", "/var/lib/postgresql",
                               "--mount", f"type=bind,src={secret},dst=/run/admin-password,readonly",
                               "--env", "POSTGRES_PASSWORD_FILE=/run/admin-password", IMAGE, timeout=120)
            inspect_owned(container, name, allocation, job)
            docker("start", container)
            require(inspect_owned(container, name, allocation, job)["State"]["Running"] is True
                    and docker("port", container, "5432/tcp") == f"127.0.0.1:{ci.STUDIO_PORT}",
                    "Studio container did not bind its exact loopback endpoint")
            for _ in range(40):
                ready = subprocess.run((*DOCKER, "exec", container, "pg_isready", "-h", "127.0.0.1", "-q"),
                                       capture_output=True, timeout=5)
                if ready.returncode == 0:
                    break
                time.sleep(0.25)
            else:
                raise ValueError("Studio PostgreSQL service was not ready")
            sql = (
                "CREATE ROLE new_you_test LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION "
                f"NOBYPASSRLS PASSWORD '{password}';\n"
                "CREATE DATABASE new_you_test OWNER new_you_test;\n"
                f"COMMENT ON DATABASE new_you_test IS 'newyou-disposable:{allocation}';\n"
            )
            docker("exec", "-i", "--user", "postgres", container, "psql", "-Xq", "-v", "ON_ERROR_STOP=1",
                   "-U", "postgres", "-d", "postgres", data=sql)
            child_env = {**os.environ, "NEWYOU_DISPOSABLE_TEST_ID": allocation,
                         "TEST_DATABASE_PASSWORD": password, "CI_STUDIO_ALLOCATION": allocation_sha,
                         "CI_STUDIO_CONTAINER": sha(container)}
            child_env.pop("GH_TOKEN", None)
            child_env.pop("GITHUB_TOKEN", None)
            other = ("0" * 32) if allocation != "0" * 32 else "1" * 32
            proof = command(("psql", "-XAt", "-v", "ON_ERROR_STOP=1", "-h", "127.0.0.1",
                             "-p", str(ci.STUDIO_PORT), "-U", "new_you_test", "-d", "new_you_test"),
                            env={**child_env, "PGPASSWORD": password}, data=f"""
SELECT current_database() = 'new_you_test' AND current_user = 'new_you_test'
 AND current_setting('server_version_num')::integer = 180006 AND role.rolcanlogin
 AND NOT (role.rolsuper OR role.rolcreatedb OR role.rolcreaterole
          OR role.rolreplication OR role.rolbypassrls)
 AND db.datdba = role.oid
 AND pg_catalog.shobj_description(db.oid, 'pg_database') = 'newyou-disposable:{allocation}'
 AND pg_catalog.shobj_description(db.oid, 'pg_database') <> 'newyou-disposable:{other}'
FROM pg_catalog.pg_database db JOIN pg_catalog.pg_roles role ON role.rolname = current_user
WHERE db.datname = current_database();
""")
            require(proof == "t", "Studio database version, restricted owner or real marker differs")
            subprocess.run([sys.executable, "-m", "tools.exunit_ci", "studio", str(directory)],
                           env=child_env, check=True)
            success = True
        finally:
            # A lost create response is not success. Remove only an independently
            # identified container with the intended exact generation and job labels.
            if create_submitted:
                if container is None or not HEX64.fullmatch(container):
                    found = ids(f"label={ALLOCATION_LABEL}={allocation}")
                    require(len(found) <= 1, "unknown Studio create ownership")
                    if found:
                        container = found[0]
                    else:
                        raise ValueError("Studio create outcome is uncertain; no cleanup receipt")
                inspect_owned(container, name, allocation, job)
                docker("rm", "-fv", container)
                absence(container, name, allocation)
                cleanup_checked = True
    if success and cleanup_checked:
        envelope = json.loads((directory / "job.json").read_text())
        require(envelope["allocation"] == allocation_sha and envelope["container"] == sha(container),
                "Studio cleanup and executed allocation differ")
        (directory / "cleanup.json").write_text(json.dumps({
            "allocation": allocation_sha, "container": sha(container), "port": ci.STUDIO_PORT,
            "database_identity_verified": True,
            "owned_id_absent": True, "allocation_label_absent": True, "owned_name_absent": True,
            "loopback_port_free": True,
        }, sort_keys=True) + "\n")
    else:
        raise ValueError("Studio execution or owned cleanup did not complete")


def cancelled(_signum, _frame):
    raise KeyboardInterrupt


if __name__ == "__main__":
    require(len(sys.argv) == 2, "expected one Studio artifact directory")
    signal.signal(signal.SIGINT, cancelled)
    signal.signal(signal.SIGTERM, cancelled)
    run(Path(sys.argv[1]))
