#!/usr/bin/env bash
# Install the patched lianli-daemon binary, then restart the user service.
# Run with: sudo /home/kiri/Code/PJ/lian-li-linux/lian-li-linux-private/atlas/scripts/install-patched-daemon.sh
set -euo pipefail

SRC=/home/kiri/Code/PJ/lian-li-linux/lian-li-linux-private/target/release/lianli-daemon
DST=/usr/bin/lianli-daemon

if [ ! -x "$SRC" ]; then
  echo "ERROR: $SRC not found" >&2
  exit 1
fi

systemctl --user --machine=kiri@.host stop lianli-daemon || true
install -m 0755 "$SRC" "$DST"
echo "Installed: $(stat -c '%y %s bytes' $DST)"

# Restart in user session
sudo -u kiri XDG_RUNTIME_DIR=/run/user/1000 systemctl --user start lianli-daemon
echo "Daemon restarted."
