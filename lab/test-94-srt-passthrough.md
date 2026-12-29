# Test 94: SRT passthrough import and export, beside the chains they would replace

**State: Parts A and B run (December 2026, `ee65af9da2`), the steady state twice: fidelity, import behaviour and encryption pass; the caller-mode export's timing is within today's chain's tolerance, the listener-mode export releases slightly larger 10 ms bursts in both runs, and a caller-mode export exits when its receiver leaves. On late-December `main` (run 3) the export negotiates AES-256 in both modes and a listener refuses a shorter key; a caller given no key length still offers AES-128.**

## Objective

The maintainer asked us to try `moq import srt --passthrough` and `moq export srt --passthrough` with broadcast equipment and share a working example ([moq#12041](https://github.com/moq-dev/moq/issues/12041)). Both carry a whole multiplex's 188-byte packets over SRT ([moq#11905](https://github.com/moq-dev/moq/pull/11905)). Each would replace a chain we run today:

- **Import.** The contribution arrives over SRT. Our publishers take it as SRT listener, then a loopback multicast group, then `import ts --passthrough`. `import srt --passthrough` would be one process. The question is whether it publishes the same bytes, and how it behaves when the caller restarts, reconnects while its old session is still open, sends no stream ID or encrypts.
- **Export.** A hand-off to a site's SRT edge runs as `export ts --passthrough`, then `tsp -O srt`. `export srt --passthrough` would be one process. The question is whether it delivers the source's bytes, and whether it releases them no worse in time than today's chain, since an IRD locks on PCR arrival, not on byte accuracy ([T89](test-89-export-paced-at-site.md)). The site's edge uses AES-256, and `moq`'s SRT caller advertises AES-128, so which key length a caller-mode export gets is part of the question.

Part C, on the site's edge and IRDs, waits on Parts A and B and on the site's schedule.

## Environment

- **Build:** `main` at `ee65af9da2` (12-16, carries moq#11905; unreleased, as `moq` 0.22.3 predates it), for the relay, importers and exporters. libsrt peers: TSDuck 3.44's SRT plugin (`tsp -I srt`, `tsp -O srt`) and `srt-live-transmit` 1.5.4.
- **Hosts:** the tertiary runs everything but two SRT callers, which run on the primary and read its loopback group, as the standing publisher does. Nothing standing is touched.
- **Source:** the live contribution, 25 Mb/s constant rate with no null PID, one programme of seven elementary streams.
- **Relay:** `moq-relay` on loopback on the tertiary, port 4740, congestion control pinned to `bbr`.

## Procedure

`lab/scripts/t94-srt.sh` sets each host up and down; `lab/scripts/t94-events.sh`, from the laptop, runs the events and stamps them into `events.txt` on the tertiary. Everything runs in one launch, about 45 minutes.

**Source.** On the primary, two `tsp -O srt` callers (latency 2,000 ms, as the contribution's) read the group and dial the tertiary:

- `grp` (port 9400) feeds `tsp -I srt --listener`, then a loopback group, then `import ts --passthrough`, broadcast `t94.grp`: the production chain, the control.
- `srt` (port 9401) feeds `import srt --listen --passthrough`, broadcast `t94.srt`: the subject.

**Steady state, 20 minutes, all cells at once.** The source is captured from the group on the tertiary (`src.ts`). For the import, `export ts --passthrough --delay 2s` writes each broadcast to a file (`a-srt.ts`, `a-grp.ts`). For the export, five arms read `t94.grp` and end on loopback UDP, each with a capture (`tsp -P file`) and the arrival meter (`lane-arrival.py`) on all five ports at once:

| Arm | Chain | Role |
| --- | --- | --- |
| `S0` | group, `tsp -O srt` caller, `tsp -I srt` listener | positive control: the source after one SRT hop, no MoQ |
| `X0` | `export ts --passthrough --delay 1s` piped to `tsp -O srt` caller, `tsp -I srt` listener | comparator: today's chain |
| `X1` | `export srt --passthrough --connect … --latency 1s`, `tsp -I srt` listener | subject: we dial, as the site's edge needs |
| `X2` | `export srt --passthrough --listen … --latency 1s`, `tsp -I srt` caller | subject: the receiver dials |
| `N0` | group, `tsp -O ip`, `t94-clump.py` (each 100 ms of datagrams sent at once) | negative control: a known 100 ms clump |

SRT latency is 1,000 ms on every export arm, which `export srt` takes as its MoQ delay, matched by `X0`'s `--delay 1s`.

**Events, after the steady state.** A follower, `export ts --passthrough --delay 2s --follow 30s --stitch` on `t94.srt` (each SRT connection publishes under a new identity, which `--follow` alone treats as a replacement and ends on), piped to `t91-meter.py` (gaps over 100 ms, Unix-timed), runs through A2 and A3.

- **A2, caller restart:** the primary's `srt` caller is stopped, then started again 10 s later.
- **A3, reconnect beside a stale session:** the tertiary drops the `srt` caller's datagrams by source port (`iptables`), so its session goes silent without closing. A second caller starts at once from a new port; after 30 s the rule is removed and the first caller ended.
- **A4, stream IDs:** five callers from the group on the tertiary, each to a fresh listener of its own on loopback (`t94.sid1`–`t94.sid5`), so a finished broadcast cannot linger into the next case: no stream ID, an empty one, a bare `foo`, `#!::m=publish`, `#!::m=request`. A 5 s export of each case's broadcast, 3 s after its caller starts, reads whether it published.
- **A5, import encryption:** as A4, four listeners with `MOQ_SRT_PASSPHRASE` (`t94.enc1`–`t94.enc4`), called with the passphrase at AES-256, at AES-128, a wrong passphrase, and none.
- **B2, receiver restart:** `X1`'s listener is stopped and started 10 s later; then `X2`'s caller likewise.
- **B3, export encryption:** `export srt --passthrough --connect` with `MOQ_SRT_PASSPHRASE`, to an `srt-live-transmit` listener set to the passphrase and `pbkeylen=32` (the site's AES-256), at libsrt debug logging, for 20 s; then the same export in listener mode, called by `srt-live-transmit` at `pbkeylen=32`.

Passphrases are generated on the tertiary into a 0600 file, never printed, and deleted at the end.

## Pass criteria, fixed before running

1. **Import fidelity.** `ts-passthrough-identity.py` finds `a-srt.ts` and `a-grp.ts` to be `src.ts`'s own bytes: no foreign packet, no gap after the first matched packet outside the last 5 s, each spanning at least 19 minutes. If `src.ts` itself shows a continuity error in the window, the criterion is void for that span, not failed.
2. **Caller restart (A2).** The importer stays up, and `t94.srt` carries media again within 5 s of the caller's return. The follower's gap and whether it carries on are reported. It fails on the importer's exit, or on no media 30 s after the return.
3. **Stale session (A3).** The second caller's feed replaces the silent one within 10 s of its start, with the importer up throughout; the follower's gap is reported. It fails on no replacement within 30 s, or on the importer's exit.
4. **Stream IDs (A4).** The first four callers publish to their listener's broadcast; `#!::m=request` is refused, and its listener stays up.
5. **Import encryption (A5).** Both callers with the passphrase publish, and the other two are refused with their listeners up.
6. **The timing grade's controls.** `N0` reads a PCR-against-arrival peak to peak of at least 80 ms and a largest gap of at least 90 ms; `S0` reads no gap over 40 ms and no continuity error. If either fails, criteria 8 and 10's timing are void.
7. **Export fidelity.** `ts-passthrough-identity.py` finds the `X1` and `X2` captures to be `src.ts`'s bytes, as in criterion 1, with no continuity error after their first second.
8. **Export timing.** On each of `lane-arrival.py`'s figures (PCR against arrival, peak to peak and 99th percentile; largest inter-arrival gap; largest 10 ms burst against the mean; lowest and highest 100 ms rate), `X1` and `X2` are no worse than `X0` by more than 10 % or 0.5 ms, whichever is larger, and neither has a gap over 40 ms (TR 101 290's PCR repetition limit, read at arrival). `S0`'s figures are reported beside them.
9. **Receiver restart (B2).** `X2` serves the new caller within 5 s. `X1` passes if it dials the returned listener within 15 s, or if it exits with an error naming the cause; which one is reported, since an exit puts a supervisor in the hand-off.
10. **Export encryption (B3).** Both directions connect to an AES-256 libsrt peer and deliver media; the key length each negotiated is reported from libsrt's log. A refused connection fails the criterion and goes upstream with the log.
11. **Safety.** Only the two callers run on the primary, every live unit's restart count is unchanged at the end, the `iptables` rule is gone, and the tertiary is stopped.

**Run 2, the steady state alone** (`EVENTS=0`), on the same build, hosts and arms, after run 1 failed criterion 8 by a few milliseconds. Criteria 1, 6, 7, 8 and 11 apply unchanged. A figure on which `X1` or `X2` exceeds `X0`'s tolerance in both runs is a difference of the exporter's; one that exceeds it in one run only is read as run-to-run variation, and criterion 8 then rests on Part C.

**Run 3, export key length (B3 again)**, on a `main` build with a caller's `--pbkeylen` and a listener's minimum, on the tertiary alone: `lab/scripts/t94-b3k.sh` imports `contrib-10m.ts` (no primary needed) and runs six cells of 10 s, each against an `srt-live-transmit` peer at debug logging. Caller mode, to a listener at `pbkeylen=32`: K1 `--pbkeylen 32`; K2 no key length; K3 `?pbkeylen=32` in the URL. Listener mode: K4 `--pbkeylen 32`, called at `pbkeylen=32`; K5 `--pbkeylen 32`, called at `pbkeylen=16`; K6 no key length, called at `pbkeylen=32`. Criterion 10 is replaced by: K1, K3, K4 and K6 deliver media with a 32-byte key in either log; K5 is refused during the handshake and delivers nothing. K2's key length is reported, not graded (AES-128 is the documented default). Criterion 11 applies to the tertiary.

## Part C: the site's edge and IRDs (planned)

Gate: Parts A and B pass, criterion 10 says which key length the edge will see, and the site schedules a window. Then `export srt --passthrough --connect` replaces one lane's `tsp -O srt` toward the site's edge, read on its IRDs and probe beside the baseline hour, as [T89](test-89-export-paced-at-site.md) Part B.

## Results

Run 1: the steady state ran its 20 minutes, then every event. Criteria 1–7, 10 and 11 pass; 8 and 9 fail. Run 2, the steady state alone, passes criteria 1, 6, 7 and 11 again (19,929,871 packets per import capture, the same reading); criterion 8 is graded across both runs below.

| # | Criterion | Run 1 |
| --- | --- | --- |
| 1 | Import fidelity | **Pass.** `a-srt.ts` and `a-grp.ts`: 19,919,108 packets each (about 20 minutes), the source's own bytes in order, no gap, no foreign packet, no continuity error; `src.ts` none either |
| 2 | Caller restart (A2) | **Pass.** The importer stayed up; the caller's shutdown ended the ingest (`serving the finished broadcast`, 30 s linger), and the returning caller published again on the same path when it connected. The follower took the replacement 2.6 s later and carried on: a 14.3 s gap for a 13.7 s absence, one continuity error per PID at the seam |
| 3 | Stale session (A3) | **Pass.** The second caller published 1.2 s after its predecessor went silent; the follower switched to it 3.5 s after, with a 1.5 s gap. The silent session closed at SRT's 5 s idle timeout and logged its ingest ended while the second went on publishing the path; the follower saw no further gap to the end |
| 4 | Stream IDs (A4) | **Pass.** No ID, an empty one, `foo` and `#!::m=publish` each published (13–15 MB in 5 s); `#!::m=request` published nothing; every listener stayed up |
| 5 | Import encryption (A5) | **Pass.** Callers with the passphrase published at AES-256 and at AES-128 alike; the wrong passphrase and none published nothing; listeners up. A listener has no minimum key length |
| 6 | Timing controls | **Pass.** `N0`: PCR against arrival 102.5 ms peak to peak, largest gap 100.7 ms. `S0`: largest gap 18.8 ms, no continuity error |
| 7 | Export fidelity | **Pass.** `X1`, `X2` (and `S0`, `X0`): the source's bytes, no gap, no foreign packet, no continuity error |
| 8 | Export timing | **Fail** on one figure, `X2`'s 10 ms burst, over the tolerance in both runs; `X1` passes: below |
| 9 | Receiver restart (B2) | **Fail** on `X1`; `X2` passes: below |
| 10 | Export encryption (B3) | **Pass**, with a silent downgrade on `ee65af9da2`; on `main` (run 3) **pass**, a caller choosing AES-256 and a listener refusing a shorter key: below |
| 11 | Safety | **Pass.** Only the callers ran on the primary, its units' restart counts are unchanged, the rule is gone, the tertiary is stopped |

**Export timing (criterion 8).** `lane-arrival.py` over each 1,200 s steady state, all five arms at once:

| Arm | Run | PCR p-p (ms) | PCR p99 (ms) | Largest gap (ms) | 10 ms burst (× mean) | 100 ms rate (Mb/s) |
| --- | --- | --- | --- | --- | --- | --- |
| `S0` one SRT hop | 1 | 13.64 | 0.85 | 18.8 | 2.48 | 22.4–27.7 |
|  | 2 | 16.25 | 0.83 | 23.5 | 2.78 | 20.4–29.4 |
| `X0` today's chain | 1 | 4.28 | 1.35 | 7.3 | 1.39 | 24.4–25.6 |
|  | 2 | 3.53 | 1.34 | 4.8 | 1.26 | 24.3–25.6 |
| `X1` export, caller | 1 | 3.26 | 1.29 | **9.4** | 1.52 | 24.5–25.5 |
|  | 2 | 3.24 | 1.29 | 4.8 | 1.28 | 24.4–25.6 |
| `X2` export, listener | 1 | **7.04** | 1.30 | 7.6 | **1.56** | 23.9–26.3 |
|  | 2 | 2.99 | 1.28 | **5.6** | **1.46** | 24.4–25.6 |
| `N0` 100 ms clump | 1 | 102.50 | 48.87 | 100.7 | 10.49 | 0.1–50.6 |
|  | 2 | 106.97 | 48.84 | 100.8 | 10.36 | 0.2–50.1 |

Each run's `X0` sets its limits: 4.78 ms, 1.85 ms, 7.8 ms, 1.53× in run 1; 4.03 ms, 1.84 ms, 5.3 ms, 1.39× in run 2; a rate within 10 % in both. The controls pass in run 2 as in run 1. Figures over the limit are bold. Only `X2`'s 10 ms burst exceeds it in both runs, so by the rule fixed for run 2 it is the exporter's: in listener mode, the busiest 10 ms window over 20 minutes holds about 15 % more than today's chain's (45.5 KB against 39.5 KB in run 2). `X1`'s gap and `X2`'s peak to peak and gap each exceed in one run only, which reads as run-to-run variation. In run 2, `X1` falls within `X0`'s tolerance on every figure. No arm comes near the 40 ms gap limit, and both subjects are smoother than `S0` on every figure but the 99th percentile. So a caller-mode export releases as tightly as today's chain. A listener-mode export bunches slightly more, but much less than one plain SRT hop does. Whether an IRD notices is Part C's question.

**Receiver restart (criterion 9).** `X2` served the returning caller within 5 s (25.0 Mb/s, largest gap 2.4 ms). `X1` neither redialled nor exited with an error: when its listener stopped, the exporter took SRT's shutdown, logged the connection and its MoQ session closed at `INFO`, and exited (the rig did not record the exit status). A caller-mode hand-off therefore needs a supervisor that restarts it on any exit, not on failure only.

**Export encryption (criterion 10).** Both directions connected to a libsrt peer set to `pbkeylen=32` and delivered media. In caller mode libsrt logged `SndKeyLen=16`: the AES-256 listener ran AES-128 without an error on either side, as `moq-srt`'s caller always advertises AES-128. In listener mode the key length is in neither log; `kodecs-srt` follows the caller's. Reported in [moq#12395](https://github.com/moq-dev/moq/issues/12395).

**Run 3, key length on `main` `0696908f5`.** Every cell met run 3's criterion. K1 (`--pbkeylen 32`) and K3 (`?pbkeylen=32`) connected as AES-256: libsrt logged `SndKeyLen=32`, and the export `key_size="aes-256"`. K2, with no key length, still connected to the AES-256 listener as AES-128 (`SndKeyLen=16`), as documented. In listener mode K4 and K6 delivered with the libsrt caller at `pbkeylen=32` and both key-material states `SECURED`; neither log prints the length, which the caller sets and the listener follows. K5's caller at `pbkeylen=16` was refused in the handshake (libsrt: `REJECT ... ERROR:UNSECURE`; the export: `the caller does not encrypt, or its AES key is shorter than the minimum`), about a thousand times in its 10 s, and nothing arrived. Each delivering cell ran at the clip's 9.95 Mb/s with a largest gap of 3.1 ms. The six receiver logs hold the passphrase only redacted. So the export can meet an AES-256 edge in either mode, but only when told to in caller mode: a site's key length has to be configured on both ends.

## Corrections

The procedure said the passphrases were never printed. `srt-live-transmit` echoes its URLs, so B3's two receiver logs held the single-use passphrase. The archived copies are redacted and the rig now filters both logs. Rule: a third-party tool that takes a secret in a URL gets its output filtered, whatever the rig prints itself.
