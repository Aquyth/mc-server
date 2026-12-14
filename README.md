# Containerized Minecraft Server — CI/CD

A containerized Paper Minecraft server with an end-to-end CI/CD pipeline: Jenkins
builds and security-scans the image, publishes it to a private Docker Hub registry,
and deploys it to a separate EC2 host with healthcheck-gated rollout and automatic
rollback.

> **Status:** work in progress — Phase 2 of 13 complete (Dockerfile builds a
> verified Paper 26.3 build 273 image; commit to GitHub pending).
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

Present after Phase 2:

```
.
├── Dockerfile            # Java 25 base, pinned+verified Paper jar, non-root user (Phase 2)
├── .gitignore            # keeps state and secrets out of Git history
├── .dockerignore         # keeps state and secrets out of the Docker build context
├── .env.example          # blank-form template for the real, gitignored .env
├── BUILD-LOG.md
├── README.md
├── config/seed/          # (empty until Phase 3) defaults copied into the data volume
├── scripts/              # (empty until Phase 3) entrypoint, healthcheck, backup
└── deploy/               # (empty until Phase 8) cloud-init for the EC2 host
```

Built artifact (Phase 2): `mc-paper:26.3-273-local` — 602 MB, jar SHA-256
verified inside the image, runs as UID 1000 (`minecraft`).

Added by later phases:

```
├── docker-compose.yml    # Phase 3
└── Jenkinsfile           # Phase 7
```

Code and state are deliberately separate. The repository never contains a world,
logs, backups, or credentials. `.gitignore` and `.dockerignore` are separate
fences for separate doors: the first guards Git history, the second guards the
build context Docker ships to the daemon before reading the Dockerfile.

---

## Quick start

_TBD — Phase 4._ Phase 1 only established the repository: clone it, copy
`.env.example` to `.env`, and fill in your own values when later phases need them.

---

## Configuration

Runtime configuration lives in `.env` (never committed). See `.env.example`.

| Variable | Required | Meaning |
|---|---|---|
| `IMAGE` | yes | Full image reference to run, e.g. `docker.io/<user>/mc-paper:26.3-205-<sha>` |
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
- **Image is 602 MB and not yet runnable.** The Java base dominates the size
  (the jar is 53 MB); slimming it is noted future work, out of scope here. Until
  Phase 3 adds an entrypoint, the image builds and verifies but does not start
  the server.

---

## Build log

The reasoning, the failures, and the fixes: [BUILD-LOG.md](BUILD-LOG.md).
