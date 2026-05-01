#!/usr/bin/env bash
# Step through fixed duty cycles on TL Fan port0 to verify physical fan response.
# Each step holds 15s — listen for fan speed/sound changes between steps.
# Original config is restored on exit (Ctrl-C safe).
set -u

CONF=/home/kiri/.config/lianli/config.json
BACKUP="${HOME}/.cache/lianli-config-test-backup.json"
DEVICE_ID="hid:0416:7372:3-10.4.3"
HOLD_SECS=15

if [ ! -f "$CONF" ]; then
  echo "ERROR: $CONF not found" >&2
  exit 1
fi

cp "$CONF" "$BACKUP"
echo "Backup -> $BACKUP"

restore() {
  echo
  echo "==> Restoring original config (GPU curve)"
  cp "$BACKUP" "$CONF"
  systemctl --user restart lianli-daemon
  rm -f "$BACKUP"
  echo "==> Done. Run 'systemctl --user status lianli-daemon' to verify."
}
trap restore EXIT INT TERM

write_config() {
  local pwm=$1
  cat > "$CONF" <<EOF
{
  "default_fps": 30.0,
  "hid_driver": "hidapi",
  "lcds": [],
  "fan_curves": [],
  "fans": {
    "speeds": [
      { "device_id": "$DEVICE_ID", "speeds": [$pwm, 0, 0, 0] }
    ],
    "update_interval_ms": 1000
  },
  "rgb": null,
  "aio": {}
}
EOF
}

read_rpm() {
  printf '{"method":"GetTelemetry"}\n' \
    | socat -t 2 - "UNIX-CONNECT:/run/user/$(id -u)/lianli-daemon.sock" 2>/dev/null \
    | jq -c ".data.fan_rpms[\"$DEVICE_ID\"] // \"?\"" 2>/dev/null \
    || echo "?"
}

countdown() {
  local secs=$1
  while [ "$secs" -gt 0 ]; do
    printf "\r  hold %2ds | RPM=%s             " "$secs" "$(read_rpm)"
    sleep 2
    secs=$((secs-2))
  done
  printf "\r                                                                    \r"
}

run_step() {
  local pwm=$1
  local pct=$2
  echo
  echo "============================================="
  printf "  Setting TL fans to %3s%% (PWM=%3d)\n" "$pct" "$pwm"
  echo "============================================="
  write_config "$pwm"
  systemctl --user restart lianli-daemon
  # Wait for daemon device init (~4s) before duty applies
  sleep 6
  countdown "$HOLD_SECS"
  printf "  -> final RPM = %s\n" "$(read_rpm)"
}

# 0%, 25%, 50%, 75%, 100%
run_step 0   0
run_step 64  25
run_step 128 50
run_step 191 75
run_step 255 100

# trap restore handles the cleanup
