#!/usr/bin/env python3
"""Grade a T93 Part B2 hand-off capture (tcpdump on loopback, UDP to the lane's hand-off port).

  t93-feed2-grade.py CAPTURE.pcap [--window NAME:FROM:TO ...] [--gap-ms 200]

Prints every gap between datagrams longer than --gap-ms (wall time, from the pcap), then for each
window (seconds from the first datagram; TO may be empty for the end) writes NAME.ts beside the
capture and reports its PAT, every distinct PMT section, per-PID packets, continuity errors and
largest PCR interval, and the rate of each PCR segment (a segment ends where the PCR steps back or
forward by more than 40 ms; each step is listed with whether discontinuity_indicator marks it).
"""

import argparse
import importlib.util
import json
import os
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("t93grade", os.path.join(HERE, "t93-grade.py"))
g = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(g)

TS = 188


def datagrams(path):
    with open(path, "rb") as f:
        magic = f.read(24)[:4]
        endian = "<" if magic in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1") else ">"
        nano = magic in (b"\x4d\x3c\xb2\xa1", b"\xa1\xb2\x3c\x4d")
        while True:
            hdr = f.read(16)
            if len(hdr) < 16:
                return
            sec, frac, incl, _ = struct.unpack(endian + "IIII", hdr)
            frame = f.read(incl)
            ihl = (frame[14] & 0x0F) * 4
            yield sec + frac / (1e9 if nano else 1e6), frame[14 + ihl + 8 :]


def segments(path):
    """PCR segments on the PCR PID with their rates, and the steps between them."""
    first = last = None
    segs, steps = [], []
    for i, p in enumerate(g.packets(path)):
        v = g.pcr(p)
        if v is None:
            continue
        if last is not None:
            d = (v - last[1]) / 27000.0
            if d < 0 or d > 40:
                disc = bool(p[5] & 0x80)
                steps.append({"packet": i, "ms": round(d, 1), "discontinuity_indicator": disc})
                segs.append((first, last))
                first = (i, v)
        else:
            first = (i, v)
        last = (i, v)
    if first:
        segs.append((first, last))
    out = []
    for a, b in segs:
        if b[1] > a[1]:
            out.append(
                {
                    "seconds": round((b[1] - a[1]) / 27e6, 1),
                    "rate": round((b[0] - a[0]) * TS * 8 / ((b[1] - a[1]) / 27e6)),
                }
            )
    return out, steps


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pcap")
    ap.add_argument("--window", action="append", default=[])
    ap.add_argument("--gap-ms", type=float, default=200.0)
    a = ap.parse_args()
    wins = []
    here = os.path.dirname(a.pcap) or "."
    for w in a.window:
        name, lo, hi = w.split(":")
        wins.append((name, float(lo), float(hi) if hi else float("inf"), open(os.path.join(here, name + ".ts"), "wb")))
    t0 = prev = None
    gaps = []
    for t, data in datagrams(a.pcap):
        if t0 is None:
            t0 = prev = t
        if (t - prev) * 1000 > a.gap_ms:
            gaps.append({"at_s": round(prev - t0, 3), "ms": round((t - prev) * 1000, 1)})
        prev = t
        for _, lo, hi, f in wins:
            if lo <= t - t0 < hi:
                f.write(data)
    print(json.dumps({"capture_s": round(prev - t0, 1), "start_epoch": t0, "gaps": gaps}))
    for name, _, _, f in wins:
        f.close()
        pmt, progs = g.read_pmt(f.name)
        stats, total, rate = g.pid_stats(f.name)
        segs, steps = segments(f.name)
        pmt_pid = progs[0][1] if progs else None
        res = {
            "window": name,
            "pat": progs,
            "pmt_sections": g.all_pmts(f.name, pmt_pid) if pmt_pid else [],
            "pids": {hex(p): [s["pkts"], s["cc_err"], round(s["max_pcr_ms"], 1)] for p, s in sorted(stats.items())},
            "null_share": round(stats.get(g.NULL, {"pkts": 0})["pkts"] / max(total, 1), 4),
            "segments": segs,
            "pcr_steps": steps,
        }
        print(json.dumps(res))


if __name__ == "__main__":
    main()
