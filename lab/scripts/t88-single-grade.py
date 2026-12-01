#!/usr/bin/env python3
"""Grade one UDP transport-stream leg live, keeping counters only (no media is written).

Listens on a UDP port for datagrams of 188-byte TS packets. Per interval it counts datagrams,
packets, sync-byte losses and continuity errors (a payload-bearing packet whose counter is neither
the last plus one nor a single duplicate, null PID excluded), and the longest silence between two
datagrams. Prints one JSON line per interval with the interval's counts and the running totals; a
silence spanning a whole interval prints a line with no datagrams.

Usage: t88-single-grade.py [--port 5000] [--interval-s 60] [--seconds N]
"""

import argparse
import json
import socket
import time

TS = 188
NULL_PID = 0x1FFF


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=5000)
    ap.add_argument("--interval-s", type=float, default=60)
    ap.add_argument("--seconds", type=float, default=0)
    a = ap.parse_args()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
    sock.bind(("0.0.0.0", a.port))
    sock.settimeout(0.5)

    last_cc = {}
    dup_seen = set()
    keys = ("datagrams", "packets", "sync_errors", "cc_errors")
    total = dict.fromkeys(keys, 0)
    iv = dict.fromkeys(keys, 0)
    iv_max_gap = 0.0
    total_max_gap = 0.0
    last_arrival = None
    start = time.monotonic()
    iv_end = start + a.interval_s

    def flush():
        nonlocal iv, iv_max_gap
        line = {"utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
        line.update(iv)
        line["max_gap_ms"] = round(iv_max_gap * 1000, 1)
        line["total"] = dict(total, max_gap_ms=round(total_max_gap * 1000, 1))
        print(json.dumps(line), flush=True)
        iv = dict.fromkeys(keys, 0)
        iv_max_gap = 0.0

    while True:
        now = time.monotonic()
        if now >= iv_end:
            flush()
            iv_end += a.interval_s
        if a.seconds and now - start >= a.seconds:
            break
        try:
            data = sock.recv(65536)
        except socket.timeout:
            if last_arrival is not None:
                gap = time.monotonic() - last_arrival
                iv_max_gap = max(iv_max_gap, gap)
                total_max_gap = max(total_max_gap, gap)
            continue
        t = time.monotonic()
        if last_arrival is not None:
            gap = t - last_arrival
            iv_max_gap = max(iv_max_gap, gap)
            total_max_gap = max(total_max_gap, gap)
        last_arrival = t
        iv["datagrams"] += 1
        total["datagrams"] += 1
        for off in range(0, len(data) - TS + 1, TS):
            iv["packets"] += 1
            total["packets"] += 1
            if data[off] != 0x47:
                iv["sync_errors"] += 1
                total["sync_errors"] += 1
                continue
            pid = ((data[off + 1] & 0x1F) << 8) | data[off + 2]
            afc = (data[off + 3] >> 4) & 0x3
            if pid == NULL_PID or not afc & 0x1:
                continue
            cc = data[off + 3] & 0xF
            prev = last_cc.get(pid)
            last_cc[pid] = cc
            if prev is None or cc == (prev + 1) & 0xF:
                dup_seen.discard(pid)
            elif cc == prev and pid not in dup_seen:
                dup_seen.add(pid)
            else:
                dup_seen.discard(pid)
                iv["cc_errors"] += 1
                total["cc_errors"] += 1
    flush()


if __name__ == "__main__":
    main()
