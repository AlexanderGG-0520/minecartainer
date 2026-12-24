#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal shell metacharacters are test data.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
source ./scripts/lib/runtime_launch.sh

log() { :; }
run_phase_hooks() { :; }
die() { printf '%s\n' "$*" >&2; return 1; }
run_server() { printf '%s\0' "$@" > "$test_root/actual"; }
assert_args() {
  printf '%s\0' "$@" > "$test_root/expected"
  cmp "$test_root/expected" "$test_root/actual"
}

DATA_DIR="$test_root/data"
JVM_ARGS_FILE="$test_root/user jvm.args"
mkdir -p "$DATA_DIR"
cat > "$JVM_ARGS_FILE" <<'EOF'
# operator-owned settings
-Xmx512M
-Dorder=first -Dorder=last
-Dspace="hello world"
-Dsingle='two words'
-Descape="quote\" backslash\\ tab\t hash#"
-Dliteral=back\slash
-Dsafe='$(touch should-not-exist)*'
-Dquoted="discarded"# inline comment after quoted content
-Dnext=next

EOF
cp "$JVM_ARGS_FILE" "$test_root/original"
JAVA_MAJOR=8
TYPE=vanilla
runtime
assert_args java -Xmx512M -Dorder=first -Dorder=last '-Dspace=hello world' \
  '-Dsingle=two words' $'-Descape=quote" backslash\\ tab\t hash#' \
  '-Dliteral=back\slash' '-Dsafe=$(touch should-not-exist)*' \
  '-Dquoted=discarded-Dnext=next' -jar "$DATA_DIR/server.jar" nogui
cmp "$test_root/original" "$JVM_ARGS_FILE"
[[ ! -e should-not-exist ]]

TYPE=fabric
runtime
assert_args java -Xmx512M -Dorder=first -Dorder=last '-Dspace=hello world' \
  '-Dsingle=two words' $'-Descape=quote" backslash\\ tab\t hash#' \
  '-Dliteral=back\slash' '-Dsafe=$(touch should-not-exist)*' \
  '-Dquoted=discarded-Dnext=next' -jar "$DATA_DIR/fabric-server-launch.jar" nogui

for JAVA_MAJOR in 11 17 21 25; do
  TYPE=vanilla
  runtime
  assert_args java "@$JVM_ARGS_FILE" -jar "$DATA_DIR/server.jar" nogui
done

JAVA_MAJOR=8
TYPE=vanilla
printf '%s\0%s' '-Dfirst=valid' '-Dsecond=unsafe' > "$JVM_ARGS_FILE"
if runtime > /dev/null 2>&1; then
  echo 'NUL-containing JVM argument file was accepted' >&2
  exit 1
fi

printf '#!/usr/bin/env bash\nexit 0\n' > "$DATA_DIR/run.sh"
for TYPE in forge neoforge; do
  for JAVA_MAJOR in 8 21; do
    (runtime)
    assert_args bash -c 'exec "$@"' "$TYPE-run.sh" ./run.sh nogui
  done
done

echo "java launch arguments smoke passed"
