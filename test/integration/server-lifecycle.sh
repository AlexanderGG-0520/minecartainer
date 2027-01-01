#!/usr/bin/env bash
# Real disposable Minecraft server QA; no host ports or existing volumes.
set -Eeuo pipefail

: "${QA_IMAGE:?Set QA_IMAGE to a locally built runtime image}"
: "${QA_TYPE:?Set QA_TYPE}"
: "${QA_VERSION:?Set QA_VERSION}"
artifacts="${QA_ARTIFACTS_DIR:-artifacts/server-lifecycle}"
mkdir -p "$artifacts"
artifacts="$(cd "$artifacts" && pwd -P)"
work="$(mktemp -d)"
name="minecartainer-qa-$(basename "$work" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
volume="$name-world"
container_created=false
volume_created=false

cleanup() {
  local rc=$?
  trap - EXIT
  if [[ "$container_created" == true ]]; then
    docker logs "$name" > "$artifacts/cleanup-server.log" 2>&1 || true
    docker inspect --format '{{json .State}}' "$name" > "$artifacts/cleanup-state.json" 2>&1 || true
    docker rm -f "$name" >/dev/null 2>&1 || rc=1
  fi
  if [[ "$volume_created" == true ]]; then
    docker volume rm "$volume" >/dev/null 2>&1 || rc=1
  fi
  rm -rf -- "$work"
  exit "$rc"
}
trap cleanup EXIT

# Never adopt or delete an earlier QA run's resources.
if docker container inspect "$name" >/dev/null 2>&1 || docker volume inspect "$volume" >/dev/null 2>&1; then
  echo "Refusing to reuse QA resources: $name" >&2
  exit 1
fi

docker volume create "$volume" >/dev/null
volume_created=true
docker image inspect --format '{{.Id}}' "$QA_IMAGE" > "$artifacts/image-id.txt"
docker run --rm --entrypoint java "$QA_IMAGE" -version > "$artifacts/java-version.txt" 2>&1
printf 'type=%s\nversion=%s\n' "$QA_TYPE" "$QA_VERSION" > "$artifacts/config.txt"
args=(-e EULA=true -e "TYPE=$QA_TYPE"
  -e JVM_XMS=512M -e "JVM_XMX=${QA_HEAP:-2G}" -e READY_DELAY=0
  -e VIEW_DISTANCE=4 -e SIMULATION_DISTANCE=4
  -e ENABLE_RCON=true -e RCON_PASSWORD=disposable-qa-rcon
  -e RCON_HOST=127.0.0.1 -e RCON_PORT=25575
  -e SERVER_PROPERTIES_BOOTSTRAP_TIMEOUT=180s
  -e "PAPER_UA=Minecartainer QA (https://github.com/AlexanderGG-0520/minecartainer)"
  --mount "type=volume,source=$volume,target=/data")
for setting in PAPER_BUILD FORGE_VERSION NEOFORGE_VERSION FABRIC_LOADER_VERSION FABRIC_INSTALLER_VERSION; do
  if [[ -n "${!setting:-}" ]]; then
    args+=(-e "$setting=${!setting}")
    printf '%s=%s\n' "$setting" "${!setting}" >> "$artifacts/config.txt"
  fi
done

if [[ "${QA_CREATE:-false}" == true ]]; then
  [[ "$QA_TYPE" == forge && "$QA_VERSION" == 1.20.1 ]] || exit 2
  mkdir -m 755 "$work/mods"
  chmod 755 "$work"
  mod=create-1.20.1-6.0.8.jar
  digest=5b51f5d31437d9bfbf221b67459abd87260d284874e1e23b7ed1d522b23a48059a3b1d2c1c541428da35dc6be15561b4f3c7f36aac6df3a0e8db6a278f6b0316
  curl --fail --location --retry 3 --max-time 180 \
    "https://cdn.modrinth.com/data/LNytGWDc/versions/8amzvn9x/$mod" -o "$work/mods/$mod"
  printf '%s  %s\n' "$digest" "$work/mods/$mod" | sha512sum --check
  chmod 644 "$work/mods/$mod"
  printf '%s  %s\n' "$digest" "$mod" > "$artifacts/create-sha512.txt"
  args+=(--mount "type=bind,source=$work/mods,target=/mods,readonly")
fi

rcon() {
  timeout 20s docker exec "$name" /usr/local/bin/mcrcon -H 127.0.0.1 -P 25575 -p disposable-qa-rcon "$1"
}

start_server() {
  local stage="$1" deadline
  shift
  docker run -d --name "$name" --memory=5g --cpus=2 "${args[@]}" -e "VERSION=$QA_VERSION" "$@" "$QA_IMAGE" >/dev/null
  container_created=true
  deadline=$((SECONDS + 1500))
  while (( SECONDS < deadline )); do
    if [[ "$(docker inspect --format '{{.State.Running}}' "$name")" != true ]]; then
      docker logs "$name" >&2
      return 1
    fi
    if timeout 10s docker exec "$name" bash -c 'test -f /data/.ready && /usr/local/bin/minecraft-process-probe && /usr/local/bin/minecraft-status-probe' \
      && rcon list > "$artifacts/$stage-rcon-list.txt" 2>&1; then
      date -u +%FT%TZ > "$artifacts/$stage-ready.txt"
      docker exec "$name" cat /data/.server-install.json > "$artifacts/$stage-install.json"
      jq -e --arg type "$QA_TYPE" --arg version "$QA_VERSION" '.type == $type and .version == $version' "$artifacts/$stage-install.json" >/dev/null
      # Paper may not write level.dat until its first save. Require it only
      # when loading an already stopped and persisted world.
      if [[ "$stage" != initial ]]; then
        docker exec "$name" test -s /data/world/level.dat
      fi
      return 0
    fi
    sleep 5
  done
  echo "Timed out waiting for $stage readiness" >&2
  return 1
}

score_check() {
  local stage="$1" output
  if [[ "$QA_VERSION" == 1.12.2 ]]; then
    output="$(rcon 'scoreboard players list QAProbe')"
    printf '%s\n' "$output" | tee "$artifacts/$stage-score.txt"
    grep -Eq 'mcqa[^0-9]*731([^0-9]|$)' <<< "$output"
  else
    output="$(rcon 'scoreboard players get QAProbe mcqa')"
    printf '%s\n' "$output" | tee "$artifacts/$stage-score.txt"
    grep -Eq 'QAProbe has 731([^0-9]|$)' <<< "$output"
  fi
}

stop_server() {
  local stage="$1"
  docker stop --time 240 "$name" >/dev/null
  docker logs "$name" > "$artifacts/$stage-server.log" 2>&1
  docker inspect --format '{{json .State}}' "$name" > "$artifacts/$stage-state.json"
  jq -e '.ExitCode == 0 and .OOMKilled == false' "$artifacts/$stage-state.json" >/dev/null
  grep -F '[shutdown] server process exited' "$artifacts/$stage-server.log"
  if grep -F '[shutdown] SHUTDOWN_TERM_WAIT exhausted, forcing KILL' "$artifacts/$stage-server.log"; then
    echo 'Server required forced KILL' >&2
    return 1
  fi
  docker rm "$name" >/dev/null
  container_created=false
  docker run --rm --entrypoint test --mount "type=volume,source=$volume,target=/data" \
    "$QA_IMAGE" -s /data/world/level.dat
}

start_server initial
rcon 'scoreboard objectives add mcqa dummy' | tee "$artifacts/objective.txt"
rcon 'scoreboard players set QAProbe mcqa 731' | tee "$artifacts/mutation.txt"
score_check before-stop
if [[ "${QA_CREATE:-false}" == true ]]; then
  # A registered block proves the mod loaded rather than merely being copied.
  rcon 'execute in minecraft:overworld run forceload add 0 0' | tee "$artifacts/create-forceload.txt"
  sleep 5
  rcon 'execute in minecraft:overworld run setblock 0 100 0 create:andesite_casing' | tee "$artifacts/create-setblock.txt"
  rcon 'execute in minecraft:overworld if block 0 100 0 create:andesite_casing' | tee "$artifacts/create-before.txt"
  grep -F 'Test passed' "$artifacts/create-before.txt"
fi
# No explicit save from the test: exercise the actual shutdown implementation.
stop_server first
start_server restart
cmp "$artifacts/initial-install.json" "$artifacts/restart-install.json"
score_check after-restart
if [[ "${QA_CREATE:-false}" == true ]]; then
  rcon 'execute in minecraft:overworld if block 0 100 0 create:andesite_casing' | tee "$artifacts/create-after.txt"
  grep -F 'Test passed' "$artifacts/create-after.txt"
fi
stop_server second

if [[ -n "${QA_UPGRADE_VERSION:-}" ]]; then
  # Managed installs reject version drift by default; an operator must opt in.
  # Test forward migration only, using this run's disposable world.
  [[ "$QA_TYPE" == vanilla && "$QA_VERSION" == 1.20.1 && "$QA_UPGRADE_VERSION" == 1.20.2 ]] || exit 2
  docker run -d --name "$name" --memory=5g --cpus=2 "${args[@]}" \
    -e "VERSION=$QA_UPGRADE_VERSION" "$QA_IMAGE" >/dev/null
  container_created=true
  rejected_exit="$(timeout 120s docker wait "$name")"
  if [[ ! "$rejected_exit" =~ ^[0-9]+$ ]] || (( rejected_exit == 0 )); then
    echo "Expected rejected upgrade to exit nonzero, got: $rejected_exit" >&2
    exit 1
  fi
  docker logs "$name" > "$artifacts/upgrade-rejected.log" 2>&1
  grep -F 'FORCE_REINSTALL=true' "$artifacts/upgrade-rejected.log"
  docker rm "$name" >/dev/null
  container_created=false
  docker run --rm --entrypoint cat --mount "type=volume,source=$volume,target=/data" \
    "$QA_IMAGE" /data/.server-install.json > "$artifacts/upgrade-rejected-install.json"
  cmp "$artifacts/initial-install.json" "$artifacts/upgrade-rejected-install.json"

  # An explicitly requested upgrade must retain actual Minecraft game data.
  QA_VERSION="$QA_UPGRADE_VERSION"
  start_server upgraded -e FORCE_REINSTALL=true
  score_check after-upgrade
  stop_server upgraded
  start_server upgraded-restart
  cmp "$artifacts/upgraded-install.json" "$artifacts/upgraded-restart-install.json"
  score_check after-upgraded-restart
  stop_server upgraded-restart
fi
printf 'PASS type=%s version=%s\n' "$QA_TYPE" "$QA_VERSION" | tee "$artifacts/result.txt"
