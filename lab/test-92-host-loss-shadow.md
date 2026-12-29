# Test 92: The primary's loss, in shadow

**State: three runs and a reproduction. Losing the primary never ended an export, and cost lane 2 a marked programme switch of at most 0.31 s of waiting. Lane 3 lost nothing while it kept its copy, but every switch between the importers' copies is an unflagged seam: a continuity break on every PID, and up to a second of programme repeated or skipped with the PCR stepping and no `discontinuity_indicator`. That was upstream's design on the lanes' build (reported as moq-dev#11936). Criteria 1 and 3 fail for lane 3. On late-December `main` each seam is declared, the break flagged on every PID except tables repeated less often than the export's delay (the NIT and TDT), which keep an occasional continuity error; the splice itself remains.**

## Objective

Lanes 2 and 3 now run across hosts: each host's importer publishes its own copy of the live feed to the lane's relay on both hosts, and the export on the secondary reads both relays under route standby, the primary's preferred. [T91](test-91-relay-failover-shadow.md) measured relay failover on one host, and its cross-host runs stopped the primary's relay only gracefully. This test asks what each lane's export loses when the primary disappears outright, with no shutdown and no reply, and what it loses when the primary returns.

## Environment

The two live hosts, on the lanes' builds (lane 3's `78148052`, lane 2's `0eb158ee`), on the live feed's multicast group on each host. The shadow runs beside the live lanes on its own ports and broadcasts, and shares nothing with them but the hosts and the feed.

## Procedure

`lab/scripts/t92-hostloss.sh` builds the lanes' shape on spare ports, one relay per lane per host (lane 3's on 4711 primary and 4712 secondary, lane 2's on 4713 and 4714). On each host, an importer per lane reads that host's group and publishes to its lane's relay on both hosts. On the secondary, per lane, an export reads both relays under `--cluster-standby` (the primary's at cost 1, the secondary's at 100) with the lane's options (`pt2`: `--passthrough --delay 2s --follow 30s --stitch`; `ma2`: `--delay 2s --follow 10s --stitch`), and a control reads the primary's relay alone (`pt1` without a follow, `ma1` with it, as in T91). Every relay and client runs a 2 s QUIC idle timeout. Each export's output goes to `t91-meter.py`.

`lab/scripts/t92-events.sh` runs on the secondary: 180 s of baseline, then three rounds. In each, the route is sampled (`t91-route.py`, bytes from the primary's relay ports to each export), then every UDP packet between the hosts on ports 4711–4714 is dropped in both directions on the secondary for 60 s (the primary's loss), then the rules are removed (its return), and 120 s pass before the next round. Each event is stamped with the drop rules' packet count. `t91-grade.py` grades a window from 5 s before to 60 s after each event.

## Pass criteria, fixed before running

1. **Lane 3 at the primary's loss (the decision for lane 3).** At each loss, in every round, `pt2` waits no longer than 1,000 ms, and shows no continuity error, no PCR step back or forward jump, and no exit.
2. **Lane 2 at the primary's loss (the decision for lane 2).** At each loss, in every round, `ma2` waits no longer than 2,500 ms (one idle timeout and the switch) and does not exit. Its continuity errors and PCR steps are reported: a switch between importers' copies is a marked programme switch.
3. **The primary's return.** At each return, `pt2` meets criterion 1's terms and `ma2` criterion 2's.
4. **The loss lands.** At each loss, the drop rules count packets, and `pt1` and `ma1` each wait over 2,000 ms or exit. A round where either fails is void.
5. **Attribution.** Before each loss, `pt2` and `ma2` each read over 5 Mb/s from the primary's relay. A round where one does not is reported for that lane and not counted toward criteria 1–2.
6. **Safety.** The drop rules match only the shadow's ports; every live unit's restart count is the same at the end as at the start, and each host keeps over 2 GB of memory available; otherwise the shadow comes down at once.

## Results

One run, December 2026, 180 s of baseline. The drop rules counted 645, 654 and 699 packets over the three losses, and both controls reached end of stream within each loss and restarted. Before each loss, `pt2` read 25.6–25.8 Mb/s and `ma2` 24.7–25.5 Mb/s from the primary's relays. Baseline largest waits were 3–4 ms.

| Export | Event | Largest wait (ms), rounds 1 / 2 / 3 | Continuity errors | PCR steps | Exits |
| --- | --- | --- | --- | --- | --- |
| `pt2` | loss | 3 / 3 / 3 | 0 / 0 / 0 | none | none |
| `pt2` | return | 5 / 4 / 3 | 0 / **12** / 0 | round 2: **−141 ms, −944 ms** | none |
| `ma2` | loss | 10 / 5 / 8 | 0 / 1 / 0 | none | none |
| `ma2` | return | 8 / 4 / 8 | 0 / 0 / 1 | none | none |

The importers' identities name the copy each export read. **Lane 2's export read the primary's copy before every loss.** It switched to the secondary's copy 1.2 s after each loss and back 3.1–4.4 s after each return, each switch a marked programme switch; the two continuity errors are one each on the video PID. **Lane 3's export read the secondary's copy throughout**, which the primary's relay served, so at each loss it changed relay but not copy, and logged no switch. A switch between copies at the primary's loss was therefore exercised for lane 2 only.

At round 2's return, `pt2` reconnected to the primary's relay 3.3 s after the rules came off, 0.8 s before the secondary's importer reconnected to that relay. In between, the relay held only the primary's copy: the export switched to it (`the replacement took over the release`), then back to the secondary's copy when that copy reappeared. The first stitch was clean. The second repeated time: PCR steps of −141 ms and −944 ms on the PCR PID, one continuity error on each of the six PIDs in each of two seconds, no wait and no exit. In rounds 1 and 3, the importer reconnected first and the export never switched.

Safety held: no live unit restarted (one that restarts on its own, `srt-send-rx-quortex`, kept its count), the secondary kept over 10 GB of memory available, and the rules were removed at the end.

**Fidelity.** The primary was cut off on the secondary only, so its processes kept running and its importer kept its copy on its own relay; a real loss would end them, and its return would bring new importers, each the newest announcement. Dropping outbound packets made the secondary's sends fail locally, and TCP was not blocked, so the clients' WebSocket fallback was refused at once instead of timing out. Neither changed detection: each QUIC session ended at its 2 s idle timeout.

## Conclusions

- **Losing the primary does not end either lane, and costs lane 2 little.** Across nine losses in three runs, neither export exited; lane 2 made a marked programme switch to the secondary's copy each time, waiting at most 0.31 s, with one continuity error on the video PID in four of the nine.
- **Lane 3 is only as good as its seams.** Where the export kept its copy across the loss (the first run), it lost nothing. Where the loss changed its copy (two rounds of the third run), the seam broke continuity on every PID, and once stalled the output 0.56 s and skipped 1.03 s of programme. The primary's return and any restart of an importer the export reads make the same seam, which is how the first run's return race repeated 0.94 s.
- **Which copy a relay serves is not under our control.** It is neither the oldest nor the newest announcement: a restarted importer's fresh copy took the release in one round of six. So a host's loss changes lane 3's copy, and makes this seam, about as often as not.
- **The seam is upstream's design** (below): the replacement's packets go out verbatim from its first group start, on a clock of their own, unflagged. Until it is declared or aligned (moq-dev#11936), redundancy for lane 3 trades a host's loss for a glitch of up to a second at the site, at the loss or at the return.

## Reproduction: a switch and straight back, on one relay

**Procedure.** `lab/scripts/t92-switchback.sh`, on one host, one relay, lane 3's options throughout. Importer A publishes the host's group (`import ts --passthrough`); an export reads the broadcast (`--passthrough --delay 2s --follow 30s --stitch`) into `t91-meter.py`. After 20 s, each round starts importer B on the same group, which as the newest announcement takes the release (the export logs `the replacement took over the release`); B is stopped with SIGINT a dwell later, and the export returns to A's copy, the one it left. Dwells 0.5, 1, 2, 5 and 10 s, two rounds each, 25 s apart. The dwell graded is the measured one, between the export's two take-overs. Run first on the lanes' build, then on current `main`.

**Criteria, fixed before running.**

1. **Reproduced.** At least two returns after a measured dwell of 1 s or less show a PCR step back or a continuity error within 10 s of the return.
2. **Quickness.** Each dwell's returns are reported; errors at a return after 10 s mean any return to a copy just left, not a quick one.
3. **The switch itself.** Between B's take-over and the return, at dwells of 2 s or more, no PCR step or continuity error; otherwise any switch between copies fails, not a return.
4. **The meter fires.** It flagged T92's round 2 return (PCR steps of −141 and −944 ms), so a clean round is not a blind one.

**Results.** Reproduced on both builds, at every dwell. Each seam reaches the output 2.0 s after its take-over (the export's delay), with one continuity error on each PID. Forward PCR jumps count only above 500 ms.

| Dwell (s) | `78148052`: return to A, PCR step (ms) | `main` `b04c5b6f`: switch to B; return to A, PCR step (ms) |
| --- | --- | --- |
| 0.5, 0.5 | −477; −528 | none; −536 · none; −526 |
| 1, 1 | +524 then −19; −25 | none; +531 · none; none |
| 2, 2 | −123; −315 | none; −822 · none; +802 then −810 |
| 5, 5 | −176; −262 | +820; −205 · none; −25 |
| 10, 10 | −389; −308 | none; −295 · none; −434 |

Criteria 1 and 2: reproduced, and not a matter of quickness: a return after 10 s steps the PCR as one after 0.5 s does. Criterion 3: the switch to B breaks continuity on every PID too, and once jumped 820 ms; only its PCR is usually within the meter's threshold. A replacement that has been live for a while starts at its newest group, which began up to a group before the position released, so the return repeats; a fresh importer's first group is close to the live edge. The cause is in `Release::take_over`: the replacement carries on from its first group start, on a fresh clock, its packets verbatim, so nothing marks the step. Upstream documents the continuity break as intended ("as a splice in the source would") but not the clock step; reported as moq-dev#11936.

**Re-run on `main` with the seam declared** (moq-dev#12967), the same procedure and dwells, on the tertiary from a clip played into the group; `t91-meter.py` now also logs each packet flagged discontinuous, since it skips their PCR and continuity checks. Criteria, fixed before running: (5) every take-over that reaches the output, switch and return, is declared: a discontinuity indicator on each PID the meter saw step at the reproduction's seams, within 3 s of the take-over; (6) the meter counts no undeclared PCR step or continuity error within 10 s of any take-over; (7) criterion 3's switch, as before, and the output's largest wait at a seam is reported.

**Results on `main` `0696908f5`.** No undeclared PCR step at any of the 20 take-overs (the reproduction's `main` run had one at 9 of its 10 returns). The meter does not check a flagged packet's PCR, so this run does not measure the step itself: by upstream's design the replacement still runs on its own clock from its group start, so a seam still repeats or skips up to a group, now flagged. Each take-over reached the output 1.0–2.0 s later behind adaptation-only packets flagging the discontinuity on every elementary-stream and PSI PID (PAT, PMT, SDT, video, both audio, teletext and the three SCTE-35 PIDs), each carrying the counter its PID continues from. Two continuity errors remain, both undeclared, on the sparse SI PIDs: the NIT (PID 16) 1.3 s and the TDT (PID 20) 12 s after the same return; the NIT was declared at 5 take-overs of 20, the TDT at 1. Upstream documents this: a PID not in the export's buffer at the switch, "such as a table repeated less often than the delay", stays unmarked, since a packet added later would move every PCR after it. The largest wait was 18.9 ms. TSDuck's `continuity` plugin, on a capture of the whole run (`CAPTURE=1`), reports the same two errors and nothing else, and 13 errors on the 2-round capture once its flags are cleared. Criterion 5 is met for every PID repeated within the 2 s delay, criterion 6 fails on the NIT once, criterion 7 holds (no undeclared PCR step or continuity error at a switch). So the seams lane 3 makes are now declared, except on tables repeated less often than its delay, which keep an occasional TR 101 290 priority 1 continuity count. Declared is not seamless: an IRD still meets a splice of up to a second, now flagged so it can reset its clock rather than glitch on an unannounced step; no IRD has been tested on one.

The first pass on this build used a meter that updated its counters only on payload packets, so it counted each declared seam's next packet as an error (6–16 a seam); with the counter taken from the marker, a 2-round capture graded clean, and the run above was repeated whole.

## Second run: lane 3 changing copies at the loss

**Procedure.** As the first run, on a fixed schedule (`t92-events.sh drop` on the secondary): 40 s before each loss, a lane 3 importer is stopped and restarted (`t92-events.sh restart`), so that `pt2` reads the primary's copy into the loss. The second run restarted the primary's importer, expecting its new copy, as the newest announcement, to take the release; the third restarts the secondary's, leaving the primary's copy alone for a moment.

**Criteria, fixed before running.** Criteria 1–6 as above, plus:

7. **Copy attribution.** Before each loss, `pt2`'s last take-over names the primary's current lane 3 importer. A round where it does not is reported and not counted toward criterion 1.

**Results, second run (the primary's importer restarted).** Criterion 7 failed in every round: no restarted primary copy took the release, so `pt2` stayed on the secondary's copy and lost nothing (waits 3–4 ms, no continuity error). `ma2` waited at most 14 ms, with one video continuity error at each loss and each return.

**Results, third run (the secondary's importer restarted).** Each restart moved `pt2` to the primary's copy (a seam: continuity on every PID, the PCR back 456 and 457 ms in rounds 1 and 3). The secondary's fresh copy then took the release in round 2 only, so rounds 1 and 3 count. At those losses, `pt2` changed to the secondary's copy 0.9 s after the rules went on; its seam broke continuity on seven PIDs, and in round 3 the output stalled 559 ms and the PCR jumped forward 1,028 ms. At their returns it went back to the primary's copy 3.1 s after the rules came off, again a seam (round 3: the PCR back 208 ms). `ma2` waited 18, 167 and 309 ms at the three losses, with no continuity error and no exit. Criterion 1 fails for lane 3 on both counted rounds, criterion 3 on both returns; criteria 2 and 4–6 are met. Safety held as before.
