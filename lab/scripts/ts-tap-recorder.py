#!/usr/bin/env python3
"""Passes stdin to stdout without ever blocking whoever writes stdin, and records both sides.

    producer | ts-tap-recorder.py OUT_DIR | consumer

One thread reads stdin into memory as fast as it arrives and logs each read's time and size
(OUT_DIR/arrivals.csv: seconds since start, bytes); the main thread writes the queue to stdout,
blocking only itself. The bytes read but not yet taken by the consumer are sampled every 5 ms
(OUT_DIR/backlog.csv: seconds, bytes). So the producer's own timing is seen undisturbed, and the
backlog says how far, and when, the consumer stopped reading. Memory grows with the backlog.
"""

import collections
import os
import sys
import threading
import time

READ = 1 << 20
SAMPLE_S = 0.005


def main() -> int:
	out = sys.argv[1]
	t0 = time.monotonic()
	queue: collections.deque[bytes] = collections.deque()
	cond = threading.Condition()
	state = {"queued": 0, "eof": False, "read": 0, "written": 0}
	arrivals = open(f"{out}/arrivals.csv", "w", buffering=1 << 16)
	arrivals.write("t,bytes\n")
	backlog = open(f"{out}/backlog.csv", "w", buffering=1 << 16)
	backlog.write("t,queued\n")

	def reader() -> None:
		fd = sys.stdin.fileno()
		while True:
			chunk = os.read(fd, READ)
			now = time.monotonic() - t0
			if not chunk:
				break
			arrivals.write(f"{now:.6f},{len(chunk)}\n")
			with cond:
				queue.append(chunk)
				state["queued"] += len(chunk)
				state["read"] += len(chunk)
				cond.notify()
		with cond:
			state["eof"] = True
			cond.notify()

	def sampler() -> None:
		while True:
			with cond:
				queued, finished = state["queued"], state["eof"] and not queue
			backlog.write(f"{time.monotonic() - t0:.4f},{queued}\n")
			if finished:
				return
			time.sleep(SAMPLE_S)

	threading.Thread(target=reader, daemon=True).start()
	sampling = threading.Thread(target=sampler, daemon=True)
	sampling.start()
	fd = sys.stdout.fileno()
	try:
		while True:
			with cond:
				while not queue and not state["eof"]:
					cond.wait()
				if not queue:
					break
				chunk = queue.popleft()
			view = memoryview(chunk)
			while view:
				n = os.write(fd, view)
				view = view[n:]
				with cond:
					state["queued"] -= n
					state["written"] += n
	except BrokenPipeError:
		pass
	sampling.join(timeout=1)
	arrivals.close()
	backlog.close()
	print(f"ts-tap-recorder: read={state['read']} written={state['written']}", file=sys.stderr)
	return 0


if __name__ == "__main__":
	sys.exit(main())
