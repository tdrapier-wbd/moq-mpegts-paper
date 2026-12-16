#!/usr/bin/env python3
"""T94's negative control for arrival timing: forward UDP datagrams in clumps.

Holds every datagram that arrives on --listen and sends the whole batch to --to at once every
--period-ms, so a meter downstream must read PCR jitter and gaps of about one period.

Usage: t94-clump.py --listen 5419 --to 127.0.0.1:5414 [--period-ms 100] [--seconds N]
"""
import argparse
import socket
import time


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--listen", type=int, required=True)
	ap.add_argument("--to", required=True)
	ap.add_argument("--period-ms", type=float, default=100.0)
	ap.add_argument("--seconds", type=float, default=0.0)
	a = ap.parse_args()
	host, port = a.to.rsplit(":", 1)
	dst = (host, int(port))
	rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	rx.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
	rx.bind(("127.0.0.1", a.listen))
	tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	tx.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 << 20)
	period = a.period_ms / 1000.0
	start = time.monotonic()
	due = start + period
	held = []
	while not a.seconds or time.monotonic() - start < a.seconds:
		rx.settimeout(max(0.0, due - time.monotonic()))
		try:
			held.append(rx.recv(65536))
		except (socket.timeout, BlockingIOError):
			pass
		if time.monotonic() >= due:
			for d in held:
				tx.sendto(d, dst)
			held.clear()
			due += period


if __name__ == "__main__":
	main()
