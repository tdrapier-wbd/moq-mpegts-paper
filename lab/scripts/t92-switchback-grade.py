#!/usr/bin/env python3
"""Grade T92's reproduction: each switch to importer B's copy and return to A's, from the export's
take-overs, with the meter's continuity errors, PCR steps and largest wait after the switch (until
the return) and in the 10 s after the return.

Usage: t92-switchback-grade.py <run dir with a.log, export.log, x.jsonl>
"""
import datetime as dt
import json
import math
import re
import sys

ANSI = re.compile(r"\x1b\[[0-9;]*m")
TAKE = re.compile(r'took over the release .*identity=Some\(Identity\("(\w+)"\)\)')


def ts(s):
    return dt.datetime.strptime(s[:26], "%Y-%m-%dT%H:%M:%S.%f").replace(tzinfo=dt.timezone.utc).timestamp()


def main():
    d = sys.argv[1]
    ida = next(m.group(1) for line in open(f"{d}/a.log") if (m := re.search(r"publisher identity identity=(\w+)", ANSI.sub("", line))))
    lines = (ANSI.sub("", line) for line in open(f"{d}/export.log"))
    takes = [(ts(line.split()[0]), m.group(1)) for line in lines if (m := TAKE.search(line))]
    meter = [json.loads(line) for line in open(f"{d}/x.jsonl")]

    def errs(a, b):
        cc = sum(sum(r["pids"].values()) for r in meter if r["ev"] == "cc" and a <= r["t"] < b)
        pcr = [round(r["step_ms"]) for r in meter if r["ev"] == "pcr" and a <= r["t"] < b]
        gap = max([r["ms"] for r in meter if r["ev"] == "gap" and a <= r["t"] < b], default=0)
        return f"cc {cc:3d}  pcr {pcr}  wait>{gap:.0f}ms" if gap else f"cc {cc:3d}  pcr {pcr}"

    print("identity A", ida, " take-overs", len(takes))
    for (t1, i1), (t2, i2) in zip(takes, takes[1:]):
        if i1 != ida and i2 == ida:
            switch = errs(math.floor(t1), math.floor(t2))
            ret = errs(math.floor(t2), t2 + 10)
            print(f"dwell {t2 - t1:6.2f} s   after switch: {switch:34s}  after return: {ret}")
    starts = [r["t"] for r in meter if r["ev"] == "open"]
    print("meter opens", len(starts), " eofs", sum(r["ev"] == "eof" for r in meter))


if __name__ == "__main__":
    main()
