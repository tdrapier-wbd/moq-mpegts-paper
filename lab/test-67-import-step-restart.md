# Test 67 — The import's own restart at an unflagged encoder switch

**State: run, three times per stimulus and a control, on two builds.** At an unflagged encoder switch, back or forward, the import republishes itself and neither export ends. Past the catalog fix a switch costs 160 ms of programme on T64's stimulus, the truncated picture and the wait for a random-access one; on T34's capture it still costs 1,600 ms, because the import announces the new instance 1.2 s late, its catalog waiting on every track, and the stitched export starts at its second group (traced). Behind a supervisor it cost 2,400–2,800 ms. The passthrough lane, which ended at a step back, carries both directions with every byte on #9069's branch (loopback). On `main`, which has merged it, its 72 h shadow on the live feed met three of the encoder's own switches, one back and two forward, and carried each with no stall, no loss and nothing ended; the relay and the export outgrew the memory criterion, at no switch. Upstream's fix for the relay's share of that growth, verified over 72 h on the same rig, levels the lite-07 chain off after its first day; on lite-06 the passthrough export still grew on that build, and on `main` `781480521b` the lite-06 chain is flat over 72 h, as was the parent of upstream's passthrough hardening. Rig: [T41](test-41-import-reanchor-coverage.md)'s [`t41-rewind-supervisor.sh`](scripts/t41-rewind-supervisor.sh), graded by [`t41-rewind-grade.py`](scripts/t41-rewind-grade.py); stimuli from [T34](test-34-real-encoder-severity.md) and [T64](test-64-synthetic-encoder-switch.md).

## Objective

Upstream's `main` now republishes a TS import itself when its clock steps onto another timeline: the PCR and every stream stepping back, flagged or not, or more than 10 s forward unflagged. The broadcast ends there and the rest of the input publishes under a new epoch, which `export ts --stitch --follow` carries on into. Measure what that costs a subscriber at the switch T34 caught on the live feed, and at T64's synthetic switch in both directions, against what a supervisor restarting the import cost on the build before it.

**Falsifies:** [evidence](evidence.md) §3.13's account of the current build, that a backward step ends the import and a supervisor's republish costs 2.8–3.8 s per step; and T34's forward step ending every export.

## Environment

The laptop, loopback: one relay, one import, two exports in one invocation, `moq-lite-07-wip`. `main` `548a41ec3` (thin LTO, functional), which carries the restart; control `main` `66af72315`, T34's and T64's build, on which the step back ends the import and the forward step ends the exports.

## Procedure

`t41-rewind-supervisor.sh <bin> <out> <stimulus> pipe <secs>` with `EXPORT_ARGS=--stitch`: the source played in real time through `tsp -P regulate` into the import, two exports at `--delay 1s --follow 30s --stitch`. The supervisor stays as an instrument: on `main` it should record one start and one exit, after the source has ended.

| Stimulus | Built by | Switch | `VPID` | Played |
| --- | --- | --- | --- | --- |
| T34's capture | the ring's five files, lifted 30,000 s (`p0j-lift.py`) | back 16,844.35–16,844.65 s, 71.2 s in | 111 | 95 s |
| T64 back | `t64-switch.py <out> back` | back 16,844.70–16,845.00 s, 30 s in | 257 | 55 s |
| T64 forward | `t64-switch.py <out> forward` | forward 16,844.00–16,844.30 s, 30 s in | 257 | 55 s |

Before the runs, `p0j-splice.py` on each stimulus: the real switch at packet 1,182,916 with T34's steps, and each synthetic one T64's class. Three runs per stimulus on `main`, and one run of T64 back on `66af72315`. Each run graded with `t41-rewind-grade.py --pts`, and again on decode times, which T34's table uses.

## Pass criteria, fixed before running

0. **Control.** On `66af72315` the T64 back run reproduces T64: the import exits once at the switch with the live error, and the programme lost on presentation times is within 200 ms of T64's 2,400–2,480 ms. Otherwise `main` is compared with today's control, not with T64's table.
1. **Validity.** A run counts if the source plays in real time across the switch (no gap over 0.5 s in its tap within 5 s of it) and both exports exit 0 after the source has ended; otherwise it is reported, not graded.
2. **H1, the restart engages.** On `main` no import exits at a switch, in either direction: the supervisor records one start, and its one exit follows the source's end. Fails if any does.
3. **H2, back, it costs no more than a supervisor's restart.** Per export, the programme lost on presentation times is at most 200 ms above the supervisor's on `66af72315`: T64's 2,400–2,480 ms on the synthetic switch, and T34's 2,800 ms (decode times) on the real one, compared on decode times. Lower is reported with its parts (the old encode's held tail, the new encode's head).
4. **H3, forward, the exports carry on.** Neither export ends at the forward step, and the programme lost is reported as found. Fails if either ends there.
5. **Reported, not graded:** the longest arrival gap, the first post-switch picture's delay beyond the steady latency, and whether the two exports are byte-identical.

## Results

**Every run counts.** The source's longest pause within 5 s of the switch was 85–148 ms, and every export exited 0 after the source ended. The stimuli classified as T34 and T64 recorded them: the capture's splice at packet 1,182,916 with T34's steps, and the synthetic switch stepping 16,844.70–16,845.00 s back or 16,844.00–16,844.30 s forward, unflagged.

**The control reproduces T64 (criterion 0).** On `66af72315` the import exited once at the switch, _frame timestamp … is below the previous group's start_, and its successor started 32 ms later. The two exports lost 2,480 and 2,400 ms on presentation times, inside T64's range.

**The restart engages, both ways (H1 holds).** On `main` every import logged _the source's clock stepped; republishing_, with the step, _went back_ or _jumped forward_, and _without a discontinuity_indicator_, and published a new epoch 0.3–1.5 ms later. The supervisor recorded one start in each of the nine runs, so no import exited.

**It costs about half what a supervisor's restart did (H2 and H3 hold).** Each figure holds on both exports of every run. The real switch is on decode times, as T34's table is:

| Switch | Build | Runs | Programme lost (ms) | Old encode's tail (ms) | New encode's head (ms) | Longest arrival gap (ms) | First post-switch picture beyond the latency (ms) | Latency before the switch (ms) |
| --- | --- | --: | --- | --- | --- | --- | --- | --- |
| T64 back, presentation times | `66af72315` (control) | 1 | 2,400–2,480 | 1,120–1,200 | 1,280 | 2,373–2,395 | 1,304–1,305 | 1,136–1,137 |
| T64 back, presentation times | `548a41ec3` | 3 | 1,360 | 80 | 1,280 | 1,397–1,404 | 1,308–1,312 | 1,133–1,135 |
| T64 forward, presentation times | `548a41ec3` | 3 | 1,360 | 80 | 1,280 | 1,400–1,408 | — | 1,145–1,149 |
| T34 back, decode times | `66af72315` (T34) | 3 | 2,800 | 1,240 | 1,560 | 2,778–2,785 | 1,564–1,572 | 1,203–1,212 |
| T34 back, decode times | `548a41ec3` | 3 | 1,600 | 40 | 1,560 | 1,516–1,541 | 1,474–1,503 | 1,215–1,228 |

The whole saving is the old encode's tail. Behind a supervisor the old broadcast ended with about the export's latency of it held and unreleased; now the export plays it to the switch. What remains of the tail is the picture the switch cut mid-PES, the source's own loss. The new encode's head is unchanged to the millisecond: on T64's switch the restarted import's catalog hold, which #7293 removes; on the capture not (§ _On `main` past the catalog fix_). On presentation times the capture costs 1,960 ms, 320 + 1,640: its truncated last picture is presented 400 ms after its decode time, so it counts in that clock's tail.

**The exports stayed byte-identical across T64's switch in all six runs**, back and forward, where the control's parted at the stitched break, its flag 80 packets apart on the two legs. On the capture they were 96.5–98.8 % identical, parting on the video, the MP2 and the teletext, from the run's first seconds in two runs and after the switch in the third.

**The grader's presentation-time mode mis-split the capture**, taking a 280 ms reordering step four pictures in for the switch. [`t41-rewind-grade.py`](scripts/t41-rewind-grade.py) `--pts` now finds the cut and each break in decode order and measures on presentation times; it reproduces every synthetic figure and gives the capture's 1,960 ms.

## On `main` past the catalog fix

`main` `204c97f4f` (thin LTO) carries `restart-catalog` (#7293): a restarted import publishes its catalog at once. The same rig, three runs per stimulus. T34's capture is regenerated byte-identical (sha256 `4f7aa6b2…`); T64's encodes are not deterministic, so the synthetic stimuli are new files of the same class (`p0j-splice.py`: back 16,844.7–16,845.0 s, forward 16,844.0–16,844.3 s, unflagged).

_Criteria, fixed before running:_

- **R0, control.** `548a41ec3` on the new synthetic back stimulus loses 1,360 ms ± 200 ms on presentation times; otherwise the synthetic rows are compared with this control, not T67's table.
- **R1.** Criteria 1 and 2 above, unchanged: valid runs, and no import exits at a switch.
- **R2, the head.** The new encode's head falls by at least 200 ms below 1,280 ms (synthetic) and 1,560 ms (the capture, decode times) on every run; otherwise the fix does not change what a subscriber loses here.

_Predicted:_ the head falls to the wait for the new encode's first random-access picture plus the export's re-anchor, under 700 ms.

**Results.** Every run counts but the third forward one, whose exports both ended on a broken pipe at teardown, 15 s after the source; a fourth replaced it. Each valid run recorded one import start and no exit, and the source's longest gap was 0.21 s.

| Switch | Build | Runs | Programme lost (ms) | Old encode's tail (ms) | New encode's head (ms) | Longest arrival gap (ms) |
| --- | --- | --: | --- | --- | --- | --- |
| T64 back, presentation times | `548a41ec3` (control) | 1 | 1,360 | 80 | 1,280 | 1,400 |
| T64 back, presentation times | `204c97f4f` | 3 | 160 | 80 | 80 | 155–162 |
| T64 forward, presentation times | `204c97f4f` | 3 | 160 | 80 | 80 | 200 |
| T34 back, decode times | `204c97f4f` | 3 | 1,600 | 40 | 1,560 | 1,361–1,394 |

On decode times T64's switch costs 200 ms (40 + 160) both ways. **R0** passes, to the millisecond. **R1** passes. **R2 passes on T64's switch and fails on T34's capture**, whose head is unchanged.

**The capture's head is not the hold #7293 removes.** The export's first picture after the switch is the source's second random-access picture, 1,680 ms of presentation time past the cut (its decode time is the export's own); the new encode's first, 80 ms in, never reached it. The export's requests for that group were refused as `old` 1.2 s after the republish: that is when the stitched export turns to the new instance (traced below), and it starts at its newest group. On this capture video leads its decode time by 0.76 s and the GOP is 1.2 s, so the second group has begun by then; on T64's 2 s GOP the first is still the newest. The exports stayed byte-identical across T64's switch in all six valid runs, and were 98.7–99.8 % identical on the capture, parting on the video and PID 131.

## The capture's head, traced

One run of the capture on `204c97f4f`, the same rig, with every process at `RUST_LOG=info,moq_mux::container::ts::handoff=debug,moq_mux::container::ts::follower=debug,moq_mux::follow=debug`: the export's own record of each phase of a turn to a new instance (`left`, `follow`, `prepared`, `adopt`, `keyframe`), against the import's republish and its refused fetches.

_Criteria, fixed before running:_

- **TR0, validity.** Criterion 1 holds and both exports lose 1,600 ms ± 200 ms on decode times; otherwise the trace changed the run and nothing is read from it.
- **TR1, the reading holds** if on each export the old program's `left` precedes the new instance's `follow`, that `follow` comes at least 0.8 s after the republish, and the refused fetches follow it.
- **TR2, the reading fails** if `follow` comes within 0.3 s of the republish: the export turned at once, and the phases after it locate the loss instead.
- **TR3, where a late turn is spent**, fixed after the first traced run and before the second, which adds `moq_net::lite::subscriber=debug` (each session's receipt of an announcement or takeover): in the import if the relay receives the new instance 0.8 s or more after the republish; in the relay if it receives it within 0.3 s and the export 0.8 s or more later; in the export if both receive it within 0.3 s and its `follow` comes 0.8 s or more after.

**Results.** Both runs count (TR0): the source's longest gap within 5 s of the switch was 147–148 ms, both exports exited 0 after the source, and each lost 1,600 ms (40 + 1,560), as untraced. Times are from the import's republish; the two exports agree within 2 ms:

| Event | Run 1 (ms) | Run 2 (ms) |
| --- | --: | --: |
| The relay receives the old instance's withdrawal | — | +1.2 |
| The relay receives the new instance's announcement | — | +1,197 |
| The export receives it, logs _broadcast replaced_ and `follow` | +1,199 | +1,197 |
| The relay refuses the export's fetches as `old` | +1,207 | +1,202 |
| The new instance's first keyframe reaches the export (`prepared`) | +1,215 | +1,210 |
| `adopt`: the new program goes out | +2,346 | +2,347 |

**TR1 fails on its first clause and TR2 fails; TR3 places the delay in the import.** No `left` is logged: the export never ends the old program before turning, and turns within 2 ms of the announcement. The relay receives the old instance's withdrawal at once and the new instance's announcement 1.2 s later. At this build the import holds a new broadcast's announcement until its catalog's first snapshot goes out, which waits until every track the import created has published its configuration. On the capture every elementary stream's first unit starts within 0.76 s of the cut (SCTE-35 PID 0x8D last); which track's configuration resolves at 1.2 s is not traced.

## The passthrough lane: a splice in place of the end

`import ts --passthrough` ended at every step back ([#8911](https://github.com/moq-dev/moq/issues/8911)), and `export ts --passthrough` cannot follow a republish. [#9069](https://github.com/moq-dev/moq/pull/9069) (open, head `db0b251d4`) splices a step back, flagged or not, and an unflagged step forward of more than 10 s behind a break marker, the bytes passing unchanged. Its parent `f1eecd3a7` is the control; both thin LTO, on the laptop's loopback, `moq-lite-07-wip`. The supervisor runs as above with `IMPORT_ARGS=--passthrough FOLLOW=0` (a passthrough export refuses `--follow`): two exports `--delay 1s --passthrough` from the start, and a third (`LATE`) joining 9 s after the switch, on the table's three stimuli. One run per stimulus on the parent, three on the head. [`t67p-bytes.py`](scripts/t67p-bytes.py) grades each export's bytes against the stimulus; `t41-rewind-grade.py` the arrivals.

_Criteria, fixed before running:_

- **PS0, control.** On the parent the import exits at the switch in the capture's and T64's back runs, as #8911 reports; the forward run is reported. Otherwise the head is compared with what the parent did.
- **PS1, validity.** Criterion 1's condition on the source; on the head, every export exits 0 after the source has ended.
- **PS2, the import carries on.** On the head the supervisor records one start in every run, and its one exit follows the source's end.
- **PS3, the bytes pass.** Each export's output is the stimulus's own bytes from its first packet to its last: no packet missing or altered, at the switch or elsewhere.
- **PS4, no stall.** No export's longest picture arrival gap within 10 s of the switch exceeds 0.5 s.
- **PS5, a late join.** The late export's first picture arrives within 3 s of its start.
- **Reported:** where each export starts and ends in the stimulus, what the logs say at the switch, and each export's longest gap.

_Results: every criterion holds._

| Build, stimulus | Import at the switch | Exports a and b | Late export | Longest gap near the switch |
| --- | --- | --- | --- | --- |
| Parent, T64 back | exits: `PCR on PID 257 went back … without a discontinuity_indicator` | exit 1, ending at the switch (stimulus packet 113,223) | reads the supervisor's restarted import | — |
| Parent, capture | exits, the same message on PID 111 | exit 1, ending at packet 1,166,546 | as above | — |
| Parent, T64 forward | carries on | each loses 197 packets at the switch, 80 ms of the old encode's tail | — | — |
| Head, T64 back and forward (×3 each) | carries on; one start, no exit | exit 0; the stimulus's own bytes, packets 4 to 219,811 (forward 219,801), no break | the stimulus's own bytes from its join, first picture 0.36–1.03 s after its start | 65–87 ms |
| Head, capture (×3) | as above | exit 0; packets 1,578 to 1,579,881, no break | as above | 197–199 ms |

On the head no log line marks the splice, the programme lost nothing, and the two exports are byte-identical. `t41-rewind-grade.py` counts seven continuity holes after the capture's switch; byte identity puts them in the stimulus. The import outlived the source on both builds, the rig holding its pipe open.

_The shadow, criteria fixed before running._ The branch then runs against the live feed for 72 h on the primary, to meet the encoder's own switches ([`t67p-shadow.sh`](scripts/t67p-shadow.sh)): its own loopback relay, a passthrough import of the feed's multicast group and an export `--delay 1s --passthrough`, each supervised; [`t67p-tap.py`](scripts/t67p-tap.py) counts packets, continuity errors and PCR steps every 10 s before the import and after the export.

- **SH1, validity.** The input records at least one PCR step of more than 1 s; otherwise the run is inconclusive and extended.
- **SH2, nothing ends.** The import's and the export's supervisors each record one start and no exit before the rig stops.
- **SH3, nothing stalls or drops at a step.** Within 30 s of each step the output's longest read gap is at most 0.5 s and it gains no continuity error the input lacks; the difference between the input's and the output's cumulative packet counts moves across the step (60 s before to 60 s after) by no more than its range over the hour before.
- **SH4, no growth.** Each process's resident memory at the end is within 1.5× its value after the first hour.
- **Reported:** each step's direction and size, and the log lines around it.

_The shadow's first 72 h, on the branch before its final fix: inconclusive._

- **SH1 fails:** the input recorded no PCR step in 72.0 h and 4.31 G packets, so the run is extended, on `main` past the merge, under the same criteria.
- **SH2 holds:** each supervisor recorded one start and no exit.
- **SH3 has no step to grade.** Without one, the output's longest read gap was 239 ms (the input's 233 ms), its six continuity errors were the input's six, and the difference between the two cumulative packet counts held at 54,600 ± 270, the export's 3.3 s behind the import.
- **SH4 fails on the relay**, which grew 1.92× from the first hour to the end (251 to 481 MB); the import grew 1.44× (225 to 325 MB) and the export 1.19× (262 to 311 MB). The relay's growth slows, 112, 75 and 43 MB in successive days, but has not levelled off at 72 h, unlike the per-group retention measured on quinn ([Evidence](evidence.md) §3.6). The branch changed only the import and the export; the extension measures the relay on `main` again.

_The shadow extended on `main` (`9df4313a`), 72 h: SH1–SH3 hold at three switches; SH4 fails on the relay and the export._

- **SH1 holds:** both taps recorded three PCR steps, the encoder's own switches: forward 16,845 s on the second day, back 16,845 s and forward again 3.2 h apart on the fourth. Each reached the output 0.7–1.0 s after the input.
- **SH2 holds:** each supervisor recorded one start and no exit.
- **SH3 holds at each step.** Within 30 s of it the output's longest read gap was 231, 234 and 50 ms (the input's 492, 492 and 35); its continuity errors were the input's (15, 17 and 13); and the difference between the cumulative counts moved by −132, +360 and +48 packets across it, inside its range over the hour before (362, 444 and 368), at about 59,200, the export's 3.6 s behind the import. Over the run both taps counted 4.31 G packets and 81 continuity errors. The output's one read gap over 0.5 s, 552 ms, came in its first 20 s. The import logged nothing between start and stop; the export logged only its release clock at each step, one to eleven lines with nothing dropped, trimmed or missing.
- **SH4 fails on the relay and the export:** from the first hour to the end the relay grew 1.73× (257 to 444 MB), the export 1.55× (259 to 402 MB) and the import 1.33× (209 to 277 MB). No step moved any of them by more than 8 MB over the 20 min around it; the relay grew 67, 37 and 83 MB in successive days, as on the branch, without levelling off.

_The growth profiled, criteria fixed before running._ For 24 h on the same commit, two shadows join the group side by side ([`t67p-heap.sh`](scripts/t67p-heap.sh)): arm G on the default build, the allocator the growth was seen on, and arm J on a build with upstream's `jemalloc` feature, sampling one allocation per 64 KiB from startup (upstream's benchmark setting, without its cumulative counters) and dumping a heap profile every hour.

- **HP1, validity.** Arm G's relay grows by at least 15 % from the first hour to the end (the two 72 h runs grew 26 % and 45 % in their first day); otherwise the comparison is inconclusive.
- **HP2, the allocator.** If arm J's relay grows by less than half of arm G's growth over the same hours, the default allocator accounts for most of it.
- **HP3, attribution.** If arm J's sampled live heap grows by at least 70 % of its relay's resident growth, the growth is held allocations, and the stacks that grew most between the first and last profiles are reported; otherwise it is the allocator's own overhead. The same for the export.
- **HP4, the profile costs no media.** Each arm's taps count the same packets in and out (SH3's difference holding within twice arm G's range), so a profiled process that falls behind voids its arm.

_Results, 23.8 h: every criterion holds for the relay; the export's growth lies in the allocator._

| Process | Arm G, after 1 h → end | Arm J, after 1 h → end | J's sampled heap, 1 h → 24 h |
| --- | --- | --- | --- |
| relay | 239 → 352 MB (1.47×, +113) | 226 → 247 MB (1.09×, +21) | 155 → 181 MB (+25) |
| export | 266 → 338 MB (1.27×, +72) | 230 → 253 MB (1.10×, +23) | 156 → 139 MB (−17) |
| import | 215 → 231 MB (1.07×, +16) | 193 → 205 MB (1.06×, +11) | 154 → 150 MB (−4) |

- **HP1 holds:** arm G's relay grew 47 %.
- **HP2 holds:** arm J's relay grew 19 % of arm G's (21 against 113 MB), and its export 32 %. The default allocator accounts for most of the resident growth.
- **HP3 holds for the relay** (its sampled heap grew 120 % of its resident growth) **and fails for the export** (its heap shrank as it grew). Of the relay's 25 MB, 17 MB is one map, `moq_net::model::record::Record`'s ranges of `Report`, filled from the publisher's forward-drop path (`TrackRun::poll_forward_drop`, the track's `DropCursor`): 0.6 MB after the first hour, rising by 0.75 MB every hour to 17.8 MB, never freed. The frame cache (`FrameStorage`) held 100–120 MB throughout without a trend.
- **HP4 holds:** after the first hour, each arm's difference between its cumulative input and output counts moved over a range of 753 packets (G) and 715 (J). Arm J's export ran a constant 0.84 s further behind, without drifting. Neither arm restarted a process; neither tap recorded a PCR step or a continuity error.

_The fix verified, criteria fixed before running._ Upstream merged a fix for the relay's report map as `main` `181116521b` (#9579, coalescing each reader's records per group). Six shadows join the group on the primary, each with its own relay, for 72 h, arm M for 24 h; [`t67p-heap.sh`](scripts/t67p-heap.sh) runs FJ and FG, [`t67p-shadow.sh`](scripts/t67p-shadow.sh) the rest. The parent arms run its parent, `d8c2d4e8`, at the same hours, so the feed is the same on both sides. Beside [T87](test-87-media-aware-export-growth.md) the host was oversubscribed, so every arm runs at nice 10, below the host's live units: FG, FJ and PG from 2 h in, F6, P6 and M from their start. V6 voids an arm the lower priority made fall behind.

| Arm | Build | Version | Chain |
| --- | --- | --- | --- |
| FG | `181116521b`, default | `moq-lite-07-wip` | the shadow's: passthrough, `--delay 1s` |
| FJ | `181116521b`, `jemalloc` with thin LTO, profiled hourly as arm J | `moq-lite-07-wip` | as FG |
| PG | `d8c2d4e8`, default | `moq-lite-07-wip` | as FG |
| F6 | `181116521b`, default | `moq-lite-06` | lane 3's: passthrough, `--delay 2s` |
| P6 | `d8c2d4e8`, default | `moq-lite-06` | as F6 |
| M | `181116521b`, default | `moq-lite-07-wip` | [T87](test-87-media-aware-export-growth.md)'s arm G: `--program 1`, `--follow 10s --stitch`, `--delay 2s` |

- **V1, validity.** PG's relay grows by at least 15 % from the first hour to 24 h (HP1's threshold); otherwise V2 is inconclusive.
- **V2, the fix on lite-07.** From the first hour to 24 h, FG's relay and export each grow by less than half of PG's; at 72 h each FG process is within 1.5× of its first-hour value (SH4).
- **V3, the held map.** Between FJ's first and last profiles no stack through `moq_net::model::record` grows by more than 1 MB (17 MB in 24 h before the fix); the stacks that grew most are reported.
- **V4, lane 3's shape on lite-06.** Each process's least-squares slope from 6 h to 72 h: if P6's relay, import or export grows at least 0.3 MB an hour, F6's same process grows less than half as fast. If none of P6's does, the arm cannot see the defect and lane 3's slope (+0.80, +0.60 and +0.39 MB an hour, [T21](test-21-permanence-soak.md)) is not attributed to it. Lane 3's own slopes over the same hours are reported beside them.
- **V5, the media-aware export on the fix.** M's export grows at least 15 MB an hour from the first hour to 12 h (T87's EG1 threshold): its growth then survives the fix.
- **V6, nothing ends or falls behind.** An arm whose supervisor records an exit is split as T87 splits it, and one whose difference between cumulative input and output counts moves by more than twice PG's range after the first hour is void (HP4).

**V5, not met: on the fix the media-aware chain does not grow.** Over arm M's first 12 h, with one start of each process, its export went from 317 MB at 1 h to 318 MB at 12 h (306–344 MB between), 0.03 MB an hour against T87's 49.5 on `7c05013e`; its import grew 0.99 MB an hour and its relay 0.25. Its warnings all fall in the first 12 s. By V6's letter arm M is void: its output exceeds its input by a steady 463 packets per 10 s, so the difference moved over 1.59 M packets against PG's 14,357 over the same hours. The excess is stuffing, not lag. A 20 s side export from M's relay carried every source PID and added null packets (PID 8191) as 0.30 % of its output, which the source has none of, where T87's arms on `7c05013e` put out what they took in; M's output had no continuity error and no gap over 31 ms. A packet balance cannot tell padding a media-aware export adds from a lag, so for such an export it counts payload PIDs only.

_V1–V3 at 24 h, FG, FJ and PG one start of each process:_

| Process | PG, 1 h → 24 h | FG, 1 h → 24 h | FJ, 1 h → 24 h | Slope 1–24 h, PG / FG / FJ |
| --- | --- | --- | --- | --- |
| relay | 273 → 335 MB (1.22×, +61) | 268 → 307 MB (1.14×, +38) | 240 → 205 MB (0.86×, −34) | +3.45 / +1.87 / −0.48 MB/h |
| export | 293 → 320 MB (1.09×, +28) | 251 → 289 MB (1.15×, +38) | 237 → 286 MB (1.21×, +49) | +1.56 / +0.66 / +0.75 MB/h |
| import | 199 → 217 MB (1.09×, +19) | 200 → 203 MB (1.01×, +3) | 199 → 193 MB (0.97×, −6) | +0.91 / +0.19 / −0.30 MB/h |

- **V1 holds:** PG's relay grew 22 %, under half of arm G's 47 % in HP1 on an earlier `main`.
- **V2 is not met at 24 h.** FG's relay grew 0.63 of PG's growth and its export 1.36 of it. By least-squares slope over the same hours the relay is at 0.54 and the export 0.42, so the endpoint reading is not one noisy sample, but the relay misses either way. FG still grows where FJ, the same build on `jemalloc`, does not: what the fix leaves lies in the default allocator, as HP2 found before it. V2's 72 h half is SH4's, read at 72 h.
- **V3 holds:** between FJ's first profile (1 h) and its 24 h profile no stack through `moq_net::model::record` grows in the relay, the import or the export; the relay's sampled heap fell 12.2 MB and the import's 23.3 MB. The only stack that grew is the export's ingest of the group it is receiving (`lite::subscriber` `poll_serve`, +17.7 MB), and its sampled heap ranged 134–157 MB over the hours between, without a trend.
- **V6 voids none:** row by row, each arm's difference between its cumulative input and output counts moved over 32,584 packets (FG), 33,150 (FJ) and 31,056 (PG) from 1 h to 24 h; no continuity error, no PCR step, no gap over 11 ms in any output.

_SH4, V3, V4 and V6 at 72 h, one start of every process, through four of the source's clock steps (lite-06's arms, which ran later, five):_

| Process | PG, 1 h → 72 h | FG | FJ | P6 | F6 | Slope 6–72 h, P6 / F6 / lane 3 |
| --- | --- | --- | --- | --- | --- | --- |
| relay | 273 → 386 MB (1.41×) | 268 → 308 MB (1.15×) | 240 → 260 MB (1.08×) | 288 → 440 MB (1.53×) | 278 → 330 MB (1.19×) | +2.07 / +0.77 / +0.30 MB/h |
| import | 199 → 257 MB (1.29×) | 200 → 200 MB (1.00×) | 199 → 211 MB (1.06×) | 196 → 254 MB (1.30×) | 199 → 211 MB (1.06×) | +0.81 / +0.01 / +0.49 MB/h |
| export | 293 → 430 MB (1.47×) | 251 → 293 MB (1.16×) | 237 → 262 MB (1.11×) | 255 → 428 MB (1.68×) | 293 → 388 MB (1.32×) | +1.85 / +1.22 / +1.39 MB/h |

- **V2's 72 h half holds:** every FG process ends within 1.16× of its first hour. Its growth all came in the first day: from 24 h to 72 h FG's relay gained 10 MB and its export 1 MB, against PG's 52 and 114. Over the 72 h FG grew 0.35 of PG's relay growth and 0.31 of its export's. So V2 is not met at 24 h, its letter, but on lite-07 the fix's chain levels off after a first-day rise that the parent's does not.
- **V3 holds at 72 h:** between FJ's first and last profiles no stack through `record.rs` changed. The relay's sampled heap fell 2.9 MB and the import's 13.3 MB; the export's rose 22.1 MB, all of it again in `lite::subscriber` `poll_serve`.
- **V4 holds for the relay and the import, not the export.** All three of P6's processes grew over 0.3 MB an hour. F6's relay grew at 0.37 of P6's rate and its import not at all, but its export at 0.66: on lite-06 the fix leaves the passthrough export growing, 58 MB in the first day and about 0.7 MB an hour after. Lane 3's export slope over the same hours, +1.39 MB an hour on `a843d23b`, is therefore not the relay's report map; its relay's and import's are of the kind the fix removes.
- **V6 voids none:** from 1 h to the end each arm's balance moved over 89,733 (PG) to 96,277 packets (FJ), across the source's steps, which every arm's tap logged at the same second. Every output continuity error was already in the input, and the longest gap after start-up was 0.33 s, at the step back on 12-03 at 01:17Z.

_The passthrough hardening on lite-06, criteria fixed before running._ Upstream's #10986 (`f5d1578e35`) makes a passthrough object pin its own size, not a 1,504-byte allocation the relay's cache governor cannot see. Three shadows of lane 3's chain (`moq-lite-06`, passthrough, `--delay 2s`) join the group on the primary for 72 h at nice 10, each with its own relay ([`t67p-shadow.sh`](scripts/t67p-shadow.sh)): H6 on `f5d1578e35`, Q6 on its parent `66f8156f5b`, and N6 on `main` `781480521b`, the build lane 3 would move to.

- **W1, validity.** Q6's export grows at least 0.3 MB an hour by least-squares slope from 6 h to 72 h (V4's threshold; F6 grew 1.22); otherwise W2 is inconclusive.
- **W2, the hardening.** H6's export grows less than half as fast as Q6's over the same hours. Its relay and import are reported beside it.
- **W3, lane 3 on `main`.** Each N6 process grows less than 0.3 MB an hour from 6 h to 72 h and ends within 1.5× of its first hour (SH4). Lane 3's own slopes over the same hours are reported beside them.
- **W4, nothing ends or falls behind,** as V6, with Q6's balance range as the reference.

_W1–W4 at 72 h, one start of every process, through one of the source's clock steps:_

| Process | H6, 1 h → 72 h | Q6 | N6 | Slope 6–72 h, H6 / Q6 / N6 / lane 3 |
| --- | --- | --- | --- | --- |
| relay | 253 → 296 MB (1.17×) | 292 → 284 MB (0.97×) | 250 → 292 MB (1.17×) | −0.08 / −0.05 / −0.01 / +0.37 MB/h |
| import | 213 → 213 MB (1.00×) | 265 → 266 MB (1.01×) | 214 → 212 MB (0.99×) | −0.01 / −0.02 / −0.04 / +0.43 MB/h |
| export | 252 → 287 MB (1.14×) | 257 → 293 MB (1.14×) | 280 → 280 MB (1.00×) | +0.04 / −0.01 / −0.04 / +0.28 MB/h |

- **W1 is not met, so W2 is inconclusive.** Q6's export, on the parent of #10986, grew −0.01 MB an hour from 6 h to 72 h, against F6's +1.22 on the earlier fix's build: the growth V4 saw on lite-06 is gone before #10986, and this rig cannot show what #10986 changes. H6's export is flat too, +0.04.
- **W3 holds: on `main` `781480521b` lane 3's chain does not grow.** Every N6 process grew under 0.05 MB an hour from 6 h and ended within 1.17× of its first hour, where lane 3 on `a843d23b` grew +0.37, +0.43 and +0.28 MB an hour over the same hours.
- **W4 voids none:** no supervisor recorded an exit; each arm's balance moved within one 10 s count (Q6 165,869 packets, H6 166,226, N6 166,246); every output continuity error was already in the input, and the longest gap after the first hour was 0.27 s, at a forward step of the source's clock that every tap logged.

## Conclusions

1. **Upstream's import now carries an unflagged encoder switch in both directions**, as a marked programme switch that `export ts --stitch --follow` follows. Neither the backward step that ended T34's imports nor the forward one that ended its exports ends anything on `main`.
2. **Past the catalog fix a switch costs what the encode's structure sets**: nothing of the old encode but the picture the switch truncated, and of the new one the wait until the export's first group. On T64's stimulus that is 160 ms. On T34's capture it is 1,600 ms, a GOP more than the first random-access picture, because the import announces the new instance only once its catalog's first snapshot goes out, 1.2 s after the republish; the export turns at once, is refused the first group as older than its max age, and starts at the newest.
3. **On #9069's branch the passthrough lane carries both switches with every byte.** The import splices in place of ending, and each export, a late one included, delivers the stimulus's bytes unchanged; on the parent the step back ends both. The live feed's own switches agree: on `main` the shadow carried three, one back and two forward, without a stall or a lost packet.
4. **Not covered:** a 1+1 ingest pair, whose two importers each mint an epoch at the switch ([T41](test-41-import-reanchor-coverage.md) § _A 1+1 ingest pair whose importers each mint an epoch_); the SRT gateway path; and the release builds, which predate the restart.

## Corrections

- **The capture's head was not the hold #7293 removes.** _Believed:_ the 1,560 ms head on T34's capture was the restarted import's catalog hold, because it was unchanged to the millisecond across a build that changed the tail. _True:_ the build that removes the hold leaves it unchanged; it is the stitched export starting at the new instance's second group, announced 1.2 s late because its catalog's first snapshot waits on every track (traced). _Rule:_ a cost unchanged across a build is attributed to nothing that build changed; it is attributed only by a build that removes the mechanism.
