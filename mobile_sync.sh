#!/bin/bash
# Private Tailscale-backed mobile sync service management.

set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
PLIST_NAME="com.timecollectionlogger.mobile-sync.plist"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_NAME"
PYTHON="$PROJECT_DIR/.venv/bin/python3"

install_plist() {
  mkdir -p "$HOME/Library/LaunchAgents" "$PROJECT_DIR/logs"
  sed "s|__PROJECT_DIR__|$PROJECT_DIR|g" "$PROJECT_DIR/$PLIST_NAME" > "$PLIST_PATH"
}

case "${1:-status}" in
  install)
    launchctl unload "$PLIST_PATH" 2>/dev/null || true
    install_plist
    launchctl load "$PLIST_PATH"
    echo "Mobile sync receiver is running on this Mac."
    ;;
  stop)
    launchctl unload "$PLIST_PATH" 2>/dev/null || true
    rm -f "$PLIST_PATH"
    echo "Mobile sync receiver stopped."
    ;;
  restart)
    "$0" stop
    "$0" install
    ;;
  status)
    if launchctl list | grep -q "com.timecollectionlogger.mobile-sync"; then
      echo "Mobile sync receiver: running"
    else
      echo "Mobile sync receiver: stopped"
    fi
    ;;
  pairing-token)
    "$PYTHON" "$PROJECT_DIR/mobile_sync_server.py" --print-token
    ;;
  serve)
    if ! command -v tailscale >/dev/null 2>&1; then
      echo "Tailscale is not installed or not on PATH. Install it, sign in, then try again."
      exit 1
    fi
    tailscale serve --https=443 http://127.0.0.1:8787
    tailscale serve status
    ;;
  *)
    echo "Usage: bash mobile_sync.sh [install|stop|restart|status|pairing-token|serve]"
    exit 1
    ;;
esac
