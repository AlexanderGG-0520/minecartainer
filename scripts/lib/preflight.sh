# shellcheck shell=bash
# shellcheck source=scripts/lib/readiness.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/readiness.sh"

preflight() {
  log INFO "Preflight checks..."

  [[ -d "${DATA_DIR}" ]] || die "${DATA_DIR} does not exist"
  # A previous container may have been killed before it removed readiness.
  # Clear it before any validation that can abort startup.
  safe_rm_f "${DATA_DIR}/.ready" || return 1
  clear_server_process_marker || return 1
  touch "${DATA_DIR}/.write_test" 2>/dev/null || die "${DATA_DIR} is not writable"
  safe_rm_f "${DATA_DIR}/.write_test"

  [[ -n "${EULA:-}" ]] || die "EULA is not set"

  if ! is_auto_type "${TYPE:-vanilla}" && ! is_supported_runtime_type "${TYPE:-vanilla}"; then
    die "Invalid TYPE: ${TYPE}"
  fi

  if [[ -n "${MODPACK_URL:-}" && "${MODPACK_FORMAT:-auto}" == "curseforge" ]]; then
    [[ -n "${CURSEFORGE_API_KEY:-}" ]] \
      || die "MODPACK_FORMAT=curseforge requires CURSEFORGE_API_KEY"

    if ! is_true "${MODPACK_INFER_RUNTIME:-false}"; then
      ! is_auto_type "${TYPE:-auto}" \
        || die "CurseForge modpacks require an explicit TYPE unless MODPACK_INFER_RUNTIME=true"
      [[ -n "${VERSION:-}" && "${VERSION:-}" != "auto" && "${VERSION:-}" != "AUTO" ]] \
        || die "CurseForge modpacks require an explicit VERSION unless MODPACK_INFER_RUNTIME=true"
    fi
  fi

  if is_true "${MODPACK_INSTALL_WORLD:-false}"; then
    [[ -n "${MODPACK_URL:-}" ]] \
      || die "MODPACK_INSTALL_WORLD=true requires MODPACK_URL"

    [[ "${TYPE:-vanilla}" != "velocity" ]] \
      || die "MODPACK_INSTALL_WORLD=true is not valid for TYPE=velocity"

    if is_true "${WORLDS_ENABLED:-false}" \
      && [[ -n "${WORLDS_S3_BUCKET:-}" && -n "${WORLDS_S3_PREFIX:-}" ]]; then
      die "World source conflict: disable S3 world install or MODPACK_INSTALL_WORLD; configure only one world source"
    fi
  fi

  if [[ "${VERSION:-}" == "auto" || "${VERSION:-}" == "AUTO" ]]; then
    if ! is_true "${MODPACK_INFER_RUNTIME:-false}" || [[ -z "${MODPACK_URL:-}" ]]; then
      die "VERSION=auto requires MODPACK_INFER_RUNTIME=true and MODPACK_URL"
    fi
  fi

  if [[ "${TYPE:-vanilla}" != "vanilla" && "${TYPE:-vanilla}" != "auto" \
    && "${TYPE:-vanilla}" != "AUTO" \
    && ( -z "${VERSION:-}" || "${VERSION:-}" == "auto" || "${VERSION:-}" == "AUTO" ) ]]; then
    if ! is_true "${MODPACK_INFER_RUNTIME:-false}" || [[ -z "${MODPACK_URL:-}" ]]; then
      die "VERSION must be set when TYPE is not vanilla, unless modpack runtime inference is explicitly enabled"
    fi
  fi

  if [[ "${ENABLE_RCON}" == "true" ]]; then
    [[ -n "${RCON_PASSWORD:-}" ]] || die "ENABLE_RCON=true but RCON_PASSWORD is empty"
    [[ "${RCON_PASSWORD}" != "changeme" ]] || die "RCON_PASSWORD=changeme is not allowed"
  fi

  local rcon_startup_commands="${RCON_CMDS_STARTUP:-}"
  if [[ -n "${rcon_startup_commands//[[:space:]]/}" ]]; then
    [[ "${ENABLE_RCON:-false}" == "true" ]] || die "RCON_CMDS_STARTUP requires ENABLE_RCON=true"
    [[ "${TYPE:-}" != "velocity" ]] || die "RCON_CMDS_STARTUP is not supported for TYPE=velocity"
  fi

  validate_shutdown_numeric_config preflight || return 1
  validate_readiness_config || return 1

  log INFO "Preflight OK"
}
