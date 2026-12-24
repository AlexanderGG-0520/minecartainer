#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
fixture_pid=''
cleanup() {
  [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
  rm -rf "$test_root"
}
trap cleanup EXIT
source ./scripts/lib/logging.sh
source ./scripts/lib/filesystem.sh
source ./scripts/lib/readiness.sh
DATA_DIR="$test_root/data"
mkdir -p "$DATA_DIR"
printf '# server-port=25565\nserver-port = 28651\nserver-ip = 192.0.2.55\n' > "$DATA_DIR/server.properties"
[[ "$(get_readiness_port)" == 28651 ]] || { echo 'configured server-port was ignored' >&2; exit 1; }
[[ "$(get_readiness_host)" == 192.0.2.55 ]] || { echo 'configured server-ip was ignored' >&2; exit 1; }
SERVER_PORT=28652
[[ "$(get_readiness_port)" == 28652 ]] || { echo 'SERVER_PORT did not take precedence' >&2; exit 1; }
SERVER_IP=127.0.0.1
[[ "$(get_readiness_host)" == 127.0.0.1 ]] || { echo 'SERVER_IP did not take precedence' >&2; exit 1; }
unset SERVER_PORT
unset SERVER_IP
READINESS_PORT=28653
[[ "$(get_readiness_port)" == 28653 ]] || { echo 'READINESS_PORT did not take precedence' >&2; exit 1; }
READINESS_HOST=127.0.0.1
[[ "$(get_readiness_host)" == 127.0.0.1 ]] || { echo 'READINESS_HOST did not take precedence' >&2; exit 1; }
unset READINESS_PORT
unset READINESS_HOST
READINESS_PORT=0
if validate_readiness_config; then
  echo 'invalid readiness port passed preflight validation' >&2
  exit 1
fi
unset READINESS_PORT
READINESS_PING_TIMEOUT=0
if validate_readiness_config; then
  echo 'invalid readiness timeout passed preflight validation' >&2
  exit 1
fi
unset READINESS_PING_TIMEOUT

start_fixture() {
  local mode="$1" port="$2" delay="${3:-0}"
  python3 test/fixtures/minecraft-status-server.py "$mode" "$port" "$delay" &
  fixture_pid=$!
}
stop_fixture() {
  [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
  wait "$fixture_pid" 2>/dev/null || true
  fixture_pid=''
}
free_port() {
  python3 -c 'import socket; sock = socket.socket(); sock.bind(("127.0.0.1", 0)); print(sock.getsockname()[1]); sock.close()'
}

status_port="$(free_port)"
start_fixture status "$status_port" 1.5
if minecraft_status_ping 127.0.0.1 "$status_port" 1; then
  echo 'status succeeded before delayed server response' >&2
  exit 1
fi
for _ in {1..30}; do
  if minecraft_status_ping 127.0.0.1 "$status_port" 1; then break; fi
  sleep 0.05
done
minecraft_status_ping 127.0.0.1 "$status_port" 1
stop_fixture

tcp_port="$(free_port)"
start_fixture tcp-only "$tcp_port"
if minecraft_status_ping 127.0.0.1 "$tcp_port" 1; then
  echo 'TCP-only service passed Minecraft protocol readiness' >&2
  exit 1
fi
stop_fixture

closed_port="$(free_port)"
if minecraft_status_ping 127.0.0.1 "$closed_port" 1; then
  echo 'closed port passed readiness' >&2
  exit 1
fi
if minecraft_status_ping 127.0.0.1 "$tcp_port" 0; then
  echo 'invalid timeout passed validation' >&2
  exit 1
fi
echo 'readiness protocol smoke passed'
