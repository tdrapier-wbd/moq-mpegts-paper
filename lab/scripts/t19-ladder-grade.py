#!/usr/bin/env python3
"""Grades one arm of T19 measurement 12: the pacer's wire against the export that fed it.

    t19-ladder-grade.py ARM_DIR RATE_BPS

ARM_DIR holds `export.ts` (the export's output, as the pacer received it), `wire.ts` (the
pacer's output) and `pacer.log` (its stderr, with a sample line each second). Prints one JSON
line.

Conservation is per PID, on payloads in order: the pacer rewrites PCR values, continuity
counters and stuffing, but never a payload, so each PID's wire payloads are a subsequence of
its export payloads. Walking the export, a payload the wire carries next is matched; one it does
not is lost. Unmatched payloads before the wire's first match on that PID are the join backlog the
pacer trims as it goes live (`head`), and after its last match the end of the run still buffered
when it stopped (`tail`); both are reported apart from `lost`, which is loss between the two. A
wire payload absent from its PID's export is `added`: any at all would void the walk.

Wire-domain checks use TSDuck: continuity events (a detector, not a loss count), PCR intervals
over 40 ms and the worst, and PCR accuracy against RATE at 481 ns (`pcrverify --jitter-max 13`).
`export_stall_events` counts the export's own missed deadlines, evictions and skips: an arm with
any measures the pacer's tolerance of a source stall, not its burst bound.
"""

import json
import os
import re
import subprocess
import sys
from collections import defaultdict

PACKET = 188
NULL_PID = 0x1FFF


def payloads(path: str) -> tuple[dict[int, list[int]], dict[int, int]]:
	"""Per PID, the hash of each payload in order; and per PID, the count of PES starts."""
	per_pid: dict[int, list[int]] = defaultdict(list)
	starts: dict[int, int] = defaultdict(int)
	with open(path, "rb") as f:
		data = f.read()
	for off in range(0, len(data) - PACKET + 1, PACKET):
		pkt = data[off : off + PACKET]
		if pkt[0] != 0x47:
			raise SystemExit(f"{path}: lost sync at byte {off}")
		pid = ((pkt[1] & 0x1F) << 8) | pkt[2]
		if pid == NULL_PID:
			continue
		afc = (pkt[3] >> 4) & 0x3
		if not afc & 0x1:
			continue
		start = 4 + (1 + pkt[4] if afc & 0x2 else 0)
		if start >= PACKET:
			continue
		body = pkt[start:]
		per_pid[pid].append(hash(body))
		if pkt[1] & 0x40 and body[:3] == b"\x00\x00\x01":
			starts[pid] += 1
	return per_pid, starts


def conserve(exp: list[int], wire: list[int]) -> dict[str, int]:
	"""Lost, tail and added payloads of one PID, walking the export against the wire."""
	exp_set = set(exp)
	added = sum(1 for h in wire if h not in exp_set)
	j, unmatched, first_match, last_match = 0, [], None, -1
	for i, h in enumerate(exp):
		if j < len(wire) and wire[j] == h:
			j += 1
			first_match = i if first_match is None else first_match
			last_match = i
		else:
			unmatched.append(i)
	first_match = len(exp) if first_match is None else first_match
	head = sum(1 for i in unmatched if i < first_match)
	tail = sum(1 for i in unmatched if i > last_match)
	return {
		"export": len(exp),
		"wire": len(wire),
		"lost": len(unmatched) - head - tail,
		"head": head,
		"tail": tail,
		"added": added,
		"unwalked": len(wire) - j,
	}


def tsp(*args: str) -> str:
	return subprocess.run(["tsp", *args], capture_output=True, text=True).stderr


def main() -> int:
	arm, rate = sys.argv[1], int(sys.argv[2])
	exp, exp_starts = payloads(f"{arm}/export.ts")
	wire, wire_starts = payloads(f"{arm}/wire.ts")
	video = max(exp_starts, key=lambda p: len(exp[p]))
	pids = {pid: conserve(exp[pid], wire.get(pid, [])) for pid in sorted(exp)}
	pids.update({pid: conserve([], wire[pid]) for pid in wire if pid not in exp})

	log = open(f"{arm}/pacer.log").read()
	log = re.sub(r"\x1b\[[0-9;]*m", "", log)
	samples = [dict(kv.split("=", 1) for kv in line.split() if "=" in kv)
		for line in log.splitlines() if "mpegts-pacer: sample" in line]
	done = next((dict(kv.split("=", 1) for kv in line.split() if "=" in kv)
		for line in log.splitlines() if "mpegts-pacer: done." in line), {})
	ms = sorted(int(s["buffer"]) * PACKET * 8 * 1000 / rate for s in samples if "buffer" in s)
	arrival = next((dict(kv.split("=", 1) for kv in line.split() if "=" in kv)
		for line in log.splitlines() if "mpegts-pacer: arrival." in line), {})
	high = int(arrival.get("buffer_high_water", 0))
	export_log = re.sub(r"\x1b\[[0-9;]*m", "", open(f"{arm}/export.log").read())
	stalls = len(re.findall(r"missed its deadline|group evicted|media skipped upstream", export_log))

	cc = sum(1 for line in tsp("-I", "file", f"{arm}/wire.ts", "-P", "continuity", "-O", "drop").splitlines()
		if re.search(r"missing .* packets|discontinuity", line))
	subprocess.run(["tsp", "-I", "file", f"{arm}/wire.ts", "-P", "pcrextract", "--pcr", "--csv",
		"-o", f"{arm}/wire-pcr.csv", "-O", "drop"], capture_output=True)
	prev, worst, over, n = None, 0.0, 0, 0
	for line in open(f"{arm}/wire-pcr.csv").read().splitlines()[1:]:
		pcr = int(line.split(",")[6])
		if prev is not None:
			d = (pcr - prev) / 27000
			n += 1
			worst = max(worst, d)
			over += d > 40
		prev = pcr
	m = re.search(r"OK, ([0-9,]+) with jitter", tsp("-I", "file", f"{arm}/wire.ts", "-P", "pcrverify",
		"--absolute", "--jitter-max", "13", "--bitrate", str(rate), "-O", "drop"))
	jitter_fail = int(m.group(1).replace(",", "")) if m else None

	recorder = None
	if os.path.exists(f"{arm}/arrivals.csv"):
		times = [float(line.split(",")[0]) for line in open(f"{arm}/arrivals.csv").read().splitlines()[1:]]
		gaps = sorted((b - a) * 1000 for a, b in zip(times, times[1:]))
		rows = [line.split(",") for line in open(f"{arm}/backlog.csv").read().splitlines()[1:]]
		queued = sorted(int(q) * 8 * 1000 / rate for t, q in rows)
		steady = sorted(int(q) * 8 * 1000 / rate for t, q in rows if float(t) >= 10)
		steady_gaps = sorted((b - a) * 1000 for a, b in zip(times, times[1:]) if a >= 10)
		moved = re.search(r"read=(\d+) written=(\d+)", open(f"{arm}/recorder.log").read())
		recorder = {
			"export_gap_max_ms": round(gaps[-1], 1) if gaps else None,
			"export_gaps_over_300ms": sum(1 for x in gaps if x >= 300),
			"export_gaps_over_100ms": sum(1 for x in gaps if x >= 100),
			"backlog_peak_ms": round(queued[-1], 1) if queued else None,
			"backlog_p99_ms": round(queued[int(0.99 * (len(queued) - 1))], 1) if queued else None,
			"backlog_over_100ms_s": round(sum(1 for x in queued if x > 100) * 0.005, 2),
			"after_10s": {"backlog_peak_ms": round(steady[-1], 1) if steady else None,
				"export_gap_max_ms": round(steady_gaps[-1], 1) if steady_gaps else None,
				"export_gaps_over_300ms": sum(1 for x in steady_gaps if x >= 300)},
			"read": int(moved.group(1)) if moved else None,
			"written": int(moved.group(2)) if moved else None,
		}

	tot = {k: sum(p[k] for p in pids.values()) for k in ("export", "wire", "lost", "head", "tail", "added")}
	print(json.dumps({
		"arm": arm.rstrip("/").rsplit("/", 1)[-1],
		"payload": tot,
		"pictures": {"video_pid": video, "export": exp_starts[video], "wire": wire_starts.get(video, 0),
			"lost": pids[video]["lost"], "head": pids[video]["head"]},
		"per_pid": {str(p): v for p, v in pids.items() if v["lost"] or v["added"] or v["unwalked"]},
		"pacer": {k: done.get(k) for k in ("dropped", "late_drops", "underruns", "stalls", "resyncs",
			"pcr_inserted", "max_content_gap")},
		"export_stall_events": stalls,
		"recorder": recorder,
		"arrival_max_burst": int(arrival.get("max_burst", 0)),
		"buffer_high_water_ms": round(high * PACKET * 8 * 1000 / rate, 1),
		"buffer_ms": {"peak": round(ms[-1], 1) if ms else None,
			"p99": round(ms[int(0.99 * (len(ms) - 1))], 1) if ms else None, "samples": len(ms)},
		"cc_events": cc,
		"pcr": {"intervals": n, "over_40ms": over, "worst_ms": round(worst, 1), "jitter_fail": jitter_fail},
	}))
	return 0


if __name__ == "__main__":
	sys.exit(main())
