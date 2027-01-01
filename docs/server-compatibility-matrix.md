# Server compatibility QA matrix

This matrix tracks observed outcomes, not advertised support. `Pending` means
no current-revision runtime evidence has been collected. A resolver or unit
test passing does not count as a successful server boot.

## Required evidence per cell

For each server type/version/runtime combination, record image digest and date,
installer result, exit status, first status ping, readiness transition, clean
shutdown evidence, world marker after restart, and the same checks after an
automatic update. A Create cell also records the exact mod and loader artifacts
and verifies the mod list in the server log. Failed installs and unsupported
combinations must be recorded as such rather than omitted.

## High-priority matrix

| Server / config | Minecraft | Java | Install | Start + SLP readiness | Stop + world persistence | Restart | Auto-update |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Vanilla | 1.12.2 | 8 | Host and Docker passed after pre-1.14 bootstrap fix (5a78e1f) | Host and Docker SLP passed | Host TERM fallback and Docker RCON shutdown preserved scoreboard | Host and Docker passed | Pending |
| Vanilla | 1.20.1 | 17, 21 | Java 17 Docker passed | Java 17 passed | RCON scoreboard value persisted on Java 17 | Java 17 passed; Java 21 pending | 1.20.1 → 1.20.2 explicit migration passed (14d81d2); default drift rejected |
| Vanilla | 1.21.1 | 21, 25 | Java 21 host passed | Java 21 host SLP passed | Java 21 host scoreboard persisted via TERM fallback | Java 21 host passed; container and Java 25 pending | Pending |
| Paper | 1.20.1 | 17, 21 | Java 17 Docker passed (build 196; 5a78e1f) | Java 17 Docker SLP and RCON passed | Scoreboard persisted after graceful stop and container recreation; level.dat checked after save | Java 17 Docker passed | Pending |
| Paper | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |
| Fabric | 1.20.1 | 17, 21 | Java 17 host passed; Java 21 Docker/kind/Longhorn passed | Java 17 host and Java 21 CI + cluster SLP passed | SIGTERM exit plus world marker across restart/Pod replacement passed; explicit Minecraft save-complete log not observed | Host and Java 21 CI + cluster passed | Pending |
| Fabric | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |
| Forge | 1.20.1 | 17 | Docker passed (47.4.32; 5a78e1f) | Docker SLP passed | RCON scoreboard persisted after container recreation | Docker passed | Pending |
| Forge | 1.20.1 + Create 6.0.8 | 17 | Docker passed (5a78e1f; pinned Modrinth artifact) | Docker SLP passed | Andesite Casing game-state assertion passed across restart | Docker passed | Pending |
| NeoForge | 1.20.1 + Create | 17, 21 | Pending; upstream artifact availability must be checked at execution | Pending | Pending | Pending | Pending |
| NeoForge | 1.21.1 | 21, 25 | Java 21 Docker passed (21.1.269; 5a78e1f) | Java 21 Docker SLP passed | RCON scoreboard persisted after container recreation | Java 21 Docker passed; Java 25 pending | Pending |

Create is a modded Forge/NeoForge configuration, not a separate `TYPE`. The
exact supported loader and Create artifact must be resolved before claiming a
combination. Java compatibility is version-specific; this table is a QA plan,
not a promise that each cell is supported.

## Remaining official runtime types

`purpur`, `spigot`, `quilt`, `mohist`, `taiyitist`, `youer`, and `velocity` are
also accepted by the current implementation. Add cells for the versions and
Java runtimes the project documents or its resolver currently selects. Until
those cells have actual install and lifecycle evidence, broad support claims
remain unverified. Velocity is a proxy and its persistence evidence must cover
proxy configuration rather than a Minecraft world.

## Current execution boundary

`test/k8s/cluster-qa.sh` passed against an actual Fabric 1.20.1 container with
a Longhorn-backed PVC and was also passed in CI kind. The runs exercised MinIO
config sync, startup/readiness/liveness probes, Java crash recovery, Pod
deletion, rollout shutdown and restart persistence. They begin with RCON
disabled and separately roll out RCON enabled. The Longhorn run used a 1G JVM
heap under a 2Gi container limit after a 512M restart run failed with OOM
during world preparation. The local host Fabric run is documented in
`quality-improvement-progress.md`. No cell proves player login; Server List
Ping proves that the status protocol responds. Minecraft emitted no explicit
save-completion log in the tested SIGTERM run, so process exit and surviving
world markers are recorded separately from a complete save guarantee.

## Persistent storage and reset-backup boundary

World-reset backup publication intentionally requires a same-directory hard
link from a completed temporary archive to its final name. The filesystem
operation is the no-replace gate: if linking is unsupported, permission is
denied, the destination already exists, or archive creation fails, reset must
stop before deleting the world. There is no copy-then-rename fallback because
it would need a separately proven atomic no-replace primitive and must not
overwrite a prior backup.

| Storage | What can be claimed now | Required QA |
| --- | --- | --- |
| Local ext4/XFS | Existing host smoke verifies atomic no-replace behavior and injected link/archive failures | Real capacity exhaustion and permission denial on an isolated disposable filesystem |
| Longhorn CSI | Hard-link identity, injected reset failure, Java crash recovery, rollout, Pod recreation, and world marker persistence passed on disposable 1Gi PVC | Broader capacity exhaustion and permission denial still require isolated Longhorn tests |
| NFS | Not blanket-certified; server export, protocol version, and mount implementation determine behavior | Run link/no-replace and interruption checks against each supported NFS server/export configuration |
| SMB/CIFS | Not blanket-certified; server, dialect, mount options, and client mapping may alter link semantics | Run the same checks against the target SMB server and CSI driver |
| Other CSI filesystems | CSI is a delivery interface, not a single filesystem behavior | Test each driver's actual mounted filesystem; failure remains fail-closed |

Interrupted archive creation may leave an unreferenced temporary file after
SIGKILL, but the user world and existing destination backup remain intact. A
normal command failure removes the temporary file. NFS, SMB and other CSI
semantics cannot be inferred from Kubernetes volume type alone; the concrete
driver and backing filesystem must be tested.


## Phase 2 real-server QA harness

The server compatibility workflow builds the actual runtime images and boots
six isolated single-writer Docker configurations: Vanilla 1.12.2 / Java 8,
Vanilla 1.20.1 / Java 17, Paper 1.20.1 build 196 / Java 17, Forge 1.20.1
47.4.32 / Java 17, NeoForge 1.21.1 21.1.269 / Java 21, and Forge 1.20.1
with Create 6.0.8 / Java 17. The Create artifact is pinned to Modrinth version
8amzvn9x and its SHA-512; the registered and persisted Andesite Casing block
is checked through server commands. Each cell records the image ID, Java
version, install marker, readiness, Minecraft scoreboard value before and
after a normal container stop and recreation, and shutdown logs. The kind
harness also verifies a scoreboard across a normal RCON-enabled rollout.
These checks completed successfully in CI 53091794640; the evidence is recorded below.

Managed server artifact upgrades are deliberately opt-in, as documented in
server-install-reinstall-policy.md; a changed version/build is not supposed to
silently replace the installed artifact. Upgrade QA must exercise both rejection
by default and explicit FORCE_REINSTALL on disposable worlds rather than
introducing an implicit automatic upgrade policy.


The first Vanilla 1.20.1 / Java 17 cell passed on commit 60c67c4 (CI
53090930680); this evidence is scoped to that configuration and revision.
A follow-up extension adds a forward 1.20.1-to-1.20.2 upgrade: reject version
drift by default, compare the unchanged install marker, opt in to
FORCE_REINSTALL, and check the scoreboard after the upgrade and again after
a clean restart without FORCE_REINSTALL. CI 53091257501 at 14d81d2 passed the complete Vanilla Java 17 upgrade cell, including preservation of the game-state score through the upgrade and restart.


Earlier CI 53090930680 exposed a real Vanilla 1.12.2 bootstrap timeout:
pre-1.14 servers do not support --initSettings. The corrected path generates
properties in isolation with EULA deliberately refused in the temporary
directory (the operator's actual EULA remains accepted). A real Zulu 8
1.12.2 host run then installed and booted, responded to SLP and RCON, wrote a
score of 731, stopped via TERM fallback because the launcher had no RCON
client, and retained the score after restart. First download failed with an
HTTP/2 transport error; retry on the same disposable data directory succeeded.
A separate OpenJDK 21 Vanilla 1.21.1 host run also preserved the scoreboard
through the same TERM fallback. Neither is a Docker or real-cluster result.

Paper 1.20.1 reached readiness and answered RCON before the first test checked
world/level.dat. That check was premature for its first save. The harness now
requires level.dat after stopping and on subsequent starts, while retaining the
strict actual scoreboard mutation and restart assertions.


CI 53090930680 also completed the plain Forge 1.20.1/Java 17 and NeoForge
1.21.1/Java 21 cells, with actual scoreboard value 731 before and after
container recreation and successful graceful process exit. These are
60c67c4 results with explicitly pinned loader versions; latest-HEAD
reverification and the Create cell remain separate.


The corrected Vanilla Java 8 Docker cell passed CI 53091794640 at 5a78e1f.
The actual RCON response showed mcqa: 731 before stop and after restart, with
successful process exit both times. This supersedes the earlier bootstrap
timeout for that exact configuration.

Paper 1.20.1 build 196 / Java 17 passed the corrected Docker lifecycle cell
on CI 53091794640 (job 164404753417, 5a78e1f), including the required
scoreboard and post-save persistence assertions. The modern Vanilla upgrade
cell also passed on that revision.


CI 53091794640 completed all six pinned Docker compatibility cells, including
Forge with Create 6.0.8, with successful lifecycle and game-state persistence
assertions. CI 53091794660 and 53092061350 passed Docker/kind/MinIO lifecycle
QA. The newer run confirmed scoreboard mcqa: 731 after rollout and Pod
recreation. This evidence comes from isolated ephemeral kind clusters; it does
not certify the user's separate cluster, real player login, NFS, SMB, other
CSI drivers, or GPU workloads.
