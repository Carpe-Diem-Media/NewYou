#!/usr/bin/env bash
# mise exec -- bash tools/disposable_test.sh 55788 -- mix cmd bash test/proof/well288_workload.sh
set -euo pipefail
umask 077
: "${NEWYOU_DISPOSABLE_TEST_ID:?requires disposable TEST}"
port=${TEST_DATABASE_PORT:?}
if [[ ${1:-} == --inside ]]; then
  ip link set lo up
  [[ $(ip -o link show up | awk '{print $2}') == lo: ]]
  if ip -4 route get 192.0.2.1 2>/dev/null || ip -6 route get 2001:db8::1 2>/dev/null; then
    exit 1
  fi
  echo "IW loopback only, IPv4 and IPv6 external routes unavailable"
  socat "TCP4-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork" "UNIX-CONNECT:$2/pg" &
  relay=$!
  trap 'kill "$relay" 2>/dev/null || true' EXIT
  export WELL288_LOOPBACK=1
  mise exec -- mix test test/new_you/commerce/integrated_workload_test.exs
  exit
fi

# Only the disposable PostgreSQL endpoint crosses the network namespace.
dir=$(mktemp -d)
socat "UNIX-LISTEN:$dir/pg,fork" "TCP4:127.0.0.1:$port" &
relay=$!
trap 'kill "$relay" 2>/dev/null || true; rm -f "$dir/pg"; rmdir "$dir"' EXIT
unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc bash "$0" --inside "$dir"
