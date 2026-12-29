#!/usr/bin/env python3
"""Meter a TS stream on stdin as it arrives, for T91: gaps, continuity errors, PCR steps.

Writes JSON lines to --out: `open` at start; `gap` for each wait between reads over --gap-ms
(start and end in Unix seconds); `cc` per second with continuity errors (PID and count); `pcr`
for each PCR that steps back, or forward by over --jump-ms, on its PID; `sum` every --interval-s
(packets, bytes, largest gap); `eof` with the last data's time. Null packets carry no continuity.
"""
import argparse
import json
import sys
import time

P = 188
WRAP = (1 << 33) * 300


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--gap-ms", type=float, default=40.0)
    ap.add_argument("--jump-ms", type=float, default=500.0)
    ap.add_argument("--interval-s", type=float, default=10.0)
    a = ap.parse_args()
    out = open(a.out, "a", buffering=1)

    def emit(**kv):
        kv["name"] = a.name
        out.write(json.dumps(kv) + "\n")

    src = sys.stdin.buffer
    emit(ev="open", t=time.time())
    last_cc, last_pcr = {}, {}
    cc_sec, cc_counts = None, {}
    pkts = nbytes = 0
    max_gap = 0.0
    next_sum = time.time() + a.interval_s
    last_data = None
    rest = b""
    while True:
        chunk = src.read1(65536)
        now = time.time()
        if not chunk:
            break
        if last_data is not None:
            gap = (now - last_data) * 1000
            if gap > a.gap_ms:
                emit(ev="gap", start=last_data, end=now, ms=round(gap, 1))
            max_gap = max(max_gap, gap)
        last_data = now
        buf = rest + chunk
        i = 0
        n = len(buf)
        while i + P <= n:
            if buf[i] != 0x47:
                j = buf.find(b"\x47", i + 1)
                if j < 0:
                    i = n
                    break
                i = j
                continue
            b1, b2, b3 = buf[i + 1], buf[i + 2], buf[i + 3]
            pid = ((b1 & 0x1F) << 8) | b2
            afc = (b3 >> 4) & 3
            cc = b3 & 15
            if pid != 0x1FFF:
                disc = False
                if afc & 2 and buf[i + 4] > 0:
                    flags = buf[i + 5]
                    disc = bool(flags & 0x80)
                    if disc:
                        emit(ev="disc", t=now, pid=pid)
                        # An adaptation-only marker carries the counter its PID continues from.
                        last_cc[pid] = cc
                    if flags & 0x10 and buf[i + 4] >= 7:
                        p = buf[i + 6 : i + 12]
                        base = (p[0] << 25) | (p[1] << 17) | (p[2] << 9) | (p[3] << 1) | (p[4] >> 7)
                        pcr = base * 300 + (((p[4] & 1) << 8) | p[5])
                        prev = last_pcr.get(pid)
                        if prev is not None and not disc:
                            d = (pcr - prev) % WRAP
                            if d > WRAP // 2:
                                emit(ev="pcr", t=now, pid=pid, step_ms=round((d - WRAP) / 27000, 3))
                            elif d / 27000 > a.jump_ms:
                                emit(ev="pcr", t=now, pid=pid, step_ms=round(d / 27000, 3))
                        last_pcr[pid] = pcr
                if afc & 1:
                    prev = last_cc.get(pid)
                    if prev is not None and not disc and cc != prev and cc != (prev + 1) & 15:
                        sec = int(now)
                        if cc_sec is not None and sec != cc_sec and cc_counts:
                            emit(ev="cc", t=cc_sec, pids=cc_counts)
                            cc_counts = {}
                        cc_sec = sec
                        cc_counts[str(pid)] = cc_counts.get(str(pid), 0) + 1
                    last_cc[pid] = cc
            pkts += 1
            i += P
        rest = buf[i:]
        nbytes += len(chunk)
        if now >= next_sum:
            if cc_counts and cc_sec is not None and int(now) != cc_sec:
                emit(ev="cc", t=cc_sec, pids=cc_counts)
                cc_counts = {}
            emit(ev="sum", t=now, pkts=pkts, bytes=nbytes, max_gap_ms=round(max_gap, 1))
            pkts = nbytes = 0
            max_gap = 0.0
            next_sum = now + a.interval_s
    if cc_counts:
        emit(ev="cc", t=cc_sec, pids=cc_counts)
    emit(ev="eof", t=time.time(), last_data=last_data)


if __name__ == "__main__":
    main()
