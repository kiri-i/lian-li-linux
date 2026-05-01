#!/usr/bin/env python3
"""Query lianli-daemon over its Unix IPC socket and print fan RPMs.

Usage:
  python3 probe-rpm.py            # one-shot
  python3 probe-rpm.py --watch    # poll every 2s
  python3 probe-rpm.py --raw      # dump full telemetry JSON
"""
import json
import os
import socket
import sys
import time

SOCK = f"/run/user/{os.getuid()}/lianli-daemon.sock"


def call(method: str, params=None):
    s = socket.socket(socket.AF_UNIX)
    s.connect(SOCK)
    req = {"method": method}
    if params is not None:
        req["params"] = params
    s.sendall((json.dumps(req) + "\n").encode())
    f = s.makefile("rb")
    line = f.readline()
    s.close()
    if not line:
        raise RuntimeError("daemon closed connection")
    return json.loads(line)


def fmt_rpms(resp):
    out = []
    fan_rpms = (resp.get("data") or {}).get("fan_rpms") or {}
    for dev_id, rpms in sorted(fan_rpms.items()):
        out.append(f"  {dev_id:48s} -> {rpms}")
    return "\n".join(out) if out else "  (no fan_rpms in telemetry)"


def main():
    raw = "--raw" in sys.argv
    watch = "--watch" in sys.argv

    if raw:
        resp = call("GetTelemetry")
        print(json.dumps(resp, indent=2, ensure_ascii=False))
        return

    if watch:
        try:
            while True:
                resp = call("GetTelemetry")
                ts = time.strftime("%H:%M:%S")
                print(f"[{ts}]")
                print(fmt_rpms(resp))
                print()
                time.sleep(2)
        except KeyboardInterrupt:
            return
    else:
        resp = call("GetTelemetry")
        print(fmt_rpms(resp))


if __name__ == "__main__":
    main()
