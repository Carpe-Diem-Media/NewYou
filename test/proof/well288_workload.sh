#!/usr/bin/env bash
# mise exec -- bash tools/disposable_test.sh 55788 -- mix cmd bash test/proof/well288_workload.sh
set -euo pipefail
umask 077
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  : "${P815_JOB_DATABASE:?requires isolated CI TEST}"
  [[ ${TEST_DATABASE_HOST:-} == 127.0.0.1 && ${TEST_DATABASE_PORT:-} == 55433 ]]
else
  : "${NEWYOU_DISPOSABLE_TEST_ID:?requires disposable TEST}"
fi
port=${TEST_DATABASE_PORT:?}
if [[ ${1:-} == --inside ]]; then
  ip link set lo up
  if [[ -n ${SUDO_UID:-} ]]; then
    exec setpriv --reuid "$SUDO_UID" --regid "${SUDO_GID:?missing sudo group}" --clear-groups env HOME="${3:?missing runner home}" bash "$0" --run "$2"
  fi
  exec bash "$0" --run "$2"
fi
if [[ ${1:-} == --run ]]; then
  [[ $(ip -o link show up | awk '{print $2}') == lo: ]]
  if ip -4 route get 192.0.2.1 2>/dev/null || ip -6 route get 2001:db8::1 2>/dev/null; then
    exit 1
  fi
  echo "IW loopback only, IPv4 and IPv6 external routes unavailable"
  socat "TCP4-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork" "UNIX-CONNECT:$2/pg" &
  relay=$!
  trap 'kill "$relay" 2>/dev/null || true' EXIT
  export WELL288_LOOPBACK=1
  if [[ -n ${NEWYOU_CI_TEST_EVENTS:-} ]]; then
    mix test --seed 288 --formatter ExUnit.CLIFormatter --formatter NewYou.CIExUnitFormatter test/new_you/commerce/integrated_workload_test.exs
  else
    mise exec -- mix test test/new_you/commerce/integrated_workload_test.exs
  fi
  exit
fi

# Only the disposable PostgreSQL endpoint crosses the network namespace.
dir=$(mktemp -d)
socat "UNIX-LISTEN:$dir/pg,fork" "TCP4:127.0.0.1:$port" &
relay=$!
trap 'kill "$relay" 2>/dev/null || true; rm -f "$dir/pg"; rmdir "$dir"' EXIT
if unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null; then
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc bash "$0" --inside "$dir"
elif [[ ${GITHUB_ACTIONS:-} == true ]]; then
  sudo --non-interactive --preserve-env=PATH,MIX_HOME,MIX_ARCHIVES,HEX_HOME,GITHUB_ACTIONS,P815_JOB_DATABASE,TEST_DATABASE_HOST,TEST_DATABASE_PORT,TEST_DATABASE_USERNAME,TEST_DATABASE_NAME,TEST_DATABASE_PASSWORD,MIX_ENV,NEWYOU_CI_TEST_MODE,NEWYOU_CI_TEST_EVENTS \
    unshare --net --pid --fork --kill-child --mount-proc bash "$0" --inside "$dir" "$HOME"
else
  echo 'A private network namespace is required.' >&2
  exit 1
fi
