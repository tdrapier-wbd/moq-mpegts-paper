# Test 95: per-receiver compute of three fan-out shapes on one box (P2-z)

**State: criteria fixed; not yet run.**

## Objective

What each receiver costs the box that serves it, for the three ways a distributor fans one 10 Mb/s feed out: one SRT listener serving every caller, `moq-relay` serving every subscriber, and a segmented origin serving every player. [T43](test-43-fanout-current-build.md) measured the relay alone (1.258 % of a core and 2.62 MB per subscriber on its 2-vCPU host); [Economics](../docs/economics.md) §4.3 sizes SRT's boxes without a measurement, and its §10 asks what SRT costs to fan out. This test puts the three on one box under one instrument, so their slopes compare with each other; against T43 the relay's slope is a cross-check across hosts, not a comparison.

## Environment

- **Box under test:** an on-demand host (8 vCPU), the server pinned to two vCPUs that are the two hardware threads of one core (`taskset -c 0,4`), as T43's 2-vCPU host is; the source, segmenter and driver on the other six. No standing units.
- **Load host:** a second on-demand host in the same region, 8 vCPU, its CPU and memory sampled every 5 s.
- **Source:** the reference clip (9.95 Mb/s, 4.57 % stuffing) paced by `tsp -P regulate`, from its start; each arm runs under 10 minutes of it.
- **Shapes:** SRT through [`srt-fanout.c`](scripts/srt-fanout.c), one libsrt listener sending each 1316-byte message to every caller, non-blocking, so every caller shares one multiplexer's threads; the callers are [`srt-sink-many.c`](scripts/srt-sink-many.c). `moq-relay` at `main` `0696908f5`, GSO on, fed by one importer on the box, its subscribers one `moq export ts --delay 2s` each. nginx 1.28 (two workers, `sendfile`) serving T61's epoch segmenter at 2 s segments, its players [`t78-edge-load.py`](scripts/t78-edge-load.py), each polling the playlist every second and fetching every new segment once.

## Procedure

Seven arms, one at a time: SRT at 120 ms latency, clear and with AES-128, and at 1 s; SRT split over two listener processes on two ports, half the callers each; the relay; the origin over HTTP/1.1 and over TLS 1.3. Per arm, receivers are added in steps to N = 50, 100, 150, 200, 250 and 300, each step settled for 30 s and measured for 45 s, nothing removed until the end. Every second, the server's whole session is sampled: CPU ticks, RSS, threads, and the box's interface counters ([`p2z-serve.sh`](scripts/p2z-serve.sh)). The load is [`p2z-load.sh`](scripts/p2z-load.sh), the matrix [`p2z-drive.sh`](scripts/p2z-drive.sh), and the grade [`p2z-grade.py`](scripts/p2z-grade.py): per step, the server's CPU as a percentage of one core, its RSS and the interface's send rate per receiver, over the measure window; the slopes by least squares over the steps before the knee.

```bash
# box under test, in tmux; LOAD is the load host's ssh alias, SELF this host's private address
LOAD=<load-host> SELF=<box-private-ip> bash lab/scripts/p2z-drive.sh ~/p2z
```

## Pass criteria, fixed before running

1. **Valid.** At the first step every receiver is served: the send rate per receiver within 5 % of the shape's wire rate for this source (SRT about 1.037× of the source, the relay about 0.98×, segmented HTTP about 1.03×), every SRT caller connected and none broken, every export alive, no player error. The load host keeps under 85 % CPU and over 1 GB available at every step; a step where it does not is the load host's knee, reported and left out of the fit.
2. **Per receiver, each shape:** the CPU slope (% of one core per receiver) with its r², the RSS slope, the send packet rate per receiver, and the knee: the first step whose send rate per receiver falls below 98 % of the first step's, or whose CPU reaches 95 % of the two vCPUs. A fit with r² under 0.95 is reported as not linear rather than as a slope.
3. **The comparison:** SRT's and the origin's slopes against the relay's on the same box, as ratios; T43's 1.258 % is set beside the relay's slope with its host named.
4. **SRT's threads:** whether two listener processes reach a later knee than one at the same latency, and whether encryption or the 1 s latency moves the slope by more than 10 %.

_Predicted._ The origin is cheapest per receiver, its bytes sent by the kernel from the page cache. SRT's listener knees first: its one send thread makes a system call per packet per caller, about 950 a second each, so one process caps near one core. Two processes reach a later knee. The relay sits between, near T43's slope.

## Limits, stated in advance

- One box type and one source, one run per arm, two hosts in one region: the slopes are this box's, and the ranking is what transfers.
- The SRT listener is the campaign's own, not a vendor's; a product may batch sends or run one process per caller.
- The outage burst (a 4 s break on every receiver, then the recovery's peak send rate) is not in this run.
