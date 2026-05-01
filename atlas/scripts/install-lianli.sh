#!/usr/bin/env bash
# Install lianli-daemon as a systemd user service (Phase 1, 5-8).
# Run with sudo. The user is detected from SUDO_USER.
set -euo pipefail

REPO="${HOME}/Code/PJ/lian-li-linux/lian-li-linux-private"
DAEMON_SRC="$REPO/target/release/lianli-daemon"
GUI_SRC="$REPO/target/release/lianli-gui"
USER_NAME="${SUDO_USER:-kiri}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: this script must be run with sudo." >&2
  exit 1
fi

if [ ! -x "$DAEMON_SRC" ]; then
  echo "ERROR: $DAEMON_SRC not found or not executable." >&2
  exit 1
fi

echo "==> Installing daemon binary"
install -Dm755 "$DAEMON_SRC" /usr/bin/lianli-daemon

echo "==> Installing systemd user unit"
install -Dm644 "$REPO/packaging/systemd/lianli-daemon.service" /usr/lib/systemd/user/lianli-daemon.service

echo "==> Installing modules-load.d (evdi auto-load at boot)"
install -Dm644 "$REPO/packaging/modules-load.d/lianli-evdi.conf" /usr/lib/modules-load.d/lianli-evdi.conf

echo "==> Reloading systemd user manager and enabling unit (as $USER_NAME)"
sudo -u "$USER_NAME" XDG_RUNTIME_DIR="/run/user/$(id -u "$USER_NAME")" systemctl --user daemon-reload
sudo -u "$USER_NAME" XDG_RUNTIME_DIR="/run/user/$(id -u "$USER_NAME")" systemctl --user enable --now lianli-daemon.service

echo "==> Enabling linger so daemon survives logout/keeps running across sessions"
loginctl enable-linger "$USER_NAME"

echo
echo "==> Status:"
sudo -u "$USER_NAME" XDG_RUNTIME_DIR="/run/user/$(id -u "$USER_NAME")" systemctl --user --no-pager status lianli-daemon.service | head -15 || true

echo
echo "==> Done. Use 'systemctl --user status lianli-daemon' to check, 'journalctl --user -u lianli-daemon' for logs."
