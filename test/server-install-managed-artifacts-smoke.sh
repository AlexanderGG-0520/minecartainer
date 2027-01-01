#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "${ROOT_DIR}"

grep -F "api.papermc.io/v2/projects/paper" scripts/lib/server_install.sh >/dev/null && {
  echo "FAIL: Paper installer still references PaperMC v2 API" >&2
  exit 1
}
grep -F "fill.papermc.io/v3/projects/paper" scripts/lib/server_install.sh >/dev/null
grep -F "forge-\\K[0-9.]" scripts/lib/server_install.sh >/dev/null && {
  echo "FAIL: Forge installer still uses HTML artifact regex parsing" >&2
  exit 1
}
grep -F "promotions_slim.json" scripts/lib/server_install.sh >/dev/null

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/bin" "$tmp/data" "$tmp/fixtures"

cat > "$tmp/fixtures/paper-builds.json" <<'EOF'
[
  {
    "id": 101,
    "time": "2026-01-01T00:00:00Z",
    "channel": "STABLE",
    "downloads": {
      "server:default": {
        "url": "https://downloads.example.test/paper-101.jar"
      }
    }
  },
  {
    "id": 102,
    "time": "2026-01-02T00:00:00Z",
    "channel": "STABLE",
    "downloads": {
      "server:default": {
        "url": "https://downloads.example.test/paper-102.jar"
      }
    }
  },
  {
    "id": 201,
    "time": "2026-01-03T00:00:00Z",
    "channel": "BETA",
    "downloads": {
      "server:default": {
        "url": "https://downloads.example.test/paper-201.jar"
      }
    }
  }
]
EOF

cat > "$tmp/fixtures/forge-promotions.json" <<'EOF'
{
  "promos": {
    "26.1.2-latest": "64.0.11",
    "1.20.1-latest": "47.4.20",
    "1.20.1-recommended": "47.4.19"
  }
}
EOF

cat > "$tmp/fixtures/neoforge-versions.json" <<'EOF'
{"versions":["21.8.9","21.1.1-beta","21.8.10","21.8.11-beta","26.1.0.9-beta","26.1.0.10-beta","26.1.2.12","26.1.2.2","21.0.4","0.25w14craftmine.5-beta"]}
EOF

cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

out=""
url=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -o)
      out="$2"
      shift 2
      ;;
    -H)
      shift 2
      ;;
    -*)
      shift
      ;;
    *)
      url="$1"
      shift
      ;;
  esac
done

printf '%s\n' "$url" >> "${CURL_LOG:?}"

case "$url" in
  https://fill.papermc.io/v3/projects/paper/versions/1.21.8/builds)
    cat "${FIXTURE_DIR:?}/paper-builds.json"
    ;;
  https://downloads.example.test/partial.jar)
    printf '%s' partial > "$out"
    exit 56
    ;;
  https://downloads.example.test/empty.jar)
    : > "$out"
    ;;
  https://downloads.example.test/complete.jar)
    printf '%s' complete > "$out"
    ;;
  https://downloads.example.test/paper-101.jar)
    [[ -n "$out" ]] || exit 43
    printf '%s\n' "fake paper 101 jar" > "$out"
    ;;
  https://downloads.example.test/paper-102.jar)
    [[ -n "$out" ]] || exit 44
    printf '%s\n' "fake paper 102 jar" > "$out"
    ;;
  https://maven.neoforged.net/api/maven/versions/releases/net/neoforged/neoforge)
    cat "${FIXTURE_DIR:?}/neoforge-versions.json"
    ;;
  https://maven.neoforged.net/releases/net/neoforged/neoforge/21.8.10/neoforge-21.8.10-installer.jar)
    [[ -n "$out" ]] || exit 47
    printf '%s\n' "fake neoforge installer" > "$out"
    ;;
  https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json)
    cat "${FIXTURE_DIR:?}/forge-promotions.json"
    ;;
  https://maven.minecraftforge.net/net/minecraftforge/forge/26.1.2-64.0.11/forge-26.1.2-64.0.11-installer.jar)
    [[ -n "$out" ]] || exit 45
    printf '%s\n' "fake forge installer" > "$out"
    ;;
  *)
    printf 'unexpected curl URL: %s\n' "$url" >&2
    exit 46
    ;;
esac
EOF

cat > "$tmp/bin/java" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

data_dir=""
while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --installServer)
      data_dir="$2"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

test -n "$data_dir"
printf '%s\n' '#!/usr/bin/env bash' > "$data_dir/run.sh"
chmod +x "$data_dir/run.sh"
EOF

chmod +x "$tmp/bin/curl" "$tmp/bin/java"
PATH="$tmp/bin:$PATH"
FIXTURE_DIR="$tmp/fixtures"
CURL_LOG="$tmp/curl.log"
export FIXTURE_DIR CURL_LOG

source ./scripts/lib/logging.sh
source ./scripts/lib/filesystem.sh
source ./scripts/lib/runtime.sh
source ./scripts/lib/server_install.sh

DATA_DIR="$tmp/data"

VERSION="1.21.8"
install_paper_server_artifact
jq -e '.artifact == "server.jar" and .type == "paper" and .version == "1.21.8" and .build == "102"' \
  "$DATA_DIR/.server-install.json" >/dev/null
grep -F "https://downloads.example.test/paper-102.jar" "$CURL_LOG" >/dev/null

safe_rm_f "$DATA_DIR/server.jar"
safe_rm_f "$DATA_DIR/.server-install.json"
: > "$CURL_LOG"

PAPER_BUILD=101
install_paper_server_artifact
unset PAPER_BUILD
jq -e '.artifact == "server.jar" and .type == "paper" and .version == "1.21.8" and .build == "101"' \
  "$DATA_DIR/.server-install.json" >/dev/null
grep -F "https://downloads.example.test/paper-101.jar" "$CURL_LOG" >/dev/null

safe_rm_f "$DATA_DIR/server.jar"
safe_rm_f "$DATA_DIR/.server-install.json"
: > "$CURL_LOG"

VERSION="26.1.2"
install_forge_server_artifact
jq -e '.artifact == "run.sh" and .type == "forge" and .version == "26.1.2" and .build == "64.0.11"' \
  "$DATA_DIR/.server-install.json" >/dev/null
grep -F "https://maven.minecraftforge.net/net/minecraftforge/forge/26.1.2-64.0.11/forge-26.1.2-64.0.11-installer.jar" \
  "$CURL_LOG" >/dev/null

# The upstream naming scheme differs between 1.x and 26.x. Latest must select
# the requested Minecraft branch, not the first 21.1 artifact in the response.
safe_rm_f "$DATA_DIR/run.sh"
safe_rm_f "$DATA_DIR/.server-install.json"
: > "$CURL_LOG"
VERSION=1.21.8
install_neoforge_server_artifact
jq -e '.type == "neoforge" and .version == "1.21.8" and .build == "21.8.10"' "$DATA_DIR/.server-install.json" >/dev/null
grep -F "https://maven.neoforged.net/releases/net/neoforged/neoforge/21.8.10/neoforge-21.8.10-installer.jar" "$CURL_LOG" >/dev/null

metadata="$(cat "$FIXTURE_DIR/neoforge-versions.json")"
[[ "$(resolve_neoforge_latest_version 1.21 "$metadata")" == 21.0.4 ]]
[[ "$(resolve_neoforge_latest_version 26.1 "$metadata")" == 26.1.0.10-beta ]]
[[ "$(resolve_neoforge_latest_version 26.1.2 "$metadata")" == 26.1.2.12 ]]
if resolve_neoforge_latest_version 1.20.1 "$metadata"; then
  echo 'Unexpected NeoForge match for unsupported version' >&2
  exit 1
fi
if resolve_neoforge_latest_version 1.21.8 '{"versions":null}'; then
  echo 'Unexpected NeoForge match for malformed metadata' >&2
  exit 1
fi

# Fault injection: downloader publication is atomic. A transport failure,
# empty response, or bad checksum must leave an existing artifact untouched
# and must not publish a partial file. (This is the download helper boundary,
# not a promise of rollback after an explicitly forced reinstall.)
dest="$DATA_DIR/download-qa.jar"
printf '%s' existing > "$dest"
for fixture in partial empty; do
  if (download_file_atomic "https://downloads.example.test/$fixture.jar" "$dest" "QA artifact"); then
    echo "Unexpected successful $fixture download" >&2
    exit 1
  fi
  [[ "$(cat "$dest")" == existing ]]
  [[ -z "$(find "$DATA_DIR" -maxdepth 1 -name '.download-qa.jar.tmp.*' -print -quit)" ]]
done
good_sha="$(printf '%s' complete | sha1sum | cut -d' ' -f1)"
if (download_vanilla_server_atomic 'https://downloads.example.test/complete.jar' 0000000000000000000000000000000000000000 "$dest"); then
  echo 'Unexpected successful checksum mismatch' >&2
  exit 1
fi
[[ "$(cat "$dest")" == existing ]]
[[ -z "$(find "$DATA_DIR" -maxdepth 1 -name '.download-qa.jar.tmp.*' -print -quit)" ]]
if (download_vanilla_server_atomic 'https://downloads.example.test/partial.jar' "$good_sha" "$dest"); then
  echo 'Unexpected successful partial Vanilla download' >&2
  exit 1
fi
[[ "$(cat "$dest")" == existing ]]
[[ -z "$(find "$DATA_DIR" -maxdepth 1 -name '.download-qa.jar.tmp.*' -print -quit)" ]]
download_vanilla_server_atomic 'https://downloads.example.test/complete.jar' "$good_sha" "$dest"
[[ "$(cat "$dest")" == complete ]]
[[ -z "$(find "$DATA_DIR" -maxdepth 1 -name '.download-qa.jar.tmp.*' -print -quit)" ]]
