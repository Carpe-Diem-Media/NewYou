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
  5432|55432|55433) die 'The selected port is reserved for existing PostgreSQL services.' ;;
esac

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
docker=(docker --host unix:///var/run/docker.sock)

# The broad public entrypoint obtains the same full lease before probing a
# port or starting any DB/command. Targeted standalone Mix tasks remain free.
# A nested handoff must present a real inherited descriptor, not merely an ID.
managed=false
broad=false
case ${2:-} in
  check|check.deep) broad=true ;;
  test)
    # Only proven explicit file targets are standalone development focus.
    target_found=false
    value_expected=false
    for word in "${@:3}"; do
      if [[ $value_expected == true ]]; then
        [[ $word =~ ^[0-9]+$ ]] || broad=true
        value_expected=false
      elif [[ $word == --seed || $word == --timeout || $word == --max-cases ]]; then
        value_expected=true
      elif [[ $word == --trace || $word == --warnings-as-errors ]]; then
        :
      elif [[ $word =~ ^test/([A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+_test\.exs(:[1-9][0-9]*)*$ && $word != */../* ]]; then
        target_found=true
      else
        broad=true
      fi
    done
    if [[ $target_found == false || $value_expected == true ]]; then broad=true; fi ;;
  do)
    task_boundary=true
    for word in "${@:3}"; do
      if [[ $word == + ]]; then task_boundary=true; continue; fi
      if [[ $task_boundary == true ]]; then
        case ${word%,} in test|check|check.deep) broad=true ;; esac
      fi
      if [[ $word == *, ]]; then task_boundary=true; else task_boundary=false; fi
    done ;;
esac
if [[ -v NEWYOU_FULL_LEASE_FD || -v NEWYOU_FULL_LEASE_ID || -v NEWYOU_FULL_LEASE_EXECUTION ]]; then
  managed=true
  run_id=${NEWYOU_FULL_LEASE_EXECUTION:-}
  [[ $run_id =~ ^[0-9a-f]{32}$ && ( -z $handoff_id || $handoff_id == "$run_id" ) ]] || die 'Invalid nested full-verification execution.'
  python3 -m tools.full_verification_lease claim "$run_id" "$port" || die 'Full-verification lease claim failed.'
elif [[ $broad == true ]]; then
  exec python3 -m tools.full_verification_lease direct "$port" "$handoff_id" -- "$@"
else
  run_id=${handoff_id:-$(openssl rand -hex 16)}
fi
lease_transition() {
  if [[ $managed == true ]]; then
    python3 -m tools.full_verification_lease "$1" "$run_id" "$port" "${@:2}"
  fi
}

# Docker also claims the exact port. A race cannot select a replacement port.
python3 - "$port" <<'PY' || { lease_transition clean || true; die 'The selected loopback port is unavailable.'; }
import socket
import sys

with socket.socket() as probe:
    probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        probe.bind(("127.0.0.1", int(sys.argv[1])))
    except OSError:
        sys.exit(1)
PY

container_name="newyou-test-$run_id"
evidence=$(mktemp -d /tmp/newyou-disposable-test.XXXXXXXX)
container=
creation_requested=false
owned() {
  local identity
  identity=$("${docker[@]}" inspect --format '{{.Id}} {{index .Config.Labels "io.newyou.disposable-test"}}' "$container") &&
    [[ $identity == "$container $run_id" ]]
}

cleanup() {
  local result=$? remaining= cleanup_proven=true
  trap - EXIT
  if [[ -n $container ]]; then
    if ! owned; then
      printf '%s\n' 'Container ownership verification failed. No cleanup was attempted.' >&2
      result=1
      cleanup_proven=false
    else
      if (( result != 0 )); then
        "${docker[@]}" logs "$container" >"$evidence/postgres.log" 2>&1 || true
      fi
      "${docker[@]}" rm -fv "$container" >/dev/null || { result=1; cleanup_proven=false; }
      remaining=$("${docker[@]}" ps -aq --no-trunc --filter "id=$container") || { result=1; cleanup_proven=false; }
      [[ -z $remaining ]] || { result=1; cleanup_proven=false; }
    fi
  elif [[ $creation_requested == true ]]; then
    cleanup_proven=false
  fi
  if [[ $managed == true && $cleanup_proven == true ]]; then
    lease_transition clean || result=1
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
lease_transition creating || die 'Could not persist disposable creation intent.'
creation_requested=true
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
lease_transition known "$container" || die 'Could not persist exact container identity.'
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
