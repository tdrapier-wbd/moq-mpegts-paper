#!/usr/bin/env python3
"""Grade T91: per event window, each export's largest wait, CC errors, PCR steps, exits.

Usage: t91-grade.py <dir with pt1|pt2|ma1|ma2.jsonl and route.jsonl> <events.txt>
"""
import datetime as dt
import json
import sys

EXPORTS = ["pt2", "pt1", "ma2", "ma1"]
PRE, POST, BASELINE = 5, 60, 900


def ts(s):
    return dt.datetime.strptime(s[:23], "%Y-%m-%dT%H:%M:%S.%f").replace(tzinfo=dt.timezone.utc).timestamp()


def load(path):
    recs = [json.loads(line) for line in open(path)]
    for r in recs:
        r.setdefault("t", r.get("end"))
    return recs


def main():
    d, evpath = sys.argv[1], sys.argv[2]
    events = []
    for line in open(evpath):
        p = line.split()
        if len(p) >= 5 and p[1] == "event":
            events.append((ts(p[0]), p[2].split("=")[1], p[3], p[4]))
    data = {e: load(f"{d}/{e}.jsonl") for e in EXPORTS}
    routes = load(f"{d}/route.jsonl")
    first = events[0][0]
    base = {}
    for e, recs in data.items():
        quiet = (r["max_gap_ms"] for r in recs if r["ev"] == "sum" and first - BASELINE <= r["t"] < first - PRE)
        base[e] = max(quiet, default=0)
    print("baseline (largest wait, 15 min before the first event):", {e: base[e] for e in EXPORTS})
    win_t = []
    for t, rnd, kind, relay in events:
        win_t.append((t - PRE, t + POST))
        route = min(routes, key=lambda r: abs(r["t"] - (t - 10)) if r["t"] < t else 1e12)
        rt = {e: route["mbps"].get(e, {}) for e in ("pt2", "ma2")}
        print(f"\nround {rnd} {kind} {relay}  route@{route['t'] - t:+.0f}s pt2={rt['pt2']} ma2={rt['ma2']}")
        for e in EXPORTS:
            w = [r for r in data[e] if t - PRE <= r["t"] <= t + POST]
            gaps = [r["ms"] for r in w if r["ev"] == "gap"]
            mx = max([r["max_gap_ms"] for r in w if r["ev"] == "sum"] + gaps, default=0)
            cc = sum(sum(r["pids"].values()) for r in w if r["ev"] == "cc")
            pcr = [round(r["step_ms"]) for r in w if r["ev"] == "pcr"]
            ex = [r["ev"] for r in w if r["ev"] in ("eof", "open")]
            flag = " >base" if mx > base[e] else ""
            print(f"  {e}: max wait {mx:.0f} ms{flag}  cc {cc}  pcr {pcr}  exits {ex}")
    print("\noutside every event window:")
    for e in EXPORTS:
        out = [r for r in data[e] if r["ev"] != "sum" and not any(a <= r["t"] <= b for a, b in win_t)]
        for r in out:
            r2 = dict(r)
            r2["utc"] = dt.datetime.fromtimestamp(r["t"], dt.timezone.utc).strftime("%m-%d %H:%M:%S")
            r2.pop("t")
            r2.pop("name", None)
            print(f"  {e}: {r2}")


if __name__ == "__main__":
    main()
