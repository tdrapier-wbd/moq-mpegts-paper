#!/usr/bin/env python3
"""The media payload a TS file delivers, for T14's third source: the TS payload bytes of every PID but
the null PID, between the file's first and last PCR on the PCR PID, over that span in programme time.
Prints the total and the five largest PIDs in Mb/s.

    t14-payload.py <file.ts> [--pcr-pid N]   (default: the first PID seen carrying a PCR)
"""
import argparse
import collections


def pcr_of(p):
    if not (p[3] & 0x20) or p[4] < 7 or not (p[5] & 0x10):
        return None
    base = (p[6] << 25) | (p[7] << 17) | (p[8] << 9) | (p[9] << 1) | (p[10] >> 7)
    return (base * 300 + (((p[10] & 1) << 8) | p[11])) / 27e6


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ts")
    ap.add_argument("--pcr-pid", type=int)
    a = ap.parse_args()
    pay = collections.Counter()
    first = last = None
    pcr_pid = a.pcr_pid
    pending = collections.Counter()
    with open(a.ts, "rb") as f:
        while (p := f.read(188)) and len(p) == 188:
            if p[0] != 0x47:
                continue
            pid = ((p[1] & 0x1F) << 8) | p[2]
            afc = (p[3] >> 4) & 3
            t = pcr_of(p) if afc in (2, 3) else None
            if t is not None and pcr_pid is None:
                pcr_pid = pid
            if t is not None and pid == pcr_pid:
                if first is None:
                    first = t
                else:
                    pay.update(pending)
                last = t
                pending.clear()
            if first is None or pid == 0x1FFF or afc not in (1, 3):
                continue
            pending[pid] += 184 - (1 + p[4] if afc == 3 else 0)
    span = (last - first) if first is not None else 0
    if span <= 0:
        raise SystemExit("no PCR span")
    total = sum(pay.values()) * 8 / span
    top = " ".join(f"{pid}:{v * 8 / span / 1e6:.3f}" for pid, v in pay.most_common(5))
    print(f"payload_bps={total:.0f} span_s={span:.3f} pcr_pid={pcr_pid} top_mbps {top}")


if __name__ == "__main__":
    main()
