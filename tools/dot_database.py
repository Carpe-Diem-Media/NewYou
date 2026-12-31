#!/usr/bin/env python3
"""Explicit synthetic persistent Dot DEV/TEST profile; never a canonical runner.

Cooperating same-UID workstation isolation. All Docker operations target exact
owned resources. Unknown or interrupted operations stay quarantined; no drop,
restore, adoption, shared-profile activation or automatic full verification.
"""
from __future__ import annotations

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import pwd
import re
import secrets
import socket
import stat
import subprocess
import sys
import time
from pathlib import Path

from tools import full_verification_lease as full_lease, parallel_admission as admission

PORTS = {"dev": 55820, "test": 55821}
MEMORY = 768 * 1024 * 1024
IMAGE_TAG = "postgres:18.6-alpine"
# Exact approved local stock Linux image, independently checked again before provisioning.
IMAGE_ID = "sha256:77f585114c32fbca283dc835b0596f4e52b51b4c6662d7810b2f4084f60a1873"
IMAGE_DIGEST = "postgres@" + IMAGE_ID
DOCKER = ["/usr/bin/docker", "--host", "unix:///var/run/docker.sock"]
LABEL = "io.newyou.dot-persistent"
HEX32 = re.compile(r"[0-9a-f]{32}\Z")
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
TEST_FILE = re.compile(r"test/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+_test\.exs(?::[1-9][0-9]*)*\Z")


class ProfileError(RuntimeError):
    """Safe operator-facing refusal; no raw Docker/SQL/credential output."""


def require(condition, message):
    if not condition:
        raise ProfileError(message)


def canonical_home():
    return Path(pwd.getpwuid(os.getuid()).pw_dir)


def state_root():
    require(os.getuid() != 0 and socket.gethostname() == "jc-kubuntu",
            "Dot persistent profile is approved only on the Kubuntu user workstation")
    return canonical_home() / ".local/state/newyou-dot-db-v1"


def private_directory(path):
    s = path.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid == os.getuid()
            and stat.S_IMODE(s.st_mode) == 0o700 and path.resolve() == path,
            "Dot profile directory is not owner-private")


def private_stat(s):
    require(stat.S_ISREG(s.st_mode) and s.st_uid == os.getuid() and s.st_nlink == 1
            and stat.S_IMODE(s.st_mode) == 0o600, "Dot profile file is not owner-private")


def read_private(path, limit=32768):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        s = os.fstat(fd)
        private_stat(s)
        require(0 < s.st_size <= limit, "Dot profile file size rejected")
        with os.fdopen(fd, "rb", closefd=False) as stream:
            data = stream.read(limit + 1)
        after = path.lstat()
        private_stat(after)
        require(len(data) == s.st_size and (s.st_dev, s.st_ino) == (after.st_dev, after.st_ino),
                "Dot profile file changed while reading")
        return data
    finally:
        os.close(fd)


def durable_write(path, data, *, replace=False):
    private_directory(path.parent)
    temp = path.parent / (".write-" + secrets.token_hex(16))
    fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if replace:
            private_stat(path.lstat())
            os.replace(temp, path)
        else:
            os.link(temp, path, follow_symlinks=False)
            temp.unlink()
        directory_fd = os.open(path.parent, os.O_DIRECTORY | os.O_RDONLY)
        try:
            os.fsync(directory_fd)
        finally:
            os.close(directory_fd)
    finally:
        if temp.exists():
            temp.unlink()


def parse_json(raw):
    def unique(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "Duplicate Dot profile record key")
        return result
    return json.loads(raw, object_pairs_hook=unique)


def json_bytes(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()


@contextlib.contextmanager
def locked(root, *kinds):
    private_directory(root)
    with contextlib.ExitStack() as stack:
        for kind in sorted(kinds):
            fd = os.open(root / (kind + ".lock"), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
            stack.callback(os.close, fd)
            private_stat(os.fstat(fd))
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as exc:
                raise ProfileError("Dot persistent profile is in use") from exc
            require(not any(os.path.lexists(root / (kind + suffix))
                            for suffix in (".run.json", ".intent.json", ".lifecycle.json")),
                    "An unresolved Dot persistent launch or lifecycle remains; owner review required")
        yield


def safe_env():
    home = canonical_home()
    user = pwd.getpwuid(os.getuid()).pw_name
    # No inherited DEV/TEST, campaign, provider, Sentry, production, Docker,
    # GitHub, proxy, debug or credentials. Project's pinned Mise tools do setup.
    return {"HOME": str(home), "USER": user, "LOGNAME": user,
            "PATH": str(home / ".local/bin") + ":/usr/local/bin:/usr/bin:/bin",
            "LANG": "C.UTF-8", "HEX_OFFLINE": "1", "ERL_FLAGS": "+S 2:2"}


def docker(*args, stdin=None):
    result = subprocess.run([*DOCKER, *args], input=stdin, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, env=safe_env(), timeout=90, check=False)
    require(result.returncode == 0, "Dot owned Docker operation refused; inspect its exact private state")
    return result.stdout.decode().strip()


def free_port(port):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        try:
            probe.bind(("127.0.0.1", port))
        except OSError as exc:
            raise ProfileError("Dot reserved PostgreSQL port is occupied") from exc


def mode_name(kind):
    return "new_you_dot_" + kind


def allocation(kind, identity):
    require(kind in PORTS and bool(HEX32.fullmatch(identity)), "Dot allocation identity rejected")
    return {"kind": kind, "allocation_id": identity, "port": PORTS[kind],
            "database": mode_name(kind), "container_name": "newyou-dot-" + kind + "-" + identity,
            "volume_name": "newyou-dot-" + kind + "-" + identity + "-data",
            "marker": "newyou-dot:" + kind + ":" + identity, "container_id": None}


def validate_manifest(manifest):
    require(isinstance(manifest, dict) and set(manifest) == {"version", "state", "host", "image_id", "allocations"}
            and type(manifest["version"]) is int and manifest["version"] == 1 and manifest["host"] == "jc-kubuntu"
            and manifest["state"] == "ready" and manifest["image_id"] == IMAGE_ID
            and isinstance(manifest["allocations"], dict) and set(manifest["allocations"]) == set(PORTS),
            "Dot persistent profile is incomplete or malformed")
    rows = manifest["allocations"]
    for kind, row in rows.items():
        require(isinstance(row, dict) and isinstance(row.get("allocation_id"), str), "Dot allocation record rejected")
        expected = allocation(kind, row["allocation_id"])
        cid = row.get("container_id")
        require(isinstance(cid, str) and HEX64.fullmatch(cid), "Dot container identity rejected")
        expected["container_id"] = cid
        require(type(row.get("port")) is int and row == expected, "Dot allocation differs from fixed target")
    require(rows["dev"]["allocation_id"] != rows["test"]["allocation_id"]
            and rows["dev"]["container_id"] != rows["test"]["container_id"], "Dot allocations must be distinct")
    return manifest


def read_manifest(root):
    manifest = validate_manifest(parse_json(read_private(root / "manifest.json")))
    verify_distinct_credentials(root)
    return manifest


def docker_value(kind, identity, field):
    return docker(kind, "inspect", "--format", "{{json " + field + "}}", identity)


def parsed_value(kind, identity, field):
    return json.loads(docker_value(kind, identity, field))


def owner_labels(row):
    return {LABEL: row["allocation_id"], LABEL + ".kind": row["kind"]}


def verify_volume(row):
    labels = parsed_value("volume", row["volume_name"], ".Labels") or {}
    require(labels == owner_labels(row), "Dot volume ownership mismatch")


def verify_container(root, manifest, row, *, running=None):
    identity = row["container_id"]
    require(parsed_value("container", identity, ".Id") == identity
            and parsed_value("container", identity, ".Name") == "/" + row["container_name"]
            and parsed_value("container", identity, ".Image") == manifest["image_id"], "Dot container identity mismatch")
    labels = parsed_value("container", identity, ".Config.Labels") or {}
    require(all(labels.get(k) == v for k, v in owner_labels(row).items()), "Dot container ownership mismatch")
    expected = {"5432/tcp": [{"HostIp": "127.0.0.1", "HostPort": str(row["port"])}]}
    require(parsed_value("container", identity, ".HostConfig.PortBindings") == expected,
            "Dot container configured transport mismatch")
    actual_running = parsed_value("container", identity, ".State.Running")
    require(type(actual_running) is bool and (running is None or actual_running is running),
            "Dot container running state mismatch")
    if actual_running:
        require(parsed_value("container", identity, ".NetworkSettings.Ports") == expected,
                "Dot container actual transport mismatch")
    require(parsed_value("container", identity, ".HostConfig.Memory") == MEMORY
            and parsed_value("container", identity, ".HostConfig.MemorySwap") == MEMORY
            and parsed_value("container", identity, ".HostConfig.NanoCpus") == 1_000_000_000
            and parsed_value("container", identity, ".HostConfig.PidsLimit") == 256
            and parsed_value("container", identity, ".HostConfig.RestartPolicy") == {"Name": "no", "MaximumRetryCount": 0},
            "Dot container resource/restart cap mismatch")
    mounts = parsed_value("container", identity, ".Mounts")
    require(isinstance(mounts, list) and len(mounts) == 2
            and any(m.get("Type") == "volume" and m.get("Name") == row["volume_name"]
                    and m.get("Destination") == "/var/lib/postgresql" and m.get("RW") is True for m in mounts)
            and any(m.get("Type") == "bind" and m.get("Destination") == "/run/dot-admin-password"
                    and m.get("Source") == str(root / (row["kind"] + ".admin-password"))
                    and m.get("RW") is False for m in mounts), "Dot container mounts mismatch")
    verify_volume(row)
    return actual_running


def secret(root, name):
    raw = read_private(root / name, 80)
    require(bool(re.fullmatch(rb"[0-9a-f]{64}\n", raw)), "Dot credential file format rejected")
    return raw.rstrip(b"\n")


def verify_distinct_credentials(root):
    values = [secret(root, kind + suffix) for kind in PORTS for suffix in (".password", ".admin-password")]
    require(len(set(values)) == len(values), "Dot persistent credentials are not independent")


def private_sql(row, sql):
    return docker("exec", "-i", "--user", "postgres", row["container_id"],
                  "psql", "-X", "-v", "ON_ERROR_STOP=1", "-qAt", "-U", "postgres", "-d", "postgres", stdin=sql.encode())


def verify_database(root, manifest, row):
    verify_container(root, manifest, row, running=True)
    name, marker = row["database"], row["marker"]
    # All interpolated fields are fixed identifiers and validated lowercase hex.
    check = f"""
SELECT current_setting('server_version_num')::integer=180006
 AND pg_catalog.shobj_description(d.oid,'pg_database')='{marker}' AND d.datdba=r.oid
 AND r.rolcanlogin AND NOT (r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls)
 AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database x WHERE x.datdba=r.oid AND x.oid<>d.oid)
 AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_database x WHERE x.oid<>d.oid AND x.datallowconn
                  AND has_database_privilege(r.rolname,x.oid,'CONNECT'))
 AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members m WHERE m.member=r.oid)
FROM pg_database d JOIN pg_roles r ON r.rolname='{name}' WHERE d.datname='{name}';
"""
    require(private_sql(row, check) == "t", "Actual Dot persistent database owner/marker/role mismatch")
    # Check the actual restricted login, not only the privileged catalogue.
    password = secret(root, row["kind"] + ".password")
    app_sql = "SELECT current_database() = '" + name + "' AND current_user = '" + name + "';"
    data = password + b"\n" + app_sql.encode() + b"\n"
    require(docker("exec", "-i", row["container_id"], "sh", "-c",
                   'IFS= read -r PGPASSWORD; export PGPASSWORD; exec psql -X -v ON_ERROR_STOP=1 -qAt -h 127.0.0.1 -U "$1" -d "$1"',
                   "dot", name, stdin=data) == "t", "Actual Dot restricted login rejected")


def ensure_ports_unmapped():
    for port in PORTS.values():
        free_port(port)
    for identity in docker("ps", "-aq", "--no-trunc").splitlines():
        require(HEX64.fullmatch(identity), "Unexpected Docker identity while checking allocations")
        bindings = parsed_value("container", identity, ".HostConfig.PortBindings") or {}
        for values in bindings.values():
            for value in values or []:
                require(str(value.get("HostPort")) not in {str(p) for p in PORTS.values()},
                        "An existing container reserves a Dot persistent port")


def provision(root, lease=None):
    # Never overwrite or adopt an incomplete existing profile. Both intended
    # identities are journalled before Docker side effects; partial work is held.
    require(not root.exists(), "Dot persistent profile already exists; use status or obtain owner recovery review")
    require(root.parent.resolve() == root.parent and root.parent.is_dir()
            and root.parent.stat().st_uid == os.getuid(), "Dot profile parent rejected")
    ensure_ports_unmapped()
    root.mkdir(mode=0o700)
    private_directory(root)
    # Persist the new private directory entry itself before any child
    # allocation may be published to Docker. A crash cannot lose the only
    # ownership journal directory while leaving a created external resource.
    parent_fd = os.open(root.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(parent_fd)
    finally:
        os.close(parent_fd)
    with locked(root, *PORTS):
        ensure_ports_unmapped()
        image_id = docker("image", "inspect", "--format", "{{.Id}}", IMAGE_TAG)
        require(image_id == IMAGE_ID and IMAGE_DIGEST in json.loads(docker("image", "inspect", "--format", "{{json .RepoDigests}}", IMAGE_TAG)),
                "Local PostgreSQL image no longer matches the reviewed stock digest")
        manifest = {"version": 1, "state": "provisioning", "host": "jc-kubuntu", "image_id": image_id,
                    "allocations": {k: allocation(k, secrets.token_hex(16)) for k in PORTS}}
        path = root / "manifest.json"
        durable_write(path, json_bytes(manifest))
        require(lease is not None, "Dot provisioning requires the common capacity lease")
        lease.begin("focused")
        for kind, row in manifest["allocations"].items():
            for suffix in (".password", ".admin-password"):
                durable_write(root / (kind + suffix), (secrets.token_hex(32) + "\n").encode())
            names = docker("ps", "-aq", "--filter", "name=^/" + row["container_name"] + "$")
            volumes = docker("volume", "ls", "-q", "--filter", "name=^" + row["volume_name"] + "$")
            require(not names and not volumes, "Unexpected existing Dot resource; no adoption")
            labels = [arg for k, v in owner_labels(row).items() for arg in ("--label", k + "=" + v)]
            require(docker("volume", "create", "--name", row["volume_name"], *labels) == row["volume_name"],
                    "Dot volume creation identity unavailable")
            verify_volume(row)
            identity = docker("create", "--name", row["container_name"], *labels, "--restart=no",
                              "--memory", str(MEMORY), "--memory-swap", str(MEMORY), "--cpus", "1", "--pids-limit", "256",
                              "--publish", "127.0.0.1:" + str(row["port"]) + ":5432",
                              "--mount", "type=volume,src=" + row["volume_name"] + ",dst=/var/lib/postgresql",
                              "--mount", "type=bind,src=" + str(root / (kind + ".admin-password")) + ",dst=/run/dot-admin-password,readonly",
                              "--env", "POSTGRES_PASSWORD_FILE=/run/dot-admin-password", image_id)
            require(HEX64.fullmatch(identity), "Dot container creation identity unavailable")
            row["container_id"] = identity
            durable_write(path, json_bytes(manifest), replace=True)
            verify_container(root, manifest, row, running=False)
            free_port(row["port"])
            docker("start", identity)
            verify_container(root, manifest, row, running=True)
            wait_ready(row)
            password = secret(root, kind + ".password").decode()
            name, marker = row["database"], row["marker"]
            private_sql(row, f"""
CREATE ROLE {name} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '{password}';
CREATE DATABASE {name} OWNER {name};
COMMENT ON DATABASE {name} IS '{marker}';
REVOKE CONNECT ON DATABASE postgres FROM PUBLIC;
REVOKE CONNECT ON DATABASE template1 FROM PUBLIC;
REVOKE ALL ON DATABASE {name} FROM PUBLIC;
""")
            verify_database(root, manifest, row)
        verify_distinct_credentials(root)
        manifest["state"] = "ready"
        validate_manifest(manifest)
        durable_write(path, json_bytes(manifest), replace=True)
        lease.complete()
        lease.expect_success()
        print("Dot persistent DEV and TEST provisioned independently; actual ownership and login checks passed")


def wait_ready(row):
    for _ in range(60):
        try:
            docker("exec", "--user", "postgres", row["container_id"], "pg_isready", "-h", "127.0.0.1", "-q")
            return
        except ProfileError:
            time.sleep(0.5)
    raise ProfileError("Owned Dot PostgreSQL did not become ready; preserve evidence")


def git_value(root, *args):
    env = safe_env() | {"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}
    completed = subprocess.run(["/usr/bin/git", "--no-replace-objects", "--no-optional-locks", "-c",
                                "core.fsmonitor=false", *args], cwd=root, env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False, text=True)
    require(completed.returncode == 0, "Dot checkout binding unavailable")
    return completed.stdout.strip()


def checkout_binding(root):
    require(root.resolve() == root and Path(__file__).resolve() == root / "tools/dot_database.py"
            and git_value(root, "rev-parse", "--show-toplevel") == str(root)
            and git_value(root, "ls-files", "--error-unmatch", "tools/dot_database.py") == "tools/dot_database.py"
            and git_value(root, "config", "--get", "remote.origin.url") in (
                "https://github.com/Carpe-Diem-Media/NewYou.git", "git@github.com:Carpe-Diem-Media/NewYou.git")
            and not git_value(root, "status", "--porcelain", "--untracked-files=normal"),
            "Dot persistent command needs an exact clean isolated checkout")
    head, tree = git_value(root, "rev-parse", "HEAD"), git_value(root, "rev-parse", "HEAD^{tree}")
    require(HEX40.fullmatch(head) and HEX40.fullmatch(tree), "Dot checkout source/tree rejected")
    return head, tree


def focused_command(kind, args):
    if args in (["mix", "ecto.migrate"], ["mix", "ecto.migrate", "--quiet"]):
        return args
    require(kind == "test" and len(args) >= 3 and args[:2] == ["mix", "test"],
            "Only explicit synthetic migration or bounded focused TEST commands are supported")
    targets, expect_value = [], False
    for word in args[2:]:
        if expect_value:
            require(word.isdecimal() and int(word) <= 9_999_999, "Dot focused argument rejected")
            expect_value = False
        elif word in ("--seed", "--timeout", "--max-cases"):
            expect_value = True
        elif word in ("--trace", "--warnings-as-errors"):
            continue
        else:
            require(TEST_FILE.fullmatch(word) and ".." not in word.split("/"), "Dot focused test target rejected")
            targets.append(word)
    require(not expect_value and 1 <= len(targets) <= 8 and len(set(targets)) == len(targets),
            "Dot persistent TEST is targeted only, not a canonical full suite")
    return args


@contextlib.contextmanager
def capacity_slot(checkout, head, tree):
    """Before dual-lane qualification, retain the existing common exclusion.

    A focused local operation never grants a canonical receipt. Unknown process
    drain or failed launch leaves the existing durable common journal held.
    """
    base = git_value(checkout, "rev-parse", "refs/remotes/origin/main")
    merge_base = git_value(checkout, "merge-base", head, base)
    require(HEX40.fullmatch(base) and HEX40.fullmatch(merge_base), "Dot focused base binding unavailable")
    with full_lease.acquire("serial", {"head": head, "tree": tree, "base": base,
                                       "merge_base": merge_base}, checkout) as lease:
        yield lease


def run_profile(state, kind, args, checkout):
    args = focused_command(kind, args)
    head, tree = checkout_binding(checkout)
    with locked(state, kind), capacity_slot(checkout, head, tree) as lease:
        manifest = read_manifest(state)
        row = manifest["allocations"][kind]
        verify_database(state, manifest, row)
        # Both fixed private intent and existing common lease survive an
        # uncertain launch; the subreaper accounts for markerless descendants.
        operation = lease.begin("focused")
        intent_path = state / (kind + ".intent.json")
        intent = {"operation": operation["id"], "lease": lease.row["lease"],
                  "owner": lease.row["owner"], "allocation": row["allocation_id"],
                  "phase": "launch-intent", "launch": None, "processes_drained": False}
        durable_write(intent_path, json_bytes(intent))
        record = {"version": 1, "allocation_id": row["allocation_id"], "kind": kind,
                  "project_root": str(checkout), "project_source": head, "project_tree": tree,
                  "host": "127.0.0.1", "port": row["port"], "database": row["database"],
                  "runtime_role": row["database"], "expected_owner": row["database"], "marker": row["marker"],
                  "password_file": str(state / (kind + ".password")), "lease_id": lease.row["lease"],
                  "operation_id": operation["id"]}
        record_path = state / (kind + ".run.json")
        data = json_bytes(record)
        durable_write(record_path, data)
        env = safe_env() | {"MIX_ENV": kind, "NEWYOU_DOT_DB_RECORD": str(record_path),
                            "NEWYOU_DOT_DB_RECORD_SHA256": hashlib.sha256(data).hexdigest(),
                            full_lease.TAG: operation["id"]}
        proc = subprocess.Popen([str(canonical_home() / ".local/bin/mise"), "exec", "--", *args],
                                cwd=checkout, env=env, start_new_session=True, pass_fds=(lease.fd,))
        lease.record_launch(proc.pid)
        intent["launch"] = lease.load()["operation"]["launch"]
        durable_write(intent_path, json_bytes(intent), replace=True)
        # The current common subreaper reaps exited adopted children during
        # the wait; live descendants remain subject to final custody proof.
        full_lease.wait_managed(proc)
        result = proc.wait()
        require(full_lease.valid_identity(intent["launch"])
                and full_lease.identity(proc.pid) != intent["launch"]
                and not full_lease.surviving_children(),
                "Owned Dot development descendants not proven drained; recovery review required")
        intent["processes_drained"] = True
        durable_write(intent_path, json_bytes(intent), replace=True)
        if result != 0:
            # Like the canonical common lease, a red operation is not silently
            # reset; preserve both durable witnesses for reviewed recovery.
            return result
        require(read_private(record_path) == data, "Dot launch record changed")
        lease.complete()
        lease.expect_success()
        intent["phase"] = "clean"
        durable_write(intent_path, json_bytes(intent), replace=True)
        record_path.unlink()
        intent_path.unlink()
        return result


def operator(state, action, kind, lease=None):
    with locked(state, kind):
        manifest = read_manifest(state)
        row = manifest["allocations"][kind]
        running = verify_container(state, manifest, row)
        if (action == "start" and not running) or (action == "stop" and running):
            if action == "start":
                free_port(row["port"])
            require(lease is not None, "Dot lifecycle requires the common capacity lease")
            operation = lease.begin("focused")
            intent_path = state / (kind + ".lifecycle.json")
            intent = {"operation": operation["id"], "lease": lease.row["lease"],
                      "owner": lease.row["owner"], "action": action, "container": row["container_id"],
                      "allocation": row["allocation_id"], "port": row["port"], "phase": "intent"}
            durable_write(intent_path, json_bytes(intent))
            # A timed-out Docker operation is still uncertain; neither private
            # nor common intent may be cleared until exact reconciliation.
            docker(action, row["container_id"])
            if action == "start":
                wait_ready(row)
                verify_database(state, manifest, row)
            else:
                verify_container(state, manifest, row, running=False)
            lease.complete()
            lease.expect_success()
            intent["phase"] = "clean"
            durable_write(intent_path, json_bytes(intent), replace=True)
            intent_path.unlink()
        elif running:
            verify_database(state, manifest, row)
        print("Dot persistent " + kind + " ownership verified; " + ("stopped" if not verify_container(state, manifest, row) else "running"))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    create = sub.add_parser("provision")
    create.add_argument("--confirm-local-synthetic", action="store_true", required=True)
    for action in ("status", "start", "stop", "run"):
        p = sub.add_parser(action)
        p.add_argument("kind", choices=PORTS)
        if action == "run":
            p.add_argument("args", nargs=argparse.REMAINDER)
    raw = list(sys.argv[1:] if argv is None else argv)
    options = parser.parse_args(raw)
    try:
        root = state_root()
        if options.operation == "provision":
            checkout = Path.cwd()
            head, tree = checkout_binding(checkout)
            with capacity_slot(checkout, head, tree) as lease:
                provision(root, lease)
        elif options.operation == "run":
            require(len(raw) >= 4 and raw[:2] == ["run", options.kind] and raw[2] == "--",
                    "Use an explicit -- before the focused Mix command")
            return run_profile(root, options.kind, raw[3:], Path.cwd())
        elif options.operation in ("start", "stop"):
            checkout = Path.cwd()
            head, tree = checkout_binding(checkout)
            with capacity_slot(checkout, head, tree) as lease:
                operator(root, options.operation, options.kind, lease)
        else:
            operator(root, options.operation, options.kind)
        return 0
    except (ProfileError, admission.AdmissionError, OSError, ValueError, subprocess.TimeoutExpired) as exc:
        print(str(exc) if isinstance(exc, (ProfileError, admission.AdmissionError)) else "Dot persistent profile operation failed; owned state retained", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
