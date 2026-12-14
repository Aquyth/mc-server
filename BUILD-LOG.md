# Containerized Minecraft Server — Build Log

> Taking a working native Paper server, containerizing it, and building a real
> CI/CD pipeline around it — without ever touching the live world.

**Status:** Phase 3 of 13 complete — entrypoint, seed configs and Compose wired; first run pending (Phase 4)
**Started:** 2026-12-05
**Author:** sharm
**Repository:** https://github.com/aquyth/mc-server (public)
**First commit:** `206c93e` — *chore: repo skeleton, ignore rules, docs scaffolding*
**Companion to:** [README.md](README.md)
**Predecessor:** `THINKPAD-SERVER-PROJECT.md` — the native server this project containerizes

---

## 1. Goal

Turn the ThinkPad's working Paper 26.3 server into a container image, publish
versioned images to a private Docker Hub repository, and build a Jenkins pipeline
that builds, scans, smoke-tests, and promotes that image to a separate EC2 host
with healthcheck-gated rollout and automatic rollback.

This is a portfolio project. The deliverable is **the pipeline and the
documentation**, not uptime. The production instance is intentionally short-lived.

Constraints I set:

- The live survival world must never be mounted, copied, or referenced by the new system.
- The ThinkPad is both the CI controller and the staging environment.
- Production is one ephemeral EC2 instance (`m7i-flex.large`, ap-south-1), alive ~1–2 days.
- No Kubernetes, no Terraform, no monitoring stack. Scope stays small and explainable.

---

## 2. Final architecture

```mermaid
flowchart LR
  GH[GitHub] -->|pollSCM| J[Jenkins<br/>ThinkPad]
  J -->|docker build| IMG[Image]
  IMG -->|Trivy scan| T{Scan}
  T -->|pass| SM[Smoke test<br/>local :25566]
  SM -->|pass| DH[Docker Hub<br/>private]
  DH -->|pull| EC2[EC2 m7i-flex.large<br/>production]
  J -->|SSH deploy| EC2
  EC2 -->|healthcheck fail| J
  J -->|rollback| EC2
```

To be finalized with screenshots and measured numbers in Phase 11.

---

## 3. Glossary

Terms I actually had to learn, in my own words. Grows every phase.

| Term | What it means to me |
|---|---|
| **Image** | A read-only template — the recipe plus a frozen filesystem. Built once, never changes. |
| **Container** | A running instance of an image. Start it, stop it, delete it; the image is untouched. |
| **Registry** | A warehouse for images. Docker Hub is mine. Push to it, pull from it. |
| **Tag** | A human-readable name pointing at an image, like `26.3-205-a1b2c3d`. Can be reassigned, which is why `latest` is dangerous. |
| **Digest** | The `sha256:...` fingerprint of an exact image. Cannot be reassigned. The strictest pin. |
| **Build context** | Everything in the build directory, tarred and sent to the Docker daemon before the Dockerfile is even read. `.dockerignore` is the boundary around it. |
| **SCM** | Source Control Management — Git/GitHub. |
| **Poll SCM** | Jenkins asking GitHub every few minutes "anything new?" instead of GitHub notifying Jenkins (a webhook). Slower, but needs no inbound access. |
| **CI** | Continuous Integration — build and test automatically on every commit. |
| **CD** | Continuous Delivery/Deployment — get that tested artifact onto a server automatically. |
| **Healthcheck** | A test that answers "is it actually ready?", not just "is the port open?" Port open ≠ world loaded. |
| **Bind mount** | Mapping a host directory into a container. Host file ownership is preserved, which is why uid mismatches cause permission errors. |
| **systemd unit** | A service definition file. `minecraft.service` starts Paper, restarts it on failure, and decides whether it starts at boot. |
| **dpkg lock** | `/var/lib/dpkg/lock-frontend`. APT is single-writer; only one process may modify the package database at a time. |
| **Repository** | A folder Git tracks the history of. The visible files are the working copy; the hidden `.git/` folder behind them is the storage room holding every snapshot. |
| **Commit** | One saved snapshot in that history, with an ID like `206c93e` and a message saying what changed and why. |
| **Staging area** | The waiting area between your files and a commit — items in the cart before checkout. `git add` moves files in; `git commit` saves them permanently. |
| **Remote / `origin`** | A nickname for another copy of the repo. `origin` is the convention for the main one. Adding a remote only saves its address — it copies nothing and proves nothing. |
| **Upstream** | The pairing between a local branch and its remote partner (`main` ↔ `origin/main`), set once with `git push -u`. |
| **`.env` vs `.env.example`** | A blank admission form vs your filled-in copy. `.env.example` shows the boxes to fill, with fake values, and is safe to publish. `.env` holds the real values, is gitignored, and never leaves the machine. |
| **Personal Access Token (PAT)** | A scoped password GitHub issues for Git operations, since account passwords no longer work for `git push`. A fine-grained PAT can be limited to one repo, given only the permissions it needs, and set to expire. |
| **HTTPS vs SSH auth** | Two doors into GitHub. The remote URL picks the door: `https://...` asks for username + token; `git@github.com:...` asks for a key pair. Same room behind either door. |
| **Base image** | The pre-built foundation a Dockerfile starts `FROM` — here Java 25 JRE (`eclipse-temurin:25-jre`). It arrives with its own default users baked in, which can collide with IDs you choose. |
| **ARG vs ENV** | `ARG` is a build-time variable, gone when the container runs. `ENV` persists into runtime. My Paper version/SHA/URL pins are ARGs on purpose: they exist to build the image, not to configure the running server. |
| **Layer & cache** | Each Dockerfile instruction makes a filesystem layer. Unchanged layers are reused from cache on rebuild instead of re-executed. Cleanup must happen in the *same* layer or the deleted files still ship inside the earlier one. |
| **Checksum verification** | Comparing a downloaded file's `sha256` fingerprint against the expected value from the source — `sha256sum -c` in the build, then again inside the finished image. Mismatch fails the build immediately instead of producing a silently broken artifact. |
| **Entrypoint** | The main job baked into an image that runs when a container starts — ours is `scripts/entrypoint.sh` (Phase 3). `--entrypoint <tool>` temporarily swaps the job for one-off checks like `sha256sum` or `id`. |
| **UID/GID collision** | Two accounts cannot share one numeric ID. The Temurin base ships an `ubuntu` user/group at 1000, so creating `minecraft` at 1000 failed until the unused default was removed *inside the image*. |
| **Seed file / copy-if-missing** | A default shipped in the image or repo and copied into the data volume *only if absent there*. Paper would otherwise generate factory defaults (view-distance 10 etc.) into the volume on first run; the seed answers that question with our tested values once, then never overwrites a volume's real config again. |
| **Exec form vs shell form** | `ENTRYPOINT ["/path"]` (JSON array, exec form) runs the program directly as PID 1. Shell form wraps it in `/bin/sh -c`, putting a middleman between Docker's signals and the process. Signals are why the distinction matters. |
| **Healthcheck contract** | A healthcheck script answers solely by exit code: 0 = healthy, non-zero = not ready/failed, printed output is for humans. Ours greps Paper's log for `Done (` — the line written only after the world loads — because an open port proves nothing about readiness. |
| **Word splitting (deliberate)** | An unquoted `${JAVA_EXTRA_OPTS:-}` becoming several separate JVM flags. Shellcheck normally warns (SC2086); here the splitting *is* the feature — one env var holding multiple flags — so it is disabled on that one line with a comment saying why. |

---

## 4. Decisions and tradeoffs

| Decision | Chose | Rejected | Why |
|---|---|---|---|
| Jenkins location | ThinkPad (self-hosted) | Jenkins on EC2 | The controller must outlive the ephemeral production box, and CI must be able to run while production is off. |
| Build machine | ThinkPad | A second EC2 build box | Free, already on 24/7, and it doubles as a real staging environment instead of a throwaway builder. |
| Registry visibility | Docker Hub, **private** | Public image | The image bundles Mojang's Paper jar; private avoids redistributing it. Free tier includes one private repo. |
| Static analysis | Trivy + hadolint + shellcheck | SonarQube | This repo is a Dockerfile, shell scripts, and a Jenkinsfile. SonarQube analyzes application code and needs ~2 GB plus Elasticsearch. It would be decoration, not signal. |
| World migration | Fresh worlds on staging and EC2 | Migrating the survival world | The container must never touch the live world. Migration is a separate, deliberate operation with a tested restore. |
| Production lifetime | ~2 days, then terminated | 24/7 server | Student credits. The repo is the artifact; the running server is a demo. |
| Deploy mechanism | SSH from Jenkins → `docker compose pull && up -d` | Mounting Docker socket remotely / exposing 2375 | A remote Docker daemon over TCP is root on that host and gets scanned constantly. |
| Rollback | Previous tag recorded, redeployed on failed healthcheck | Re-running the pipeline | A failed deploy needs to restore the *known good* artifact, not rebuild and hope. |
| GitHub repo creation | Empty repo — README/.gitignore/license toggles **off** | Letting GitHub pre-fill a README | GitHub pre-filling creates its own first commit, colliding with my local first commit as two unrelated histories. An empty repo simply receives mine. |
| Git auth for push | HTTPS + fine-grained PAT, scoped to this one repo, 90-day expiry, Contents read/write | SSH key pair for the ThinkPad | A token can be limited to a single repo, given minimum permissions, set to expire, and revoked instantly. An account SSH key has none of those limits. Tradeoff accepted: the token must be stored like a password and rotated when it expires. |
| When to push | Push incremental commits as each phase lands | Working locally for weeks, one big-bang push at the end | GitHub is the off-machine backup for a 2014 SSD, and the commit history itself is part of the portfolio — including the `fix:` commits an interviewer will ask about. |
| Docs in the repo | Code and ignore rules pushed in Phase 1; README/BUILD-LOG content filled in as phases complete | Waiting until everything is finished | Neither doc is read by Docker or Jenkins (both are `.dockerignore`d), so they never block a build — but they also never need to be invented in advance. |
| Paper build pin | Fresh pin: **26.3 build 273** (STABLE, 2026-12-01), recorded with its SHA-256 | Inheriting build 205 from the October native install, or floating on "latest" | 205 was two months old when the project started. Pinning the newest build *at project start* is still a pin — reproducible, rollback-able, upgradable by one deliberate commit — just not a stale one. Floating latest would make identical Dockerfiles produce different images on different days. |
| Container UID/GID | `minecraft` at **1000**, matching host user `sarthak` | Picking a free ID like 1001 to dodge the collision | UID 1000 alignment means files the container writes into the bind-mounted data directory appear on the host owned by `sarthak`, so backups and inspection from the host just work. The Temurin base's unused default `ubuntu` account (also 1000) is removed inside the image to free the ID. |
| Image size | Accept 602 MB as-is | Slimming the base (jlink/distroless) this phase | The Java 25 base dominates; the jar is 53 MB. A slimmer image is a legitimate future optimization but not this project's scope — noted, not chased. |
| Jar ownership in image | Jar stays root-owned, world-readable; only the `/data` directory is `chown`ed to `minecraft` | `chown -R minecraft /data` | The server only needs to *read* the jar. Recursive chown would force Docker to copy all 53 MB into a new layer merely to change an owner stamp. Directory-only ownership gives the server write access to its world/logs/config without bloating the image or making the game files writable. |
| Distances & heap | `view-distance=12`, `simulation-distance=10`, `-Xms5G -Xmx5G` — the values my live server actually runs today | The predecessor doc's recorded 7/6 and 4G | I corrected the mentor from my own machine: after October I raised distances to 12/10 and heap to 5G out of the "ceiling" the doc mentioned, and it ran perfectly. Machine evidence supersedes the older document; both corrections are recorded here rather than silently rewritten. Phase 4's TPS check re-verifies 12/10 in the container. |
| Mojang IPv6 flag | Opt-in via `JAVA_EXTRA_OPTS`, set on the ThinkPad, empty on EC2 | Baking `-Djava.net.preferIPv6Addresses=true` into the entrypoint as-is | That flag exists because *my home* IPv4 path to Mojang's CDN times out (proven Nov 2026 with `-4`/`-6` curl tests). EC2 has no such fault. Environment-specific flags belong in the environment, not the image — one image, both networks. |
| Seed whitelist | `white-list=false` in the seed | `white-list=true` as on the live server | A fresh volume with whitelist on and an empty `whitelist.json` locks out every smoke test. Enabling it later, once real usernames exist, is a volume-side config change that copy-if-missing seeding will respect. |
| Healthcheck method (v1) | Grep Paper's log for `Done (` | Port-open check, or RCON `list` from day one | The port opens before the world loads, so a port check can lie green. `Done (` is written exactly when joins become possible. An RCON-based check is stronger but needs password plumbing and more moving parts — noted as a v2 upgrade, not Phase 3 scope. |
| Compose memory limit | `mem_limit: 6500m` | 5500m (estimated from the stale 4G heap figure) | The real 5G heap plus ~0.8G JVM non-heap needs the larger ceiling. Consequence: staging cannot run beside the native 5G server on this 8GB box — Phase 4 stops the native one for tests. |
| Staging port bind | `192.168.0.50:25566:25565` in Compose | `25566:25565` (all interfaces) or `0.0.0.0` | Docker-published ports bypass `ufw`, so binding to the LAN address is the firewall compensating control. EC2 gets its own binding/security-group treatment in Phase 8. RCON 25575 is never published, in any environment. |

---

## 5. Chronological log

### 2026-12-05 — Phase 0: safety and isolation

**Why:** before installing anything, make it structurally impossible for this
project to damage the live server. Isolation by path, port, and service name —
not by caution.

**Environment checks:**

- `df -h /` → more than 100 GB free (need ≥20 GB for images and build cache)
- `free -h` → 6 GB available, which also revealed the live server was stopped
- `ss -tln` → nothing listening on 25565, 25566, or 8080
- `systemctl status minecraft` → `inactive (dead)`, autostart `disabled` (deliberate since October)

**Created:**

```
/home/sarthak/projects/mc-server-deploy   code, will become a git repo
/srv/mc-docker/data-staging               container state (its /data)
/srv/mc-docker/backups                    container backup output
```

Ownership set to `sarthak:sarthak`. This matters because Docker bind mounts
preserve host ownership — a root-owned data directory means the container runs
as uid 1000 and cannot write its world, which fails in a way that looks like a
Docker bug.

**Ports reserved:**

| Port | Owner |
|---|---|
| 25565 | live server — never reused |
| 25566 | staging container |
| 8080 | Jenkins UI (LAN only) |

**The do-not-touch list, written before starting:**

```
- /opt/minecraft/**          live server, read-only from here on
- minecraft.service          systemd unit
- port 25565                 live server only
- router / DHCP / firewall   no changes during this project
- Playit.GG                  out of scope
- the survival world         not migrated, not copied into any container
```

**Docker install:**

Installed `docker.io` and `docker-compose-v2` (Compose ships as a separate
package on Ubuntu). Rebooted to load the new kernel before touching containers —
the running kernel did not match the newly installed modules.

**Verification:** `docker run --rm hello-world` passed, proving the daemon,
socket permissions, container runtime, storage driver, and network pull all work.

**Separately: the apt lock.** Before all of this, `apt upgrade` was blocked for
several minutes by `/var/lib/dpkg/lock-frontend`, held by `unattended-upgr`
(PID 2003). The machine had been powered off for roughly ten days, and
`apt-daily-upgrade.timer` is `Persistent=true`, so systemd ran the missed upgrade
immediately on boot — 64 accumulated packages at once.

**What I got wrong:** I retried `apt upgrade` twice and Ctrl+C'd both times,
expecting a different result. The lock is released by the background job
*finishing*, not by persistence.

### 2026-12-10 — Phase 1: repository skeleton

**Why:** give the project a clean, versioned home *before* a single line of
Docker exists, so every later phase lands as its own reviewable commit instead
of one giant "add everything" blob.

**Did:**

- Initialised the repo at `~/projects/mc-server-deploy` on branch `main`
  (`git init -b main`), with the layout planned from the start:
  `config/seed/`, `scripts/`, `deploy/` — empty folders Git does not track
  until a file lands in them, which is exactly how each phase will arrive.
- Wrote `.gitignore` — runtime state (`data/`, `world/`, `logs/`, backups),
  secrets (`.env`, keys), build artifacts (`*.jar`), editor noise. The
  trailing slash on directory patterns matters: `data/` matches only a
  directory named `data`.
- Wrote `.dockerignore` — the same state and secrets, plus `.git/`, the docs,
  `Jenkinsfile`, and `deploy/`. Two files guarding two different doors:
  `.gitignore` keeps things out of Git history; `.dockerignore` keeps things
  out of the build context Docker tars up and ships to the daemon before it
  even reads the Dockerfile. `scripts/` and `config/` are deliberately *not*
  excluded — the image needs them — and excluding them is the classic
  self-inflicted `COPY failed` error.
- Wrote `.env.example` — the blank-form template listing `IMAGE`,
  `RCON_PASSWORD`, and `JAVA_EXTRA_OPTS` with placeholder values. The real
  `.env` is created from it locally, is gitignored, and is never committed.

**First commit:**

```bash
git add .
git commit -m "chore: repo skeleton, ignore rules, docs scaffolding"
# → 206c93e, 3 files changed. "chore:" = housekeeping, not a feature.
```

Verified with `git status` twice: untracked before `git add`, staged after,
and `nothing to commit, working tree clean` — *up to date with
`origin/main`* — after the push.

**GitHub:**

- Created `aquyth/mc-server` as an **empty public repo**, with the
  README/.gitignore/license toggles left off so GitHub's first commit would
  not collide with my local one.
- Connected it with `git remote add origin
  https://github.com/aquyth/mc-server.git`. Adding a remote saves only
  the address; it copies nothing and proves nothing.
- Chose **HTTPS + a fine-grained Personal Access Token** over an SSH key pair
  for pushing from the ThinkPad: the token is scoped to this single repo,
  granted only Contents read/write, and set to expire after 90 days. Accepted
  tradeoff — it must be stored like a password (never committed, never
  pasted anywhere public) and regenerated when it expires. The token was
  generated once, saved in a private place, and shown to nobody.
- Pushed with `git push -u origin main`. The `-u` sets the upstream pairing
  once; after that, plain `git push` works.

**Learned:**

- `.git/` is Git's back storage room — `HEAD` (the bookmark), `config`
  (settings), `objects/` and `refs/` (currently empty — the first commit
  filled them), and `hooks/*.sample` (inactive templates, there since
  `git init`). Never edit inside it; Git ignores it automatically.
- `git add` does not save anything. It only moves files into the staging
  area — the cart — and `git commit` is the checkout.
- A remote URL *is* the auth choice: `https://...` means token, `git@...`
  means key pair. Knowing a repo's address grants nothing by itself.
- `tree -a` is the fastest way to eyeball a project before committing.

**Broke:** nothing this phase — it was scaffolding only, and the live server
(dotfiles and Docker installs notwithstanding) was never in the blast radius.
The two `.md` docs authored on the main laptop are copied to the ThinkPad and
committed as their content grows; neither is needed by Docker or Jenkins.

### 2026-12-14 — Phase 2: the Dockerfile

**Why:** build the artifact everything else depends on — and prove it clean
before any server configuration or pipeline work builds on top of it.

**First, the pin.** Queried Paper's Fill API
(`fill.papermc.io/v3/projects/paper/versions/26.3/builds`) instead of
guessing a URL or trusting a search result. Newest-first returned **build
273** (STABLE, 2026-12-01), jar `paper-26.3-273.jar`, 53,322,066 bytes,
SHA-256 `2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364`.

Deliberate decision: pin 273, not the native server's October build 205 and
not a floating "latest." A pin taken on the day the project starts is fresh
*and* reproducible; upgrades after this are one-line commits. (The live
native server stays on 205 — untouched, out of scope.)

**The Dockerfile, 25 lines in five blocks:**

```
FROM eclipse-temurin:25-jre        Java 25 JRE — what MC 26.3 requires
ARG PAPER_BUILD / PAPER_SHA256 / PAPER_URL   the three-line pin, one upgrade point
WORKDIR /data                      default dir; burn-in mount point
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*       same-layer cleanup or it still ships
RUN curl -fsSL -o paper.jar "$PAPER_URL" \
    && echo "$PAPER_SHA256  paper.jar" | sha256sum -c -    verify or fail the build
RUN groupadd/useradd minecraft (1000, nologin) && chown minecraft /data  (dir only)
EXPOSE 25565/tcp                   documentation only — publishes nothing
STOPSIGNAL SIGTERM                 polite shutdown, world saves cleanly
USER minecraft                     last, because everything above needed root
```

Two details worth remembering: `chown` is deliberately **not** recursive —
the jar stays root-owned and world-readable (the server only reads it), and
recursive ownership would have copied 53 MB into a new layer for a name
change. And `USER` sits at the very end because `apt-get`/`useradd` above it
require root.

**Broke — first build:** Step 8 stopped with
`groupadd: GID '1000' already exists`, exit code 4. The Temurin base ships
a default `ubuntu` user/group at ID 1000. The image never logs in as
`ubuntu` (it ends with `USER minecraft`), so the fix removes that unused
account *inside the image* — `userdel -r ubuntu`, group removal tolerated
either way — then creates `minecraft` at 1000 as planned. Keeping 1000
matters: it matches host user `sarthak`, so container-written files in the
bind-mounted data directory show up on the host as `sarthak`-owned and stay
easy to back up. Rebuild reused Steps 1–7 from cache (no 53 MB re-download)
and finished clean. A `userdel: ubuntu mail spool not found` warning on the
way was harmless — no mailbox existed to remove.

**Verified, twice:**

```bash
docker run --rm --entrypoint sha256sum mc-paper:26.3-273-local /data/paper.jar
# 2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364  /data/paper.jar

docker run --rm --entrypoint id mc-paper:26.3-273-local
# uid=1000(minecraft) gid=1000(minecraft) groups=1000(minecraft)
```

`--entrypoint` temporarily swaps the container's assigned job (none exists
until Phase 3) for a one-off tool; `/data/paper.jar` is that tool's argument
— the thing it was handed to measure, exactly like `ls /home/sarthak`.

**Result:** `mc-paper:26.3-273-local`, image ID `5730f9aceb8f`, **602 MB**
(base image dominates; my ~300 MB estimate was wrong, the build wasn't).
Slimming the base is a noted future optimization, out of scope here.

**Learned:**

- Never guess a download URL when the publisher offers an API. The URL and
  the SHA-256 came from the same trusted response, and the SHA is embedded
  in the URL itself — content-addressed storage.
- A base image is a furnished house, default tenants included. Check for
  ID collisions before assuming your IDs are free.
- Docker layer cache turns a fix-and-rebuild into seconds instead of a
  re-download — but only if the layers before the change are untouched.
- `EXPOSE` publishes nothing. It is a label; Compose mappings and security
  groups do the real networking later.

**State at phase end:** the Dockerfile is written and proven on the
ThinkPad but **not yet committed** there; the image builds and contains the
verified jar with the correct non-root user, but has no entrypoint yet, so
it cannot run the server until Phase 3. Screenshots exist in the terminal
(build success, `docker images`, `id` output) ready for Phase 11 evidence.

### 2026-12-14 — Phase 3: seed configs, entrypoint, Compose

**Why:** make the image *runnable as the same server I already trust* —
same tuned settings, same JVM flags — with all runtime wiring proven safe
before the first actual start in Phase 4.

**Corrections to the predecessor doc, from the machine itself:** the old
build log recorded `view-distance=7`, `simulation-distance=6`, and a 4G
heap. The live server today runs **12 / 10** and **5G** — values I had
changed after October and confirmed running perfectly. The seed and
entrypoint adopt 12/10 and 5G. When documentation and the machine disagree,
the machine wins, and the disagreement gets recorded instead of erased.

**Seed configs (`config/seed/`):**

- `eula.txt` — Mojang's generated wording with `eula=true`. Paper refuses
  to start without it; the seed accepts deliberately so first runs are
  autonomous.
- `server.properties` — port 25565 (container-internal), view 12, sim 10,
  max-players 10, spawn-protection 0, motd `Thinkserver`,
  `white-list=false` (the one deliberate difference from the live server: a
  fresh volume whitelisting nobody would lock out every smoke test),
  `enable-rcon=true`, `rcon.port=25575` — and **no password**, which the
  entrypoint injects from the environment into the volume copy.

**Entrypoint (`scripts/entrypoint.sh`, 991 bytes, executable, `bash -n`
clean):** shebang + `set -euo pipefail`; `cd /data`; copy-if-missing loop
for both seed files (an existing volume config is never overwritten);
`sed` RCON-password injection only when `RCON_PASSWORD` is set; then
`exec java -Xms5G -Xmx5G ${JAVA_EXTRA_OPTS:-}` followed by my live
`start.sh`'s full Aikar G1GC flag set **verbatim** — read from
`/opt/minecraft/survival/start.sh` (read-only, per Phase 0) rather than
recalled. One adaptation: the home-only
`-Djava.net.preferIPv6Addresses=true` moved out of the baked-in flags into
`JAVA_EXTRA_OPTS`, so EC2 runs the identical image with it empty. `exec`
makes Java replace bash, so signals reach the server directly. The
unquoted expansion carries a `shellcheck disable=SC2086` comment because
the word-splitting is the feature.

**Healthcheck (`scripts/healthcheck.sh`, 59 bytes):** one meaningful line —
`grep -q "Done (" /data/logs/latest.log`. Exit code 0 once Paper prints its
world-loaded line. v1 limits noted honestly: proves loaded-once-this-run;
an RCON-based check is the recorded v2 upgrade.

**Dockerfile wiring:** appended
`COPY --chown=minecraft:minecraft scripts/ /opt/scripts/`,
`COPY --chown=minecraft:minecraft config/seed/ /opt/seed/`, and exec-form
`ENTRYPOINT ["/opt/scripts/entrypoint.sh"]`. Rebuild: Steps 1–11 cached,
12–14 fresh, success — new image ID **`173f14f9f6fc`**, same tag
`mc-paper:26.3-273-local`.

**Compose (`docker-compose.yml`, staging):** one service `minecraft`,
container `mc-staging`; `restart: unless-stopped`; `init: true`;
`stop_grace_period: 120s`; ports `"192.168.0.50:25566:25565"` (LAN bind
only — Docker publishing bypasses `ufw`; RCON deliberately unpublished);
volume `/srv/mc-docker/data-staging:/data`; `mem_limit: 6500m` (revised up
from an early 5.5G estimate once the real 5G heap surfaced — staging and
the native server cannot run side by side on 8 GB, Phase 4 stops the
native one); healthcheck every 10s, timeout 5s, 12 retries, 60s start
grace.

**Real `.env`:** copied from the blank-form example; password generated
with `openssl rand -hex 24` (hex-only so the entrypoint's `sed` delimiter
can never collide with a `/` or `&`), never displayed, never committed.
Verified without printing it: non-secret lines eyeballed, password
presence proven by `grep -q` exit code, and `git status` confirming
`.env` is absent. That verification caught a real bug before first run:
`JAVA_EXTRA_OPTS=Djava...` missing its leading hyphen — fixed to
`-Djava...` in nano. Compose then validated via
`docker compose config >/dev/null` — full resolved output, secret
included, sent straight to the discard device.

**State at phase end:** image rebuilt and Compose validated, but the
server has **not been started yet** — first run is Phase 4. On the
ThinkPad, `Dockerfile` shows modified (Phase 3 wiring over the committed
Phase 2 version) and `config/`, `scripts/`, `docker-compose.yml` untracked;
commit + docs sync pending at the next admin pass.

**Learned:**

- Paper generating its own `server.properties` is not an argument against
  seeding. The seed decides what "fresh" means; copy-if-missing means
  Paper's file, once it exists, is sovereign.
- Read the proven script, don't recall it. Two of my "known" values (heap,
  distances) were stale by exactly the upgrades I made later and forgot to
  document in the old log.
- Verifying a config *before* first run — grepping the non-secret lines,
  proving the secret by exit code — turned a would-be runtime mystery into
  a typo caught at a desk.
- `docker compose config` without redirection prints secrets. Validation
  and display are separable; use the discard device.

---

## 6. Mistakes index

| # | Mistake | Fix | Phase |
|---|---|---|---|
| 1 | Retried `apt upgrade` twice while `unattended-upgrades` held the dpkg lock, expecting it to behave differently | Waited for the background job to finish, then re-ran the upgrade | 0 |
| 2 | Ran `docker run hello-world` before joining the `docker` group → `permission denied while trying to connect to the docker API at unix:///var/run/docker.sock` | `sudo usermod -aG docker sarthak`, then a fresh login (group lists are read at process creation) | 0 |
| 3 | First `docker build` failed at Step 8: `groupadd: GID '1000' already exists` (exit 4) — the Temurin base ships a default `ubuntu` user/group at 1000 | Removed the unused `ubuntu` account inside the image (`userdel -r ubuntu`, tolerant `groupdel`), then created `minecraft` at 1000; rebuilt from cache | 2 |
| 4 | `.env` contained `JAVA_EXTRA_OPTS=Djava.net.preferIPv6Addresses=true` — missing the leading hyphen every `-D` JVM flag requires | Caught by the pre-run verification grep (before any container start); fixed in nano to `-Djava...` and re-grepped | 3 |

---

## 7. Open items

- [ ] First run + persistence proof — Phase 4, next
- [x] Seed configs, entrypoint, healthcheck, Compose — Phase 3, image rebuilt as `173f14f9f6fc`
- [ ] Commit + push the Phase 3 files (`Dockerfile` modified, `config/`, `scripts/`, `docker-compose.yml` new) and the updated docs from the ThinkPad repo
- [x] Repo skeleton — Phase 1, commit `206c93e` pushed to `aquyth/mc-server`
- [ ] Copy the updated `README.md` / `BUILD-LOG.md` to the ThinkPad repo and commit them
- [ ] Regenerate the GitHub PAT before its 90-day expiry, then update the credential where it's stored on the ThinkPad
- [x] Install Docker + Compose on the ThinkPad — 2026-12-05
- [x] Add `sarthak` to the `docker` group — 2026-12-05
- [x] Confirm `m7i-flex.large` is launchable on the student plan
- [ ] Flip timezone from `Etc/UTC` to `Asia/Kolkata` (optional; affects log readability)
- [ ] Replace the dead CMOS battery (hardware; removes the cold-boot Escape prompt)
- [ ] Prune Docker build cache periodically so it does not silently eat 15 GB

---

## 8. Evidence

Screenshots, pipeline runs, and measured numbers. Filled in from Phase 11.

| Item | Where |
|---|---|
| Public repo + first commit `206c93e` | https://github.com/aquyth/mc-server |
| Successful build + `docker images` (602 MB) + `id` verification | Terminal screenshots, captured Phase 2 (filed Phase 11) |
| Phase 3 rebuild (`173f14f9f6fc`, Steps 12–14) + `compose config valid` | Terminal output, captured Phase 3 (filed Phase 11) |
| Architecture diagram | README.md |
| Jenkins green pipeline | TODO |
| Trivy scan output | TODO |
| `docker ps` on EC2 | TODO |
| In-game join screen | TODO |
| Deploy duration | TODO |
| Image size | 602 MB (`mc-paper:26.3-273-local`) |
