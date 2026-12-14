#!/usr/bin/env python3
"""T93: grade each cell of a `t93-select.sh` run directory.

    t93-grade.py <run-dir> [--cells full,quest,pr,fra,nomatch,cbr,lane]

Per cell, from `<cell>.ts`, `src-<cell>.ts` and the counters `t93-select.sh` snapped around it:

* PMT     - every distinct PMT section (version, PCR PID, elementary PIDs); for the first, each
            elementary stream (PID, stream_type, descriptor tags, ISO 639 codes) and the PCR PID,
            its descriptor loop compared byte for byte with the source's.
* PIDs    - packets, unit starts, continuity errors (a payload packet whose counter is neither its
            predecessor's plus one nor a repeat of it), PCR count and largest PCR interval.
* Rate    - total bits over the PCR span, and the null share.
* Traffic - the relay's egress and ingress (nftables bytes on its loopback port) and every
            `/metrics` series whose name holds `bytes`, as deltas and Mb/s over the cell.

For criterion 3, each selective cell's steady-state traffic (from the snapshot `STEADY` seconds in to
the end, past the join's burst) is set against `full`'s scaled by the kept PIDs' share of `full`'s
elementary-stream packets (PAT, PMT, SI and nulls excluded).
"""

import argparse
import json
import os
import re
from collections import defaultdict

TS = 188
SI_PIDS = {0x0000, 0x0010, 0x0011, 0x0012, 0x0013, 0x0014}
NULL = 0x1FFF


def packets(path):
    with open(path, "rb") as f:
        while True:
            chunk = f.read(TS * 65536)
            if not chunk:
                return
            for i in range(0, len(chunk) - TS + 1, TS):
                p = chunk[i : i + TS]
                if p[0] == 0x47:
                    yield p


def payload(p):
    afc = (p[3] >> 4) & 3
    if afc in (0, 2):
        return b""
    start = 4 + (1 + p[4] if afc == 3 else 0)
    return p[start:]


def pcr(p):
    if (p[3] >> 4) & 2 and p[4] >= 7 and p[5] & 0x10:
        b = p[6:12]
        base = (b[0] << 25) | (b[1] << 17) | (b[2] << 9) | (b[3] << 1) | (b[4] >> 7)
        return base * 300 + (((b[4] & 1) << 8) | b[5])
    return None


def first_section(path, pid, table_id, limit=400000):
    buf = b""
    for n, p in enumerate(packets(path)):
        if n > limit:
            return None
        if ((p[1] & 0x1F) << 8 | p[2]) != pid:
            continue
        pl = payload(p)
        if p[1] & 0x40:
            buf = pl[1 + pl[0] :]
        elif buf:
            buf += pl
        else:
            continue
        if len(buf) >= 3 and buf[0] == table_id:
            length = ((buf[1] & 0x0F) << 8 | buf[2]) + 3
            if len(buf) >= length:
                return buf[:length]
        elif buf and buf[0] != table_id:
            buf = b""
    return None


def pmt_pid(path):
    pat = first_section(path, 0, 0x00)
    if not pat:
        return None, []
    progs = []
    for i in range(8, len(pat) - 4, 4):
        num = pat[i] << 8 | pat[i + 1]
        if num:
            progs.append((num, (pat[i + 2] & 0x1F) << 8 | pat[i + 3]))
    return (progs[0][1] if progs else None), progs


def parse_pmt(sec):
    pcr_pid = (sec[8] & 0x1F) << 8 | sec[9]
    pil = (sec[10] & 0x0F) << 8 | sec[11]
    i = 12 + pil
    streams = {}
    while i < len(sec) - 4:
        st, pid = sec[i], (sec[i + 1] & 0x1F) << 8 | sec[i + 2]
        el = (sec[i + 3] & 0x0F) << 8 | sec[i + 4]
        desc = sec[i + 5 : i + 5 + el]
        tags, langs, j = [], [], 0
        while j + 2 <= len(desc):
            tag, ln = desc[j], desc[j + 1]
            tags.append(tag)
            if tag in (0x0A, 0x56, 0x59):
                langs.append(desc[j + 2 : j + 5].decode("latin-1"))
            j += 2 + ln
        streams[pid] = {"type": st, "desc": desc, "tags": tags, "langs": langs}
        i += 5 + el
    return {"version": (sec[5] >> 1) & 0x1F, "pcr_pid": pcr_pid, "streams": streams}


def read_pmt(path):
    pid, progs = pmt_pid(path)
    if pid is None:
        return None, progs
    sec = first_section(path, pid, 0x02)
    return (parse_pmt(sec) if sec else None), progs


def all_pmts(path, pid):
    """Every distinct PMT section on `pid`: (version, elementary PIDs), in order of first sight."""
    seen, out, buf = set(), [], b""
    for p in packets(path):
        if ((p[1] & 0x1F) << 8 | p[2]) != pid:
            continue
        pl = payload(p)
        if p[1] & 0x40:
            buf = pl[1 + pl[0] :]
        elif buf:
            buf += pl
        if len(buf) >= 3 and buf[0] == 0x02:
            length = ((buf[1] & 0x0F) << 8 | buf[2]) + 3
            if len(buf) >= length:
                sec = buf[:length]
                buf = b""
                if sec not in seen:
                    seen.add(sec)
                    pmt = parse_pmt(sec)
                    out.append([pmt["version"], hex(pmt["pcr_pid"]), [hex(x) for x in sorted(pmt["streams"])]])
    return out


def pid_stats(path):
    st = defaultdict(lambda: {"pkts": 0, "pusi": 0, "cc_err": 0, "pcrs": 0, "max_pcr_ms": 0.0})
    last_cc, last_pcr = {}, {}
    first_pcr = last_any_pcr = None
    total = 0
    for p in packets(path):
        total += 1
        pid = (p[1] & 0x1F) << 8 | p[2]
        s = st[pid]
        s["pkts"] += 1
        if p[1] & 0x40:
            s["pusi"] += 1
        if pid != NULL and (p[3] >> 4) & 1:
            cc = p[3] & 0x0F
            prev = last_cc.get(pid)
            if prev is not None and cc != (prev + 1) & 0x0F and cc != prev:
                s["cc_err"] += 1
            last_cc[pid] = cc
        v = pcr(p)
        if v is not None:
            s["pcrs"] += 1
            if pid in last_pcr:
                s["max_pcr_ms"] = max(s["max_pcr_ms"], (v - last_pcr[pid]) / 27000.0)
            last_pcr[pid] = v
            if first_pcr is None:
                first_pcr = (total, v)
            last_any_pcr = (total, v)
    rate = None
    if first_pcr and last_any_pcr and last_any_pcr[1] > first_pcr[1]:
        rate = (last_any_pcr[0] - first_pcr[0]) * TS * 8 / ((last_any_pcr[1] - first_pcr[1]) / 27e6)
    return dict(st), total, rate


def metrics(path):
    out = {}
    if not os.path.exists(path):
        return out
    for line in open(path):
        if line.startswith("#"):
            continue
        m = re.match(r"^(\S*bytes\S*)\s+([0-9.eE+-]+)$", line.strip())
        if m:
            out[m.group(1)] = float(m.group(2))
    return out


def nft(path):
    out = {}
    if not os.path.exists(path):
        return out
    for item in json.load(open(path)).get("nftables", []):
        rule = item.get("rule")
        if not rule:
            continue
        for e in rule.get("expr", []):
            if "counter" in e:
                out[rule.get("comment", "?")] = e["counter"]["bytes"]
    return out


def traffic(run, cell, a="0", b="1"):
    t0 = float(open(f"{run}/{cell}.{a}.t").read())
    t1 = float(open(f"{run}/{cell}.{b}.t").read())
    dt = t1 - t0
    n0, n1 = nft(f"{run}/{cell}.{a}.nft"), nft(f"{run}/{cell}.{b}.nft")
    m0, m1 = metrics(f"{run}/{cell}.{a}.metrics"), metrics(f"{run}/{cell}.{b}.metrics")
    res = {"seconds": dt}
    for k in n1:
        res[f"nft_{k}_mbps"] = (n1[k] - n0.get(k, 0)) * 8 / dt / 1e6
    res["metrics_mbps"] = {k: (m1[k] - m0.get(k, 0)) * 8 / dt / 1e6 for k in m1 if m1[k] != m0.get(k, 0)}
    return res


def es_pids(stats, pmt_pid_):
    return {p: s for p, s in stats.items() if p not in SI_PIDS and p != NULL and p != pmt_pid_}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("run")
    ap.add_argument("--cells", default="full,quest,pr,fra,nomatch,cbr,lane")
    a = ap.parse_args()
    report = {}
    for cell in a.cells.split(","):
        out = f"{a.run}/{cell}.ts"
        if not os.path.exists(out):
            continue
        r = {"bytes": os.path.getsize(out)}
        pmt, progs = read_pmt(out) if r["bytes"] else (None, [])
        src_pmt, _ = read_pmt(f"{a.run}/src-{cell}.ts") if os.path.exists(f"{a.run}/src-{cell}.ts") else (None, [])
        r["pat"] = progs
        if pmt:
            r["pmt"] = {
                "version": pmt["version"],
                "pcr_pid": hex(pmt["pcr_pid"]),
                "streams": {
                    hex(p): {
                        "type": hex(s["type"]),
                        "tags": [hex(t) for t in s["tags"]],
                        "langs": s["langs"],
                        "desc_as_source": bool(
                            src_pmt
                            and p in src_pmt["streams"]
                            and src_pmt["streams"][p]["desc"] == s["desc"]
                            and src_pmt["streams"][p]["type"] == s["type"]
                        ),
                    }
                    for p, s in sorted(pmt["streams"].items())
                },
            }
        if src_pmt:
            r["src_pmt_streams"] = {hex(p): s["langs"] for p, s in sorted(src_pmt["streams"].items())}
        if r["bytes"]:
            stats, total, rate = pid_stats(out)
            r["packets"] = total
            r["rate_bps"] = rate
            r["null_share"] = stats.get(NULL, {"pkts": 0})["pkts"] / total if total else None
            r["pids"] = {hex(p): s for p, s in sorted(stats.items())}
            r["_stats"] = stats
            r["_pmt_pid"] = progs[0][1] if progs else None
            if progs:
                r["pmt_sections"] = all_pmts(out, progs[0][1])
        if os.path.exists(f"{a.run}/{cell}.0.t") and os.path.exists(f"{a.run}/{cell}.1.t"):
            r["traffic"] = traffic(a.run, cell)
        if os.path.exists(f"{a.run}/{cell}.m.t") and os.path.exists(f"{a.run}/{cell}.1.t"):
            r["steady"] = traffic(a.run, cell, "m", "1")
        report[cell] = r

    full = report.get("full")
    if full and "_stats" in full:
        es = es_pids(full["_stats"], full["_pmt_pid"])
        es_total = sum(s["pkts"] for s in es.values())
        for cell, r in report.items():
            if cell in ("full", "lane") or "_stats" not in r or "steady" not in r or "steady" not in full:
                continue
            kept = es_pids(r["_stats"], r["_pmt_pid"])
            share = sum(es[p]["pkts"] for p in kept if p in es) / es_total if es_total else 0
            pred = {}
            for k in ("nft_egress_mbps", "nft_ingress_mbps"):
                if k in full["steady"] and k in r["steady"]:
                    expect = full["steady"][k] * share
                    got, base = r["steady"][k], full["steady"][k]
                    pred[k] = {
                        "full": base,
                        "share": share,
                        "expected": expect,
                        "measured": got,
                        "ratio_to_expected": got / expect if expect else None,
                        "ratio_to_full": got / base if base else None,
                    }
            r["criterion3"] = pred
    for r in report.values():
        r.pop("_stats", None)
        r.pop("_pmt_pid", None)
    print(json.dumps(report, indent=1, default=str))


if __name__ == "__main__":
    main()
