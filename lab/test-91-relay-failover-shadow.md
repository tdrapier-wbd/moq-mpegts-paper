# T91 — The lanes' relay failover, in shadow

**State: run once, three rounds. With two relays, the passthrough export loses nothing at a restart or a crash of the relay it reads; the media-aware export loses nothing at a restart and up to 307 ms at a crash, which its one-relay control rides out. A graceful restart costs a one-relay export about 14 s, a crash 0–2 s. Criterion 1 fails as written by 2 ms and 10 ms against a 15-minute baseline that sat below the exports' own spread. Across hosts, ungraded runs lost nothing to an importer stopping or the primary's relay draining (no hard kill across hosts yet), and lanes 3 and 2 now run that shape.**

## Objective

Each hand-off lane reads one relay, so restarting that relay, to upgrade it or move it, costs the lane an outage the receiving site sees. Route standby (`--cluster-standby`) lets an export read two relays and move to the second when the first is lost; [T90](test-90-export-rtp-pair.md) Part D measured it for the passthrough pair's legs, with each importer publishing to two relays: a lost or halted relay cost its leg 0.3–1.2 s.

This test asks the question the lanes need answered before they take two relays: on the live feed, across the two hosts, does a graceful restart of the relay an export reads cost that export nothing the site would act on, for the passthrough lane and the media-aware lane alike? And what does a crash of that relay cost, beside what one relay costs today?

## Environment

- **Build:** `moq-dev` `main` `82b50d4111` for every relay, import and export: later than both lanes' builds, and carrying route standby (#10314, #10968) and the export's own pacing (#10829).
- **Primary:** two standalone relays (not clustered with each other) on its private address, ports 4711 and 4712. Two imports from the live feed's loopback group, each `--cluster-connect` to both relays: `pt`, `import ts --passthrough` as lane 3's publisher; `ma`, `import ts --program 1` as lane 2's.
- **Secondary:** per lane, a two-relay export (`pt2`, `ma2`) reading both relays with `--cluster-standby`, relay 1 at cost 1 and relay 2 at cost 100, so it reads relay 1 while relay 1 is up; and a one-relay control (`pt1`, `ma1`) reading relay 1 alone, as the lanes read their relay today. Export options are the lanes': `--passthrough --delay 2s` for `pt1`, `--delay 2s --follow 10s --stitch` for both `ma` exports; `pt2` adds `--follow 30s --stitch`, as T90's legs.
- **Timeouts:** a QUIC idle timeout of 2 s on every relay and client, so both ends of each session agree. Each process runs under a supervisor that restarts it 2 s after it exits, as the lanes' units do.
- **Instrument:** each export's output goes to [`t91-meter.py`](scripts/t91-meter.py), which logs every wait between reads over 40 ms (TR 101 290's PCR repetition limit), continuity errors per PID, and each PCR that steps back or forward by over 500 ms. Before each event, [`t91-route.py`](scripts/t91-route.py) captures 3 s on the secondary and attributes the bytes from each relay port to the export that owns the receiving socket.
- **Isolation:** nothing touches a standing unit or a lane; the shadow reads the same loopback group the lanes' sources read.

## Procedure

Copy `t91-shadow.sh`, `t91-meter.py`, `t91-route.py` and `moq-cli-flags.sh` to `~/t91/scripts` on both hosts, then:

```bash
# primary, then secondary
PRIV_P=<primary-private-ip> BIN=~/bin-82b50d41 setsid bash ~/t91/scripts/t91-shadow.sh primary   </dev/null >/dev/null 2>&1 &
PRIV_P=<primary-private-ip> BIN=~/bin-82b50d41 setsid bash ~/t91/scripts/t91-shadow.sh secondary </dev/null >/dev/null 2>&1 &
# laptop, in tmux
tmux new-session -d -s t91-events 'PRIV_P=<primary-private-ip> bash lab/scripts/t91-events.sh > ~/t91-events.log 2>&1'
```

[`t91-events.sh`](scripts/t91-events.sh) waits 15 min of baseline, then runs three rounds of four events, 5 min apart: relay 1 restarted (SIGTERM), relay 1 killed (SIGKILL), relay 2 restarted, relay 2 killed, each relay back 2 s later. Each event window runs from 5 s before the event to 60 s after it, far beyond the 2 s idle timeout. The baseline for an export is its largest wait between reads over the 15 min before the first event. The rig comes down with `t91-shadow.sh down` on each host.

## Pass criteria, fixed before running

1. **Graceful restart, carrying relay (the decision).** At each relay 1 restart, in all three rounds, `pt2` and `ma2` each show no wait longer than its baseline, no continuity error, no PCR step back or forward jump, and no exit. Met, the lanes can take two relays; their move is a separate change with the receiving site told.
2. **Crash, carrying relay.** At each relay 1 kill, `pt2`'s and `ma2`'s largest wait is shorter than its control's (`pt1`, `ma1`) at the same event, and neither shows a PCR step back (repeated time, which a continuity check does not see). Each wait is reported.
3. **The standby relay.** At each relay 2 event, `pt2` and `ma2` meet criterion 1's terms, and `pt1` and `ma1` show nothing beyond their baselines.
4. **The event bites.** At each relay 1 event, `pt1` and `ma1` each show a wait over 500 ms. A relay 1 event at which a control does not is void for that lane.
5. **Attribution.** Before each relay 1 event, `pt2`'s and `ma2`'s media comes from relay 1 (over 5 Mb/s from port 4711, under 1 Mb/s from 4712). An export reading relay 2 instead has that event graded under criterion 3, and that round's relay 2 events under criteria 1 and 2.
6. **Imports.** Each import exit is reported with the event it follows; one at an event counts against criteria 1–3 through the exports' waits.
7. **Safety.** Every standing unit's and lane's restart count is the same at the end as at the start, and either host keeps over 2 GB of memory available; otherwise the shadow comes down at once.

## Results

One run, three rounds, graded by [`t91-grade.py`](scripts/t91-grade.py) over each event's window. Baselines (largest wait over the 15 min before the first event): `pt2` 8.0 ms, `pt1` 20.3, `ma2` 18.3, `ma1` 23.2. Largest wait per export at each relay 1 event, rounds 1, 2, 3:

| Event | `pt2` (two relays) | `pt1` (one relay) | `ma2` (two relays) | `ma1` (one relay) |
| --- | --- | --- | --- | --- |
| Restart (SIGTERM) | 6, 10, 3 ms | dark 13.6 s each round (exit, then no media until the importer is back) | 9, 17, 28 ms | dark about 14 s each round (exit after `--follow`, then as `pt1`) |
| Kill (SIGKILL) | 10, 7, 4 ms | exit and about 2 s lost; 1,195 ms; 1,456 ms | 123, 186, 307 ms | 9, 12, 19 ms |

Neither two-relay export exited, showed a continuity error or a PCR step at any event, and its packet count per 10 s held through every restart. After 65 event-free hours, the largest wait over those hours was 30.4 ms for `pt2` and 30.6 ms for `ma2`.

1. **Not met as written.** At two of six cells a wait exceeds its baseline: `pt2` 10 ms against 8.0 (round 2), `ma2` 28 ms against 18.3 (round 3). Both are under the meter's 40 ms threshold and inside each export's event-free maximum; nothing else moved.
2. **Passthrough: met.** `pt2`'s largest wait (4–10 ms) is far below `pt1`'s (an exit, then 1.2 and 1.5 s with 10–12 continuity errors and the PCR jumping forward by the gap; no step back). **Media-aware: void by criterion 4**, and against it: `ma1` rode out every crash, its 2 s delay covering the relay's 2 s absence, while `ma2`'s move to relay 2 cost 123–307 ms of output, with no continuity error and no PCR step, its next 10 s count back to normal.
3. **Met.** At every relay 2 event, `pt2` ≤ 7 ms and `ma2` ≤ 11 ms, within baseline, no exit; the controls showed nothing.
4. **Restarts bite both controls** (13.6–14 s dark; the meter logs no wait across an exit, so the outage is from the exit's last read to the first full 10 s count after it). **Kills bite `pt1` in all three rounds and `ma1` in none**, so the media-aware kills are void.
5. **Met.** Before each relay 1 event, `pt2` and `ma2` read 24.8–25.8 Mb/s from port 4711 and 0.02–0.06 Mb/s from 4712.
6. **No import exited.** At each graceful restart both importers took the relay's GOAWAY, dialled it again, were told it was going away, and held the old session until the relay's 10 s drain closed it; they were back 13.7 s after the event.
7. **Met for the rig.** One lane restart fell in the window (`srt-lane-pt`, 16:32:14Z), from a restart of lane 3's relay to enable its stats, which the rig did not touch. With the rig still up 65 h later, the hosts had 11.4 and 9.6 GB available.

**Why a graceful restart costs a lone relay more than a crash.** On SIGTERM the relay sends GOAWAY with no new address, refuses every new session, drops its subscribers at once, and keeps the publisher's session until `--drain-timeout` (default 10 s) expires; it then exits, and its supervisor starts it 2 s later. With no second relay, nothing serves the broadcast for those 12 s and the importer's reconnect. A crash leaves only the restart delay and the idle timeout.

**After the events.** At 01:25:00Z the next night the source's clock stepped back 6,719 s without a discontinuity indicator. On `82b50d41` both importers republished in-process; the passthrough exports carried the step (a PCR step back, 17 continuity errors), the media-aware ones one continuity error. The standing publisher (`3c0daa21b`) exited on both hosts on _frame timestamp … below the previous group's start_ and was restarted 5 s later.

## Conclusions

- **Two relays make a relay restart free for both lanes' exports**, where one relay costs about 14 s. For the passthrough lane a crash is free too; for the media-aware lane a crash costs up to 0.3 s that its one-relay control's 2 s delay already absorbs, at a 2 s restart.
- **Restarting a lone relay gracefully is the most expensive way to restart it** under the default drain. A one-relay lane is restarted with a short `--drain-timeout`, or not by SIGTERM, until it has a second relay.
- Both relays here were on one host, fed by one importer per lane, so a move between them crossed no importer. Losing the host loses both, and a second host's relay carries another importer's copy: this test says nothing about that move.

## Across hosts: ungraded runs, then the lanes

Lane 3's shape across hosts, on its `78148052` binaries: a relay on each host, each host's importer (from its own SRT feed) publishing `--passthrough` to both relays, and an export on the secondary reading both under `--cluster-standby` (the primary's relay at cost 1) with `--follow 30s --stitch`, all at a 2 s idle timeout. In a 103 s shadow run, the primary's importer was stopped 49 s in and its relay 30 s later (a graceful stop: it drained for 10 s; see Corrections): the export's output read 25.0 Mb/s in every second from the second on, never waited over 50 ms, and `tsp -P continuity` printed nothing. No criteria were fixed and nothing was graded.

Lane 3 then moved to this shape (procedure in the lab's private instructions). Restarting the primary's importer on the live lane switched the export to the secondary's copy and, 1.2 s later, to the new primary copy (`the replacement took over the release`, twice), with no unit restart; 15 s of the lane's output afterwards carried 249,117 packets and no continuity error. The export logs its release clock only when its dropped, trimmed, gap or out-of-tolerance count changes; none changed at either switch, so the replacement kept the release clock with no gap, drop or trim.

Lane 2's shape is the same on its `0eb158ee` binaries, with media-aware importers (`--program 1`) and the export at `--delay 2s --follow 10s --stitch`. Two 105 s shadow runs stopped one importer each (the primary's, then the secondary's), and the primary's relay drained 30 s later. In both, the output never fell below 20 Mb/s in any second, never waited over 50 ms, and `tsp -P continuity` printed nothing. Neither export logged a copy switch, so which copy each read, and whether either importer stop was exercised, is not known. Lane 2 then moved to this shape: at start, its export switched from the secondary's copy to the primary's within 6 ms (`broadcast replaced`), and the output carried video and both audio streams.

The primary's loss, in shadow, is [T92](test-92-host-loss-shadow.md)'s. Not yet measured, for either lane: a hard kill of the primary's relay, the primary's loss with the lane live, and the site's view of a switch.

## Corrections

The lane 3 shadow run was first recorded as killing the primary's relay with SIGKILL. The `kill -9` hit the `timeout` wrapper that started the relay, and the relay logged a 10 s drain and exited, so it was a graceful stop. Kill the process itself (`exec` it, as `t91-shadow.sh` does), and confirm in the target's log that the fault landed.
