#!/usr/bin/env bash
# Live monitor for TL fan RPM and GPU temp/util.
# Polls every 2s. Press Ctrl-C to exit. Optional CSV log via $1.
set -u

SOCK=/run/user/1000/lianli-daemon.sock
DEV_TL=hid:0416:7372:3-10.4.3
LOG=${1:-}

if [ -n "$LOG" ]; then
  echo "ts,gpu_temp,gpu_util,fan1,fan2,fan3" > "$LOG"
  echo "Logging to $LOG"
fi

printf "%-19s  %5s %5s   %5s %5s %5s\n" "timestamp" "tempC" "util%" "fan1" "fan2" "fan3"
printf -- "------------------------------------------------------\n"

while true; do
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  gpu=$(nvidia-smi --query-gpu=temperature.gpu,utilization.gpu --format=csv,noheader,nounits 2>/dev/null | tr -d ' ')
  temp=${gpu%,*}
  util=${gpu#*,}

  rpms=$(echo '{"id":1,"method":"GetTelemetry"}' \
    | socat -t 2 - UNIX-CONNECT:"$SOCK" 2>/dev/null \
    | jq -r ".data.fan_rpms[\"$DEV_TL\"] | @csv" 2>/dev/null)
  f1=$(echo "$rpms" | cut -d, -f1)
  f2=$(echo "$rpms" | cut -d, -f2)
  f3=$(echo "$rpms" | cut -d, -f3)

  printf "%-19s  %5s %5s   %5s %5s %5s\n" "$ts" "$temp" "$util" "$f1" "$f2" "$f3"

  if [ -n "$LOG" ]; then
    echo "$ts,$temp,$util,$f1,$f2,$f3" >> "$LOG"
  fi

  sleep 2
done
