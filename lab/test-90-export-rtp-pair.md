# T90 — An ST 2022-7 pair from the export's own RTP

**State: Part A running on `main` `82b50d4111`.** Hypotheses and criteria are fixed below. Part B needs Part A's pass and the live feed's exact rate; Part C, the receiving site's IRDs, needs Part B's pass and the author's handover.

## Objective

[T12](test-12-dual-path-handoff.md) and [T55](test-55-tsp-rtp-legs.md) made 2022-7 pairs from passthrough exports by putting a stream-clocked pacer behind each one: the pair merged through a late join, a kill and a stall because the pacer numbered each datagram by its place on the source's timeline. Upstream now does that inside the export: `--rtp udp://HOST:PORT` places each datagram of seven packets on the source's PCR at `--rtp-rate`, numbers and stamps it from that place and the wall clock's count of PCR wraps, and withholds any datagram it cannot place as its partner would. Its documentation promises the same datagrams from exports that read the source through **independent importers and relays**, which no pacer-based pair here was asked to show.

This test asks whether two such exports make a pair that a 2022-7 receiver merges hitlessly, through every failure of one chain, from the importer to the RTP path, and then whether a hardware IRD at the receiving site agrees. It decides whether the export alone, with no pacer, serves [Architecture](../docs/architecture.md) §5's active/active route, and what the receiving site is handed for its 2022-7 trial ([T88](test-88-unaided-receiver-install.md), P0-k).

## Hypotheses, fixed before running

- **H1, identity.** Two exports of one broadcast with the same `--rtp-rate` and `--ssrc` send byte-identical datagrams (RTP header and payload) under each sequence number both send, whether they share an importer and a relay or have neither in common.
- **H2, events.** A late join, a killed and restarted export, a stall, a path blackout, a relay restart and a restarted import on one leg cost that leg only: the merge loses no datagram, and the leg carries the pair's numbers again within its reconnect time plus about eight PCR intervals.
- **H3, loss.** Loss one leg's transport cannot recover costs that leg from the PCR before the loss until about 125 ms short of the eighth PCR after it, and nothing at the merge.
- **H4, clock break.** A source whose PCR steps back (a looped playout) re-anchors both legs alike: the numbers jump back together and the pair keeps merging.
- **H5, refusal.** A leg with a different `--ssrc` is not merged, and one with a `--rtp-rate` off the multiplex's fails rather than send numbers its partner does not.
- **H6, skew.** The legs' arrival skew at equal numbers is the difference of their `--delay` plus their path difference, so equal delays fit a Class B receiver (50 ms) and the skew is set, not drawn at random as on the segmented pair ([T59](test-59-segmented-1plus1-cloudfront.md)).

## Environment

- **Build.** `main` at or after the merge of the RTP export, built with the campaign's recipe, both legs and the importers on the same build; the relays on that build or the standing units' where Part B reads them.
- **Part A.** The laptop, loopback, no privilege (`lab/scripts/t90-rtp-pair.sh`): the campaign's 10 Mb/s clip, constant-rate at 9,945,951 b/s with PCRs at most 25 ms apart, played by `tsp -P regulate --pcr-synchronous` and fanned out over UDP to the importers. Leg B's export reaches its relay through a UDP proxy that drops its QUIC datagrams both ways on demand, for the blackout and the loss. Importers, relay B and the exports run under a supervisor that restarts each 2 s after it exits, as a service manager would. Both legs into one capture, graded by `t90-grade.py`.
- **Part B.** The live feed: the primary and the secondary each import the contribution from their own SRT session into their own relay, so the two chains share only the source. The exports run on one receive host, one reading each relay, each leg to its own port; on the tertiary, so the clocks and the capture are one machine's.
- **Part C.** The receiving site's receive host and IRDs: two exports, one per relay, each to one of the IRD's two inputs, in its 2022-7 mode.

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

**Part B**, after Part A passes: the two legs for 24 h under the live pair grader (`t88-pair-grade.py`), then on leg B, one at a time with 10 min between them, `kill`, `blackout` (its relay's host's path dropped for 3 s) and `relay`, then the same on leg A.

**Part C**, after Part B passes: the receiving site's procedure, written as T88's package is, handed over by the author. Each leg alone first (the IRD locks and decodes each); then both, in 2022-7 mode, for 72 h; then each failure of Part B on each leg in turn, the IRD's 2022-7 counters and its TR 101 290 log read after each.

**Grading.** Parts A and B record both legs' datagrams in one capture. `t55-grade.py` pairs them by sequence number (identity), by payload (content) and merges them as a 2022-7 receiver does, at the class's window; the merged stream is checked for continuity and against the source's packet order. The pair grader counts each slot as carried by both legs identically, by both differently, by one, or by neither. The time to regain protection runs from the event's end to the first slot both legs carry again.

## Pass criteria, fixed before running

1. **H1:** in every cell but `ssrc` and `rate`, no slot both legs carry differs, in `split` as in `costart`.
2. **H2 and H3:** the merge lacks no slot after both legs first anchored, in every event cell; its output has no continuity error and keeps the source's order. Protection returns, per event, within the leg's reconnect time plus eight PCR intervals and 125 ms; after a recovered loss, the leg withholds no more than that.
3. **H4:** `loop` meets criterion 2 across each step back, and both legs log the re-anchoring.
4. **H5:** in `ssrc` every datagram of leg B differs from leg A's in its SSRC alone, which a receiver checking the SSRC refuses; in `rate` leg B's export fails with the rate error and sends nothing it numbers apart from leg A.
5. **H6:** at equal delays the skew's 99th percentile is within 50 ms on Part A and Part B; in `skew` it follows the added delay within 5 ms.
6. **Part B:** criteria 1 and 2 over the 24 h and through each event, with the reconnect time of each recorded.
7. **Part C:** the IRD reports both legs present and merging; over 72 h no TR 101 290 priority 1 or 2 error that the untouched contribution beside it does not also show; and no event on one leg is seen on the IRD's decoded output or its error log.

## Limits, stated in advance

- One clip and one live feed, both a single programme. The receiver in Parts A and B is a model of a 2022-7 merge, not a device; Part C is the device.
- Both legs of Parts B and C leave one host. The export sends from the system's default interface, so legs bound for the IRD's two inputs on two networks need a route per destination, or two hosts; Part C's procedure asks the site how its inputs connect before choosing.
- The export counts PCR wraps from the wall clock, so each host's clock must be within a minute of the other's: Part C's procedure checks time sync before the legs start.
