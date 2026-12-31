# Upstream contributions

What this campaign found, reported and verified in other people's projects. It is kept separate from the experiment record because the argument is different from "does MoQ suit broadcast primary distribution".

**Why it belongs in the repository at all.** [Comparison](../docs/comparison.md) §9.3 scores operational maturity against a pre-1.0 ecosystem. This file is the concrete form: what a broadcaster procures is an implementation, not a specification, so much of what reads as "MoQ does X" is really "this build does X" — and several gaps recorded here have since closed.

Each item states what was found, how it was verified, and what remains open. Where a fix was verified here rather than taken on trust, the before/after rigs are named.

Four kinds of thing are recorded: defects verified against before-and-after builds; test coverage and fixtures contributed where the tree could not yet produce the stream in dispute; a review of the _specification_ rather than an implementation (§7); and requirements filed early and then withdrawn on this campaign's own measurements (§8), where the ratio is the point.

---

## 1. Media-aware carriage: what a real contribution feed breaks

### The lane this campaign measures did not exist when it started

A real contribution capture published and subscribed back produced continuously undecodable H.264 (`non-existing PPS 0 referenced`), because the import/export path kept a single SPS and a single PPS and a source carrying several lost all but the last seen. PES **DTS was not authored at all**, so B-frame content emitted a decode timeline a player had to be told to ignore. Reported as [#1798](https://github.com/moq-dev/moq/issues/1798) and [#1836](https://github.com/moq-dev/moq/issues/1836), fixed by [#1812](https://github.com/moq-dev/moq/pull/1812) and [#1843](https://github.com/moq-dev/moq/pull/1843).

The larger carriage question went to [#1799](https://github.com/moq-dev/moq/issues/1799), which asked, **neutrally**, for a direction between media-aware and passthrough carriage. Upstream chose verbatim per-PID carriage under an `mpegts` catalog section ([#1815](https://github.com/moq-dev/moq/pull/1815)), so ancillary PIDs — DVB teletext, AC-3, all three SCTE-35 PIDs — survive as opaque tracks while video and audio stay typed and playable without TS support.

### The harness that found most of what follows

Our MPEG-TS/IRD compliance harness was offered upstream as [#2024](https://github.com/moq-dev/moq/pull/2024): relay round trip, TSDuck parsing, and PCR interval, accuracy, mux-rate stability and continuity graded against IRD expectations. It landed as [#2011](https://github.com/moq-dev/moq/pull/2011), hardened in [#2043](https://github.com/moq-dev/moq/pull/2043), as `just test ts`.

### Open-GOP keyframe detection — closed

An open-GOP H.264 capture (recovery-point SEI, one IDR every 15 s) produced **no video rendition** through media-aware import, because keyframe detection keyed only on the IDR NAL type. Reported as [#2050](https://github.com/moq-dev/moq/issues/2050); closed by catalog-reservation gating ([#2072](https://github.com/moq-dev/moq/pull/2072)) together with recovery-point-SEI detection ([#2066](https://github.com/moq-dev/moq/pull/2066)). Verified ([T2](test-2-media-aware-transparency.md)): the feed round-trips deterministically, every stream, PID, `stream_type` and descriptor intact.

### Open-GOP leading pictures at tune-in — fixture and measurement contributed as [#4501](https://github.com/moq-dev/moq/pull/4501)

Upstream's consumer-side work on leading pictures (decoded after a recovery point, presented before it) waited on a measurement of what a viewer does with them ([#2067](https://github.com/moq-dev/moq/issues/2067)), whose proposed fixture is not open GOP: every keyframe is an IDR. **Contributed as [#4501](https://github.com/moq-dev/moq/pull/4501)**, merged (`test(ts)` and quest files only). `just test ts --open-gop` round-trips a generated x264 `open-gop=1` clip with three leading pictures per recovery point, graded access unit by access unit: 60 of 60 leading pictures across 20 recovery points in decode order, random-access indicator set on every random-access access unit, recovery-point SEI intact, `compliance.py` passing.

**The viewer is where it breaks, and how depends on the decoder.** Measured through `<moq-watch>` in Chromium 153 on macOS, 120 s clip, one continuous subscriber and eight cold joins per decoder setting:

- **Continuous playback** decoded every leading picture on both decoder paths; frames were identical.
- **VideoToolbox at a cold join** (macOS default) never outputs the orphaned leading pictures, with no error — the viewer starts at the keyframe.
- **Software decoder at a cold join** (`prefer-software`) raised `EncodingError` in 8 of 8 joins before any frame, and `<moq-watch>` closed its decoder, so the join showed no video.
- **Control with leading pictures removed** joined cleanly in 8 of 8 software joins; the error is the leading pictures, not starting at a non-IDR keyframe.
- **Latency skip** into a later group orphans that group's leading pictures the same way.

The PR found the exporter authoring DTS after PTS on B pictures, fixed by #4500 (§ _The video DTS reserve_). **State:** the trim before decode it unblocked landed as [#5666](https://github.com/moq-dev/moq/pull/5666), not re-measured here. **Open:** Linux, not measured, where the software-decoder outcome is expected wherever no hardware H.264 exists.

### The exporter locked its PSI on half a catalog — closed, by a better fix than the one proposed

`export ts` built PAT and PMT once a header and video track had resolved, then aborted with `TS track layout changed after PAT/PMT was emitted` when a later track arrived, whenever audio resolved before video ([#1979](https://github.com/moq-dev/moq/issues/1979)).

This campaign proposed gating PSI on the PMT's declared elementary-stream count as `expected_tracks` ([#1980](https://github.com/moq-dev/moq/pull/1980)). Upstream read the problem as container-finality signalling in general, not MPEG-TS alone, and closed it with catalog reservation gating ([#2072](https://github.com/moq-dev/moq/pull/2072)): one reservation per PMT-declared track until its config resolves, catalog withheld until the last drops — the same rule without a container-specific catalog field, and the gate the open-GOP fix above requires.

### The DVB service layer — closed

The `mpegts` catalog modelled per-PID PMT info and verbatim elementary streams only, so `export ts` rebuilt just PAT and PMT and lost service name and provider, service type, NIT, TSID, ONID and the PMT's own PID. Reported as [#2433](https://github.com/moq-dev/moq/issues/2433), prototyped as [#2434](https://github.com/moq-dev/moq/pull/2434). Upstream declined DVB-specific shape in favour of proxying PIDs ([#2440](https://github.com/moq-dev/moq/pull/2440): service record through the catalog, SI rebuilt on export keyed by PID). Measured before and after in [T2](test-2-media-aware-transparency.md).

### EIT, and where carried SI should live — the question we priced

#2440 left EIT and TDT/TOT out. On a synthetic fixture EIT repeats byte-identically between event transitions, while every TDT/TOT section is new content ([#2800](https://github.com/moq-dev/moq/issues/2800)). Fixtures landed first: [#2828](https://github.com/moq-dev/moq/pull/2828) synthesises EIT from any clip and [#2920](https://github.com/moq-dev/moq/pull/2920) adds sparse multi-day schedule and pending-version shapes, wired into `just test` ([T2](test-2-media-aware-transparency.md#eit-measured-on-a-synthetic-fixture-and-what-carrying-it-would-cost)). The first carriage attempt, [#2824](https://github.com/moq-dev/moq/pull/2824) (EIT p/f in the catalog), was byte-identical across a version roll and closed unmerged when the design moved to snapshot tracks.

**Catalog or its own track** ([#2882](https://github.com/moq-dev/moq/issues/2882)), priced here: the catalog is whole-state, so one changed section rewrites it and every subscriber pays at join. At 40 services the standing catalog is 18,428 B, 92.7 % of it SI, a junction costs 61 republishes in 1.27 s, and a two-section SDT sits half-assembled for 5.2 s across 53 publishes ([T2](test-2-media-aware-transparency.md#what-carried-si-costs-the-catalog-and-why-it-is-a-scaling-question)). The bandwidth is noise; the join and the coherence are not. Settled for per-table snapshot tracks in [#2909](https://github.com/moq-dev/moq/pull/2909), reviewed in [T17](test-17-si-snapshot-tracks.md).

### TDT/TOT — carriage closed, then emission timing

Reported as [#2914](https://github.com/moq-dev/moq/issues/2914), where exclusion was deliberate (a clock is not state). A host-minted clock misplaces every carried EIT event, and TOT carries the operator's DST policy, so both tables are now proxied from the source on a latest-value slot, byte-identical. A stage that rebuilds the multiplex re-emitted them on its own grid, about 14 s late ([T15](test-15-point-to-point-cadence.md)): filed as [#2934](https://github.com/moq-dev/moq/issues/2934), **closed** via [#3793](https://github.com/moq-dev/moq/pull/3793), its test passing.

### A liveness risk introduced by the fix — closed by deleting the gate

Export waited for every SI entry, so a track that never resolved left the programme dark with nothing logged. The gate was removed: nothing in SI is needed before a stream begins, and the healthy case still leads with its tables, 15 ms to first byte ([T17](test-17-si-snapshot-tracks.md#3-the-join-cost-is-small-and-scales-with-bytes-rather-than-track-count)).

### PCR clustering: reported, fixed upstream in three steps, nothing further owed

**Report** ([#2937](https://github.com/moq-dev/moq/issues/2937)). The exporter conserved the PCR mean and destroyed its spacing: against a source at an even 24.65 ms, `moq export ts` to file gave a median interval of 0.011 ms and 361–399 intervals above 100 ms, because PCR rode the first packet of each PES ([T8b](test-8b-congestion-control.md)), and a downstream CBR pacer could not repair it ([T18](test-18-delivery-latency.md)).

**Fixed in three steps, each graded by [T19](test-19-pcr-grid-verification.md):**

| Step | Change | Verification |
| --- | --- | --- |
| [#2967](https://github.com/moq-dev/moq/pull/2967) | one PCR per 25 ms media-time grid on adaptation-field-only packets; PCR reserved bits corrected | file, P0: every interval 25.000 ms |
| [#2984](https://github.com/moq-dev/moq/issues/2984) → [#3006](https://github.com/moq-dev/moq/pull/3006) | stdout paced on each frame's timestamp, which it had discarded, leaving 87.2 % of PCR packets back to back | pipe: on grid 27.4 % → 56.9 %; end to end unchanged |
| [#3334](https://github.com/moq-dev/moq/issues/3334) → [#3351](https://github.com/moq-dev/moq/pull/3351) | export sliced on the PCR grid, so a PCR can sit inside a frame's bytes | file, pipe and wire: no PCR adjacent to a frame's bytes; at most 4 releases outside ±10 ms |

**State.** Closed; nothing further owed. With all three fixed the wire still carries 12.2 % of intervals above 40 ms, because a coded frame's bytes belong to its 40 ms of media; the downstream pacer clears the gate (T19 measurement 11, [evidence](evidence.md) §3.2). Our [#3335](https://github.com/moq-dev/moq/pull/3335) added `test/ts/pcr-timing.py`. **Open:** the share above 40 ms varies by clip, 0–25 %, unexplained.

### A rewound timeline stalled the whole programme — measured, fixed, the fix regressing the complement (next section)

**Report.** [#2833](https://github.com/moq-dev/moq/issues/2833) already described the mechanism: the exporter's last-emission time only advances, so after a backwards jump nothing is due until the timeline catches up. A [comment](https://github.com/moq-dev/moq/issues/2833#issuecomment-5554907607) added what [T23](test-23-pcr-discontinuity-classes.md) measured, not a new issue: the exporter stops emitting everything, not only SDT and NIT, for a time linear in the rewind (1 s costs 268 ms, 10 s costs 9,446 ms), and recovers in one burst that overran a pacer's 8 s cushion.

**State.** [#3375](https://github.com/moq-dev/moq/pull/3375) merged citing the comment, closing #2833: the exporter restarts on a rewind and flags the first new PCR. We supplied the verification it shipped without, every T23 arm at the control's content gap ([comment](https://github.com/moq-dev/moq/pull/3375#issuecomment-5557693602), [T23 § against the fix](test-23-pcr-discontinuity-classes.md#against-the-fix-3375)). [#3529](https://github.com/moq-dev/moq/pull/3529) closed the forward-jump flag gap #3375 left: arm C now emits the flag and a faithful 11 ms jump, not 961 ms short ([T23 § against #3529](test-23-pcr-discontinuity-classes.md#against-3529-current-main)). The exporter reports what the source declared and infers no break from a timestamp step, so an unsignalled jump stays unflagged by design.

### #3375 regressed the complement: a _non_-rewinding source now stalls video and primary audio — reported as [#3533](https://github.com/moq-dev/moq/issues/3533)

**Report.** #3375 fixed the rewind case, but on a continuous timeline with content joins, which is what a real encoder emits, the fixed exporter stalled video and MPEG-1 audio for good ([T27](test-27-liveness-detector.md)): `git bisect` names #3375, whose parent held 9.0–9.8 Mb/s across seven joins where #3375 fell to 0.31 Mb/s from the first. The exporter itself introduced a backwards step of one pass length that is not on the wire; T27 bounds the attribution away from the source, the relay and the publisher.

**State.** [#3533](https://github.com/moq-dev/moq/issues/3533) closed by [#3784](https://github.com/moq-dev/moq/pull/3784) in [#3793](https://github.com/moq-dev/moq/pull/3793): `export_test` passes and [T40](test-40-continuous-join-through-srt.md) no longer reads the stall through SRT. On that build `moq import ts` can still exit at the first join with _frame timestamp is below the live edge_ (T40 § `main-5d0991b9-swap`), a separate monotonic-timeline check filed as [#3798](https://github.com/moq-dev/moq/issues/3798), because the #3533 fix's `reanchor()` applies to legacy audio only.

### The mux rate the lane could not carry — closed upstream, citing this campaign's pacer; its one-window measurement fixed after [#7958](https://github.com/moq-dev/moq/issues/7958)

**The finding.** `moq export ts` carried content only: null packets do not cross MoQ, so reconstructed streams had no stuffing and no declared multiplex rate.

**Closed** by [#3831](https://github.com/moq-dev/moq/pull/3831): import measures whole-multiplex rate on the PCR PID (nulls included), publishes `mpegts.muxRate` once half-second windows agree within 2 %; export balances null stuffing ahead of each clock packet without delaying media; `--mux-rate` overrides; absent rate exports byte-identically to before.

**Verified here** ([T13](test-13-downstream-grooming.md) § _The exporter now stuffs and declares a rate_, file domain, `0.11.2-615d166d`): stuffing **4.93 %** vs source **4.69 %**; declared rate **+0.36 %**, explicit `--mux-rate` **+0.25 %**; continuity clean; a variable source records no rate and exports unpadded. PCR accuracy and repetition were unmoved on that build; the fixed-delay export passes both ([T21](test-21-permanence-soak.md)).

**Fixed.** The rate was one 2 s window's, kept within 1 %: 0.19 % low at a restart on a stuffing-free 25 Mb/s CBR feed, it stopped the padded export every 10–20 min (T21). After #7958, [#7967](https://github.com/moq-dev/moq/pull/7967) raises it after one higher window, and a missed deadline names the rate needed. Verified live on `1a6ac473d` (T21): a rate published 0.20 % low was raised within 15 s and an export at it ran the hour; one export ended at the raise, which 24 loopback trials did not reproduce.

### `ffmpeg -c copy` drops most of a broadcast multiplex — reported as [#5950](https://github.com/moq-dev/moq/issues/5950)

[T4](test-4-remote-e2e-srt.md): piped through `ffmpeg -c copy` before `import ts`, a broadcast TS keeps only the streams ffmpeg maps, so most PIDs never reach MoQ. **Fixed by [#6004](https://github.com/moq-dev/moq/pull/6004), merged**: the docs say to pipe the source's bytes, and the first PMT logs each elementary stream's outcome.

---

## 2. Audio robustness: three defects, two closed

### Frame-sync loss killed the whole publisher — closed in two days

**Report.** One damaged byte in an MP2, AC-3 or E-AC-3 frame header ended the publisher and every other track with it, because the legacy-audio PES loop propagated a header-parse failure instead of scanning for the next sync word ([#2729](https://github.com/moq-dev/moq/issues/2729)). **Fixed** by [#2751](https://github.com/moq-dev/moq/pull/2751): scan forward and confirm before trust (64 KiB bound). On a 20 s DVB capture's one-byte MP2 mutant the publisher died at 12 s before and ran to the end after, dropping one 24 ms MP2 frame and nothing else; the looped clip died at its first wrap before and ran on after. It also closed AAC split across a PES boundary.

### A splice publishes a _substituted_ frame — closed, with two measured residuals

**Report.** A splice with an intact header publishes a substituted frame, bytes from both sides, invisible on continuity and timestamps; [`ts-splice-audit.py`](scripts/ts-splice-audit.py) finds frames whose bytes appear nowhere in the source ([#2802](https://github.com/moq-dev/moq/issues/2802)). **Fixed** by [#2823](https://github.com/moq-dev/moq/pull/2823), which drops a PES partial on a continuity gap, discontinuity or transport error, as sections already did. Verified across four arms: no mixed frame remains. **Residuals:** a counter-contiguous wrap (about one cut in sixteen per PID) still passes one alien AC-3 frame, which AC-3's CRC would catch and MP2 cannot (none of 826 frames carries one); and AC-3 salvage loses about 256 ms of good audio per splice.

### A recovered stream is signalled nowhere — closed, exactly as asked, and it exposed a bigger gap

**Report.** [#2798](https://github.com/moq-dev/moq/issues/2798): after a resync the subscriber's TS carries no continuity error and no signalled discontinuity, so a TR 101 290 monitor at egress sees a conformant stream with nothing to say a frame was lost ([architecture](../docs/architecture.md) §6.2). **Closed by [#3372](https://github.com/moq-dev/moq/pull/3372)**: a warning on a completed resync and per-PID `resyncs`, `discarded` and `unconfirmed` counters on `Import::stats`, verified by [T24](test-24-partial-media-plane-stall.md) (`discarded=466 resyncs=1` on 60 s of suppressed audio). **Residues:** the warning is late by the outage, and audio-only: T24's 57 s without video access units logged nothing. Filed as [#3489](https://github.com/moq-dev/moq/issues/3489), built in the next two sections.

### Per-stream liveness in the TS importer — contributed as [#4502](https://github.com/moq-dev/moq/pull/4502) and [#4506](https://github.com/moq-dev/moq/pull/4506), both merged

**Report.** #3489: `Import::stats` had a row only for audio that had lost frame sync, so an absent row read as healthy. **Contributed.** #4502 gives every carried elementary stream a row with `units` and `quiet`, the transport time since its last access unit, run on the PCR and ignoring a PCR step over 1 s (the failure [T27](test-27-liveness-detector.md)'s detector hit); `moq import ts` logs a stream that stops, once per silence, and #4506 moves the logger into `moq-mux`, the SRT publisher naming the ingest. **Verified** on the PR builds, in-process on fixtures: with #3489's stimulus the HEVC, MP2 and SCTE-35 arms stop counting across the window while the control advances, and `quiet` tracks the program clock within 50 ms. **Open:** no threshold and no `PID_error` counter (the monitoring plan [#4496](https://github.com/moq-dev/moq/pull/4496) adopts these rows); if the PCR PID itself stops every `quiet` freezes; SCTE-35 logs as stopped between cues, by design; not run against a live feed.

### Per-stream liveness at the TS exporter — contributed as [#4577](https://github.com/moq-dev/moq/pull/4577), merged

**Report.** The egress half of #3489: in [#3533](https://github.com/moq-dev/moq/issues/3533) video and primary audio stalled at the exporter while PSI flowed, and only [T27](test-27-liveness-detector.md)'s per-PID detector found it. The quest set the shape, and corrected the exporter's and graders' 40 ms PCR repetition limit to TR 101 290 V1.4.1's 100 ms. **Contributed.** `Export::stats` returns one row per elementary stream in the PMT, its meter on the PCR the exporter writes and its units credited when a span leaves the mux buffer. **Verified** on the PR: stopping video and one audio track for 3 s froze exactly those rows (`quiet` 2.975 s and 3.0 s), and live, `contrib-10m.ts` with its MP2 PID dropped logged that PID once while the others held their rates. **Open:** sparse SCTE-35 PIDs flap in the logger; a whole-programme stall freezes every `quiet`, which leaves it to the wire monitor; not repeated on the merged build or cross-host.

### TR 101 290 counters at ingest — contributed as [#4750](https://github.com/moq-dev/moq/pull/4750), merged

**Report.** The ingest half of [#1838](https://github.com/moq-dev/moq/issues/1838): `moq import ts` and the SRT gateway graded nothing of the feed they received beyond PSI CRCs and liveness. **Contributed.** A `ts::health` module counting TR 101 290 V1.4.1's `TS_sync_loss`, `Sync_byte_error`, `PAT_error_2`, `Continuity_count_error`, `PMT_error_2`, `Transport_error`, `PCR_repetition_error`, `PCR_discontinuity_indicator_error` and `PTS_error` at ETSI's limits, and logging one line of totals whenever any moves; `PCR_accuracy_error` is not measured.

**Verified** before and after the merge on a 72 s excerpt: a clean feed logs nothing; twenty aligned 7-packet drops read 28 continuity errors, exactly TSDuck's count; one TEI packet reads one transport error; twenty unaligned cuts read 20 sync losses and 40 sync-byte errors. Through `srt-live-transmit`, sync losses climb from the first second: its zero-padding of short reads, which the counter shows directly.

**State:** merged, with the maintainer's fix for a `PTS_error` that grew on a PID a PMT revision dropped, and released from 0.22.0: 0.22.2's binary counts as TSDuck does. Our two follow-ups on its per-PID state have no answer. **Open:** an unsignalled forward PCR jump under 1 s stretches the program clock and counts as late tables; the counters stop at ingest; the SRT link's health is in our [kodecs#225](https://github.com/moq-dev/kodecs/pull/225) and draft [#11154](https://github.com/moq-dev/moq/pull/11154).

### Publisher timeliness at relay ingest — contributed as [#10035](https://github.com/moq-dev/moq/pull/10035)

**Report.** Quest `m3/qos-publisher-timeliness`: the relay counted what arrived, not when, so the source's unflagged clock steps, its silences and the contribution sender's stalls were found by hand. **Contributed.** Three ingress counters: `drift`, a byte-weighted histogram of each live timed frame's lateness against its track's lowest offset over 60 s; `timestamp_regressions`; `stalls`, gaps over 1 s in a publisher's broadcast while a track ingests (per track, sparse SCTE-35 and SI tracks gave 87 false stalls in 60 s). **Verified** on loopback, a 10 Mb/s TS through `moq import ts`: steady, 0 stalls, 0 regressions and 0.06 % of drift bytes at 1 s or more; after a 5 s importer freeze, 1 stall and 4.4 %. **State:** merged after the maintainer's takeover. **Open:** on `moq-lite-06`, the default, relay timestamps are unscaled, so `drift` is void ([#11108](https://github.com/moq-dev/moq/issues/11108), now a quest); no Prometheus rows; a constant-rate feed's healthy drift is 100–500 ms, the time a large frame takes to arrive.

### SRT link health — contributed as [kodecs#225](https://github.com/moq-dev/kodecs/pull/225)

**Report** ([#9776](https://github.com/moq-dev/moq/issues/9776)): `moq-srt` kept only an SRT link's bytes. **Contributed:** RTT and retransmitted bytes in `kodecs-srt`'s statistics. **State:** merged; our `moq-srt` half, draft [#11154](https://github.com/moq-dev/moq/pull/11154), closed as stale (12-23). `moq-srt` now logs each connection's RTT, loss, retransmits and drops every 5 s ([#13567](https://github.com/moq-dev/moq/pull/13567)).

### SRT caller key length — landed

**Report** ([#12395](https://github.com/moq-dev/moq/issues/12395)): an encrypted `moq` SRT caller always keys AES-128, which a libsrt AES-256 listener silently adopts ([T94](test-94-srt-passthrough.md) B3). **State:** both on `main` for 0.23 and in no release (`moq` 0.22.11 has no key-length option): a caller-selectable AES-128/192/256 key length ([#12699](https://github.com/moq-dev/moq/pull/12699)) and a listener's minimum ([#12848](https://github.com/moq-dev/moq/pull/12848), over kodecs#359). Verified on `main` `0696908f5` (T94 run 3): AES-256 either way; a shorter caller refused; no key length still AES-128.

### SRT playback pacing at contribution rate — offered

**Offer** ([#13033](https://github.com/moq-dev/moq/issues/13033#issuecomment-8186724972), 12-29): T94's export timing at 25 Mb/s for `quest/0.24/srt-playback-pacing-and-gso.md`, a warning that a whole 25 ms slot is about 78 KB at that rate, and a re-run of criterion 8 on its PR. **State:** unanswered; the quest waits on `kodecs-srt`'s sender redesign.

---

## 3. Resilience and redundancy

### The exporter died on session loss — closed

`moq export ts` exited the instant its session dropped: its sink task was fatal ([#2459](https://github.com/moq-dev/moq/issues/2459)). Closed by [#2469](https://github.com/moq-dev/moq/pull/2469) (broadcast _linger_): the relay keeps the broadcast announced for the reconnect window; a re-attaching source splices back. Measured surviving relay kill and restart with byte-identical output. [#2647](https://github.com/moq-dev/moq/pull/2647): re-attach within seconds of a relay returning; a dead relay errors in tens of seconds.

### A cancelled write dropped bytes and said nothing — closed, in a different repository

Exporting over the WebSocket fallback flooded `WrongSize` / `FrameTooLarge` evictions and killed the process; QUIC on the same path was clean ([#2265](https://github.com/moq-dev/moq/issues/2265), two defects). The framing half root-caused in `web-transport`: `SendStream::write_buf` removed bytes from the caller's buffer and _then_ awaited queue capacity, so dropping that future stranded the chunk with no error — the stream finishing cleanly **with a hole in the middle** ([moq-dev/web-transport#323](https://github.com/moq-dev/web-transport/pull/323)). **The trigger is egress backpressure, not WebSocket.** Both halves closed with that fix; the resilience half was never addressed on its own.

### Active/active source failover: shipped, bounded; defects reported

**Report.** Two publishers announcing one broadcast to one relay tore each other down, and across a mesh the pair never failed over: the relay offered a peer no route but the one it serves through. [#2473](https://github.com/moq-dev/moq/pull/2473) (issue [#2461](https://github.com/moq-dev/moq/issues/2461)) added per-peer selection excluding the requesting peer, first-hop identity in SETUP and a declared pair, later the shared epoch; [#2629](https://github.com/moq-dev/moq/pull/2629) extended it to draft 17 and later.

**Verification** ([T6](test-6-relay-resilience.md)), on builds with the shared epoch: on one relay a hard kill fails over within the idle timeout; in the mesh, for the dead publisher's relay, bounded by the later of detection and the standby's group lag.

**State, item by item:**

- **A graceful exit was not failed over** before #5967: completion propagated and the subscriber ended. Now a clean exit is a marked switch under 2 s, superseding [#2610](https://github.com/moq-dev/moq/issues/2610)'s publisher-minted epoch plus `Ended`.
- **[#4352](https://github.com/moq-dev/moq/issues/4352): a shared-hop standby that arrives after the subscribers ends them `not found`**, on one relay and in the mesh, because it refuses every track until it has parsed its PMT and the relay keeps the refusal. **Fixed by our [#5517](https://github.com/moq-dev/moq/pull/5517), merged**: an importer announces once its catalog lists the tracks, so the standby is never asked early; every exporter in a mesh runs on through it on `f13283b30`.
- **[#4354](https://github.com/moq-dev/moq/issues/4354): a switch to a same-hop standby ended `export ts` on a timestamp rewind**, with identical inputs too ([T51](test-51-same-epoch-groups.md)). **Closed by removing the shared importer epoch** ([#5967](https://github.com/moq-dev/moq/pull/5967), merged): each importer mints its own epoch, and a takeover is a marked programme switch. It reverted our [#5625](https://github.com/moq-dev/moq/pull/5625) and [#5894](https://github.com/moq-dev/moq/pull/5894); [#5895](https://github.com/moq-dev/moq/pull/5895) closed unmerged. A shared epoch stays only for replicas of one publisher's bytes. Measured in [T6](test-6-relay-resilience.md).
- **[#8911](https://github.com/moq-dev/moq/issues/8911): `--passthrough` ends at an unflagged step back**, where the media-aware import has republished since [#7144](https://github.com/moq-dev/moq/pull/7144) ([#7102](https://github.com/moq-dev/moq/issues/7102)'s step). Its export cannot follow a republish either. **Closed** by [#9069](https://github.com/moq-dev/moq/pull/9069), which splices behind a break marker; its branch carried the switch byte for byte ([T67](test-67-import-step-restart.md); [reported](https://github.com/moq-dev/moq/pull/9069#issuecomment-6978742979)).
- **[#6062](https://github.com/moq-dev/moq/issues/6062): a relay lost under one importer resumes at a later group** on moq-lite 07, skipping 7.02 s unflagged ([T6](test-6-relay-resilience.md)). **Closed** by [#6183](https://github.com/moq-dev/moq/pull/6183): a resumed copy keeps what its max age, half the delay, holds; the rest of the detection interval skips ([T56](test-56-media-aware-failover.md)). The flag [#7741](https://github.com/moq-dev/moq/issues/7741) asked for is set only at a real PCR jump ([#7785](https://github.com/moq-dev/moq/pull/7785), [#7981](https://github.com/moq-dev/moq/pull/7981); [T80](test-80-video-aware-receiver-switch.md)): the skip goes unflagged, a switch keeps its flags.
- **[#11261](https://github.com/moq-dev/moq/issues/11261): a publisher that stops delivering without ending keeps its route**: with each chain a standby on the other's relay, an importer frozen with its session open left its leg dark for its 5 min hold; ended sessions were ridden in 1.2 s ([T90](test-90-export-rtp-pair.md) Part D, `main` `82b50d4111`). **Fixed** by [#12326](https://github.com/moq-dev/moq/pull/12326): standbys move followers off a silent publisher. Verified on `main` `0696908f5` (Part D run 3, one host): the leg lost 3.1 s, not the hold.
- **[#11936](https://github.com/moq-dev/moq/issues/11936): a passthrough stitch's seam steps the PCR, unflagged**: an export switched between two importers' copies repeats or skips up to a group, the PCR stepping up to 1 s with no `discontinuity_indicator`, at any dwell, 0.5–10 s ([T92](test-92-host-loss-shadow.md), `main` `b04c5b6fee`). Our [#11988](https://github.com/moq-dev/moq/pull/11988)'s design, switch-time markers ahead of the replacement's first media, landed as the maintainer's [#12967](https://github.com/moq-dev/moq/pull/12967) (TS and RTP, co-authored). **Fixed on `main`, unreleased; verified** at `0696908f5`: every seam declared, bar tables repeated less often than the delay (NIT, TDT), unmarked by design; the splice remains.
- **[#11994](https://github.com/moq-dev/moq/issues/11994): a `--cluster-connect` importer reports a relay's loss only in its log**, with no per-peer state or reconnection count a monitor can read ([T92](test-92-host-loss-shadow.md)). Our [#12130](https://github.com/moq-dev/moq/pull/12130): per-peer `state="down"`/`"up"` log events with a `reconnects` count, also on `/nodes`. **Merged** via the maintainer's takeover [#12662](https://github.com/moq-dev/moq/pull/12662) (12-20, our commits kept), in `moq-relay` 0.22.6; the lane relays predate it.

### A multi-programme TS through `import ts` — reported, and answered by programme selection

**Report** ([#4353](https://github.com/moq-dev/moq/issues/4353), [T10](test-10-mpts-multiservice.md)): the exporter flattened an MPTS into one PAT entry and one PMT carrying every programme's streams, and programmes past the first lost video or aborted the publisher. **State:** closed by us as answered by [#4505](https://github.com/moq-dev/moq/pull/4505) and [#4580](https://github.com/moq-dev/moq/pull/4580) ([comment](https://github.com/moq-dev/moq/issues/4353#issuecomment-6084813480)): an unselected multiplex is refused with exit 1, and each programme carries, independent clocks included, four runs of four (T10).

### A selected programme still carried the whole multiplex's SI — contributed as [#4580](https://github.com/moq-dev/moq/pull/4580), merged

**The defect.** [#4505](https://github.com/moq-dev/moq/pull/4505) answered the selection half of [#4353](https://github.com/moq-dev/moq/issues/4353): `moq import ts --program <n>` imports one programme, `--program all` each as its own broadcast. SI capture was unchanged, so on `main` at `6f1a9e33` a three-service MPTS under `--program 1` exported only programme 1's PIDs, yet `tsp -P analyze` counted three services, two with no PIDs, and EIT present/following for all three: two ghost services to a scanning receiver.

**The contribution** (quest `ts-program-si`, planned in [#4507](https://github.com/moq-dev/moq/pull/4507)). Under an explicit selection, SI capture drops EIT actual sub-tables for other service_ids and rebuilds each SDT actual snapshot as one section holding only the selected service, with a fresh CRC-32/MPEG-2; NIT, BAT, SDT other, EIT other and TDT/TOT pass through. Review added CRC rejection for corrupt SDT sections and commits a selected SDT revision only once every section has arrived.

**Verification**, P0 and P1, on the PR before merge and not repeated on the merged build. P0: five in-process tests on a synthetic two-service multiplex whose SDT spans two sections; four fail with the selection disabled. P1: a 30 s PCR-paced build of T10's `mpts3.ts` through `import ts --program <n>` and `export ts` gave three services and three EIT present/following services on `6f1a9e33`, and one of each per selected programme on the branch (one 59-byte SDT section for programme 1, one 38-byte for programme 3), decoded by TSDuck; `just check`, the `test/ts` default, real-capture and open-GOP arms, and CI passed. **Merged.**

**Open.** The `test/ts` `--pair` arm fails its NIT and SDT/BAT anchor checks on `6f1a9e33` and the branch alike: its grader times both exporters' emissions from a timer started with each exporter, not from the media; not in CI, no quest. Nothing has run against a live multi-programme feed or cross-host.

### A PSI table spanning packets, or one bad CRC, ended a TS ingest — contributed as [#4584](https://github.com/moq-dev/moq/pull/4584), merged

**The defect.** The importer read the PAT and PMT through the `mpeg2ts` 0.6.1 reader, which parses a table from a single packet, rejects a nonzero `pointer_field`, and ends the import on any error. A valid PMT too long for one packet, a PAT listing more than about 40 programmes, or one flipped bit in a PAT repetition's CRC therefore ended `moq import ts`. `--program all` found the PAT in a single packet too.

**The contribution** (quest `ts-psi-reassembly`, planned in [#4507](https://github.com/moq-dev/moq/pull/4507)). The importer owns the packet demux: the PAT and every PMT go through the section reassembler already used for SCTE-35 and SI. A section whose CRC-32/MPEG-2 fails is dropped whole and the last good table stays in force; each drop counts in a stream-wide `crc_error` in the importer's stats.

**Verification**, P0 and P1. At P0, tests cover a PMT spanning two packets, a PAT behind a nonzero `pointer_field`, a fifty-programme PAT, and corrupt repetitions. At P1, the `test/ts` default, real-capture and open-GOP arms matched on both builds; one bit flipped in the 20th PAT's CRC made the publisher on `main` exit after 0.5 s with _CRC32 mismatch_, while the branch dropped one section and passed every check. Measured on the PR before merge, not repeated on the merged build, including the maintainer's change seeding each `--program all` importer with the assembled PAT rather than replaying bytes. **Merged.**

**Open.** The exporter still writes the PMT through `mpeg2ts`, which cannot emit a section longer than one packet (_failed to write whole buffer_), so a long PMT now imports but does not round-trip. Sections dropped for other reasons (a malformed adaptation field, a parse failure) are not counted yet, since the TS import health quest owns `PAT_error` and `PMT_error`. Nothing has run against a live feed with long PSI.

### Three values the exporter mints per process — two closed, one declined and since planned as an opt-in

A 1+1 pair cannot be byte-identical while the exporter renders anything from its own process state rather than from the broadcast. Three such values were isolated ([T12](test-12-dual-path-handoff.md)):

- **SI emission cadence**, anchored to process start, landed tables on slots where the partner carried video: measured at **0.00 %** frame agreement for SDT and NIT over a 45 s overlap. Fixed by [#2825](https://github.com/moq-dev/moq/pull/2825), which takes a single-track pair to 100 %. Its due check changed from `!=` to `>` before merging (T12), so evidence measured only on a pre-merge PR is provisional.
- **Continuity counters**, numbered from process state, leave exporters that did not start together offset by a constant — the single field whose masking lifts agreement to ~98 %. Filed as [#2779](https://github.com/moq-dev/moq/issues/2779), and prototyped here: padding each span to a multiple of 16 packets takes the same pair from 0.4 % to 99.9 % on single-track content and from 24.6 % to 93.6 % on multi-track, at **10–18 kb/s per PID** regardless of payload. **Declined upstream** ([#3868](https://github.com/moq-dev/moq/pull/3868), won't-fix). **Byte-identical 1+1 from two independent exporters is not obtainable from upstream today** without the padding filter or a receiver that merges on something other than the whole packet.
- **Audio/video interleave**: the exporter emitted the earliest _available_ frame rather than the earliest, so legs whose bytes arrived at different moments ordered the same media differently, stopping multi-track content at 94–96 % even when co-started. Filed as [#2829](https://github.com/moq-dev/moq/issues/2829), **fixed by [#4001](https://github.com/moq-dev/moq/pull/4001)** (§ _#2829 and #3948, closed by #4001_). On fully independent chains across two availability zones a single-track feed is byte-identical on all **46,778** shared datagrams; a seven-stream mux reaches **75.56 %**, with identical per-PID packet counts and **98.414 %** alignment once displacement is allowed (T12).

### The residual #2825 left, and the measurement that can see it — contributed as [#3947](https://github.com/moq-dev/moq/pull/3947)

The two late-join tests in [#2825](https://github.com/moq-dev/moq/pull/2825) compare two exporters _inside one process_, so they are blind to anything keyed to process start. `test/ts/table-anchor.py` plus `run.sh --pair` subscribes twice against one broadcast with the second leg joining late; **agreement** is the PTS of the frame each table was emitted against, counted only inside the media time the two captures share. **Merged.** On it, with the second leg 5 s in, PAT and PMT read **97.58 %** and SDT/BAT **0.00 %**: both legs emit every 2.000 s, 0.261 s out of phase, a timer started with the exporter rather than an anchor in the media. Filed as [#3948](https://github.com/moq-dev/moq/issues/3948), fixed by [#4001](https://github.com/moq-dev/moq/pull/4001): on the same gate SDT/BAT reads **90.91 %** (§ _#2829 and #3948, closed by #4001_).

### A takeover livelock — closed

Cluster peer churn pinned every worker inside one poll: the relay stayed alive at 100 % CPU, serving nothing, for hours. Fixed by [#2701](https://github.com/moq-dev/moq/pull/2701); the lesson, monitor liveness rather than process existence, is [Architecture](../docs/architecture.md) §9.1.

### A failover drill — declined

[#2545](https://github.com/moq-dev/moq/pull/2545) (two relays, the idle timeout in the loop) was **declined** as covered by unit tests; its insight landed as [#2713](https://github.com/moq-dev/moq/pull/2713): reselection is decided per track.

### What a redundant pair must share — merged as [#5412](https://github.com/moq-dev/moq/pull/5412), its shared epoch since removed

A quest-only PR replacing `plan-ts-alignment`: a shared `--epoch` (refusals built as [#5480](https://github.com/moq-dev/moq/pull/5480)); passthrough cuts on its grid; `--sync` legs whose counters restart per group, released by clock recovery rather than wall time; and RTP legs that stay silent rather than send a datagram they cannot fill. **Merged**; #5967 removed the shared epoch and its alignment, so we closed our co-start test [#5955](https://github.com/moq-dev/moq/pull/5955); #6554 removed `--sync` (#5949).

### Stateless resets: a restarted relay's ([#5861](https://github.com/moq-dev/moq/issues/5861)) and clients resuming together ([#8382](https://github.com/moq-dev/moq/issues/8382))

[T28](test-28-failure-injection-matrix.md) criterion 9: a killed relay cost the MoQ lane about twice SRT's loss, because each relay process drew a random stateless-reset key, so its resets for its predecessor's connections failed validation and clients waited out the idle timeout. Another contributor's [#5910](https://github.com/moq-dev/moq/pull/5910) reads the key from a file (`--listen-reset-secret`). **Fixed by #5910, merged.** With the key kept, a restart costs 4.20 s of video, not 14.16 s (P1-z). Without a secret the endpoint still sends one reset per 20 ms: [T82](test-82-slow-unresponsive-subscribers.md)'s 32 clients resuming together after a freeze past a 30 s idle timeout left 18 of 96 waiting up to 60 s. Reported as #8382: **fixed in the client by [#8442](https://github.com/moq-dev/moq/pull/8442), merged** (a resumed client fires its own overdue idle timer); verified on T82's arm: none of 96 late.

### Where `--sync` legs place a group after a loss — asked as [#5864](https://github.com/moq-dev/moq/issues/5864)

[T50](test-50-deterministic-ts-legs.md): a leg that lost the group before one that overran its lane laid it apart. Anchoring each group at its HRD's buffering period removed that, and is our [#5949](https://github.com/moq-dev/moq/pull/5949). **Decided and closed: that anchor is the rule** (quest `ts-hitless`), identity promised only where the stream carries a NAL HRD buffering period; a packet plan declined, H.265 is `ts-hitless-h265`. #5949, merged, implements it. On a source without one, a late leg's video differs from its partner's for up to 100 s: [#6546](https://github.com/moq-dev/moq/issues/6546), closed with `--sync`'s removal.

### A clustered export loses its route with its relay — reported as [#9786](https://github.com/moq-dev/moq/issues/9786)

An import and an export each clustered to two loopback relays ([`xc-two-relays.sh`](scripts/xc-two-relays.sh), `ed3a2697c4`): killing the relay on the export's route ends the export after the idle timeout unless `--follow` moves it. **State:** closed: on `moq-lite-07` the export [moves](https://github.com/moq-dev/moq/issues/9786#issuecomment-7276835318) after the timeout (`85af222e25`, one 11.0 s gap); under route standby a relay restart costs it nothing ([T91](test-91-relay-failover-shadow.md)); exit message tested by [#11541](https://github.com/moq-dev/moq/pull/11541).

---

## 4. Congestion control

The loss collapse this campaign measured under QUIC's default CUBIC was reported into the discussion on [#2432](https://github.com/moq-dev/moq/pull/2432), which exposes `--server/client-quic-congestion-control {loss|delay}`. Upstream has since made **BBRv1 the default on quinn** ([#2468](https://github.com/moq-dev/moq/pull/2468)), with the defaults described as backend-specific — quiche to BBRv2, and noq back to CUBIC because BBRv3 carries a subtract-overflow panic under high loss ([noq #768](https://github.com/n0-computer/noq/issues/768)). The noq half is not what the code does: from `fd4f5d82e` to `ffa5b81b` every backend resolves an unset controller to `delay`, which on noq is BBRv3 ([method-notes](method-notes.md) § _The default congestion controller changed to the one known to abort_). noq #768 closed with no fix linked, so whether the noq a current build links still panics is not established here.

**Upstream methodology guidance, adopted here:** the one meaningful congestion-control test is bufferbloat under a shaped bottleneck, not random loss — _"the best congestion control in the face of random loss is zero congestion control"_ — so the CUBIC-collapse result is about **loss-signal interpretation**, not congestion-control quality. That is why [T8b](test-8b-congestion-control.md) exists. The open question on #2432 — whether BBRv2 on quiche is a first-class supported choice for a permanent fixed-rate trunk — is **unanswered**, and one under-provisioned condition is not enough to press it.

### The subscriber dies under contention — reported, fixed on the media path, then on the catalog track

**Report.** [#3491](https://github.com/moq-dev/moq/issues/3491): `moq export ts` exits with `Error: hang: moq error: old` when two subscribers pull separate broadcasts through one relay across a shared, under-provisioned bottleneck. Competing flows cause it, not a steady shortfall, and every graded capture has 0 continuity errors, so a monitor sees a conformant stream that simply stops ([T8b](test-8b-congestion-control.md)).

**Fix.** [#3515](https://github.com/moq-dev/moq/pull/3515): a group's consumer reported it finished when the producer had, not when its own read cursor had, so a group retention later aborted had already been reported as ending cleanly. The container consumer now skips an evicted group. The catalog consumer had no such skip and failed with `json: old` on `catalog.json`; reported as [#3897](https://github.com/moq-dev/moq/issues/3897), closed by [#3907](https://github.com/moq-dev/moq/pull/3907), which makes a snapshot consumer discard a group it cannot finish (`Old`, `Evicted`, `Lagged`), in `moq-binary` too.

**Verification.** [T26](test-26-cross-host-fanout.md) put 450 subscriber sessions through cross-host fan-out on a build with #3515, through episodes at 3–37 % of nominal delivery for 45 s, and none exited with `Old` or any error. T8b's three-flow re-run, with a pre-fix control in the same session: 4 of 15 cells exited without either fix, 1 of 15 and 1 of 10 with #3515 alone, 0 of 10 with both. Since 0 of 10 is also the commonest outcome of an unchanged build at that rate, the weight rests on the conjunction of the closed code path, upstream's regression tests and a control that still provokes the defect.

**State:** closed. A second exit on the same track, when the publisher leaves, is in § _The liveness exit_.

### The qlog loss trigger is computed backwards — fixed in quinn and in noq, released in neither

Both QUIC stacks the lane has run on label every declared loss in their qlog by the reordering threshold, whichever rule fired. The trigger is computed as `time_sent.saturating_duration_since(now) >= loss_delay`, which subtracts the present from the send time, saturates to zero and is never true, so the `TimeThreshold` branch is dead. The line is identical in `quinn-proto` 0.11.17 and on quinn's `main`, and in the noq fork (`noq-proto` 1.3.0). It cost the campaign a published attribution that had to be withdrawn ([T28](test-28-failure-injection-matrix.md) § _Corrections_). The fix is reversing the operands. **Reported** as [quinn-rs/quinn#2895](https://github.com/quinn-rs/quinn/issues/2895) and pointed to from [n0-computer/noq#825](https://github.com/n0-computer/noq/issues/825).

**quinn: fixed on `main`** by [quinn-rs/quinn#2896](https://github.com/quinn-rs/quinn/pull/2896), with a regression test that forces one loss by each rule and reads the trigger back from the qlog. The test fails without the fix, with both losses labelled `ReorderingThreshold`, and passes with it. It is gated on the `qlog` feature, which quinn's PR CI does not enable. No quinn release carries the fix yet: `quinn-proto` 0.11.19 still carries the reversed operands, so 0.11.17 through 0.11.19 labels are still unreliable.

**noq: fixed on `main`** by [n0-computer/noq#827](https://github.com/n0-computer/noq/pull/827). It has the same fix, with the test adapted to noq's qlog factory and per-path statistics, and it fails and passes the same way. noq's CI runs it, since its tests run with all features. No noq release carries it yet: `noq-proto` 1.3.0 predates the merge, so `noq-proto` 1.2.0 and 1.3.0 labels are unreliable.

T28's attribution depends on neither, because it rests on the acknowledgement frames.

### QUIC settings for provisioned paths — proposed as [#5953](https://github.com/moq-dev/moq/issues/5953)

[T28](test-28-failure-injection-matrix.md)'s gaps to SRT trace to four QUIC defaults: a controller that yields to random loss, reorder thresholds that declare overtaken packets lost, a probe backoff that delays recovery after an outage, and the idle timeout. **Decided:** the probe timer re-arms when the peer is heard again, by default (merged as our [#6178](https://github.com/moq-dev/moq/pull/6178)); declined on random-loss and `netem`-reorder evidence, a rate-holding controller, exposed reorder thresholds and a profile. Closed. The outage evidence, with [T84](test-84-moq-cdn-relay-impairment.md)'s, names trunks as the consumer the pruned `quic-deadline` and `quic-careful-resume` quests lacked: [#8559](https://github.com/moq-dev/moq/issues/8559), open.

### The relay gives up inside a subscriber's delay — reported, fixed, regressed, fixed

Across a 117 ms path's blackouts, `moq-relay` reset a subscriber's groups `Old` at stalls of 0.6 s under `export ts --delay 2s` and 1.6–2.1 s at 5,822 ms ([T83](test-83-mixed-plane-pair.md) Part D). **Cause:** the TS export stated half its delay as the subscription's maximum, **fixed** by [#9067](https://github.com/moq-dev/moq/pull/9067). **Regressed** ([#9320](https://github.com/moq-dev/moq/issues/9320)), bisected to [#7017](https://github.com/moq-dev/moq/pull/7017), which ages an application-limited BBRv3 bandwidth estimate. **Fixed** by [#9460](https://github.com/moq-dev/moq/pull/9460), pacing by the probed maximum, verified in T83 Part D.

### The media-aware export drops a field-coded feed's pictures — reported, fixed; residue reported

Since [#8638](https://github.com/moq-dev/moq/pull/8638) `export ts` on moq-lite-06 drops every open-GOP leading picture, a fifth of the feed's, and logs a skip at every group. Bisected ([T83](test-83-mixed-plane-pair.md) Part D), reported as [#9081](https://github.com/moq-dev/moq/issues/9081), [diagnosed](https://github.com/moq-dev/moq/issues/9081#issuecomment-7043675627) by test: lite-07 and moq-transport are clean. Luke's fix, [#9378](https://github.com/moq-dev/moq/pull/9378), merged, covers video and MP2. **Residue:** tracks without frame durations (passthrough, verbatim) still log false skips on lite-06, none on lite-07 ([T21](test-21-permanence-soak.md)); reported as [#10014](https://github.com/moq-dev/moq/issues/10014). The maintainer closed it as won't-fix until lite-07 is the default, adopting [our correction](https://github.com/moq-dev/moq/issues/10014#issuecomment-7362261522).

### What a receiving site's analysers flag on the exports — reported, two fixed

`export ts` repeats PAT and PMT every 500 ms and each SI table at its TR 101 290 limit, on a frame, so the DVB analyser flags them: [#9085](https://github.com/moq-dev/moq/issues/9085). Our [#9185](https://github.com/moq-dev/moq/pull/9185), merged, has the schedule repeat the tables on the PCR grid, and SI at half its limit: on the live feed, PAT/PMT gaps peak at 138 ms (651 before), the SDT at 1,246 ms (2,116). `export ts --passthrough` writes each PCR interval in one burst, so the feed reads as VBR and an SRT sender's default socket buffer drops datagrams: [#9173](https://github.com/moq-dev/moq/issues/9173). Our [#9232](https://github.com/moq-dev/moq/pull/9232), merged, paces each in runs of seven packets: the largest 10 ms burst fell from 3.4 to 1.17 times the mean. The media-aware export still bursts, 2.53 times, so needs a pacer; [#9476](https://github.com/moq-dev/moq/issues/9476) is now quest `ts-export-pace`. It exports every track: [#9533](https://github.com/moq-dev/moq/issues/9533); [#11923](https://github.com/moq-dev/moq/pull/11923) `[unmerged]` selects, verified in [T93](test-93-selective-ts-export.md) ([reported](https://github.com/moq-dev/moq/pull/11923#issuecomment-7706840012)). All [T83](test-83-mixed-plane-pair.md) Part E.

---

## 5. Relay memory

The relay retained memory in proportion to content carried — ~27–31 MB/hour on a 9.3 Mbps channel — bounded by neither documented cache control. Reported as [#2745](https://github.com/moq-dev/moq/issues/2745) with a controlled GOP pair confirming causation: doubling the group rate doubled the slope.

**Root-caused upstream**: it is `quinn-proto` recycling one receive-stream state, with its assembler chunk heap, per stream the connection has ever accepted — **not moq state at all**. And it **plateaus** once every slot is filled, at ~100 MB above baseline per publisher connection, reached after ~10,000 ingested groups. Confirmed: baseline +108 MB against +97 MB predicted. **No released version of the QUIC library removes it**, so plan for the overhead.

[T8b](test-8b-congestion-control.md) C6 (14.006 h), offered on #2745, shows post-knee growth is **not** noise: another ~100 MB toward baseline +200.5 MB (**2.03×** the slot ceiling), slope decaying from +24.60 to +1.82 MB/h and still not flat at end. Posted as a data point ([comment `5367857020`](https://github.com/moq-dev/moq/issues/2745#issuecomment-5367857020)).

### The relay's plateau is confirmed at 24 h — and the publisher is the role that actually leaks

[T21](test-21-permanence-soak.md)'s 24 h soak shows C6's soft second term converging: relay growth past warm-up follows a **logarithm**, its quarterly slopes halving. The run reaches baseline +242.6 MB at 24 h, past C6's +200.5 MB asymptote; log extrapolation ~519 MB at a year. Posted on #2745 as a data point; the asymptote is extrapolated, from single runs on one topology.

**The same run found growth that is not the relay's:** over 24 h the relay grew 243 MB and **`moq import ts` grew 137 MB**. The publisher fits a **line** at +2.83 MB/h (~24 GB/year) — it ratchets rather than caching. For permanent primary distribution the publisher is the process never meant to restart.

**On the current QUIC stack passthrough's relay and export grow again:** 1.73–1.92× and 1.19–1.55× over 72 h, linear ([T67](test-67-import-step-restart.md) SH4; [#9539](https://github.com/moq-dev/moq/issues/9539)). Our [heap profile](https://github.com/moq-dev/moq/issues/9539#issuecomment-7189528339) puts most in the default allocator, the relay's held 0.75 MB/h in `record.rs`'s report map, which [#9579](https://github.com/moq-dev/moq/pull/9579) folds: merged, closing the issue; [verified](https://github.com/moq-dev/moq/issues/9539#issuecomment-7310629973) on media-aware; on passthrough lite-07 levels off after a day, lite-06's export still grows (T67 V2–V4).

[**#3493**](https://github.com/moq-dev/moq/issues/3493) — **closed** via [#3793](https://github.com/moq-dev/moq/pull/3793) (`5d0991b9`). On upstream `main` `9d2a4f6e`, a 24 h re-soak confirms the fix: importer slope +0.23 MB/h vs original +2.83 ([T21 § _The #3493 re-soak_](test-21-permanence-soak.md#the-3493-re-soak)). Sampled per PID over 6 h, growth is **+2.91 MB/h in `moq import ts` itself**; the issue carries fits and caveats.

---

## 5b. Authorization, entitlement and subscriber observability

The first three filings, each saying a design does not generalise, were **accepted in substance** together and planned into quests by [#3619](https://github.com/moq-dev/moq/pull/3619).

### The mTLS identity never reaches the authorization decision — fixed, with per-certificate rules

[#3603](https://github.com/moq-dev/moq/issues/3603) argued that a client certificate authenticates a peer and is then discarded, so mTLS can only express unrestricted access. The maintainer granted all three, preferring per-identity scoping to a global option. **Closed by us as fixed** on `main` at `f8215bc47` ([comment](https://github.com/moq-dev/moq/issues/3603#issuecomment-6084812116)), and measured on `204c97f4f` ([T38](test-38-entitlement-estate.md) Part 5): a certificate admits nothing on its own, its name, fingerprint and issuer reach the auth server, and a client CA beside `--auth-public` is refused at startup. Per-certificate rules ([#7921](https://github.com/moq-dev/moq/issues/7921)) **merged** as [#7953](https://github.com/moq-dev/moq/pull/7953), keyed by any certificate in its chain, re-read on edit; verified on `1a6ac473d` (T38): the matrix exact and an edit applied within 0.42 s.

### The revalidation window — closed, and folded into a rethink of the whole auth line

[#3605](https://github.com/moq-dev/moq/issues/3605) reported that `max-age=0` and an omitted `Cache-Control` silently disable revalidation permanently, and that the 2× revocation window is undocumented outside the source. Closed as completed and absorbed into [#3682](https://github.com/moq-dev/moq/pull/3682), which replaces the surface with `moq auth serve`. On the redesigned relay ([T37](test-37-entitlement-revocation.md) Part B) a cadence it cannot honour is refused at admission; a grant with no cadence is not re-checked until a push or its expiry.

### Token interoperability — [#6566](https://github.com/moq-dev/moq/issues/6566) and [#6567](https://github.com/moq-dev/moq/issues/6567) fixed, [moqx#786](https://github.com/openmoq/moqx/issues/786#issuecomment-6370364516) closed, [moqxr#83](https://github.com/openmoq/moqxr/issues/83) fixed

[T53](test-53-token-interop.md), re-checked on `main` before posting: `moq-relay` refused on draft 18 an exact-path grant draft 16 admits, undocumented; `moq` printed a MALFORMED_AUTH_TOKEN close (0x16) as `unknown code=22`; SIGHUP, documented as reload, ends moqx v0.3.6; `openmoq-publisher` exited when `moq-relay` refused PUBLISH. **State.** #6566 fixed by [#6621](https://github.com/moq-dev/moq/pull/6621) (AUTH_OK carries the grant's patterns), #6567 by [#6612](https://github.com/moq-dev/moq/pull/6612): on `66af72315` the exact grant delivers on draft 18 and `moq` prints "malformed auth token". [#884](https://github.com/openmoq/moqx/pull/884) makes moqx ignore SIGHUP: v0.3.7 logs that reload is not supported and runs on (T53); #786 closed as done for moqx's M4, with no reload. moqxr#83: the exit was `--publish-catalog`'s ([reported back](https://github.com/openmoq/moqxr/issues/83#issuecomment-6398652913); T53 § _Corrections_); the draft-16 exit is fixed by [moqxr#118](https://github.com/openmoq/moqxr/pull/118), unreleased.

### Subscriber-reported health telemetry — accepted, re-planned as solicited viewer feedback; schema and reporters merged

[#3608](https://github.com/moq-dev/moq/issues/3608) was filed **as aspirational** because no control plane in current use gives an origin this visibility. Upstream accepted it and planned it as hang tracks ([#4510](https://github.com/moq-dev/moq/pull/4510), `quest/m2/stats/`). **A publisher names one `stats` snapshot track in its catalog; a publisher that wants to hear from viewers solicits it with an `echo: { path }` section, and each viewer publishes one `.echo` broadcast under that path**, opt-in; **self-reports are never billing, authorization or route-selection input**; the relay keeps aggregated histograms only. **Contributed, [#5367](https://github.com/moq-dev/moq/pull/5367), merged**: a catalog entry names its track apart from its key, so the snapshots can key by rendition and two broadcasts' same-named tracks share one catalog; [#5406](https://github.com/moq-dev/moq/pull/5406), merged, rebinds an export when a key's track changes.

**The TS half was `quest/m2/ts-health-stats.md`**: `ts::stats`'s TR 101 290 counters, kept only at import, and per-PID liveness in both reports ([T39](test-39-cross-boundary-observability.md)). [#5360](https://github.com/moq-dev/moq/issues/5360) asked for it and MSF carriage; closed 12-25 as resolved, and 0.22's `.echo` APIs are deprecated ([#13222](https://github.com/moq-dev/moq/pull/13222)). **The maintainer [gave us](https://github.com/moq-dev/moq/pull/5643#issuecomment-6222787706) it and `stats/rust`**. On #5643, merged: [#5848](https://github.com/moq-dev/moq/pull/5848), the CLI flags and sinks; [#5849](https://github.com/moq-dev/moq/pull/5849), `mpegts` at both edges and `release` (drops, trims, gaps, margin, offset, drift). **Contributed, merged**: [#6552](https://github.com/moq-dev/moq/pull/6552), `import --echo-path`, a CLI publisher soliciting what `export --echo` reports; [#6654](https://github.com/moq-dev/moq/pull/6654), the shared model that grades either report and names its observer. **Measured** (T39 Part B, [reported](https://github.com/moq-dev/moq/issues/5360#issuecomment-6684629150)): on loopback the viewer's report names a dead audio or video stream across the relay and sends a total stall as silence; live, it held an hour. **The relay's half, [#6791](https://github.com/moq-dev/moq/pull/6791), closed unmerged**: egress `lag` histograms and `dropped` counters per broadcast, parked until moq-net exposes QUIC acknowledgments.

### Where the specification half of this belongs, and it is mostly not MSFTS

The questline settles the _mechanism_; open is where the **convention** is written. **The working group has the same mechanism in MSF**: a catalog's `publishTracks` names tracks its receiver publishes back, and draft-wilaw-moq-cmcd-event-timeline (individual, `-00`) carries CMCD v2 Event Mode reports over Event Timeline tracks named there. CMCD's keys are a player's, none for container health, and the draft allows no custom key. [wilaw/CMCD-over-MSF-event-timeline#4](https://github.com/wilaw/CMCD-over-MSF-event-timeline/issues/4) asks for container health as its own Event Timeline type beside the CMCD track (or custom keys), with [a concrete type](https://github.com/wilaw/CMCD-over-MSF-event-timeline/issues/4#issuecomment-6218256377), `ts::stats`'s fields (unanswered), and a [comment on its #3](https://github.com/wilaw/CMCD-over-MSF-event-timeline/issues/3#issuecomment-6127631320) supports reports tied to a track. Almost none of it belongs in MSFTS: subscriber health is the same for LOC, CMAF and `m2ts`. **One paragraph does belong in MSFTS:** a generic convention cannot know that transport-stream health needs TR 101 290 P1, PCR repetition and accuracy, and per-PID access-unit rate, nor that **the standard P1 set misses the failures this carriage produces** ([T24](test-24-partial-media-plane-stall.md); #3533's PSI, AC-3 and teletext continuing while video stops). Its claim: per-PID access-unit observation _beside_ the P1 counters, an Implementation Considerations note, reporting out of scope.

### BISS-CA over MoQ: the native mechanism answers access, not operator-blindness

Two vendors at IBC 2026 proposed BISS-CA on top of MoQ for conditional access. Assessed from the specifications; **nothing about scrambling is measured here** — the Gate 2 pass table records "Not exercised: nothing in the campaign scrambles" against its scrambled-packet rows. The question is whether the platform operator must be unable to _see_ the content. Admission works — eight refusing arms delivered zero payload bytes ([T36](test-36-entitlement-enforcement.md)) — and the key estate scales ([T38](test-38-entitlement-estate.md)). But the relay terminates the session and sees plaintext, so the native mechanism decides _who may subscribe_, not _who may comprehend_; the transport stream on UDP or RTP into an IRD has no MoQ protection on its final hop. BISS-CA, in-content and receiver-terminated, covers that gap.

**The decisive constraint is that BISS-CA forecloses the media-aware lane:** CISSA scrambles TS payloads, so the demuxing importer cannot produce media tracks; it requires passthrough carriage, which `moq-dev` carries byte-transparently on `main` ([T48](test-48-passthrough-export.md)). **Verdict: do not build it** unless a rights deal requires operator-blind carriage; MSFTS §10 already permits BISS-CA on transparent carriage. The paper's statement is [`control-plane.md`](../docs/control-plane.md) §7.3 and §10.

### FEC is a transport question, and the campaign's contribution to it is the comparison

Raised as an MSFTS topic; it is not one. FEC trades latency against loss below the object layer and applies to every format equally, so it belongs in the transport or QoS discussion. **MoQ sheds whole groups**, so loss granularity is a GOP while FEC and ARQ recover partial damage. Measured: impairments shed programme in group-sized units; the lane loses more picture than a 5 s outage lasted in all but one cell ([T28](test-28-failure-injection-matrix.md), [T31](test-31-congestion-capacity-ladders.md)). **FEC and the relay's latency budget compete for the same milliseconds**, and any proposal must be scored against raising `--latency-max` and against SRT ARQ at an equivalent budget (2000 ms spanning ~100 RTT at 18.6 ms RTT here is heuristic, not an SRT property).

**The matched SRT arm has been run** ([T28](test-28-failure-injection-matrix.md) § _The matched ladder_, with its conditions and qualifications; [`evidence.md`](evidence.md) §3.3): **graded on content, SRT loses less programme than the media-aware lane under every impairment shape run**: under a 5 s outage MoQ loses roughly three to four times the video SRT loses. Continuity-error counts must not rank the lanes, because the MoQ exporter re-synthesises counters, and MoQ-only ladder non-monotonicity remains _likely rather than established_ at one sample per cell. **Venue: IETF MoQ list first** (`moq@ietf.org`), opening with that table; position in `lab/discussions/fec-arq-venue.local.md`.

## 5c. The TS export's schedule and lifecycle, and import robustness

### The determinism measurement, posted to #2829

The head-to-head pair comparison was posted on [#2829](https://github.com/moq-dev/moq/issues/2829): two `moq export ts` processes of one broadcast share **4.97 %** of packets over 50,000; 94.02 % differ in continuity counter and 27.93 % in the interleave ([T13](test-13-downstream-grooming.md) § _The head-to-head_).

It accepts [#2779](https://github.com/moq-dev/moq/issues/2779)'s closure as won't-fix in [#3868](https://github.com/moq-dev/moq/pull/3868): with the counter out of scope upstream, renumbering must happen downstream, and a downstream filter is capped by the interleave — 100.00 % on single-track with the counter masked against 94.09 % on the real multi-track feed. #4001 has since fixed the interleave; the byte schedule remains ([method-notes](method-notes.md) §6).

### The byte schedule — a successor to #3334, not a reopen of it

Filed as [**#3925**](https://github.com/moq-dev/moq/issues/3925): conformant egress, a deterministic 1+1 pair and [#3923](https://github.com/moq-dev/moq/issues/3923)'s sink all wait on it. It is not a regression: [#3334](https://github.com/moq-dev/moq/issues/3334) and [#3351](https://github.com/moq-dev/moq/pull/3351) fixed adjacency ([T19](test-19-pcr-grid-verification.md) meas. 9–10). What #3925 reports is the **next property #3351 does not grade: not-adjacent is not evenly spaced.** On `53f8aa99d`, PCR values are exact at 25.00 ms and the aggregate rate within 0.21 %, while the bytes between consecutive PCRs run 188 B to 870,628 B; only **3.3 %** of intervals carry a rate within 1 % of nominal ([T13](test-13-downstream-grooming.md) § _The residual measured_).

**The grader is [#4493](https://github.com/moq-dev/moq/pull/4493)**, merged as `18d7c2530`: `pcr-schedule` in `test/ts/pcr-timing.py` grades the bytes between consecutive PCRs on one PID against `--mux-rate`, within 1 % or one packet. On upstream `main` `9d2a4f6e9` it reproduced T13's residual on the real news cut, 3.09 % of intervals within tolerance, while the source clip graded 100 %.

**Closed:** [#3925](https://github.com/moq-dev/moq/issues/3925), by us, as answered by #4645's PCR grid: on `f8215bc47` over 35 min every PCR checked is within ±481 ns of its byte position ([comment](https://github.com/moq-dev/moq/issues/3925#issuecomment-6084812727)). Still ours: a burst fixture for the recipe gate; unpadded export start; and `pcr-value-interval` pooling across PIDs.

### The byte schedule itself — contributed as [#4579](https://github.com/moq-dev/moq/pull/4579), overtaken by the maintainer's fixed-delay export

**Report.** #3925's defect: with a mux rate, the export padded to the right average but heaped each keyframe between two PCRs, so a receiver clocking off arrival could not lock.

**Contributed.** The byte-schedule quest: closed spans queue in a backlog, and every 25 ms slot emits its PCR, media up to the rate, then nulls, so a PCR's value follows its byte position. Verified on the loopback harness against `main` `6f1a9e33`, on a 60 s cut of the reference clip at 11 Mb/s: PCR intervals within ±1 % rose from **3.27 %** to **75.3 %** (**99.1 %** with `--max-age 1s`), at 500–706 ms of added delay.

**State.** Closed by its author for [#4645](https://github.com/moq-dev/moq/pull/4645), merged, which paces a constant-rate schedule against a fixed `--delay` instead; #4579's closing comment keeps these figures as the before-state.

### The export's release, paced on its PCR — reported as [#9476](https://github.com/moq-dev/moq/issues/9476), fixed by the maintainer as [#10829](https://github.com/moq-dev/moq/pull/10829)

**Report.** The export wrote each frame as early as the receiver admitted, so a sender taking it as written put its writes on the wire: 18.7–31.3 Mb/s over 100 ms windows, a 2.53× largest 10 ms burst and a 26.6 ms largest gap, against 25.7–26.3 Mb/s, 1.21× and 3.1 ms through our pacer.

**Fixed.** #10829 releases the rebuilt multiplex in runs of up to seven packets on its PCR clock, keeps PCRs through holes in media, and documents `--mux-rate 0` as unpadded. Verified on `main` `0eb158eed` ([T89](test-89-export-paced-at-site.md) Part A): 24.3–25.9 Mb/s over 100 ms padded.

**State.** Closed; released in `moq` 0.22.5, with #10873 and #10883. Site readings [reported](https://github.com/moq-dev/moq/pull/10829#issuecomment-7488477635), T89 Part B: padded, gaps no larger than groomed; an undated PCR drift alarm keeps the groomer.

### T-STD conformance of the TS export — taken up upstream, and merged as the fixed-delay export, which carries every track of a broadcast clip with its clock in tolerance

**Report.** [T44](test-44-tstd-grading.md) found the lane's P1/P2-conformant wire fails 13818-1 T-STD on its packet order, and [T45](test-45-live-tstd-remux.md) that a live re-multiplexer repairs it. With the MSFTS co-author's review, the maintainer took a TS export as a remux with a fixed delay (`quest/m1/tstd/`, [#4637](https://github.com/moq-dev/moq/pull/4637)), built as [#4645](https://github.com/moq-dev/moq/pull/4645), each head graded by [T47](test-47-fixed-delay-export.md).

**Contributed.** Four defects in upstream's T-STD check, two of which fail clean streams, [reported on #4640](https://github.com/moq-dev/moq/pull/4640#issuecomment-5938368125) and fixed before the merge, after which it and [`ts-tstd.py`](scripts/ts-tstd.py) agree on all 35 files ([T46](test-46-tstd-check-cross-validation.md)). The anchor on the track sent latest, without which most joins dropped every audio and teletext frame, cherry-picked with authorship. Mocked-time tests that found why a 1+1 pair diverged (per-receiver slot fractions, no tie-break on equal decode times). The passthrough import, [#5003](https://github.com/moq-dev/moq/pull/5003), merged under the maintainer's rule that a flagged forward jump carries behind a break marker. The system-buffer check `tstd/psi-runs`, [#5606](https://github.com/moq-dev/moq/pull/5606), merged: eight aligned video PIDs' tune-in tables peaked at 2,767 B in Bsys's 1,536, and every arm passes after it.

**Verified** on the merged export (T47, loopback and across hosts, 0 % and 1 % loss): every track on every join tried, and a co-started 1+1 pair byte-identical through the pacer ([T13](test-13-downstream-grooming.md#on-4645s-pcr-grid-the-deterministic-mode-runs-and-a-co-started-pair-merges-at-the-byte)). The passthrough export merged as [#5349](https://github.com/moq-dev/moq/pull/5349) ([T48](test-48-passthrough-export.md)).

**Fixed and verified:** TDT/TOT placement, asked as [#7743](https://github.com/moq-dev/moq/issues/7743) and closed by [#7779](https://github.com/moq-dev/moq/pull/7779), merged: a late leg that differed at each revision is byte-identical from 2.9 s after it joins ([T12](test-12-dual-path-handoff.md) § _Arm D_). **Open:** release-clock statistics that count neither a skipped group nor an absent track; and the join-dependent latency at 500 ms ([T47](test-47-fixed-delay-export.md) conclusion 20, [reported on #4645](https://github.com/moq-dev/moq/pull/4645#issuecomment-6083705934)).

### A UDP sink for `export ts` — declined; RTP legs for ST 2022-7, [#6304](https://github.com/moq-dev/moq/pull/6304), closed with `--sync`

**Report.** [#1839](https://github.com/moq-dev/moq/issues/1839) (an egress layer) and [#3923](https://github.com/moq-dev/moq/issues/3923) (a `--udp` sink) were closed not planned: `tsp` does the socket work. RTP for a 2022-7 pair was the exception argued: a per-process packetizer numbers the datagrams it sent, so a late join or a restart shifts one leg's numbers.

**Contributed.** `export ts --sync --rtp udp://HOST:PORT`: RFC 2250 datagrams on the slot grid, numbered by timeline position, withholding any the leg cannot vouch for. Legs joined apart or losing complementary groups sent byte-identical datagrams; four tests fail without the withholding.

**State.** Closed unmerged: [#6554](https://github.com/moq-dev/moq/pull/6554) removed `--sync`, which the legs need. Raised again as passthrough-only RTP for the site's 2022-7 trial ([T88](test-88-unaided-receiver-install.md)), [#10120](https://github.com/moq-dev/moq/issues/10120); merged as [#10606](https://github.com/moq-dev/moq/pull/10606): `export ts --passthrough --rtp` at `--rtp-rate` under `--ssrc`, numbered from the PCR and the wall clock. Unit-tested only; the pair across independent chains is [T90](test-90-export-rtp-pair.md)'s.

### Four closed as completed by a planning document that changed no code

[#3987](https://github.com/moq-dev/moq/pull/3987), quest files only, closed [#3798](https://github.com/moq-dev/moq/issues/3798), [#3925](https://github.com/moq-dev/moq/issues/3925), [#3926](https://github.com/moq-dev/moq/issues/3926) and [#3731](https://github.com/moq-dev/moq/issues/3731); each defect was intact on `ffa5b81b`. #3731 reopened (below, §7). Method rule: [`method-notes.md`](method-notes.md) § _A closed issue is a claim about a tracker, not about a binary_.

### #2829 and #3948, closed by #4001 — real code, and verified

[#2829](https://github.com/moq-dev/moq/issues/2829) and [#3948](https://github.com/moq-dev/moq/issues/3948) closed via [#4001](https://github.com/moq-dev/moq/pull/4001) (`66440a6c`), which changes the exporter: the earliest pending frame waits, bounded by `max_age`, until every other track has shown it cannot precede it, and unchanged SI repeats are floored on the media-time grid. Verified against `84b34f54`, two replicates each, raw exporter output ([T12](test-12-dual-path-handoff.md) § _After the media-time interleave_): #2829 fixed, every cross-PID adjacent pair in order where 98.3–98.9 % were; #3948 fixed for the repeats, SDT and NIT on the grid in 67–96 % of emissions against none, the late leg adding one or two of each table.

Residue outside both issues: TDT/TOT off-grid, one or two PCR-only packets per 40 s between legs, and CC per process ([#2779](https://github.com/moq-dev/moq/issues/2779), abandoned).

**#4001 cost a subscriber most of its delivery under random loss**: 0.49–0.67 Mb/s at 10 % against its parent's 10.40 ([T8b](test-8b-congestion-control.md) § _C7_). Reported as [#4613](https://github.com/moq-dev/moq/issues/4613), fixed by our [#4618](https://github.com/moq-dev/moq/pull/4618), merged: each skip under loss renewed the hold's full `max_age`. The fix ends the exporter's stall, but the merged build carries 8.0 % and 2.6 % of the video at 10 % loss, so #4613's loss remains ([corrected on #4613](https://github.com/moq-dev/moq/issues/4613#issuecomment-6131858696)).

### The video DTS reserve froze at the PMT — contributed as [#4500](https://github.com/moq-dev/moq/pull/4500), merged and verified on `main`

**Report.** `export ts` sized each video rendition's decode-clock reserve from catalog `jitter` only until the PMT, and without it held a 16-tick fallback for the whole run, so B-frames decoded after presentation and two legs could run different DTS and PCR values.

**Contributed.** After the PMT the reserve follows `jitter` and `framerate`, or the SPS reorder depth, grow-only to 2 s. Before, on an x264 B-pyramid source over FLV, both legs stayed on 16 ticks and 347 of 672 frames decoded after their PTS; after, both settled at 10,802 ticks within the first group and the joiner matched the runner.

**Verified** on `main` after the merge on [T10](test-10-mpts-multiservice.md)'s 25i programmes: 4 late frames of 2,063, in the first group, and none of 1,468 on programme 2. **Open:** x264 or FLV paths without a published `framerate` leave a late joiner differing until the deepest reordering is muxed; the FLV export's reserve is unchanged.

### The liveness exit, implemented — contributed as [#4504](https://github.com/moq-dev/moq/pull/4504), merged and verified on `main`

**Report.** [#3926](https://github.com/moq-dev/moq/issues/3926) asked for a clean `export ts` exit on "publisher gone", distinct from an error. **Contributed:** `export ts --linger <duration>`: any end of the broadcast waits for its path to return; the resume keeps the PIDs, flags the PCR discontinuity and re-sends PAT and PMT; the exit code is 0 for a clean end and 1 for a drop. **Verified** on `main`: it carries the exporter across a clean end, a `SIGKILL` and a relay restart, which closed #3926 ([T13](test-13-downstream-grooming.md) § _Liveness_).

**Follow-ups:**

| Item | Defect | State |
| --- | --- | --- |
| [#4767](https://github.com/moq-dev/moq/issues/4767) | a resume flagged the discontinuity up to four times | closed against [#4845](https://github.com/moq-dev/moq/pull/4845); `main` flags each resume once since #4645 |
| [#4945](https://github.com/moq-dev/moq/issues/4945) | after [#4741](https://github.com/moq-dev/moq/pull/4741), the relay handed a replacement publisher the killed session's subscriptions before it published | split into [#4942](https://github.com/moq-dev/moq/pull/4942)'s publisher epochs and [#4915](https://github.com/moq-dev/moq/pull/4915); verified with both merged |
| [#5052](https://github.com/moq-dev/moq/issues/5052) | a re-request onto a live route died on its first late video unit | fixed by our [#5109](https://github.com/moq-dev/moq/pull/5109) and, for epochless tracks, by `broadcast-epoch/no-stitch` ([#5108](https://github.com/moq-dev/moq/pull/5108), [#5137](https://github.com/moq-dev/moq/pull/5137), [#5147](https://github.com/moq-dev/moq/pull/5147)); verified in [T47](test-47-fixed-delay-export.md) |
| [#6802](https://github.com/moq-dev/moq/issues/6802) | under `--follow`, a hard kill's eviction ended an export on a missed decode deadline ([T56](test-56-media-aware-failover.md)) | fixed by [#6873](https://github.com/moq-dev/moq/pull/6873); verified |
| [#6877](https://github.com/moq-dev/moq/issues/6877) | a standby's arrival pre-empts the serving leg; a switch empties the follower's delay ([T56](test-56-media-aware-failover.md), [T58](test-58-receiver-select.md)) | standby ask declined; delay kept since [#6919](https://github.com/moq-dev/moq/pull/6919), returning to `--delay` in [#7049](https://github.com/moq-dev/moq/pull/7049); verified |
| [#4947](https://github.com/moq-dev/moq/pull/4947), ours | a failed export lingered as though its broadcast had ended | merged (`1ec21ac23`): it lingers only if the broadcast closes within 1 s; verified |
| [#8383](https://github.com/moq-dev/moq/issues/8383) | a padded export writes every slot a blocked stdout missed at once, and under a slow reader cannot shed ([T82](test-82-slow-unresponsive-subscribers.md)) | closed: [#8449](https://github.com/moq-dev/moq/pull/8449), merged, sheds past half the delay, flagged; its slow-reader yield [#8557](https://github.com/moq-dev/moq/issues/8557) closed as intended |
| [#8384](https://github.com/moq-dev/moq/issues/8384) | on `moq-lite-06`, after the subscriber's own reconnect, `--follow` takes the unchanged publisher for a replacement and exits ([T82](test-82-slow-unresponsive-subscribers.md)) | closed as intended, the wire carrying no publisher instance; on `moq-lite-07` `--follow` holds (T82 Part F) |
| [#5328](https://github.com/moq-dev/moq/pull/5328#issuecomment-6123559371)'s same-instance resume | measured for its quest | closed with [#5545](https://github.com/moq-dev/moq/pull/5545)'s tests; verified |

[#5347](https://github.com/moq-dev/moq/issues/5347), a dropped route read as a refusal under `--stitch`, was closed by [#5729](https://github.com/moq-dev/moq/pull/5729); not re-run. **Open:** the fMP4 and MKV exporters have no linger.

### A PMT longer than one packet ended the export — reported as [#5110](https://github.com/moq-dev/moq/issues/5110), fixed by [#5220](https://github.com/moq-dev/moq/pull/5220)

`mpeg2ts` serialised the rebuilt PMT into one packet, so a playout recording with eleven AC-3 services (a 391-byte section over three packets) was imported whole and exported not at all on `f8215bc47` ([T45](test-45-live-tstd-remux.md)). #5220 writes it whole ([reported on the PR](https://github.com/moq-dev/moq/pull/5220#issuecomment-6114047794)), verified on `main` at `90500867d` on the same recording. **Closed.**

### Video overran its transport buffer where the multiplex outran its Rx — reported as [#5142](https://github.com/moq-dev/moq/issues/5142), fixed by [#5207](https://github.com/moq-dev/moq/pull/5207) and [#5306](https://github.com/moq-dev/moq/pull/5306)

`Slot::layout` spaced each PID by its own count, so PIDs with equal counts coincided and video ran back to back between them: a unit test of one full slot of a 25 Mb/s broadcast peaked video TB at 1,067 B on `f8215bc47`, against 459 B for the same packets in smooth weighted round-robin ([T45](test-45-live-tstd-remux.md)). #5207 interleaves each slot, with our test as the regression; the residue at the slot's edges, program tables written twice ahead of a capped video lane, was [reported on #5304](https://github.com/moq-dev/moq/pull/5304#issuecomment-6125008012) and removed by #5306's planner. On `main` with #5306 (`0d9e9ff78`) the 110 s cut overruns neither video nor system TB. **Closed.**

### A loop wrap moved audio against video — contributed as [#4513](https://github.com/moq-dev/moq/pull/4513), closed in favour of [#4543](https://github.com/moq-dev/moq/pull/4543)

**Report.** #3997 let each elementary stream grow its own shift at each unflagged wrap, so audio drifted against video every pass: on the pre-flip `main` (`6a016409`) `import srt` moved AC-3 448 → 984 ms and MP2 beyond ±1 s over three passes of a looped cut. #4513 kept one shift per importer, bounded by the PCR, and held both at 0.000 ms.

**State.** Closed unmerged for [#4543](https://github.com/moq-dev/moq/pull/4543), which publishes verbatim timestamps and ended the import on any rewind; a co-started 1+1 pair's identity across a republish ([#5101](https://github.com/moq-dev/moq/issues/5101)) is not a goal. An unflagged encoder switch, which ended both legs at once ([#7102](https://github.com/moq-dev/moq/issues/7102); [T34](test-34-real-encoder-severity.md), reproduced by [T64](test-64-synthetic-encoder-switch.md)), now restarts the import under a fresh epoch ([#7144](https://github.com/moq-dev/moq/pull/7144)) and re-acquires the export's clock ([#7165](https://github.com/moq-dev/moq/pull/7165)), both merged; its cost on `main` is [T67](test-67-import-step-restart.md)'s. The GOP it cost a short-GOP feed while the new instance awaited its catalog ([#7744](https://github.com/moq-dev/moq/issues/7744)) went with an announcement once every stream's config is known ([#7780](https://github.com/moq-dev/moq/pull/7780), merged).

### One malformed packet ends a TS ingest — reported as [#4581](https://github.com/moq-dev/moq/issues/4581), fixed by [#4733](https://github.com/moq-dev/moq/pull/4733), merged

**Report.** `import ts` and the SRT gateway ended the whole ingest on the first unparseable packet (a zeroed PES header, a set `forbidden_zero_bit`: exit 1), while TEI-flagged damage and continuity gaps carried on. The SRT parse storms beside it were `srt-live-transmit` zero-padding short reads ([srt#3388](https://github.com/Haivision/srt/issues/3388), fixed by [#3389](https://github.com/Haivision/srt/pull/3389); [method-notes](method-notes.md#2-instruments-and-reading-what-they-tell-you)).

**Fixed** by [#4733](https://github.com/moq-dev/moq/pull/4733), merged: it refuses a damaged PES, adaptation field or access unit whole and resumes video at the next keyframe. Every damaged arm runs the full window with one `dropped a damaged TS unit` line, against exit 1 before. The price is a GOP per break where the base lost a frame: twenty aligned 7-packet drops leave 2,114 of 2,492 frames, against 2,471. **State:** #4581 closed. **Open:** the loopback SRT loss rate (to 6 % at 10 Mb/s) is unexplained.

### A full-rate live feed stops the export — reported as [#5362](https://github.com/moq-dev/moq/issues/5362), fixed by [#5363](https://github.com/moq-dev/moq/pull/5363) and [#5516](https://github.com/moq-dev/moq/pull/5516)

**Report.** [T45](test-45-live-tstd-remux.md)'s live-feed arm: a hardware encoder's 25 Mb/s CBR multiplex with no nulls stopped the export within 10 s on AC-3 PES that begin mid-frame, and behind that a video cap sat 2.9 % below the level's leak.

**Contributed.** #5363 carries an unfinished AC-3 frame into the next PES: all 926 frames before the video limit are then the source's, PTS exact. #5516 builds both quests the issue became, and runs 280 s at the source's rate, passing T45's criteria. **State.** Both merged, reworked and extended by the maintainer; #5362 closed, both its questions answered yes. `main` passes on the capture, with [#5553](https://github.com/moq-dev/moq/pull/5553)'s send-ahead too (T45).

### A source behind its own timeline — reported as [#9787](https://github.com/moq-dev/moq/issues/9787)

A passthrough export whose source falls `--delay` behind its PCR timeline drops every later object without exiting; a young one fails on a 1 s lag ([`xc-input-pause.sh`](scripts/xc-input-pause.sh), loopback, `ed3a2697c4`). **State:** fixed by [#10012](https://github.com/moq-dev/moq/pull/10012) (quest `m3/jitter-lag-step`), merged after the maintainer's takeover: 1 and 2.5 s pauses at 7.5 and 120 s keep the clip after them byte-identical. **Open:** a hold straddling a backlog's growth then drain reads as a pause, and the drain then as drift ([#11116](https://github.com/moq-dev/moq/issues/11116)).

### A track refused for lag is dropped for the export's life — reported as [#10045](https://github.com/moq-dev/moq/issues/10045)

Host memory exhaustion stalled the hand-off's media-aware export, and the relay closed its teletext subscription as lagged. Since [#9135](https://github.com/moq-dev/moq/pull/9135) a refused track ends for good while another reads: PID 131 stayed announced and empty for 44 min, until restart ([T83](test-83-mixed-plane-pair.md) Part E; `7c05013e`, unchanged on `94d8aee7`). Asked: rejoin at the newest group, or drop the PID. **State:** closed as planned: quest `m3/ts-export-bugs/blackout-and-pmt-withdrawal` drops the dead PID; it holds #9579 removed the lag refusal.

### Keyframe parameter sets ahead of the AUD — reported as [#5951](https://github.com/moq-dev/moq/issues/5951)

[T11](test-11-interop.md): `export ts` and the elementary exporters write a keyframe's SPS and PPS before its access unit delimiter, which H.264 and HEVC put first. **Fixed by [#6001](https://github.com/moq-dev/moq/pull/6001), merged**; at `f13283b30` a keyframe through the CDN relay has its source's NAL order (T11).

### A PMT revision kept stale track names — contributed as [#6208](https://github.com/moq-dev/moq/pull/6208) (import), [#6289](https://github.com/moq-dev/moq/pull/6289) (export) and [#6689](https://github.com/moq-dev/moq/pull/6689) (PAT)

**Report.** Upstream's fidelity audit (quest `ts-reliability/pmt-lifecycle`): a PMT that retypes, re-describes or drops a stream left its track and catalog entry in place, and program descriptors and identity were read once.

**Contributed.** The import half: a changed or dropped listing ends its track and catalog entry, a changed stream reopens under a new name, `programDescriptors` follows the PMT, an identity change refuses; so do a PID listed twice and 65,536 stream revisions. The export half revises the PMT at the next version, dropping a PID after its tail. The PAT half's import follows a moved PMT and unannounces a dropped program; a restored one is a new epoch.

**State.** All three merged. [T33](test-33-gate2-preparation.md)'s P2-o verifies the export half on real coded video. A running export follows a moved PMT since upstream's [#7182](https://github.com/moq-dev/moq/pull/7182), merged.

---

## 6. Interoperability

### The announce convention — reported as a hazard, not a bug, and fixed

`moq-dev`'s publisher withheld its namespace announcement until a peer asked for it, and only `moq-dev`'s own relay asked, so against any other relay it negotiated and then sent no control message. Proactive announce is a MAY in the drafts, so it was reported as interop hazard [#2730](https://github.com/moq-dev/moq/issues/2730), not as a protocol violation. **Fixed:** at `main` the publisher announces on connect, and `moq-dev`'s TS crosses seven of nine third-party relays intact from the join ([T11](test-11-interop.md) § _Results at `main`_).

### The empty namespace prefix — a specification inconsistency, converged

The subscriber opens discovery on an _empty_ namespace prefix, which moxygen rejected. [moq-wg/moq-transport#1457](https://github.com/moq-wg/moq-transport/issues/1457) closed in favour of the empty tuple, and at `main` every relay that sets up a session accepts it (T11).

### A media-level interop profile — contributed

The community interop matrix is control-plane only, so `setup-only` can report green where no media byte flows. [englishm/moq-interop-runner#32](https://github.com/englishm/moq-interop-runner/issues/32) argues that media-level validation needs no decoding: **pick a fixture that checks itself.** Every MPEG-TS PID carries a 4-bit continuity counter, so loss, duplication and reordering show in the received bytes, and the checker shows its sensitivity to all three.

It also suggested a zero-field namespace subscription test (data for moq-wg#1457) and recording the negotiated transport beside the draft. **State:** another contributor took it up as a `media` area (CMSF first); [our reply](https://github.com/englishm/moq-interop-runner/issues/32#issuecomment-6218255528) keeps T-STD out of pass/fail. **The MPEG-TS half is merged ([englishm/moq-interop-runner#159](https://github.com/englishm/moq-interop-runner/pull/159), `1381bc154`):** a build-time fixture, a TSDuck-backed oracle with 32 sensitivity tests, the cases `ts-carriage-integrity` and `ts-late-subscriber`, and a `moq-net` client in `moq-dev`'s passthrough layout passing both on 19 of 41 cells. The nightly awaits that client's image (`build-images.yml`).

### A flag-alias regression — reported, fixed, verified, closed

Dial-side flags renamed on the development branch warned and then did not take effect: the alias parsed and was never propagated ([#2913](https://github.com/moq-dev/moq/issues/2913), found by a merge-base control, [method-notes](method-notes.md) §1). **Fixed, verified here, and closed:** client and relay reject renamed settings outright and print the mapping, as the report argued, since the silent failure left GSO on with nothing logged.

### Corroboration from an independent stack

`moqxr` [PR #21](https://github.com/mondain/moqxr/pull/21) reports the same preannounce split from the publisher side, resolved by a default-off opt-in, and the idle timeout we measured: a publisher with no subscriber dies at about 32 s.

### OpenMOQ's MSFTS publisher through `moq-relay` — reported as [openmoq/moqxr#57](https://github.com/openmoq/moqxr/issues/57)

[T11b](test-11-interop.md#t11b--openmoqs-msfts-publisher-through-a-moq-dev-relay): the headless MSFTS example in `moqxr` 0.4.4 sent only object 0 (each object closed its subgroup with a FIN; one-line fix given), never released a cancelled draft-18 subscription, kept one group for the stream's life, which the relay's caps end at about 27 s, and failed drafts 14–17 on SUBSCRIBE_NAMESPACE. With the fix, draft 18 is byte-exact. **Closed by us** for its successor, `moq2ts`, below.

### `moq2ts`'s paced publisher and its final group — reported as [openmoq/moq2ts#8](https://github.com/openmoq/moq2ts/issues/8)

[T11d](test-11-interop.md#t11d--moq2ts-headless-publisher-and-receiver-criteria-fixed-before-the-first-run): `moq2ts-cli --paced` sent a segment per fragment duration, not at the source's rate, and its receiver got the final group twice. Verified fixed: pacing follows the PCR (`4717ce3`), and [openmoq/moq5#54](https://github.com/openmoq/moq5/pull/54) (`a734a91`) ends the repeat. **Closed.**

### A multiplex program that fails to open stops every program — reported as [openmoq/moq2ts#62](https://github.com/openmoq/moq2ts/issues/62)

From the [cross-check](cross-check.md) of `moq-dev`'s [#8828](https://github.com/moq-dev/moq/pull/8828), by code: at start-up `moq2ts` failed the pipeline when any program failed to open (`MptsPipeline.cpp`, `5e7b72e`). **Fixed** by [#63](https://github.com/openmoq/moq2ts/pull/63) and [#64](https://github.com/openmoq/moq2ts/pull/64); verified ([T86](test-86-moq2ts-evaluation.md#p2-v--multi-programme-streams) P2-v).

### A `moq2ts` publisher restart through `moq-relay` — reported as [openmoq/moqxr#156](https://github.com/openmoq/moqxr/issues/156), [openmoq/moq2ts#70](https://github.com/openmoq/moq2ts/issues/70) and [#73](https://github.com/openmoq/moq2ts/issues/73)

[T86](test-86-moq2ts-evaluation.md#p2-t--restarts-and-loop-wraps) P2-t: `moqxr` closes its session after refusing the PUBLISH_NAMESPACE `moq-relay` sends unasked, so publishers on one relay end each other's sessions (#156). `moq2ts-receiver` never answers one (#70); both are defects against the draft. After PUBLISH_DONE the receiver waits moq5's default 30 s, losing 42.7 s against `moq-dev`'s 14 s (#73). **Fixed and verified** ([T86](test-86-moq2ts-evaluation.md#re-check-of-the-first-and-third-findings-fixes)): #156 by [openmoq/moqxr#157](https://github.com/openmoq/moqxr/pull/157); #70 by [openmoq/moq5#71](https://github.com/openmoq/moq5/pull/71). #73 closed by [openmoq/moq2ts#80](https://github.com/openmoq/moq2ts/pull/80), a 2 s wait: 13.4 s on OpenMOQ's run, not re-run by us; WebTransport still waits 30 s (#81).

### T86's kit and test arms — offered as [openmoq/moq2ts#74](https://github.com/openmoq/moq2ts/issues/74), [moq-dev/moq#9315](https://github.com/moq-dev/moq/issues/9315) and [englishm/moq-interop-runner#206](https://github.com/englishm/moq-interop-runner/pull/206)

[`kits/t86/`](kits/t86/README.md) reruns T86 from synthetic inputs. On arm A, OpenMOQ's cells pass but `t`'s publisher restart (#73) and `v`'s start-up ([openmoq/moq2ts#77](https://github.com/openmoq/moq2ts/issues/77)); [asked](https://github.com/openmoq/moq2ts/issues/74#issuecomment-7139063128), they [agreed](https://github.com/openmoq/moq2ts/issues/74#issuecomment-7140750039) to register `moq2ts` for #209's scenarios; their image passes all five, and [we answered](https://github.com/openmoq/moq2ts/issues/74#issuecomment-7217665669) its restart questions. Of #9315's three arms, [#9392](https://github.com/moq-dev/moq/pull/9392) (an unflagged splice) and [#9394](https://github.com/moq-dev/moq/pull/9394) (a late join to one program) merged; [#9395](https://github.com/moq-dev/moq/pull/9395) gave way to [#9385](https://github.com/moq-dev/moq/pull/9385); #206's three runner scenarios merged as proposals; [#209](https://github.com/englishm/moq-interop-runner/pull/209) makes them executable, open.

### moq5's relay and a late subscriber — reported as [openmoq/moq5#51](https://github.com/openmoq/moq5/issues/51)

[T11c](test-11-interop.md#t11c--moq5-against-moq-dev-both-ways-criteria-fixed-before-the-first-run) direction 1: a passthrough import's catalog, published once before `moq5-relay` subscribed upstream, never reached a late `moq export ts`, on drafts 16, 18 and 22. **Closed by the maintainer**: draft 22's fill is fixed on moq5 `main`, and on 16 and 18 the repro needed `export ts --passthrough`; with it all three drafts pass (T11 § _Corrections_).

### imquic's relay and a group's final object — reported as [meetecho/imquic#44](https://github.com/meetecho/imquic/issues/44)

[T11](test-11-interop.md): through imquic's relay on draft 22, `moq-dev`'s subscriber lacked a group's final object at the same ten of nineteen boundaries each run. The relay sent each on a second stream of its subgroup, which that subscriber drops: imquic's parser marks every object of the chunk carrying a stream's FIN as its end. **Fixed and closed**; verified on loopback and [on the public relay](https://github.com/meetecho/imquic/issues/44#issuecomment-6686805894): every final object delivered.

### No common version, no cause logged — reported as [#8451](https://github.com/moq-dev/moq/issues/8451)

A relay limited to `moq-lite-07-wip` and a client on its defaults (`cd560bde5e`): the client retries forever, logging only its backoff, and the relay only `failed to read capsule e=UnexpectedEnd`. The [cross-check](cross-check.md) found it as `moq2ts`'s #45. **Fixed by [#8478](https://github.com/moq-dev/moq/pull/8478), merged, and verified at `f190d90b34`**: a first dial fails at once, both sides logging the versions.

### A late joiner gets no catalog through a draft-18 relay — reported as [#8465](https://github.com/moq-dev/moq/issues/8465)

Since #7729 the catalog carries `MAX_CACHE_DURATION` 0, which draft 18 applies to the newest object too, and the subscriber fetches none: on moqx v0.3.7 every joiner after the first failed, on loopback and both CDN nodes, where `moq-relay` served them. **Merged: [#8474](https://github.com/moq-dev/moq/pull/8474) stops sending the max age; verified through moqx v0.3.7 and v0.3.8 ([T52](test-52-cdn-relay-fanout.md)).**

### A refused TRACK_STATUS fails the subscription — reported as [#5954](https://github.com/moq-dev/moq/issues/5954)

[T11](test-11-interop.md)'s CDN-hosted moqx relay refuses TRACK_STATUS with an undefined code, and `moq-net` falls back to SUBSCRIBE only on NOT_SUPPORTED, so the export exits. **Fixed by [#5991](https://github.com/moq-dev/moq/pull/5991), merged**: a subscribing reader registers before its demand is visible, so it sends SUBSCRIBE; only fetch- and query-only demand still uses TRACK_STATUS.

### A CDN-hosted moqx relay at a join — reported on [openmoq/moqx#795](https://github.com/openmoq/moqx/issues/795#issuecomment-6289975173) and as [#842](https://github.com/openmoq/moqx/issues/842)

[T11](test-11-interop.md): an unforwarded joining FETCH loses the head of the group in progress, the SI track's object included. **Answered:** fixed in v0.3.7 ([#849](https://github.com/openmoq/moqx/pull/849), [#850](https://github.com/openmoq/moqx/pull/850)). TRACK_STATUS's undefined code (#842) reads as INTERNAL_ERROR, which the specification allows ([#843](https://github.com/openmoq/moqx/issues/843), closed). Our STOP_SENDING ended the subscription: [#817](https://github.com/openmoq/moqx/issues/817), fixed in moxygen; not re-tested. **Verified:** v0.3.7, with [#899](https://github.com/openmoq/moqx/pull/899) for [#883](https://github.com/openmoq/moqx/issues/883)'s shared I/O thread, refuses no opener on loopback or either node, where draft 18 had refused one an unforwarded FETCH and lost a once-published catalog ([T52](test-52-cdn-relay-fanout.md)). The snapshot's 64-bit Hop ID ([moq#6545](https://github.com/moq-dev/moq/issues/6545)): fixed by [#6614](https://github.com/moq-dev/moq/pull/6614).

---

## 6b. FFmpeg: an HLS client that asks for HTTP/3 and carries the media over HTTP/1.1

Building [T20](test-20-segmented-http3.md)'s HTTP/3 path surfaced a defect that invalidates naive HLS-over-HTTP/3 measurements with FFmpeg.

**The defect.** FFmpeg's HLS demuxer builds child URL options with `ffio_copy_url_options()`, whitelisting names from the parent — including `prefer_libcurl` but not `http_version`, `tls_verify` or `ca_file` (`libavformat/libcurl.c`). Segments therefore fetch by libcurl at libcurl's default HTTP version. With `-prefer_libcurl 1 -http_version 3only`, the playlist negotiates HTTP/3 while segment connections offer `http/1.1`; origin logs show `proto=HTTP/3.0 alpn=h3` on the playlist and `ALPN: server accepted http/1.1` on media. Nothing in the client reports the split. Missing TLS options surface the bug on self-signed origins (`Error when loading first segment`); publicly trusted origins succeed over TCP quietly.

**The fix** (local to this campaign's build, documented in T20) adds `http_version`, `tls_verify` and `ca_file` to that whitelist. **Verification:** against an nginx vhost with no TCP listener, a 60 s HLS run logs 54 of 54 requests as `HTTP/3.0 alpn=h3` and the capture holds 109,657 UDP datagrams and zero TCP; media md5 matches the HTTP/1.1 arm (`7f3402ea…`).

**Status:** [FFmpeg #24752](https://code.ffmpeg.org/FFmpeg/FFmpeg/issues/24752); whitelist unchanged on master `45f3fecca` by reading; open PR [#24565](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/24565) fixes a related whitelist gap for `local_addr`.

## 6c. TSDuck: an HLS packager whose playlist overstates its segments

**The report** ([tsduck/tsduck#1752](https://github.com/tsduck/tsduck/issues/1752)), from [T65](test-65-ird-hls-profile.md): with `--intra-close`, `--max-extra-duration` never forces a close, so a stream without an I-frame becomes one segment; `EXTINF` exceeds `TARGETDURATION`, an RFC 8216 MUST; and `EXT-X-INDEPENDENT-SEGMENTS` is written unconditionally. **Verification:** on 3.45-4798, a public FFmpeg reproducer gives one 29.64 s segment, segments of 2.56–2.63 s under a target of 2, and validator errors -50061 and 535038. **State:** [tsduck#1773](https://github.com/tsduck/tsduck/pull/1773) and [tsduck-test#62](https://github.com/tsduck/tsduck-test/pull/62) merged, fixing the first and third; for the second the playlist declares the target plus `--max-extra-duration` plus 1 s, raised past any longer segment. Unreleased.

## 6d. TSDuck: `tsp` that never exits when its input fails with `-P influx`

**The report** ([tsduck/tsduck#1772](https://github.com/tsduck/tsduck/issues/1772)), from [T83](test-83-mixed-plane-pair.md) Part C, where a supervised SRT leg never restarted after a failed connect: with `influx` in the chain, an input that fails at start leaves `tsp` running. **Verification:** `tsp -I file /nonexistent.ts -P influx … -O drop` hangs on 3.44-4676 and 3.45-4798; without the plugin it exits 1. The fix (`9e85bef2b`) exits 1 at once on nightly 3.46-4955; a normal run ends 0. **State:** fixed, released in 3.46-5001; issue closed by us.

---

## 7. The carriage specification: MSFTS

Almost everything above targets an _implementation_. `draft-gregoire-moq-msfts` registers `m2ts`/`mpeg2ts` packaging in the MSF catalog, so it fixes whole-transport-stream carriage for any implementation. It was reviewed from one declared position — a whole multiplex to a hardware IRD, as SRT, Zixi and RIST carry it today — because fidelity requirements need a named receiver.

The review opened as [mondain/msfts#7](https://github.com/mondain/msfts/issues/7); the author turned each point into draft text. Summary of the first wave:

| Found | Changed |
| --- | --- |
| Per-programme retain list silently drops fixed-PID SI (NIT, SDT/BAT, EIT, TDT/TOT, ATSC PSIP) — **no service identity, EPG or broadcast time** if implemented verbatim | [#11](https://github.com/mondain/msfts/pull/11): states the loss, retention guidance, `m2tsSiPids` |
| Null removal changes byte distance between PCRs (CBR clock recovery) | [#10](https://github.com/mondain/msfts/pull/10): warns, advisory `m2tsMuxRate` |
| Continuity counters and PIDs _described_ but not forbidden to rewrite | [#12](https://github.com/mondain/msfts/pull/12): MUST NOT rewrite; note on inter-packet PCR timing |
| No transparent whole-multiplex mode | [#8](https://github.com/mondain/msfts/pull/8): `m2tsMpts` |
| Filtering MPTS without SI rewrite ([#13](https://github.com/mondain/msfts/issues/13)) | [#19](https://github.com/mondain/msfts/pull/19) |
| No first-class native SPTS ([#14](https://github.com/mondain/msfts/issues/14)) | [#18](https://github.com/mondain/msfts/pull/18) |

Three further first-revision findings ([#15](https://github.com/mondain/msfts/issues/15)–[#17](https://github.com/mondain/msfts/issues/17)): the 192-octet arrival-time prefix had no clock, units, layout or wrap; `m2tsMuxRate` stated neither that it is a stuffing target, not a clock, nor its packet size; [#21](https://github.com/mondain/msfts/pull/21)'s `m2tsModified` could not tell null removal from a programme filter or PAT rewrite. #16 and #17 closed with [#35](https://github.com/mondain/msfts/pull/35) (#16 fixed, #17 declined), #15 after [#40](https://github.com/mondain/msfts/pull/40) reconciled Egress Timing with the arrival-time definition.

**Not measurement.** The `m2ts` carriage measured here is `moq-dev`'s passthrough, byte-verbatim ([T48](test-48-passthrough-export.md)); the review establishes that the specification no longer permits a silent departure from verbatim.

### The three named modes are published, and the gap they leave is output timing

In -01, §5.5 subsumed #8, #14, #18 and #19 into three modes: unmodified SPTS or whole multiplex, modified programme-level, and modified ES-level. **None required the egress to time its output**, though an IRD locks on PCR arrival, not byte accuracy ([T4](test-4-remote-e2e-srt.md), [T19](test-19-pcr-grid-verification.md), [T21](test-21-permanence-soak.md)). The asks, in descending priority: a declared mux rate on ES-level tracks ([#25](https://github.com/mondain/msfts/issues/25)), a normative egress-timing duty on the subscriber that produces TS ([#32](https://github.com/mondain/msfts/issues/32)), arrival-time stamps as the specified mechanism ([#15](https://github.com/mondain/msfts/issues/15)), and the PSI interval honoured at output ([#26](https://github.com/mondain/msfts/issues/26)). #35 answered #32 with a conditional MUST in Egress Timing and made the ES-level mux rate RECOMMENDED. **State:** superseded; -02 removed the modified modes, and #48 removed the output rules (below).

### Eleven issues on -01, one comment and one cross-venue pair

Eleven issues, [#24](https://github.com/mondain/msfts/issues/24)–[#34](https://github.com/mondain/msfts/issues/34), with a [#15 comment](https://github.com/mondain/msfts/issues/15#issuecomment-5714034547) and [moq-dev#3731](https://github.com/moq-dev/moq/issues/3731) cross-linked with #33. [#35](https://github.com/mondain/msfts/pull/35) answered most, [#36](https://github.com/mondain/msfts/pull/36) closed #33 and [#40](https://github.com/mondain/msfts/pull/40) closed #15. Declined, with reasons: field reduction (#17, #27's CA-PID list), #29's source PID inventory, which the pipeline that dropped PIDs would make agree with itself, and #34, since modified carriage passes TR 101 290 P1 on the packets it carries. **State:** closed; what they added has gone with the modified modes (§ _The -02 revision_).

### moq-dev#3731: the maintainer's answers, and what they settled

| Asked | Answered |
| --- | --- |
| MSFTS compatibility objective? | Convergence on **conversion, not verbatim transport** |
| Mode 3 right design? | No — "worst of both worlds" |
| Timing reference with media? | PCR "kind of dumb"; "IDK it doesn't really matter" |
| §5.5.3 group-alignment MUST? | Prefer timestamps; **optional acceptable** |
| SI in catalog or tracks? | No position |
| Observed mux rate recorded? | **Yes** — catalog `maxBitrate`, pad on export |

**Mux rate:** both venues landed the same semantics, a stuffing target rather than a timing source, counted over 188-octet packets after null removal (`mpegts.muxRate`, `mpeg2tsMuxRate`). **"Just always pad"** makes the total bitrate right, not the byte positions an arrival-clocked receiver grades; the sizing went to [#3925](https://github.com/moq-dev/moq/issues/3925). **PCR:** transmitting it does not recover a decoder's clock; the egress re-synthesises it on its own grid ([T19](test-19-pcr-grid-verification.md)). **Group alignment:** settled in the optional formulation ([#31](https://github.com/mondain/msfts/issues/31)); after [#35](https://github.com/mondain/msfts/pull/35), four of six points resolved, the payload unit left with the editor at #33.

**State.** Closed by [#10124](https://github.com/moq-dev/moq/pull/10124)'s quest, merged as [#10304](https://github.com/moq-dev/moq/pull/10304): raw 188-byte passthrough under MSF `mpeg2ts` packaging, from 0.22.0.

### The maintainer's objection to the round, and why the volume half of it is right

The editor objected to the volume of AI-written issues, rightly: he authored all sixteen PRs merged after them. Later asks went as pull requests ([`method-notes.md`](method-notes.md) §6). An argument there stands on the draft's text and the base specifications, not on `moq-dev`, which is not its reference.

### The output contract: what a rebuilding subscriber emits, filed as #37 and merged

[#37](https://github.com/mondain/msfts/issues/37) asked what a rebuilding subscriber must output (every table at its interval, the first output after a join, the output where an Object is missing, the same packets from two subscribers), naming the per-process continuity counter ([#3868](https://github.com/moq-dev/moq/issues/3868)) as a constraint; [#34](https://github.com/mondain/msfts/issues/34) was reopened, since ES-level carriage makes a stopped stream arrive as clean syntax. **State:** merged into -01 as [#38](https://github.com/mondain/msfts/pull/38)–[#40](https://github.com/mondain/msfts/pull/40), removed with the Rebuilt Output section in -02.

### The retain list drops the CAT, so conditional access cannot survive program-level filtering

Filed as [#27](https://github.com/mondain/msfts/issues/27). §10 claimed the packaging preserves conditional access, but §5.5.2's per-programme retain list kept the PAT, the selected PMT and the PMT's PIDs, not the CAT on PID 0x0001. In the CAT a `CA_PID` names the **EMM** stream, which nothing in the PMT references (ISO/IEC 13818-1; EBU Tech 3292-s1 §4.2.2.2); the ECM is referenced from the PMT by a CA_descriptor, not in the elementary-stream loop, so the wording put it at risk too. **The failure is silent and total**: the receiver gets scrambled streams and ECMs but no EMM, never obtains the session key, and every validation rule in §5.1 and §8 passes. **Nothing here is measured**: it is a reading of specifications. **Closed** when the CAT entered the retain list in the #35 round.

### Three further defects in the new sections, and one unimplementable MUST

Issues #28–#31, from reading §5.5 against the implementation, all closed with [#35](https://github.com/mondain/msfts/pull/35): carriage mode was inferred from three fields rather than declared (#28, answered by a table); `m2tsModified: false` was an assertion common tooling breaks silently, `ffmpeg -c copy` reducing a 13-PID mux to five ([T4](test-4-remote-e2e-srt.md); #29, a Security Considerations note); an object count bounds bytes, not time, on a VBR multiplex (#30, the SHOULD deleted); and group alignment cannot be met literally across AAC and video cadences (#31, relaxed to SHOULD).

### Mode 3 and the reference implementation are not the same thing, and that is the convergence problem

At #33 filing, MSFTS mode 3 carried **188-octet TS packets** per PID with their counters; `moq-dev` carried **decoded access units**, discarded counters, regenerated PCR on a 25 ms grid, cut groups at keyframes or every audio frame, and regenerated PAT/PMT and SI from the catalog where MSFTS used `initDataList` and ES tracks. [#36](https://github.com/mondain/msfts/pull/36) added `media-frames` LOC carriage as a second route, and #33 closed on those differences.

**Fourth mode.** The reference implementation is not MSFTS mode 3 as first published. It is access-unit carriage with transport-stream re-synthesis at egress, a fourth mode the -01 draft did not name. If `moq-dev` contributes demuxed spec text, four implementation-held facts matter: why access units rather than filtered TS packets, why audio cuts a group per frame, whether SI belongs in the catalog or as tracks, and what the exporter must reconstruct and cannot, coordinated with wire conformance measurements. The cheapest convergence win, a declared mux rate after null strip, landed on both sides ([#3831](https://github.com/moq-dev/moq/pull/3831) and draft #25; [`evidence.md`](evidence.md) §3.5).

### The -02 revision: verbatim-only carriage ([#41](https://github.com/mondain/msfts/pull/41))

[#41](https://github.com/mondain/msfts/pull/41) merged; -02 is the submitted revision.

**Scope.** -02 is **verbatim-only**: `es-units`, `media-frames`, LOC tracks and the Rebuilt Output section are **removed**; demuxed carriage is **deferred** to `draft-lcurley-moq-mpegts`. The sections above on the modified modes are the record of -01 and of the convergence argument with `moq-dev`, not the current MSFTS scope.

**Adopted from our feedback in -02:** a **188-octet `unmodified-program` baseline** every TS-output subscriber **MUST** support; an optional **reference programme** on a multiplex (`mpeg2tsProgramNumber` / `mpeg2tsPcrPid`) to pace on; softer continuity-counter wording ("can show" a gap) with subscriber **SHOULD** report each gap's Location and duration; a one-sentence **scope-out of error correction**; [#42](https://github.com/mondain/msfts/issues/42) (**T-STD** conformance in unmodified modes) answered for conformance testing. The output rule for unmodified modes and the 2-second Group bound, adopted in -02, went with #48 (below).

**Not taken up:** a normative time reference; the `es-packets` schedule; `discontinuity_indicator` on non-continuity PIDs. (The CAT rewrite, the peak-rate window and `version_number` after a switch came in #46, below.) Demuxed timing and ES recombination obligations are out of MSFTS until `draft-lcurley-moq-mpegts`, and with them egress timing ([#32](https://github.com/mondain/msfts/issues/32)).

**Later feedback on -02.** Six points on its text, among them pacing a multiplex with no reference program and a timing method for `es-packets`, were answered by [#46](https://github.com/mondain/msfts/pull/46): a multiplex paces on the PAT's first program by default; the timing method and `es-packets` timing were not taken up. [#47](https://github.com/mondain/msfts/issues/47) asked for one testable output rule in every mode, and was answered by [#48](https://github.com/mondain/msfts/pull/48), merged after our review. **State:** MSFTS now specifies only the Objects, the Groups and the catalog, and leaves subscriber output to the receiver's standards, so every output rule above and the Group bound are gone; we closed #47 on that answer.

---

## 8. What was asked for at the start, what was retracted, and on what evidence

Four early requirements, filed before most measurements; three were closed by us when measurement contradicted the ask.

| Filed | Asked for | What we did | What forced it |
| --- | --- | --- | --- |
| [#1799](https://github.com/moq-dev/moq/issues/1799) | direction: media-aware vs passthrough | **closed by us** when children resolved | direction settled by children |
| [#1861](https://github.com/moq-dev/moq/issues/1861) | second byte-verbatim passthrough lane | **retracted by us** | #2440 → EIT-only gap; wire economics reversed; 1+1 byte identity another way |
| [#1839](https://github.com/moq-dev/moq/issues/1839) | generic TS egress sink with PCR-aware pacing | **partly landed, remainder retracted** | [#1845](https://github.com/moq-dev/moq/pull/1845); maintainer declined per-transport modules without a customer; a transport-agnostic pacer replaced it ([T13](test-13-downstream-grooming.md)) |
| [#1838](https://github.com/moq-dev/moq/issues/1838) | TR 101 290 monitoring | **corrected in place**; closed via [#4496](https://github.com/moq-dev/moq/pull/4496); liveness and ingest counters merged since (§2) | half the original checks targeted moq egress timing; programme presence and moq-layer counters still open |

- **#1861 was retracted on the economics.** Over a WAN beside SRT, the media-aware lane puts less than SRT on the wire, because it does not carry null stuffing a receiver regenerates ([T9](test-9-performance.md), [T14](test-14-data-plane-comparison.md)); and 1+1 byte identity was reached by deriving stream positions from the stream ([T12](test-12-dual-path-handoff.md)). Scrambled carriage and true MPTS stay out of reach for a demux/re-mux lane and belong to the packaging discussion (§7).
- **#1838 was corrected rather than withdrawn.** PCR and mux-rate checks on moq's egress target a stream no IRD sees and would alarm on a healthy chain ([T7](test-7-timing-integrity.md), T13), so they are the pacer's. What pacing does not restore (sync, PAT/PMT, continuity, PID, transport error, CRC, PTS) is the defensible egress list. TR 101 290 misses a pacer padding a perfect carrier over a dead upstream (T12), which needs a programme-packet presence count; at ingest, moq-layer counters (resyncs, bytes discarded per track) carry more. The exporter still reports no TR 101 290 counters.

---

## 9. Documentation

Review of [#2830](https://github.com/moq-dev/moq/pull/2830) objected to a pacing recipe invoking a tool with no supported install path. [T13](test-13-downstream-grooming.md) graded off-the-shelf options: the **requirement should be stated with named options and measured limits**, not one mandated tool, whether or not ours installs. Closed: the egress adapter is the crate binary, not an example.
