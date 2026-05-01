#!/usr/bin/env bash
set -u
LOG="${HOME}/.cache/lianli-daemon.log"
DAEMON="${HOME}/Code/PJ/lian-li-linux/lian-li-linux-private/target/release/lianli-daemon"

# Stop any leftover daemon (use exact match to avoid killing this script)
pgrep -x lianli-daemon | xargs -r kill 2>/dev/null
sleep 1

RUST_LOG=info "$DAEMON" > "$LOG" 2>&1 &
PID=$!
echo "Started lianli-daemon PID=$PID, logging to $LOG"

# wait for device init
sleep 10

echo
echo "=== daemon still running? ==="
if kill -0 "$PID" 2>/dev/null; then
  echo "yes (PID=$PID)"
else
  echo "NO - daemon exited"
fi

echo
echo "=== last 80 lines ==="
tail -n 80 "$LOG"

echo
echo "=== stopping daemon ==="
kill "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
echo "done"
