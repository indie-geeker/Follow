#!/bin/bash
# Installs (or removes) a per-user LaunchAgent that runs library-watcher.sh every minute.
#
#   scripts/macmini/install-library-watcher.sh
#   scripts/macmini/install-library-watcher.sh --uninstall

set -euo pipefail

LABEL=app.follow.library-watcher
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SUPPORT_DIR="$HOME/Library/Application Support/Follow"
SCRIPT="$SUPPORT_DIR/library-watcher.sh"
LOG="$HOME/Library/Logs/follow-library-watcher.log"
SOURCE_DIR=$(cd "$(dirname "$0")" && pwd)
PROJECT_DIR=$(cd "$SOURCE_DIR/../.." && pwd)

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true

if [ "${1:-}" = --uninstall ]; then
  rm -f "$PLIST" "$SCRIPT" "$SUPPORT_DIR/library-watcher.state"
  echo "已移除音乐硬盘守护任务。"
  exit 0
fi

command -v docker >/dev/null || { echo "找不到 docker 命令，请先安装并启动 OrbStack 或 Docker Desktop。" >&2; exit 1; }

# launchd may not read scripts in ~/Desktop or ~/Documents, so run a copy from Application Support.
mkdir -p "$SUPPORT_DIR" "$(dirname "$PLIST")" "$(dirname "$LOG")"
install -m 755 "$SOURCE_DIR/library-watcher.sh" "$SCRIPT"

rm -f "$PLIST"
plutil -create xml1 "$PLIST"
plutil -insert Label -string "$LABEL" "$PLIST"
plutil -insert ProgramArguments -array "$PLIST"
index=0
for argument in /bin/bash "$SCRIPT" "$PROJECT_DIR" "$SUPPORT_DIR"; do
  plutil -insert "ProgramArguments.$index" -string "$argument" "$PLIST"
  index=$((index + 1))
done
plutil -insert EnvironmentVariables -dictionary "$PLIST"
plutil -insert EnvironmentVariables.PATH -string \
  "$(dirname "$(command -v docker)"):/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin" "$PLIST"
plutil -insert RunAtLoad -bool true "$PLIST"
plutil -insert StartInterval -integer 60 "$PLIST"
plutil -insert ProcessType -string Background "$PLIST"
plutil -insert StandardOutPath -string "$LOG" "$PLIST"
plutil -insert StandardErrorPath -string "$LOG" "$PLIST"

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已安装音乐硬盘守护任务，每分钟检查一次。日志：$LOG"
