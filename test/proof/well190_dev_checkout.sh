#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
trap 'printf "DEV checkout launcher stopped in %s at line %s (exit %s)\n" "$phase" "$LINENO" "$?" >&2' ERR
phase="${1:-missing-mode}"

require_private_namespace() {
  local current
  current="$(readlink /proc/self/ns/net)"
  if [[ "$1" != net:\[*\] || "$current" != net:\[*\] || "$current" == "$1" ]]; then
    echo 'DEV checkout proof requires a network namespace distinct from the job host.' >&2
    exit 1
  fi
}

# The outer process can connect only to this job's disposable PostgreSQL service.
# The BEAM and TLS receiver run together with loopback as their only enabled interface.
if [[ "$1" == --isolated ]]; then
  directory="$2"
  host_namespace="$3"
  require_private_namespace "$host_namespace"
  echo 'Configuring the DEV proof network namespace.'
  interfaces="$(ip -j link show | jq -r '.[] | select(.ifname != "lo" and (.flags | index("UP"))) | .ifname')"
  if [[ -n "$interfaces" ]]; then
    while IFS= read -r interface; do
      ip link set dev "$interface" down
    done <<< "$interfaces"
  fi
  ip link set lo up
  sysctl -q -w net.ipv4.ip_unprivileged_port_start=0
  if [[ -n "${SUDO_UID:-}" ]]; then
    exec setpriv --reuid "$SUDO_UID" --regid "${SUDO_GID:?missing sudo group}" --clear-groups bash "$0" --run "$directory" "$host_namespace" "$4"
  fi
  exec bash "$0" --run "$directory" "$host_namespace" "$4"
fi

if [[ "$1" == --run ]]; then
  directory="$2"
  require_private_namespace "$3"
  if ! ip -j link show | jq -e '
    map(select(.flags | index("UP"))) | length == 1 and
    .[0].ifname == "lo" and (.[0].flags | index("LOOPBACK") != null)
  ' >/dev/null; then
    echo 'Expected loopback as the sole enabled DEV proof network interface.' >&2
    exit 1
  fi
  if ip -4 route get 192.0.2.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then
    echo 'External routing is present; DEV checkout proof refused.' >&2
    exit 1
  fi
  if [[ ! -S "$directory/postgres.sock" ]]; then
    echo 'The job PostgreSQL relay socket is unavailable inside the network namespace.' >&2
    exit 1
  fi
  socat TCP4-LISTEN:55433,bind=127.0.0.1,reuseaddr,fork "UNIX-CONNECT:$directory/postgres.sock" &
  listener_ready=false
  for _ in {1..100}; do
    if ( : </dev/tcp/127.0.0.1/55433 ) 2>/dev/null; then
      listener_ready=true
      break
    fi
    sleep 0.05
  done
  if [[ "$listener_ready" != true ]]; then
    echo 'The loopback PostgreSQL relay did not begin accepting TCP connections.' >&2
    exit 1
  fi
  echo 'DEV checkout proof has no external IPv4 or IPv6 route.'
  unset PHX_SERVER
  group="$4"
  args=("$directory")
  [[ "$group" == full ]] || args+=("$group")
  exec elixir -pa '_build/dev/lib/*/ebin' -e '
    Mix.start()
    Mix.env(:dev)
    Application.put_all_env(Config.Reader.read!("config/config.exs", env: :dev, target: Mix.target()))
    Code.require_file("test/proof/well190_dev_checkout.exs")
  ' -- "${args[@]}"
fi

[[ "$1" == --ci && "${GITHUB_ACTIONS:-}" == true && -n "${P815_JOB_DATABASE:-}" ]]
[[ $# -le 2 ]]
group="${2:-full}"
case "$group" in full|fast|worker|postgres|repo-exit) ;; *) echo 'Invalid DEV proof group.' >&2; exit 1 ;; esac
[[ "$TEST_DATABASE_HOST" == 127.0.0.1 && "$TEST_DATABASE_PORT" == 55433 ]]
host_namespace="$(readlink /proc/self/ns/net)"
directory="$(mktemp -d)"
setsid socat "UNIX-LISTEN:$directory/postgres.sock,mode=0600,fork" TCP4:127.0.0.1:55433 &
relay=$!
cleanup() {
  kill -TERM -- "-$relay" 2>/dev/null || true
  wait "$relay" 2>/dev/null || true
  rm -f -- "$directory/postgres.sock" "$directory/receiver.pem"
  rmdir -- "$directory"
}
trap cleanup EXIT

for _ in {1..40}; do
  [[ ! -S "$directory/postgres.sock" ]] || break
  sleep 0.05
done
if [[ ! -S "$directory/postgres.sock" ]]; then
  echo 'The job PostgreSQL relay did not create its Unix socket.' >&2
  exit 1
fi

if unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null; then
  echo 'Starting the DEV proof in an unprivileged network namespace.'
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc \
    bash "$0" --isolated "$directory" "$host_namespace" "$group"
else
  echo 'Starting the DEV proof in a privileged network namespace, then dropping privileges.'
  sudo --non-interactive --preserve-env=PATH,GITHUB_ACTIONS,P815_JOB_DATABASE,TEST_DATABASE_HOST,TEST_DATABASE_PORT,TEST_DATABASE_USERNAME,TEST_DATABASE_NAME,TEST_DATABASE_PASSWORD \
    unshare --net --pid --fork --kill-child --mount-proc bash "$0" --isolated "$directory" "$host_namespace" "$group"
fi
