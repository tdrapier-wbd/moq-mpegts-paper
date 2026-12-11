# T91 — The lanes' relay failover, in shadow

**State: designed; criteria fixed before the first run.**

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

Not yet run.
