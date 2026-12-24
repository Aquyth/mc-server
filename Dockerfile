FROM eclipse-temurin:25-jre

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG PAPER_BUILD=273

ARG PAPER_SHA256=2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364

ARG PAPER_URL=https://fill-data.papermc.io/v1/objects/2279e4e07120679c8847eee24565b37494b8189b7fd9f33767a3757f2f041364/paper-26.3-273.jar

WORKDIR /data

RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -f /usr/bin/pebble \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /opt/paper.jar "$PAPER_URL" \
    && echo "$PAPER_SHA256  /opt/paper.jar" | sha256sum -c -

RUN userdel -r ubuntu \
    && (groupdel ubuntu 2>/dev/null || true) \
    && groupadd -g 1000 minecraft \
    && useradd -u 1000 -g 1000 -M -d /data -s /usr/sbin/nologin minecraft \
    && chown minecraft:minecraft /data

EXPOSE 25565/tcp

STOPSIGNAL SIGTERM

USER 1000

COPY --chown=minecraft:minecraft scripts/ /opt/scripts/
COPY --chown=minecraft:minecraft config/seed/ /opt/seed/
ENTRYPOINT ["/opt/scripts/entrypoint.sh"]
