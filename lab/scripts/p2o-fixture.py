#!/usr/bin/env python3
"""Build P2-o's PID-change fixture from a clip: every byte kept but the change's.

From the first PMT at or after packet SPLIT, the PMT is raised one version and names NEWPID for
VPID, as its PCR PID too if it was VPID (CRC recomputed); from the first PES start on VPID after that
PMT, VPID's packets carry NEWPID. Assumes a single-packet PMT section, as the contribution's is.

Usage: p2o-fixture.py IN OUT SPLIT [--vpid 0x006F] [--newpid 0x0091] [--pmtpid 0x0064]
"""
import argparse

TS = 188


def crc32(data):
    crc = 0xFFFFFFFF
    for b in data:
        crc ^= b << 24
        for _ in range(8):
            crc = ((crc << 1) ^ 0x04C11DB7) & 0xFFFFFFFF if crc & 0x80000000 else (crc << 1) & 0xFFFFFFFF
    return crc


def set_pid(p, pid):
    p[1] = (p[1] & 0xE0) | (pid >> 8)
    p[2] = pid & 0xFF


def rewrite_pmt(p, vpid, newpid):
    afc = (p[3] >> 4) & 3
    off = 4 + (1 + p[4] if afc & 2 else 0)
    s = off + 1 + p[off]
    length = ((p[s + 1] & 0x0F) << 8) | p[s + 2]
    end = s + 3 + length
    sec = p[s:end]
    sec[5] = (sec[5] & 0xC1) | ((((sec[5] >> 1) + 1) & 0x1F) << 1)
    if ((sec[8] & 0x1F) << 8) | sec[9] == vpid:
        sec[8], sec[9] = (sec[8] & 0xE0) | (newpid >> 8), newpid & 0xFF
    i = 12 + (((sec[10] & 0x0F) << 8) | sec[11])
    while i + 5 <= len(sec) - 4:
        if ((sec[i + 1] & 0x1F) << 8) | sec[i + 2] == vpid:
            sec[i + 1], sec[i + 2] = (sec[i + 1] & 0xE0) | (newpid >> 8), newpid & 0xFF
        i += 5 + (((sec[i + 3] & 0x0F) << 8) | sec[i + 4])
    sec[-4:] = crc32(sec[:-4]).to_bytes(4, "big")
    p[s:end] = sec


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("inp")
    ap.add_argument("out")
    ap.add_argument("split", type=int)
    ap.add_argument("--vpid", default="0x006F")
    ap.add_argument("--newpid", default="0x0091")
    ap.add_argument("--pmtpid", default="0x0064")
    a = ap.parse_args()
    vpid, newpid, pmtpid = int(a.vpid, 0), int(a.newpid, 0), int(a.pmtpid, 0)
    data = bytearray(open(a.inp, "rb").read())
    pmt_at = video_at = None
    for k in range(a.split, len(data) // TS):
        p = memoryview(data)[k * TS : (k + 1) * TS]
        pid = ((p[1] & 0x1F) << 8) | p[2]
        if pid == pmtpid and p[1] & 0x40:
            pmt = bytearray(p)
            rewrite_pmt(pmt, vpid, newpid)
            p[:] = pmt
            pmt_at = k if pmt_at is None else pmt_at
        elif pid == vpid and pmt_at is not None and (video_at is not None or p[1] & 0x40):
            video_at = k if video_at is None else video_at
            set_pid(p, newpid)
    open(a.out, "wb").write(data)
    print(f"pmt_from={pmt_at} video_from={video_at}")


if __name__ == "__main__":
    main()
