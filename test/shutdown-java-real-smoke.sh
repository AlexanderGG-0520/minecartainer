#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
: "${JAVA_TEST_ROOT:?Set JAVA_TEST_ROOT to the directory containing the zulu-17 JDK}"
test_root="$(mktemp -d)"
server_pid=''
cleanup() {
  [[ -z "$server_pid" ]] || kill -KILL "$server_pid" 2>/dev/null || true
  rm -rf "$test_root"
}
trap cleanup EXIT
source ./scripts/lib/shutdown.sh
log() { :; }
"$JAVA_TEST_ROOT/zulu-17/bin/javac" --release 8 -d "$test_root" test/fixtures/ShutdownHookProbe.java
setsid "$JAVA_TEST_ROOT/zulu-17/bin/java" -cp "$test_root" ShutdownHookProbe \
  "$test_root/ready" "$test_root/saved" > "$test_root/output" 2>&1 &
server_pid=$!
SERVER_PID="$server_pid"
SERVER_HAS_PROCESS_GROUP=true
# shellcheck disable=SC2016 # The child expands its positional argument.
timeout 10 bash -c 'until [[ -s "$1" ]]; do sleep 0.05; done' _ "$test_root/ready"
signal_server_process TERM
wait "$server_pid" || true
server_pid=''
[[ "$(cat "$test_root/saved")" == saved ]]
echo 'real Java shutdown hook smoke passed'
