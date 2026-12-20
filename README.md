# Containerized Minecraft Server — CI/CD

A containerized Paper Minecraft server with an end-to-end CI/CD pipeline: Jenkins
builds and security-scans the image, publishes it to a private Docker Hub registry,
and deploys it to a separate EC2 host with healthcheck-gated rollout and automatic
rollback.

> **Status:** work in progress — Phases 5–6 of 13 complete (image published
> to private Docker Hub; Jenkins controller running on the ThinkPad with
> Docker-in-Jenkins verified). Phase 7 builds the pipeline stages.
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
├── Jenkinsfile           # checkout-proof scout pipeline; real stages in Phase 7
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

_TBD — Phase 7._ Planned stages:

| Stage | Action | Gate |
|---|---|---|
| Lint | `hadolint`, `shellcheck` | any finding fails the build |
| Build | `docker build` | build error |
| Scan | `trivy image` | fixable HIGH/CRITICAL CVE |
| Smoke test | run locally on `:25566`, wait for world load | not ready within timeout |
| Push | publish to private Docker Hub | auth failure |
| Deploy | SSH → `docker compose pull && up -d` | SSH/registry failure |
| Verify | poll container health | not healthy within timeout |
| Rollback | redeploy the previously recorded tag | runs on any failure above |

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

---

## Known limitations

- **Single production host.** No high availability, no autoscaling, no load balancing.
- **Ephemeral production.** The EC2 instance is intentionally short-lived to control
  cost. The deliverable is the pipeline, not uptime.
- **Manual teardown.** Instances, volumes, and Elastic IPs are cleaned up by hand.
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
- **Fixes not yet committed.** The `/opt/paper.jar` relocation, the
  entrypoint append-if-missing fix, the `.env` IPv6-flag removal, and
  `deploy/jenkins/` are proven running on the ThinkPad but land in Git
  with the Phase 7 admin round (together with these docs).
- **`docker compose down` is final.** `down` *removes* the container, so
  `restart: unless-stopped` cannot resurrect it after a reboot — `up` is
  required. Proven by a real reboot in Phase 5; the volume (world,
  configs, ops) is unaffected either way.

---

## Build log

The reasoning, the failures, and the fixes: [BUILD-LOG.md](BUILD-LOG.md).
