#!/bin/bash
# Brings the Follow API back once the external music drive is mounted.
#
# macOS often mounts external drives after Docker has started. The bind mount then fails, and
# Docker does not try again. launchd runs this script every minute (see install-library-watcher.sh).
# It reads container details only, never .env, and touches only this project's API container.
#
# Usage: library-watcher.sh <compose project directory> <state directory>

set -uo pipefail

PROJECT_DIR=${1:?compose project directory is required}
STATE_DIR=${2:?state directory is required}
STATE_FILE="$STATE_DIR/library-watcher.state"
MAX_RESTARTS=3
RESTART_INTERVAL_SECONDS=600

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

# running:<boot>  the API was running during that boot
# waiting         the drive went away while the API was in use, so a stopped API should come back
# stopped         the API was stopped by hand while the drive was available; leave it alone
state=''; restarts=0; last_restart=0
if [ -r "$STATE_FILE" ]; then read -r state restarts last_restart < "$STATE_FILE" || true; fi
restarts=${restarts:-0}; last_restart=${last_restart:-0}
save() {
  printf '%s %s %s\n' "$state" "$restarts" "$last_restart" > "$STATE_FILE.tmp" &&
    mv "$STATE_FILE.tmp" "$STATE_FILE"
}

volume_mounted() {
  case "$1" in
    /Volumes/*)
      local name=${1#/Volumes/}
      name=${name%%/*}
      # The system volume appears here as a symbolic link and is always present.
      [ -L "/Volumes/$name" ] || mount | grep -Fq " on /Volumes/$name ("
      ;;
    *) [ -d "$1" ] ;;
  esac
}

mkdir -p "$STATE_DIR" || exit 1
docker info >/dev/null 2>&1 || exit 0

container=$(docker ps -aq \
  --filter label=com.docker.compose.service=api \
  --filter label=com.docker.compose.oneoff=False \
  --filter "label=com.docker.compose.project.working_dir=$PROJECT_DIR" | head -n 1)
[ -n "$container" ] || exit 0

library=$(docker inspect -f \
  '{{range .HostConfig.Mounts}}{{if eq .Target "/music"}}{{.Source}}{{end}}{{end}}' "$container") || exit 0
library=${library#/host_mnt}
[ -n "$library" ] || exit 0

boot=$(sysctl -n kern.bootsessionuuid 2>/dev/null) || boot=unknown
running=$(docker inspect -f '{{.State.Running}}' "$container") || exit 0

if ! volume_mounted "$library"; then
  case "$state" in
    running:*) state=waiting; save; log "Music drive is not mounted; waiting for it." ;;
  esac
  exit 0
fi

if [ "$running" != true ]; then
  if [ "$state" = "running:$boot" ]; then
    state=stopped; save
    log "The API was stopped while the drive was available; leaving it stopped."
  elif [ "$state" != stopped ] && [ -n "$state" ]; then
    log "Music drive is mounted; starting the API."
    docker start "$container" >/dev/null && { state="running:$boot"; save; }
  fi
  exit 0
fi

health=$(docker exec "$container" curl -s -m 10 http://localhost:5000/health/ready 2>/dev/null)
case "$health" in
  *DIRECT_LIBRARY_UNAVAILABLE*)
    # The container can keep a dead mount after the drive returns; only a restart renews it.
    # A library emptied on purpose looks the same, hence the limit.
    now=$(date +%s)
    if [ "$restarts" -lt "$MAX_RESTARTS" ] && [ $((now - last_restart)) -ge "$RESTART_INTERVAL_SECONDS" ]; then
      restarts=$((restarts + 1)); last_restart=$now
      state=waiting; save
      log "Drive is mounted but the API cannot read music; restarting it ($restarts/$MAX_RESTARTS)."
      docker restart "$container" >/dev/null || exit 0
    fi
    ;;
  *'"ready"'*) restarts=0; last_restart=0 ;;
esac
next="running:$boot"
if [ "$state" != "$next" ] || [ "$restarts" -eq 0 ]; then state=$next; save; fi
