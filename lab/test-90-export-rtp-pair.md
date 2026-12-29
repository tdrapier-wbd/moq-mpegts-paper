# T90 — An ST 2022-7 pair from the export's own RTP

**State: Part A graded on `main` `82b50d4111`: the pair merges with nothing lacking through every event tried, across independent importers and relays; a PCR step back costs both legs the same ~60 ms. Part B, the live feed over SRT from two availability zones, passed: over 24 h no slot differed and the merge lacked only what the source's own PCR steps cost both legs, and through 17 events on either chain it lacked nothing. Part D, each chain cross-coupled to the other's as a standby: through a stopped input, a killed importer, a killed or halted relay, or importer and relay together, each leg was protected again within 1.2 s on the other chain's importer, the merge lacking nothing and the leg returning to its own chain after; an importer hung with its session open was not ridden, its leg unprotected for the whole hold, as the control's; on late-December `main` a silent publisher is demoted and the leg lost 3.1 s (run 3, one host). Two builds of `main`, one per chain, pair as one build does (H9). Part C, the receiving site's IRDs, waits on the author's handover.**

## Objective

[T12](test-12-dual-path-handoff.md) and [T55](test-55-tsp-rtp-legs.md) made 2022-7 pairs from passthrough exports by putting a stream-clocked pacer behind each one: the pair merged through a late join, a kill and a stall because the pacer numbered each datagram by its place on the source's timeline. Upstream now does that inside the export: `--rtp udp://HOST:PORT` places each datagram of seven packets on the source's PCR at `--rtp-rate`, numbers and stamps it from that place and the wall clock's count of PCR wraps, and withholds any datagram it cannot place as its partner would. Its documentation promises the same datagrams from exports that read the source through **independent importers and relays**, which no pacer-based pair here was asked to show.

This test asks whether two such exports make a pair that a 2022-7 receiver merges hitlessly, through every failure of one chain, from the importer to the RTP path; whether a chain that fails can be covered from the other's so that the pair is protected again while the failure lasts; and then whether a hardware IRD at the receiving site agrees. It decides whether the export alone, with no pacer, serves [Architecture](../docs/architecture.md) §5's active/active route, and what the receiving site is handed for its 2022-7 trial ([T88](test-88-unaided-receiver-install.md), P0-k).

## Hypotheses, fixed before running

- **H1, identity.** Two exports of one broadcast with the same `--rtp-rate` and `--ssrc` send byte-identical datagrams (RTP header and payload) under each sequence number both send, whether they share an importer and a relay or have neither in common.
- **H2, events.** A late join, a killed and restarted export, a stall, a path blackout, a relay restart and a restarted import on one leg cost that leg only: the merge loses no datagram, and the leg carries the pair's numbers again within its reconnect time plus about eight PCR intervals.
- **H3, loss.** Loss one leg's transport cannot recover costs that leg from the PCR before the loss until about 125 ms short of the eighth PCR after it, and nothing at the merge.
- **H4, clock break.** A source whose PCR steps back (a looped playout) re-anchors both legs alike: the numbers jump back together and the pair keeps merging.
- **H5, refusal.** A leg with a different `--ssrc` is not merged, and one with a `--rtp-rate` off the multiplex's fails rather than send numbers its partner does not.
- **H6, skew.** The legs' arrival skew at equal numbers is the difference of their `--delay` plus their path difference, so equal delays fit a Class B receiver (50 ms) and the skew is set, not drawn at random as on the segmented pair ([T59](test-59-segmented-1plus1-cloudfront.md)).
- **H7, cross-coupled recovery.** With each chain's importer and export also joined to the other chain's relay as a standby, a leg whose own input, importer or relay is lost, hung or held down reads the other chain's publisher within its detection time plus a re-anchor, and is protected again while the failed element stays down; it returns to its own chain once that element does. Without the cross-links it stays unprotected until the element returns.
- **H8, independence under coupling.** The cross-links carry nothing at rest: each leg reads its own chain's publisher, so a fault on one chain costs the other leg nothing, and while both legs read one publisher their datagrams stay identical.
- **H9, build diversity.** Two exports on different builds of `main`, both carrying the RTP export, send identical datagrams, so the chains can be upgraded one at a time and need not share a build's faults.

## Environment

- **Build.** `main` at or after the merge of the RTP export, built with the campaign's recipe, both legs and the importers on the same build; the relays on that build or the standing units' where Part B reads them.
- **Part A.** The laptop, loopback, no privilege (`lab/scripts/t90-rtp-pair.sh`): the campaign's 10 Mb/s clip, constant-rate at 9,945,951 b/s with PCRs at most 25 ms apart, played by `tsp -P regulate --pcr-synchronous` and fanned out over UDP to the importers. Leg B's export reaches its relay through a UDP proxy that drops its QUIC datagrams both ways on demand, for the blackout and the loss. Importers, relay B and the exports run under a supervisor that restarts each 2 s after it exits, as a service manager would. Both legs into one capture, graded by `t90-grade.py`.
- **Part B.** The live feed as the receiving site gets it (`lab/scripts/t90-partb.sh`). One AWS MediaConnect flow sends the contribution as two SRT outputs, one to the primary and one to the secondary; each host runs a test relay and importers on the build beside the standing units, reading the same local copy. Each leg is an export of a test relay sending its RTP to loopback, where `srt-live-transmit` carries each datagram in one SRT packet to the tertiary, as the hand-off to the site will. The tertiary turns the four SRT legs back into RTP for two live pair graders (`t88-pair-grade.py --header`), so the clocks and the grading are one machine's. Two scenarios run at once: **S1**, each relay imports its own host's SRT copy, so the chains share only the flow; **S2**, the primary's copy imported twice, once into each relay, so the chains share one SRT session. Leg A of each scenario is an export of the primary's relay; leg B of the secondary's. Every client and relay runs `--quic-idle-timeout 2s`, and the exports `--follow 30s --stitch`, from Part A's `relay-fast` and `import-fast` cells.
- **Part D.** Part B's S1 hosts and hand-off, the two SRT outputs of the one flow standing in for the two geo-diverse multicast hand-offs production takes from its WAN. Each importer publishes the broadcast to its own relay and, over a link priced as a standby (`--cluster-connect` with a high `cost`), to the other's; each export joins its own relay and, priced the same, the other's, under `--cluster-standby --stitch`. Under `--cluster-standby` each export keeps the costlier route open beside its own, so a relay lost or hung leaves it the other relay's route, and a publisher lost is followed to the other chain's as a replacement under `--stitch`. A publisher whose input stops must therefore withdraw: each importer reads its input through a forwarder (`tsp -I ip … -O ip`) and ends after 1 s without packets (`--receive-timeout 1000`). The control is Part B's S1, uncoupled. H9 runs on the laptop as Part A's `split`, leg B's importer, relay and export on a second build of `main`.
- **Part C.** The receiving site's receive host and IRDs, through its SRT edge: [the trial kit](kits/t90/README.md) asks how the IRD's two inputs connect, and either lets the edge pass each leg's RTP header through to the IRD's 2022-7 inputs or merges at the edge.

## Procedure

**Part 0, the rate.** `--rtp-rate` must be the multiplex's exact rate. For the fixture it is the mux rate it was made at. For the live feed, measure it from a 10 min recording as bytes over PCR time between the first and last PCR (one ratio of two sums, [method](method-notes.md) §3), and confirm it against the catalog's `muxRate`. A feed that is not constant-rate stops Parts B and C: the export refuses it.

**Part A cells**, three runs each, 120 s, leg B's event at 40 s, legs sharing `--delay 2s` and an explicit `--ssrc`:

| Cell | Topology | Event on leg B |
| --- | --- | --- |
| `costart` | one importer, one relay | none |
| `split` | two importers of the same play-out, two relays | none |
| `late` | two importers | leg B starts 8 s after leg A |
| `kill` | two importers | leg B's export killed, restarted 2 s later |
| `stall` | two importers | leg B's export stopped (`SIGSTOP`) for 1 s, then 5 s |
| `blackout` | two importers | leg B's relay unreachable for 3 s |
| `relay` | two importers | leg B's relay restarted |
| `import` | two importers | leg B's importer killed and restarted, the export under `--follow` |
| `loss` | two importers | 1 % and 5 % loss on leg B's MoQ path for 20 s |
| `loop` | two importers | the play-out loops the clip's first 30 s, stepping the PCR back |
| `ssrc` | two importers | leg B under another `--ssrc` |
| `rate` | two importers | leg B's `--rtp-rate` 1 % high |
| `skew` | two importers | leg B's `--delay` 40 ms, then 300 ms, longer |
| `builds` | two importers, chain B (relay, importer, export) on another build of `main` | leg B's export killed, restarted 2 s later |
| `relay-fast`, `import-fast` | two importers | as `relay` and `import`, the relays at `--quic-idle-timeout 2s` and the exports under `--stitch` |

**Part B**, after Part A passes: both scenarios for 24 h, then on each scenario's leg B, one at a time with 10 min between them, `kill` (the export), `srt` (its SRT sender blocked for 3 s, then 30 s), `relay` and `import`, then the same on leg A. An event on the primary's relay or importer reaches both scenarios' leg A, so S2's leg B is the scenario's only event on the secondary's chain.

**Part D**, after Part B, on the coupled topology and the uncoupled control side by side: 1 h at rest, each export's log naming the publisher it reads; then on chain A, then chain B, 10 min apart, each element held down 5 min before it returns: `input` (the importer's forwarder stopped with `SIGSTOP`), `import` (the importer killed), `relay` (the relay killed), `hang` (the relay stopped with `SIGSTOP`, its sessions open), `chain` (importer and relay together, standing in for a lost site). Then `builds` on the laptop, three runs, leg B on a second build, and `kill` with leg B restarted onto it, as a staggered upgrade.

**Part C**, after Part B passes: [the trial kit](kits/t90/README.md), handed over by the author. Each leg alone first (the IRD locks and decodes each); then both, in 2022-7 mode, for 72 h; then each failure of Part B on each leg in turn, the IRD's 2022-7 counters and its TR 101 290 log read after each.

**Grading.** Part A records both legs' datagrams in one capture; `t90-grade.py` pairs them by sequence number, compares header and payload, merges them as a 2022-7 receiver does, and checks the merged stream for continuity and gaps against the play-out. Part B's live grader keeps counters only. Both count each slot as carried by both legs identically, by both differently, by one, or by neither. The time to regain protection runs from the event's end to the first slot both legs carry again.

## Pass criteria, fixed before running

1. **H1:** in every cell but `ssrc` and `rate`, no slot both legs carry differs, in `split` as in `costart`.
2. **H2 and H3:** the merge lacks no slot after both legs first anchored, in every event cell; its output has no continuity error and keeps the source's order. Protection returns, per event, within the leg's reconnect time plus eight PCR intervals and 125 ms; after a recovered loss, the leg withholds no more than that.
3. **H4:** `loop` meets criterion 2 across each step back, and both legs log the re-anchoring.
4. **H5:** in `ssrc` every datagram of leg B differs from leg A's in its SSRC alone, which a receiver checking the SSRC refuses; in `rate` leg B's export fails with the rate error and sends nothing it numbers apart from leg A.
5. **H6:** at equal delays the skew's 99th percentile is within 50 ms on Part A and Part B; in `skew` it follows the added delay within 5 ms.
6. **Part B:** in each scenario, criteria 1 and 2 over the 24 h and through each event, the SRT hop included, with the reconnect time of each recorded.
7. **Part C:** the IRD reports both legs present and merging; over 72 h no TR 101 290 priority 1 or 2 error that the untouched contribution beside it does not also show; and no event on one leg is seen on the IRD's decoded output or its error log.
8. **H7:** in every Part D event the coupled merge lacks nothing, and the leg on the failed chain is protected again within 5 s of the event while its element stays down; in the control it stays unprotected for the 5 min. On the element's return the leg reads its own chain again, and the merge lacks nothing across the move.
9. **H8:** at rest each leg reads its own chain's publisher; through each event on one chain the other leg's slots are all carried; no slot both legs carry differs, during the events as at rest.
10. **H9:** in `builds` no slot both legs carry differs, and the staggered `kill` meets criterion 2.

## Limits, stated in advance

- One clip and one live feed, both a single programme. The receiver in Parts A and B is a model of a 2022-7 merge, not a device; Part C is the device.
- SRT carries the RTP datagram, not the transport stream: an SRT edge that strips the header, removes null packets or re-multiplexes ends the pair at the edge. `tsp -I ip` strips RTP headers, so the carriage is `srt-live-transmit`. Part B's tertiary stands in for the site's edge and is not the edge.
- The export counts PCR wraps from the wall clock, so each host's clock must be within a minute of the other's: Part C's procedure checks time sync before the legs start.
- Part D's two inputs are two outputs of one flow, byte-identical by construction and sharing the flow's faults. Production's two multicast hand-offs at two sites merge only if they too carry the same bytes, from one encoder output with nothing re-multiplexing between; that is checked on them as Part 0 checks the rate, not here. Both hosts are in one region, and a whole host is not stopped (the standing units run on it): `chain` stands in for a lost site.

## Results

**Part 0.** The live feed runs at 25,000,000 b/s on its PCR (361 s of the primary's copy, bytes over PCR time between the first and last PCR: 25,000,000.001 b/s); every PCR lies within 28 ns of that constant-rate line, PCRs are at most 25.1 ms apart, and the multiplex carries no null packets. Parts B and C run `--rtp-rate 25000000`.

**Part A**, `main` `82b50d4111`, three runs a cell, about 106,000 slots a run at 945 datagrams/s. Lacking is the merge's count of slots neither leg carried; leg B's unprotected time is its run of slots only leg A carried, over the datagram rate.

| Cell | Differing slots | Lacking | Leg B unprotected | Skew p99 |
| --- | --- | --- | --- | --- |
| `costart`, `split`, `late` | 0 | 0 | none | 0.1–4.0 ms |
| `kill` | 0 | 0 | 4.1 s (2 s restart, 2 s delay) | 3.7–4.6 ms |
| `builds`, chain B on `f8aedc86d9` | 0 | 0 | 4.1–4.2 s, as `kill` | 3.5–4.4 ms |
| `stall` 1 s, 5 s | 0 | 0 | 1.1 s, 5.2 s; protected again 0.14–0.20 s after `SIGCONT` | 2.4–3.6 ms |
| `blackout` 3 s | 0 | 0 | 1.27 s; protected again 0.22–0.26 s after the path returns | 2.8–3.2 ms |
| `relay` | 0 | 0 | 11.7–12.9 s, from 2 s after the kill | 3.5–18.5 ms |
| `import` | 0 | 0 | 15.6 s, from 2 s after the kill | 2.8–5.4 ms |
| `relay-fast` | 0 | 0 | 1.4–1.5 s, from 2 s after the kill | 2.7–3.5 ms |
| `import-fast` | 0 | 0 | 2.7–2.8 s, from 2 s after the kill | 6.6–6.8 ms |
| `loss` 1 %, 5 % for 20 s | 0 | 0 | none | 2.8–3.5 ms |
| `loop` | 0 | 0 at the merge; 3 gaps of about 395 packets in both legs | none | 3.1–5.4 ms |
| `ssrc` | every slot, in the SSRC alone | 0 (10 in one run, in both legs) | — | 3.2–5.3 ms |
| `rate` | leg B sends nothing | — | all; the export exits on the rate error about 30 times | — |
| `skew` +40 ms, +300 ms | 0 | 0 | none | 43.8–44.2 ms, 303.2–304.2 ms |

- **Identity holds across independent chains.** `split` and the event cells, two importers and two relays, carry the same datagrams under the same numbers as `costart`: no slot both legs carried differed in any run but `ssrc`'s, nor in `builds`, whose chain B ran a build 25 commits later.
- **The leg's outage is its chain's detection time.** An export killed or stalled costs its restart and its delay. A relay or an importer killed costs the 10 s QUIC idle timeout before the export notices, plus a reconnect; after an import's restart the replacement publisher is another identity, which `--follow` without `--stitch` refuses, so the export exits and its supervisor restarts it. The delay buffer covers the first 2 s of each. The merge covered all of it. In `relay-fast` and `import-fast` the relays run `--quic-idle-timeout 2s`, which every session to them takes, and the exports `--stitch`: the leg's outage falls to 1.4 s and 2.8 s, the export riding the replacement publisher without exiting.
- **A clock step back costs both legs the same hole.** At each of the play-out's three loops both legs re-anchor and number alike, and both withhold the same packets between the step and their eighth PCR after it (about 60 ms): the merge has the source's discontinuity plus that hole, not a leg's.
- **Recovered loss is invisible.** At 1 % and 5 % on leg B's MoQ path QUIC delivered everything within the 2 s delay; the branch of H3 where loss outlasts the delay was reached only through `blackout`, whose leg resumed 0.22–0.26 s after its path did.
- The 10 slots lacking in one `ssrc` run were lacking from both legs and from the importers' input; they are the laptop's fan-out, not the export.
- Each export's release clock logs 90–200 ppm against the laptop's play-out; both legs read the same clock and the skew does not move.

**Part B soak**, `main` `82b50d4111`, 24 h from the feed's 12-09 00:05Z, carried on for 9 h more, about 205 million slots a scenario at 2,375 datagrams/s. No stage exited.

| Scenario | Differing slots | Lacking, 24 h (33 h) | Leg unprotected, outside start-up | Skew p99, at rest |
| --- | --- | --- | --- | --- |
| S1, each relay its own host's copy | 0 | 1,190 (1,942) | leg B, 0.16 s once | 9.6 ms |
| S2, both relays the primary's copy | 0 | 1,187 (1,939) | leg B, 0.24 s once | 10.4 ms |

- **What the merge lacked is the source's.** Each night at about 00:45Z the feed stepped its PCR twice, a few minutes apart (00:44 and 00:46 on the first night, 00:58 and 01:01 on the second); the standing importers on both hosts counted continuity errors on their own copies 2 s before every leg re-anchored, and all four legs withheld the same 0.09–0.39 s, Part A's `loop` hole at this rate. Nothing else lacked.
- **The one leg event was the secondary host's.** At 17:15:59 on 12-09 both scenarios' leg B withheld at once, though S2's leg B imports the primary's copy; in the same second the secondary's standing importer, outside the rig, counted 124 continuity errors on its own copy, and the primary nothing. What the two leg B chains share is the secondary's host and relay. Leg A carried every slot.
- **Each export's release clock reported 30–45 ppm** against the feed twice in 33 h, on both hosts in the same minutes, with nothing dropped or trimmed: the source's clock wandering, which a PCR drift alarm downstream sees too.
- The skew is a 60 s capture of the four legs at the tertiary at hour 33; the live grader keeps no times. The first minute's one-leg slots are the rig starting leg B before leg A.

**Part B events**, the same rig at hours 33–36 (`t90-partb-events.sh`), 17 events 10 min apart. The leg's unprotected time is its scenario's slots carried by the other leg alone in the 10 min after the event, over the datagram rate.

| Event                          | Leg  | S1 unprotected   | S2 unprotected   |
| ------------------------------ | ---- | ---------------- | ---------------- |
| `kill`, the export             | B; A | 3.97 s; 3.76 s   | 3.36 s; 3.61 s   |
| `srt` 3 s                      | B; A | 2.00 s; 2.00 s   | 2.00 s; 2.00 s   |
| `srt` 30 s                     | B; A | 30.14 s; 30.15 s | 30.14 s; 30.15 s |
| `relay`, the host's test relay | B; A | 1.34 s; 1.90 s   | 2.45 s; 0.93 s   |
| `import`, the leg's importer   | B; A | 2.56 s; 2.97 s   | 2.95 s; 2.97 s   |

- **The merge lacked nothing and no slot differed through any event**, in either scenario. Each event cost only its own leg; the other scenario's pair, where the event did not reach it, carried every slot both ways.
- **An export rides its relay's and its importer's restart.** Only the killed process exited each time; under `--stitch` and a 2 s idle timeout the export reconnected to the restarted relay or followed the replacement publisher. A killed export costs its 2 s restart and its 2 s delay, as on loopback.
- **SRT recovers part of a short outage and reconnects after a long one.** A 3 s block cost 2.00 s of programme on every leg, the sender retransmitting the last second once the path returned; a 30 s block cost the block, and both `srt-live-transmit` ends reconnected without exiting.
- `relay` on the primary and `import` of the primary's s1 reach both scenarios' leg A at once; each pair still merged through it on leg B.

**Part D**, the same build and hosts beside Part B's S1 as its control: 1 h at rest, then 10 events 10 min apart (`t90-partd-events.sh`), each element held down 5 min, each event applied to the control's matching element at once. The switch is from the event to the export's log of the other chain's importer taking over its release; the unprotected time is the slots the other leg alone carried in the 4 min after the event, and after the element's return, over 2,375 datagrams/s.

| Event | Chain | Switch | Unprotected | On return | Control unprotected |
| --- | --- | --- | --- | --- | --- |
| `input`, the importer's forwarder halted | A; B | 31.07; 31.08 s | 30.13; 30.88 s | 0; 0.02 s | 300.0; 300.0 s |
| `import`, the importer killed | A; B | 1.23; 1.22 s | 0.27; 1.13 s | 0.03; 0.04 s | 302.2; 302.1 s |
| `relay`, the relay killed | A; B | 1.21; 1.20 s | 0.43; 0.51 s | 0.02; 0.03 s | 306.1; 306.1 s |
| `hang`, the relay halted, sessions open | A; B | 1.21; 1.20 s | 0.56; 0.67 s | 0; 0 | 301.1; 302.8 s |
| `chain`, importer and relay killed | A; B | 1.21; 1.21 s | 1.19; 1.03 s | 0; 0 | 306.3; 305.7 s |

- **The coupled merge lacked nothing and no slot differed**, at rest (8.4 million slots in the hour, none carried by one leg alone) or through the events (24.9 million in all, `ssrc` equal throughout); the control's leg went unprotected for each hold and its restart.
- **Every leg moved to the other chain's importer**, never to its own importer through the other relay: the other relay routes the broadcast over its cheaper route, its own chain's importer. Both chains number their RTP from the source, so 20 changes of publisher in mid-stream, out and back, cost the merge nothing.
- **Once moved, a leg stayed protected for the whole hold** and returned to its own chain's restarted importer 0.02–22.9 s after its element did (the relay's restart and the reconnect backoff the longest, after `chain`), losing at most 0.04 s of its own.
- **A halted relay cost what a killed one did**, 1.2 s to the switch on both chains.
- **`input` held each leg 31 s, a configuration the rig left on.** The importer's input ended 1.1 s after its forwarder halted, but a cleanly ended import serves its finished broadcast for `--linger`, 30 s by default. Its own relay kept routing the finished broadcast, its cheaper route, so the export waited on it (`--follow 30s`) and took the live importer when the lingering session closed. Run 2 sets `--linger 0s`.

**Part D run 2**, the rig relaunched with the importers on `--linger 0s`, 4 min at rest, then `input` and a `stall` on each chain, 10 min apart, held 5 min. `stall` halts the importer's reader (`tsp`, `SIGSTOP`): the importer stays connected and sends nothing, a publisher hung. The unprotected time is counted from the leg's first slot missing to its last, the leg's 2 s delay and buffers putting both about 7 s after the event's edges.

| Event | Chain | Switch | Unprotected | Back on own chain | Control unprotected |
| --- | --- | --- | --- | --- | --- |
| `input` | A; B | 1.04; 1.09 s | 1.04; 0.27 s | 1.91; 1.33 s | 300.0; 300.0 s |
| `stall` | A; B | none | 300.0; 300.1 s | never moved | 300.0; 300.1 s |

- **With the linger off, a stopped input is ridden like a killed importer**, the leg returning to its own chain's restarted importer at a cost of 0.05 s.
- **A hung publisher is not ridden.** Neither export logged anything through the hold: the hung importer's broadcast stayed announced on both relays, so the standby route reached the same silent publisher and the live one on the other chain was never taken. The coupled leg went dark as the control's did and came back with it when the reader resumed, the export dropping the 83 frames held past their deadline.
- The merge lacked nothing and no slot differed (38.5 million slots, at rest 0.57 million none one-legged).

**Part D run 3, `stall` on one host**, for moq-dev's standbys moving followers off a silent publisher: `lab/scripts/t90-stall1.sh` on the tertiary, two relays, importers `a` and `b` of one clip each publishing to its own relay (cost 1) and the other's (cost 100), leg A's export reading both under `--cluster-standby --stitch`; 60 s at rest, importer `a`'s reader held 60 s, 60 s after. Run first on a build without the change, then on `main` with it. Criteria, fixed before running: (1) the control reproduces run 2, leg A's output stopping for most of the hold, else the topology is no stand-in and the second run is not graded; (2) on `main`, leg A's output resumes within 5 s of the hold's start and has no further gap over 1 s while the hold lasts; (3) any gap after the reader resumes is reported.

| Build | Leg A's output in the hold | Export's log |
| --- | --- | --- |
| `ee65af9da2` (control) | one gap of 60.1 s, from 2.1 s after the hold to 2.2 s after the reader resumed | nothing until the rig's teardown |
| `main` `0696908f5` | one gap of 3.1 s, from 2.1 s to 5.2 s after the hold's start; none after | `demoting a silent identity` 4.0 s after the hold's start, then `the replacement took over the release` (importer `b`) |

Criterion 1 is met: the single-host topology reproduces run 2. Criterion 2 is **not met as written, by 0.21 s**: the output resumed 5.21 s after the hold's start, and the 5 s fixed for it did not count the leg's 2 s delay; on run 1's measure, from the event to the export's log of the other chain, the switch took 4.0 s. The output then ran without a gap over the fixed 200 ms for the rest of the hold. Criterion 3: none after the reader resumed; the export stayed on importer `b`, as upstream designs a demotion to hold while the replacement delivers. So on `main` a hung importer costs its leg about 3 s, the judge's 2 s window and a switch, instead of the outage; one run, one host, one clip.

## Grading

| Criterion | Verdict |
| --- | --- |
| 1, identity | **Met.** |
| 2, events | **Met** with the leg's `--delay` counted in its reconnect time, which the criterion as written omits: protection returned within 0.14–0.26 s of each stall's and blackout's end, within 4.1 s of a killed export (2 s restart, 2 s delay), and within the idle timeout and a reconnect for a relay or importer (3.5 s and 4.8 s after the kill at a 2 s timeout); the merge lacked nothing. |
| 3, clock break | **Not met as written.** Both legs re-anchor and keep merging, but the merge loses the ~60 ms both legs withhold after each step back. That is the export's documented behaviour at a step; a receiver sees it as the source's discontinuity, slightly widened. |
| 4, refusal | **Met.** |
| 5, skew | **Met** on Part A, and on Part B at rest (9.6 and 10.4 ms, one 60 s sample). |
| 6, Part B | **Met** in both scenarios, the SRT hop included: over the 24 h, as criterion 3 reads the source's PCR steps, and through each of the 17 events, each leg unprotected for at most its event plus its detection and reconnect (0.9–4.0 s). |
| 7, Part C | Waiting on the author's handover. |
| 8, H7 | **Met for all five events on both chains**, `input` on run 2's `--linger 0s` (on run 1's default linger it held the leg 30.1–30.9 s): the leg was protected again within 1.23 s while its element stayed down, the control's for none of the 5 min, and it returned to its own chain with the merge lacking nothing. **H7 does not hold for a hung importer** (`stall`, added in run 2): the leg stayed unprotected for the whole hold, as the control's. |
| 9, H8 | **Met.** At rest each leg read its own chain's importer, the cross-links carrying 0.06 Mb/s each way, the standby's metadata; through each event on one chain the other leg carried every slot; no slot differed, the holds included, when both legs read one importer. |
| 10, H9 | **Met**: chain A on `82b50d4111`, chain B (relay, importer, export) on `f8aedc86d9`, three runs; no slot of about 102,000 both legs carried differed, the merge lacked none, and leg B's killed export was protected again in 4.14–4.17 s, as on one build. |
