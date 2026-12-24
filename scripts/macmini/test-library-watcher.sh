#!/bin/bash
# Exercises library-watcher.sh against stand-in docker, mount and sysctl commands.

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin" "$WORK/state"
export WORK

cat > "$WORK/bin/docker" <<'STUB'
#!/bin/bash
case "$1" in
  info) [ ! -e "$WORK/docker-down" ] ;;
  ps) echo cid ;;
  inspect) case "$3" in *Mounts*) echo "/Volumes/My Music/library" ;; *) cat "$WORK/running" ;; esac ;;
  exec) cat "$WORK/health" ;;
  start|restart)
    echo "$1" >> "$WORK/calls"
    [ ! -e "$WORK/start-fails" ] || exit 1
    echo true > "$WORK/running" ;;
esac
STUB
cat > "$WORK/bin/mount" <<'STUB'
#!/bin/bash
echo "/dev/disk9s1 on /Volumes/My Music 2 (apfs, local)"
[ ! -e "$WORK/mounted" ] || echo "/dev/disk8s1 on /Volumes/My Music (apfs, local)"
STUB
printf '#!/bin/bash\ncat "$WORK/boot"\n' > "$WORK/bin/sysctl"
chmod +x "$WORK"/bin/*

tick() { PATH="$WORK/bin:$PATH" /bin/bash "$HERE/library-watcher.sh" /project "$WORK/state" >/dev/null; }
reset() {
  rm -f "$WORK"/{docker-down,start-fails,calls} "$WORK"/state/*
  touch "$WORK/mounted" "$WORK/calls"
  echo boot1 > "$WORK/boot"; echo true > "$WORK/running"; echo '{"status":"ready"}' > "$WORK/health"
}
expect() {
  local actual; actual=$(tr '\n' ' ' < "$WORK/calls")
  [ "$actual" = "$2" ] || { echo "FAIL: $1: expected [$2], got [$actual]" >&2; exit 1; }
  echo "ok: $1"
}

reset; tick; tick
expect "a healthy API is left alone" ""

reset; tick; echo boot2 > "$WORK/boot"; echo false > "$WORK/running"; rm "$WORK/mounted"
touch "$WORK/docker-down"; tick; rm "$WORK/docker-down"; tick; tick
expect "nothing starts before the drive is mounted" ""
touch "$WORK/mounted"; tick; tick
expect "a drive mounted late after a reboot starts the API once" "start "

reset; tick; echo boot2 > "$WORK/boot"; echo false > "$WORK/running"; touch "$WORK/start-fails"
tick; rm "$WORK/start-fails"; tick
expect "a failed start is retried" "start start "

reset; tick; echo false > "$WORK/running"; tick; tick; echo boot2 > "$WORK/boot"; tick
expect "an API stopped by hand stays stopped, also after a reboot" ""

reset; tick; rm "$WORK/mounted"; tick; echo false > "$WORK/running"; tick; touch "$WORK/mounted"; tick
expect "an API that failed while the drive was away starts again" "start "

reset; tick; echo '{"errorCode":"DIRECT_LIBRARY_UNAVAILABLE"}' > "$WORK/health"; tick; tick
expect "a dead mount restarts the API, but not every minute" "restart "
for _ in 1 2 3 4; do
  sed -i '' -E 's/ [0-9]+$/ 0/' "$WORK/state/library-watcher.state"; tick
done
expect "restarts stop after three attempts" "restart restart restart "
echo '{"status":"ready"}' > "$WORK/health"; tick
echo '{"errorCode":"DIRECT_LIBRARY_UNAVAILABLE"}' > "$WORK/health"; tick
expect "recovery allows restarts again" "restart restart restart restart "
