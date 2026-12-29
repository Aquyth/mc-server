# Containerized Minecraft Server — Build Log

> Taking a working native Paper server, containerizing it, and building a real
> CI/CD pipeline around it — without ever touching the live world.

**Status:** COMPLETE — pipeline green end-to-end (GitHub → Jenkins → Docker Hub → EC2), evidence filed, EC2 terminated and all AWS resources released (Phase 12). The repo is the deliverable; the production instance was always disposable.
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
| **Bind-mount shadowing** | Mounting a host folder over a container directory *hides* whatever the image had there — it does not merge. Baking content into a directory you later mount over makes that content unreachable: the exact cause of the first crash loop. |
| **`/opt` vs `/data`** | `/opt` holds image-owned, mount-proof content (the jar, the scripts). `/data` is the single doorway to the host volume. Anything that must survive on every machine belongs in `/opt`; anything that must persist belongs in `/data`. |
| **Paperclip** | Paper's launcher shim: the distributed `paper.jar` is a patcher, which downloads Mojang's actual server jar (`mojang_26.3.jar`) at first run. That network hop is its own failure surface, distinct from Paper itself. |
| **Operator level** | Permission tier per player in `ops.json` (0–4). A fresh volume has none, so even the owner is level 0 and `/tps`/`spark` answer "unknown command." Writing `ops.json` into the volume with the player's UUID from the join log is the password-free way to grant it. |
| **`docker attach`** | Connects terminal to a container's stdio. Without interactive stdin (`-i`/TTY), input silently goes nowhere — output streams, keystrokes echo, `Ctrl+P Ctrl+Q` detach echoed as literal `^P`. Headless server consoles are reached via RCON or by editing volume files, not by attach. |
| **Compressed vs unpacked size** | The same image measures differently in three places: 602 MB unpacked on local disk, 169 MB gzip-compressed on Docker Hub, 330 MB content size in Jenkins' image listing. Report which measurement you mean or the numbers look like a contradiction. |
| **Derivative image** | A new image built `FROM` an existing one to add a tool — here Jenkins + `docker.io`/`docker-cli`. Rebuilding it from its checked-in Dockerfile + Compose reproduces the identical controller on any machine; installing by hand inside a running container would vanish on the next rebuild. |
| **`docker.io` vs `docker-cli` (Debian)** | On Debian/Ubuntu the `docker.io` package ships the daemon; the `docker` *client* binary lives in the separate `docker-cli` package. Installing the daemon package alone leaves `docker: command not found` — proven by `dpkg -L` listing no `bin/docker` file. |
| **Socket group / `group_add`** | `/var/run/docker.sock` is group-owned (GID 108 on the ThinkPad). A container user needs that group to talk to the daemon; Compose's `group_add` grants it per-container without baking host GIDs into the image. |
| **Poll SCM** | Jenkins asking GitHub every ~5 min (`H/5 * * * *` — `H` spreads the minute across jobs) "did HEAD move?" Trigger needs zero inbound access, so Jenkins stays LAN-only. Webhooks remain the documented faster alternative, rejected for the exposure they require. |
| **Docker-in-Docker paths** | Jenkins runs *in* a container but drives the *host* daemon over the socket. Anything the daemon resolves (bind mounts) needs host paths (`/srv/jenkins/home/...`); anything the CLI inside Jenkins reads (build context) needs container paths (`/var/jenkins_home/...`). Same folder, two addresses — confusing every stage until named once. |
| **Groovy string escaping** | Jenkins `sh """..."""` passes through two parsers. Groovy strips one layer of backslash, so the shell receives a literal `\` only when the file shows `\\`; `${...}` interpolates in `"""` but not in `'''`. Every mysteriously-empty variable in this phase was one of these two rules. |
| **Smoke test** | Running the exact built image briefly, polling its own log for `Done (`, always cleaning up. A clean vulnerability scan proves the image is *safe*, not that it *boots* — the smoke test is the only stage that knows the difference. |
| **Accepted risk (documented)** | A finding you knowingly waive with a written rationale, scope, and review trigger — vs. silently ignoring it. Paper's five bundled-library CVEs live in `.trivyignore` with the reasoning in the file itself. |
| **cloud-init** | AWS's first-boot provisioner: the user-data script prefixed `#cloud-config` runs as root in the machine's first minutes — installs packages, creates users, writes files. The instance is *furnished from a checked-in text file* instead of by console clicks and memory. |
| **Elastic IP (EIP)** | A static public IPv4 you own in AWS. Without it, stop/start hands the instance a new public IP and breaks both the player address and Jenkins' SSH target. Costs ~$0 while associated, billed while allocated-unattached — released at teardown. |
| **Rollback target** | The last-known-good image tag, recorded on the target machine (`.previous-image`) *before* a deploy changes anything. Remembering it on EC2 rather than in Jenkins means the target survives Jenkins restarts — the server itself knows its way back. |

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
| Jar placement in image | `/opt/paper.jar`, launched by absolute path | `/data/paper.jar` beside the entrypoint's working directory | First run crash-looped: the volume bind-mounted over `/data` shadowed the baked-in jar. `/opt` is outside every mount, so the jar is reachable on any fresh volume, any host, forever. `/data` remains purely the volume doorway. |
| Home IPv6 flag in container | Removed from staging `.env` (`JAVA_EXTRA_OPTS=`) after proof | Keeping host-proven `-Djava.net.preferIPv6Addresses=true` inside the container | Paperclip's Mojang download died `Network is unreachable`: preferring IPv6 into Docker's IPv4-only bridge means no route. Container `curl` to the same CDN answered Cloudflare headers, eliminating the network itself. Docker NATs outbound over host IPv4, so the home fault the flag was built for does not apply inside. Environment flags are for environments. |
| RCON password injection | Grep-then-replace-or-append (`sed` with `\|` delimiter) | Replace-only `sed s/^rcon.password=.*/.../` | Replace-only silently no-ops when the key is absent — and Paper *generates* that key (empty) only after the entrypoint has run. First boot therefore always missed. Append-if-missing makes boot one deterministic, proven by `RCON running on 0.0.0.0:25575` with no WARN. |
| Console access method | Edit volume files (`ops.json` with the player's UUID) and restart; RCON for runtime commands | `docker compose attach` + typing `op ...` | Attach on a non-TTY container connects output only: keystrokes echo (`^P` literals), nothing reaches Paper. The volume is the server's memory — writing there is authoritative and survives restarts. (Accidental `Ctrl+C` during the attach detour produced a *graceful* Paper stop — all chunks saved — a fortunate proof of the shutdown hook, not a method to use.) |
| Registry identity for the proven image | Tag `aquyth/mc-paper:26.3-273`, **private** repo, pushed once by hand in Phase 5 as the seed artifact | Public repo, or floating `latest` | Private avoids redistributing Mojang's bundled jar (free tier includes one private repo — exactly what's needed). Version+build tag names the content precisely; Jenkins will add git-sha-suffixed tags later. The GitHub repo (public) remains the portfolio artifact — interviewers read code, they don't pull random images. |
| Registry tokens on the ThinkPad | Docker Hub PAT entered interactively via `docker login` (no `-p` flag) | `docker login -u aquyth -p <token>` in a command line | The `-p` form lands the token in shell history and process listings. Interactive login stores the credential in `~/.docker/config.json` without ever printing it. Same discipline as the GitHub PAT. |
| Jenkins image strategy | Checked-in derivative image (`deploy/jenkins/`: Dockerfile + Compose), home in `/srv/jenkins/home` | `apt install jenkins` on the host, or hand-installing tools into the running container | Host apt would fight the host's Java 25 (Jenkins wants 17/21) and is unreproducible. A derivative image is rebuildable anywhere from two files, and the home volume survived three container recreations during this very phase — admin user, plugins, and history intact throughout. |
| Docker access from Jenkins | Socket mounted **plus** `group_add` for the socket's GID (108), CLI from `docker-cli` | Socket mount alone; or a remote daemon over TCP | The official Jenkins image has no Docker CLI, and the socket is group-restricted — both halves are needed. TCP daemon exposure (2375) is root-equivalent and constantly scanned; the mounted socket never leaves the host. The residual risk (socket ≈ root on this host) is accepted deliberately for a dedicated LAN-only server and stated in the README rather than hidden. |
| Jenkins network exposure | Bound to `192.168.0.50:8080` (LAN only), poll-SCM instead of webhooks | Public 8080 for GitHub webhooks | An internet-facing Jenkins is among the most cryptomined services in existence. Polling every 5 minutes (`H/5`) costs a few minutes' delay and zero inbound exposure. |
| Pipeline trigger | Poll SCM `H/5 * * * *` — proven self-triggering builds | Manual Build Now only | Manual builds teach nothing about automation. Poll closes the loop (push → notice → build → green) with zero inbound exposure; the webhook+tunnel upgrade is documented, not taken. |
| Build path (Docker-in-Docker) | Context from Jenkins' own workspace (`env.WORKSPACE`); mounts translated to host paths, stage by stage | One path form everywhere | `docker build`'s CLI reads the context *inside Jenkins* — host paths there fail `path not found`. Bind mounts are resolved by the *host daemon* — container paths there mount empty dirs. Verbatim lesson: ask who resolves the path before choosing its form. |
| Lint gate scope | hadolint (with one documented waiver, DL3008) + shellcheck, kept after a false "remove it" detour | Dropping lint entirely | Lint is seconds-cheap and caught real issues (missing `pipefail`, named-vs-numeric user). DL3008 waived with rationale in `.hadolint.yaml`: pinning apt versions breaks rebuilds (versions vanish from repos); we pin base, jar SHA, and image tag instead. |
| Trivy gate | HIGH/CRITICAL + `--ignore-unfixed` + `--exit-code 1`, run as a container; OS patched via `apt-get upgrade -y`; unused `/usr/bin/pebble` deleted from the image; Paper's 5 bundled CVEs accepted in `.trivyignore` with rationale | Failing on every finding, or not scanning at all | 16 HIGH findings decomposed into three owners: Ubuntu OS (fixed in-image), pebble binary (unused — removed), Paper's libraries (upstream's, unfixable by us). Each got its correct response instead of one blanket behaviour. |
| Smoke test credentials | Disposable `RCON_PASSWORD=smoke-test-only` inline in the stage | Jenkins-stored credential for a throwaway password | The server lives ≤3 minutes, on a LAN-bound spare port, with an empty whitelist and a throwaway volume. Generating/storing a "real" secret for it adds machinery without adding safety. The rationale is recorded here and in the stage's commit — accepted risk, eyes open. (The Docker Hub PAT, by contrast, is a stored Jenkins credential injected via `withCredentials` + `--password-stdin`, never in code.) |
| Smoke test heap | Full published 5G heap | Downsized smoke heap for coexistence | The smoke test proves *the artifact as published* boots. Downsizing would test a different configuration than production. Consequence documented: pipeline runs imply `mc-staging` stopped (one 5G JVM per 8 GB box). |
| EC2 provisioning | Checked-in `deploy/ec2/cloud-init.yaml` as launch user-data: Docker + Compose, `deploy` user (UID 1000) with generated SSH public key, Compose skeleton, completion marker — verified over SSH after boot | Hand-provisioning over SSH; AMI snapshot | A text file in the repo makes the instance rebuildable and reviewable; console-clicked machines are neither. The deploy key is generated on the ThinkPad — only its public half enters cloud-init; the AWS console `.pem` was deliberately not copied or used. |
| Production data volume | Separate 20 GiB gp3, ext4, mounted at `/srv/minecraft`, UUID in `fstab` (not device name) | World on the root volume | The world survives instance termination and independent teardown; device names shift under NVMe enumeration, UUIDs don't. Volume identified by `lsblk` (root `nvme0n1` vs new `nvme1n1`, verified no-FSTYPE) *before* `mkfs` ran. |
| Production addressing | Elastic IP associated to the instance; port 22 restricted to the operator's current IP; 25565 open | Ephemeral public IP; SSH open to the world | Stop/start must not break the player address or Jenkins' target. SSH-from-anywhere on a box holding a Docker Hub login is an invitation; the IP restriction is the gate. |
| Deploy target addressing in Jenkins | `EC2_HOST` as a Jenkins **global environment variable** | IP hard-coded in the Jenkinsfile | Infrastructure belongs in configuration, not code. One place to repoint if the EIP ever changes; the Jenkinsfile stays portable and secret-free (an IP is not a secret). |
| Rollback state location | Previous tag recorded on EC2 (`.previous-image`) before any change | Remembered only in the Jenkins run's environment | If Jenkins dies mid-deploy, the rollback knowledge must survive with the server, not with the CI run. EC2-side recording is three lines and restart-proof. |
| Rollback drill | **Skipped by deliberate decision** — implemented and manually rehearsed (record/update/pull/health by hand over SSH), never triggered live | Full poison-build drill | The instance is disposable demo infrastructure with no players depending on it; the deploy path itself is proven (build #32). The honest claim recorded everywhere is "implemented, not drilled" — revisit if this server ever becomes load-bearing. |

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
commit + docs sync pending at the next admin pass. (Both were done in the
admin round before Phase 4: docs copied, Phase 3 committed and pushed.)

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

### 2026-12-18/19 — Phase 4: first run, three failures, persistence proven

**Why:** actually start the thing — and prove, by test rather than
assertion, the three persistence promises the resume will make: world
survives recreation, config edits survive redeploys, shutdown saves cleanly.

**Pre-flight:** native server confirmed stopped (no 5G-vs-5G RAM collision);
no listeners on 25565/25566/8080; staging volume empty and `sarthak`-owned.

**Failure 1 — the bind-mount shadow (Step 8 of the run).** First
`docker compose up -d` crash-looped `Restarting (1)` with
`Error: Unable to access jarfile paper.jar`. Diagnosis by evidence: the
entrypoint's seeding *had* worked (the volume held `eula.txt` +
`server.properties`, `minecraft`-owned), but the jar — baked into the image
at `/data/paper.jar` — was hidden underneath the bind mount of the
(then jar-less) host folder over `/data`. Mounts cover; they never merge.
Fix, permanent rather than a one-off copy: jar relocated to
**`/opt/paper.jar`** in the Dockerfile, entrypoint now launches
`-jar /opt/paper.jar`. Rebuild: Step 7 re-ran printing
`/opt/paper.jar: OK`; Steps 2–6 cached. New image `af624f0a5a77`.
A first `compose up` before the rebuild simply re-ran the old image —
editing a Dockerfile changes the recipe, not the cake.

**Failure 2 — IPv6 preference inside Docker.** With the jar found, Paper
booted far enough for Paperclip to fetch Mojang's jar — and died:
`Downloading mojang_26.3.jar ← Failed ... java.net.SocketException:
Network is unreachable`. Elimination by test: a one-off container `curl`
to the same CDN returned real Cloudflare headers (a 404 on a bare-root
HEAD is a healthy round-trip), so container networking was fine. Cause:
`JAVA_EXTRA_OPTS=-Djava.net.preferIPv6Addresses=true` — correct on the
host since November — made container Java prefer IPv6 into Docker's
IPv4-only bridge, where no IPv6 route exists. Fix: flag removed from the
ThinkPad `.env`. Docker NATs outbound traffic over host IPv4, so even the
original home-IPv4 fault is bypassed from inside. Env flags are for
environments; the image stays identical for EC2.

**First success:** `Done (27.887s)!`, fresh world, RCON WARN present (see
Failure 3), healthcheck flipped `(healthy)`. Joined as Aquyth, played
~25 minutes, earned `[Acquire Hardware]`, `[Stone Age]`,
`[Isn't It Iron Pick?]`, `[The Cutest Predator]`.

**Failure 3 — RCON first-boot gap.** Log: `No rcon password set in
server.properties, rcon disabled!` My hypothesis (seed omits the key) was
wrong in an instructive way: the volume file *did* contain
`rcon.password=` (line 54) — Paper generates its full properties file,
empty key included, **after** the entrypoint ran. Replace-only `sed` had
nothing to replace on boot one, and would have healed on boot two. Fix:
grep-check then replace-or-append (`sed` delimiter now `|`), making boot
one deterministic. Recreating proved it:
`Thread RCON Listener started` / `RCON running on 0.0.0.0:25575`, no WARN.
Second boot also ran faster (`Done (17.476s)`, spawn prep 1 ms vs 10.7 s) —
the existing world on the volume, quietly proving persistence.

**Console access detour.** `/tps` and `/spark tps` answered "Unknown or
incomplete command" — permission level 0 on a fresh volume, not missing
commands (both were logged as issued). `docker compose attach` + typing
`op Aquyth` did nothing: output-only on a non-TTY container, `Ctrl+P
Ctrl+Q` echoed as literal `^P`. `Ctrl+C` then SIGINT'd Paper — which
stopped **gracefully**: players saved, all dimensions saved, `Saved 1306
block chunks ... in 1.63s`. An accidental but valid shutdown proof, and a
clear warning: never Ctrl+C a console you believe is detached. Correct
method: write `ops.json` (UUID taken from the join log) into the volume
while stopped, boot, and the player is level-4 op before connecting.

**Result, measured:** **TPS 20 / 20 / 19.9** in-container with the real
12/10 distances and 5G heap — matching the native server. Persistence
edit-survival test then passed exactly as designed: `motd` edited in the
volume, `down`/`up`, marker intact — copy-if-missing verified by
experiment, not by reading the script.

**Learned:**

- A bind mount is a sheet over a table, not a merge of two tables. Content
  you bake into a directory you intend to mount over is content you lose.
- "Network is unreachable" from inside a container is as likely a
  *preference* problem (wrong address family first) as a routing problem.
  One `curl` from inside the same network separates them.
- Replace-only edits fail silently when the key doesn't exist yet. Ask,
  then replace-or-append — and remember other programs write files too,
  late, after your script has run.
- Output-only attach is a trap on headless containers. The volume is the
  server's memory; edit it while stopped and restart.
- SIGINT to Paper is a *polite* shutdown, not a kill — its hook saves
  everything. Still: use `docker compose stop` (SIGTERM, `STOPSIGNAL`)
  deliberately, never by terminal accident.

**State at phase end:** staging container running healthy on
`192.168.0.50:25566`, world + advancements persisted in the volume,
edit-survival and TPS proven. ThinkPad working tree carries the
`/opt/paper.jar` relocation, the entrypoint append-if-missing fix, and the
`.env` IPv6-flag removal — commit + docs sync pending at the next admin
round, when Phase 5's push will sweep them up anyway.

### 2026-12-19 — Phase 5: publish to Docker Hub (private)

**Why:** everything so far lives only on the ThinkPad. Publishing turns the
proven image into a versioned artifact that any other machine — later,
Jenkins-driven — can pull by name.

**Did:**

- Created the **private** Docker Hub repo `aquyth/mc-paper` (free tier's
  single private slot) and a Read/Write personal access token, stored
  privately and never pasted into chat, history, or any committed file.
- Logged in interactively (`docker login` — username, then token at the
  password prompt; no `-p` flag, so nothing lands in shell history).
- Tagged and pushed: `docker tag mc-paper:26.3-273-local
  aquyth/mc-paper:26.3-273` then `docker push`. Hub reported **169 MB** —
  the same image `docker images` calls 602 MB, gzip-compressed for
  transfer. Both numbers recorded, labelled.
- **Pull-back proof:** deleted *both* local tags (the `-local` one and the
  registry one — stronger than the single-tag test), pulled fresh, and
  confirmed the local image set reduced to the Temurin base plus the
  pulled `aquyth/mc-paper:26.3-273`. The currently running staging
  container was unaffected — a running container survives its image tag
  being deleted; the tag is a label, not the process.
- Repointed staging `.env`: `IMAGE=aquyth/mc-paper:26.3-273`, validated
  with the secret-discarding `docker compose config >/dev/null` pattern.
- **Reboot recovery (unplanned, proven):** during this phase the
  container had been `docker compose down`ed and the ThinkPad rebooted.
  `docker compose ps` showed nothing — correctly: `down` *removes* the
  container, and `restart: unless-stopped` only resurrects containers
  that still exist. `docker compose up -d` recreated it from the registry
  image against the surviving volume, healthy in seconds. Image ≠
  container, demonstrated by a real reboot rather than a diagram.

**State at phase end:** private artifact live on Docker Hub as
`aquyth/mc-paper:26.3-273`; staging healthy on the pulled image; `.env`
points at the registry name.

### 2026-12-19 — Phase 6: Jenkins on the ThinkPad

**Why:** the controller must outlive the ephemeral EC2 — and Jenkins'
Java (17/21) must not fight the host's Java 25. So Jenkins runs in its
own container, on its own terms, LAN-only.

**Did:**

- Prepared `/srv/jenkins/home` owned `1000:1000` (the container's user —
  the Phase 0 bind-mount lesson, applied from the start this time).
- Started official `jenkins/jenkins:lts-jdk21` bound to
  `192.168.0.50:8080:8080` (LAN only, never public), home bind-mounted,
  Docker socket mounted with `--group-add` for the socket's GID (108).
- Completed the setup wizard: initial admin password read from the
  volume's `secrets/initialAdminPassword` (never pasted anywhere),
  suggested plugins, first admin account (`aquyth`), Jenkins URL set to
  the LAN address.
- Verified the needed plugin set installed (Git, GitHub, Pipeline/
  Workflow, Credentials Binding, Docker Pipeline, SSH Agent) — names in
  the UI don't always match docs ("Git server" ≠ the Git client plugin),
  so presence was confirmed on the Installed page, not assumed from
  search results.
- Stored the **Docker Hub credential** in Jenkins (Username-with-password,
  ID `dockerhub`): the pipeline can push without the token ever existing
  in the repo. The public GitHub repo deliberately gets **no** credential
  — anonymous clone needs nothing, and an unneeded secret is attack
  surface.
- Created the `mc-server-ci` **Pipeline** job and a minimal proof
  Jenkinsfile (`echo` + `ls -la`) so the checkout loop can be proven
  before real stages hang off it.

**Broke, three times — all in the derivative-image detour:**

1. **No Docker CLI in the official Jenkins image.**
   `docker exec jenkins docker --version` →
   `executable file not found in $PATH`. Fix path chosen: a checked-in
   **derivative image** (`deploy/jenkins/Dockerfile`: `FROM
   jenkins/jenkins:lts-jdk21` + `apt-get install docker.io`), built and
   run via its own Compose file — reproducible, unlike hand-installing
   into a running container.
2. **Container-name conflict.** `docker compose up` refused:
   `Conflict. The container name "/jenkins" is already in use by
   container "6aa53663..."`. The original Jenkins was still occupying the
   name and port 8080. Fix order matters: `docker rm -f jenkins` *first*,
   then `up`. Data survived because `JENKINS_HOME` is the bind-mounted
   volume — only the box changed, three times, with the admin account
   and plugins intact each time.
3. **`docker.io` installed, CLI still missing.** Rebuilt Jenkins answered
   `200` on the login page but `docker` was still not found.
   `/usr/bin/docker*` showed only the base image's `docker-init -> tini-static`
   symlink; `dpkg -l` said `docker.io 26.1.5+dfsg1-9+deb13u1+b1 (ii)`, yet
   `dpkg -L docker.io` listed **no `bin/docker`**. Debian splits the
   client into **`docker-cli`**. One-line fix to the derivative
   Dockerfile, rebuild, recreate — then `docker --version` printed from
   inside Jenkins. Root cause discipline, again: PATH was fine, package
   registration was fine, the *file* simply wasn't in the package chosen.

Also in this phase: a `docker-compose.yaml` vs `.yml` filename slip and a
doubled `deploy/jenkins/deploy/jenkins/...` path from running `-f` inside
the folder — both mine, both fixed by simplifying to "cd in, plain
`docker compose up`." The `WARN ... Bake ... buildx isn't installed` line
during the derivative build was informational; the default builder
completed the build regardless.

**Learned:**

- A login page returning 200 proves *a* Jenkins is up — not *which* image
  it runs. `docker inspect --format '{{.Config.Image}}'` is one command;
  guessing is many.
- Recreating a container under the same name requires removing the old
  one first. Volume data makes that safe; that's the entire point of
  volumes.
- Package-installed ≠ binary-present. `dpkg -L` is the receipt; read it
  before theorising about PATH.
- Naming files consistently (`.yml`, fixed container names, fixed credential
  IDs) is not pedantry — every mismatch above cost a round-trip.

**State at phase end:** Jenkins healthy on `192.168.0.50:8080`, Docker CLI
functional inside it over the group-mapped socket, Docker Hub credential
stored, `mc-server-ci` job created with the scout Jenkinsfile written.
Next: prove the checkout loop green, then grow the Jenkinsfile into the
real build→scan→smoke→push pipeline (Phase 7), and only then EC2 (Phase 8).

### 2026-12-20 → 25 — Phase 7: the pipeline, grown stage by stage

**Why:** a factory, not a terminal. Every manual command from Phases 2–5
had to become a Jenkins stage that runs identically, unattended, from a
GitHub push — grown one proven stage at a time so each new failure had
exactly one new suspect.

**Checkout loop + Poll SCM (Steps 112–117).** Stored the Docker Hub PAT as
Jenkins credential `dockerhub` (username-with-password; the public GitHub
repo deliberately gets *no* credential — anonymous clone needs nothing).
Created job `mc-server-ci` as a Pipeline-from-SCM job with a scout
Jenkinsfile (`echo` + `ls -la`) — first green build proved GitHub → Jenkins
workspace → stage output. Then armed **Poll SCM `H/5 * * * *`** and proved
it: a comment-only push produced a self-triggered build within one poll
cycle, hands off. ("Started by user" never appeared.)

**Lint (build #9's 6s green).** Added `hadolint` + `shellcheck` as ephemera
containers over the mounted workspace. The path trilogy began here:
bind mounts are resolved by the **host daemon**, Jenkins' workspace path
(`/var/jenkins_home/...`) means nothing there — `--work` mounted an empty
directory and hadolint reported `Dockerfile: does not exist`. Fix: translate
to the host path (`env.WORKSPACE.replace(...)`) for daemon-resolved mounts.
Hadolint then produced three findings, each treated on merit:

- `DL4006` missing `pipefail` on the checksum pipe → **real fix**:
  `SHELL ["/bin/bash", "-o", "pipefail", "-c"]` (verified: `/opt/paper.jar: OK`
  still passes with pipefail active, local rebuild `0bdf63aaea8b`).
- `DL3066` named user → `USER 1000` (numeric; verified with `--entrypoint id`).
- `DL3008` pin apt versions → **documented waiver** in `.hadolint.yaml`:
  exact apt versions vanish from distro repos; we pin base image, Paper
  SHA-256, and image tag instead. Local lint clean thereafter.
- A wrong turn, recorded: I misread the owner's "remove the stage"
  musing as a decision and removed Lint; the owner corrected it — Lint
  stays. Scout heartbeat (`Hello`) later retired the same scrutiny.

Shellcheck's first run then exposed image-entrypoint semantics: the
`koalaman/shellcheck` image already *is* `shellcheck`, so passing
`shellcheck` again made it open a file named `shellcheck`; and the
unexpanded `*.sh` glob reached it literally. Fix: drop the duplicated
tool name, call the image's own entrypoint with absolute per-script paths.
Lint green, build **#9**, screenshot-worthy.

**Build.** SHA-tagged image `aquyth/mc-paper:26.3-273-<gitsha7>`, tag stashed
in `env.IMAGE_TAG` for later stages. The path trilogy's second act: the CLI
inside Jenkins reads the context, so `docker build` needed **Jenkins'**
workspace path — the host translation failed `path "/srv/..." not found`.
(And the `DEPRECATED: legacy builder` warning: informational, ignored.)
Build green from cache on the host daemon — Jenkins driving Docker over the
socket, end to end.

**Scan (Trivy).** Run as the official `aquasec/trivy` container over the
socket, `--severity HIGH,CRITICAL --ignore-unfixed --exit-code 1`, against
`env.IMAGE_TAG`. First run: **16 HIGH, 0 CRITICAL**, three owners —
Ubuntu OS 6 (glibc/shadow), pebble Go binary 5, Paper's bundled Java
libraries 5. Pulling a fresh Temurin base changed nothing (their tag
hadn't republished), so:

- OS: fixed in-image by adding `apt-get upgrade -y` to the Dockerfile apt
  layer → Ubuntu row **6 → 0** on rescan.
- Pebble: unused in this image (Canonical's service manager, Temurin
  ships it) → `rm -f /usr/bin/pebble` → **5 → 0**, report row gone.
- Paper jar: `commons-compress` 1.5 and `plexus-utils` 3.5.1 compiled
  *into* Paper 273 — not ours to patch. **Accepted risk, documented** in
  `.trivyignore` (five CVEs, rationale + revisit trigger in the file),
  mounted into the scanner with `--ignorefile`, gated scan clean. The
  red-then-green Stage View (#5–#8 red, #9 green) is the evidence trail.

**Smoke.** Design decisions recorded above (full 5G heap, disposable RCON
password, `/tmp` throwaway volume — later corrected to a named volume).
First run failed exactly as a smoke test should: the entrypoint's seed copy
died `cp: cannot create regular file '/data/eula.txt': Permission denied`.
Root cause, the trilogy's third act: the data dir was created *inside
Jenkins*, but the daemon resolved the bind mount on the host — root-owned
auto-created folder, UID 1000 refused. My own draft had also shipped two
further bugs (Groovy interpolation swallowing `${IMAGE_TAG}` in
triple-single-quotes; a needless workspace mount) caught by pre-commit
review. Fix: named volume `mc-smoke-data` (daemon-side, no path
translation), one-off `--user root chown 1000:1000`, poll `docker logs` for
`Done (` up to 180s, cleanup on both paths, exit-code verdict. Green.

**Push.** `withCredentials` injects `dockerhub` into scope only for the
stage; `docker login --password-stdin` (never `-p`); push of the same
`${env.IMAGE_TAG}` the scan and smoke stages consumed. Green with digest.
**Pipeline complete**: Checkout → Lint → Build → Scan → Smoke → Push, every
run poll-triggered, every image traceable to one commit SHA.

**RAM incident, mid-phase.** `htop` flooded red: 6.28G/7.15G used with four
identical `-Xms5G` JVM lines. Evidence (`docker ps` + `systemctl status`)
showed exactly one Minecraft JVM (staging, healthy) — the dupes were
namespace views; native server `inactive`. The real lesson stands anyway:
Jenkins (~0.5G resident) + one 5G JVM ≈ 6.3G of 7.15G usable. Owner stopped
staging during pipeline work; smoke runs at full heap by design.

**Learned:**

- In Docker-in-Docker pipelines, always ask *who resolves this path* — the
  CLI inside Jenkins (build context, container paths) or the host daemon
  (mounts, host paths). Wrong answer = empty mounts and phantom missing
  files, the phase's recurring villain.
- Jenkinsfile `sh` is two parsers deep. Groovy eats one backslash layer and
  interpolates `${...}` inside `"""` only. Every empty-variable mystery in
  this phase was one of those two rules.
- A scan gate is a *policy*, not a scanner. Decompose findings by owner
  (base/OS → patch in Dockerfile; unused binary → delete; upstream jar →
  document and revisit), or the gate either cries wolf or gets deleted.

**State at phase end:** pipeline green end-to-end, images publishing
SHA-tagged to the private repo from poll-triggered builds alone. `Hello`
scout stage removal and the final green screenshot belong to the closing
admin round. ThinkPad working tree: Jenkinsfile (6 stages), `.hadolint.yaml`,
`.trivyignore`, Dockerfile (pipefail, USER 1000, apt upgrade, pebble
removal) — commit discipline maintained per stage throughout. (Done in
the admin round that followed: `Hello` retired, all-green train
screenshotted, docs pushed through Phase 7.)

### 2026-12-26/27 — Phase 8: EC2 provisioning and first manual deploy

**Why:** the pipeline had nowhere to deliver *to*. One ephemeral production
host, furnished from the repo, proven playable — then automated.

**Did:**

- Wrote `deploy/ec2/cloud-init.yaml` in the repo *before* any AWS clicks —
  the checklist-first discipline from Phase 0 applied to infrastructure:
  apt update/upgrade, install `docker.io` + `docker-compose-v2` + `ufw`,
  create user `deploy` (UID 1000, groups sudo+docker, passwordless sudo),
  write the production Compose skeleton to `/opt/minecraft-app/`
  (`25565:25565` published, RCON unpublished as always), `systemctl enable
  --now docker`, completion marker in `/var/log/cloud-init-done.log`.
  Secrets are conspicuously absent: `${IMAGE}`/`${RCON_PASSWORD}` resolve
  from the EC2-side `.env` at deploy time.
- Generated the deploy keypair **on the ThinkPad**
  (`ssh-keygen -t ed25519`, comment `mc-deploy-ec2`); only the `.pub` half
  entered cloud-init via a `sed` placeholder replacement. The AWS console
  `.pem` was deliberately never copied or used — one door (the deploy key,
  later Jenkins' credential), no spare private keys floating around.
- Launched `m7i-flex.large` in **ap-south-1**, Ubuntu LTS, 30 GB gp3 root,
  security group: **22 from my IP only, 25565 from 0.0.0.0/0, nothing else**
  (no 8080, no 2375 — the rules from the plan, verbatim).
- Verified furnishing over SSH as `deploy` instead of trusting it:
  `docker --version` 29.1.3, Compose 2.40.3, marker log present, Compose
  file in place.
- **Data volume, as its own deliberate step:** created a separate 20 GiB
  gp3 volume, attached as `/dev/sdf`. Identified on-box with `lsblk`
  *before* any destructive command — `nvme0n1` root vs `nvme1n1` 20G
  FSTYPE-empty — then `mkfs.ext4`, mounted at `/srv/minecraft`,
  `chown deploy:deploy`, and persisted in `/etc/fstab` **by UUID**
  (`2ed30aa5-...`). One slip caught immediately: the placeholder's angle
  brackets were pasted literally into the fstab line; removed, correct
  bare-UUID line written, `daemon-reload`, verified with grep.
- **Elastic IP** allocated and associated — stop/start can no longer break
  the player address or Jenkins' future SSH target. (Corrected aloud in
  the session: the game port is **25565**, despite an in-chat typo of 2565;
  the successful join proved the SG rule was right all along.)
- First deploy manual and watched, by design: interactive `docker login`
  on EC2, `.env` written on-box with the RCON password generated in place
  (`openssl rand -hex 24`, never displayed — one 48-hex line nobody saw),
  IMAGE patched from a placeholder to the real SHA tag
  `aquyth/mc-paper:26.3-273-c450684` (tag located from Jenkins' Build-stage
  log — the UI hides it; git short-SHA is the cross-check), `compose pull`
  → `up -d` → logs to `Done (16.546s)!` → **joined and played 5 minutes**.
  Two joins logged (`Aquyth[/49.205.46.255:...]`), world persisted between
  them. One interruption en route: a ThinkPad-side `docker compose down`
  plus reboot briefly took staging down mid-phase — recovered by `up`
  against the surviving volume, the persistence story re-proven by accident.

**Learned:**

- `lsblk` before `mkfs` is not caution theatre; it is the only thing
  standing between "format the new volume" and "format the root disk".
  The output cost two seconds.
- Placeholders in copy-pasted `fstab` lines survive into the real file —
  the grep verification caught angle brackets, same reflex that's caught
  every other typo in this log.
- An ephemeral public IP is a time bomb for automation; SSH-based deploy
  targets must be Elastic IPs or they break silently at the worst moment.

**State at phase end:** production running healthy on the Elastic IP,
world on its own volume, manual deploy path proven. Next: teach Jenkins
to do exactly what was just done by hand.

### 2026-12-27 — Phase 9: Deploy stage, Git cache incident, rollback decision

**Why:** the last manual step in the chain. After this, a GitHub push is
the only human action between commit and a healthy production server.

**Did:**

- Stored the deploy private key on the ThinkPad as Jenkins credential
  `ec2-deploy-key` (SSH Username-with-private-key, username `deploy`) —
  the *complete* key block, `BEGIN`/`END OPENSSH PRIVATE KEY` lines
  included; the key itself never passed through chat. (One rehearsal
  misstep, mine: I sent the owner to `cat` the key while SSH'd into EC2,
  where it correctly does not exist. Keys live on the ThinkPad and in
  Jenkins — never on the target.)
- Set **`EC2_HOST`** as a Jenkins global environment variable rather than
  hard-coding the Elastic IP in the Jenkinsfile.
- Rehearsed the three remote commands by hand over SSH before automating
  anything: record outgoing tag to `.previous-image` (file verified by
  reading it back), `sed` the IMAGE line (same tag — a no-op rehearsal),
  pull/up/health-poll. Each step's output pasted and checked. The owner
  then called it correctly: a same-tag rehearsal proves nothing new —
  **skip to Jenkins**, where the only unproven link actually lives.
- Added the **Deploy stage** after Push: `sshagent(['ec2-deploy-key'])` →
  record previous tag **on EC2** → `sed` IMAGE line to this build's
  `${env.IMAGE_TAG}` → pull → up → poll `(healthy)` ≤180s → on failure,
  restore `.previous-image`, redeploy, exit non-zero (server recovered,
  build red, failure stays visible). `StrictHostKeyChecking=accept-new`
  used for first contact, with the trust-on-first-use caveat recorded
  rather than hidden.
- **Build #32 green**, full train — Checkout 1s → Lint 7s → Build 1s →
  Scan 2m51s → Smoke 44s → Push 8s → **Deploy 24s** — screenshot taken
  as the portfolio centrepiece: the green train with red builds #28–#31
  still visible above it.

**The Git cache incident (builds #21–#31, resolved).** Jenkins began
failing every fetch: `object file .git/objects/b7/295935... is empty`,
`fatal: cannot read existing object info`. Deleting the workspace clone
did not help — the same hash failed again. Diagnosis by elimination:
the ThinkPad repo fsck'd clean and `cat-file -t` returned `commit`; a
fresh clone *outside* Jenkins fsck'd clean too (106/106 objects). The
damage was local to Jenkins' separate SCM cache —
`/srv/jenkins/home/caches/git-abb959.../.git/objects/b7/...` was a
**0-byte file**, left by an interrupted fetch during a crash/restart.
Fix: stop Jenkins, remove that one cached object, restart — Jenkins
re-fetched cleanly and builds went green again. Lessons, both recorded:
workspace ≠ cache (Jenkins keeps two Git stores, and each can rot
independently); and a five-minute `find ... -size 0` would have found
this in one command instead of three rounds of workspace deletion.

**Rollback drill — skipped, by deliberate decision.** The mechanism is
implemented and its components were each manually rehearsed over SSH;
the full poison-build drill (deploy a guaranteed-bad tag, watch
restore) was **not performed**. Rationale, recorded honestly: disposable
demo instance, no dependent players, deploy path itself proven by
build #32. The claim made everywhere in this project is therefore
precisely *"rollback implemented, drill not performed"* — revisit if
this server ever becomes load-bearing, at which point the five-minute
Method-A drill (one-line `-broken` tag suffix, one build, revert) is
the recorded way to do it.

**Learned:**

- A signed-off manual rehearsal only proves the *human* path. The only
  unproven link in automation is the automation itself — test that.
- Jenkins has more than one Git cache. When the same hash fails after a
  fresh clone, stop deleting clones and go find the other store.
- "Implemented" and "tested" are different sentences. Write the one
  that's true.

**State at phase end:** production deploys itself from Jenkins; the
pipeline is complete GitHub-push → healthy-EC2-server. Remaining: final
evidence filing and README polish (Phase 11), then teardown (Phase 12).

### 2026-12-28/29 — Phases 11–12: evidence filed, EC2 terminated

**Phase 11 (absorbed, closed here):** evidence was captured per milestone
all along — build #32's Stage View, TPS readings, scan tables, join logs —
and filed in the closing admin round: four screenshots into
`docs/screenshots/` (Docker build 602 MB; Scan-failure→green builds
#16–#18; build #32 full train incl. Deploy; in-game on EC2 at the beach
spawn, coords 94, 68, -10), copied to the ThinkPad, committed, pushed.
One weak fifth shot (server-list ping) was dropped by the owner — four
frames that each prove something distinct beat five that repeat.

**Phase 12 — teardown, in order, verified:**

1. SSH in, `docker compose down` — graceful stop, world saved
2. Instance terminated (`m7i-flex.large`, ap-south-1, 30 GB root deleted with it)
3. **20 GiB data volume deleted explicitly** — termination alone would have
   kept it billing ~$2.40/mo; the separate-volume design made the world
   deletable deliberately rather than accidentally
4. **Elastic IP released** — allocated-unattached EIPs bill hourly; must be
   released by hand after termination
5. Security group and (unused) console key pair deleted
6. Billing verified: **$0 accruing**, zero running instances/volumes
7. SSH to the old EIP now fails to connect — the failure is the proof

**Phase numbering, explicitly:** the original plan ran 0–12 in four
milestones. Phase 10 (rollback drill) was skipped by decision — rollback
implemented and its commands manually rehearsed, the live poison-build
drill never fired, recorded as a limitation everywhere it matters.
Phase 11 (evidence) was absorbed incrementally instead of collected at
the end. Neither gap is silent: both dispositions are written here and
in README.md's Known limitations.

**Final state:** GitHub repo complete and self-consistent; Jenkins +
staging still resident on the ThinkPad; native server untouched on
build 205 since October, autostart off; AWS clean. The deliverable was
always the pipeline and its documentation — the instance was a two-day
stage for it, struck on schedule.

---

## 6. Mistakes index

| # | Mistake | Fix | Phase |
|---|---|---|---|
| 1 | Retried `apt upgrade` twice while `unattended-upgrades` held the dpkg lock, expecting it to behave differently | Waited for the background job to finish, then re-ran the upgrade | 0 |
| 2 | Ran `docker run hello-world` before joining the `docker` group → `permission denied while trying to connect to the docker API at unix:///var/run/docker.sock` | `sudo usermod -aG docker sarthak`, then a fresh login (group lists are read at process creation) | 0 |
| 3 | First `docker build` failed at Step 8: `groupadd: GID '1000' already exists` (exit 4) — the Temurin base ships a default `ubuntu` user/group at 1000 | Removed the unused `ubuntu` account inside the image (`userdel -r ubuntu`, tolerant `groupdel`), then created `minecraft` at 1000; rebuilt from cache | 2 |
| 4 | `.env` contained `JAVA_EXTRA_OPTS=Djava.net.preferIPv6Addresses=true` — missing the leading hyphen every `-D` JVM flag requires | Caught by the pre-run verification grep (before any container start); fixed in nano to `-Djava...` and re-grepped | 3 |
| 5 | First run crash-looped: `Unable to access jarfile paper.jar` — the jar baked at `/data/paper.jar` was shadowed by the bind mount over `/data` | Relocated the jar to `/opt/paper.jar` (mount-proof), entrypoint launches the absolute path, rebuilt (`af624f0a5a77`) | 4 |
| 6 | Paperclip Mojang download failed `Network is unreachable` — container Java preferred IPv6 (host flag) into Docker's IPv4-only bridge | Proven by elimination (in-container `curl` reached the CDN); removed the flag from the ThinkPad `.env`, Docker NATs outbound over host IPv4 | 4 |
| 7 | RCON disabled on first boot (`No rcon password set`) — replace-only `sed` had no `rcon.password=` line to match, since Paper generates it after the entrypoint ran | Grep-check then replace-or-append in the entrypoint; recreated and confirmed `RCON running on 0.0.0.0:25575` with no WARN | 4 |
| 8 | `docker compose attach` console was output-only (non-TTY): `op Aquyth` never reached Paper, `Ctrl+P Ctrl+Q` echoed as literals; `Ctrl+C` SIGINT'd Paper (graceful stop, all chunks saved) | Op granted by writing `ops.json` (UUID from the join log) into the volume while stopped; `docker compose stop` is the deliberate shutdown path | 4 |
| 9 | `docker compose up` failed: `Conflict. The container name "/jenkins" is already in use by container "6aa53663..."` — the original Jenkins still occupied the name/port 8080 | `docker rm -f jenkins` first, then `docker compose up -d`; home-volume data unaffected | 6 |
| 10 | Derivative Jenkins image rebuilt and login page returned 200, yet `docker` was still `not found` inside — looked healthy, was the wrong (or incomplete) box | `docker inspect --format '{{.Config.Image}}'` proved which image ran; `dpkg -L` proved the missing piece was the binary itself | 6 |
| 11 | `apt-get install docker.io` succeeded (`ii`, 26.1.5+dfsg1...) but no `bin/docker` existed — Debian splits the CLI into `docker-cli` | Added `docker-cli` to the derivative Dockerfile install line; rebuilt, recreated, `docker --version` answered from inside Jenkins | 6 |
| 12 | `docker-compose.yaml` created but commands addressed `docker-compose.yml`; running `-f deploy/jenkins/...` from inside `deploy/jenkins/` doubled the path | Renamed to `.yml`; simplified to `cd` into the folder and plain `docker compose up` | 6 |
| 13 | Hadolint in Jenkins: `Dockerfile: withBinaryFile: does not exist` — bind mount source was Jenkins' container path, empty on the host | Translated workspace to the host path for daemon-resolved mounts | 7 |
| 14 | `docker build` in Jenkins: `unable to prepare context: path "/srv/..." not found` — the CLI inside Jenkins reads the context, it needs its own workspace path | Build (and only the build) switched back to `env.WORKSPACE` | 7 |
| 15 | ShellCheck image invoked as `shellcheck shellcheck *.sh` → `openBinaryFile: does not exist`, glob unexpanded | Dropped the duplicated tool name; absolute per-script paths, image's own entrypoint does the work | 7 |
| 16 | Smoke test timed out 180s: `cp: cannot create regular file '/data/eula.txt': Permission denied` — data dir created inside Jenkins, bind-mounted root-owned on the host | Named volume + one-off root `chown 1000:1000` before boot; cleanup removes the volume on both paths | 7 |
| 17 | `fstab` line written with literal angle brackets (`UUID=<2ed30aa5-...>`) from the paste-placeholder | Removed the bad line, wrote the bare-UUID entry, `daemon-reload`, grep-verified | 8 |
| 18 | Jenkins fetch failing for builds #21–#31: `object file .../b7295935... is empty`, survived workspace deletion — a 0-byte object in Jenkins' separate SCM cache (`/srv/jenkins/home/caches/git-abb959.../`), not in the workspace or GitHub | Proved GitHub/small-clone healthy by independent fsck, found the 0-byte cache object with `find`, removed it with Jenkins stopped; clean refetch, builds green | 9 |

---

## 7. Open items

- [x] First run + persistence proof — Phase 4: runs healthy, TPS 20/20/19.9, edit-survival proven
- [x] Publish the image to a private Docker Hub repo — Phase 5: `aquyth/mc-paper:26.3-273`, 169 MB compressed / 602 MB local, pull-back proof after deleting both local tags
- [x] Jenkins controller on the ThinkPad — Phase 6: derivative image (`deploy/jenkins/`), LAN-only 8080, Docker CLI verified inside, Docker Hub credential stored (ID `dockerhub`), job `mc-server-ci` created
- [x] Grow the Jenkinsfile beyond the checkout proof: lint → build → Trivy → smoke test → push, poll-SCM trigger — Phase 7 complete, pipeline green end-to-end
- [x] Remove the scout `Hello` stage and take the final all-green Stage View screenshot — Phase 7 closing admin (done; later superseded as centrepiece by build #32 with Deploy)
- [x] Provision EC2 (ap-south-1, `m7i-flex.large`, cloud-init, SG, EIP) and first manual deploy — Phase 8 complete: healthy, joined, played
- [x] Jenkins Deploy stage + EC2 SSH credential — Phase 9 complete: build #32 green end-to-end (Deploy 24s); Git cache corruption diagnosed and repaired
- [x] Rollback drill — **skipped by decision** (implemented + manually rehearsed, never triggered live); documented limitation, revisit if the server becomes load-bearing
- [x] Teardown: terminated instance, deleted 20 GiB volume, released EIP, deleted SG + key pair, Billing verified $0 accruing — Phase 12 complete
- [x] Final README polish + evidence filing (build #32 screenshot, EC2 `ps` shot, deploy numbers) — Phase 11 absorbed and closed: four screenshots in `docs/screenshots/`, committed and pushed
- [x] Seed configs, entrypoint, healthcheck, Compose — Phase 3, image rebuilt as `173f14f9f6fc`
- [ ] Commit + push the Phase 4 fixes, Phase 5/6 code (`deploy/jenkins/`), the scout Jenkinsfile, and these docs from the ThinkPad repo
- [x] Repo skeleton — Phase 1, commit `206c93e` pushed to `aquyth/mc-server`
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
| First-run logs: `Done (27.887s)`, crash-loop → `/opt/paper.jar: OK` rebuild, RCON fixed line | Terminal output + screenshots, captured Phase 4 (filed Phase 11) |
| In-game: Aquyth spawned, advancements `[Acquire Hardware]`…`[The Cutest Predator]`, TPS 20/20/19.9 | Screenshots, captured Phase 4 (filed Phase 11) |
| Architecture diagram | README.md |
| Private image `aquyth/mc-paper:26.3-273`, 169 MB on Hub / 602 MB local, pull-back after deleting both local tags | Docker Hub + terminal output, captured Phase 5 (filed Phase 11) |
| Jenkins login page `200` on `192.168.0.50:8080`, `docker --version` inside Jenkins, plugin set verified | Browser + terminal, captured Phase 6 (filed Phase 11) |
| Jenkins pipeline Stage View: build #9 (Lint fix) and later full-train greens; builds #5–#8 red history | Screenshots, captured Phase 7 (filed Phase 11) |
| Trivy scan: 16 HIGH decomposed (6 OS → patched via apt upgrade, 5 pebble → binary removed, 5 Paper-bundled → `.trivyignore` accepted risk); final gated scan clean | Stage output, captured Phase 7 (filed Phase 11) |
| Smoke stage green (named volume + chown fix) and Push digest line | Stage output, captured Phase 7 (filed Phase 11) |
| **Build #32 Stage View — full train green incl. Deploy 24s, red #28–#31 above (Git-cache incident)** | Screenshot, portfolio centrepiece, captured Phase 9 (filed Phase 11) |
| EC2 production healthy: `mc-production Up (healthy)`, image `...-c450684`, player joined ×2 from public IP | Terminal + logs, captured Phase 8–9 (filed Phase 11) |
| `docker ps` on EC2 — `mc-production Up (healthy)`, image `...-c450684` | Captured Phase 8–9 (text in log; filed Phase 11) |
| In-game join screen — Aquyth spawned on EC2 beach (94, 68, -10) | `docs/screenshots/04-ec2-in-game-spawn.png` |
| Deploy duration | 24s (Jenkins Deploy stage, build #32); full pipeline ~4m30s (Scan-dominated) |
| Image size | 602 MB (`mc-paper:26.3-273-local`) |
