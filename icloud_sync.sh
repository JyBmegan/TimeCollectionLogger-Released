#!/bin/bash
# iCloud Drive bridge management. The selected folder is iCloud Drive/TimeLogger.

set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
PLIST_NAME="com.timecollectionlogger.icloud-sync.plist"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_NAME"

install_plist() {
  mkdir -p "$HOME/Library/LaunchAgents" "$PROJECT_DIR/logs"
  sed "s|__PROJECT_DIR__|$PROJECT_DIR|g" "$PROJECT_DIR/$PLIST_NAME" > "$PLIST_PATH"
}

case "${1:-status}" in
  install)
    launchctl unload "$PLIST_PATH" 2>/dev/null || true
    install_plist
    launchctl load "$PLIST_PATH"
    echo "iCloud Drive bridge is running."
    ;;
  stop)
    launchctl unload "$PLIST_PATH" 2>/dev/null || true
    rm -f "$PLIST_PATH"
    echo "iCloud Drive bridge stopped."
    ;;
  restart)
    launchctl unload "$PLIST_PATH" 2>/dev/null || true
    install_plist
    launchctl load "$PLIST_PATH"
    echo "iCloud Drive bridge restarted."
    ;;
  status)
    if launchctl print "gui/$(id -u)/com.timecollectionlogger.icloud-sync" >/dev/null 2>&1; then
      echo "iCloud Drive bridge: running"
    else
      echo "iCloud Drive bridge: stopped"
    fi
    ;;
  once)
    "$PROJECT_DIR/.venv/bin/python3" "$PROJECT_DIR/icloud_sync_bridge.py" --once
    ;;
  *)
    echo "Usage: bash icloud_sync.sh [install|stop|restart|status|once]"
    exit 1
    ;;
esac
