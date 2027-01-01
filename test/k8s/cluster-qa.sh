#!/usr/bin/env bash
set -Eeuo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
namespace="${QA_NAMESPACE:-minecartainer-quality-qa}"
image="${QA_IMAGE:-}"
kubectl_bin="${KUBECTL:-kubectl}"
artifacts="${QA_ARTIFACTS_DIR:-${TMPDIR:-/tmp}/minecartainer-k8s-qa-${namespace}}"
created_namespace=false
mkdir -p "$artifacts"

if [[ -z "$image" ]]; then
  echo 'QA_IMAGE must identify the image to test' >&2
  exit 2
fi
if "$kubectl_bin" get namespace "$namespace" >/dev/null 2>&1; then
  echo "Refusing to reuse pre-existing QA namespace: $namespace" >&2
  exit 2
fi

cleanup() {
  local status=$?
  trap - EXIT
  if [[ -n "${log_follow_pid:-}" ]]; then
    kill "$log_follow_pid" 2>/dev/null || true
    wait "$log_follow_pid" 2>/dev/null || true
  fi
  if [[ "$created_namespace" == true ]]; then
    "$kubectl_bin" get pods,pvc,deploy,svc,secret,resourcequota -n "$namespace" -o wide \
      > "$artifacts/resources-after-test.txt" 2>&1 || true
    "$kubectl_bin" get events -n "$namespace" --sort-by=.lastTimestamp \
      > "$artifacts/events-on-cleanup.txt" 2>&1 || true
    while IFS= read -r pod_resource; do
      [[ -n "$pod_resource" ]] || continue
      pod_name="${pod_resource#pod/}"
      "$kubectl_bin" describe "$pod_resource" -n "$namespace" \
        > "$artifacts/${pod_name}.describe.txt" 2>&1 || true
      "$kubectl_bin" logs "$pod_resource" -n "$namespace" --all-containers --prefix \
        > "$artifacts/${pod_name}.cleanup.log" 2>&1 || true
      "$kubectl_bin" logs "$pod_resource" -n "$namespace" --all-containers --prefix --previous \
        > "$artifacts/${pod_name}.previous.log" 2>&1 || true
    done < <("$kubectl_bin" get pods -n "$namespace" -o name 2>/dev/null || true)
    "$kubectl_bin" delete namespace "$namespace" --wait=true --timeout=5m \
      > "$artifacts/cleanup.log" 2>&1 || status=1
  fi
  exit "$status"
}
trap cleanup EXIT

"$kubectl_bin" create namespace "$namespace"
created_namespace=true
"$kubectl_bin" label namespace "$namespace" \
  pod-security.kubernetes.io/enforce=restricted \
  pod-security.kubernetes.io/audit=restricted \
  pod-security.kubernetes.io/warn=restricted --overwrite
"$kubectl_bin" create resourcequota minecartainer-qa-budget -n "$namespace" \
  --hard=pods=8,services=3,persistentvolumeclaims=1,requests.storage=1Gi,requests.cpu=2,limits.cpu=3,requests.memory=2Gi,limits.memory=3Gi

"$kubectl_bin" apply -n "$namespace" -f "$repo_root/test/k8s/qa-minio.yaml"
"$kubectl_bin" rollout status deployment/minecartainer-qa-minio -n "$namespace" --timeout=3m

sed "s|IMAGE_PLACEHOLDER|${image}|g" "$repo_root/test/k8s/qa-s3-seed.yaml" \
  > "$artifacts/seed-rendered.yaml"
"$kubectl_bin" apply -n "$namespace" -f "$artifacts/seed-rendered.yaml"
"$kubectl_bin" wait -n "$namespace" --for=condition=complete job/minecartainer-qa-seed --timeout=3m
"$kubectl_bin" logs -n "$namespace" job/minecartainer-qa-seed > "$artifacts/s3-seed.log" 2>&1

sed "s|IMAGE_PLACEHOLDER|${image}|g" "$repo_root/test/k8s/qa-minecraft.yaml" \
  > "$artifacts/minecraft-rendered.yaml"
"$kubectl_bin" apply -n "$namespace" -f "$artifacts/minecraft-rendered.yaml"
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m \
  > "$artifacts/initial-start.log" 2>&1 || {
    "$kubectl_bin" describe pods -n "$namespace" > "$artifacts/pod-describe-failed.txt" 2>&1 || true
    "$kubectl_bin" logs -n "$namespace" deployment/minecartainer-qa --all-containers --tail=300 \
      > "$artifacts/initial-start-failed.log" 2>&1 || true
    cat "$artifacts/initial-start-failed.log" >&2 || true
    exit 1
  }

pod_name="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa \
  -o jsonpath='{.items[0].metadata.name}')"
"$kubectl_bin" get pod "$pod_name" -n "$namespace" -o yaml > "$artifacts/ready-pod.yaml"
"$kubectl_bin" logs -n "$namespace" "$pod_name" > "$artifacts/initial-start-server.log" 2>&1
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- /usr/local/bin/minecraft-process-probe
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- /usr/local/bin/minecraft-status-probe
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- bash -euo pipefail -c \
  'test "$(cat /data/config/qa-marker.txt)" = s3-qa-marker; grep -qx "enable-rcon=false" /data/server.properties; if /usr/local/bin/mcrcon -H 127.0.0.1 -P 25575 -p "$RCON_PASSWORD" list >/dev/null 2>&1; then echo "RCON unexpectedly accepted a connection while disabled" >&2; exit 1; fi; test -s /data/world/level.dat; printf persisted-world > /data/world/qa-persistence-marker'

# The mounted Longhorn CSI filesystem must support the reset publisher's
# same-directory hard-link no-replace primitive; fail closed otherwise.
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- bash -euo pipefail -c \
  'touch /data/.qa-hardlink-source; ln /data/.qa-hardlink-source /data/.qa-hardlink-destination; test "$(stat -c %i /data/.qa-hardlink-source)" = "$(stat -c %i /data/.qa-hardlink-destination)"; rm /data/.qa-hardlink-source /data/.qa-hardlink-destination'
"$kubectl_bin" exec -i -n "$namespace" "$pod_name" -- bash -s \
  < "$repo_root/test/k8s/world-reset-storage-qa.sh"

# A killed Java process must make the container exit and the Deployment must
# recreate it while preserving the PVC contents.
old_pod="$pod_name"
old_restart="$("$kubectl_bin" get pod "$old_pod" -n "$namespace" \
  -o jsonpath='{.status.containerStatuses[0].restartCount}')"
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- bash -euo pipefail -c \
  'read -r pid _ < /tmp/minecraft-server.pid; kill -KILL "$pid"'
for _ in {1..120}; do
  pod_name="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$pod_name" ]]; then
    restart_count="$("$kubectl_bin" get pod "$pod_name" -n "$namespace" \
      -o jsonpath='{.status.containerStatuses[0].restartCount}' 2>/dev/null || true)"
    if [[ "$pod_name" != "$old_pod" ]] \
      || { [[ "$restart_count" =~ ^[0-9]+$ ]] && (( restart_count > old_restart )); }; then
      break
    fi
  fi
  sleep 2
done
[[ -n "$pod_name" ]] || { echo 'Deployment lost the killed Minecraft Pod' >&2; exit 1; }
restart_count="$("$kubectl_bin" get pod "$pod_name" -n "$namespace" \
  -o jsonpath='{.status.containerStatuses[0].restartCount}')"
[[ "$restart_count" =~ ^[0-9]+$ ]] || { echo 'Minecraft container restart count is unavailable' >&2; exit 1; }
if [[ "$pod_name" == "$old_pod" ]] && (( restart_count <= old_restart )); then
  echo 'Killed Java process did not cause a container restart' >&2
  exit 1
fi
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m
pod_name="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa -o jsonpath='{.items[0].metadata.name}')"
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- bash -euo pipefail -c \
  'test -s /data/world/level.dat; test "$(cat /data/world/qa-persistence-marker)" = persisted-world; test "$(cat /data/config/qa-marker.txt)" = s3-qa-marker'
"$kubectl_bin" exec -n "$namespace" "$pod_name" -- /usr/local/bin/minecraft-status-probe

# A normal rollout exercises the SIGTERM/grace period path before a new Pod
# mounts the same volume. The old Pod logs are captured for save evidence.
"$kubectl_bin" logs -f -n "$namespace" "$pod_name" > "$artifacts/termination-server.log" 2>&1 &
log_follow_pid=$!
"$kubectl_bin" rollout restart deployment/minecartainer-qa -n "$namespace"
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m
wait "$log_follow_pid" || true
log_follow_pid=''
# Fabric 1.20.1 does not emit the newer vanilla "All dimensions are saved"
# line. The launcher logs successful child exit after TERM; PVC persistence is
# checked below after the replacement Pod mounts the volume.
grep -q '\[shutdown\] server process exited' "$artifacts/termination-server.log"
new_pod="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa -o jsonpath='{.items[0].metadata.name}')"
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$new_pod" -- bash -euo pipefail -c \
  'test -s /data/world/level.dat; test "$(cat /data/world/qa-persistence-marker)" = persisted-world'
"$kubectl_bin" exec -n "$namespace" "$new_pod" -- /usr/local/bin/minecraft-status-probe
"$kubectl_bin" logs -n "$namespace" "$new_pod" > "$artifacts/post-rollout-server.log" 2>&1

# Pod deletion tests controller recreation and persistent world reuse.
"$kubectl_bin" delete pod "$new_pod" -n "$namespace" --wait=true --timeout=5m
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m
final_pod="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa -o jsonpath='{.items[0].metadata.name}')"
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$final_pod" -- bash -euo pipefail -c \
  'test -s /data/world/level.dat; test "$(cat /data/world/qa-persistence-marker)" = persisted-world'
"$kubectl_bin" get events -n "$namespace" --sort-by=.lastTimestamp > "$artifacts/events.txt"
"$kubectl_bin" get pods,pvc,deploy,svc,resourcequota -n "$namespace" -o wide > "$artifacts/resources-before-cleanup.txt"
"$kubectl_bin" logs -n "$namespace" "$final_pod" > "$artifacts/final-server.log" 2>&1

# Toggle RCON on and prove it responds; the initial server boot proves that
# status readiness does not depend on RCON being enabled.
"$kubectl_bin" set env deployment/minecartainer-qa -n "$namespace" ENABLE_RCON=true
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m
final_pod="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa -o jsonpath='{.items[0].metadata.name}')"
# shellcheck disable=SC2016 # The command is evaluated inside the Pod.
"$kubectl_bin" exec -n "$namespace" "$final_pod" -- bash -euo pipefail -c \
  'grep -qx "enable-rcon=true" /data/server.properties; /usr/local/bin/mcrcon -H 127.0.0.1 -P 25575 -p "$RCON_PASSWORD" list >/dev/null'
"$kubectl_bin" logs -n "$namespace" "$final_pod" > "$artifacts/rcon-enabled-server.log" 2>&1
# Mutate game state through RCON; a filesystem marker alone does not prove
# Minecraft actually saved its own data. Do not issue an explicit save here:
# the normal TERM/RCON shutdown path must do that work.
qa_rcon() {
  local pod="$1" command="$2"
  # shellcheck disable=SC2016 # The password is expanded inside the Pod.
  "$kubectl_bin" exec -n "$namespace" "$pod" -- bash -euo pipefail -c \
    'timeout 20s /usr/local/bin/mcrcon -H 127.0.0.1 -P 25575 -p "$RCON_PASSWORD" "$1"' _ "$command"
}
qa_rcon "$final_pod" 'scoreboard objectives add mcqa dummy' > "$artifacts/game-objective.txt"
qa_rcon "$final_pod" 'scoreboard players set QAProbe mcqa 731' > "$artifacts/game-mutation.txt"
qa_rcon "$final_pod" 'scoreboard players get QAProbe mcqa' | tee "$artifacts/game-before-stop.txt"
grep -Eq 'QAProbe has 731([^0-9]|$)' "$artifacts/game-before-stop.txt"
"$kubectl_bin" logs -f -n "$namespace" "$final_pod" > "$artifacts/game-save-shutdown.log" 2>&1 &
log_follow_pid=$!
"$kubectl_bin" rollout restart deployment/minecartainer-qa -n "$namespace"
"$kubectl_bin" rollout status deployment/minecartainer-qa -n "$namespace" --timeout=30m
wait "$log_follow_pid" || true
log_follow_pid=''
grep -F '[shutdown] server process exited' "$artifacts/game-save-shutdown.log"
if grep -F '[shutdown] SHUTDOWN_TERM_WAIT exhausted, forcing KILL' "$artifacts/game-save-shutdown.log"; then
  echo 'Game-state test required forced KILL' >&2
  exit 1
fi
final_pod="$("$kubectl_bin" get pod -n "$namespace" -l app=minecartainer-qa -o jsonpath='{.items[0].metadata.name}')"
qa_rcon "$final_pod" 'scoreboard players get QAProbe mcqa' | tee "$artifacts/game-after-restart.txt"
grep -Eq 'QAProbe has 731([^0-9]|$)' "$artifacts/game-after-restart.txt"
printf 'Kubernetes QA passed: namespace=%s image=%s\n' "$namespace" "$image" | tee "$artifacts/result.txt"
