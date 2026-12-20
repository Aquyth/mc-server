#!/usr/bin/env bash
set -euo pipefail

cd /data

for f in eula.txt server.properties; do
  if [ ! -e "/data/$f" ]; then
    cp "/opt/seed/$f" "/data/$f"
  fi
done

if [ -n "${RCON_PASSWORD:-}" ]; then
  if grep -q '^rcon.password=' /data/server.properties; then
    sed -i "s|^rcon.password=.*|rcon.password=${RCON_PASSWORD}|" /data/server.properties
  else
    echo "rcon.password=${RCON_PASSWORD}" >> /data/server.properties
  fi
fi

# shellcheck disable=SC2086 # JAVA_EXTRA_OPTS is meant to split into separate flags
exec java -Xms5G -Xmx5G ${JAVA_EXTRA_OPTS:-} -XX:+UseG1GC -XX:+ParallelRefProcEnabled -XX:MaxGCPauseMillis=200 -XX:+UnlockExperimentalVMOptions -XX:+DisableExplicitGC -XX:+AlwaysPreTouch -XX:G1NewSizePercent=30 -XX:G1MaxNewSizePercent=40 -XX:G1HeapRegionSize=8M -XX:G1ReservePercent=20 -XX:G1HeapWastePercent=5 -XX:G1MixedGCCountTarget=4 -XX:InitiatingHeapOccupancyPercent=15 -XX:G1MixedGCLiveThresholdPercent=90 -XX:G1RSetUpdatingPauseTimePercent=5 -XX:SurvivorRatio=32 -XX:+PerfDisableSharedMem -XX:MaxTenuringThreshold=1 -Dusing.aikars.flags=https://mcflags.emc.gs -Daikars.new.flags=true -jar /opt/paper.jar --nogui
