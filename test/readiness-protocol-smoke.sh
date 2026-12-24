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
SERVER_PID_FILE="$test_root/probe.pid"
write_server_process_marker "$BASHPID"
server_process_probe || { echo 'valid process marker failed probe' >&2; exit 1; }
printf '%s 0\n' "$BASHPID" > "$SERVER_PID_FILE"
if server_process_probe; then
  echo 'PID reuse marker passed liveness probe' >&2
  exit 1
fi
printf '%s\n' "$BASHPID" > "$SERVER_PID_FILE"
if server_process_probe; then
  echo 'legacy or incomplete process marker passed liveness probe' >&2
  exit 1
fi
unset SERVER_PID_FILE

start_fixture() {
  local mode="$1" port="$2" delay="${3:-0}" host="${4:-127.0.0.1}"
  rm -f "$test_root/fixture.port"
  python3 test/fixtures/minecraft-status-server.py "$mode" "$port" "$delay" \
    "$test_root/fixture.port" "$host" &
  fixture_pid=$!
  for _ in {1..100}; do
    [[ -s "$test_root/fixture.port" ]] && return 0
    sleep 0.02
  done
  echo "status fixture failed to bind ${host}:${port}" >&2
  return 1
}
stop_fixture() {
  [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
  wait "$fixture_pid" 2>/dev/null || true
  fixture_pid=''
}
free_port() {
  python3 -c 'import socket, sys; host=sys.argv[1] if len(sys.argv)>1 else "127.0.0.1"; family=socket.AF_INET6 if ":" in host else socket.AF_INET; sock=socket.socket(family); sock.bind((host, 0)); print(sock.getsockname()[1]); sock.close()' "${1:-127.0.0.1}"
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

for invalid_mode in bad-json wrong-id truncated; do
  invalid_port="$(free_port)"
  start_fixture "$invalid_mode" "$invalid_port"
  if minecraft_status_ping 127.0.0.1 "$invalid_port" 1; then
    echo "${invalid_mode} status response passed readiness" >&2
    exit 1
  fi
  stop_fixture
done

stall_port="$(free_port)"
start_fixture stall "$stall_port"
if minecraft_status_ping 127.0.0.1 "$stall_port" 1; then
  echo 'stalled status response passed readiness' >&2
  exit 1
fi
stop_fixture

ipv6_port="$(free_port ::1)"
start_fixture status "$ipv6_port" 0 ::1
minecraft_status_ping ::1 "$ipv6_port" 1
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
