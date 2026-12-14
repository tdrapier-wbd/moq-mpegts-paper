# Test 93: Selective TS export, in shadow beside lane 2

**State: run; criteria 1–3 and 5–8 pass, 4 fails only on its wording. On the pull request's build, `export ts --track` subscribes only to the selected tracks: nothing else crosses either relay hop, the PMT keeps the kept streams' PIDs and descriptors, and nothing kept loses a unit.**

## Objective

Upstream's TS export has subscribed to every track of a broadcast, so a receiving site that needs one language has paid for every elementary stream on the relay path ([moq#9533](https://github.com/moq-dev/moq/issues/9533)). [moq#11923](https://github.com/moq-dev/moq/pull/11923) `[unmerged]` adds `moq export ts --track`, which filters the catalog before subscribing and rebuilds the PMT and PCR from the streams that remain. Its author asks for the output PMT and the relay traffic on a multilingual feed with `--track video --track audio:lang=eng`. This test answers both on the live feed, and whether the export still carries every unit of what it keeps.

## Environment

The secondary, beside lane 2 and sharing nothing with it but the host and the live feed's multicast group, except the `lane` cell, which subscribes to lane 2's relay as one more reader. One build for relay, importer and exporter: the pull request's head as tested (`8029d7bb`), since the pull request changes the importer's catalog publication as well as the export. The live feed is one programme: AVC video on PID 0x6F (the PCR PID), MP2 on 0x79, AC-3 2.0 on 0x7B, teletext subtitles on 0x83, SCTE-35 on 0x8D–0x8F, every language `eng`. To make it multilingual, the shadow's input rewrites the AC-3's ISO 639 descriptor to `fra` in the PMT (`tsp -P pmt --audio-language fra:0:P0x7B`); nothing else changes.

## Procedure

`lab/scripts/t93-select.sh` starts a relay on loopback port 4721 (its `/metrics` on 9721) and an importer from the group through the relabelling, then runs one export at a time with `--delay 2s`, each cell with the source captured over the same interval through the same relabelling:

| Cell | Selection | Duration | Expected PIDs (besides PAT, PMT and SI) |
| --- | --- | --- | --- |
| `full` | none | 120 s | all seven, padded to the catalog's mux rate |
| `quest` | `--track video --track audio:lang=eng` | 120 s | 0x6F, 0x79 |
| `pr` | `--track video --track audio:lang=eng --track scte35` | 120 s | 0x6F, 0x79, 0x8D–0x8F |
| `fra` | `--track audio:lang=fra` | 120 s | 0x7B, and a PCR |
| `nomatch` | `--track lang=deu` | 30 s | none |
| `lane` | `--track video --track audio:lang=eng`, from lane 2's own relay (its `0eb158ee` importer, no relabelling) | 60 s | 0x6F, 0x79, 0x7B |

The relay's traffic is read from nftables counters on loopback datagrams from and to port 4721, at each cell's start, 20 s in and its end; this build's `/metrics` has no traffic counter. Only one export subscribes at a time, so egress is what the relay sends that export and ingress what the importer sends the relay (plus the export's acknowledgements). Steady state runs from 20 s in to the end, past the join's burst. `lab/scripts/t93-grade.py` grades each output: the PMT against the source's, packets, units, continuity and PCR intervals per PID, and the traffic per cell. `ts-pid-complete.py` checks each kept PID's units against the source.

## Pass criteria, fixed before running

1. **The PMT (the author's first question).** In `quest`, `pr` and `fra`, the output PMT lists exactly the expected elementary streams, each at its source PID with its source `stream_type` and descriptors (byte for byte), and a PCR PID that is listed or carries only PCR; the PAT lists programme 1. No excluded PID carries a packet.
2. **What is kept is whole.** In each selective cell, `ts-pid-complete.py` finds no missing unit on a kept PID outside the tail, no kept PID has a continuity error, and the PCR interval never exceeds 40 ms.
3. **The relay traffic (the author's second question).** Excluded tracks cross neither relay hop. In `fra`, the relay's steady-state egress and ingress are each under 10 % of `full`'s. In `quest` and `pr`, each is within 10 % of `full`'s scaled by the kept PIDs' share of `full`'s elementary-stream bytes. On this feed that share is about 99 %, so the saving there is reported beside the excluded PIDs' rate in the source, not graded: the windows' content varies by as much.
4. **The full export is unchanged.** `full` carries all seven elementary streams and pads to the catalog's mux rate within 0.1 %.
5. **No match.** `nomatch` is reported as it behaves (an error at start, or a programme with only PCR); it fails only on a panic or a hang past its duration.
6. **The deployed importer.** `lane` is reported: whether the pull request's export selects from a catalog the lane's importer wrote, with the PMT of criterion 1.
7. **Safety.** Every live unit's restart count is the same at the end as at the start, the host keeps over 2 GB available, and the nftables table holds counters only and is removed at the end.
8. **A constant-rate hand-off (supplementary, fixed after the main run and before its own).** A selection exports unpadded by default, and lane 2 hands the site a constant rate. Cell `cbr`, 60 s in a run of its own (`CELLS=cbr`): `--track video --track audio:lang=eng --mux-rate 25060160`, lane 2's rate. It passes if the output's rate is that rate within 0.1 %, with criterion 1's PMT and criterion 2's continuity, units and PCR interval.

## Results

One run of the six cells and one of `cbr`, December 2026, on `8029d7bb` `[unmerged]`. Relay traffic is steady state, from 20 s into the cell to its end.

| Cell | Output PMT (PCR PID) | Output rate | Relay ingress | Relay egress |
| --- | --- | --- | --- | --- |
| `full` | 0x6F, 0x79, 0x7B (`fra`), 0x83, 0x8D–0x8F (0x6F) | 25,060,160 b/s, 0.34 % nulls | 25.84 Mb/s | 25.82 Mb/s |
| `quest` | 0x6F, 0x79 (0x6F) | 24.80 Mb/s, unpadded | 25.60 Mb/s | 25.54 Mb/s |
| `pr` | 0x6F, 0x79, 0x8D–0x8F (0x6F) | 24.81 Mb/s, unpadded | 25.61 Mb/s | 25.54 Mb/s |
| `fra` | 0x7B (0x7B) | 0.28 Mb/s, unpadded | 0.226 Mb/s | 0.233 Mb/s |
| `nomatch` | none: exits 1 at once, `TS track selection matched no elementary stream in the first catalog` | — | 0.002 Mb/s | 0.002 Mb/s |
| `cbr` | 0x6F, 0x79 (0x6F) | 25,060,160 b/s, 1.27 % nulls | 25.57 Mb/s | 25.54 Mb/s |
| `lane` | 0x6F, 0x79, 0x7B, both `eng` (0x6F) | 25.0 Mb/s, unpadded | not measured | not measured |

1. **PMT: pass.** Every listed stream keeps its source PID, `stream_type` and descriptor loop byte for byte, and the PAT lists programme 1 on PMT PID 0x64. With the video excluded (`fra`), the PCR moves to the kept audio PID. No excluded PID carries a packet in any cell.
2. **What is kept is whole: pass.** `ts-pid-complete.py` finds no missing unit on any kept PID in any cell, continuity errors are zero on every PID, and the largest PCR interval is 25.0 ms everywhere.
3. **Relay traffic: pass.** In `fra` the relay's ingress is 0.87 % of `full`'s and its egress 0.90 %: the video, the MP2, the teletext and the splice tracks crossed neither hop. In `quest` and `pr`, ingress and egress are within 0.13 % of `full`'s scaled by the kept share (0.990). `quest`'s ingress saving, 0.240 Mb/s, matches the excluded PIDs' rate in `full`'s output, 0.241 Mb/s (AC-3 0.199, teletext 0.038, SCTE-35 0.005).
4. **The full export: fails as written, unchanged in substance.** It carries all seven streams and pads to 25,060,160 b/s, which is 0.24 % above the catalog's 25,000,000 b/s. The export adds 60,160 b/s to the recorded rate by design (its help text, and `main`'s before the pull request); against that documented rate the output is exact. The criterion missed the allowance.
5. **No match: pass.** The export refuses at start with the message above; nothing panics or hangs.
6. **The deployed importer: selects.** From lane 2's relay, whose catalog the `0eb158ee` importer wrote, the same selection keeps the video and both audio PIDs (both `eng` there) with their source descriptors, drops the teletext and splice PIDs, and misses no unit.
7. **Safety: pass.** No live unit restarted, the host kept over 12 GB available, and the nftables table was removed.
8. **A constant-rate hand-off: pass.** `--mux-rate` with a selection pads to the given rate exactly, the nulls taking the excluded tracks' place, with criterion 1's PMT and criterion 2's results.

## Conclusions

**The pull request does what it claims on the live feed: the export subscribes only to the selected tracks, the importer then sends the relay nothing else, and the output PMT lists exactly what is kept at its source PIDs and descriptors.** The saving on each relay hop equals the excluded tracks' rate. On this feed, video is 99 % of the bytes, so one language of two saves about 1 %; an audio-only selection carries 0.9 % of the full multiplex. A selection's default output is unpadded, so a constant-rate hand-off needs `--mux-rate`, which works.

**Limits.** Software, in shadow, one run per cell on one live feed whose second language is a relabelled PMT descriptor, not a second programme audio; the relay on loopback. No IRD has received a reduced PMT, and the cross-host relay path, the `--stitch` and `--follow` options lane 2 runs with, and a selection's behaviour across a publisher replacement were not exercised.
