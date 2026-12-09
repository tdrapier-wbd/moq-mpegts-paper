#!/usr/bin/env python3
"""Grade one T90 run directory (lab/test-90-export-rtp-pair.md).

Reads legs.pcap (leg A to port 5100, leg B to 5200), ref.ts, events.txt and build.txt, which
t90-rtp-pair.sh writes. Each datagram's 16-bit sequence number is extended against the leg's
previous one, advanced by the time between them at the multiplex's datagram rate, so long gaps
extend correctly; a step back of more than 1,000 opens a new epoch, as a looped play-out does,
and the epochs of the two legs are taken to match in order.

Over the graded range, from the first slot both legs carry to the last, each slot is: carried
by both and identical (RTP header and payload), by both and different (which fields differ), by
one leg, or by neither, which is a slot the merge lacks. It reports the skew (leg B's arrival
minus leg A's) at equal slots, and, after each event on leg B, the time until leg B again
carries a slot identical to leg A's. The merge, leg A's datagram where both carry one, is
written to merged.ts, checked for continuity by TSDuck and compared with the reference: it
should be one contiguous run of the reference's packets.

Usage: t90-grade.py <run dir> [--json grade.json]
"""

import argparse
import bisect
import json
import os
import re
import statistics
import struct
import subprocess
import sys

DATAGRAM = 7 * 188


def read_pcap(path):
	legs = {5100: [], 5200: []}
	with open(path, "rb") as f:
		if len(f.read(24)) < 24:
			return legs
		while True:
			h = f.read(16)
			if len(h) < 16:
				break
			sec, usec, incl, _ = struct.unpack("<IIII", h)
			frame = f.read(incl)
			if len(frame) < incl:
				break
			port = struct.unpack("!H", frame[22:24])[0]
			rtp = frame[28:]
			if port in legs and len(rtp) >= 12 and rtp[0] >> 6 == 2:
				legs[port].append((sec + usec / 1e6, rtp))
	return legs


def header(rtp):
	cc = rtp[0] & 0x0F
	n = 12 + 4 * cc
	if rtp[0] & 0x10 and len(rtp) >= n + 4:
		n += 4 + 4 * struct.unpack("!H", rtp[n + 2 : n + 4])[0]
	return n


def extend(datagrams, rate_dps, seed=None):
	"""[(t, rtp)] -> [((epoch, ext), t, rtp)]; seed is (t, ext) to start from."""
	out = []
	prev_t, prev_ext = seed if seed else (None, None)
	epoch = 0
	for t, rtp in datagrams:
		seq = struct.unpack("!H", rtp[2:4])[0]
		if prev_ext is None:
			ext = seq
		else:
			want = prev_ext + (t - prev_t) * rate_dps
			k = round((want - seq) / 65536)
			ext = seq + 65536 * k
			if ext < prev_ext - 1000:
				epoch += 1
		out.append(((epoch, ext), t, rtp))
		prev_t, prev_ext = t, ext
	return out


def differs(a, b):
	fields = []
	ha, hb = header(a), header(b)
	if a[8:12] != b[8:12]:
		fields.append("ssrc")
	if a[4:8] != b[4:8]:
		fields.append("timestamp")
	if a[1] != b[1]:
		fields.append("marker/pt")
	if a[ha:] != b[hb:]:
		fields.append("payload")
	return fields or ["header"]


def pct(xs, p):
	if not xs:
		return None
	xs = sorted(xs)
	return xs[min(len(xs) - 1, int(p / 100 * len(xs)))]


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("run")
	ap.add_argument("--json")
	a = ap.parse_args()
	d = a.run
	build = open(os.path.join(d, "build.txt")).read()
	m = re.search(r"rtp-rate A (\d+)", build)
	rate = int(m[1]) if m else 9945951
	dps = rate / 8 / DATAGRAM
	events = []
	if os.path.exists(os.path.join(d, "events.txt")):
		for line in open(os.path.join(d, "events.txt")):
			name, ns = line.split()
			events.append((name, int(ns) / 1e9))

	legs = read_pcap(os.path.join(d, "legs.pcap"))
	A = extend(legs[5100], dps)
	if not A:
		print("no datagrams on leg A")
		sys.exit(1)
	a_times = [t for _, t, _ in A]
	seed = None
	if legs[5200]:
		t0 = legs[5200][0][0]
		i = min(bisect.bisect_left(a_times, t0), len(A) - 1)
		seed = (A[i][1], A[i][0][1])
	B = extend(legs[5200], dps, seed)
	# B's epochs are counted from its own start: shift them to A's epoch at that time.
	if B and seed:
		i = min(bisect.bisect_left(a_times, B[0][1]), len(A) - 1)
		shift = A[i][0][0]
		B = [((e + shift, x), t, r) for (e, x), t, r in B]

	def index(leg):
		idx, dup = {}, 0
		for key, t, rtp in leg:
			if key in idx:
				dup += 1
				continue
			idx[key] = (t, rtp)
		return idx, dup

	ia, dup_a = index(A)
	ib, dup_b = index(B)
	both = sorted(set(ia) & set(ib))
	res = {"run": d, "datagrams": {"a": len(A), "b": len(B)}, "duplicates": {"a": dup_a, "b": dup_b}}
	if not both:
		res["verdict"] = "no slot carried by both legs"
	first, last = (both[0], both[-1]) if both else (None, None)

	counts = {"identical": 0, "different": 0, "a_only": 0, "b_only": 0, "neither": 0}
	diff_fields = {}
	skew = []
	merged = []
	if both:
		epochs = sorted({k[0] for k in set(ia) | set(ib) if first <= k <= last})
		for e in epochs:
			keys = [k for k in set(ia) | set(ib) if k[0] == e and first <= k <= last]
			lo, hi = min(k[1] for k in keys), max(k[1] for k in keys)
			for x in range(lo, hi + 1):
				k = (e, x)
				pa, pb = ia.get(k), ib.get(k)
				if pa and pb:
					if pa[1] == pb[1]:
						counts["identical"] += 1
					else:
						counts["different"] += 1
						for fld in differs(pa[1], pb[1]):
							diff_fields[fld] = diff_fields.get(fld, 0) + 1
					skew.append((pb[0] - pa[0]) * 1000)
					merged.append(pa[1][header(pa[1]) :])
				elif pa:
					counts["a_only"] += 1
					merged.append(pa[1][header(pa[1]) :])
				elif pb:
					counts["b_only"] += 1
					merged.append(pb[1][header(pb[1]) :])
				else:
					counts["neither"] += 1
		res["graded_s"] = round(ia[last][0] - ia[first][0], 1) if first in ia and last in ia else None
	res["slots"] = counts
	res["different_fields"] = diff_fields
	res["skew_ms"] = {
		"p50": round(statistics.median(skew), 2) if skew else None,
		"p99": round(pct(skew, 99), 2) if skew else None,
		"min": round(min(skew), 2) if skew else None,
		"max": round(max(skew), 2) if skew else None,
	}

	# After each event on leg B, its outage: the first run of slots only leg A carries that leg A
	# sent after the event, which starts late by whatever leg B's export still held. Protection
	# is regained at the next slot both legs carry identically.
	order = []
	if both:
		for k in sorted(set(ia) | set(ib)):
			if first <= k <= last:
				pa, pb = ia.get(k), ib.get(k)
				st = "both" if pa and pb and pa[1] == pb[1] else "a_only" if pa and not pb else "other"
				order.append((pa[0] if pa else pb[0], st))
	protection = []
	for name, t in events:
		if not name.startswith("b_") or name in ("b_cont", "b_light", "b_clear"):
			continue
		i = next((n for n, (ta, st) in enumerate(order) if ta >= t and st == "a_only"), None)
		if i is None or order[i][0] - t > 30:
			protection.append({"event": name, "unprotected_s": 0.0, "regained_s": 0.0})
			continue
		j = i
		while j < len(order) and order[j][1] == "a_only":
			j += 1
		back = next((ta for ta, st in order[j:] if st == "both"), None)
		protection.append({
			"event": name,
			"outage_starts_s": round(order[i][0] - t, 3),
			"unprotected_s": round((j - i) / dps, 3),
			"regained_s": round(back - t, 3) if back is not None else None,
		})
	res["protection"] = protection

	exits = {}
	for f in os.listdir(d):
		if f.endswith(".exits"):
			exits[f[:-6]] = sum(1 for _ in open(os.path.join(d, f)))
	res["exits"] = exits

	if merged:
		mpath = os.path.join(d, "merged.ts")
		blob = b"".join(merged)
		open(mpath, "wb").write(blob)
		cc = subprocess.run(
			["tsp", "-I", "file", mpath, "-P", "continuity", "-O", "drop"], capture_output=True, text=True
		).stderr
		res["continuity_lines"] = sum(1 for line in cc.splitlines() if "continuity" in line.lower())
		ref = open(os.path.join(d, "ref.ts"), "rb").read()
		start = ref.find(merged[0])
		if start < 0:
			res["order"] = "merge's first datagram not in the reference"
		else:
			# Walk the merge through the reference: each datagram should follow the last.
			p, gaps, lost, strays = start, [], 0, 0
			for i, chunk in enumerate(merged):
				if ref.startswith(chunk, p):
					p += len(chunk)
					continue
				at = ref.find(chunk, p, p + 64 * 1024 * 1024)
				if at < 0:
					strays += 1
					continue
				gaps.append({"after_datagram": i, "packets": (at - p) // 188})
				lost += (at - p) // 188
				p = at + len(chunk)
			res["order"] = "contiguous run of the reference" if not gaps and not strays else "gaps"
			res["gaps"] = {"count": len(gaps), "packets_lost": lost, "strays": strays, "largest": sorted(gaps, key=lambda g: -g["packets"])[:5]}
			span = os.path.join(d, "ref-span.ts")
			open(span, "wb").write(ref[start:p])
			cc_ref = subprocess.run(
				["tsp", "-I", "file", span, "-P", "continuity", "-O", "drop"], capture_output=True, text=True
			).stderr
			res["ref_continuity_lines"] = sum(1 for line in cc_ref.splitlines() if "continuity" in line.lower())
			os.remove(span)

	print(json.dumps(res, indent=1))
	if a.json:
		json.dump(res, open(a.json, "w"), indent=1)


if __name__ == "__main__":
	main()
