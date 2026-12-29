# Test 95: per-receiver compute of three fan-out shapes on one box (P2-z)

**State: run; criteria 1–4 graded, with the relay's arms and the TLS arm repeated (Results 1).**

## Objective

What each receiver costs the box that serves it, for the three ways a distributor fans one 10 Mb/s feed out: one SRT listener serving every caller, `moq-relay` serving every subscriber, and a segmented origin serving every player. [T43](test-43-fanout-current-build.md) measured the relay alone (1.258 % of a core and 2.62 MB per subscriber on its 2-vCPU host); [Economics](../docs/economics.md) §4.3 sizes SRT's boxes without a measurement, and its §10 asks what SRT costs to fan out. This test puts the three on one box under one instrument, so their slopes compare with each other; against T43 the relay's slope is a cross-check across hosts, not a comparison.

## Environment

- **Box under test:** an on-demand host (8 vCPU), the server pinned to two vCPUs that are the two hardware threads of one core (`taskset -c 0,4`), as T43's 2-vCPU host is; the source, segmenter and driver on the other six. No standing units.
- **Load host:** a second on-demand host in the same region, 8 vCPU (48 for the relay's arms, Results 1), its CPU and memory sampled every 5 s.
- **Source:** the reference clip (9.95 Mb/s, 4.57 % stuffing) paced by `tsp -P regulate`, from its start; each arm runs under 10 minutes of it.
- **Shapes:** SRT through [`srt-fanout.c`](scripts/srt-fanout.c), one libsrt listener sending each 1316-byte message to every caller, non-blocking, so every caller shares one multiplexer's threads; the callers are [`srt-sink-many.c`](scripts/srt-sink-many.c). `moq-relay` at `main` `0696908f5`, GSO on, fed by one importer on the box, its subscribers one `moq export ts --delay 2s` each. nginx 1.28 (two workers, `sendfile`) serving T61's epoch segmenter at 2 s segments, its players [`t78-edge-load.py`](scripts/t78-edge-load.py), each polling the playlist every second and fetching every new segment once.

## Procedure

Eight arms, one at a time: SRT at 120 ms latency, clear and with AES-128, and at 1 s; SRT split over two listener processes on two ports, half the callers each; the relay on each lane (the passthrough arm added before it ran, below); the origin over HTTP/1.1 and over TLS 1.3. Per arm, receivers are added in steps to N = 50, 100, 150, 200, 250 and 300, each step settled for 30 s and measured for 45 s, nothing removed until the end. Every second, the server's whole session is sampled: CPU ticks, RSS, threads, and the box's interface counters ([`p2z-serve.sh`](scripts/p2z-serve.sh)). The load is [`p2z-load.sh`](scripts/p2z-load.sh), the matrix [`p2z-drive.sh`](scripts/p2z-drive.sh), and the grade [`p2z-grade.py`](scripts/p2z-grade.py): per step, the server's CPU as a percentage of one core, its RSS and the interface's send rate per receiver, over the measure window; the slopes by least squares over the steps before the knee.

```bash
# box under test, in tmux; LOAD is the load host's ssh alias, SELF this host's private address
LOAD=<load-host> SELF=<box-private-ip> bash lab/scripts/p2z-drive.sh ~/p2z
```

## Pass criteria, fixed before running

1. **Valid.** At the first step every receiver is served: the send rate per receiver within 5 % of the shape's wire rate for this source (SRT about 1.037× of the source, the relay about 0.98×, segmented HTTP about 1.03×), every SRT caller connected and none broken, every export alive, no player error. The load host keeps under 85 % CPU and over 1 GB available at every step; a step where it does not is the load host's knee, reported and left out of the fit.
2. **Per receiver, each shape:** the CPU slope (% of one core per receiver) with its r², the RSS slope, the send packet rate per receiver, and the knee: the first step whose send rate per receiver falls below 98 % of the first step's, or whose CPU reaches 95 % of the two vCPUs. A fit with r² under 0.95 is reported as not linear rather than as a slope.
3. **The comparison:** SRT's and the origin's slopes against the relay's on the same box, as ratios; T43's 1.258 % is set beside the relay's slope with its host named.
4. **SRT's threads:** whether two listener processes reach a later knee than one at the same latency, and whether encryption or the 1 s latency moves the slope by more than 10 %.

**Added after the relay arm, before an eighth arm ran.** The relay arm's exports rebuild the multiplex (the media-aware lane), about 12 % of a load-host core and 100 MB each, so the load host knees at 100 subscribers. Arm `moqpt` runs the relay with the importer and every export on the passthrough lane (`--passthrough`), the lane the paper leads with, under the same criteria; the lane's effect on the relay's slope is read from the steps both arms hold validly.

_Predicted._ The origin is cheapest per receiver, its bytes sent by the kernel from the page cache. SRT's listener knees first: its one send thread makes a system call per packet per caller, about 950 a second each, so one process caps near one core. Two processes reach a later knee. The relay sits between, near T43's slope.

## Limits, stated in advance

- One box type and one source, one run per arm, two hosts in one region: the slopes are this box's, and the ranking is what transfers.
- The SRT listener is the campaign's own, not a vendor's; a product may batch sends or run one process per caller.
- The outage burst (a 4 s break on every receiver, then the recovery's peak send rate) is not in this run.

## Results

Box: 8 vCPU, the server on CPUs 0 and 4; build `0696908f5`; one run per arm.

1. **Valid, with three repairs.** At every step up to its knee each shape served every receiver at its wire rate. SRT sent 10.44–10.46 Mb/s per caller (1.050× of the source), with every caller up and none broken. The relay sent 9.74–9.77 on the media-aware lane (0.98×) and 10.48–10.49 on the passthrough lane (1.054×, [T14](test-14-data-plane-comparison.md)'s ratio for that lane). nginx sent 9.84–10.33: a 45 s window holds 22 or 23 of its 2 s segments, ±2.2 %. The repairs:
   - **The relay's subscribers outgrew the load host.** Each export took 12 % of a load-host core and 100 MB on the media-aware lane, and 7.4 % and 108 MB on the passthrough lane, so the 8-vCPU host passed 85 % from 100 subscribers. Both lanes were re-run against a 48-vCPU load host, which stayed under 78 % at every step; only those runs are graded.
   - **The load host passed 85 % at 300 callers in three SRT arms** (94–95 % with one listener, 85 % with two). Those steps are left out.
   - **The first TLS run met the HTTP arm's players still fetching**: the load generator's workers outlived their parent. The load now stops each generator's whole process group, and the TLS arm was re-run alone. The players' error counts were not recorded (they are written only at exit), so for the origin the send rate is the evidence of service.
2. **Per receiver:**

| Shape | CPU, % of a core | r² | RSS, MB | Packets sent per second | Knee |
| --- | --- | --- | --- | --- | --- |
| SRT, 120 ms | 0.636 | 1.000 | 0.785 | 1,090 | 250: the send thread at 98 % of a core, 2.25 Gb/s in all |
| SRT, 120 ms, AES-128 | 1.5 at 50 callers, the only step before the knee | — | — | 1,090 | 100: 738 Mb/s in all |
| SRT, 1 s | 0.644 | 1.000 | 0.785 | 1,090 | 250 |
| SRT, two listeners | 0.637 | 0.998 | 0.785 | 1,070 | none to 250 (2.61 Gb/s, 158 %) |
| Relay, media-aware lane | 0.871 | 0.992 | 1.94 | 850 | 250: CPU at 196 % |
| Relay, passthrough lane | 0.478 | 1.000 | 0.381 | 890 | none to 300 (3.15 Gb/s, 144 %) |
| Origin, HTTP/1.1 | 0.0089 | 0.999 | 0.0006 | 140 | none |
| Origin, TLS 1.3 | 0.090 | 0.999 | 0.028 | 140 | none |

The origin's packets are counted before the interface segments them. The 98 % test flags step 250 on both origin arms (97.1 % and 97.9 % of the first step), inside the window's segment count, with the server at 2.3 % and 22 % of a core: no knee.

3. **Against the relay's passthrough lane:** SRT costs 1.33× in the clear and about 3.2× with AES-128, the encrypted comparison, since the relay always encrypts; the media-aware lane 1.82×; the origin 0.019× over HTTP and 0.19× over TLS. T43's 1.258 % (`moq-relay` 0.15.1, the media-aware lane, a 2-vCPU host) sits beside the media-aware lane's 0.871 % on this build and box.
4. **SRT's threads:** one listener's knee is its send thread; two listeners reach none within the valid steps, at the same slope. AES-128 multiplies the slope by about 2.4; a 1 s latency moves it by 1.3 %.

_Prediction_: the origin is cheapest, confirmed. SRT knees first with AES-128; in the clear it knees at the same step as the media-aware relay. The relay does not sit between: its passthrough lane costs less than SRT and its media-aware lane more, neither near T43's slope.

## Conclusion

Per 10 Mb/s receiver on one box, the segmented origin is cheapest by far, nginx sending from the page cache (0.009 % of a core, 0.09 % over TLS). `moq-relay` on the passthrough lane follows (0.48 %, no knee at 300 receivers on two hardware threads), then the campaign's libsrt listener (0.64 % in the clear, but one send thread caps a process near 2.2 Gb/s), then the relay's media-aware lane (0.87 %). Encrypted, SRT costs about 1.5 % and knees under 100 callers. The ranking is this box's; what moves a box count is that an encrypted SRT listener serves fewer than 100 callers per process, its encryption done in its one send thread.

**Not established:** the outage burst; a vendor's SRT gateway; nginx with kernel TLS; other box types.
