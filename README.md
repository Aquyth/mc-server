# Containerized Minecraft Server — CI/CD

A containerized Paper Minecraft server with an end-to-end CI/CD pipeline: Jenkins
builds and security-scans the image, publishes it to a private Docker Hub registry,
and deploys it to a separate EC2 host with healthcheck-gated rollout and automatic
rollback.

> **Status:** ✅ Complete. A GitHub push self-triggers Jenkins (Poll SCM),
> which lints, builds, scans, smoke-tests, pushes a SHA-tagged image to
> private Docker Hub, then SSHes to EC2 (ap-south-1), swaps the tag, and
> verifies the container healthy — build #32 green end-to-end including
> Deploy (24s); full pipeline ~4m30s, Scan-dominated. Production was then
> played on, evidence filed (`docs/screenshots/`), and the instance
> terminated with all AWS resources released and verified $0 accruing.
> Rollback is implemented and manually rehearsed; the live drill was
> deliberately skipped (see Known limitations).
> Sections marked _TBD_ are filled in as the project
> reaches them. See [BUILD-LOG.md](BUILD-LOG.md) for the decision trail and
> the mistakes.
>
> **Source:** <https://github.com/aquyth/mc-server> — public,
> first commit `206c93e`.

---

## Architecture

```mermaid
flowchart LR
  GH[GitHub] -->|pollSCM| J[Jenkins<br/>ThinkPad]
  J -->|docker build| IMG[Image]
  IMG -->|Trivy scan| T{Scan}
  T -->|pass| SM[Smoke test<br/>local :25566]
  SM -->|pass| DH[Docker Hub<br/>private]
  DH -->|pull| EC2[EC2 production<br/>m7i-flex.large]
  J -->|SSH deploy| EC2
  EC2 -->|healthcheck fails| J
  J -->|rollback to previous tag| EC2
```

Two environments, one artifact:

| Environment | Host | Lifetime | Purpose |
|---|---|---|---|
| **Staging** | ThinkPad (home Ubuntu server) | permanent | Runs the exact image before promotion |
| **Production** | AWS EC2, ap-south-1 | ~1–2 days | Public gameplay demo, then terminated |

The image is built once and promoted. It is never rebuilt on the production host.

---

## Stack

| Layer | Tool | Role |
|---|---|---|
| Server | Paper 26.3 **build 273** (pinned, SHA-256 verified), Java 25 | Minecraft server software. The container pins 273 fresh at project start; the pre-existing native server on build 205 is untouched and out of scope. |
| Packaging | Docker, single-stage image, non-root user, pinned + checksum-verified jar | Immutable artifact |
| Registry | Docker Hub (private) | Artifact storage between build and deploy |
| CI | Jenkins (self-hosted, LTS on JDK 21), derivative image with Docker CLI | Build → scan → smoke test → publish. Controller at `192.168.0.50:8080` (LAN only), poll-SCM, Docker Hub credential stored in Jenkins |
| CD | Jenkins over SSH | Pull and restart on production |
| Security | Trivy, hadolint, shellcheck | CVE scan, Dockerfile lint, shell lint |
| Host | Ubuntu Server 26.04 LTS, systemd | Runtime |
| Cloud | AWS EC2, EBS, Elastic IP, security groups | Production host |

---

## Repository layout

Present after Phase 6:

```
.
├── Dockerfile            # Java 25 base, pinned+verified Paper jar at /opt, non-root user, entrypoint (Phases 2-4)
├── docker-compose.yml    # staging wiring: LAN bind 25566, volume, 6.5G limit, healthcheck (Phase 3)
├── Jenkinsfile           # full pipeline: checkout → lint → build → scan → smoke → push (Phase 7)
├── .hadolint.yaml        # single documented lint waiver (DL3008)
├── .trivyignore          # five documented accepted Paper-bundled CVEs
├── .gitignore            # keeps state and secrets out of Git history
├── .dockerignore         # keeps state and secrets out of the Docker build context
├── .env.example          # blank-form template for the real, gitignored .env
├── BUILD-LOG.md
├── README.md
├── config/seed/
│   ├── eula.txt          # Mojang EULA accepted (seed, copied on first run)
│   └── server.properties # tuned seed: view 12, sim 10, RCON on, whitelist off
├── scripts/
│   ├── entrypoint.sh     # copy-if-missing seeding, RCON injection (append-if-missing), exec java (5G + Aikar flags)
│   └── healthcheck.sh    # ready = "Done (" in Paper's log
└── deploy/
    └── jenkins/          # derivative Jenkins controller image + Compose (Phase 6)
```

Published artifact: **`aquyth/mc-paper:26.3-273`** (private Docker Hub) —
602 MB unpacked / 169 MB compressed, jar SHA-256 verified, runs as UID
1000 (`minecraft`). Proven end-to-end in Phase 4: joined, played,
advancements earned, TPS 20/20/19.9, config-edit survival and reboot
recovery demonstrated (Phase 5).

Added by later phases:

```
└── deploy/cloud-init.yaml  # Phase 8
```

Code and state are deliberately separate. The repository never contains a world,
logs, backups, or credentials. `.gitignore` and `.dockerignore` are separate
fences for separate doors: the first guards Git history, the second guards the
build context Docker ships to the daemon before reading the Dockerfile.

---

## Quick start

```bash
git clone https://github.com/aquyth/mc-server.git
cd mc-server
cp .env.example .env        # fill in IMAGE, RCON_PASSWORD, JAVA_EXTRA_OPTS
docker build -t mc-paper:26.3-273-local .
docker compose up -d
docker compose logs -f      # wait for "Done (" — then join <host>:25566
```

The published image is also pullable (private repo — login required):
`docker pull aquyth/mc-paper:26.3-273`. The Jenkins controller itself is
rebuildable from `deploy/jenkins/` (`docker compose up -d --build` there)
with its home at `/srv/jenkins/home`.

The data directory Compose mounts must exist and be writable by UID 1000
(`mkdir -p /srv/mc-docker/data-staging` + `chown`). On the ThinkPad,
`JAVA_EXTRA_OPTS` stays **empty inside Docker** — the home IPv6-preference
flag is for host Java only; the container bridge is IPv4-only, and Docker
NATs outbound traffic over the host (proven in Phase 4).

---

## Configuration

Runtime configuration lives in `.env` (never committed). See `.env.example`.

| Variable | Required | Meaning |
|---|---|---|
| `IMAGE` | yes | Full image reference to run — locally `mc-paper:26.3-273-local`, published form `docker.io/<user>/mc-paper:26.3-273-<gitsha>` |
| `RCON_PASSWORD` | yes | Paper refuses to start with RCON enabled and no password |
| `JAVA_EXTRA_OPTS` | no | Extra JVM flags. Empty on AWS; `-Djava.net.preferIPv6Addresses=true` on the home network. |

---

## Deployment

The `mc-server-ci` pipeline (Phases 6–9, complete) self-triggers on every
push via **Poll SCM** (`H/5 * * * *`) — no webhooks, Jenkins stays LAN-only.
Every image is tagged `aquyth/mc-paper:26.3-273-<gitsha7>` so any artifact
traces to exactly one commit. Stages, as built:

| Stage | Action | Gate |
|---|---|---|
| Checkout | `checkout scm` from the public repo (no credential needed) | clone failure |
| Lint | `hadolint` (one documented waiver, DL3008) + `shellcheck` on both scripts, run as tool containers over the workspace mount | any finding |
| Build | `docker build` on the host daemon via the socket, SHA-tagged | build error |
| Scan | Trivy (`HIGH,CRITICAL`, `--ignore-unfixed`, `--exit-code 1`) as a container; `apt-get upgrade -y` patches OS CVEs in-image; unused `pebble` binary removed; Paper's 5 bundled-library CVEs accepted in `.trivyignore` with rationale | unwaived fixable finding |
| Smoke | Boot the exact built image on a throwaway named volume, poll logs for `Done (` (180s budget); full 5G heap — the artifact as published must boot | no `Done (` in time |
| Push | `docker push` with the stored `dockerhub` credential (`withCredentials` + `--password-stdin`) | auth failure |
| Deploy | SSH (`sshagent` + `ec2-deploy-key`) to EC2: record current tag to `.previous-image`, `sed` the `IMAGE=` line to this build's tag, `docker compose pull && up -d` | SSH/pull failure triggers rollback |
| Verify | Poll `docker compose ps` for `(healthy)`, ≤180s | not healthy in budget → rollback |
| Rollback | Restore `.previous-image`, redeploy it, exit non-zero (server recovered, build red) | Implemented and manually rehearsed; live drill deliberately skipped — see Known limitations |

Docker-in-Docker note (the phase's recurring lesson): Jenkins runs in a
container but drives the host daemon. Bind mounts are resolved by the host
daemon (host paths required); the build context is read by the CLI inside
Jenkins (container paths required). Each stage uses the form its resolver
understands.

---

## Design decisions

| Decision | Chose | Rejected | Why |
|---|---|---|---|
| Jenkins location | ThinkPad (self-hosted) | Jenkins on EC2 | The controller must outlive the ephemeral production host, and CI must run while production is down. |
| Build machine | ThinkPad | A dedicated EC2 builder | Free, already always-on, and doubles as a genuine staging environment. |
| Registry visibility | Private Docker Hub repo | Public image | The image bundles Mojang's Paper jar; private avoids redistribution. |
| Static analysis | Trivy + hadolint + shellcheck | SonarQube | No application code to analyze; SonarQube would add ~2 GB and no signal. |
| Deploy transport | SSH + `docker compose` on the host | Remote Docker daemon over TCP | Exposing 2375/2376 is root-equivalent and actively scanned. |
| World handling | Fresh worlds everywhere | Migrating the survival world | The live world is never mounted, copied, or referenced by the container. |
| GitHub auth (ThinkPad → GitHub) | HTTPS + fine-grained PAT scoped to this repo, 90-day expiry, Contents read/write | SSH key pair | A token can be limited to one repo, given minimum permissions, set to expire, and revoked instantly. Tradeoff: it is stored like a password and must be rotated on expiry. |
| Repository creation | Empty GitHub repo (no pre-filled README) | Letting GitHub create its own first commit | Two unrelated first commits would collide on push. An empty repo simply receives the local history. |
| Push cadence | Incremental commits per phase | One big-bang push at the end | GitHub is the off-machine backup, and the commit history — fixes included — is part of the portfolio. |
| Paper pin | Build **273** pinned at project start, SHA-256 verified in the build | Inheriting the native server's build 205, or floating on latest | A fresh pin is reproducible and rollback-able without being two months stale. Floating latest would make identical Dockerfiles produce different images on different days. |
| Container UID | `minecraft` at 1000, matching the host user; base image's unused default `ubuntu` account (also 1000) removed inside the image | Picking a free UID such as 1001 | Identical UIDs mean container-written files in the bind-mounted data directory appear on the host owned by the admin user — backups and inspection stay simple. |
| Live-tuned values | `view-distance=12`, `simulation-distance=10`, 5G heap — the native server's current proven settings | Values recorded in the predecessor build log (7/6, 4G) | The machine changed after that log was written and was verified by the owner. Machine evidence supersedes stale documentation; the corrections are recorded in the build log, not silently rewritten. |
| Home-network JVM flag | `-Djava.net.preferIPv6Addresses=true` supplied via `JAVA_EXTRA_OPTS` on the ThinkPad only | Baking it into the entrypoint permanently | The flag exists because the home IPv4 path to Mojang's CDN times out (proven by `-4`/`-6` curl tests). EC2 has no such fault. Environment-specific flags belong in the environment variable, keeping one image valid on both networks. |
| Config seeding | Seed configs copied into the volume only when absent (copy-if-missing) | Regenerating/overwriting `server.properties` on every start | A generated-once volume config is the operator's live config and must survive redeploys. The seed only answers "what should *fresh* be?" — Paper's factory defaults are replaced by tested values, automatically, on staging and EC2 alike. |
| Seed whitelist | `white-list=false` in the seed | `white-list=true` as on the live server | A fresh volume with whitelist on and nobody listed locks out every smoke test. Enabling whitelist later is a volume-side change the seeding logic then respects. |
| Healthcheck (v1) | Grep Paper's log for `Done (` | Port-open probe, or RCON from day one | An open port precedes world load, so port checks can lie green. `Done (` is printed exactly when joins become possible. RCON-based readiness is a recorded v2 upgrade. |
| Staging memory | `mem_limit: 6500m` for a 5G heap | Sizing from the stale 4G figure (5500m) | Heap plus JVM non-heap overhead needs the larger ceiling. Consequence: staging and the native server cannot run simultaneously on the 8 GB ThinkPad. |
| Jar location in image | `/opt/paper.jar` (absolute path in entrypoint) | `/data/paper.jar` beside the working directory | First run crash-looped: the bind-mounted volume over `/data` shadowed the baked-in jar. `/opt` is outside every mount, so the jar is reachable on any fresh volume on any host. |
| IPv6 JVM flag | Host-only; removed from the container's `.env` | Carrying it into the container unchanged | Container Java preferred IPv6 into Docker's IPv4-only bridge → `Network is unreachable` on Paperclip's Mojang download. In-container `curl` proved the network itself healthy. Docker NATs outbound over host IPv4, mooting the home fault the flag was built for. |
| RCON password injection | Grep-check, then replace-or-append in the entrypoint | Replace-only `sed` | Paper generates `rcon.password=` (empty) *after* the entrypoint runs, so replace-only silently missed on first boot — RCON disabled. Append-if-missing makes the first boot deterministic. |
| Operator grants | `ops.json` written into the volume (UUID from the join log) | `docker compose attach` + console commands | Attach on a non-TTY container is output-only; typed commands never reach Paper. The volume is the server's memory — editing it while stopped is authoritative and restart-proof. (An accidental `Ctrl+C` in that detour produced a graceful Paper stop — all chunks saved — recorded as a finding, not a method.) |
| Registry publishing | Private `aquyth/mc-paper:26.3-273`, manually pushed in Phase 5 as the seed artifact; token via interactive `docker login` | Public image; `docker login -p <token>` in commands | Private: the image bundles Mojang's jar. Interactive login keeps the token out of shell history and process lists. Jenkins push (Phase 7) will use the stored `dockerhub` credential instead. |
| Jenkins packaging | Checked-in derivative image (`deploy/jenkins/`), home in `/srv/jenkins/home`, Docker CLI via `docker-cli`, socket `group_add` | Host apt install; hand-installing into the running container | Host Jenkins (Java 17/21) would fight host Java 25 and isn't reproducible. The derivative's home volume survived three recreations in this phase. Debian's `docker.io` ships the daemon only — the client is `docker-cli` (`dpkg -L` proved no `bin/docker`). |
| Pipeline trigger | Poll SCM `H/5 * * * *`, proven self-triggering | Manual Build Now only; webhooks | Manual builds don't demonstrate automation. Webhooks need an inbound path, which would expose Jenkins — polling costs minutes of latency, zero exposure. |
| Dockerfile lint waivers | `DL3008` waived in `.hadolint.yaml` with rationale; `DL4006` (pipefail) and `DL3066` (numeric UID) fixed in the Dockerfile | Pinning apt versions; waiving everything | Exact apt versions vanish from distro repos and break rebuilds — we pin base image, Paper SHA-256, and image tag. The other two findings were real and got real one-line fixes. |
| Vulnerability gate | Trivy HIGH/CRITICAL `--ignore-unfixed`; OS patched via `apt-get upgrade -y`; unused `pebble` deleted; Paper's 5 bundled CVEs in `.trivyignore` as documented accepted risk | Fail on all findings; no scanning | Findings decomposed by owner instead of one blanket rule: ours (patched/removed in-image) vs upstream Paper's (cannot patch; rationale + revisit trigger written down, review on next Paper bump). |
| Smoke test | Named throwaway volume (chown 1000 one-off), full 5G heap, LAN-bound spare port `:25567`, **disposable** RCON password (lives ≤3 min, throwaway world, empty whitelist) | Staging volume; downsized heap; stored secret for a 3-minute server | The scan proves the image is clean-side safe; only a boot proves it boots — as published, hence full heap. Bind-mount `/tmp` data died root-owned (the Docker-in-Docker path lesson); a named volume is daemon-private and cleanup-proof. |
| Pipeline credentials | Docker Hub PAT only as Jenkins credential `dockerhub`, injected via `withCredentials` + `--password-stdin`; **no GitHub credential** (public repo clones anonymously) | Tokens in the Jenkinsfile; `docker login -p` | Secrets exist in the pipeline scope for one stage only, never in code, history, or process lists. An unneeded credential is attack surface without benefit. |
| Production provisioning | `deploy/ec2/cloud-init.yaml` as launch user-data (Docker, `deploy` user + generated key, Compose skeleton); furnishing verified over SSH after boot | Hand-provisioned instance; AMI snapshot | The instance is rebuildable from a checked-in text file — reviewable, reproducible, and identical next time (this instance is terminated after ~2 days). Only the deploy key's *public* half enters the file. |
| Production volume | Separate 20 GiB gp3 at `/srv/minecraft`, UUID-persisted in `fstab`, `deploy`-owned | World on the boot volume | World survives instance termination; UUIDs survive device-renumbering. Volume identified by `lsblk` before formatting — the disk you format is the disk you verified. |
| Production addressing & SSH | Elastic IP associated; SG: 22 from operator IP only, 25565 public, nothing else; Jenkins targets `${EC2_HOST}` (global env var), key via `ec2-deploy-key` credential + `sshagent` | Ephemeral IP; SSH world-open; IP hard-coded in Jenkinsfile | Stop/start must not break the player address or the deploy target. The deploy key lives only on the ThinkPad and in Jenkins — never on EC2, never in the repo. |
| Rollback target storage | Previous tag recorded on EC2 (`.previous-image`) before any change | Jenkins-run-only variable | The server must remember its way back even if Jenkins dies mid-deploy. |

---

## Known limitations

- **Single production host.** No high availability, no autoscaling, no load balancing.
- **Ephemeral production — terminated.** The EC2 instance was intentionally
  short-lived (~2 days): deployed, played on, evidence captured, then
  terminated with its volume, EIP, security group and key pair deleted and
  $0 accruing verified. The deliverable is the pipeline, not uptime — the
  repo rebuilds the whole environment (`deploy/ec2/cloud-init.yaml` +
  Jenkins) in minutes.
- **Manual teardown.** Instances, volumes, and Elastic IPs are cleaned up by hand.
- **Phase numbering.** Rollback drill (planned Phase 10) skipped by decision
  — see the rollback bullet below. Evidence (planned Phase 11) was captured
  per milestone and filed incrementally in `docs/screenshots/` rather than
  collected in a separate pass. The build #32 Stage View — full train green
  including Deploy, red builds #28–#31 above it — is the centrepiece evidence.
- **Brief downtime on deploy.** A redeploy restarts the container; connected players
  are disconnected. There is no blue-green swap.
- **Jenkins holds the Docker socket.** It is root-equivalent on the build host. That
  host is a dedicated home server on a private LAN, not internet-facing.
- **GitHub token expires.** The fine-grained PAT used from the ThinkPad expires
  90 days after creation and must be regenerated and re-stored before pushes and
  Jenkins polling will work again.
- **Image is 602 MB.** The Java base dominates the size (the jar is 53 MB);
  slimming it is noted future work, out of scope here.
- **Healthcheck is v1.** Readiness is inferred from Paper's `Done (` log line,
  which proves the world loaded this run. It does not query the live server;
  an RCON-based check is future work.
- **No usable container console.** `docker compose attach` on this headless
  container is output-only — typed commands never reach Paper, and `Ctrl+C`
  there sends SIGINT (Paper treats it as a graceful stop, but it is still an
  accident waiting to happen). Administration goes through the volume files
  and RCON instead.
- **Code and docs in Git.** All Phase 2–9 code (Dockerfile fixes, entrypoint,
  Compose, `deploy/jenkins/`, `deploy/ec2/`, Jenkinsfile, lint/scan configs)
  and both documents are committed and pushed; screenshots are filed under
  `docs/screenshots/`.
- **One 5G JVM at a time.** Jenkins (~0.5G resident) + a 5G-heap server ≈
  6.3G of 7.15G usable on the ThinkPad. Pipeline runs imply staging is
  stopped; the native server and staging never run together.
- **Trivy DB re-downloads every scan.** The scanner runs `--rm`, so its
  ~1.1 GB of vulnerability/Java databases download fresh each run (~3 min).
  A persistent cache volume is the recorded improvement; correctness
  (fresh data) is unaffected.
- **Five accepted Paper CVEs.** `commons-compress`/`plexus-utils` findings
  inside Paper 273's jar are waived in `.trivyignore` with rationale —
  revisit on the next Paper build bump. Everything else gates red.
- **`docker compose down` is final.** `down` *removes* the container, so
  `restart: unless-stopped` cannot resurrect it after a reboot — `up` is
  required. Proven by a real reboot in Phase 5; the volume (world,
  configs, ops) is unaffected either way.
- **Rollback implemented, drill not performed.** The Deploy stage records
  the previous tag, verifies health, and restores the previous image on
  failure — and each remote command was rehearsed manually over SSH before
  automation. The live poison-build drill was deliberately skipped: this
  is disposable demo infrastructure with no dependent players. Recorded
  here rather than implied tested; revisit if the server ever becomes
  load-bearing (five-minute drill: one `-broken` suffix, one build, revert).
- **Jenkins over HTTP on the LAN.** The controller UI is
  `http://192.168.0.50:8080` — deliberate for a dedicated home server, and
  the "Not secure" browser warning is expected. HTTPS via reverse proxy is
  future work.

---

## Build log

The reasoning, the failures, and the fixes: [BUILD-LOG.md](BUILD-LOG.md).
