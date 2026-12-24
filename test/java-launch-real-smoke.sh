#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
source ./scripts/lib/runtime_launch.sh
unset JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS

: "${JAVA_TEST_ROOT:?Set JAVA_TEST_ROOT to the directory containing zulu-8, zulu-11, zulu-17, zulu-21, and zulu-25 JDKs}"
for version in 8 11 17 21 25; do
  [[ -x "$JAVA_TEST_ROOT/zulu-$version/bin/java" ]] || { echo "Missing Java $version" >&2; exit 1; }
done
"$JAVA_TEST_ROOT/zulu-8/bin/javac" -d "$test_root" test/fixtures/JavaArgsProbe.java

JVM_ARGS_FILE="$test_root/user jvm.args"
cp test/fixtures/java-launch.args "$JVM_ARGS_FILE"
cp "$JVM_ARGS_FILE" "$test_root/original"
run_server() { "$@"; }
log() { :; }

for version in 8 11 17 21 25; do
  JAVA_MAJOR="$version"
  PATH="$JAVA_TEST_ROOT/zulu-$version/bin:$PATH" run_java_server -cp "$test_root" JavaArgsProbe > "$test_root/actual-$version"
done
for version in 8 17 21 25; do
  if ! cmp "$test_root/actual-11" "$test_root/actual-$version"; then
    diff -u "$test_root/actual-11" "$test_root/actual-$version" || true
    exit 1
  fi
done
cmp "$test_root/original" "$JVM_ARGS_FILE"
echo "real Java launcher arguments smoke passed"
