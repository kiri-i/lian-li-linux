#!/usr/bin/env bash
# Combine GPU temp and utilization into a single "thermal pressure" value.
# Used as fan curve input for lianli-daemon's command sensor source.
#
# Mapping: util 0% -> 30°C equivalent, util 100% -> 80°C equivalent.
# Output max(actual_temp, util_equivalent_temp).
#
# This gives:
#  - quiet at true idle (low temp + low util)
#  - early ramp-up when load starts (util spikes before temp)
#  - sustained cooling after load drops while temp is still high
set -u

read -r T U < <(nvidia-smi --query-gpu=temperature.gpu,utilization.gpu --format=csv,noheader,nounits 2>/dev/null | tr -d ' ' | tr ',' ' ')

if [ -z "${T:-}" ] || [ -z "${U:-}" ]; then
  # Safety fallback: mid-range value so fans don't go wild on parse failure.
  echo 50
  exit 0
fi

P=$(( U * 50 / 100 + 30 ))

if [ "$T" -gt "$P" ]; then
  echo "$T"
else
  echo "$P"
fi
