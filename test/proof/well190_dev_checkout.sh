#!/usr/bin/env bash
set -euo pipefail
umask 077

# The outer process can connect only to this job's disposable PostgreSQL service.
# The BEAM and TLS receiver run together with loopback as their only interface.
if [[ "$1" == --isolated ]]; then
  directory="$2"
  ip link set lo up
  sysctl -q -w net.ipv4.ip_unprivileged_port_start=0
  if [[ -n "${SUDO_UID:-}" ]]; then
    exec setpriv --reuid "$SUDO_UID" --regid "${SUDO_GID:?missing sudo group}" --clear-groups bash "$0" --run "$directory"
  fi
  exec bash "$0" --run "$directory"
fi

if [[ "$1" == --run ]]; then
  directory="$2"
  test "$(ip -o link show | wc -l)" -eq 1
  if ip -4 route get 192.0.2.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then
    echo 'External routing is present; DEV checkout proof refused.' >&2
    exit 1
  fi
  test -S "$directory/postgres.sock"
  socat TCP4-LISTEN:55433,bind=127.0.0.1,reuseaddr,fork "UNIX-CONNECT:$directory/postgres.sock" &
  for _ in {1..40}; do
    [[ -z "$(ss -ltnH 'sport = :55433')" ]] || break
    sleep 0.05
  done
  test -n "$(ss -ltnH 'sport = :55433')"
  echo 'DEV checkout proof has no external IPv4 or IPv6 route.'
  unset PHX_SERVER
  exec elixir -pa '_build/dev/lib/*/ebin' -e '
    Mix.start()
    Mix.env(:dev)
    Application.put_all_env(Config.Reader.read!("config/config.exs", env: :dev, target: Mix.target()))
    Code.require_file("test/proof/well190_dev_checkout.exs")
  ' -- "$directory"
fi

[[ "$1" == --ci && "${GITHUB_ACTIONS:-}" == true && -n "${P815_JOB_DATABASE:-}" ]]
[[ "$TEST_DATABASE_HOST" == 127.0.0.1 && "$TEST_DATABASE_PORT" == 55433 ]]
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
test -S "$directory/postgres.sock"

if unshare --user --map-root-user --net true 2>/dev/null; then
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc \
    bash "$0" --isolated "$directory"
else
  sudo --non-interactive --preserve-env=PATH,GITHUB_ACTIONS,P815_JOB_DATABASE,TEST_DATABASE_HOST,TEST_DATABASE_PORT,TEST_DATABASE_USERNAME,TEST_DATABASE_NAME,TEST_DATABASE_PASSWORD \
    unshare --net --pid --fork --kill-child --mount-proc bash "$0" --isolated "$directory"
fi
