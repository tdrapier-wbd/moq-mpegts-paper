#!/usr/bin/env python3
"""Grade an ST 2022-7 pair live, keeping counters only (no media is written).

Listens for two RTP legs on two UDP ports and pairs their datagrams by extended sequence number.
Each slot is judged once it is older than the window: carried by both legs, identical or not, by
one leg only, or by neither (a slot the merge lacks). Prints one JSON line per interval with the
interval's counts and the running totals; a leg's silence shows as its count not moving.

Usage: t88-pair-grade.py [--a 5101] [--b 5102] [--window-s 5] [--interval-s 60] [--seconds N] [--header]
"""

import argparse
import hashlib
import json
import selectors
import socket
import time

RTP_HEADER = 12


def unwrap(seq, ref):
	"""The extended sequence number nearest `ref` with these 16 low bits."""
	if ref is None:
		return seq
	ext = (ref & ~0xFFFF) | seq
	if ext - ref > 0x8000:
		ext -= 0x10000
	elif ref - ext > 0x8000:
		ext += 0x10000
	return ext


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--a", type=int, default=5101)
	ap.add_argument("--b", type=int, default=5102)
	ap.add_argument("--window-s", type=float, default=5.0)
	ap.add_argument("--interval-s", type=float, default=60.0)
	ap.add_argument("--seconds", type=float, default=0.0)
	ap.add_argument("--header", action="store_true", help="compare the marker, payload type, timestamp and SSRC as well as the payload")
	args = ap.parse_args()
	body = (lambda d: d[1:2] + d[4:]) if args.header else (lambda d: d[RTP_HEADER:])

	sel = selectors.DefaultSelector()
	for leg, port in (("a", args.a), ("b", args.b)):
		s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
		s.bind(("0.0.0.0", port))
		s.setblocking(False)
		sel.register(s, selectors.EVENT_READ, leg)

	slots = {}  # ext seq -> [arrival, digest a, digest b]
	ref = None
	judged_to = None  # every slot below this is judged
	keys = ("a", "b", "both_identical", "both_differ", "only_a", "only_b", "neither", "ssrc_mismatch")
	total = dict.fromkeys(keys, 0)
	ssrc = {}
	start = time.monotonic()
	next_report = start + args.interval_s

	def judge(now, final=False):
		nonlocal judged_to
		ready = sorted(k for k, v in slots.items() if final or now - v[0] > args.window_s)
		out = dict.fromkeys(keys, 0)
		for k in ready:
			if judged_to is not None and k > judged_to:
				out["neither"] += k - judged_to
			_, da, db = slots.pop(k)
			if da and db:
				out["both_identical" if da == db else "both_differ"] += 1
			elif da:
				out["only_a"] += 1
			else:
				out["only_b"] += 1
			judged_to = k + 1 if judged_to is None else max(judged_to, k + 1)
		return out

	interval = dict.fromkeys(keys, 0)
	while True:
		now = time.monotonic()
		if args.seconds and now - start >= args.seconds:
			break
		for key, _ in sel.select(timeout=0.5):
			sock, leg = key.fileobj, key.data
			while True:
				try:
					data = sock.recv(2048)
				except BlockingIOError:
					break
				if len(data) <= RTP_HEADER:
					continue
				seq = int.from_bytes(data[2:4], "big")
				src = data[8:12]
				ssrc.setdefault(leg, src)
				if ssrc[leg] != src:
					interval["ssrc_mismatch"] += 1
				ext = unwrap(seq, ref)
				ref = ext if ref is None else max(ref, ext)
				if judged_to is not None and ext < judged_to:
					continue  # later than the window: the merge has moved on
				interval[leg] += 1
				slot = slots.setdefault(ext, [now, None, None])
				slot[1 if leg == "a" else 2] = hashlib.blake2b(body(data), digest_size=8).digest()
		if now >= next_report:
			for k, v in judge(now).items():
				interval[k] += v
			for k in keys:
				total[k] += interval[k]
			same = len(ssrc) == 2 and ssrc["a"] == ssrc["b"]
			print(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
				"interval": interval, "total": total, "ssrc_equal": same}), flush=True)
			interval = dict.fromkeys(keys, 0)
			next_report += args.interval_s
	for k, v in judge(time.monotonic(), final=True).items():
		total[k] += interval[k] + v
	print(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "final": total}), flush=True)


if __name__ == "__main__":
	main()
