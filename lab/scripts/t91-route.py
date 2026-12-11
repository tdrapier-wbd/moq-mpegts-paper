#!/usr/bin/env python3
"""Which relay carries each T91 export: bytes from each relay port to each local socket over a short
capture, the socket named by the export that owns it. Run on the exports' host with sudo.

Usage: t91-route.py RELAY_IP PORT... [--seconds 3]   prints one JSON line.
"""
import argparse
import collections
import json
import re
import subprocess
import time


def owners():
    """Local UDP port -> the owning process's T91 export name (broadcast, and one relay or two)."""
    names = {}
    ss = subprocess.run(["ss", "-uanpH"], capture_output=True, text=True).stdout
    for line in ss.splitlines():
        m = re.search(r":(\d+)\s+\S+\s+users:\(\(\"[^\"]+\",pid=(\d+)", line)
        if not m:
            continue
        port, pid = m.groups()
        try:
            argv = open(f"/proc/{pid}/cmdline", "rb").read().split(b"\0")
        except OSError:
            continue
        argv = [x.decode(errors="replace") for x in argv]
        b = next((argv[i + 1] for i, x in enumerate(argv[:-1]) if x == "--broadcast"), "")
        if not b.startswith("t91.") or "export" not in argv:
            continue
        names[port] = b.split(".", 1)[1] + ("2" if "--cluster-connect" in argv else "1")
    return names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("relay_ip")
    ap.add_argument("ports", nargs="+")
    ap.add_argument("--seconds", type=float, default=3.0)
    a = ap.parse_args()
    flt = f"src host {a.relay_ip} and (" + " or ".join(f"src port {p}" for p in a.ports) + ")"
    t = time.time()
    cap = subprocess.run(["timeout", str(a.seconds), "tcpdump", "-n", "-q", "-l", "-i", "ens5", flt],
                         capture_output=True, text=True).stdout
    by = collections.Counter()
    for line in cap.splitlines():
        m = re.search(r"\.(\d+) > [\d.]+\.(\d+): UDP, length (\d+)", line)
        if m:
            by[(m.group(1), m.group(2))] += int(m.group(3))
    names = owners()
    route = {}
    for (rport, lport), n in by.items():
        name = names.get(lport, f"port{lport}")
        route.setdefault(name, {})[rport] = round(n * 8 / a.seconds / 1e6, 3)
    print(json.dumps({"ev": "route", "t": t, "mbps": route}))


if __name__ == "__main__":
    main()
