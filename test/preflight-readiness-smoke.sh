#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

mkdir -p "$test_root/data"
touch "$test_root/data/.ready"

if (
  __SOURCED=1 source ./entrypoint.sh
  DATA_DIR="$test_root/data"
  EULA=""
  preflight
) >"$test_root/output" 2>&1; then
  echo "preflight unexpectedly accepted an empty EULA" >&2
  exit 1
fi

if [[ -e "$test_root/data/.ready" ]]; then
  echo "failed preflight left a stale readiness marker" >&2
  exit 1
fi

echo "preflight readiness smoke passed"
