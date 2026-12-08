#!/usr/bin/env python3
"""T90: a UDP relay for one QUIC client, dropping a fraction of datagrams both ways on demand.

Listens on --listen, forwards to --to, and answers the last client heard from. The fraction to
drop is read from --control (a number from 0 to 1; missing or unreadable means 0) every 100 ms,
so a rig blacks the path out by writing 1 and impairs it by writing 0.01.

Usage: t90-udp-proxy.py --listen 4692 --to 127.0.0.1:4691 --control b.drop [--seed 90]
"""

import argparse
import random
import selectors
import socket
import time


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--listen", type=int, required=True)
	ap.add_argument("--to", required=True)
	ap.add_argument("--control", required=True)
	ap.add_argument("--seed", type=int, default=90)
	a = ap.parse_args()
	host, port = a.to.rsplit(":", 1)
	upstream = (host, int(port))
	rng = random.Random(a.seed)

	front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	front.bind(("127.0.0.1", a.listen))
	back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	back.bind(("127.0.0.1", 0))
	for s in (front, back):
		s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
		s.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8 << 20)
	sel = selectors.DefaultSelector()
	sel.register(front, selectors.EVENT_READ, "front")
	sel.register(back, selectors.EVENT_READ, "back")

	client = None
	drop = 0.0
	read_at = 0.0
	while True:
		now = time.monotonic()
		if now >= read_at:
			try:
				with open(a.control) as f:
					drop = min(1.0, max(0.0, float(f.read().strip() or 0)))
			except (OSError, ValueError):
				drop = 0.0
			read_at = now + 0.1
		for key, _ in sel.select(timeout=0.1):
			data, src = key.fileobj.recvfrom(65535)
			if drop and rng.random() < drop:
				continue
			if key.data == "front":
				client = src
				back.sendto(data, upstream)
			elif client is not None:
				front.sendto(data, client)


if __name__ == "__main__":
	main()
