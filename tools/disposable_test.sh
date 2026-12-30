#!/usr/bin/env bash
set -euo pipefail
umask 077

die() {
  printf '%s\n' "$1" >&2
  exit 1
}

handoff_id=
if [[ ${2:-} == --handoff-id ]]; then
  [[ ${3:-} =~ ^[0-9a-f]{32}$ ]] || die 'Invalid handoff execution ID.'
  handoff_id=$3
  set -- "$1" "${@:4}"
fi

[[ $# -ge 3 && $2 == -- && $3 == mix ]] ||
  die 'Usage: bash tools/disposable_test.sh PORT -- mix <task>'

port=$1
shift 2
if ! [[ $port =~ ^[1-9][0-9]{3,4}$ ]] || (( port < 1024 || port > 65535 )); then
  die 'Specify a loopback port between 1024 and 65535.'
fi
case $port in
  5432|55432|55433|55438) die 'The selected port is reserved for existing PostgreSQL services.' ;;
esac

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
docker=(docker --host unix:///var/run/docker.sock)

# Docker also claims the exact port. A race cannot select a replacement port.
python3 - "$port" <<'PY' || die 'The selected loopback port is unavailable.'
import socket
import sys

with socket.socket() as probe:
    probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        probe.bind(("127.0.0.1", int(sys.argv[1])))
    except OSError:
        sys.exit(1)
PY

run_id=${handoff_id:-$(openssl rand -hex 16)}
container_name="newyou-test-$run_id"
evidence=$(mktemp -d /tmp/newyou-disposable-test.XXXXXXXX)
container=
owned() {
  local identity
  identity=$("${docker[@]}" inspect --format '{{.Id}} {{index .Config.Labels "io.newyou.disposable-test"}}' "$container") &&
    [[ $identity == "$container $run_id" ]]
}

cleanup() {
  local result=$? remaining=
  trap - EXIT
  if [[ -n $container ]]; then
    if ! owned; then
      printf '%s\n' 'Container ownership verification failed. No cleanup was attempted.' >&2
      result=1
    else
      if (( result != 0 )); then
        "${docker[@]}" logs "$container" >"$evidence/postgres.log" 2>&1 || true
      fi
      "${docker[@]}" rm -fv "$container" >/dev/null || result=1
      remaining=$("${docker[@]}" ps -aq --no-trunc --filter "id=$container") || result=1
      [[ -z $remaining ]] || result=1
    fi
  fi
  rm -f -- "$evidence/admin-password"
  if (( result == 0 )); then
    rm -f -- "$evidence/mix.log" "$evidence/provision.log" "$evidence/allocation.log"
    rmdir -- "$evidence"
    if [[ -n $handoff_id ]]; then
      printf '\nDisposable TEST cleaned: %s %s %s\n' "$run_id" "$port" "$container"
    fi
  else
    printf 'Disposable TEST diagnostics: %s\n' "$evidence" >&2
  fi
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Docker may create a container even when its response is lost. Record the
# intended name and label before asking the daemon to create anything.
printf 'execution=%s\nname=%s\nport=%s\n' "$run_id" "$container_name" "$port" >"$evidence/allocation.log"

openssl rand -hex 24 >"$evidence/admin-password"
test_password=$(openssl rand -hex 24)

# Match hosted TEST's version and restricted role on an execution-owned server.
created_id=$("${docker[@]}" create \
  --name "$container_name" \
  --label "io.newyou.disposable-test=$run_id" \
  --publish "127.0.0.1:$port:5432" \
  --tmpfs /var/lib/postgresql \
  --mount "type=bind,src=$evidence/admin-password,dst=/run/admin-password,readonly" \
  --env POSTGRES_PASSWORD_FILE=/run/admin-password \
  postgres:18.6-alpine)

[[ $created_id =~ ^[0-9a-f]{64}$ ]] || die 'Docker did not return an exact container ID.'
container=$created_id
printf 'container=%s\n' "$container" >>"$evidence/allocation.log"
owned || die 'Container ownership verification failed before start.'
"${docker[@]}" start "$container" >/dev/null
[[ $("${docker[@]}" port "$container" 5432/tcp) == "127.0.0.1:$port" ]] ||
  die 'The disposable server did not bind to the selected loopback address.'

ready=false
for _ in {1..40}; do
  if "${docker[@]}" exec "$container" pg_isready -h 127.0.0.1 -q; then
    ready=true
    break
  fi
  sleep 0.25
done
[[ $ready == true ]] || die 'The disposable PostgreSQL server did not start.'

"${docker[@]}" exec -i --user postgres "$container" \
  psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$evidence/provision.log" 2>&1 <<SQL
CREATE ROLE new_you_test LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '$test_password';
CREATE DATABASE new_you_test OWNER new_you_test;
COMMENT ON DATABASE new_you_test IS 'newyou-disposable:$run_id';
SQL

export MIX_ENV=test NEWYOU_DISPOSABLE_TEST_ID="$run_id"
export TEST_DATABASE_HOST=127.0.0.1 TEST_DATABASE_PORT="$port"
export TEST_DATABASE_USERNAME=new_you_test TEST_DATABASE_NAME=new_you_test
export TEST_DATABASE_PASSWORD="$test_password"
unset test_password

mise exec -- "$@" 2>&1 | tee "$evidence/mix.log"
