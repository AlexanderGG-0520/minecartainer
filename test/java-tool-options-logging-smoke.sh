#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

JAVA_TOOL_OPTIONS='-Dexample.credential=secret-test-value' \
  __SOURCED=1 bash -c 'source ./entrypoint.sh' > "$test_root/output" 2>&1
if grep -Fq 'secret-test-value' "$test_root/output"; then
  echo 'entrypoint logged the caller-provided JAVA_TOOL_OPTIONS value' >&2
  exit 1
fi
echo 'JAVA_TOOL_OPTIONS logging smoke passed'
