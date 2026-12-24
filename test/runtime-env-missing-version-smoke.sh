#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
source ./scripts/lib/runtime_env.sh
log() { :; }
os_release_field() { :; }
java() {
  if [[ "${1:-}" == -version ]]; then
    echo 'openjdk version "17"' >&2
  else
    echo '    java.specification.version = 17' >&2
  fi
}

detect_runtime_env
[[ "$RUNTIME_OS_VERSION" == unknown ]]
[[ "$RUNTIME_OS" == unknown ]]
[[ "$JAVA_MAJOR" == 17 ]]
echo 'missing OS version smoke passed'
