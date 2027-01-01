# shellcheck shell=bash

download_file_atomic() {
  local url="$1"
  local dest="$2"
  local label="$3"
  local dest_dir dest_base tmp
  dest_dir="$(dirname "$dest")"
  dest_base="$(basename "$dest")"
  tmp="$(mktemp "${dest_dir}/.${dest_base}.tmp.XXXXXX")"

  safe_rm_f "$tmp"
  if ! curl -fL "$url" -o "$tmp"; then
    safe_rm_f "$tmp"
    die "Failed to download ${label}"
  fi

  [[ -s "$tmp" ]] || {
    safe_rm_f "$tmp"
    die "Downloaded ${label} is empty"
  }

  safe_mv_f "$tmp" "$dest"
}

download_vanilla_server_atomic() {
  local url="$1"
  local sha1="$2"
  local dest="$3"
  local dest_dir dest_base tmp
  dest_dir="$(dirname "$dest")"
  dest_base="$(basename "$dest")"
  tmp="$(mktemp "${dest_dir}/.${dest_base}.tmp.XXXXXX")"

  safe_rm_f "$tmp"
  if ! curl -fL "$url" -o "$tmp"; then
    safe_rm_f "$tmp"
    die "Failed to download vanilla server.jar"
  fi

  [[ -s "$tmp" ]] || {
    safe_rm_f "$tmp"
    die "Downloaded vanilla server.jar is empty"
  }

  echo "${sha1}  ${tmp}" | sha1sum -c - >/dev/null || {
    safe_rm_f "$tmp"
    die "Downloaded vanilla server.jar checksum mismatch"
  }

  safe_mv_f "$tmp" "$dest"
}

install_vanilla_server_artifact() {
  local meta_url
  local sha1

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for vanilla"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "vanilla" "${VERSION}" ""; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Downloading vanilla server ${VERSION}"
  meta_url="$(curl -fsSL https://launchermeta.mojang.com/mc/game/version_manifest.json \
    | jq -r '.versions[] | select(.id=="'"${VERSION}"'") | .url')"
  [[ -n "${meta_url}" && "${meta_url}" != "null" ]] || die "Invalid VERSION: ${VERSION}"

  sha1="$(curl -fsSL "${meta_url}" | jq -r '.downloads.server.sha1')"
  download_vanilla_server_atomic \
    "https://piston-data.mojang.com/v1/objects/${sha1}/server.jar" \
    "${sha1}" \
    "${DATA_DIR}/server.jar"
  write_server_install_marker "server.jar" "vanilla" "${VERSION}"
}

install_fabric_server_artifact() {
  local json
  local LOADER_VERSION
  local INSTALLER_VERSION

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for fabric"

  LOADER_VERSION="${FABRIC_LOADER_VERSION:-latest}"
  if [[ "${LOADER_VERSION}" == "latest" ]]; then
    json="$(curl -fsSL "https://meta.fabricmc.net/v2/versions/loader/${VERSION}" || true)"

    LOADER_VERSION="$(printf '%s' "$json" | jq -er '
      if type=="array" and length>0 and .[0].loader.version
      then .[0].loader.version
      else empty
      end
    ')"
  fi

  [[ -n "${LOADER_VERSION}" ]] || die "Failed to resolve Fabric loader version"

  if [[ -f "${DATA_DIR}/fabric-server-launch.jar" ]]; then
    if assert_server_install_matches "fabric-server-launch.jar" "fabric" "${VERSION}" "${LOADER_VERSION}"; then
      log INFO "fabric-server-launch.jar already exists, skipping"
      return
    fi
  fi

  # ---- resolve installer (from Maven) ----
  INSTALLER_VERSION="${FABRIC_INSTALLER_VERSION:-latest}"
  if [[ "${INSTALLER_VERSION}" == "latest" ]]; then
    INSTALLER_VERSION="$(curl -fsSL \
      "https://maven.fabricmc.net/net/fabricmc/fabric-installer/maven-metadata.xml" \
      | tr -d '\r' \
      | grep -oPm1 '(?<=<latest>)[^<]+')" \
      || die "Failed to resolve Fabric installer version"
  fi

  log INFO "Installing Fabric server (MC=${VERSION}, loader=${LOADER_VERSION}, installer=${INSTALLER_VERSION})"

  local INSTALLER_TMP
  INSTALLER_TMP="$(mktemp /tmp/fabric-installer.XXXXXX.jar)"
  curl -fL \
    "https://maven.fabricmc.net/net/fabricmc/fabric-installer/${INSTALLER_VERSION}/fabric-installer-${INSTALLER_VERSION}.jar" \
    -o "${INSTALLER_TMP}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "Failed to download Fabric installer"; }

  java -jar "${INSTALLER_TMP}" \
    server \
    -mcversion "${VERSION}" \
    -loader "${LOADER_VERSION}" \
    -downloadMinecraft \
    -dir "${DATA_DIR}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "Fabric installer failed"; }
  safe_rm_f "${INSTALLER_TMP}"

  log INFO "Fabric server.jar ready"
  write_server_install_marker "fabric-server-launch.jar" "fabric" "${VERSION}" "${LOADER_VERSION}"
}

install_quilt_server_artifact() {
  [[ -n "${VERSION:-}" ]] || die "VERSION is required for quilt"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "quilt" "${VERSION}" ""; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Installing Quilt server ${VERSION}"

  download_file_atomic \
    "https://meta.quiltmc.org/v3/versions/loader/${VERSION}/latest/server/jar" \
    "${DATA_DIR}/server.jar" \
    "Quilt server.jar"

  log INFO "Quilt server.jar ready"
  write_server_install_marker "server.jar" "quilt" "${VERSION}"
}

install_forge_server_artifact() {
  local FORGE_VER
  local INSTALLER
  local INSTALLER_URL
  local MARKER
  local PROMOS_JSON
  local PROMOS_URL

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for forge"

  FORGE_VER="${FORGE_VERSION:-latest}"
  PROMOS_URL="https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json"

  # ---- resolve version FIRST ----
  if [[ "${FORGE_VER}" == "latest" || "${FORGE_VER}" == "recommended" ]]; then
    log INFO "Resolving Forge ${FORGE_VER} version for MC ${VERSION} from promotions_slim.json"

    PROMOS_JSON="$(curl -fsSL "${PROMOS_URL}")" \
      || die "Failed to fetch Forge promotions_slim.json for VERSION=${VERSION}"
    [[ -n "${PROMOS_JSON}" ]] \
      || die "Forge promotions_slim.json response was empty for VERSION=${VERSION}"

    FORGE_VER="$(printf '%s' "${PROMOS_JSON}" | jq -er --arg key "${VERSION}-${FORGE_VER}" '
      if type == "object"
        and (.promos | type == "object")
        and (.promos[$key] | type == "string")
        and (.promos[$key] | length > 0)
      then .promos[$key]
      else empty
      end
    ')" || die "Failed to resolve Forge version from promotions_slim.json for VERSION=${VERSION} key=${VERSION}-${FORGE_VERSION:-latest}"
  fi

  # ---- sanity check ----
  [[ -n "${FORGE_VER}" && "${FORGE_VER}" != "null" ]] \
    || die "Invalid Forge version resolved: ${FORGE_VER}"

  MARKER="${DATA_DIR}/.installed-forge-${VERSION}-${FORGE_VER}"

  if [[ -f "${DATA_DIR}/run.sh" ]]; then
    if assert_server_install_matches "run.sh" "forge" "${VERSION}" "${FORGE_VER}"; then
      log INFO "Forge already installed (MC=${VERSION}, forge=${FORGE_VER}), skipping"
      return
    fi
  elif [[ -f "${MARKER}" ]]; then
    log WARN "Forge install marker exists without run.sh; reinstalling server artifact"
  fi

  log INFO "Installing Forge server (MC=${VERSION}, forge=${FORGE_VER})"

  INSTALLER="forge-${VERSION}-${FORGE_VER}-installer.jar"
  INSTALLER_URL="https://maven.minecraftforge.net/net/minecraftforge/forge/${VERSION}-${FORGE_VER}/${INSTALLER}"
  log INFO "Forge installer URL: ${INSTALLER_URL}"

  local INSTALLER_TMP
  INSTALLER_TMP="$(mktemp "/tmp/${INSTALLER}.XXXXXX")"
  curl -fL "${INSTALLER_URL}" -o "${INSTALLER_TMP}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "Failed to download Forge installer (MC=${VERSION}, forge=${FORGE_VER}, url=${INSTALLER_URL})"; }

  [[ -s "${INSTALLER_TMP}" ]] || {
    safe_rm_f "${INSTALLER_TMP}"
    die "Downloaded Forge installer is empty (MC=${VERSION}, forge=${FORGE_VER}, url=${INSTALLER_URL})"
  }

  java -jar "${INSTALLER_TMP}" --installServer "${DATA_DIR}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "Forge installer failed"; }
  safe_rm_f "${INSTALLER_TMP}"

  [[ -x "${DATA_DIR}/run.sh" ]] || die "Forge install finished but run.sh not found"

  touch "${MARKER}"
  write_server_install_marker "run.sh" "forge" "${VERSION}" "${FORGE_VER}"
  log INFO "Forge installed marker created: ${MARKER}"
}

# NeoForge's version prefix identifies the target Minecraft release.
# 1.x omits the leading 1; newer releases include all three components.
# Prefer the highest stable build, or the highest beta if no stable exists.
resolve_neoforge_latest_version() {
  local minecraft="$1" json="$2" prefix
  if [[ "$minecraft" =~ ^1\.([0-9]+)(\.([0-9]+))?$ ]]; then
    prefix="${BASH_REMATCH[1]}.${BASH_REMATCH[3]:-0}."
  elif [[ "$minecraft" =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))?$ ]]; then
    prefix="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[4]:-0}."
  else
    return 1
  fi

  jq -er --arg prefix "$prefix" '
    if type == "object" and (.versions | type == "array") then
      [.versions[]
        | select(type == "string")
        | select(startswith($prefix))
        | ltrimstr($prefix)
        | select(test("^[0-9]+(-beta)?$"))]
      | sort_by([if endswith("-beta") then 0 else 1 end,
                  (sub("-beta$"; "") | tonumber)])
      | last // empty
      | $prefix + .
    else empty end
  ' <<< "$json"
}

install_neoforge_server_artifact() {
  local INSTALLER
  local json
  local MARKER
  local META_URL
  local NEO_VER

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for neoforge"

  NEO_VER="${NEOFORGE_VERSION:-latest}"
  META_URL="https://maven.neoforged.net/api/maven/versions/releases/net/neoforged/neoforge"

  if [[ -z "$NEO_VER" || "$NEO_VER" == "latest" ]]; then
    log INFO "Resolving latest NeoForge for MC ${VERSION}"
    json="$(curl -fsSL "$META_URL")" \
      || die "Failed to fetch NeoForge version metadata for VERSION=${VERSION}"
    NEO_VER="$(resolve_neoforge_latest_version "$VERSION" "$json")" \
      || die "No NeoForge release found for VERSION=${VERSION}; specify a compatible NEOFORGE_VERSION explicitly"
  fi

  MARKER="${DATA_DIR}/.installed-neoforge-${VERSION}-${NEO_VER}"

  if [[ -f "${DATA_DIR}/run.sh" ]]; then
    if assert_server_install_matches "run.sh" "neoforge" "${VERSION}" "${NEO_VER}"; then
      log INFO "NeoForge already installed (MC=${VERSION}, neoforge=${NEO_VER}), skipping"
      return
    fi
  elif [[ -f "${MARKER}" ]]; then
    log WARN "NeoForge install marker exists without run.sh; reinstalling server artifact"
  fi

  log INFO "Installing NeoForge server (MC=${VERSION}, neoforge=${NEO_VER})"

  INSTALLER="neoforge-${NEO_VER}-installer.jar"
  local INSTALLER_TMP
  INSTALLER_TMP="$(mktemp "/tmp/${INSTALLER}.XXXXXX")"
  curl -fL \
    "https://maven.neoforged.net/releases/net/neoforged/neoforge/${NEO_VER}/${INSTALLER}" \
    -o "${INSTALLER_TMP}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "Failed to download NeoForge installer"; }

  java -jar "${INSTALLER_TMP}" --installServer "${DATA_DIR}" \
    || { safe_rm_f "${INSTALLER_TMP}"; die "NeoForge installer failed"; }
  safe_rm_f "${INSTALLER_TMP}"

  [[ -x "${DATA_DIR}/run.sh" ]] || die "NeoForge install finished but run.sh not found"

  touch "${MARKER}"
  write_server_install_marker "run.sh" "neoforge" "${VERSION}" "${NEO_VER}"
  log INFO "NeoForge installed marker created: ${MARKER}"
}

install_paper_server_artifact() {
  local BUILD
  local BUILD_OBJ
  local BUILDS_JSON
  local DL_URL
  local PAPER_CHANNEL
  local PAPER_UA
  local PAPER_TMP

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for paper"

  BUILD="${PAPER_BUILD:-latest}"
  PAPER_CHANNEL="${PAPER_CHANNEL:-STABLE}"
  PAPER_UA="${PAPER_UA:-minecraft-server/paper-installer}"

  if [[ "${BUILD}" != "latest" && -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "paper" "${VERSION}" "${BUILD}"; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Resolving Paper ${VERSION} build ${BUILD} (channel=${PAPER_CHANNEL}) via Fill v3"

  BUILDS_JSON="$(curl -fsSL -H "User-Agent: ${PAPER_UA}" \
    "https://fill.papermc.io/v3/projects/paper/versions/${VERSION}/builds")" \
    || die "Failed to fetch Paper builds from Fill v3 for VERSION=${VERSION}"
  [[ -n "${BUILDS_JSON}" ]] \
    || die "Paper Fill v3 builds response was empty for VERSION=${VERSION}"

  printf '%s' "${BUILDS_JSON}" | jq -e 'type == "array" and length > 0' >/dev/null \
    || die "Invalid Paper Fill v3 builds response for VERSION=${VERSION}"

  if [[ "${BUILD}" == "latest" ]]; then
    if ! printf '%s' "${BUILDS_JSON}" | jq -e --arg ch "${PAPER_CHANNEL}" '.[] | select(.channel == $ch)' >/dev/null; then
      log WARN "Paper channel '${PAPER_CHANNEL}' not found; falling back to an available channel"
      PAPER_CHANNEL="$(printf '%s' "${BUILDS_JSON}" | jq -er '.[0].channel // empty')" \
        || die "Failed to select fallback Paper channel for VERSION=${VERSION}"
      log WARN "Using Paper channel='${PAPER_CHANNEL}'"
    fi

    BUILD_OBJ="$(printf '%s' "${BUILDS_JSON}" | jq -ec --arg ch "${PAPER_CHANNEL}" '
      [ .[] | select(.channel == $ch) ]
      | (sort_by(.time) | last)
    ')" || die "Failed to select latest Paper build object for VERSION=${VERSION} channel=${PAPER_CHANNEL}"
  else
    BUILD_OBJ="$(printf '%s' "${BUILDS_JSON}" | jq -ec --arg build "${BUILD}" '
      [ .[] | select((.id | tostring) == $build) ]
      | first
    ')" || die "Failed to select Paper build object for VERSION=${VERSION} build=${BUILD}"
  fi

  [[ -n "${BUILD_OBJ}" && "${BUILD_OBJ}" != "null" ]] \
    || die "No Paper build found for VERSION=${VERSION} channel=${PAPER_CHANNEL} build=${BUILD}"

  BUILD="$(printf '%s' "${BUILD_OBJ}" | jq -er '.id | tostring')" \
    || die "Paper build id missing in Fill v3 response for VERSION=${VERSION}"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "paper" "${VERSION}" "${BUILD}"; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Installing Paper server (MC=${VERSION}, build=${BUILD})"

  DL_URL="$(printf '%s' "${BUILD_OBJ}" | jq -er '
    .downloads["server:default"].url
    // (.downloads // {} | to_entries[0].value.url)
    // empty
  ')" || die "Failed to resolve Paper download URL (VERSION=${VERSION} build=${BUILD})"

  log INFO "Paper download URL: ${DL_URL}"

  PAPER_TMP="${DATA_DIR}/server.jar.tmp.$$"
  safe_rm_f "${PAPER_TMP}"
  if ! curl -fL -H "User-Agent: ${PAPER_UA}" "${DL_URL}" -o "${PAPER_TMP}"; then
    safe_rm_f "${PAPER_TMP}"
    die "Failed to download Paper server.jar (VERSION=${VERSION}, build=${BUILD}, url=${DL_URL})"
  fi

  [[ -s "${PAPER_TMP}" ]] || {
    safe_rm_f "${PAPER_TMP}"
    die "Downloaded Paper server.jar is empty (VERSION=${VERSION}, build=${BUILD}, url=${DL_URL})"
  }
  safe_mv_f "${PAPER_TMP}" "${DATA_DIR}/server.jar"

  log INFO "Paper server.jar ready"
  write_server_install_marker "server.jar" "paper" "${VERSION}" "${BUILD}"
}

install_purpur_server_artifact() {
  local BUILD
  local json

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for purpur"

  BUILD="${PURPUR_BUILD:-latest}"

  if [[ "${BUILD}" == "latest" ]]; then
    log INFO "Resolving latest Purpur build for MC ${VERSION}"

    json="$(curl -fsSL "https://api.purpurmc.org/v2/purpur/${VERSION}" || true)"

    BUILD="$(printf '%s' "$json" | jq -er '
      if has("builds")
        and (.builds|type=="object")
        and (.builds|has("latest"))
      then .builds.latest
      else empty
      end
    ')"

    [[ -n "${BUILD}" ]] || {
      log ERROR "Failed to resolve Purpur build. Response was:"
      log ERROR "$(echo "$json" | head -c 300)"
      die "Invalid Purpur build"
    }
  fi

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "purpur" "${VERSION}" "${BUILD}"; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  download_file_atomic \
    "https://api.purpurmc.org/v2/purpur/${VERSION}/${BUILD}/download" \
    "${DATA_DIR}/server.jar" \
    "Purpur server.jar"

  log INFO "Purpur server.jar ready"
  write_server_install_marker "server.jar" "purpur" "${VERSION}" "${BUILD}"
}

install_mohist_server_artifact() {
  [[ -n "${VERSION:-}" ]] || die "VERSION is required for mohist"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "mohist" "${VERSION}" ""; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Installing Mohist server ${VERSION}"

  download_file_atomic \
    "https://mohistmc.com/api/v2/projects/mohist/${VERSION}/builds/latest/download" \
    "${DATA_DIR}/server.jar" \
    "Mohist server.jar"

  log INFO "Mohist server.jar ready"
  write_server_install_marker "server.jar" "mohist" "${VERSION}"
}

install_taiyitist_server_artifact() {
  local ASSET_URL
  local TAIYITIST_VERSION

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for taiyitist"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "taiyitist" "${VERSION}" ""; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Resolving Taiyitist ${VERSION} release asset"

  TAIYITIST_VERSION="${VERSION}-release"

  ASSET_URL=$(
    curl -fsSL "https://api.github.com/repos/TaiyitistMC/Taiyitist/releases/tags/${TAIYITIST_VERSION}" \
      | grep browser_download_url \
      | grep taiyitist-server \
      | cut -d '"' -f 4
  )

  [[ -n "${ASSET_URL}" ]] || die "Failed to resolve Taiyitist release asset"

  log INFO "Downloading ${ASSET_URL}"

  download_file_atomic "${ASSET_URL}" "${DATA_DIR}/server.jar" "Taiyitist server.jar"

  log INFO "Taiyitist server.jar ready"
  write_server_install_marker "server.jar" "taiyitist" "${VERSION}"
}

install_youer_server_artifact() {
  [[ -n "${VERSION:-}" ]] || die "VERSION is required for youer"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "youer" "${VERSION}" ""; then
      log INFO "server.jar already exists, skipping"
      return
    fi
  fi

  log INFO "Installing Youer server ${VERSION}"

  download_file_atomic \
    "https://api.youer.org/v1/projects/youer/${VERSION}/builds/latest/download" \
    "${DATA_DIR}/server.jar" \
    "Youer server.jar"

  log INFO "Youer server.jar ready"
  write_server_install_marker "server.jar" "youer" "${VERSION}"
}

install_spigot_server_artifact() {
  [[ -n "${VERSION:-}" ]] || die "VERSION is required for spigot"

  if [[ -f "${DATA_DIR}/server.jar" ]]; then
    if assert_server_install_matches "server.jar" "spigot" "${VERSION}" ""; then
      log INFO "server.jar already exists, using existing Spigot artifact"
      return
    fi
  fi

  die "TYPE=spigot requires an existing /data/server.jar; managed Spigot installer is not provided"
}

install_velocity_server_artifact() {
  local BUILD_ID
  local BUILD_OBJ
  local BUILDS_JSON
  local DL_URL
  local VELOCITY_TMP

  [[ -n "${VERSION:-}" ]] || die "VERSION is required for velocity"

  if ! declare -F generate_velocity_toml >/dev/null; then
    die "generate_velocity_toml is not available; source the script that defines it before calling install_velocity_server_artifact"
  fi
  generate_velocity_toml

  # ============================================================
  # Velocity installer (PaperMC Fill v3)
  #
  # Fill v3 schema (observed):
  # - Build object keys: id, time, channel, commits, downloads
  # - downloads is an object; "server:default" typically exists
  #
  # Env:
  # - VERSION (required)
  # - VELOCITY_CHANNEL (optional): STABLE|BETA|RECOMMENDED (default: STABLE)
  # - VELOCITY_UA (optional): User-Agent for curl
  # - FORCE_REDOWNLOAD=1 (optional): redownload even if velocity.jar exists
  # ============================================================

  VELOCITY_CHANNEL="${VELOCITY_CHANNEL:-STABLE}"
  # Common alias -> Fill v3 channel name (Velocity commonly treats "recommended" as beta)
  case "${VELOCITY_CHANNEL}" in
    RECOMMENDED|recommended) VELOCITY_CHANNEL="BETA" ;;
  esac

  VELOCITY_UA="${VELOCITY_UA:-minecraft-server/velocity-installer}"

  log INFO "Resolving Velocity ${VERSION} (channel=${VELOCITY_CHANNEL}) via Fill v3"

  BUILDS_JSON="$(curl -fsSL -H "User-Agent: ${VELOCITY_UA}" \
    "https://fill.papermc.io/v3/projects/velocity/versions/${VERSION}/builds")" \
    || die "Failed to fetch Velocity builds (Fill v3)"

  # If requested channel is absent, fallback to the first available channel
  if ! printf '%s' "${BUILDS_JSON}" | jq -e --arg ch "${VELOCITY_CHANNEL}" '.[] | select(.channel == $ch)' >/dev/null; then
    log WARN "Channel '${VELOCITY_CHANNEL}' not found; falling back to an available channel"
    VELOCITY_CHANNEL="$(printf '%s' "${BUILDS_JSON}" | jq -r '.[0].channel')"
    log WARN "Using channel='${VELOCITY_CHANNEL}'"
  fi

  # Pick the latest build object by .time (ISO8601)
  BUILD_OBJ="$(printf '%s' "${BUILDS_JSON}" | jq -c --arg ch "${VELOCITY_CHANNEL}" '
    [ .[] | select(.channel == $ch) ]
    | (sort_by(.time) | last)
  ')" || die "Failed to select latest build object"

  [[ -n "${BUILD_OBJ}" && "${BUILD_OBJ}" != "null" ]] \
    || die "No Velocity build found for VERSION=${VERSION} channel=${VELOCITY_CHANNEL}"

  BUILD_ID="$(printf '%s' "${BUILD_OBJ}" | jq -r '.id // empty')"
  [[ -n "${BUILD_ID}" ]] || die "Velocity build id missing in Fill v3 response"

  if [[ -f "${DATA_DIR}/velocity.jar" && "${FORCE_REDOWNLOAD:-0}" != "1" ]]; then
    if assert_server_install_matches "velocity.jar" "velocity" "${VERSION}" "${BUILD_ID}"; then
      log INFO "velocity.jar already exists, skipping (set FORCE_REDOWNLOAD=1 to override)"
      return
    fi
  fi

  # Download URL (prefer server:default)
  DL_URL="$(printf '%s' "${BUILD_OBJ}" | jq -r '
    .downloads["server:default"].url
    // (.downloads | to_entries[0].value.url)
    // empty
  ')" || die "Failed to parse Velocity download URL"

  [[ -n "${DL_URL}" ]] || die "Failed to resolve Velocity download URL (VERSION=${VERSION} channel=${VELOCITY_CHANNEL} id=${BUILD_ID})"

  log INFO "Installing Velocity ${VERSION} build ${BUILD_ID} (channel=${VELOCITY_CHANNEL})"
  log INFO "Download URL: ${DL_URL}"

  VELOCITY_TMP="${DATA_DIR}/velocity.jar.tmp.$$"
  safe_rm_f "${VELOCITY_TMP}"
  if ! curl -fL -H "User-Agent: ${VELOCITY_UA}" "${DL_URL}" -o "${VELOCITY_TMP}"; then
    safe_rm_f "${VELOCITY_TMP}"
    die "Failed to download Velocity jar"
  fi

  [[ "$(wc -c < "${VELOCITY_TMP}")" -gt 1000000 ]] || {
    safe_rm_f "${VELOCITY_TMP}"
    die "Downloaded Velocity jar is too small"
  }
  safe_mv_f "${VELOCITY_TMP}" "${DATA_DIR}/velocity.jar"

  log INFO "Velocity jar ready"
  write_server_install_marker "velocity.jar" "velocity" "${VERSION}" "${BUILD_ID}"
}

install_server() {
  log INFO "Resolving server (TYPE=${TYPE}, VERSION=${VERSION:-auto})"

  case "${TYPE}" in
    vanilla)
      install_vanilla_server_artifact
      ;;

    fabric)
      install_fabric_server_artifact
      ;;

    quilt)
      install_quilt_server_artifact
      ;;

    forge)
      install_forge_server_artifact
      ;;

    neoforge)
      install_neoforge_server_artifact
      ;;

    paper)
      install_paper_server_artifact
      ;;

    purpur)
      install_purpur_server_artifact
      ;;

    mohist)
      install_mohist_server_artifact
      ;;

    taiyitist)
      install_taiyitist_server_artifact
      ;;

    youer)
      install_youer_server_artifact
      ;;

    spigot)
      install_spigot_server_artifact
      ;;

  velocity)
    install_velocity_server_artifact
    ;;
    *)
      die "install_server: TYPE=${TYPE} not implemented yet"
      ;;
  esac
}
