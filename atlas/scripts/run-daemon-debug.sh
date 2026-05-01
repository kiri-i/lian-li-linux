#!/usr/bin/env bash
set -u
LOG="${HOME}/.cache/lianli-daemon.log"
DAEMON="${HOME}/Code/PJ/lian-li-linux/lian-li-linux-private/target/release/lianli-daemon"

pgrep -x lianli-daemon | xargs -r kill 2>/dev/null
sleep 1

# debug log to see fan curve evaluation
RUST_LOG=debug "$DAEMON" > "$LOG" 2>&1 &
PID=$!
echo "Started lianli-daemon PID=$PID, logging to $LOG"

# wait long enough for fan loop iterations
sleep 20

echo
echo "=== daemon still running? ==="
if kill -0 "$PID" 2>/dev/null; then
  echo "yes (PID=$PID)"
else
  echo "NO - daemon exited"
fi

echo
echo "=== fan_controller log lines ==="
grep -aE 'fan_controller|tl_fan.*set|set_fan_speed|set_port_speed|Fan [0-9].*Temp' "$LOG" | tail -30

echo
echo "=== TL Fan tachometer reads ==="
grep -aE 'tl_fan.*RPM|tl_fan.*tach' "$LOG" | tail -10

echo
echo "=== warnings/errors ==="
grep -aiE ' WARN |ERROR' "$LOG" | tail -10

echo
echo "=== stopping ==="
kill "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
echo "done"
