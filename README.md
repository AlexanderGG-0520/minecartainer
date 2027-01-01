# Minecartainer

**Minecraft Java Server Container Image**

![Docker Build](https://img.shields.io/github/actions/workflow/status/AlexanderGG-0520/minecartainer/publish.yml?branch=main)
[![Docker Pulls](https://img.shields.io/docker/pulls/alecjp02/minecraft-server.svg?logo=docker)](https://hub.docker.com/r/alecjp02/minecraft-server/)
<a href="https://github.com/users/alexandergg-0520/packages/container/package/minecraft-server"><img alt="GHCR Pulls" src="https://ghcr-badge.elias.eu.org/shield/alexandergg-0520/minecraft-server" height="20"></a>
[![Docker Stars](https://img.shields.io/docker/stars/alecjp02/minecraft-server.svg?logo=docker)](https://hub.docker.com/r/alecjp02/minecraft-server/)
[![GitHub Issues](https://img.shields.io/github/issues-raw/alexandergg-0520/minecartainer.svg)](https://github.com/alexandergg-0520/minecartainer/issues)
![GHCR](https://img.shields.io/badge/GHCR-ghcr.io%2Falexandergg--0520%2Fminecraft--server-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Java](https://img.shields.io/badge/java-8%20%7C%2011%20%7C%2017%20%7C%2021%20%7C%2025%20%7C%2025--gpu-orange)
![Kubernetes](https://img.shields.io/badge/kubernetes-ready-blue)

Minecartainer is a predictable, fail-fast Minecraft Java server container image for operators who want to understand and control the lifecycle of a long-lived server.

It is designed around **Kubernetes, GitOps, persistent volumes, explicit lifecycle boundaries, Minecraft-aware shutdown, and S3-compatible asset delivery**.

```bash
docker pull ghcr.io/alexandergg-0520/minecraft-server:runtime-jre21
```

Stable published image locations:

```text
GHCR:
ghcr.io/alexandergg-0520/minecraft-server

Docker Hub:
alecjp02/minecraft-server
```

The GitHub project is Minecartainer; these published image paths intentionally remain unchanged for existing deployments.

## Why does Minecartainer exist?

There are already excellent Minecraft server images. In particular, [`itzg/docker-minecraft-server`](https://github.com/itzg/docker-minecraft-server) is mature, widely used, highly configurable, and supports a very broad set of server types, configuration options, mod/plugin workflows, and modpack providers.

Minecartainer exists because a different operational priority is useful too.

A Minecraft world is long-lived state. A container or Kubernetes Pod is disposable compute. Those two facts create an uncomfortable boundary: startup automation is convenient, but an incorrect guess, implicit reinstall, destructive mirror, or badly timed shutdown can affect state that is much more valuable than the container running it.

Minecartainer therefore optimizes for these questions:

- What is the **install phase**, and what is the **runtime phase**?
- Which files were created by Minecartainer, and which files belong to the operator?
- Can a configuration mismatch be detected **before** mutating a persistent volume?
- Can a Pod be restarted without silently changing the server installation or world-generation assumptions?
- Can mods, plugins, configs, datapacks, resource packs, and worlds be delivered without baking mutable server state into an image?
- Can shutdown use Minecraft's own save/stop path instead of treating the JVM as an arbitrary process?
- When Minecartainer cannot prove that a mutation is safe, can it fail clearly instead of guessing?

The result is intentionally more explicit and conservative than a general-purpose "just configure everything for me" image.

## Minecartainer vs `itzg/docker-minecraft-server`

This is a comparison of **design emphasis**, not a claim that one project is universally better.

| Area | Minecartainer | `itzg/docker-minecraft-server` |
| --- | --- | --- |
| Primary goal | Predictable lifecycle and persistent-state safety, especially for Kubernetes/GitOps operators | Broad, mature, general-purpose Minecraft server automation |
| Typical user | Operator who wants explicit state transitions and failure boundaries | User who wants a highly configurable image with extensive automation and provider support |
| Configuration philosophy | Prefer explicit `TYPE`, `VERSION`, runtime tag, and opt-in inference | Extensive environment-variable-driven configuration and automation |
| Existing `/data` | Managed install markers and mismatch checks are used to avoid silently replacing incompatible state | Supports rich initialization and configuration workflows; behavior is optimized for broad convenience and compatibility |
| Install vs runtime | Explicitly separated; install-only workflows are first-class | Startup orchestration is feature-rich, but Minecartainer places unusually strong emphasis on the lifecycle boundary itself |
| Kubernetes | A primary design target: PVCs, readiness state, install-only jobs, graceful termination, GitOps-friendly assets | Can be deployed on Kubernetes, but is a broader Docker-first/general container solution |
| Asset delivery | Local inputs plus first-class S3-compatible workflows for server assets and world archives | Rich automated mod/plugin/modpack download workflows and many provider integrations |
| Modpacks | Conservative Modrinth `.mrpack` and CurseForge export support; generic ZIP guessing is intentionally rejected | Broader and more mature modpack/provider support |
| Destructive cleanup | Opt-in and guarded by ownership/state checks where supported | Provides extensive automated management/cleanup features; exact semantics depend on the feature being used |
| Shutdown | Explicit RCON-aware shutdown model with bounded Kubernetes termination guidance | Also has mature server lifecycle handling; Minecartainer specifically documents and models the Kubernetes grace-period boundary |
| Failure policy | Prefer a visible failure over an unsafe or ambiguous mutation | Generally prioritizes flexible automation and a large compatibility surface |

### Use `itzg/docker-minecraft-server` when

- you want the broadest mature feature set and provider ecosystem;
- you want extensive automatic configuration with minimal operational design work;
- you need a server/modpack workflow that Minecartainer does not support yet;
- Minecartainer's explicitness would add complexity without giving your deployment a meaningful safety benefit.

### Use Minecartainer when

- `/data` is a long-lived PVC or volume that must survive many container replacements;
- you want installation and runtime to be separate, inspectable phases;
- you prefer explicit configuration and fail-fast validation over implicit guessing;
- you want GitOps-friendly asset delivery without rebuilding the image for every mod/plugin/config change;
- you use S3, MinIO, or another S3-compatible object store for assets or world archives;
- you care about Kubernetes shutdown/readiness semantics and want them documented as part of the image contract.

Minecartainer is an alternative, not a drop-in philosophical replacement for itzg.

## Why these technologies and design choices?

### OCI containers / Docker images

The server runtime, Java version, system tools, and entrypoint logic should be reproducible independently of the host. Minecartainer publishes explicit Java runtime targets instead of treating the Java runtime as invisible mutable host state.

### Explicit Java runtime images

Published targets are `runtime-jre8`, `runtime-jre11`, `runtime-jre17`, `runtime-jre21`, `runtime-jre25`, and `runtime-jre25-gpu`.

Selecting Java at the image tag makes an important compatibility choice visible in Compose, Kubernetes manifests, Git history, and image digests.

### Kubernetes and persistent volumes

Kubernetes regularly replaces Pods; a Minecraft world should not be treated as replaceable with them. Minecartainer therefore assumes `/data` may outlive any individual container and makes persistent-state checks part of startup behavior.

The maintained Kubernetes examples use patterns such as single-writer PVCs, `strategy.type: Recreate`, readiness state, Secrets for RCON credentials, and explicit termination grace periods.

### Install/runtime separation and marker files

Installing or replacing a server artifact is a different operation from starting an already-installed server.

Minecartainer records managed installation state such as `/data/.server-install.json` and modpack ownership state instead of relying only on "a file exists, so it is probably correct". This lets the entrypoint detect conflicts between requested configuration and persistent state before performing unsafe replacement.

`INSTALL_ONLY=true` and the `install-only` command make the installation phase usable by itself for volume pre-warming, CI, Jobs, or other explicit initialization workflows.

### S3-compatible object storage and AWS CLI

Mods, plugins, configs, datapacks, resource packs, and world archives change on a different lifecycle from the container image. Keeping those assets outside the image avoids rebuilding an OCI image for every content change.

Using the S3 API keeps the workflow usable with AWS S3 and S3-compatible systems such as MinIO. Minecartainer uses AWS-compatible credentials and `aws-cli`, with explicit endpoint support for non-AWS object storage.

Destructive mirror behavior is opt-in because a mistyped bucket or prefix should not casually become authority over a persistent volume.

### RCON and `mcrcon`

A Minecraft server has application-level save and stop semantics. On termination, Minecartainer can use RCON to request saves and shutdown rather than assuming that delivering a Unix signal to the JVM is equivalent to a clean Minecraft stop.

This is especially important in Kubernetes, where the time spent saving is bounded by `terminationGracePeriodSeconds`.

### `tini`

`tini` is PID 1 so signals are forwarded correctly and child processes are reaped. This keeps the container's Unix process lifecycle simple while the entrypoint performs the Minecraft-aware shutdown path.

### Bash, `jq`, and filesystem-oriented tooling

Most Minecartainer lifecycle work is process orchestration, validation, downloading, hashing, file ownership, and filesystem mutation. Keeping that logic in inspectable shell modules makes the operational path easy to audit inside the image and avoids requiring a separate controller/service just to understand startup.

That choice comes with a cost: shell needs strict validation and strong regression coverage. The repository therefore keeps static checks and runtime smoke tests around lifecycle behavior.

### Optional NVIDIA/CUDA runtime

`runtime-jre25-gpu` exists for workloads that can actually use GPU/OpenCL acceleration, such as compatible C2ME configurations. GPU support is deliberately a separate runtime target so ordinary servers do not inherit GPU runtime complexity.

## How do I use Minecartainer?

The intended workflow is straightforward:

1. **Choose the Java image tag** required by your Minecraft/server/mod stack.
2. **Choose `TYPE` and `VERSION` explicitly** for a new managed install.
3. **Mount `/data` on persistent storage**. Treat that volume as server state, not disposable cache.
4. **Accept the EULA** with `EULA=true`.
5. **Set JVM memory** with `JVM_XMS` and `JVM_XMX`.
6. **Enable RCON** if you want Minecartainer's Minecraft-aware graceful shutdown path.
7. **Choose how assets arrive**: local read-only input directories, S3-compatible storage, or supported modpack installation.
8. Start with a maintained Compose/Kubernetes example and only then add advanced behavior.

For an existing `/data` volume, read the [server installation and reinstall policy](docs/server-install-reinstall-policy.md) before changing `TYPE`, `VERSION`, or reinstall behavior.

## Docker Compose quick start

A minimal Paper server looks like this:

```yaml
services:
  minecraft:
    image: ghcr.io/alexandergg-0520/minecraft-server:runtime-jre21
    pull_policy: always

    ports:
      - "127.0.0.1:25565:25565"

    volumes:
      - minecraft_data:/data

    environment:
      EULA: "true"
      TYPE: "paper"
      VERSION: "1.21.8"
      JVM_XMS: "1G"
      JVM_XMX: "2G"
      ENABLE_RCON: "true"
      RCON_PASSWORD: "local-only-change-me"

    restart: unless-stopped
    stop_grace_period: 240s

volumes:
  minecraft_data:
```

Save it as `compose.yml`, change the version/password for your deployment, and run:

```bash
docker compose up -d
docker compose logs -f minecraft
```

The maintained examples are the better starting point for real deployments:

- **[Paper Compose Quick Start](examples/docker/paper/)** — recommended plugin-server path.
- **[Fabric Compose Quick Start](examples/docker/fabric/)** — modded-server starting point.

The examples deliberately use explicit runtime tags, a persistent `/data` volume, conservative JVM defaults, and a 240-second stop grace period.

> The example binds port `25565` to `127.0.0.1`. Change the networking design deliberately if the server must be reachable from another machine or through a proxy.

## Kubernetes quick start

Start with one of these depending on what you are trying to prove:

- [Paper with a single-writer PVC](examples/kubernetes/paper-pvc/) — basic persistent server.
- [Paper with S3-compatible assets](examples/kubernetes/paper-minio-assets/) — plugins/configs outside the image.
- [Install-only Job](examples/kubernetes/install-only-job.example.yaml) — pre-warm a volume without launching runtime.
- [RCON Secret example](examples/kubernetes/rcon-secret.example.yaml) — keep shutdown credentials out of manifests.
- [All examples](examples/README.md) — Fabric, GPU, and additional patterns.

For a Deployment that mounts one world volume, prefer a **single writer** and `strategy.type: Recreate`. A rolling update that briefly runs two Minecraft processes against the same world is not a safe default.

For the default shutdown timings, use `terminationGracePeriodSeconds: 240` or higher when RCON shutdown is enabled. Kubernetes counts the whole termination path against that budget.

## Core capabilities

- Conservative persistent-volume handling and fail-fast validation before unsafe mutations.
- Explicit install and runtime lifecycle separation, with managed and bring-your-own server artifacts.
- Minecraft-aware graceful shutdown through RCON.
- Local and S3-compatible delivery of mods, plugins, configs, datapacks, resource packs, and world archives.
- Kubernetes and GitOps-oriented operation, including install-only volume pre-warming.
- Lifecycle hooks at controlled install/runtime boundaries.
- Environment-variable overrides for supported `server.properties` keys.
- Experimental Modrinth `.mrpack` and CurseForge export installation with ownership-aware cleanup semantics.
- Java 8, 11, 17, 21, and 25 runtime images, plus an optional GPU-enabled Java 25 image.

## Supported server types

Managed and bring-your-own workflows support Vanilla, Paper, Purpur, Fabric, Forge, NeoForge, Velocity, and existing Spigot artifacts.

The runtime also recognizes `quilt`, `mohist`, `taiyitist`, and `youer`.
Their compatibility depends on the selected server and Minecraft version, and
Minecartainer does not apply its `server.properties` overrides to these types.

Prefer explicit `TYPE` and `VERSION`. `TYPE=auto` is mainly for existing state that Minecartainer can identify safely; supported modpack flows can also opt into metadata-based inference.

See [server installation and reinstall policy](docs/server-install-reinstall-policy.md) for artifact rules and safeguards.

## Supported Java runtimes

Published runtime targets are:

- `runtime-jre8`
- `runtime-jre11`
- `runtime-jre17`
- `runtime-jre21`
- `runtime-jre25`
- `runtime-jre25-gpu`

Select the Java version required by the server software and mods. GPU support is workload- and host-runtime-specific.

For direct-JAR servers, JVM options come from `JVM_ARGS_FILE` (default
`/data/jvm.args`). Java 8 reads this file using launcher-style argument syntax:
whitespace separates arguments, quotes preserve spaces, and `#` starts a
comment outside quotes. Backslash escapes inside quotes and quoted line
continuations are supported. The file is not executed as shell code. Java 11
and later continue to use the Java launcher's native argument-file handling.
Forge and NeoForge launch through their installed `run.sh` and retain their
own JVM argument handling. An existing `jvm.args` is preserved unless a
managed `JVM_*` setting is explicitly exported, as in the existing install
behavior.

Do not place secrets in `JAVA_TOOL_OPTIONS`: Java itself may print its contents
to stderr when starting, even though Minecartainer does not log the value.

## Safety model

Minecartainer treats persistent state as more valuable than startup convenience.

The main rules are:

- Existing worlds and persistent volumes are not assumed to be disposable.
- Managed server artifacts carry install metadata so incompatible requests can be rejected before replacement.
- Operator-owned files are not silently claimed simply because Minecartainer can see them.
- Destructive S3 mirroring and managed cleanup are opt-in and guarded by preconditions.
- Modpack world seeding is separate from ordinary modpack file ownership.
- Generic direct ZIP packs are intentionally not guessed or extracted as a convenience feature.
- Readiness is only published after the runtime survives its startup boundary.
- Graceful shutdown uses Minecraft-aware RCON commands when enabled.

These checks reduce risk; they do not replace backups. A PVC, Docker volume, or S3 sync source is not automatically a backup strategy.
World-reset backups are published without overwriting an existing backup name.
The backup filesystem must support hard links; a collision or publication
failure stops the reset before the world is deleted.

## CI and smoke coverage

CI is split by responsibility:

- **Lint and Static Smoke** checks shell syntax and ShellCheck findings.
- **Runtime Smoke CI** builds a runtime image and exercises lifecycle regressions such as install-only behavior, RCON safety, `TYPE=auto`, bring-your-own Spigot artifacts, install marker mismatches, modpack ownership, and related failure boundaries.

The project intentionally tests failure behavior, not only successful boot paths, because rejecting an unsafe state is part of the runtime contract.

---

## Experimental Modrinth `.mrpack`

Modrinth `.mrpack` server-mode install support is being introduced in phases. `MODPACK_URL`
accepts HTTPS `.mrpack` URLs. HTTPS downloads are restricted to HTTPS redirects, use bounded
retries and timeouts, and every pack-declared file is verified with SHA-512 and SHA-1 before
installation. Local `file://` downloads remain available only when
`MODPACK_ALLOW_FILE_URL=true` is explicitly set and are intended for tests and local fixtures.

Server-side filtering follows the `.mrpack` `files[].env.server` metadata. Files where
`env.server` is missing or `required` are eligible for installation. Files marked
`env.server=unsupported` remain excluded from the server. Files marked `env.server=optional` are
skipped by default and are included when `MODPACK_INCLUDE_OPTIONAL=true`. The selected optional-file
policy is recorded in `.modpack-install.json`, so changing it cannot incorrectly reuse a marker from a
previous install policy.

Before installing pack files, Minecartainer validates recognized `.mrpack` dependencies. A declared
`minecraft` dependency must match the configured or installed Minecraft version. Recognized loader
dependencies (`fabric-loader`, `quilt-loader`, `forge`, and `neoforge`) must match the server `TYPE`;
resolved Fabric, Forge, and NeoForge loader versions are also checked exactly when the server install
marker provides them. If an exact loader version is unavailable, such as the current Quilt marker
case, Minecartainer validates the loader type and emits a warning. Unknown future dependency IDs are
also surfaced as warnings rather than rejected so newer Modrinth dependency keys remain forward-compatible.

Runtime inference is available as an explicit opt-in. With `MODPACK_INFER_RUNTIME=true`, Minecartainer
prefetches and validates the `.mrpack` before server artifact installation. `VERSION=auto` (or an empty
`VERSION`) is resolved from `dependencies.minecraft`; `TYPE=auto` is resolved from a recognized loader
dependency for a fresh data directory. Fabric, Forge, and NeoForge loader versions are pinned to the
pack dependency when the corresponding loader-version variable was not explicitly configured. Existing
managed server state remains authoritative: an active `.server-install.json` supplies the version and
its type must agree with the pack. Explicit `TYPE`, `VERSION`, or exact loader pins are never silently
overwritten; conflicts fail before server installation. Existing unmarked server artifacts require an
explicit `VERSION` rather than guessing. The prefetched archive is reused for the later modpack install,
so inference does not download the same pack twice.

Server installs also support the `.mrpack` `overrides/` and `server-overrides/` layers. Minecartainer
applies `overrides/` first and `server-overrides/` second, matching Modrinth's server-layer semantics.
Existing operator-owned targets are not overwritten. A previously seeded override remains managed only
while its current SHA-512 still matches the marker; if an operator edits it, later installs preserve the
operator's version instead of taking ownership again. `client-overrides/` is intentionally ignored by
server installs.

Normal override ownership retains the conservative modpack allowlist and safety checks. World data is
not admitted into the normal managed-content path; `server.properties`, `eula.txt`, `ops.json`,
`whitelist.json`, duplicate layer entries, indexed-file collisions, traversal paths, and
symlink-resolved targets outside the configured `DATA_DIR` are also rejected.

`MODPACK_REMOVE_EXTRA=true` is supported for upgrades only after an existing `.modpack-install.json`
marker has established ownership. Cleanup is marker-backed rather than directory-wide: only stale files
that Minecartainer previously managed and whose current SHA-512 still matches the recorded value are
deleted. Operator-modified, symlink-replaced, skipped/user-owned, unmanaged, and currently declared pack
paths are preserved. When removal is disabled, unchanged stale ownership is retained in the marker so a
later opt-in cleanup can still prove ownership safely.

Pack-provided world seeding is a separate explicit path. Set `MODPACK_INSTALL_WORLD=true` to seed a fresh
configured world from `overrides/<level-name>/`; Modrinth also reads
`server-overrides/<level-name>/` afterward, so the server-specific layer wins on collisions. The staged
world must contain a non-empty top-level `level.dat`. Minecartainer only activates the seed when the
configured world target is still empty. An existing world containing `level.dat` is preserved without
modification, while a non-empty world directory without `level.dat` is rejected rather than guessed or
replaced. The world is recorded with `ownership: "seed-only"` and never enters normal modpack hash
ownership, replacement, retained ownership, or `MODPACK_REMOVE_EXTRA` deletion. S3 world installation
and modpack world seeding are mutually exclusive; configure only one world source.

## Experimental CurseForge modpacks

Standard CurseForge Minecraft export ZIPs are supported in server install mode when
`MODPACK_FORMAT=curseforge` is set explicitly. Generic `.zip` URLs are intentionally not guessed by
`MODPACK_FORMAT=auto`; this keeps CurseForge's manifest semantics separate from unsafe generic ZIP
extraction. Set `MODPACK_URL` to the exported pack ZIP and provide `CURSEFORGE_API_KEY`. Explicit
`TYPE` and `VERSION` remain the conservative default, or enable `MODPACK_INFER_RUNTIME=true` to resolve
them from the pack manifest.

Minecartainer validates the export's `manifest.json`, Minecraft version, and exactly one recognized
primary Fabric, Forge, NeoForge, or Quilt loader before resolving manifest files. Each selected
`projectID`/`fileID` pair is resolved through the CurseForge API, installed as `mods/<fileName>`, and
verified against the API-provided SHA-1. Minecartainer then computes SHA-512 locally and records both
hashes plus the CurseForge project/file IDs in `.modpack-install.json` for ownership tracking.

With `MODPACK_INFER_RUNTIME=true`, Minecartainer prefetches and validates the CurseForge export before
server artifact installation. `VERSION=auto` or an empty `VERSION` is resolved from
`manifest.json`'s Minecraft version, while a fresh `TYPE=auto` is resolved from the single primary
Fabric, Forge, NeoForge, or Quilt loader. Exact Fabric, Forge, and NeoForge loader versions are pinned
when their selector is unset. Existing managed server state remains authoritative, explicit values are
never silently overwritten, and manifest conflicts fail before server installation. An unmarked
existing server artifact blocks VERSION inference rather than being guessed. The exact prefetched ZIP
used for inference is reused by the later modpack installer, preventing a second download and ensuring
installation uses the same bytes whose runtime metadata was trusted.

The CurseForge API key is sent only to the fixed `https://api.curseforge.com` origin. API requests do
not follow redirects, and the API key is never forwarded to file/CDN download hosts. If CurseForge does
not provide an approved HTTPS download URL for a manifest file, installation fails before that file can
be seeded. Manifest entries with `required=false` are skipped by default and are included only when
`MODPACK_INCLUDE_OPTIONAL=true`.

The standard CurseForge `overrides/` directory uses the same seed-only/operator-ownership machinery and
shared path policy as `.mrpack`: operator edits are preserved and missing previously seeded overrides
are reconciled. World/save data remains blocked from normal override ownership; with
`MODPACK_INSTALL_WORLD=true`, only the configured `overrides/<level-name>/` subtree is handled by the
separate one-time world seed path described above. Server-control files, runtime artifacts, hidden state,
traversal paths, and canonical symlink escapes outside `DATA_DIR` remain blocked.

`MODPACK_REMOVE_EXTRA=true` is supported for CurseForge upgrades only after an existing CurseForge-format
`.modpack-install.json` marker has established ownership. Cleanup is marker-backed rather than
directory-wide: only stale files or seeded overrides that Minecartainer previously managed and whose
current SHA-512 still matches the recorded value are deleted. Operator-modified, symlink-replaced,
skipped/user-owned, unmanaged, and currently declared pack paths are preserved. When cleanup is disabled,
unchanged stale ownership is retained in `retainedManaged`, so a later opt-in cleanup can still prove
ownership safely. Cleanup never inherits deletion authority from a Modrinth or other-format marker;
format switches with cleanup disabled start a fresh CurseForge cleanup baseline.

Generic direct-zip packs are still not supported.

---

## Kubernetes shutdown recommendations

For reliable shutdown behavior (including Citizens save), we recommend:

- Set `terminationGracePeriodSeconds` to **240s or higher** for the default timings.
- Set `ENABLE_RCON=true` and provide a non-default `RCON_PASSWORD` so shutdown commands can run.

`ENABLE_RCON` defaults to `false`. The image refuses an empty RCON password and also refuses
`RCON_PASSWORD=changeme`.

Shutdown timing values are validated during preflight. `STOP_SERVER_ANNOUNCE_DELAY`,
`SHUTDOWN_SAVE_WAIT_SECONDS`, `RCON_RETRY_DELAY`, `SHUTDOWN_WAIT_TIMEOUT`,
`SHUTDOWN_TERM_WAIT`, `RCON_STOP_LOCK_WAIT_TIMEOUT`, and `READY_DELAY` are non-negative integer
seconds. `RCON_RETRIES` and `RCON_TIMEOUT` are positive integers (`RCON_TIMEOUT` is in seconds).
Invalid, fractional, negative, whitespace-padded, or suffixed values fail before installation or
Minecraft startup. Values greater than `2147483647` are also rejected.

The modeled bounded default shutdown path is 219 seconds:
`max(RCON_STOP_LOCK_WAIT_TIMEOUT, announcement + 4 * command_retry_budget + SHUTDOWN_SAVE_WAIT_SECONDS) + SHUTDOWN_WAIT_TIMEOUT + SHUTDOWN_TERM_WAIT`, where
`command_retry_budget = RCON_RETRIES * RCON_TIMEOUT + (RCON_RETRIES - 1) * RCON_RETRY_DELAY`.
The four command budgets cover Citizens save, flush, fallback save, and stop; the announcement adds
two command budgets only when enabled because its `say` fallback may run. Maintained examples use 240
seconds, providing a 21-second shell/process-transition safety margin. Successful shutdowns normally
finish much sooner. Recalculate the formula and increase the grace period when overriding any retry,
timeout, announcement, save-wait, process-wait, or TERM-wait value.

Kubernetes counts `preStop` time against `terminationGracePeriodSeconds`. The maintained examples do
not run `rcon-stop` in `preStop`: `tini` forwards TERM to the entrypoint, whose TERM trap performs the
single Minecraft-aware shutdown sequence and shares its RCON lock. Docker's default stop timeout can be
too short for this path; use `docker stop --time 240` or a Compose `stop_grace_period: 240s` for defaults.
SIGKILL or host failure can still interrupt saving.

Minimal Kubernetes pattern:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: minecraft-rcon
type: Opaque
stringData:
  password: replace-with-a-strong-password
---
containers:
  - name: minecraft
    env:
      - name: ENABLE_RCON
        value: "true"
      - name: RCON_PASSWORD
        valueFrom:
          secretKeyRef:
            name: minecraft-rcon
            key: password
    startupProbe:
      exec:
        command: ["/usr/local/bin/minecraft-status-probe"]
      periodSeconds: 10
      timeoutSeconds: 3
      failureThreshold: 720
    readinessProbe:
      exec:
        command: ["bash", "-c", "test -f /data/.ready && /usr/local/bin/minecraft-status-probe"]
      periodSeconds: 10
      timeoutSeconds: 3
      failureThreshold: 3
    livenessProbe:
      exec:
        command: ["/usr/local/bin/minecraft-process-probe"]
      periodSeconds: 30
      timeoutSeconds: 3
      failureThreshold: 3
    volumeMounts:
      - name: data
        mountPath: /data
terminationGracePeriodSeconds: 240
```

The `.ready` file is created only after the runtime survives `READY_DELAY` and
answers a Minecraft Server List Ping on `READINESS_HOST` and
`READINESS_PORT` (defaulting to `SERVER_PORT`, then the persisted `server-port`,
then `25565`). The host defaults to `SERVER_IP` or the persisted `server-ip`,
then `127.0.0.1`. A slow modded server remains alive and NotReady while it
loads; it is not failed merely for
exceeding `READY_DELAY`. `READINESS_PING_TIMEOUT` controls each ping timeout
(default 2 seconds), and `READINESS_POLL_INTERVAL` controls retries (default 1
second). If status ping is disabled or filtered, readiness stays false. The
ping verifies the server status protocol, not successful player login. Keep
world data on a single-writer PVC and prefer `strategy.type: Recreate` for
Deployments that mount the same world volume.

Kubernetes examples allow up to two hours for the server process to launch in
`startupProbe`, require both the marker and a fresh status response in
`readinessProbe`, and use a process liveness probe that avoids restarting a
healthy but still-loading server. A server with status ping disabled remains
alive but NotReady. The image probes use no RCON credentials.

## Startup RCON commands

Set `RCON_CMDS_STARTUP` to a newline-separated command list to run after the
Minecraft process has survived `READY_DELAY` and before Minecartainer creates
`/data/.ready`. Every command uses the normal RCON host, credentials, timeout,
and retry policy. Blank lines are ignored and commands execute in declaration
order.

`ENABLE_RCON=true` and a non-default `RCON_PASSWORD` are required.
`TYPE=velocity` is rejected because Velocity does not expose Minecraft RCON.
If any startup command fails after its configured retries, Minecartainer removes
any readiness marker, requests the normal RCON shutdown, falls back to `TERM`
when needed, and exits unsuccessfully.

```yaml
environment:
  ENABLE_RCON: "true"
  RCON_PASSWORD: "replace-with-a-secret"
  RCON_CMDS_STARTUP: |-
    gamerule doFireTick false
    pregen start 2000
```

## Startup hooks

You can run custom scripts at controlled lifecycle points.

Environment variables:

- `HOOKS_ENABLED` (`false` by default)
- `HOOKS_DIR` (`/hooks` by default)
- `HOOKS_STRICT` (`true` by default; if false, failed hooks only log warnings)
- `HOOKS_TIMEOUT_SEC` (`0` by default; if > 0, each hook is terminated after timeout)

Supported hook phases (directory names under `HOOKS_DIR`):

- `pre-install.d` — before install phase starts
- `post-install.d` — after install phase completes
- `pre-runtime.d` — right before launching the server runtime

Only executable files are run.

## Install-only mode

If you only want to execute the install phase and then stop (for pre-warming volumes or CI checks), set:

- `INSTALL_ONLY=true`

Behavior:

- Runs normal preflight + install
- Skips runtime server launch
- Exits with code `0` when install succeeds

You can also run `entrypoint.sh install-only` explicitly.

## Server type and flavor notes

Prefer explicit `TYPE` and `VERSION` for normal installs. `TYPE=auto` is intended primarily for
existing `/data` volumes: it uses `/data/.server-install.json` when a managed install marker and its
artifact are present. Without a usable marker, it checks for `velocity.jar`,
`fabric-server-launch.jar`, Forge/NeoForge `run.sh`, then `server.jar`, and falls back to `vanilla`
when no known artifact is present.

For Modrinth `.mrpack` and explicitly selected CurseForge installs, `MODPACK_INFER_RUNTIME=true` adds
opt-in pack-metadata-based inference. It can fill `VERSION=auto`/empty `VERSION` and infer a fresh
`TYPE=auto` from the pack's recognized loader metadata, while preserving existing managed state and
failing on conflicts. Generic `.zip` files are never auto-classified as CurseForge; set
`MODPACK_FORMAT=curseforge` explicitly. Outside these opt-in paths, set `VERSION` explicitly for install
and install-only workflows. The runtime fails fast when it cannot safely match the requested server
artifact to the requested `TYPE` and `VERSION`.

Managed install artifact expectations:

- `vanilla`, `paper`, and `purpur` use `/data/server.jar`.
- `fabric` uses `/data/fabric-server-launch.jar`.
- `forge` and `neoforge` install and run through `/data/run.sh`.
- NeoForge defaults to the highest stable build matching the requested Minecraft release, or the highest beta when no stable build exists. Pin `NEOFORGE_VERSION` for repeatable installs; an unknown release fails rather than selecting another Minecraft version.
- `velocity` uses `/data/velocity.jar` and does not use `server.properties`.

`TYPE=spigot` can run an existing `/data/server.jar`, but the entrypoint does not currently provide a
managed Spigot installer. It fails fast if `TYPE=spigot` is selected without an existing artifact.

The installer writes `/data/.server-install.json` for managed artifacts. If an existing artifact has a
marker for a different `TYPE`, `VERSION`, or artifact name, the entrypoint refuses to replace it
automatically. Existing artifacts without a marker are left in place with a warning, so verify legacy
volumes before changing `TYPE` or `VERSION`. See the
[server reinstall policy](docs/server-install-reinstall-policy.md) for `FORCE_REINSTALL=true` behavior.

## `server.properties` environment overrides

When `APPLY_SERVER_PROPERTIES_DIFF=true` (the default), known `server.properties` keys can be set with
environment variables by uppercasing the key and replacing `-` and `.` with `_`.

Examples:

- `online-mode` -> `ONLINE_MODE`
- `enforce-secure-profile` -> `ENFORCE_SECURE_PROFILE`
- `server-port` -> `SERVER_PORT`
- `query.port` -> `QUERY_PORT`
- `rcon.port` -> `RCON_PORT`
- `require-resource-pack` -> `REQUIRE_RESOURCE_PACK`
- `resource-pack` -> `RESOURCE_PACK`
- `view-distance` -> `VIEW_DISTANCE`
- `simulation-distance` -> `SIMULATION_DISTANCE`

For server resource packs, `RESOURCE_PACK` must be a client-accessible `http://` or `https://`
URL. S3 sync paths such as `s3/bucket/resourcepacks` are internal asset sources and are not
valid `resource-pack` values for Minecraft clients.

The image can also generate `resource-pack` from resourcepack object-storage settings when
`RESOURCEPACKS_AUTO_SET_RESOURCE_PACK=true` and `RESOURCE_PACK` is not explicitly set. Use
`RESOURCEPACKS_PUBLIC_BASE_URL` as the public HTTP/HTTPS URL for the bucket root, not for the
resourcepack prefix itself. The entrypoint appends `RESOURCEPACKS_S3_PREFIX` and
`RESOURCEPACKS_FILE` to that base URL.

Example:

```yaml
env:
  - name: APPLY_SERVER_PROPERTIES_DIFF
    value: "true"
  - name: RESOURCEPACKS_AUTO_SET_RESOURCE_PACK
    value: "true"
  - name: RESOURCEPACKS_PUBLIC_BASE_URL
    value: "https://assets.example.com"
  - name: RESOURCEPACKS_S3_PREFIX
    value: "fabric/prison/resourcepacks"
  - name: RESOURCEPACKS_FILE
    value: "pack.zip"
  - name: REQUIRE_RESOURCE_PACK
    value: "true"
  - name: RESOURCE_PACK_PROMPT
    value: "Please accept the server resource pack."
```

This generates:

```properties
resource-pack=https://assets.example.com/fabric/prison/resourcepacks/pack.zip
```

Only environment variables that are explicitly set are applied. If a variable is set to an empty
string, the corresponding line is written as `key=`. Existing keys are replaced, missing keys are
appended, and comments or unrelated keys are preserved where possible.

Minecraft versions differ in which `server.properties` keys they support. This image keeps mappings for
both old and new keys; unsupported keys are not added unless you explicitly set the matching
environment variable.

## UUID cache safety notes

`OPS_USERS` and `WHITELIST_USERS` accept comma-separated Minecraft player names and use
`/data/uuid_cache.json` to cache Mojang UUID lookups.
The cache must be a JSON object. If the file is corrupted or contains another JSON type, startup fails
fast with the cache path and does not print the file contents. Fix the JSON manually or remove the cache
file to let it be regenerated; the entrypoint does not auto-repair it.

## S3 sync safety notes

The image uses `aws-cli` for S3-backed mods, plugins, configs, datapacks, resourcepacks, and world
archives. S3-compatible endpoints are supported with `S3_ENDPOINT_URL` or the legacy-compatible
`S3_ENDPOINT`; when either is set, the entrypoint passes `--endpoint-url` to AWS CLI calls.

Credential variables are AWS-compatible. Set `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` directly
when possible. Existing project-specific variables are still accepted: `S3_ACCESS_KEY_ID` or
`S3_ACCESS_KEY` map to `AWS_ACCESS_KEY_ID`, and `S3_SECRET_ACCESS_KEY` or `S3_SECRET_KEY` map to
`AWS_SECRET_ACCESS_KEY` inside the runtime process. `AWS_REGION`, `AWS_DEFAULT_REGION`, or `S3_REGION`
can set the region; otherwise the image defaults to `us-east-1` for S3-compatible storage. Secrets are
not logged.

Resourcepacks synced from S3-compatible storage are stored as local files for operator-managed distribution
workflows. Minecraft clients are not served files from `/data/resourcepacks` automatically; set
`RESOURCE_PACK` to the HTTP/HTTPS URL that clients can fetch. The install phase does not activate
resourcepacks into `/data/resourcepacks`; local sync is retained for object validation, optional local
inspection, and future local serving workflows.

If your object-storage bucket is exposed through cloudflared, nginx, Kubernetes Ingress, or a CDN, set
`RESOURCEPACKS_PUBLIC_BASE_URL` to that public bucket-root URL. Do not set `resource-pack` to
internal values such as `s3://...`, `s3/...`, `/resourcepacks/...`, `/data/resourcepacks/...`, or an
internal-only object-storage endpoint.

For asset syncs, `*_REMOVE_EXTRA=false` is the safer default. Enabling `*_REMOVE_EXTRA=true` treats the
selected remote S3 prefix as authoritative: local files that are not present under that prefix may
be removed. Before running a remove sync, the entrypoint lists the remote source and fails fast if it is
empty, which helps catch bucket or prefix mistakes before local content is pruned.

Keep S3 prefixes stable for a given world. Before enabling remove-extra, verify the bucket and prefix
contain the expected files and do not commit S3 credentials or other secrets. `*_SYNC_ONCE=true` skips a
sync when the local target already has content and remove-extra is not enabled; enabling remove-extra
always performs the sync safety check and mirror operation.

### Datapack source policy

Datapacks may come from the local datapack input directory (`INPUT_DATAPACKS_DIR`, default
`/datapacks`) or from `DATAPACKS_S3_BUCKET` plus `DATAPACKS_S3_PREFIX`, but not both at once. The image
stages S3 datapacks before touching `<world>/datapacks`. If both prepared sources contain files, startup
fails before changing the world destination; configure only one source. Empty directories do not count
as populated, and existing files in the world datapack directory are destination state, not an input.

To use local input, mount or provide files under the local datapack input directory. To use S3 input,
set the bucket and prefix and leave the local input empty. Before changing either source, back up and
verify the world: a world directory or named volume is not a backup.

### Config templates

Set `CONFIG_TEMPLATES_ENABLED=true` to render a dedicated read-only template directory
into `/data/config`. The default source is `CONFIG_TEMPLATES_DIR=/config-templates`;
it is deliberately separate from `INPUT_CONFIG_DIR` and the active config directory.
Minecartainer never scans or substitutes arbitrary files under `/data`.

Only exact `${CFG_NAME}` placeholders are rendered. Values come from `CFG_NAME`,
or from the readable regular file in `CFG_NAME_FILE` (which takes precedence). A missing
value, a symbolic link in the template directory, or a source overlapping `/data/config`
fails before a rendered config is written. Other `${...}` expressions remain untouched.

Rendered files are prepared privately. Existing regular files are preserved by default;
set `CONFIG_TEMPLATES_REPLACE=true` only when the corresponding template is intentionally
authoritative. Replacement is atomic per file and never removes unrelated config files.

```yaml
volumeMounts:
  - name: config-templates
    mountPath: /config-templates
    readOnly: true
  - name: database-password
    mountPath: /run/secrets/database
    readOnly: true
env:
  - name: CONFIG_TEMPLATES_ENABLED
    value: "true"
  - name: CFG_DB_HOST
    value: db.internal
  - name: CFG_DB_PASSWORD_FILE
    value: /run/secrets/database/password
```

Use a Secret volume for passwords rather than committing their values to a GitOps repository. A normal Secret volume mounts a directory, so point `CFG_DB_PASSWORD_FILE` at the key file within it, as shown.

### Local content input directories

Local activation reads these directories by default: `INPUT_MODS_DIR=/mods`,
`INPUT_PLUGINS_DIR=/plugins`, `INPUT_CONFIG_DIR=/config`,
`INPUT_DATAPACKS_DIR=/datapacks`, and `INPUT_RESOURCEPACKS_DIR=/resourcepacks`.
Set an `INPUT_*_DIR` value to use that exact local source instead; it controls activation as well as
S3 staging. For mods, plugins, config, and datapacks, an explicitly configured activation path must
exist and be a readable directory. An empty configured directory is a valid source and does not fall
back to the image default or remove the active destination.

An activated input source must not overlap its active destination under `/data`; a source equal to its
destination is treated as already active and is left untouched. Quote paths containing spaces in Compose
or YAML, for example:

```yaml
volumes:
  - "./server inputs/mods:/custom mods:ro"
environment:
  INPUT_MODS_DIR: "/custom mods"
```

Datapacks retain the separate local-versus-S3 exclusivity rule above. The other content types preserve
their existing S3 ordering and source behavior.

## Documentation

Start with:

1. **This README** — why Minecartainer exists, whether it fits your deployment, and the basic workflow.
2. **[Examples](examples/README.md)** — runnable Docker Compose and Kubernetes manifests.
3. **[Documentation index](docs/index.md)** — lifecycle philosophy and deeper operational notes.
4. **[Server reinstall policy](docs/server-install-reinstall-policy.md)** — read before changing server identity on an existing volume.
5. **[Wiki](https://github.com/AlexanderGG-0520/minecartainer/wiki)** — additional operational guidance.

The lifecycle documentation is recommended reading before changing install- or runtime-scoped settings because some variables intentionally apply to only one phase.

## Repository rename

This project was previously hosted at `AlexanderGG-0520/minecraft-server`.

The GitHub repository is now `AlexanderGG-0520/minecartainer`. GitHub redirects the old repository URL to the new location.

The published container image paths have not changed:

- `ghcr.io/alexandergg-0520/minecraft-server`
- `alecjp02/minecraft-server`

Existing Docker Compose files, Kubernetes manifests, image tags, and digest-pinned deployments remain compatible.

## Credits

This project is inspired by existing Minecraft server images, especially [`itzg/docker-minecraft-server`](https://github.com/itzg/docker-minecraft-server), and the broader container ecosystem.

Minecartainer deliberately explores a narrower design space: explicit lifecycle boundaries, Kubernetes-oriented behavior, conservative persistent storage, predictable failures, and S3-compatible asset workflows.

It is not intended to erase or diminish the work of projects that made containerized Minecraft servers practical in the first place.
