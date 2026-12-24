#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2032,SC2329 # Test state is scoped to subshells and the signal handler is invoked by trap.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
source ./scripts/lib/readiness.sh

if [[ "${1:-}" == install-failure || "${1:-}" == install-only ]]; then
  test_mode="$1"
  __SOURCED=1 source ./entrypoint.sh ignored
  DATA_DIR="$READINESS_TEST_DIR"
  EULA=true
  TYPE=vanilla
  ENABLE_RCON=false
  preflight
  if [[ "$test_mode" == install-failure ]]; then
    install() { return 23; }
  else
    install() { :; }
    INSTALL_ONLY=true
  fi
  run_runtime_phase
  exit $?
fi

if [[ "${1:-}" == worker ]]; then
  source ./scripts/lib/logging.sh
  source ./scripts/lib/filesystem.sh
  source ./scripts/lib/numeric_validation.sh
  source ./scripts/lib/shutdown.sh
  source ./scripts/lib/runtime_launch.sh
  DATA_DIR="$READINESS_TEST_DIR"
  SERVER_PID_FILE="$READINESS_TEST_DIR/server.pid"
  TYPE=velocity
  SERVER_PORT="$READINESS_TEST_PORT"
  READY_DELAY=0
  SHUTDOWN_WAIT_TIMEOUT=0
  SHUTDOWN_TERM_WAIT=2
  cleanup_rcon_lock_on_boot() { :; }
  run_rcon_startup_commands() { :; }
  worker_shutdown() {
    graceful_shutdown
  }
  trap worker_shutdown TERM INT QUIT
  # shellcheck disable=SC2016 # The child expands its own PID and environment.
  run_server bash -c 'printf "%s\n" "$$" > "$READINESS_TEST_DIR/child.pid"; exec sleep 60'
  exit $?
fi

test_root="$(mktemp -d)"
worker_pid=''
child_pid=''
fixture_pid=''
cleanup() {
  [[ -z "$worker_pid" ]] || kill -KILL "$worker_pid" 2>/dev/null || true
  [[ -z "$child_pid" ]] || kill -KILL "$child_pid" 2>/dev/null || true
  [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
  rm -rf "$test_root"
}
trap cleanup EXIT
export READINESS_TEST_DIR="$test_root/data"
mkdir -p "$READINESS_TEST_DIR"
stop_fixture() {
  [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
  [[ -z "$fixture_pid" ]] || wait "$fixture_pid" 2>/dev/null || true
  fixture_pid=''
}

python3 test/fixtures/minecraft-status-server.py status 0 0 "$READINESS_TEST_DIR/competition.port" &
fixture_pid=$!
# shellcheck disable=SC2016 # The child shell reads the portfile path from $1.
if ! timeout 10 bash -c 'until [[ -s "$1/competition.port" ]]; do sleep 0.05; done' _ "$READINESS_TEST_DIR"; then
  echo 'port competition fixture did not start' >&2
  exit 1
fi
competition_port="$(cat "$READINESS_TEST_DIR/competition.port")"
minecraft_status_ping 127.0.0.1 "$competition_port" 2
if (
  source ./scripts/lib/logging.sh
  source ./scripts/lib/filesystem.sh
  source ./scripts/lib/numeric_validation.sh
  source ./scripts/lib/shutdown.sh
  source ./scripts/lib/runtime_launch.sh
  DATA_DIR="$READINESS_TEST_DIR"
  SERVER_PORT="$competition_port"
  SERVER_PID_FILE="$READINESS_TEST_DIR/competition.pid"
  READY_DELAY=0
  SHUTDOWN_WAIT_TIMEOUT=0
  SHUTDOWN_TERM_WAIT=1
  cleanup_rcon_lock_on_boot() { :; }
  run_rcon_startup_commands() { :; }
  run_server bash -c 'exit 23'
) > "$test_root/competition.log" 2>&1; then
  echo 'competing Minecraft listener masked a dead server process' >&2
  exit 1
fi
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'port competition published readiness' >&2; exit 1; }
stop_fixture

start_worker() {
  local fixture_delay="${1:-0}"
  rm -f "$READINESS_TEST_DIR/child.pid" "$READINESS_TEST_DIR/port"
  python3 test/fixtures/minecraft-status-server.py status 0 "$fixture_delay" "$READINESS_TEST_DIR/port" &
  fixture_pid=$!
  # shellcheck disable=SC2016 # The child shell reads the portfile path from $1.
  if ! timeout 10 bash -c 'until [[ -s "$1/port" ]]; do sleep 0.05; done' _ "$READINESS_TEST_DIR"; then
    echo 'status fixture did not bind a port' >&2
    return 1
  fi
  READINESS_TEST_PORT="$(cat "$READINESS_TEST_DIR/port")"
  export READINESS_TEST_PORT
  bash "$0" worker > "$test_root/worker.log" 2>&1 &
  worker_pid=$!
  if [[ "$fixture_delay" != 0 ]]; then
    sleep 0.2
    [[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'readiness published before status became available' >&2; return 1; }
  fi
  # shellcheck disable=SC2016 # The child expands its positional argument.
  if ! timeout 10 bash -c 'until [[ -f "$1/.ready" && -s "$1/child.pid" ]]; do sleep 0.05; done' _ "$READINESS_TEST_DIR"; then
    cat "$test_root/worker.log" >&2
    return 1
  fi
  child_pid="$(cat "$READINESS_TEST_DIR/child.pid")"
  SERVER_PID_FILE="$READINESS_TEST_DIR/server.pid" server_process_probe \
    || { echo 'live server process failed liveness probe' >&2; return 1; }
}
start_worker 1
kill -KILL "$child_pid"
wait "$worker_pid" 2>/dev/null || true
worker_pid='' child_pid=''
stop_fixture
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'readiness survived server crash' >&2; exit 1; }

start_worker
kill -TERM "$worker_pid"
wait "$worker_pid"
worker_pid='' child_pid=''
stop_fixture
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'readiness survived SIGTERM' >&2; exit 1; }

start_worker
kill -KILL "$worker_pid"
wait "$worker_pid" 2>/dev/null || true
worker_pid=''
kill -KILL "$child_pid" 2>/dev/null || true
child_pid=''
stop_fixture
[[ -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'SIGKILL fixture did not leave readiness' >&2; exit 1; }

# A new process must clear an uncatchable SIGKILL's stale marker before install.
if (
  SERVER_PID_FILE="$READINESS_TEST_DIR/server.pid"
  __SOURCED=1 source ./entrypoint.sh
  DATA_DIR="$READINESS_TEST_DIR"
  EULA=''
  preflight
) > "$test_root/preflight.log" 2>&1; then
  echo 'preflight unexpectedly succeeded' >&2
  exit 1
fi
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'restart left stale readiness' >&2; exit 1; }
[[ ! -e "$READINESS_TEST_DIR/server.pid" ]] || { echo 'restart left stale process marker' >&2; exit 1; }

touch "$READINESS_TEST_DIR/.ready"
if bash "$0" install-failure > "$test_root/install.log" 2>&1; then
  echo 'failed installation unexpectedly succeeded' >&2
  exit 1
fi
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'failed install left stale readiness' >&2; exit 1; }

touch "$READINESS_TEST_DIR/.ready"
bash "$0" install-only > "$test_root/install-only.log" 2>&1
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'install-only left stale readiness' >&2; exit 1; }

start_worker
kill -TERM "$worker_pid"
wait "$worker_pid"
worker_pid='' child_pid=''
stop_fixture
[[ ! -e "$READINESS_TEST_DIR/.ready" ]] || { echo 'second restart left readiness' >&2; exit 1; }
echo 'readiness lifecycle smoke passed'
