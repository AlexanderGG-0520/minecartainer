# shellcheck shell=bash

mc_status_varint() {
  local value="$1" digit
  while (( value & 0xffffff80 )); do
    digit=$(( (value & 0x7f) | 0x80 ))
    printf -v digit '%02x' "$digit"
    printf '\\x%s' "$digit"
    value=$(( value >> 7 ))
  done
  printf -v digit '%02x' "$value"
  printf '\\x%s' "$digit"
}

mc_status_handshake() {
  local host="$1" port="$2" body length host_length
  local LC_ALL=C
  host_length="${#host}"
  body="$(mc_status_varint 0)$(mc_status_varint 763)$(mc_status_varint "$host_length")${host}"
  printf -v port '%04x' "$port"
  body+="\\x${port:0:2}\\x${port:2:2}\\x01"
  length="$(mc_status_varint "$(( 1 + 2 + 1 + host_length + 2 + 1 ))")"
  printf '%s%s' "$length" "$body"
}

mc_status_read_byte() {
  local fd="$1" raw
  raw="$(dd bs=1 count=1 <&"$fd" 2>/dev/null | od -An -tu1)" || return 1
  [[ -n "${raw//[[:space:]]/}" ]] || return 1
  printf '%s\n' "$((raw))"
}

mc_status_read_varint() {
  local fd="$1" value=0 shift=0 byte
  while (( shift < 35 )); do
    byte="$(mc_status_read_byte "$fd")" || return 1
    value=$(( value | ((byte & 0x7f) << shift) ))
    (( (byte & 0x80) == 0 )) && { printf '%s\n' "$value"; return 0; }
    shift=$((shift + 7))
  done
  return 1
}

get_readiness_port() {
  local configured
  if [[ -n "${READINESS_PORT+x}" ]]; then
    printf '%s\n' "$READINESS_PORT"
  elif [[ -n "${SERVER_PORT:-}" ]]; then
    printf '%s\n' "$SERVER_PORT"
  elif [[ -r "${DATA_DIR:-/data}/server.properties" ]]; then
    configured="$(awk '
      /^[[:space:]]*#/ { next }
      /^[[:space:]]*server-port[[:space:]]*=/ {
        sub(/^[^=]*=/, "")
        sub(/^[[:space:]]+/, "")
        sub(/[[:space:]]+$/, "")
        port = $0
      }
      END { if (port != "") print port }
    ' "${DATA_DIR:-/data}/server.properties")" || return 1
    printf '%s\n' "${configured:-25565}"
  else
    printf '25565\n'
  fi
}

get_readiness_host() {
  local configured
  if [[ -n "${READINESS_HOST+x}" ]]; then
    printf '%s\n' "$READINESS_HOST"
  elif [[ -n "${SERVER_IP:-}" ]]; then
    case "$SERVER_IP" in
      0.0.0.0|::|::0|0:0:0:0:0:0:0:0) printf '127.0.0.1\n' ;;
      *) printf '%s\n' "$SERVER_IP" ;;
    esac
  elif [[ -r "${DATA_DIR:-/data}/server.properties" ]]; then
    configured="$(awk '
      /^[[:space:]]*#/ { next }
      /^[[:space:]]*server-ip[[:space:]]*=/ {
        sub(/^[^=]*=/, "")
        sub(/^[[:space:]]+/, "")
        sub(/[[:space:]]+$/, "")
        host = $0
      }
      END { if (host != "") print host }
    ' "${DATA_DIR:-/data}/server.properties")" || return 1
    case "${configured:-127.0.0.1}" in
      0.0.0.0|::|::0|0:0:0:0:0:0:0:0) printf '127.0.0.1\n' ;;
      *) printf '%s\n' "${configured:-127.0.0.1}" ;;
    esac
  else
    printf '127.0.0.1\n'
  fi
}

minecraft_status_ping() {
  local host="${1:-127.0.0.1}" port="${2:-25565}" timeout_seconds="${3:-2}"
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || return 2
  [[ "$timeout_seconds" =~ ^[1-9][0-9]*$ ]] || return 2
  # shellcheck disable=SC2016 # The child shell expands the probe variables.
  timeout "${timeout_seconds}s" bash -c '
    source "$1"
    host=$2 port=$3 packet=$4; shift 4
    exec 9<>"/dev/tcp/${host}/${port}" || exit 1
    printf "%b" "$packet" >&9
    printf "\\x01\\x00" >&9
    packet_length="$(mc_status_read_varint 9)" || exit 1
    (( packet_length > 1 && packet_length <= 1048576 )) || exit 1
    packet_id="$(mc_status_read_varint 9)" || exit 1
    (( packet_id == 0 )) || exit 1
    response_length="$(mc_status_read_varint 9)" || exit 1
    (( response_length > 0 && response_length <= packet_length )) || exit 1
    payload=""
    for ((i=0; i<response_length; i++)); do
      byte="$(mc_status_read_byte 9)" || exit 1
      (( byte > 0 )) || exit 1
      printf -v ch "\\$(printf "%03o" "$byte")"
      payload+="$ch"
    done
    printf "%b" "$payload" | jq -e ".version.name | type == \"string\" and length > 0" >/dev/null
  ' _ "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/readiness.sh" \
    "$host" "$port" "$(mc_status_handshake "$host" "$port")" 2>/dev/null
}

validate_readiness_config() {
  local port
  port="$(get_readiness_port)" || return 1
  local host timeout_seconds="${READINESS_PING_TIMEOUT:-2}"
  host="$(get_readiness_host)" || return 1
  local poll_interval="${READINESS_POLL_INTERVAL:-1}"
  [[ -n "$host" ]] || { log ERROR "READINESS_HOST must not be empty"; return 1; }
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || { log ERROR "Invalid readiness port: ${port}"; return 1; }
  [[ "$timeout_seconds" =~ ^[1-9][0-9]*$ ]] || { log ERROR "Invalid READINESS_PING_TIMEOUT: ${timeout_seconds}"; return 1; }
  [[ "$poll_interval" =~ ^[1-9][0-9]*([.][0-9]+)?$ ]] || { log ERROR "Invalid READINESS_POLL_INTERVAL: ${poll_interval}"; return 1; }
}

clear_readiness() {
  safe_rm_f "${DATA_DIR}/.ready"
}

clear_server_process_marker() {
  safe_rm_f "${SERVER_PID_FILE:-/tmp/minecraft-server.pid}"
}

server_process_probe() {
  local pid_file="${SERVER_PID_FILE:-/tmp/minecraft-server.pid}" pid
  [[ -s "$pid_file" ]] || return 1
  IFS= read -r pid < "$pid_file" || return 1
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  kill -0 "$pid" 2>/dev/null
}

publish_readiness() {
  local ready_tmp
  ready_tmp="$(mktemp "${DATA_DIR}/.ready.tmp.XXXXXX")" || return 1
  if ! chmod 0644 "$ready_tmp" || ! mv -fT -- "$ready_tmp" "${DATA_DIR}/.ready"; then
    safe_rm_f "$ready_tmp" || true
    return 1
  fi
}
