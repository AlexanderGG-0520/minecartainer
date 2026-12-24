#!/usr/bin/env bash
set -Eeuo pipefail

# shellcheck disable=SC1090 # The container path can be overridden for host-side verification.
__SOURCED=1 source "${MINECARTAINER_ENTRYPOINT:-/entrypoint.sh}"

run_reset_expect_failure() {
  local fixture_dir="$1" log_file="$2"
  if (reset_world) > "$log_file" 2>&1; then
    echo "world reset unexpectedly succeeded for ${fixture_dir}" >&2
    return 1
  fi
  [[ -s "${fixture_dir}/qa-world/level.dat" ]]
  [[ -f "${fixture_dir}/reset-world.flag" ]]
  [[ -z "$(find "${fixture_dir}/backups" -type f -name '*.tar.gz' -print -quit)" ]]
  [[ -z "$(find "${fixture_dir}/backups" -type f -name '.*.tmp.*' -print -quit)" ]]
}

DATA_DIR=/data/.minecartainer-qa-reset-permission
export LEVEL_NAME=qa-world RESET_WORLD_BACKUP=true RESET_WORLD_REMOVE_MODS=false
mkdir -p "${DATA_DIR}/qa-world" "${DATA_DIR}/backups"
printf 'permission-protected world\n' > "${DATA_DIR}/qa-world/level.dat"
touch "${DATA_DIR}/reset-world.flag"
chmod 0500 "${DATA_DIR}/backups"
run_reset_expect_failure "$DATA_DIR" /tmp/qa-reset-permission.log
chmod 0700 "${DATA_DIR}/backups"
rm -rf "$DATA_DIR"

DATA_DIR=/data/.minecartainer-qa-reset-capacity
mkdir -p "${DATA_DIR}/qa-world" "${DATA_DIR}/backups"
python3 -c 'import pathlib; pathlib.Path("/data/.minecartainer-qa-reset-capacity/qa-world/large.bin").write_bytes(bytes(range(256))*512)'
printf 'capacity-protected world\n' > "${DATA_DIR}/qa-world/level.dat"
touch "${DATA_DIR}/reset-world.flag"
if (
  ulimit -c 0
  ulimit -f 1
  reset_world
) > /tmp/qa-reset-capacity.log 2>&1; then
  echo 'world reset unexpectedly succeeded beyond the injected file-size limit' >&2
  exit 1
fi
[[ -s "${DATA_DIR}/qa-world/level.dat" ]]
[[ -f "${DATA_DIR}/reset-world.flag" ]]
[[ -z "$(find "${DATA_DIR}/backups" -type f -name '*.tar.gz' -print -quit)" ]]
[[ -z "$(find "${DATA_DIR}/backups" -type f -name '.*.tmp.*' -print -quit)" ]]
rm -rf "$DATA_DIR"
