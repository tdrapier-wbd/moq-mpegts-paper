# Test 94: SRT passthrough import and export, beside the chains they would replace

**State: Parts A and B run once (December 2026, `ee65af9da2`); write-up pending.**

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

## Part C: the site's edge and IRDs (planned)

Gate: Parts A and B pass, criterion 10 says which key length the edge will see, and the site schedules a window. Then `export srt --passthrough --connect` replaces one lane's `tsp -O srt` toward the site's edge, read on its IRDs and probe beside the baseline hour, as [T89](test-89-export-paced-at-site.md) Part B.

## Results

Run 1 graded; results to be written up.
