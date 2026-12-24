#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2032 # Test overrides are local to each sourced-entrypoint subshell.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

mkdir -p "$test_root/data/world" "$test_root/data/backups"
printf 'existing backup\n' > "$test_root/data/backups/world-20261225-000000.tar.gz"
printf 'world data\n' > "$test_root/data/world/level.dat"
touch "$test_root/data/reset-world.flag"

if (
  __SOURCED=1 source ./entrypoint.sh ignored
  DATA_DIR="$test_root/data"
  RESET_WORLD_BACKUP=true
  RESET_WORLD_REMOVE_MODS=false
  date() {
    if [[ "${1:-}" == -u ]]; then printf '%s\n' 20261225-000000; else command date "$@"; fi
  }
  reset_world
) > "$test_root/output" 2>&1; then
  echo 'world reset unexpectedly replaced an existing backup' >&2
  exit 1
fi
[[ "$(cat "$test_root/data/backups/world-20261225-000000.tar.gz")" == 'existing backup' ]]
[[ "$(cat "$test_root/data/world/level.dat")" == 'world data' ]]
[[ -f "$test_root/data/reset-world.flag" ]]
[[ -z "$(find "$test_root/data/backups" -name '*.tmp.*' -print -quit)" ]]

mkdir -p "$test_root/no-links/world"
printf 'world data\n' > "$test_root/no-links/world/level.dat"
touch "$test_root/no-links/reset-world.flag"
if (
  __SOURCED=1 source ./entrypoint.sh ignored
  DATA_DIR="$test_root/no-links"
  RESET_WORLD_BACKUP=true
  RESET_WORLD_REMOVE_MODS=false
  ln() { return 1; }
  reset_world
) > "$test_root/no-links-output" 2>&1; then
  echo 'world reset unexpectedly succeeded when backup publication failed' >&2
  exit 1
fi
[[ "$(cat "$test_root/no-links/world/level.dat")" == 'world data' ]]
[[ -f "$test_root/no-links/reset-world.flag" ]]
[[ -z "$(find "$test_root/no-links/backups" -type f -print -quit)" ]]

mkdir -p "$test_root/interrupted/world"
printf 'world data survives interrupted backup\n' > "$test_root/interrupted/world/level.dat"
touch "$test_root/interrupted/reset-world.flag"
if (
  __SOURCED=1 source ./entrypoint.sh ignored
  DATA_DIR="$test_root/interrupted"
  RESET_WORLD_BACKUP=true
  RESET_WORLD_REMOVE_MODS=false
  tar() {
    printf 'partial archive\n' > "$2"
    return 1
  }
  reset_world
) > "$test_root/interrupted-output" 2>&1; then
  echo 'world reset unexpectedly succeeded after an interrupted backup write' >&2
  exit 1
fi
[[ "$(cat "$test_root/interrupted/world/level.dat")" == 'world data survives interrupted backup' ]]
[[ -f "$test_root/interrupted/reset-world.flag" ]]
[[ -z "$(find "$test_root/interrupted/backups" -type f -print -quit)" ]]
echo 'world reset backup collision smoke passed'
