#!/usr/bin/env python3
"""P2-z's grade: per step of one arm, the server's CPU (% of one core), RSS, threads, the box's busy
share and the interface's send rate per receiver, from p2z-serve.sh's serve.tsv and p2z-load.sh's
marks.tsv, over each step's measure window; then the CPU and RSS slopes per receiver by least squares
over the steps before the knee.

    p2z-grade.py <serve.tsv> <marks.tsv> [--cores 2] [--json OUT]

The knee is the first step whose send rate per receiver falls below 98 % of the first step's, or
whose CPU reaches 95 % of the pinned cores; the steps from it on are reported and left out of the fit.
"""
import argparse
import json


def load_serve(path):
    hz, rows = 100, []
    for line in open(path):
        if line.startswith("#"):
            for kv in line[1:].split():
                if kv.startswith("hz="):
                    hz = int(kv[3:])
            continue
        if line.startswith("epoch"):
            continue
        f = line.split("\t")
        rows.append([float(f[0])] + [int(x) for x in f[1:]])
    return hz, rows


def load_marks(path):
    steps, cur = [], {}
    for line in open(path):
        if line.startswith("epoch"):
            continue
        t, ev, n = line.split("\t")
        if ev == "measure":
            cur = {"n": int(n), "t0": float(t)}
        elif ev == "end" and cur:
            cur["t1"] = float(t)
            steps.append(cur)
            cur = {}
    return steps


def fit(xs, ys):
    n = len(xs)
    if n < 2:
        return None
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    b = sxy / sxx
    a = my - b * mx
    ss = sum((y - my) ** 2 for y in ys)
    r2 = 1 - sum((y - a - b * x) ** 2 for x, y in zip(xs, ys)) / ss if ss else 1.0
    return {"slope": b, "intercept": a, "r2": r2}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("serve")
    ap.add_argument("marks")
    ap.add_argument("--cores", type=int, default=2)
    ap.add_argument("--json")
    a = ap.parse_args()
    hz, rows = load_serve(a.serve)
    out = []
    for s in load_marks(a.marks):
        w = [r for r in rows if s["t0"] <= r[0] <= s["t1"]]
        if len(w) < 5:
            continue
        r0, r1 = w[0], w[-1]
        dt = r1[0] - r0[0]
        st = {
            "n": s["n"],
            "seconds": round(dt, 1),
            "cpu_pct": 100 * (r1[1] - r0[1]) / hz / dt,
            "rss_mb": sum(r[2] for r in w) / len(w) / 1024,
            "threads": max(r[3] for r in w),
            "box_busy_pct": 100 * (r1[5] - r0[5]) / max(1, r1[6] - r0[6]),
            "tx_mbps": (r1[8] - r0[8]) * 8 / dt / 1e6,
            "tx_kpps": (r1[7] - r0[7]) / dt / 1e3,
            "rx_kpps": (r1[9] - r0[9]) / dt / 1e3,
        }
        st["tx_per_rcv_mbps"] = st["tx_mbps"] / s["n"]
        out.append(st)
    if not out:
        raise SystemExit("no complete step")
    base = out[0]["tx_per_rcv_mbps"]
    knee = None
    for st in out:
        if st["tx_per_rcv_mbps"] < 0.98 * base or st["cpu_pct"] >= 95 * a.cores:
            knee = st["n"]
            break
    good = [st for st in out if knee is None or st["n"] < knee]
    res = {
        "steps": out,
        "knee_n": knee,
        "cpu": fit([s["n"] for s in good], [s["cpu_pct"] for s in good]),
        "rss": fit([s["n"] for s in good], [s["rss_mb"] for s in good]),
    }
    print(f"{'N':>5} {'cpu%':>7} {'rss MB':>8} {'thr':>4} {'box%':>6} {'tx Mb/s':>8} {'per rcv':>8} {'tx kpps':>8}")
    for s in out:
        print(f"{s['n']:5d} {s['cpu_pct']:7.1f} {s['rss_mb']:8.1f} {s['threads']:4d} {s['box_busy_pct']:6.1f} "
              f"{s['tx_mbps']:8.1f} {s['tx_per_rcv_mbps']:8.3f} {s['tx_kpps']:8.1f}")
    for k in ("cpu", "rss"):
        f = res[k]
        if f:
            print(f"{k}: slope {f['slope']:.4f} per receiver, intercept {f['intercept']:.2f}, r2 {f['r2']:.3f}")
    print(f"knee: {knee if knee is not None else 'not reached'}")
    if a.json:
        json.dump(res, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
