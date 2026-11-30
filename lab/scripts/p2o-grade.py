#!/usr/bin/env python3
"""Grade a p2o-pid-change.sh run against T33 Part A item 4's criteria (P2-o).

Per file: the PMTs (version, PCR PID, streams) and where each first appears, continuity errors per
PID, every PCR (PID, value, discontinuity flag) and every PES's PTS and DTS. The change is placed in
an output by DTS: the fixture's first DTS on the new PID.

Usage: p2o-grade.py OUT [--vpid 0x006F] [--newpid 0x0091] [--pmtpid 0x0064]
"""
import argparse
import os
import statistics

TS = 188
WRAP = 1 << 33
VIDEO_TYPES = {0x01, 0x02, 0x1B, 0x24}
AUDIO_TYPES = {0x03, 0x04, 0x0F, 0x11, 0x81}
AC3_TAGS = {0x6A, 0x7A}


def ts90(b):
    return (((b[0] >> 1) & 7) << 30) | (b[1] << 22) | ((b[2] >> 1) << 15) | (b[3] << 7) | (b[4] >> 1)


def parse_pmt(sec):
    if len(sec) < 12 or sec[0] != 0x02:
        return None
    length = ((sec[1] & 0x0F) << 8) | sec[2]
    sec = sec[: 3 + length]
    version = (sec[5] >> 1) & 0x1F
    pcr_pid = ((sec[8] & 0x1F) << 8) | sec[9]
    i = 12 + (((sec[10] & 0x0F) << 8) | sec[11])
    streams = []
    while i + 5 <= len(sec) - 4:
        st, pid = sec[i], ((sec[i + 1] & 0x1F) << 8) | sec[i + 2]
        es_len = ((sec[i + 3] & 0x0F) << 8) | sec[i + 4]
        desc = sec[i + 5 : i + 5 + es_len]
        tags, j = set(), 0
        while j + 2 <= len(desc):
            tags.add(desc[j])
            j += 2 + desc[j + 1]
        kind = "video" if st in VIDEO_TYPES else "audio" if st in AUDIO_TYPES or (st == 0x06 and tags & AC3_TAGS) else "other"
        streams.append((pid, kind))
        i += 5 + es_len
    return version, pcr_pid, tuple(streams)


def scan(path):
    data = open(path, "rb").read()
    n = len(data) // TS
    pmt_pid, pmts, cc, ccerr, pcrs, pes = None, [], {}, {}, [], {}
    for k in range(n):
        p = data[k * TS : (k + 1) * TS]
        if p[0] != 0x47:
            continue
        pid = ((p[1] & 0x1F) << 8) | p[2]
        if pid == 0x1FFF:
            continue
        pusi, afc, c = p[1] & 0x40, (p[3] >> 4) & 3, p[3] & 0x0F
        off, disc, rai = 4, False, False
        if afc & 2:
            alen = p[4]
            if alen:
                flags = p[5]
                disc, rai = bool(flags & 0x80), bool(flags & 0x40)
                if flags & 0x10 and alen >= 7:
                    b = p[6:12]
                    base = (b[0] << 25) | (b[1] << 17) | (b[2] << 9) | (b[3] << 1) | (b[4] >> 7)
                    pcrs.append((k, pid, base * 300 + (((b[4] & 1) << 8) | b[5]), disc))
            off = 5 + alen
        if afc & 1:
            last = cc.get(pid)
            if last is not None and not disc and c != (last + 1) % 16 and c != last:
                ccerr[pid] = ccerr.get(pid, 0) + 1
            cc[pid] = c
        if not afc & 1 or off >= TS:
            continue
        pay = p[off:]
        if pid == 0 and pusi:
            sec = pay[1 + pay[0] :]
            end = 3 + (((sec[1] & 0x0F) << 8) | sec[2]) - 4 if len(sec) >= 3 else 0
            for i in range(8, min(end, len(sec) - 3), 4):
                if (sec[i] << 8) | sec[i + 1]:
                    pmt_pid = ((sec[i + 2] & 0x1F) << 8) | sec[i + 3]
                    break
        elif pid == pmt_pid and pusi:
            got = parse_pmt(pay[1 + pay[0] :])
            if got and (not pmts or pmts[-1][1:] != got):
                pmts.append((k,) + got)
        elif pusi and pay[:3] == b"\x00\x00\x01" and len(pay) >= 14 and pay[7] & 0x80:
            pts = ts90(pay[9:14])
            dts = ts90(pay[14:19]) if pay[7] & 0x40 else pts
            pes.setdefault(pid, []).append((k, pts, dts, rai))
    return data, n, pmts, ccerr, pcrs, pes


def signed(d, mod):
    d %= mod
    return d - mod if d >= mod // 2 else d


def mux_rate(pcrs):
    a, b = pcrs[0], pcrs[-1]
    return (b[0] - a[0]) * TS * 8 * 27e6 / signed(b[2] - a[2], WRAP * 300)


def pmt_at(pmts, k):
    cur = None
    for e in pmts:
        if e[0] <= k:
            cur = e
    return cur


def media(path, change_dts):
    data, n, pmts, ccerr, pcrs, pes = scan(path)
    rate = mux_rate(pcrs)
    bad_pid = sum(1 for k, pid, _, _ in pcrs if pmt_at(pmts, k) and pmt_at(pmts, k)[2] != pid)
    gaps, steps, prev = [], 0, None
    for k, pid, v, disc in pcrs:
        if prev:
            gaps.append(signed(v - prev[2], WRAP * 300) / 27000)
            want = prev[2] + (k - prev[0]) * TS * 8 / rate * 27e6
            if abs(signed(v - int(want), WRAP * 300)) > 100 * 27000 and not disc:
                steps += 1
        prev = (k, pid, v, disc)
    kinds = {}
    for e in pmts:
        for pid, kind in e[3]:
            kinds[pid] = kind
    vids = [pid for pid, kind in kinds.items() if kind == "video"]
    video = sorted((x for pid in vids for x in pes.get(pid, [])), key=lambda x: x[0])
    offs = {"before": [], "after": []}
    j, last = 0, None
    for k, pts, dts, _ in video:
        while j < len(pcrs) and pcrs[j][0] <= k:
            last = pcrs[j]
            j += 1
        if last:
            at = last[2] + (k - last[0]) * TS * 8 / rate * 27e6
            side = "before" if change_dts is None or signed(dts - change_dts, WRAP) < 0 else "after"
            offs[side].append(signed(pts * 300 - int(at), WRAP * 300) / 27000)

    def gap_near(seq):
        best = 0.0
        ds = [x[2] for x in seq]
        for a, b in zip(ds, ds[1:]):
            step = signed(b - a, WRAP) / 90
            near = change_dts is None or abs(signed(a - change_dts, WRAP)) < 5 * 90000
            if near:
                best = max(best, step)
        return best

    agaps = {pid: gap_near(pes.get(pid, [])) for pid, kind in kinds.items() if kind == "audio" and pes.get(pid)}
    return {
        "packets": n,
        "pmts": [(e[1], e[2], e[3]) for e in pmts],
        "cc_errors": sum(ccerr.values()),
        "pcr_off_pmt_pid": bad_pid,
        "pcr_max_ms": max(gaps) if gaps else None,
        "pcr_steps": steps,
        "pts_pcr_ms": {s: (min(v), max(v)) for s, v in offs.items() if v},
        "video_gap_ms": gap_near(video),
        "audio_gap_ms": agaps,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--vpid", default="0x006F")
    ap.add_argument("--newpid", default="0x0091")
    ap.add_argument("--pmtpid", default="0x0064")
    ap.add_argument("--rate", type=int, default=9944000)
    a = ap.parse_args()
    vpid, newpid = int(a.vpid, 0), int(a.newpid, 0)
    os.chdir(a.out)

    cdata, cn, cpmts, cccerr, cpcrs, cpes = scan("control.ts")
    fdata, fn, fpmts, fccerr, fpcrs, fpes = scan("fixture.ts")
    old_last = max(x[0] for x in fpes[vpid])
    new_first = min(x[0] for x in fpes[newpid])
    change_dts = next(x[2] for x in fpes[newpid] if x[0] == new_first)
    split_s = new_first * TS * 8 / a.rate
    others = set(range(0x1FFF)) - {vpid, newpid, int(a.pmtpid, 0)}
    pkts = lambda d, n: [d[k * TS : (k + 1) * TS] for k in range(n) if (((d[k * TS + 1] & 0x1F) << 8) | d[k * TS + 2]) in others]
    same = pkts(cdata, cn) == pkts(fdata, fn)
    raps = [x[2] for x in cpes[vpid] if x[3]]
    gop = statistics.median(signed(b - a, WRAP) / 90 for a, b in zip(raps, raps[1:])) if len(raps) > 1 else None
    print(f"fixture: video on {vpid:#06x} to packet {old_last}, on {newpid:#06x} from {new_first} ({split_s:.3f} s); PMTs {[(v, hex(p)) for _, v, p, _ in fpmts]}; other PIDs identical to control except the PMT: {same}")
    print(f"  source GOP (median between random-access PES on {vpid:#06x}): {gop} ms over {len(raps)} access points")
    print(f"  input continuity errors: control {sum(cccerr.values())}, fixture {sum(fccerr.values())}")

    for inp in ("control", "fixture"):
        p = open(f"{inp}/p.ts", "rb").read()
        src = cdata if inp == "control" else fdata
        start = src.find(p[: TS * 20]) if len(p) >= TS * 20 else -1
        whole = start >= 0 and src[start : start + len(p)] == p
        spans = start >= 0 and start <= new_first * TS < start + len(p)
        print(f"{inp}/p.ts: {len(p) // TS} packets, source bytes from packet {start // TS if start >= 0 else -1}: {whole}; spans the change: {spans}")
        r = media(f"{inp}/m.ts", change_dts)
        print(f"{inp}/m.ts: {r['packets']} packets; PMTs {[(v, hex(pp), [(hex(x), k) for x, k in s]) for v, pp, s in r['pmts']]}")
        print(f"  cc_errors {r['cc_errors']}; PCRs off the PMT's PCR PID {r['pcr_off_pmt_pid']}; max PCR interval {r['pcr_max_ms']:.1f} ms; unflagged PCR steps >100 ms {r['pcr_steps']}")
        print(f"  PTS-PCR ms {({s: (round(lo, 1), round(hi, 1)) for s, (lo, hi) in r['pts_pcr_ms'].items()})}; largest video DTS step within 5 s of the change {r['video_gap_ms']:.1f} ms; audio {({hex(k): round(v, 1) for k, v in r['audio_gap_ms'].items()})}")


if __name__ == "__main__":
    main()
