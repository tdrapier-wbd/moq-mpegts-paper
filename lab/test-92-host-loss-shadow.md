# Test 92: The primary's loss, in shadow

**State: run once, three rounds. Losing the primary cost neither lane's export a wait over 10 ms or an exit in any round, and lane 3 no continuity error; criteria 1, 2 and 4–6 are met. Criterion 3 fails for lane 3: at one of three returns, a reconnection race switched its export between the importers' copies twice in 0.8 s, and the second stitch stepped the PCR back 0.94 s with a continuity error on every PID.**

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

- **The primary's loss costs both lanes nearly nothing in this shape.** Through three losses, neither export waited longer than 10 ms or exited. Lane 3 lost nothing, though without changing copies. Lane 2 made a marked programme switch to the secondary's copy each time, with one video continuity error in one round of three.
- **The primary's return is the weak point for lane 3.** When the export reconnects to the primary's relay before the secondary's importer does, it switches copies twice in under a second, and the second stitch can repeat almost a second of the programme with continuity errors on every PID. On the live lane, that would be a brief glitch at the site when the primary comes back, not when it goes.
- One run; the race's rate (one return in three) is not established, and lane 3's switch between copies at a loss is not yet exercised.
