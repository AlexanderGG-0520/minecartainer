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

## Phase 1 — detailed audit in progress

Priority review continues across world recovery, archive boundaries, lifecycle,
S3 and HTTP failure handling, managed-file ownership, and runtime compatibility.
The repository-wide audit and real container/Kubernetes QA remain incomplete.

## Confirmed findings (audit incomplete)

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
  comments and continuations. A container CI regression is added but has not
  been run locally. Full Minecraft/loader compatibility remains unverified.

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
  No container or Kubernetes QA has been performed.
- Additional isolated-process tests cover server crash, SIGTERM, SIGKILL and
  restart, installation failure, install-only and repeated restart. SIGKILL
  cannot remove a marker immediately; the next preflight clears it.

### Low — missing OS release fields abort runtime detection

- Trigger: `/etc/os-release` exists but lacks `ID` or `VERSION_ID`.
- Impact: strict pipeline failure aborts startup before installation; observed
  on the CachyOS host, not established on the Debian container base image.
- Fix: read optional fields with `awk`, use `unknown` for absent values, and
  propagate actual read errors. Regression coverage includes absent fields.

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

Latest completed mandatory suite before the logical commits: 63/63 passed, no
timeouts. CI inventory has 65 tests: 63 mandatory, plus two local-JDK external
checks. Both external checks passed locally (Zulu argument comparison 8/11/17/
21/25, and Java 17 shutdown hook). ShellCheck reported no findings for the full
script set; its process has not yet returned, so completion status needs a
bounded rerun. Docker/Kubernetes QA and the complete audit are still open.

Logical commits on `quality/comprehensive-audit`:

- `83248db` — preserve existing world reset backups
- `e8b0a13` — support Java 8 launcher arguments
- `c80292d` — harden startup and shutdown lifecycle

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
