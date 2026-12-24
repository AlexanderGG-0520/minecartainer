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
| Vanilla | 1.20.1 | 17, 21 | Pending | Pending | Pending | Pending | Pending |
| Vanilla | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |
| Paper | 1.20.1 | 17, 21 | Pending | Pending | Pending | Pending | Pending |
| Paper | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |
| Fabric | 1.20.1 | 17, 21 | Host Java 17 passed; container pending | Host SLP passed; CI/cluster pending | Host restart and `level.dat` presence passed; complete save evidence pending | Host restart passed | Pending |
| Fabric | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |
| Forge | 1.20.1 + Create | 17, 21 | Pending | Pending | Pending | Pending | Pending |
| NeoForge | 1.20.1 + Create | 17, 21 | Pending; upstream artifact availability must be checked at execution | Pending | Pending | Pending | Pending |
| NeoForge | 1.21.1 | 21, 25 | Pending | Pending | Pending | Pending | Pending |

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

`test/k8s/cluster-qa.sh` exercises an actual Fabric 1.20.1 container with a
Longhorn-backed PVC, MinIO config sync, startup/readiness/liveness probes,
Java crash recovery, Pod deletion, rollout shutdown and restart persistence.
It begins with RCON disabled and separately rolls out RCON enabled. The local
host Fabric run is documented in `quality-improvement-progress.md`. CI kind QA
and a cluster run must pass before their corresponding cells can be changed
from pending. No cell proves player login; Server List Ping proves that the
status protocol responds.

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
| Longhorn CSI | Pending current cluster QA; its PVC is the first real CSI target | Verify hard-link identity, world save, Pod recreation, and reset collision on the mounted PVC |
| NFS | Not blanket-certified; server export, protocol version, and mount implementation determine behavior | Run link/no-replace and interruption checks against each supported NFS server/export configuration |
| SMB/CIFS | Not blanket-certified; server, dialect, mount options, and client mapping may alter link semantics | Run the same checks against the target SMB server and CSI driver |
| Other CSI filesystems | CSI is a delivery interface, not a single filesystem behavior | Test each driver's actual mounted filesystem; failure remains fail-closed |

Interrupted archive creation may leave an unreferenced temporary file after
SIGKILL, but the user world and existing destination backup remain intact. A
normal command failure removes the temporary file. NFS, SMB and other CSI
semantics cannot be inferred from Kubernetes volume type alone; the concrete
driver and backing filesystem must be tested.
