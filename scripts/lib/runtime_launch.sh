# shellcheck shell=bash
# shellcheck source=scripts/lib/readiness.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/readiness.sh"

# Java 8 predates launcher @argument files. Parse the same token syntax without
# executing the file as shell code. The caller owns JAVA_LAUNCH_ARGS.
read_java8_arguments() {
  local file="$1" ch state=between quote='' token='' committed='' byte_count=0 expected_bytes
  local LC_ALL=C
  JAVA_LAUNCH_ARGS=()
  expected_bytes="$(wc -c < "$file")" || return 1

  while IFS= read -r -N 1 ch; do
    byte_count=$((byte_count + 1))
    case "$state" in
      comment)
        [[ "$ch" == $'\n' || "$ch" == $'\r' ]] && state=between
        continue ;;
      escape)
        case "$ch" in
          $'\n'|$'\r') state=continuation ;;
          n) token+=$'\n'; committed="$token"; state=quoted ;;
          r) token+=$'\r'; committed="$token"; state=quoted ;;
          t) token+=$'\t'; committed="$token"; state=quoted ;;
          f) token+=$'\f'; committed="$token"; state=quoted ;;
          *) token+="$ch"; committed="$token"; state=quoted ;;
        esac
        continue ;;
      continuation)
        case "$ch" in ' '|$'\t'|$'\f'|$'\n'|$'\r') continue ;; esac
        state=quoted ;;
    esac

    if [[ "$state" == quoted ]]; then
      case "$ch" in
        "$quote") committed="$token"; state=token ;;
        \\) committed="$token"; state=escape ;;
        $'\n'|$'\r') JAVA_LAUNCH_ARGS+=("$token"); token=''; committed=''; state=between ;;
        *) token+="$ch" ;;
      esac
    else
      case "$ch" in
        ' '|$'\t'|$'\f'|$'\n'|$'\r')
          if [[ "$state" == token ]]; then JAVA_LAUNCH_ARGS+=("$token"); token=''; committed=''; fi
          state=between ;;
        '#') token="$committed"; state=comment ;;
        "'"|'"') committed="$token"; quote="$ch"; state=quoted ;;
        *) token+="$ch"; state=token ;;
      esac
    fi
  done < "$file" || return 1

  if (( byte_count != expected_bytes )); then
    log ERROR "JVM argument file contains unsupported NUL bytes: $file"
    return 1
  fi
  case "$state" in
    token|quoted) JAVA_LAUNCH_ARGS+=("$token") ;;
    escape|continuation) log ERROR "Incomplete escape in JVM argument file: $file"; return 1 ;;
  esac
}

run_java_server() {
  local -a JAVA_LAUNCH_ARGS=()
  if [[ "${JAVA_MAJOR:-}" == 8 ]]; then
    read_java8_arguments "${JVM_ARGS_FILE}" || return 1
  else
    JAVA_LAUNCH_ARGS=("@${JVM_ARGS_FILE}")
  fi
  run_server java "${JAVA_LAUNCH_ARGS[@]}" "$@"
}

run_server() {
  local ready_delay="${READY_DELAY:-5}"
  local readiness_host readiness_port
  readiness_host="$(get_readiness_host)" || return 1
  readiness_port="$(get_readiness_port)" || return 1

  validate_shutdown_numeric_value runtime READY_DELAY nonnegative "${ready_delay}" || return 1

  cleanup_rcon_lock_on_boot
  clear_readiness || return 1

  if command -v setsid >/dev/null 2>&1; then
    # shellcheck disable=SC2034 # Read by signal_server_process in shutdown.sh.
    SERVER_HAS_PROCESS_GROUP=true
    setsid "$@" &
  else
    log WARN "setsid not found; server signal propagation is limited to the launcher process"
    # shellcheck disable=SC2034 # Read by signal_server_process in shutdown.sh.
    SERVER_HAS_PROCESS_GROUP=false
    "$@" &
  fi
  SERVER_PID=$!
  SERVER_PID_FILE="${SERVER_PID_FILE:-/tmp/minecraft-server.pid}"
  write_server_process_marker "$SERVER_PID" || {
    signal_server_process TERM
    wait "$SERVER_PID" >/dev/null 2>&1 || true
    return 1
  }

  local elapsed=0
  while (( elapsed < ready_delay )); do
    if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
      local early_status=0
      wait "$SERVER_PID" || early_status=$?
      safe_rm_f "${SERVER_PID_FILE}" 2>/dev/null || true
      safe_rm_f "${DATA_DIR}/.ready" 2>/dev/null || true
      return "$early_status"
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  log INFO "Waiting for Minecraft status response on ${readiness_host}:${readiness_port}"
  while ! minecraft_status_ping "${readiness_host}" "${readiness_port}" "${READINESS_PING_TIMEOUT:-2}"; do
    if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
      local early_status=0
      wait "${SERVER_PID}" || early_status=$?
      safe_rm_f "${SERVER_PID_FILE}" 2>/dev/null || true
      clear_readiness 2>/dev/null || true
      return "$early_status"
    fi
    sleep "${READINESS_POLL_INTERVAL:-1}"
  done

  if ! run_rcon_startup_commands; then
    log ERROR "RCON startup commands failed; stopping server before readiness"
    safe_rm_f "${DATA_DIR}/.ready" 2>/dev/null || true
    if rcon_stop_once; then
      log INFO "RCON startup command failure shutdown completed"
    else
      log WARN "RCON startup command failure shutdown was unavailable; sending TERM to server process"
      signal_server_process TERM
    fi
    wait "${SERVER_PID}" >/dev/null 2>&1 || true
    safe_rm_f "${SERVER_PID_FILE}" 2>/dev/null || true
    return 1
  fi

  if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
    local early_status=0
    wait "${SERVER_PID}" || early_status=$?
    safe_rm_f "${SERVER_PID_FILE}" 2>/dev/null || true
    safe_rm_f "${DATA_DIR}/.ready" 2>/dev/null || true
    return "${early_status}"
  fi
  if kill -0 "${SERVER_PID}" 2>/dev/null; then
    if publish_readiness; then
      log INFO "Readiness file created"
    else
      log ERROR "Failed to create readiness file: ${DATA_DIR}/.ready"
    fi
  fi

  local status=0
  wait "$SERVER_PID" || status=$?
  safe_rm_f "${SERVER_PID_FILE}" 2>/dev/null || true
  safe_rm_f "${DATA_DIR}/.ready" 2>/dev/null || true
  return "$status"
}

runtime() {
  log INFO "Starting runtime (TYPE=${TYPE})"
  run_phase_hooks "pre-runtime"

  case "${TYPE}" in
    fabric)
      log INFO "Launching Fabric server (single JVM)"
      run_java_server \
        -jar "${DATA_DIR}/fabric-server-launch.jar" nogui
      ;;

    quilt|paper|purpur|spigot|mohist|taiyitist|youer|vanilla)
      log INFO "Launching ${TYPE} server (single JVM)"
      run_java_server \
        -jar "${DATA_DIR}/server.jar" nogui
      ;;

    forge|neoforge)
      cd "${DATA_DIR}" || die "Failed to cd to DATA_DIR: ${DATA_DIR}"
      [[ -f "./run.sh" ]] || die "${TYPE} runtime not installed (run.sh missing)"
      chmod +x ./run.sh || die "Failed to make ./run.sh executable for ${TYPE} runtime"
      [[ -x "./run.sh" ]] || die "./run.sh is not executable for ${TYPE} runtime"

      log INFO "Launching ${TYPE} server"
      run_server bash -c 'exec "$@"' "${TYPE}-run.sh" ./run.sh nogui
      ;;

    velocity)
      [[ -f "${DATA_DIR}/velocity.jar" ]] || die "velocity.jar not found at ${DATA_DIR}/velocity.jar"
      cd "${DATA_DIR}" || die "Failed to cd to DATA_DIR: ${DATA_DIR}"
      log INFO "Launching Velocity server"
      run_java_server -jar "${DATA_DIR}/velocity.jar"
      ;;

    *)
      die "Unknown TYPE: ${TYPE}"
      ;;
  esac
}
