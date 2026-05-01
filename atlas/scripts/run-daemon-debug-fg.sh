#!/usr/bin/env bash
# Stop the systemd user daemon and run the daemon in foreground with debug
# logging. Press Ctrl-C to stop. Restart the systemd unit with:
#   systemctl --user start lianli-daemon
set -u

systemctl --user stop lianli-daemon || true
sleep 1

XDG_RUNTIME_DIR=/run/user/1000 RUST_LOG=info,lianli_daemon=debug,lianli_devices::tl_lcd=debug,lianli_media=debug /usr/bin/lianli-daemon
