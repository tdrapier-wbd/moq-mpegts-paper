#!/usr/bin/env python3
"""Write a TS file to stdout in real time by its PCR, on whichever PID carries it.

`tsp -P regulate --pcr-synchronous` locks to the first PCR PID and, once the PCR moves, sends the
rest at once; P2-o's fixture moves it. The PCR timeline must stay continuous across the move, as
the fixture's does.

Usage: p2o-feed.py IN
"""
import sys
import time

TS = 188


def pcr(p):
    if not (p[3] >> 4) & 2 or p[4] < 7 or not p[5] & 0x10:
        return None
    b = p[6:12]
    return ((b[0] << 25) | (b[1] << 17) | (b[2] << 9) | (b[3] << 1) | (b[4] >> 7)) * 300 + (((b[4] & 1) << 8) | b[5])


def main():
    out = sys.stdout.buffer
    start = first = None
    pending = bytearray()
    with open(sys.argv[1], "rb") as f:
        while (p := f.read(TS)) and len(p) == TS:
            v = pcr(p)
            if v is not None:
                if first is None:
                    start, first = time.monotonic(), v
                wait = start + (v - first) % ((1 << 33) * 300) / 27e6 - time.monotonic()
                if wait > 0:
                    time.sleep(wait)
                out.write(pending)
                out.flush()
                pending.clear()
            pending += p
    out.write(pending)
    out.flush()


if __name__ == "__main__":
    main()
