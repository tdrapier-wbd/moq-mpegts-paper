#!/usr/bin/env python3
"""Grade a T37 Part B run directory (written by t37b-rig.sh) against criteria B1-B9.

usage: t37b-grade.py <out dir>

Times are all `time.time()` / `$EPOCHREALTIME` seconds, one clock domain: the decision stamp
(decisions.tsv), the proxy's request log, and the recorder's write profile. A subscriber's
last media byte is the end of the last unbroken run of writes carrying real media: a run is
broken by a gap over GAP seconds, and a run counts as media from MEDIA bytes up. A lone small
flush after the session ended therefore cannot stand for the stream's end (T37 Part A, Corrections).
"""
import json
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path

GAP, MEDIA = 1.5, 100_000
D = Path(sys.argv[1])


def rows(name):
    p = D / name
    return [l.rstrip("\n").split("\t") for l in p.read_text().splitlines() if l.strip()] if p.exists() else []


decisions = {}
for k, v in rows("decisions.tsv"):
    decisions.setdefault(k, float(v))
runs = {r[0]: dict(label=r[0], arm=r[1], cad=r[2], kid=r[3], note=r[4] if len(r) > 4 else "") for r in rows("runs.tsv")}
proxy = [json.loads(l) for l in (D / "proxy.jsonl").read_text().splitlines() if l.strip()]
lastbyte = {}
for l in (D / "lastbyte.jsonl").read_text().splitlines():
    if l.strip():
        r = json.loads(l)
        lastbyte[r["mark"]] = r
cc = {r[0]: int(r[1]) for r in rows("cc.tsv")}


def runs_of(rec):
    """[(start, end, bytes)] of unbroken write runs from a recorder's profile."""
    prof = rec.get("profile") or []
    out, start, prev, prevb, startb = [], None, None, 0, 0
    for t, cum in prof:
        if prev is None or t - prev > GAP:
            if prev is not None:
                out.append((start, prev, prevb - startb))
            start, startb = t, prevb
        prev, prevb = t, cum
    if prev is not None:
        out.append((start, prev, prevb - startb))
    return out


def last_media(label):
    rec = lastbyte.get(label)
    if not rec:
        return None
    media = [r for r in runs_of(rec) if r[2] >= MEDIA]
    return media[-1][1] if media else None


def first_media(label):
    rec = lastbyte.get(label)
    return rec.get("first_write") if rec and rec.get("bytes", 0) >= MEDIA else None


def max_gap(label):
    rec = lastbyte.get(label)
    prof = rec.get("profile") if rec else None
    if not prof or len(prof) < 2:
        return None
    return max(b[0] - a[0] for a, b in zip(prof, prof[1:]))


def sessions(kid, since, until=1e18):
    """Session ids of a key, in connect order, between two wall times."""
    return [e["session"] for e in proxy if e["event"] == "connect" and e["kid"] == kid and since <= e["wall"] < until]


def events(session):
    return [e for e in proxy if e["session"] == session]


def phase_and_detect(session, t0):
    """(phase, detect): seconds since the session's last check before t0; first check after it."""
    ev = [e for e in events(session) if e["event"] in ("connect", "revalidate", "attach")]
    before = [e["wall"] for e in ev if e["wall"] <= t0]
    after = [e for e in ev if e["wall"] > t0]
    return (t0 - before[-1] if before else None, after[0]["wall"] - t0 if after else None)


def stats(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return "n=0"
    return f"n={len(xs)} min {min(xs):.3f} med {st.median(xs):.3f} max {max(xs):.3f}"


verdict = {}
print(f"# T37 Part B grade of {D.name}\n")

# ---------------------------------------------------------------- B1: D2, D3a, D3b, per cadence
print("## D2 / D3: teardown = (cadence - phase) + overhead\n")
print("| arm | cadence | n | teardown min / med / max (s) | max / cadence | overhead min / med / max (s) | close after detection (med s) | kept-affiliate CC errors |")
print("|---|---|---|---|---|---|---|---|")
groups = defaultdict(list)
for r in runs.values():
    if r["arm"] in ("D2", "D3a", "D3b"):
        groups[(r["arm"], r["cad"])].append(r)
b1_over = []
for (arm, cd), rs in sorted(groups.items(), key=lambda kv: (kv[0][0], float(kv[0][1]))):
    td, ov, cl, ccs = [], [], [], []
    for r in rs:
        t0 = decisions.get(r["label"])
        end = last_media(r["label"] + "-A")
        reset = decisions.get(r["label"] + ".reset", t0)
        ss = sessions("affa", reset)
        if t0 is None or end is None or not ss:
            continue
        ph, det = phase_and_detect(ss[0], t0)
        td.append(end - t0)
        if ph is not None:
            ov.append(end - t0 - (float(cd) - ph))
            b1_over.append(ov[-1])
        if det is not None:
            cl.append(end - (t0 + det))
        ccs.append(cc.get(r["label"] + "-C"))
    print(f"| {arm} | {cd} | {len(td)} | {stats(td)[4:]} | {max(td) / float(cd):.2f} | {stats(ov)[4:]} | {st.median(cl):.3f} | {ccs} |"
          if td else f"| {arm} | {cd} | 0 | | | | | |")
if b1_over:
    verdict["B1"] = f"max overhead {max(b1_over):.3f} s over {len(b1_over)} runs -> {'PASS' if max(b1_over) <= 0.5 else 'FAIL'} (<= 0.5 s)"

# ---------------------------------------------------------------- B2: D7
print("\n## D7: six sessions, one affiliate, cadence 5 s\n")
b2 = []
for r in [r for r in runs.values() if r["arm"] == "D7"]:
    t0 = decisions[r["label"]]
    reset = decisions[r["label"] + ".reset"]
    ss = sessions("affa", reset, t0)
    print(f"{r['label']}: {len(ss)} sessions")
    for i, s in enumerate(ss, 1):
        end = last_media(f"{r['label']}-s{i}")
        ph, det = phase_and_detect(s, t0)
        if end is None:
            print(f"  s{i}: no media")
            continue
        b2.append(end - t0)
        print(f"  s{i}: teardown {end - t0:.3f} s, phase {ph:.3f}, predicted {5 - ph + 0.11:.3f}  ({(end - t0) / 5:.2f} cadences)")
    print(f"  kept affiliate CC errors: {cc.get(r['label'] + '-C')}")
if b2:
    verdict["B2"] = f"worst {max(b2):.3f} s ({max(b2) / 5:.2f} cadences) over {len(b2)} sessions -> {'PASS' if max(b2) <= 5.5 else 'FAIL'} (<= cadence + 0.5 s)"

# ---------------------------------------------------------------- B5: push
print("\n## PUSH: decision-to-last-byte with a commanded re-check\n")
b5 = []
for v in ("id30", "idnone", "prefix30"):
    rs = [r for r in runs.values() if r["arm"] == f"PUSH-{v}"]
    td, fp, ccs = [], [], []
    for r in rs:
        t0, sent = decisions[r["label"]], decisions.get(r["label"] + ".push_sent")
        end = last_media(r["label"] + "-A")
        if end is None or sent is None:
            continue
        td.append(end - t0)
        fp.append(end - sent)
        ccs.append(cc.get(r["label"] + "-C"))
    print(f"{v}: decision->last byte {stats(td)}; push->last byte {stats(fp)}; kept CC {ccs}")
    b5 += td
codes = (D / "logs" / "push.codes").read_text().split() if (D / "logs" / "push.codes").exists() else []
print(f"push HTTP codes: {sorted(set(codes))}")
if b5:
    verdict["B5"] = f"worst decision->last byte {max(b5):.3f} s over {len(b5)} runs -> {'PASS' if max(b5) <= 1.0 else 'FAIL'} (<= 1.0 s)"

# ---------------------------------------------------------------- B4: D6
print("\n## D6: no cadence\n")
if "D6" in runs:
    t0, sent, done = decisions["D6"], decisions.get("D6.push_sent"), decisions.get("D6.push_done")
    end = last_media("D6-A")
    if end is not None and sent is not None:
        print(f"withdrawn at +0; held {sent - t0:.1f} s before the push; subject still delivering at the push: {end > sent - 0.5}")
        print(f"push -> last byte {end - sent:.3f} s; kept affiliate CC {cc.get('D6-C')}")
        verdict["B4"] = (f"withdrawal alone {'did NOT stop' if end > sent - 0.5 else 'STOPPED'} the session in {sent - t0:.1f} s; "
                         f"push ended it {end - sent:.3f} s later")

# ---------------------------------------------------------------- B6: D1
print("\n## D1: token expiry\n")
b6 = []
for lab in ("D1a", "D1b", "D1c"):
    if lab not in runs:
        continue
    exp = int(runs[lab]["note"].split("=")[1])
    end = last_media(lab + "-A")
    if end is None:
        print(f"{lab}: no media")
        continue
    if lab == "D1c":
        t0 = decisions[lab]
        ss = [e["session"] for e in proxy if e["event"] == "connect" and e["kid"] == "affa" and e["wall"] >= decisions[lab + ".reset"]]
        auth_ev = [e for e in proxy if e["kid"] == "affk" and e["event"] in ("attach", "revalidate") and e["wall"] <= t0]
        ph = t0 - auth_ev[-1]["wall"] if auth_ev else None
        print(f"{lab}: first token exp at {exp}; last byte {end - exp:+.3f} s from it (continued {end - exp:.1f} s past); "
              f"second token denied at +{t0 - exp:.1f} s, last byte {end - t0:.3f} s after; its phase {ph}")
        b6.append((lab, end - exp > 5 and 0 < end - t0 < 5 + 1))
    else:
        print(f"{lab}: token exp -> last byte {end - exp:+.3f} s")
        b6.append((lab, abs(end - exp) <= 1.0))
verdict["B6"] = "; ".join(f"{l}: {'PASS' if ok else 'FAIL'}" for l, ok in b6) if b6 else None

# ---------------------------------------------------------------- B7: D5
print("\n## D5: outage\n")
if "D5-short" in runs:
    t0 = decisions["D5-short"]
    rest = decisions.get("D5-short.restore")
    ends = [e for e in proxy if e["event"] == "end" and e["kid"] in ("affa", "affb") and decisions["D5-short.reset"] <= e["wall"] <= rest + 25]
    print(f"D5-short: outage {rest - t0:.1f} s of 60 s expires; max write gap A {max_gap('D5-short-A'):.2f} s, C {max_gap('D5-short-C'):.2f} s; "
          f"kept CC {cc.get('D5-short-C')}; end reasons {[e.get('reason') for e in ends]}")
    post = [e for e in proxy if e["event"] == "revalidate" and rest < e["wall"] <= rest + 25 and e["decision"] == "granted"]
    print(f"  re-checks answered after the outage: {len(post)}")
for cdv in (1, 5):
    lab = f"D5-long-c{cdv}"
    if lab not in runs:
        continue
    reset = decisions[lab + ".reset"]
    ss = sessions("affa", reset)
    if not ss:
        continue
    exp = next(e["sent_grant"]["expires"] for e in events(ss[0]) if e["event"] == "connect")
    end = last_media(lab + "-A")
    endc = last_media(lab + "-C")
    sc = sessions("affb", reset)
    print(f"{lab}: kept affiliate (same expires) last byte {endc - exp:+.3f} s from expires")
    endev = [e.get("reason") for e in events(ss[0]) if e["event"] == "end"]
    print(f"{lab}: outage at +{decisions[lab] - reset:.1f} s; expires {exp}; last byte {end - exp:+.3f} s from expires; end event {endev}; "
          f"relay re-check attempts into the outage {sum(1 for e in events(ss[0]) if e['decision'] == 'unavailable-503' and e['event'] == 'revalidate')}")

# ---------------------------------------------------------------- B8: E1, E2
print("\n## E1 / E2: enabling\n")
e1 = []
for r in [r for r in runs.values() if r["arm"] == "E1"]:
    fm = first_media(r["label"] + "-A")
    e1.append(fm - decisions[r["label"]] if fm else None)
if e1:
    print(f"E1 grant -> first byte: {[None if x is None else round(x, 3) for x in e1]}")
    ok = [x for x in e1 if x is not None]
    verdict["B8"] = f"E1 {len(ok)}/{len(e1)} delivered, median {st.median(ok):.3f} s" if ok else "E1 none delivered -> FAIL"
for r in [r for r in runs.values() if r["arm"] == "E1"]:
    t0 = decisions[r["label"]]
    c = [e["wall"] - t0 for e in proxy if e["event"] == "connect" and e["kid"] == "affa" and t0 <= e["wall"] < t0 + 3]
    fm = first_media(r["label"] + "-A")
    print(f"  {r['label']}: admitted +{c[0]:.3f} s, first byte +{fm - t0:.3f} s" if c and fm else f"  {r['label']}: no admission or media")
if "E2" in runs:
    print(f"E2: ch1 CC errors {cc.get('E2-ch1')}; ch2 bytes {lastbyte.get('E2-ch2', {}).get('bytes')} (CC {cc.get('E2-ch2')})")

# ---------------------------------------------------------------- B3: sentinels
print("\n## SENT: grants Part A found unrevocable\n")
for r in [r for r in runs.values() if r["arm"] == "SENT"]:
    reset = decisions[r["label"] + ".reset"]
    ss = sessions("affx", reset)
    rec = lastbyte.get(r["label"] + "-A", {})
    n_ev = {s: [(e["event"], e["decision"]) for e in events(s)] for s in ss}
    print(f"{r['label']}: bytes {rec.get('bytes', 0)}; sessions {len(ss)}; events {list(n_ev.values())[:1]}")

print("\n## Collateral (B9): kept-affiliate continuity errors\n")
bad = {k: v for k, v in cc.items() if v}
print(f"{len(cc)} captures counted; with errors: {bad or 'none'}")
verdict["B9"] = "PASS" if cc and not bad else ("no capture" if not cc else f"FAIL {bad}")

print("\n## Verdicts\n")
for k in sorted(verdict):
    print(f"{k}: {verdict[k]}")
