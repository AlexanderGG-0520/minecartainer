#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
source ./scripts/lib/shutdown.sh
log() { :; }
SERVER_PID=4242
SERVER_HAS_PROCESS_GROUP=true
kill() {
  printf '%s\n' "$*" >> "$test_root/calls"
  if [[ "${FAIL_GROUP:-false}" == true && "$*" == '-TERM -4242' ]]; then return 1; fi
}

signal_server_process TERM
printf '%s\n' '-0 4242' '-TERM -4242' > "$test_root/expected"
cmp "$test_root/expected" "$test_root/calls"

: > "$test_root/calls"
FAIL_GROUP=true signal_server_process TERM
printf '%s\n' '-0 4242' '-TERM -4242' '-TERM 4242' > "$test_root/expected"
cmp "$test_root/expected" "$test_root/calls"

: > "$test_root/calls"
SERVER_HAS_PROCESS_GROUP=false
signal_server_process TERM
printf '%s\n' '-0 4242' '-TERM 4242' > "$test_root/expected"
cmp "$test_root/expected" "$test_root/calls"
echo 'shutdown signal once smoke passed'
