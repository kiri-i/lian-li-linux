#!/usr/bin/env bash
# Cycle the 3 TL LCD modules through solid colors to verify LCD streaming.
# Each color holds 10s. Original config is restored on exit.
set -u

CONF=/home/kiri/.config/lianli/config.json
BACKUP="${HOME}/.cache/lianli-config-lcdtest-backup.json"
HOLD_SECS=10

if [ ! -f "$CONF" ]; then
  echo "ERROR: $CONF not found" >&2
  exit 1
fi

cp "$CONF" "$BACKUP"
echo "Backup -> $BACKUP"

restore() {
  echo
  echo "==> Restoring original config (GPU curve, no LCDs)"
  cp "$BACKUP" "$CONF"
  systemctl --user restart lianli-daemon
  rm -f "$BACKUP"
  echo "==> Done."
}
trap restore EXIT INT TERM

write_color_config() {
  local r=$1
  local g=$2
  local b=$3
  cat > "$CONF" <<EOF
{
  "default_fps": 30.0,
  "hid_driver": "hidapi",
  "lcds": [
    { "index": 0, "type": "color", "rgb": [$r, $g, $b], "orientation": 0 },
    { "index": 1, "type": "color", "rgb": [$r, $g, $b], "orientation": 0 },
    { "index": 2, "type": "color", "rgb": [$r, $g, $b], "orientation": 0 }
  ],
  "fan_curves": [],
  "fans": null,
  "rgb": null,
  "aio": {}
}
EOF
}

run_color() {
  local r=$1; local g=$2; local b=$3; local name=$4
  echo
  echo "============================================="
  printf "  LCD -> %-12s rgb=(%3d, %3d, %3d)\n" "$name" "$r" "$g" "$b"
  echo "============================================="
  write_color_config "$r" "$g" "$b"
  systemctl --user restart lianli-daemon
  # Wait for daemon device init (~4s) + LCD streaming setup
  sleep 6
  local secs=$HOLD_SECS
  while [ "$secs" -gt 0 ]; do
    printf "\r  hold %2ds  " "$secs"
    sleep 1
    secs=$((secs-1))
  done
  printf "\r              \r"
}

run_color 255   0   0  "RED"
run_color   0 255   0  "GREEN"
run_color   0   0 255  "BLUE"
run_color 255 255 255  "WHITE"

# trap restore handles cleanup
