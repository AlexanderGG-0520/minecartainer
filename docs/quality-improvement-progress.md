# Quality improvement project

Status: in progress; do not treat this project as complete.

## Baseline and working state

- Started 2026-12-25 (Asia/Tokyo), branch `quality/comprehensive-audit`.
- Initial clean checkout: `12222a5`. The branch was fast-forwarded to public
  main `ed7f3fd` after baseline collection, incorporating already-merged world
  reset and S3 world replacement fixes (PRs #285 and #286).
- Initial mandatory suite: 51/56 passed, 5 failed, 0 timed out. Two failures
  require PyYAML; three require the `zip` executable. Baseline log:
  `/tmp/minecartainer-baseline.log` (ephemeral). Bash syntax passed;
  ShellCheck was not installed on the host.
- On `ed7f3fd`, after installing PyYAML and providing `zip` in temporary
  directories, all 56 mandatory tests passed. ShellCheck 0.10.0 passed against
  the original shell files. These test tools are not project dependencies.
- Docker CLI is present but its daemon is unavailable. One Kubernetes context
  exists, but its isolation is unverified; do not use it for destructive QA.
- EULA consent for isolated Minecraft QA was given in the conversation.
  Workspace: 228 GB free; /tmp: tmpfs, 16 GB free; memory: 22 GiB available.

## Phase 0 — repository overview and baseline complete

The repository inventory, project philosophy, contribution rules, README,
design-note index, module boundaries, recent history and PRs, workflows,
Docker targets, smoke inventory and Kubernetes examples have been surveyed.
The entrypoint orchestrates install and runtime phases through Bash libraries
in `scripts/lib`. Persistent `/data` is user-owned. `install_phase.sh` orders
bootstrap, world, assets, mods and configuration; `runtime_phase.sh`,
`runtime_launch.sh`, `shutdown.sh` and `rcon.sh` own launch and shutdown.
`runtime.sh` and `server_install.sh` manage server identity and artifacts;
`world_*`, `filesystem.sh`, and `s3_client.sh` define persistent-data
boundaries. Modpack, content, properties and GPU modules implement their
respective policies. CI runs syntax, ShellCheck, manifest-listed mandatory
smoke tests, container runtime smoke tests, Actions CodeQL, and release image
validation/publication.
The Dockerfile provides Java 8, 11, 17, 21, and 25 CPU targets and Java 25 GPU.
Recent upstream changes include world safety fixes and CUDA base-image updates;
there are no open issues, and PR #287 proposes a CUDA image update.

The implementation accepts `vanilla`, `paper`, `purpur`, `fabric`, `forge`,
`neoforge`, `velocity`, `spigot`, `quilt`, `mohist`, `taiyitist`, and `youer`;
this inventory does not establish compatibility for every Minecraft version.
The README omitted the last four and has been clarified. CI's existing runtime
smoke jobs primarily exercise Java 21 and 25; the Java launcher regression job
now builds Java 8 and 21 images, but has not been executed locally. Historical
design notes can describe earlier behavior: implementation is authoritative.
Phase 0 is an overview, not the detailed audit or proof that all combinations
work. The baseline rerun is complete.

## Phase 1 — source audit complete; compatibility execution ongoing

The repository-wide source/configuration/CI/documentation audit is complete
against the review gates below. Confirmed findings are classified and tracked
in this document; fixes have regression coverage. Container QA now covers six
pinned Docker server cells and isolated kind/MinIO lifecycle runs. Phase 1 is
not closed for release readiness: the broader runtime matrix, alternate storage
backends and GPU execution still need evidence.

## Confirmed findings (source audit complete)

### High — shutdown fallback sent the same signal twice to the JVM

- Trigger: RCON is disabled or fails and the server runs in a process group
  created by `setsid`.
- Impact: the group leader receives both the direct PID signal and the group
  signal. Repeated termination signals can interfere with graceful shutdown;
  world-save completion under this condition has not been established.
- Reproduction: `test/shutdown-signal-once-smoke.sh` recorded both calls before
  the fix. The same pair appeared in isolated Fabric shutdown logs.
- Fix: remember whether a separate group was created and signal it once. If
  group delivery fails, fall back to the PID; without a separate group, signal
  only the PID. Regression tests cover both paths and failure fallback. A real
  Java 17 process also completed a registered shutdown hook after this signal.
- Real-server limitation: with RCON disabled, the isolated server exited on
  TERM and `level.dat` remained, but no save-completion log was observed.
  This is not proof of a completed graceful Minecraft save.

### High — world reset can replace an existing backup

- Trigger: a reset chooses the same second-resolution backup filename as an
  existing backup, for example after a rapid repeated reset or clock rollback.
- Impact: the previous backup is overwritten before the current world is
  deleted. This can destroy the only copy of an earlier world.
- Reproduced using a fixed clock, an existing sentinel archive and a disposable
  world: reset succeeded and replaced the sentinel before the fix.
- Root cause: publication used `mv -f` to a timestamp-based destination.
- Fix: publish with a same-directory hard link that fails if the name exists;
  on collision or link failure, the reset fails before world deletion and keeps
  the reset flag. Hard-link support is now required on the backup filesystem;
  unsupported filesystems fail closed. The regression verifies both collision
  and publication failure, retaining the existing archive and world data.

### High — Java 8 cannot consume launcher argument files

- Trigger: launch a direct-JAR server using the published Java 8 image.
- Impact: the Java launcher exits before starting the server. The Forge-family
  launcher uses a separate path and needs independent verification.
- Reproduction: create a file containing `-version` and run Zulu 8 as
  `java @/path/to/file`; Zulu 8 reports it cannot find the main class. The same
  argument-file convention is used in `scripts/lib/runtime_launch.sh`.
- Root cause: Java 8's launcher does not implement the argument-file syntax
  used by the later Java launchers.
- Fix: Java 8 expands launcher-style arguments into an array without shell
  evaluation, leaving the file untouched. Later Java versions retain their
  native `@file` path, and Forge/NeoForge retain `run.sh` behavior.
- Validation: deterministic dispatch and parser tests; actual Zulu 8, 11, 17,
  21 and 25 launcher comparison covering order, spaces, quotes, escapes,
  comments and continuations. The Java 8 Vanilla 1.12.2 container boot and
  persistence regression passed in CI 53091794640. Other Java 8 server types
  and loader combinations remain unverified.

### Low — stale readiness marker survives failed preflight

- Trigger: a previous container leaves `.ready` on the data volume and the
  next container fails preflight, for example because `EULA` is unset.
- Impact: the persistent marker incorrectly indicates prior readiness; this
  alone does not establish that Kubernetes reports an exited container ready.
- Reproduced with an isolated temporary data directory. Root cause: removal of
  `.ready` happened after all configuration checks.
- Fix: remove the marker immediately after confirming the data directory exists;
  `test/preflight-readiness-smoke.sh` failed before the fix and passed after it.
- Validation after the fix: 57/57 mandatory tests passed, no timeouts; all Bash
  files passed syntax checks, and changed shell files passed ShellCheck 0.10.0.
  Later Docker and isolated kind QA passed; see the completed QA records below.
- Additional isolated-process tests cover server crash, SIGTERM, SIGKILL and
  restart, installation failure, install-only and repeated restart. SIGKILL
  cannot remove a marker immediately; the next preflight clears it.

### Low — missing OS release fields abort runtime detection

- Trigger: `/etc/os-release` exists but lacks `ID` or `VERSION_ID`.
- Impact: strict pipeline failure aborts startup before installation; observed
  on the CachyOS host, not established on the Debian container base image.
- Fix: read optional fields with `awk`, use `unknown` for absent values, and
  propagate actual read errors. Regression coverage includes absent fields.

### Medium — fixed-delay readiness could advertise an unready server

- Trigger: startup elapsed `READY_DELAY` while Java or a mod loader was still
  loading, the port was closed, or a TCP listener did not speak Minecraft's
  status protocol.
- Impact: `/data/.ready` could exist before a Minecraft status response. A
  Kubernetes file-only readiness probe could route traffic during this state.
- Root cause: readiness was based on elapsed time and process presence rather
  than the server's status response.
- Fix: keep `READY_DELAY` as a minimum, then poll Server List Ping while the
  server process remains alive. Publish `.ready` atomically only after a valid
  status response and startup RCON commands. Kubernetes readiness requires both
  `.ready` and a fresh Ping; liveness checks the process.
- Regression coverage: deterministic status fixture covers delayed startup,
  closed port, TCP-only listener, response timeout and UTF-8 payload. Lifecycle
  coverage includes crash, TERM, KILL, stale readiness and process markers,
  install failure, install-only, and repeated restart.
- Limit: a status response does not guarantee that a real player can log in.
  A server with status ping disabled stays alive but NotReady.

### Medium — caller-supplied Java options disclosed by entrypoint log

- Trigger: a caller sets `JAVA_TOOL_OPTIONS` with sensitive values. Reproduced
  by sourcing the entrypoint with a disposable sentinel value.
- Root cause: startup logged the full combined environment variable.
- Fix: log only that options were configured; the regression test failed
  before the fix and passed afterward. The environment value itself is retained.
- Residual risk: the JVM can independently print `JAVA_TOOL_OPTIONS` to
  stderr. The README warns against putting secrets there; do not treat this as
  a guarantee that JVM options are confidential.

## Isolated host QA (not container QA)

With the user's EULA consent, Fabric 1.20.1 and Zulu Java 17 were installed in
an isolated workspace directory. Install-only succeeded, the server started on
127.0.0.1, and a Minecraft status request returned protocol 763 / version
1.20.1. A second boot reused the same world; SIGTERM removed `.ready` and left
`level.dat` present. With RCON enabled and the image's mcrcon version 0.7.2,
`list`, `save-all flush`, and `stop` succeeded, and the server logged that all
dimensions were saved. No player login, mods such as Create, container,
Kubernetes, S3/MinIO, or GPU verification was performed.
In the first boot `.ready` appeared before the Minecraft server accepted
connections, consistent with its configured delay-based semantics; it is not
a guarantee of Minecraft protocol readiness.
The disposable server directory was removed after testing. Selected non-secret
log lines are in `/tmp/minecartainer-fabric-host-qa.log` until temporary files
are cleaned.

At this historical checkpoint, 63 mandatory tests passed and two external JDK
checks passed locally. The expanded suite later passed 64/64, ShellCheck passed,
and Docker/kind QA results are recorded in the Phase 2 section below.

Logical commits on `quality/comprehensive-audit`:

- `83248db` — preserve existing world reset backups
- `e8b0a13` — support Java 8 launcher arguments
- `c80292d` — harden startup and shutdown lifecycle
- `73a2a13` — gate readiness on Minecraft status ping

## Plan and handoff

1. Audit lifecycle, world ownership and recovery, archive extraction, server
   compatibility, dependencies, secrets, and permissions. Record each confirmed
   issue with severity, trigger, impact, reproduction, root cause and fix.
2. Fix confirmed bugs with failing-first regression coverage; keep fixes and
   behavior-preserving refactors logically separate.
3. Review failure-path coverage and add focused deterministic tests.
4. Perform isolated container and Kubernetes QA where available; explicitly
   record unavailable environments and untested runtime combinations.
5. Re-review compatibility, data safety, documentation and test results.

No production PVC, world, cluster, or deployment may be modified.

## Readiness implementation and regression coverage (initial status)

The working tree replaces fixed-delay readiness publication with a Minecraft
Server List Ping loop. `READY_DELAY` remains a compatibility minimum; after it,
the server remains alive while Ping fails. `READINESS_HOST`, `READINESS_PORT`,
`READINESS_PING_TIMEOUT`, and `READINESS_POLL_INTERVAL` are additive settings.
Endpoint selection honors explicit readiness settings, then `SERVER_IP` /
`SERVER_PORT`, then persisted `server-ip` / `server-port`, and finally loopback
and port 25565. A disabled or filtered status endpoint safely leaves the
instance NotReady; RCON is not required. The Ping
confirms a status response, not that a real player can log in.

Kubernetes examples now use a two-hour process-startup allowance, a readiness
check requiring both `.ready` and a fresh status response, and a process
liveness check. This keeps slow mod loading out of liveness failures and
prevents traffic routing before post-Ping startup commands complete. A server
with status ping disabled stays alive but NotReady instead of being restarted
by the startup probe.
`test/readiness-protocol-smoke.sh` covers delayed startup, closed port,
TCP-only service, timeout, UTF-8 status JSON, and host/port precedence.
`test/readiness-lifecycle-smoke.sh` covers long startup, readiness publication,
crash, SIGTERM, SIGKILL, stale marker cleanup, install failure, install-only,
and repeated restart. Actual Fabric 1.20.1 host QA with Zulu Java 17 completed
install, first start, status response on configured port 28655, persistent
world reuse on restart, and SIGTERM marker cleanup. This was a host process,
not a container. The latest full mandatory suite passed 64/64 with no
timeouts. Bash syntax and Kubernetes YAML parsing passed. ShellCheck is not
installed on this host.

At this initial checkpoint, Docker was unavailable and the cluster sandbox
namespace lacked verified QA ownership and storage isolation, so no resources
were created there. Later isolated CI kind QA is recorded below. The
backup publisher continues to use a same-directory hard link because it gives
atomic no-replace publication. It deliberately fails closed on filesystems
without hard-link support; no safe portable fallback has been established for
NFS/SMB/CSI combinations.

## Current continuation — 2026-12-25

### Readiness protocol and lifecycle audit

The readiness review added real protocol failure cases for malformed JSON,
wrong packet ID, truncated frame, TCP-only listener, response stall, closed
port, IPv6 loopback, and a process that exits while another Minecraft status
listener owns the configured port. The latter proves a successful status ping
cannot mask the Java process failing to bind. Delayed status, timeout, endpoint
precedence and invalid settings remain covered. Both focused readiness tests
pass after these changes.

Two readiness defects were confirmed and fixed:

- **Medium — an incomplete status frame could publish readiness.** The reader
  consumed the advertised JSON bytes but did not ensure the outer frame length
  matched the packet ID, response-length varint and JSON payload. A listener
  could advertise a longer frame, send valid JSON, and close. The client now
  rejects inconsistent frame lengths; a truncated-frame regression covers it.
- **Medium — a recycled PID could pass liveness.** The process marker held only
  a PID, so a reused PID could make `kill -0` report a live server after the
  original Java process exited. The marker now records Linux `/proc` start
  time as well as PID, is written by same-directory atomic replacement, and
  probes require both values to match. Tests cover valid, malformed and
  mismatched-start-time markers. The container target is Linux.

The existing design distinction remains: startup and liveness check the Java
process, readiness checks `.ready` and a fresh Minecraft status response. A
long mod load therefore does not trigger liveness restarts; a disabled status
listener leaves an alive server NotReady. A status response does not prove a
player login will succeed.

### Storage review

World reset still creates a temporary archive in the backup directory and
publishes it through `ln`, which atomically refuses an existing destination on
filesystems that support the operation. No copy fallback was added. Tests now
also inject a partial archive write failure and assert the world and reset
flag remain while the temporary archive is removed. Existing tests cover a
name collision and link failure before world deletion. SIGKILL during archive
creation can leave an orphan temporary archive; the world and older backup
remain untouched. Automatic orphan cleanup is deferred because deleting files
could race another reset unless ownership and concurrency are re-established.

The Longhorn-backed disposable PVC test checks hard-link identity on the
mounted CSI volume, backup failure retention, forced Java restart, Pod deletion
and rollout world-marker persistence. CI kind uses its disposable local-path
PVC and independently runs the same lifecycle checks. The newer kind runs
53091794660 and 53092061350 also passed. Those results apply only
to the tested Longhorn and kind filesystems; NFS and SMB require tests against
the concrete server/export, CSI driver, protocol and mount options.
`docs/server-compatibility-matrix.md` records this boundary and keeps untested
backends uncertified.

### QA infrastructure

Added `.github/workflows/integration-qa.yml` for ShellCheck, mandatory smoke
tests, runtime-jre21 image build, kind, MinIO and lifecycle integration. The
Kubernetes harness creates a fresh namespace with restricted Pod Security and
resource quota; uses an internal MinIO Service and 1Gi PVC; checks S3 config
sync, startup/readiness/liveness probes, Java crash recovery, SIGTERM process
exit, rollout and Pod recreation, PVC world markers, RCON disabled/enabled,
and Longhorn hard-link behavior; and deletes only that namespace in an EXIT
cleanup. CI saves a 14-day artifact containing rendered manifests, events,
pod state and server logs. An earlier workflow revision published a
`quality-<sha>` GHCR tag for cluster QA. The current integration workflow skips publication by default and requires
an explicit opt-in. The earlier tag and cleanup limitation are recorded below.

At the time of the initial QA planning, the cluster had production workloads
in other namespaces, so the test was restricted to a fresh namespace and
capacity checks. Authorized isolated QA later completed and cleaned up its
namespace and generated PV. Local Docker remains unavailable; Docker QA ran in
GitHub Actions.

The first real-cluster attempt exposed a QA harness dependency change: the
historical `minio/minio` Docker Hub image returned `ImagePullBackOff` with
`requested access to the resource is denied`. MinIO's community server image
is no longer publicly pullable from that registry. The QA manifest now pins a
public community-built, source-derived MinIO image by immutable OCI digest.
Only the disposable QA MinIO Deployment was updated; the existing `minio`
namespace was inspected read-only and left untouched. Subsequent CI and kind
runs passed using the corrected pinned image.

The same Fabric first boot then exposed a product timeout defect. On the
restricted QA Pod, `java -jar fabric-server-launch.jar --initSettings nogui`
exceeded the non-Forge default `SERVER_PROPERTIES_BOOTSTRAP_TIMEOUT=15s` and
returned timeout status 124 before generating `server.properties`. The image
already allowed this timeout to be configured, and Forge/NeoForge used 90s.
The default for all server-property bootstrap methods is now 90s; an explicit
environment override still wins. Updating the shared bootstrap smoke from
15s to 90s failed before the code change and passed after it. The initial
disposable Pod used a 90s override to continue broader lifecycle checks. The
default was later exercised by CI without that workaround, and the Docker/kind
workflows passed.

The authorized Longhorn cluster run then exercised Fabric 1.20.1 with Java 21:
initial installation and status ping, MinIO configuration sync, RCON-disabled
startup, same-volume hard-link behavior, backup failure injection, Java SIGKILL
recovery, and PVC marker retention all progressed. The run stopped at the
shutdown log assertion: this Fabric version did not emit the harness's newer
`All dimensions are saved` wording. The launcher did record successful server
process exit after SIGTERM, and a replacement Pod reported Ready with the PVC
still bound. The harness now checks that concrete launcher exit evidence and
then verifies the world marker after the replacement Pod starts. This first
run is recorded as incomplete, not as a successful full QA. Its EXIT handler
saved pod/event/log artifacts under `/tmp/minecartainer-cluster-qa` and deleted
only `minecartainer-quality-qa`; a follow-up CI run and an authorized-cluster
rerun are still required.

The corrected harness reached the same shutdown stage in kind. Initial Fabric
startup, MinIO, S3 config sync, PVC reset-failure checks and Java kill/restart
checks passed. After a rollout, the replacement server repeatedly exhausted its
512M heap while preparing the existing world; the Pod had three container
restarts and never became Ready. This is a confirmed QA run failure, not a
successful CI result. The test Deployment now sets `JVM_XMS=512M` and
`JVM_XMX=1G` under its existing 2Gi limit to leave room for native memory and
world loading. This only changes the disposable QA resource. Run `51693777828`
is the required rerun; the observed 1G local-cluster pod became Ready, but that
does not substitute for the CI result.

### Latest checks

- `scripts/ci/run-test-manifest.sh`: 64/64 mandatory tests passed using a
  temporary `/tmp` tool environment for PyYAML and a Python ZIP fixture wrapper
  because those optional host tools are absent. The wrapper was only used for
  local fixture creation, not committed.
- Focused readiness protocol, readiness lifecycle and world-reset backup tests
  passed. Bash syntax passed for changed scripts. ShellCheck 0.12.0 passed on
  all changed shell files; the repository-wide CI command is also configured.
- The 2 Java external checks were not rerun in this shell because
  `JAVA_TEST_ROOT` is not set. Earlier real runtime tests are recorded above.
- CI `51693777828` passed all 64 mandatory tests, ShellCheck, Docker build and
  actual image startup, kind, MinIO, probes, PVC storage, Java SIGKILL recovery,
  SIGTERM process exit, rollout, Pod deletion/recreation, world marker
  persistence, and RCON disabled/enabled. Its artifact is saved locally under
  `/tmp/minecartainer-ci-51693777828` and on GitHub for 14 days.
- CI `51691071703` failed after rollout because Fabric 1.20.1 exhausted its
  512M heap during world preparation. The QA-only Deployment now uses 1G max
  heap within its 2Gi limit. CI `51693777828` passed the same restart matrix.
- The second authorized cluster run passed in
  `minecartainer-quality-qa`, using a Longhorn 1Gi PVC and the CI image.
  Artifacts are saved under `/tmp/minecartainer-cluster-qa-2`. Initial install,
  first SLP readiness, S3 config sync, hard-link identity, backup failure
  injection, Java SIGKILL recovery, RCON-disabled operation, SIGTERM shutdown,
  rollout, Pod deletion/recreation, world-marker persistence and RCON-enabled
  command execution passed. The namespace and its generated PV were confirmed
  absent after cleanup.
- The temporary GHCR image tag `quality-e9ebd2761aadf26ed08e1eecb404fb8af7981ff7`
  remains. The manual cleanup workflow is not dispatchable until it exists on
  the repository default branch, and the current GitHub token lacks the
  `read:packages` scope needed to identify/delete that exact package version.
  No package version was deleted; this needs an appropriately scoped token or
  a default-branch cleanup workflow in a later authorized change.
- Neither real-server shutdown run produced a Minecraft log line explicitly
  confirming that all chunks were saved. The container logged successful server
  process exit and the world marker remained after restart. This proves the
  tested lifecycle and persistence checks, not a complete save guarantee.
- Java 8 Vanilla 1.12.2 boot and persistence passed in Docker CI. The six-cell
  tested matrix is recorded below; it does not certify every accepted server
  type/version/JVM combination. Explicit artifact-upgrade QA passed for Vanilla
  1.20.1 to 1.20.2; automatic upgrades remain intentionally opt-in. NFS, SMB,
  other CSI filesystems and GPU runtime remain untested.

### Audit closure criteria and remaining matrix

Source review and regression coverage are complete for the listed areas.
Compatibility, storage and GPU execution gates remain tracked separately:

| Area | Evidence / completion gate | State |
| --- | --- | --- |
| Startup, Java argument files, signals, process identity | Java parser tests, lifecycle tests, readiness regression suite, full manifest | Source review and mandatory regression suite passed; broader runtime/JVM matrix remains open |
| World ownership, reset backup, world archive extraction | world install/reset, symlink archive and backup failure tests; actual disposable PVC checks | Source/test audit and Longhorn/kind QA passed; other filesystems pending |
| S3 clients, content sync, downloads and API handling | S3/plugin failures, Modrinth, CurseForge, atomic download and path-policy tests | Source/test audit and MinIO CI/cluster QA passed |
| Runtime resolvers and server installers | runtime marker, loader resolver, server artifact and release-source tests | Source review and six pinned Docker server cells passed; remaining combinations are in the matrix |
| Container targets and GPU image | Dockerfile static checks, base-image/GPU pin checks | Static review done; daemon/GPU execution pending |
| Kubernetes examples and probes | examples and QA manifests reviewed; probe harness added | Isolated kind and authorized cluster QA passed |
| CI workflows and test inventory | current lint/runtime/release workflows and inventory reviewed; integration workflow added | CI `51693777828` passed; 512M run failure is recorded |
| Documentation and interfaces | README, contributor guidance, examples and env names compared to source | Reviewed; this matrix and storage boundary added |

Detailed compatibility outcomes are tracked in
`docs/server-compatibility-matrix.md`. The six pinned Docker cells and isolated
kind/MinIO lifecycle runs have passed, but this does not certify every accepted
server type/version/JVM combination. Explicit Vanilla artifact-upgrade QA has
passed; the project remains in progress while untested runtime types, storage
backends and GPU execution remain open.

The first GitHub Actions run (`51687231512`) stopped in ShellCheck before the
image build. Its missing source annotation and two child-shell expansion
annotations were fixed without changing test assertions or lint rules. Later CI
runs passed ShellCheck and container/kind QA; the original failure is retained
here as history.


## Phase 2 continuation

Added a six-cell real-server Docker compatibility workflow and strengthened
the existing kind/cluster harness with an actual Minecraft scoreboard mutation
and persistence assertion across a normal RCON-enabled rollout. Create uses
a pinned, SHA-512-verified mod and checks its registered block before and after
restart. Runtime outcomes are recorded below after the completed CI runs.

Ordinary integration CI no longer pushes ephemeral GHCR tags. Publishing is
explicitly opt-in via the integration workflow dispatch input when a branch
with the workflow is dispatchable. The old QA tag remains untouched. No
production resources were modified.

Local continuation checks: shell syntax and workflow YAML parsing passed; the
test inventory reports 64 mandatory tests. The mandatory suite ran 64 tests:
62 passed, two failed because rsync is absent (datapacks-source-policy and
runtime-custom-inputs); no timeouts. The actual runtime and cluster checks
must run in CI because this workspace has no Docker daemon or kubectl.


### Phase 2 finding: NeoForge release selection (High compatibility impact)

The previous latest resolver always selected the first 21.1-series artifact,
regardless of Minecraft VERSION. A controlled 1.21.8 fixture reproduced an
attempt to download 21.1.1-beta. The resolver now uses the documented NeoForge
Minecraft-version prefix (1.x omits the leading 1, newer versions include the
full release), selects the highest numeric stable build or the highest beta
when no stable build exists, and fails closed when the requested release is
not present. Explicit NEOFORGE_VERSION pins remain unchanged. Regression tests
cover mismatched branches, numerical ordering, beta-only releases, missing
patch numbers, 26.x, unknown releases and malformed metadata. See
https://docs.neoforged.net/docs/gettingstarted/versioning/ and
https://neoforged.net/news/26.1release/.


The two missing-rsync failures were addressed without installing system
packages: a temporary Debian rsync/libpopt extraction was added to the local
test environment. The repeated full mandatory suite passed 64/64, with no
timeouts. ShellCheck 0.10.0 passed for the changed shell scripts. The actual
NeoForge Maven metadata was also queried: 1.21.1, 1.21.8, 26.1, and 26.1.2
resolved within their own branches.


### Phase 2 finding: legacy Vanilla bootstrap (High)

CI 53090930680 demonstrated that Vanilla 1.12.2/Java 8 ignored
--initSettings and timed out after 180 seconds. The argument was introduced
in Minecraft 1.14 (official Village & Pillage release notes:
https://www.minecraft.net/es-es/article/village---pillage-out-java-).
For pre-1.14 Vanilla releases the corrected bootstrap uses a scratch working
directory with eula=false and the absolute server jar; no real world or
operator files are linked and the real EULA remains unchanged. A failing-first
regression now exercises silent argument ignoring and checks that no world is
created. Actual Zulu 8 1.12.2 host startup, SLP, scoreboard mutation, graceful
TERM fallback and restart with preserved score passed. First download failed
due to an HTTP/2 transport error; rerunning against the same disposable data
succeeded. A separate Java 21 Vanilla 1.21.1 host test passed the same TERM
fallback checks. In both host tests the test client used RCON for the mutation,
but Minecartainer had no RCON client and used its signal fallback on shutdown.

Paper CI reached initial SLP and RCON readiness but did not yet have a
world/level.dat. The harness checks the file after stopping and on subsequent
starts, without weakening the game-state persistence assertion.

CI 53090930680 on 60c67c4 passed Vanilla 1.20.1/Java 17. CI 53091257501 on
14d81d2 passed the extended Vanilla 1.20.1-to-1.20.2 forward migration:
default refusal, explicitly forced upgrade, scoreboard value 731 before
and after upgrade, and a second restart with no FORCE_REINSTALL. CI 53091794640 on 5a78e1f passed all six cells, including the subsequent
Create cell; the result remains scoped to that pinned configuration.


CI 53090930680 logs additionally confirm plain Forge 1.20.1/Java 17
(47.4.32) and NeoForge 1.21.1/Java 21 (21.1.269) passed install, readiness,
RCON scoreboard mutation, stop and restart persistence. Those exact earlier
revision outcomes do not imply Create passed.

The managed artifact smoke now also injects a partial transfer, empty
download, and checksum mismatch. The downloader leaves the pre-existing
artifact unchanged, removes the partial file, and accepts a subsequent
valid checksum-verified download. This verifies the atomic downloader
boundary, not full transactional rollback of a forced reinstall.


The corrected Java 8 / Vanilla 1.12.2 Docker cell passed CI 53091794640
(5a78e1f), including the score 731 before and after container recreation,
successful process exits and the level.dat persistence check after save.

The Paper 1.20.1 build 196 / Java 17 rerun also passed CI 53091794640
(job 164404753417, 5a78e1f), including the harness's real scoreboard
mutation, graceful stop, level.dat after save and recreation checks.



### Completed Docker and kind QA

CI 53091794640 completed successfully for all six real-server Docker cells:
Vanilla 1.12.2/Java 8, Vanilla 1.20.1/Java 17, Paper 1.20.1 build 196/Java 17,
Forge 1.20.1/Java 17, NeoForge 1.21.1/Java 21, and Forge with pinned Create
6.0.8/Java 17. Each harness cell passed its install, readiness, game-state
mutation and persistence assertions.

CI 53091794660 (5a78e1f) and 53092061350 (60a980b) both passed the complete
Docker/kind/MinIO lifecycle workflow. The latter loaded its image locally into
kind, exercised MinIO seeding, PVC-backed server rollout, process restart and
Pod deletion/recreation, and observed scoreboard mcqa: 731 after rollout
and again after restart. Both uploaded QA evidence artifacts. These results
are ephemeral GitHub-hosted kind clusters, not the user's separate cluster.

No real-player login, NFS/SMB/other CSI, GPU, or user's cluster QA is claimed.
The actual user cluster was not accessed in this continuation.
