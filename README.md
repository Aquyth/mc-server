# Containerized Minecraft Server — CI/CD

A containerized Paper Minecraft server with an end-to-end CI/CD pipeline: Jenkins
builds and security-scans the image, publishes it to a private Docker Hub registry,
and deploys it to a separate EC2 host with healthcheck-gated rollout and automatic
rollback.

> **Status:** work in progress — Phase 3 of 13 complete (entrypoint, seed
> configs and Compose wired; image rebuilt and config-validated, first run
> pending in Phase 4).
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
| CI | Jenkins (self-hosted, LTS on JDK 21) | Build → scan → smoke test → publish |
| CD | Jenkins over SSH | Pull and restart on production |
| Security | Trivy, hadolint, shellcheck | CVE scan, Dockerfile lint, shell lint |
| Host | Ubuntu Server 26.04 LTS, systemd | Runtime |
| Cloud | AWS EC2, EBS, Elastic IP, security groups | Production host |

---

## Repository layout

Present after Phase 3:

```
.
├── Dockerfile            # Java 25 base, pinned+verified Paper jar, non-root user, entrypoint (Phases 2-3)
├── docker-compose.yml    # staging wiring: LAN bind 25566, volume, 6.5G limit, healthcheck (Phase 3)
├── .gitignore            # keeps state and secrets out of Git history
├── .dockerignore         # keeps state and secrets out of the Docker build context
├── .env.example          # blank-form template for the real, gitignored .env
├── BUILD-LOG.md
├── README.md
├── config/seed/
│   ├── eula.txt          # Mojang EULA accepted (seed, copied on first run)
│   └── server.properties # tuned seed: view 12, sim 10, RCON on, whitelist off
├── scripts/
│   ├── entrypoint.sh     # copy-if-missing seeding, RCON injection, exec java (5G + Aikar flags)
│   └── healthcheck.sh    # ready = "Done (" in Paper's log
└── deploy/               # (empty until Phase 8) cloud-init for the EC2 host
```

Built artifact: `mc-paper:26.3-273-local` — 602 MB, image `173f14f9f6fc`
after the Phase 3 rebuild. Jar SHA-256 verified inside the image; runs as
UID 1000 (`minecraft`). Entrypoint and Compose are wired and validated —
the first actual run is Phase 4.

Added by later phases:

```
└── Jenkinsfile           # Phase 7
```

Code and state are deliberately separate. The repository never contains a world,
logs, backups, or credentials. `.gitignore` and `.dockerignore` are separate
fences for separate doors: the first guards Git history, the second guards the
build context Docker ships to the daemon before reading the Dockerfile.

---

## Quick start

_TBD — Phase 4 in progress._ Clone the repository, copy `.env.example` to
`.env` and fill in your own values (`IMAGE`, `RCON_PASSWORD`, and
`JAVA_EXTRA_OPTS` — the home-network IPv6 flag `-Djava.net.preferIPv6Addresses=true`
on the ThinkPad, empty on AWS), then `docker compose up -d`.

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
- **Not yet run.** The entrypoint, seed configs and Compose file are wired,
  rebuilt (`173f14f9f6fc`) and config-validated, but the container has not been
  started yet — first run and persistence proof are Phase 4.
- **Healthcheck is v1.** Readiness is inferred from Paper's `Done (` log line,
  which proves the world loaded this run. It does not query the live server;
  an RCON-based check is future work.

---

## Build log

The reasoning, the failures, and the fixes: [BUILD-LOG.md](BUILD-LOG.md).
