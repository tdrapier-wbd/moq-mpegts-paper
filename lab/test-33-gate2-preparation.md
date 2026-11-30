# Test 33 — Gate 2 preparation: boundary fixtures and the acceptance harness

**State: run. Parts A, B and C complete; nine of ten pass criteria met, one partially.** The lane carried every boundary condition — a placed 33-bit PCR wrap, a signalled discontinuity, a PMT version increment, source-clock offsets to 20,000 ppm and a video and PCR PID change on real coded video — with **zero continuity errors on every capture of every arm**, and the acceptance harness has been rehearsed end to end against the software reference with its pass table fixed in a file before the first subject ran.

**The rehearsal is now genuinely one command, and making it so found three more untested preconditions.** `t33-acceptance.sh` fixes the measurement set and the pass table, and reads like the entry point, but it was not one: it assumed a relay was already listening, its fingerprint already at `/tmp/t33/fp.txt`, and three fixtures already built under `/tmp/t33/fixtures/`. **Nothing in the repository created any of those** — they were made by hand in the first rehearsal and lived in a `/tmp` that no longer exists, so the harness was unrunnable by anybody, including us. It is now driven by [`t33-gate2.sh`](scripts/t33-gate2.sh), which builds the fixtures from a clip, starts the relay, derives the fingerprint and hands over. See _What the one-command rehearsal found_ below; it passes on `d518b61b`, `9d2a4f6e` and `3c0daa21b`.

**The preparation found its first untested precondition immediately, which is what it was for.** The boundary fixtures could not reach the pipeline at all: they carry no PAT or PMT, so `moq import ts` resolves no tracks and publishes nothing, and even once PSI is added `moq export ts` refuses a stream of verbatim tracks outright — _"TS export requires a video or audio track for the PCR"_. The conditions had to be re-expressed against real coded video before any of Part A could run. Had that been discovered during the hardware window it would have cost the window.

Gate 2 itself ([T7](test-7-timing-integrity.md) P2) still waits on the IRD and analyser loan. Nothing below needed them.

Source: [P0-d](planned-experiments.md#p0--could-change-a-viability-conclusion) (parts A–C).

## Objective

Convert Gate 2 boundary questions from **hardware-day unknowns** into **software-day confirmations**, so when the analyser and IRD arrive the window is spent on receiver behaviour rather than discovering an untested precondition in the pipeline ([T19](test-19-pcr-grid-verification.md) found the pacer assumed PCR value and byte position advance together — nothing exposed it until upstream changed).

Three deliverables:

- **Part A** — synthesised PCR/PSI boundary stimuli through MoQ + pacer, graded at P1.
- **Part B** — scripted acceptance harness dry-run against the software reference receiver.
- **Part C** — real-source capture rig and honest substitution map for what still needs a live encoder.

## What is already known, and precisely what it leaves open

**Steady-state conformance is measured at length on file.** [T19](test-19-pcr-grid-verification.md) and [T21](test-21-permanence-soak.md) established P1 wire behaviour over 300 s and 24 h on a continuous timeline; Gate 2's value is in **boundaries** the steady state does not exercise.

**Fixture generation and analyser self-test are built.** [`ts-pcr-fixtures.py`](scripts/ts-pcr-fixtures.py) generates every Part A condition; [`ts-pcr-selftest.py`](scripts/ts-pcr-selftest.py) asserts the verdict each must produce on the analyser-side instrument, turning accept/reject behaviour into a tested quantity — which already found two analyser defects on conforming input. The wrap in item 1 is **placed 400 ms into a fixture** rather than waited for ([method-notes](method-notes.md) §3: 72 h soak arithmetic versus placed wrap).

**Those fixtures grade an analyser and cannot be carried by a pipeline**, which is the first thing this experiment established and is described under _Part A_ below. The conditions now exist in two forms: the original synthetic stimuli for the analyser, and [`t33-inject-condition.py`](scripts/t33-inject-condition.py), which applies the same conditions to real coded video so the lane will accept them.

**PMT version increment is now built**, as a condition of the injector rather than of the synthetic generator.

## Environment

|  |  |
| --- | --- |
| Fixtures | [`ts-pcr-fixtures.py`](scripts/ts-pcr-fixtures.py): `wrap`, `discontinuity`, `pid-change`; PMT version increment TBM. |
| Self-test | [`ts-pcr-selftest.py`](scripts/ts-pcr-selftest.py) on analyser-side captures before pipeline runs. |
| MoQ lane | Media-aware path: `moq import ts` → relay → `moq export ts` → [`mpegts-pacer`](https://github.com/tdrapier-wbd/mpegts-pacer); loopback or `<EC2_IP>` per arm. |
| Grading | TSDuck P1: `continuity`, `pcrverify`, `pcrextract`, `analyze`, PAT/PMT plugins; `compliance.py` from the upstream `test/ts` tree where used for T7 file arms. |
| Reference receiver | Software reference from [T12](test-12-dual-path-handoff.md) / campaign harness — stand-in for IRD until hardware. |
| Real-source rig (Part C) | Capture at source ingress; same TSDuck instruments; grade source **before** it becomes an input. |
| Hardware | **Not required** for Parts A and B. Part C benefits from a live encoder but lists substitutable stimuli. |

## Part A — Boundary-condition fixtures, and the pacer dry-run against them

### Procedure

Run each fixture **through MoQ round trip + pacer** and grade at P1. Precede each with `ts-pcr-selftest.py` on the raw fixture file. In leverage order:

1. **PCR 33-bit wrap, placed.** Base clock wraps every **26.51 h** ([method-notes](method-notes.md) §3); `ts-pcr-fixtures.py wrap` starts 20 slots below the boundary and crosses 400 ms in. `mpegts-pacer` unit-tests modular arithmetic (`Slot::slots_per_wrap`, `forward_delta_handles_wrap`); **what is proven is arithmetic, not the pipeline** through scheduler run-closing, discontinuity threshold, and the importer's timeline. Feeding the fixture to the pacer after MoQ is the outstanding step.

2. **Source-clock drift via mis-rated replay.** The pacer locks output rate and cushion once from a two-PCR warmup ([`pacer.rs`](https://github.com/tdrapier-wbd/mpegts-pacer)); every long run paced on the same host never met a source whose clock differed from the sink's. ISO 13818-1 permits **±30 ppm** on 27 MHz (2.6 s offset per day). Substitute: replay at nominal × (1 ± 30 ppm) with `tsp -P regulate`; sample **buffer occupancy and derived latency**, not throughput alone. Margin should hold arithmetically; registering the prediction before the run is the point.

3. **Signalled discontinuity.** Campaign carried only the loop wrap's _unsignalled_ splice ([T23](test-23-pcr-discontinuity-classes.md)). `ts-pcr-fixtures.py discontinuity` supplies a flagged splice; the fixture already caught analyser false rejects on legal signalled splices.

4. **Mid-stream PID change, PCR-PID change, PMT version increment.** `ts-pcr-fixtures.py pid-change` moves PCR to a second PID; P2-o, below, builds it on real coded video instead. Exercises importer track model and pacer; exporter has logged "TS track layout changed after PAT/PMT was emitted" mid-run in prior work.

A failure in any arm is **our defect** if it fails before MoQ; if it fails only after MoQ, classify upstream versus pacer before the hardware window ([upstream-contributions.md](upstream-contributions.md) for filing latency).

### Metrics (Part A)

Per fixture: continuity errors; PCR interval stats; `pcrverify` violations; discontinuity indicator honoured; PID/PMT consistency; pacer buffer occupancy and underrun count through the event; MoQ session survival.

### The fixtures cannot reach the pipeline, and finding out cost one probe

The synthetic fixtures are one PID of filler payload with **no PAT and no PMT**. `moq import ts` builds its catalog from PSI, so given a fixture it resolves no tracks, drops the catalog producer and **exits zero having published nothing** — a silent no-op, not an error.

Adding PSI is not enough. [`t33-service-fixture.py`](scripts/t33-service-fixture.py) wraps a fixture in a PAT and PMT declaring its elementary stream as private PES, which gets a track published; the exporter then refuses the round trip outright:

```
Error: TS export requires a video or audio track for the PCR
```

A stream of verbatim tracks carries no media timeline for the exporter to anchor PCR to, so no amount of PSI makes a filler fixture round-trip. **The conditions have to be applied to a stream carrying real coded video**, which is what [`t33-inject-condition.py`](scripts/t33-inject-condition.py) does.

That change is not a workaround, and it moves what the arm measures. The media-aware lane **regenerates** PCR from the media timeline rather than passing source PCR through, so the question a boundary arm can answer is not whether a PCR value survives — it does not, by design — but whether the _timeline arithmetic_ survives the boundary. The injector therefore rebases PCR together with PTS and DTS, so the whole timeline crosses the 33-bit boundary as a real source's does after 26.51 h of uptime.

### Part A results

Source: the first 26,596 packets of `~/t12_vidonly.ts` — 20 s of 2.000 Mbps CBR, AVC on PID 0x0100, PMT 0x1000, graded clean before use. Lane: `moq import ts` → relay → `moq export ts` → `mpegts-pacer`, all on loopback, `moq` 0.11.0-`fd4f5d82e` and pacer `5ab84cd`. **Domain: file. Measurement point: P1.** Three captures per arm, so a failure can be attributed rather than argued about: the source, the exporter's own output with no pacer in the path, and the paced egress.

The continuity counter is matched on the plugin's _data_ (`missing N packets`), and [`t33-grade.py --selftest`](scripts/t33-grade.py) was shown reading both ways — 0 events on a clean capture, 3 events and 8 packets on one with 40 packets excised — before any zero below was recorded.

| Arm | Condition | Continuity, all three captures | PCR intervals at paced egress | Verdict |
| --- | --- | --- | --- | --- |
| A0 | control, clean, nominal rate | 0 events | min 0.75 / mean 21.41 / max 30.08 ms, 0 over 40 ms | pass |
| A1 | 33-bit PCR wrap, placed 5 s in | 0 events | min 0.75 / mean 21.52 / max 30.08 ms, 0 over 40 ms | pass |
| A2a | source clock +30 ppm | 0 events | min 0.75 / mean 22.06 / max 30.08 ms, 0 over 40 ms | pass |
| A2b | source clock −30 ppm | 0 events | min 1.50 / mean 22.04 / max 30.08 ms, 0 over 40 ms | pass |
| A3 | signalled discontinuity, +500 ms | 0 events | min 1.50 / mean 21.75 / max 30.08 ms, 0 over 40 ms | pass |
| A4 | PMT version increment | 0 events | min 1.50 / mean 22.00 / max 30.08 ms, 0 over 40 ms | pass |

**The wrap crosses the whole lane.** The boundary is present exactly once in the source, once in the exporter's output and once at paced egress, with no continuity error, no interval past the repetition limit and no backwards step anywhere. The importer's timeline arithmetic, the exporter's PCR regeneration and the pacer's slot arithmetic all carry it.

**A signalled discontinuity survives as signalling and not as a clock jump.** Exactly one packet carries `discontinuity_indicator` at the source, at the exporter and at paced egress — and none does in the control, so the check discriminates. The 500 ms jump itself behaves differently at each stage: 519.55 ms at the source, **amplified to 1500.00 ms at the exporter**, and absorbed entirely by the pacer, whose worst interval is 30.08 ms. A pacer regenerating PCR against output byte position necessarily emits its own continuous clock; what matters operationally is that it does so **without discarding the flag**, so a downstream decoder is still told a splice happened.

**An exporter figure is not a lane figure, and the gap is three orders of magnitude.** The exporter's PCR sits on an exact 25.00 ms grid — min, mean and max all 25.00 — and **every one of its samples fails the 481 ns TR 101 290 accuracy gate** (790 of 790 on the control arm; 753 of 790 fail even the 1000× looser 500 µs pre-check). The pacer's output passes both on every arm (0 of 927). This restates [T13](test-13-downstream-grooming.md) and [T19](test-19-pcr-grid-verification.md) rather than adding to them, and it is repeated here because a Gate 2 rig that captures at the wrong point would report the lane as grossly non-conformant.

**`pid-change` did not run here**: the synthetic version cannot reach the pipeline for the reason above. It ran on real coded video as [P2-o](#part-a-item-4-on-real-coded-video-p2-o-fixed-before-running), moving the video PID, which carries the PCR.

### Part A item 2: the drift criterion could not be graded as written, and was replaced

**At ±30 ppm the criterion cannot reach its own failure mode.** A 30 ppm offset moves a buffer by 30 µs per second, so against the 1000 ms cushion the rail is 1000/30×10⁻⁶ ≈ **9.3 hours** away, and the 30-minute run the criterion asks for sees 54 ms of movement — indistinguishable from the burstiness the arrival process already has. A run that cannot reach the condition it is testing returns a null whatever the mechanism does.

So the mechanism was measured instead, across a ladder wide enough for a slope to resolve ([`t33-drift-ladder.sh`](scripts/t33-drift-ladder.sh)): 115 s per arm on the full 120 s clip, the pacer emitting at the nominal rate with `--stats-interval-ms 1000`, the publisher mis-rated.

| Imposed offset | Cushion high-water | Stuffing | Underruns | Fitted occupancy slope | r² |
| --- | --- | --- | --- | --- | --- |
| 0 ppm | 1808 packets | 5.4 % | 5 | 2.09 pkt/s | 0.36 |
| +1,000 ppm | 1812 | 5.4 % | 4 | 2.14 | 0.36 |
| +5,000 ppm | 1813 | 5.4 % | 0 | 2.22 | 0.37 |
| +20,000 ppm | 1816 | 5.4 % | 6 | 2.02 | 0.31 |

**No drift signal, over a 667× range of imposed offset.** High-water spans 0.4 % across the ladder, stuffing is identical, underruns show no trend, and the fitted slope is the same ~2.1 packets/s at every arm **including 0 ppm** — so that slope is the priming-to-steady-state ramp and cannot be drift. For reference the offsets the ladder predicts are 0, 1.26, 6.28 and 25.10 packets/s against a measured media rate of 1255.2 packets/s; none of them appears.

**The mis-rating did take effect**, which a separate control establishes rather than assumes: replaying 30,000 packets at `--bitrate 2000000` and `--bitrate 2040000` measured 1,990,685 b/s and 2,032,398 b/s, a ratio of 1.0210 against an imposed 1.02. So the null is a property of the lane, not of the stimulus.

**What this does and does not establish.** It establishes that the pacer's cushion stays bounded and does not walk to its rail, at offsets three orders of magnitude beyond the ISO 13818-1 ±30 ppm limit — which is what criterion 3 asks. It does **not** establish where the surplus goes. The pacer reads its input on demand, so a fast source's excess can accumulate upstream of it — in the pipe, the exporter or the relay — where this instrument cannot see it. **Buffer occupancy at the pacer is therefore not a drift detector**, which matters for §9's monitoring design as much as for this arm, and attributing the surplus needs the upstream buffers instrumented. That is recorded under _Open_.

### Part A item 4 on real coded video (P2-o), fixed before running

The PCR rides the video PID in the contribution, so remapping that PID moves both, and no second elementary stream has to be synthesised. **Fixture:** the contribution capture's first 120 s; from 60 s, [`p2o-fixture.py`](scripts/p2o-fixture.py) raises the PMT a version naming an unused PID for the video and PCR, then moves the video to it at its next PES; every other byte is unchanged. **Control:** the same 120 s, unchanged. **Rig:** [`p2o-pid-change.sh`](scripts/p2o-pid-change.sh), one loopback relay on current `main`, each input fed at its rate into two arms: _passthrough_ (`import ts --passthrough`, `export ts --passthrough --delay 2s`) and _media-aware_ (`import ts`, `export ts --delay 2s`, the pacer `--stream-clock` with 1000 ms as lane 2, at 11 Mb/s against the clip's 9.94). [`p2o-grade.py`](scripts/p2o-grade.py) reads each file's PMTs, continuity, PCRs and PES timestamps.

1. **Valid.** The fixture's video and PCR leave the old PID and appear on the new one within 0.1 s of 60 s, under one PMT version raised by one, and its other PIDs match the control's packet for packet. Each control output has zero continuity errors.
2. **Passthrough.** The arm's output is the fixture's bytes over the span it covers, the change included.
3. **Media-aware, continuity and PCR.** Across the change: zero continuity errors on every PID; PCRs only on the PID the output's PMT names, at most 40 ms apart, none stepping by more than 100 ms from its predecessor's time plus the bytes between them at the mux rate unless flagged.
4. **Media-aware, PTS against PCR.** Each video PES's PTS less the PCR before it stays within the control's range widened by 20 ms either side, before and after the change.
5. **Media-aware, content.** The video gap at the change is at most one GOP of the source; each audio PID's gap at most the control's largest plus 100 ms. Reported in ms either way.

**Result, on `85af222e2`, one run per input: both lanes carry the change; criterion 1 misses by 26 ms.**

| # | Measured | Verdict |
| --- | --- | --- |
| 1 | The video reaches the new PID at 60.126 s, under PMT version 7 after 6, the other PIDs the control's; both inputs 0 continuity errors | **not met as fixed:** the fixture waits for the next PMT and then the next PES, which the 0.1 s window did not allow; nothing graded depends on the second |
| 2 | 786,435 packets, the fixture's bytes from the first group on, the change included | **pass** |
| 3 | 0 continuity errors; every PCR on the PID its PMT names; at most 29.7 ms apart, no step | **pass** |
| 4 | Video PTS less PCR 618–1446 ms before the change, 726–1441 ms after; control 618–1446 ms | **pass** |
| 5 | Video 640 ms against a 1,200 ms GOP; audio 144 and 288 ms, the control's own | **pass** |

The media-aware lane makes one revision two: 150 ms after the last video on the old PID, PMT version 1 drops the video and moves the PCR to the first audio PID; 475 ms later, version 2 adds the video on its new PID from a random-access frame. The passthrough lane forwards the source's single revision. The media-aware export logs about 31 _media skipped upstream_ a second on this recording, control and fixture alike, almost all on its verbatim tracks, on `a843d23b`, `7c05013e` and current `main`, and with `--program 1`: moq-lite-06's false steps on tracks without frame durations, none on moq-lite-07 ([T21](test-21-permanence-soak.md)); lane 2's publisher numbers its groups consecutively and logs none live. The output above is graded, not the log. The first two runs were void, both the rig's: it took the clip at the hand-off's 25 Mb/s rather than its own 9.94 Mb/s, and `tsp -P regulate --pcr-synchronous` holds to the first PCR PID and, once the PCR moved, sent the last 60 s in under a second; [`p2o-feed.py`](scripts/p2o-feed.py) paces by the PCR on any PID.

## Part B — The acceptance harness, dry-run against the software reference receiver

### Procedure

Fix measurement set, run order, and capture format **before** the analyser ships. Rehearse against the software reference receiver; the rehearsal validates the **rig**, not Gate 2 pass/fail.

- **Control before every subject, pre-scripted.** Feed the source clip straight from disk through `rawsendmpeg2ts` before any MoQ lane touches it. Clip is measured conformant; if the reference flags it, the rig is wrong and nothing downstream is interpretable — must be scripted, not improvised on the day.
- **Machine-readable capture, decided in advance.** Whatever the analyser offers — CSV, syslog, SNMP — one path logged to file. A 72 h soak read from a GUI is not a measurement ([method-notes](method-notes.md)). Confirm export path on the specific model **before it ships**; this detail cannot be worked around on site.
- **Time budget, soak first.** Soak is the long pole (≥ 72 h — PCR base wraps at 26.51 h); boundary drills from Part A are short and attended. If the analyser has two inputs, interleave; if one input, drills follow soak — decide order before the window opens.
- **Named pass definition.** P1 and P2 sub-error by sub-error, plus PLL lock state and buffer-model verdict (analyser-specific, not TR 101 290 proper). A gate fixed after seeing output is not a gate.

Dry-run: execute the script against the software reference with a **short** soak (e.g. 2 h) to verify capture plumbing, control ordering, and pass/fail automation — not to claim hardware acceptance.

### Metrics (Part B)

Harness checklist completion; control pass before each subject; capture file non-empty and parseable; clock sync between capture and TS egress timestamps; script runtime without manual intervention.

### Part B results

The harness is [`t33-acceptance.sh`](scripts/t33-acceptance.sh), and the pass definition it enforces is [`t33-pass-table.json`](scripts/t33-pass-table.json) — **6 TR 101 290 P1 sub-errors, 8 P2, and 4 analyser-specific fields**, the last kept in their own block so that a PLL lock state or a T-STD buffer verdict is never quoted as conformance. Each entry carries a `measurable_in_software` flag, so the list of things that will happen for the first time on hardware day is explicit in advance rather than discovered on it. The harness reads the table from the file; it does not assemble one from what a run produced.

The rehearsal ran 13 graded arms unattended in 4m26s: a control, then `wrap`, `discontinuity` and `pmt-version` as subjects with a control re-check after each, then a soak, each subject graded at both the exporter and the paced egress, all of it into one `results.csv`.

**Both halves of the control gate were exercised, not just the passing half.** Run normally the control passes and the subjects proceed. Run with a deliberately damaged clip as the control, the harness aborts before any subject starts — one row in `results.csv`, the failed control, and a non-zero exit. A gate that has only ever returned "clean" has not been shown to work ([method-notes](method-notes.md) §2).

**The rehearsal found a defect in the harness, which is what a rehearsal is for.** The first pass scored the `discontinuity` subject FAIL at the exporter on a PCR interval past the 40 ms repetition limit. That interval is the injected splice, and ISO 13818-1 2.4.3.4 permits the clock to jump in a packet carrying `discontinuity_indicator` — so the gate was failing a conforming stream, exactly the class of defect the analyser self-test was built to catch on the other instrument. The gate now discounts intervals against the count of signalled packets, and the arm passes while an _unsignalled_ gap of the same size still fails. Its limitation is stated where it sits: it discounts by count rather than pairing each interval to its own flag, which is sound while a capture carries few signalled events and would not be on a splice-heavy feed.

With that corrected, **13 of 13 arms pass**.

The rehearsal is a rig validation and the harness says so in its own output: the receiver is software, so no PLL lock state and no buffer-model verdict exists; every figure is P1 on a file; and the soak ran 240 s against the 72 h the hardware protocol requires, so the 26.51 h PCR base wrap was not crossed by waiting — Part A crosses it by placement instead.

## Part C — The real-source rig, and what can honestly be substituted

### Procedure

Every campaign figure today comes from a looped file. Separate what a real encoder changes from what merely looks different:

| Need | Substitutable now (Part A) | Substitutable other | Not substitutable |
| --- | --- | --- | --- |
| Free-running clock drift | Mis-rated replay ±30 ppm | — | — |
| Signalled discontinuity | `ts-pcr-fixtures.py discontinuity` | — | — |
| 33-bit wrap | Placed wrap fixture | — | — |
| Loop wrap splice artefact | Long single-pass replay of long clip | Removes rig artefact | — |
| Encoder PCR floor | — | — | Particular encoder's PCR conformance |
| Scene-driven CBR variation | — | — | Genuine rate variation within CBR |
| Event-driven SI | — | — | SI changing because something happened |

Stand up: capture point at source ingress, same instruments pointed at it, **source conformance graded before use as input** — so the first real-feed result is not a lane verdict on an ungraded source.

### Metrics (Part C)

Source-side P1 grade before MoQ ingress; delta versus looped-file baseline on PCR interval distribution and SI change rate when live feed becomes available.

### Part C results

The gate is [`t33-source-gate.sh`](scripts/t33-source-gate.sh), and it **exits non-zero** rather than reporting: a source that fails it cannot be published by a script that checks the status. It grades sync, `transport_error_indicator`, continuity, service presence, PCR presence, PCR PID count and the repetition limit — the last discounting signalled discontinuities, so a legal splice in a live feed does not reject the feed.

Validated in both directions before use: the campaign clip passes on all seven checks (157,847 packets, 2,000,000 b/s, 1 service, 5,990 PCR on one PID, intervals 0.75 / 19.82 / 21.81 ms), and the deliberately damaged capture fails on two of them — continuity, and one unsignalled interval of 140 ms — with exit status 1.

**The live feed passes the gate at its hand-off** (the news channel over SRT into the primary EC2 host, the caller in-region at ~0.2 ms RTT; a 30 s capture of the listener's output, P1). All seven checks pass: 498,674 packets, 0 continuity errors, 1,556 PCR on one PID, intervals 0.06 / 19.29 / 25.09 ms, and 0 of 1,555 PCRs outside ±500 ns. Against the looped clip of the same service it differs in four ways a lane result must account for:

- **25.000 Mb/s constant rate with no null PID and no H.264 filler**: 99.7 % of the video is slice data, so a lane that declines stuffing saves nothing on it.
- **Open GOP**: an I-frame with a random-access flag every 1.2 s, two IDRs in 30 s, and 82 % B-frames.
- **Audio PES not frame-aligned**: on both MP2 and AC-3, `data_alignment_indicator` is 0, and 1 PES in 101 starts on a sync word (the clip, over its first 50 MB: every PES). Upstream's `compliance.py` refuses both audio PIDs for it. Our `ts-tstd.py` frames them and passes every buffer in every 2 s window over 27 s, at a legal joint PCR offset of +0 to +100 ms.
- **The TDT lags arrival by 22.9 s** against an NTP-locked clock. Our SRT receive latency accounts for 2 s; the rest is upstream or the inserter's clock, so TDT is not a latency reference; which of the two it is was not established.

**A second hand-off, into the secondary host, is the same multiplex sent twice.** A 12 s sample on both hosts at once ([`feed-pcr-sample.py`](scripts/feed-pcr-sample.py): each PCR on the video PID, its packet's hash and the reader's wall clock when it received it) found all 551 shared PCR packets byte-identical and the packet count between PCRs equal in 550 of 550 intervals. On those application-level timestamps the secondary's copy reads 0.08–0.21 ms ahead (median 0.135 ms), with each host's clock error (chrony reports both within 2 µs of one source, not calibrated) and each reader's scheduling delay unbounded: **the copies match and arrive close together, a preliminary observation and not a sub-millisecond measurement.** Over the first 9.6 h each hop lost SRT packets in one 5-minute interval of its own (98 and 239), all recovered by retransmission. It gives the secondary a copy of the source close to the primary's ingest, on the clock of any export run there; it gives no second contribution path, since everything upstream of the two hand-offs is shared.

**Service presence is in the gate because of what Part A found.** A source with no PMT is not merely unconformant, it is un-importable in a way that produces no error at all: the importer resolves no tracks and exits zero. Catching that at the source is cheaper than debugging a silent no-op publish.

The capture chain is documented in the script's own header with `<SOURCE_INGEST>` as the only machine-specific element. The substitution table above is committed. What remains unsubstitutable is unchanged: a particular encoder's PCR conformance, genuine scene-driven rate variation within CBR, and SI that changes because something happened.

## Pass criteria, fixed before running

**Part A — pipeline dry-run**

1. Each of wrap, ±30 ppm drift, signalled discontinuity, and pid-change: **0 continuity errors** at paced P1 egress after MoQ round trip, unless the fixture is designed to expect a flagged discontinuity — then the flag and PCR behaviour match ISO 13818-1 intent.
2. Wrap: no backwards PCR step at egress; pacer slot index monotonic across boundary (grade with `pcrextract` + interval script from [lab README](README.md)).
3. Drift: buffer occupancy remains bounded over ≥ 30 min at ±30 ppm without underrun storm; no monotonic walk to rail ([T21](test-21-permanence-soak.md) method lesson on transient versus trend).
4. Any failure **only on MoQ path** is bisected (file → pacer-only → full lane) before hardware week.

**Part B — harness rehearsal**

1. Control-before-subject runs unattended and aborts the session if control fails.
2. Capture export produces a machine-readable file for every scripted subject arm in the dry-run.
3. Pass/fail script agrees with manual TSDuck grade on a 2 h rehearsal soak.
4. Written pass table covers every P1/P2 sub-error the hardware protocol will use, plus PLL and buffer-model fields, **fixed before first hardware run**.

**Part C — real-source rig**

1. Capture chain documented with placeholders only (`<SOURCE_INGEST>`).
2. Source conformance checklist runs automatically on any new capture before MoQ publish.
3. Substitution table (above) committed so hardware week does not conflate loop artefacts with encoder behaviour.

## Limits, stated in advance

- **Software reference ≠ hardware IRD.** Part B proves the harness; PLL and buffer-model verdicts on hardware may differ — that is what Gate 2 measures.
- **Part A is P1.** It grades the bytes, PCR accuracy included; arrival and the IRD's lock wait for P2 on hardware after loan ([lab README](README.md) measurement points).
- **Part C live encoder** improves fidelity but is not required to complete Parts A and B — the point of this file is that **A and B are not blocked on the loan**.

## Verdict against the pass criteria

| # | Criterion | Verdict |
| --- | --- | --- |
| A1 | 0 continuity errors at paced P1 egress after MoQ round trip, per condition | **met** on all six; `pid-change` on real coded video ([P2-o](#part-a-item-4-on-real-coded-video-p2-o-fixed-before-running)) |
| A2 | Wrap: no backwards PCR step at egress, slot index monotonic across the boundary | **met** — the boundary appears once in each of the three captures, with no continuity error and no interval past the limit |
| A3 | Drift: occupancy bounded over ≥ 30 min at ±30 ppm without an underrun storm | **met, by a substituted method.** The criterion as written cannot reach its failure mode in 30 min; a ladder to 20,000 ppm found no occupancy signal at all |
| A4 | Any MoQ-path-only failure bisected before hardware week | **not triggered** — no arm failed at any capture point |
| B1 | Control before subject runs unattended and aborts the session on control failure | **met**, and exercised in both directions |
| B2 | Machine-readable capture for every scripted subject arm | **met** — one `results.csv`, 13 rows, no arm without one |
| B3 | Pass/fail script agrees with a manual TSDuck grade on a 2 h rehearsal soak | **partially met.** Agreement confirmed arm by arm against a manual grade; the soak ran 240 s, not 2 h |
| B4 | Written pass table covering every P1/P2 sub-error plus PLL and buffer-model fields, fixed before the first hardware run | **met** — 6 P1, 8 P2, 4 analyser-specific, in a file the harness reads |
| C1 | Capture chain documented with placeholders only | **met** |
| C2 | Source conformance runs automatically on any new capture before MoQ publish | **met** — and it exits non-zero, so a caller that checks the status cannot proceed past a bad source |
| C3 | Substitution table committed | **met** |

**What the hardware window still has to do**, unchanged by any of this: every P2 figure, the PLL lock state, the T-STD buffer-model verdict, and a ≥ 72 h soak that crosses a real 26.51 h wrap rather than a placed one. The value of the preparation is that those are now the _only_ things left to discover on the day.

## Corrections

**Believed: the boundary fixtures were ready to feed through the lane.** They are not, and nothing in the file domain could have revealed it — they grade perfectly on the analyser. `moq import ts` needs PAT/PMT to publish anything, and `moq export ts` needs a video or audio track to anchor PCR to, so a synthetic fixture of filler payload cannot round-trip however well-formed its PSI is. **Method rule: a stimulus built for an analyser is not thereby an input for a pipeline, and which one it is has to be established by feeding it to the pipeline, not by grading it.**

**Believed: a drift soak would grade the drift criterion.** It cannot. At ±30 ppm against a 1 s cushion the rail is 9.3 hours away, so any run short of that returns a null regardless of the mechanism. **Method rule: before running a soak, divide the cushion by the imposed rate of change; if the quotient is longer than the run, the run cannot fail and is not a test.**

**Believed: a PCR interval past the repetition limit is an error.** Only an unsignalled one is. The first pass of the acceptance harness failed a conforming signalled splice — the same defect class the analyser self-test exists to prevent, reintroduced in a second instrument written later.

## The receiving topology Gate 2 will actually use, and what it changes

The hardware arm is now expected to run as **MoQ subscriber → UDP/multicast → DVB analyser and a bank of IRDs**, on tin or VMs inside the operator's own network rather than in the lab. That is the right shape — it is the edge gateway of [`docs/architecture.md`](../docs/architecture.md) §4 built for real — and it changes four things about this experiment's plan.

**The gateway has to be a conformant stage, and on the merged build the export is one.** The raw export of earlier builds had no mux rate, carried no stuffing, thinned PSI from 8.04 to 2.51 PAT/s and opened PCR gaps to 320 ms ([T4](test-4-remote-e2e-srt.md)), so it needed `mpegts-pacer` behind it. `moq export ts --delay 1s` writes CBR on a 25 ms PCR grid and passes both T-STD checks and P1/P2 on the broadcast clip, across hosts and across source joins ([T47](test-47-fixed-delay-export.md)), so the gateway chain is `moq export ts --delay 1s | tsp -O ip <group>`. What a real service does to it is predicted [below](#predicted-at-the-ird-and-the-analyser-fixed-before-the-window).

**The gateway has to be characterised as an instrument before it is used as one.** This is the item most likely to be skipped and the one that decides whether the P2 figures mean anything. A virtual machine's scheduling jitter lands in the arrival measures (PCR overall jitter, MDI delay factor, drift rate on arrivals) and an analyser cannot tell it from the lane's; it does not move PCR accuracy, which the analyser reads from the bytes. So before any MoQ measurement, **replay a known-good file from the same gateway, through the same UDP output, into the same analyser**, and record what the gateway contributes by itself. If that control cannot pass, the gateway is the wrong instrument and no MoQ result taken through it is admissible. Tin is preferable to a VM for exactly this reason; if it must be a VM, pin its CPUs and keep the control.

**The non-MoQ comparison arm is already in the rig, and it is better than a second encoder output.** The contribution chain splits at a local multicast group before the publisher reads it, and that group is a measured fan-out: three simultaneous readers captured **byte-identical** windows with the publisher undisturbed ([T4](test-4-remote-e2e-srt.md) § _The standing live ingest_). So the reference is the publisher's own input, not a parallel encode — which matters for attribution, because a comparison against a separately encoded output measures encoder variance plus carriage, while a comparison against the tap measures carriage alone, on one host and one clock. Two ways to use it: point the analyser at the tap to characterise the _source_ before reading MoQ egress, and, where a like-for-like hand-off at the far end is wanted, ship the same bytes conventionally with `tsp -I ip <group> -O srt --caller <analyser>` alongside the MoQ path. Neither asks anything of the contribution encoder.

**1+1 here is failover, not a hitless merge, and the plan should say so before anyone builds for it.** The two hosts will carry the same service from different contribution paths, so the two streams are **not** frame- or PCR-aligned. An SMPTE 2022-7-style seamless merge needs alignment and a common timestamp, and neither exists here; a merge device fed these two inputs would not switch cleanly. The tractable measurements are two independent subscriptions graded separately, and the **switch gap** when one is dropped — which is what [T6](test-6-relay-resilience.md) and [T12](test-12-dual-path-handoff.md) measure, and where the merge oracle already lives. Two upstream changes landed since the build under test bear directly on it and are unmeasured here: a remote source no longer displacing a local publisher ([#3694](https://github.com/moq-dev/moq/pull/3694)) and failover rejecting incompatible copies ([#3521](https://github.com/moq-dev/moq/pull/3521)).

**Grade the feed in software before anyone reads a front panel.** [#3533](https://github.com/moq-dev/moq/issues/3533) is open, and its signature on a live encoder's hard cut is video and primary audio stopping while PSI, AC-3 and teletext continue — which presents on an IRD as a service that locks and shows nothing, indistinguishable at the panel from a dozen other faults. TSDuck first, hardware second.

### Moving the publisher inside the operator's network: the configuration is already the right one

The later intention is to use the same servers as MoQ _publishers_, taking the service from multicast directly instead of from SRT. **The publisher needs no redesign**, because the standing ingest chain ([T4](test-4-remote-e2e-srt.md) § _The standing live ingest_) was deliberately split at a local multicast group: stage 2 is already `tsp -I ip <group> | moq import ts`. Relocating it means pointing that unit at the real group and at a remote relay, and deleting stage 1. That was the reason for the split.

Three things do change, and one of them is a security decision rather than a configuration one:

- **The relays are currently open.** Both run `--auth-public ""`, which is tolerable for a lab on a known address and is not tolerable for a publisher dialling in from a corporate network. Publishing from outside means issuing a publish-scoped token, which is the mechanism [T36](test-36-entitlement-enforcement.md)–[T38](test-38-entitlement-estate.md) measured — so that work stops being preparatory and becomes load-bearing.
- **The relay certificates are self-signed** (`--tls-generate <public-ip>`), so an external publisher must pin the fingerprint or the relays need real certificates. `--client-tls-disable-verify` is a loopback convenience and should not cross a network boundary.
- **The latency saved is the SRT buffer, not the distance.** Removing the hop removes the receive latency floor — 2000 ms as configured, and 6000 ms in the unit that was retired — which dominates everything else in the chain. Worth stating plainly so the saving is not attributed to geography.

One question to settle before the topology is built: if the publisher is inside the operator's network and the relay is in AWS and the analyser is back inside the operator's network, the media makes a round trip. That is an honest measurement of MoQ **as a distribution path** and a poor one of its **minimum latency**. If the latter is wanted, a relay has to sit alongside the publisher, and that is a different experiment.

## What the one-command rehearsal found

Run on the secondary against `d518b61b` (current `main`, quinn), `t33-gate2.sh` reached a full pass — thirteen graded rows, **every one `PASS`**, control re-checked before each subject, including the soak arm. Getting there cost four defects, all of them in the _rig_ rather than the lane, and all of them the kind that would have been discovered on hardware day:

1. **The harness was not an entry point.** It aborted on its own precondition check, correctly, for a missing relay fingerprint. The relay, the fingerprint and three fixtures were all assumed to pre-exist. Had the fixtures not been reconstructible from a clip this would have cost the window outright.
2. **Two undeclared transitive dependencies.** `t33-service-fixture.py` imports `ts-pcr-fixtures.py`, and the arm script needs `t33-inject-condition.py` and `t33-partA-arm.sh`. A host provisioned with only the named scripts fails on the first fixture.
3. **The fixture cut used `-P until --seconds` and produced the whole 745 MB clip.** A file source is read as fast as the disk allows, so the wall-clock limit never binds. This is already a rule in [`method-notes.md`](method-notes.md) and it was paid for a second time; the script now cuts by packet count and refuses a fixture outside a sane size band.
4. **A flag-only relay serves no fingerprint.** Started from `demo/relay/localhost.toml` the QUIC and `web.http` listeners share a port, so the fingerprint endpoint appears to be a property of the relay. Started from flags, `--server-bind` alone comes up healthy, logs `listening kind="quic"`, and serves no `/certificate.sha256` at all — the relay is fine and every client fails. It needs `--web-http-listen` explicitly.

**Method rule:** _a rehearsal that begins from a working directory somebody already set up has rehearsed the measurement and not the day. Start it from nothing, on a host that has never run it._

One result worth recording rather than treating as noise: on the `discontinuity` arm the grader reports `pcr_max_ms` of 95,443,492 — the 33-bit PCR wrap period expressed as an interval — while still scoring `pcr_over40 = 0`, because the signalled-discontinuity discount removes it. That is the corrected gate behaving as designed, and it is also a live demonstration of the limitation recorded below: it discounts by count, not by pairing each interval to its own flag.

**It passes unchanged on `3c0daa21b`, the build under test,** on a host that had never run it, from a fresh private copy of `lab/scripts/`, with a 120 s clip. All thirteen graded rows are `PASS`, with 0 continuity errors and no PCR interval above 40 ms. The clip is shorter than the 300 s soak, so the soak arm carried it once (806,954 packets exported, 801,941 paced): a soak needs a source longer than the arm. The raw export now meets the 481 ns accuracy check on the wrap, PMT-version and soak arms, 0 bad where `d518b61b` and `9d2a4f6e` failed every interval; on the discontinuity arm it fails 1,157 of 1,158 PCRs, and the pacer leaves 1. One run was made.

## Predicted at the IRD and the analyser, fixed before the window

Written from software measurements before any hardware result, so that the window tests them. The chain is the one above, at 1 s, on `moq-lite-06` unless stated.

1. **The feed fails the T-STD as a source.** None of the five off-air recordings to hand passes `ts-tstd.py`: TB overruns at the leak the HRD sets, audio that arrives after it decodes, several access units to a PES ([T45](test-45-live-tstd-remux.md)). A fault the tap shows is not the lane's.
2. **A service whose PMT is longer than one packet does not start.** The export writes its PMT into a single packet and exits on a longer one before writing anything ([T45](test-45-live-tstd-remux.md)). A playout service with many audio languages has one. Nothing below applies to such a feed until the export is fixed.
3. **In steady state the IRD locks and P1 is clean**, as on the broadcast clip ([T47](test-47-fixed-delay-export.md)): no continuity errors, PSI on time, a PCR every 25 ms within ±481 ns. The analyser will still report:
   - `PID_error` on sparse PIDs (SCTE-35, teletext) wherever its timeout is shorter than the source's own gaps, which the tap shows too;
   - arrival bursts of one 25 ms slot, as MDI delay factor and PCR overall jitter of that order, which an IRD's de-jitter buffer absorbs;
   - on an analyser that models the T-STD, video TB overruns wherever the multiplex runs faster than 1.2 × the video's HRD bitrate ([T45](test-45-live-tstd-remux.md)).
4. **PCR frequency offset within 30 ppm; drift rate on arrivals over 0.075 Hz/s.** While the clock follows the source it slews at exactly the limit, and its departures sit on a 1 ms timer grid, so the wire phase moves in 1 ms steps. Behind a source 4 ppm fast it settles after about 100 min, peaking 5 ppm past it while it spends the delay the lane gave back after the join ([T45](test-45-live-tstd-remux.md)).
5. **A publisher outage is input loss at the IRD, not a decoder fault.** The export writes nothing through the silence, so the IRD loses input and freezes or blanks, then resumes at the next keyframe. On `moq-lite-06` the PCR resumes advanced by the silence without `discontinuity_indicator`, which TR 101 290 counts as PCR repetition and discontinuity-indicator errors; on `moq-lite-07` the resume sets the flag and repeats PAT and PMT within two packets ([T13](test-13-downstream-grooming.md) § _Liveness_). An audio unit sent before the silence and decoded after it breaches the T-STD's 1 s residence ([T6](test-6-relay-resilience.md)).
6. **The TDT and TOT are the source's**, late by the end-to-end latency, about 2.3 s; an analyser that compares them with its own clock reports that offset.
7. **A video PID change reaches the IRD as two PMT revisions on the media-aware lane**, video absent for about 625 ms between them and the PCR moved to the first audio PID; on the passthrough lane as the source's one ([P2-o](#part-a-item-4-on-real-coded-video-p2-o-fixed-before-running)).
8. **Not predicted:** SMPTE 2038 and closed captions, since the one recording carrying them did not start (item 2), and an MPTS feed.

**Before the window, in order:** read the feed's PMT size (`tstables`); grade the tap with `ts-tstd.py` and TSDuck over an hour; replay the known-good file through the gateway (above); start the gateway hours before anyone reads PCR_FO or PCR_DR, log its clock through the window, and record the analyser's PCR measurement filter; set its per-PID timeouts from the tap's own gaps. In the window, P2-o's fixture and control into one IRD input through each lane, paced by `p2o-feed.py`, for item 7.

## Open

- **Where a fast source's surplus accumulates is unattributed.** The pacer reads on demand, so its cushion is blind to source-clock drift; the excess is somewhere upstream — pipe, exporter or relay — and nothing here instruments those. This bears on [T21](test-21-permanence-soak.md)'s memory question and on the monitoring design, not only on this arm.
- **The harness soak is 240 s against a 2 h criterion and a 72 h hardware protocol.** The rig is validated; the duration is not.
- **The corrected discontinuity gate discounts by count rather than pairing each interval to its own flag.** Sound while signalled events are rare, unsound on a splice-heavy feed.
- **The analyser's machine-readable export path is still unconfirmed** for a specific model, and that is the one Part B item that cannot be worked around on site.
