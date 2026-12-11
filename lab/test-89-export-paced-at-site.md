# T89: the media-aware export paced on its own PCR, at the receiving site without a groomer

**State: Parts A and B run. Criterion 3 is not met: `--mux-rate 0` reads worse than the groomed baseline, and the padded arm is undecided without the site's own readings. Lane 2 has run the padded arm since 12-11 (the author's call), so the site's readings of it decide whether it stays.**

## Objective

Since #10829, `moq export ts` releases the rebuilt multiplex in runs of up to seven packets on its PCR clock, and keeps PCRs flowing through holes in live media, so a sender can take it as it writes. Our report ([#9476](https://github.com/moq-dev/moq/issues/9476)) measured the export before it, without a groomer, at a 2.53× largest 10 ms burst and a 26.6 ms largest gap between datagrams, against 1.21× and 3.1 ms through our pacer; the maintainer asked for the receiving site's monitor and probe readings on the implementing build. This test answers whether the media-aware lane can drop `mpegts-pacer`, padded and unpadded (`--mux-rate 0`), as the site's equipment judges it.

## Environment

- Secondary host, the live contribution's group (25 Mb/s, one program: H.264, MPEG audio, teletext).
- Build: `moq-dev` `main` `0eb158eed` (contains #10829, #10873 and #10883), its own relay, `import ts --program 1` and `export ts --delay 2s --follow 10s --stitch`, as lane 2 runs (`ma-window.sh`, `GROOM=none`: the export into `tsp --realtime --buffer-size-mb 1 --max-input-packets 7 -O ip`, as the passthrough lane sends).
- Control: the same build through lane 2's pacer (`b1def85`, 1000 ms, `--track-clock`).
- Site arms: lane 2's SRT hand-off, unchanged, to the receiving site; its broadcast monitor (TagVS), IRD and VB330 MDI probe ("MoQ Test Feed 2 - Output").

## Procedure

**Part A, beside the lane (nothing at the site changes).** `ma-window.sh up` on spare ports (relays 4497–4499), three arms run together, on one host and the same content: no groomer padded, no groomer `--mux-rate 0`, and the control. Each is timed per datagram with [`lane-arrival.py`](scripts/lane-arrival.py) for 120 s, once every chain has run 30 s.

**Part B, at the site (after Part A's gate, with the site told beforehand).** Lane 2 moves to the build: groomed for a baseline hour, then no groomer padded, then `--mux-rate 0`, each for at least 2 h in the site's working hours, then back to its current build (`build.conf` kept beside). The site reads its monitor, IRD and probe for each arm. We read the probe's XML once at each arm's end (`iat_max`, `iat_avg`, `cc_errors`, `rtp_drops`, `bitrate`) and its alarm list once per arm.

## Pass criteria, fixed before running

1. **Gate to the site (A).** On both no-groomer arms: zero continuity errors; no inter-arrival gap over 40 ms (TR 101 290's PCR repetition limit); a largest 10 ms burst no worse than the unpaced export's 2.53×; on the padded arm, a mean rate within 0.5 % of the source's 25 Mb/s (the control's pacer runs at 26). Failing any, Part B does not run, and the result goes to the PR's issue instead.
2. **Reported (A).** Per arm, as #9476's table: the rate over 100 ms windows, the largest 10 ms burst against the mean, the largest gap, the null share and the PCR jitter against arrival, beside the control's and #9476's.
3. **The site's judgement (B).** Per arm, the site's TR 101 290 priority 1 and 2 alarms, PCR jitter, rate reading and IRD lock, and the probe's inter-arrival and drops, beside the baseline hour. The lane can drop its groomer if an arm raises no alarm, and no reading worse than the baseline's, that the site would act on.
4. **Safety (B).** An arm that loses the IRD's lock, or that the site asks to stop, ends at once, and lane 2 goes back to its current build.

## Results

### Part A: without a groomer the export holds its rate within 3.5 % over 100 ms, padded, where it ranged 25 % either side before; criterion 1 holds

| 120 s, the same content | No groomer, padded | No groomer, `--mux-rate 0` | Through the pacer | #9476, no groomer, before |
| --- | --- | --- | --- | --- |
| Mean rate | 25.06 Mb/s | 25.05 Mb/s | 26.00 Mb/s | 25.01 Mb/s |
| Rate over 100 ms windows | 24.3–25.9 Mb/s | 17.8–26.2 Mb/s | 25.5–26.5 Mb/s | 18.7–31.3 Mb/s |
| Largest 10 ms burst, against the mean | 2.27× | 2.14× | 2.23× | 2.53× |
| Largest gap between datagrams | 13.4 ms | 24.8 ms | 12.7 ms | 26.6 ms |
| Null packets | 0.3 % | 0 | 3.9 % |  |
| Continuity errors | 0 | 0 | 0 | 0 |
| PCR against arrival, peak to peak and 99th percentile | 6.10 and 2.37 ms | 6.28 and 2.25 ms | 2.53 and 0.75 ms |  |

Criterion 1 holds on both arms. The 10 ms burst does not separate them here: the pacer, 1.21× in #9476's run of one chain, reads 2.23× with three chains and the meter on one busy host, so that figure is the host's. The 100 ms rate and the largest gap are the export's own. The source fills its multiplex (0.3 % nulls), so unpadded it keeps its mean and varies over 100 ms as its content does. Its PCR is the source's, not regenerated, and arrives within 2.4 ms of its value at the 99th percentile; the pacer, which writes its own, within 0.75 ms. Whether the site's probe and IRD accept that is Part B's question.

### Part B: padded, the site's probe reads no worse than the groomed baseline; `--mux-rate 0` reads worse; criterion 3 is not met

Lane 2 ran each arm to schedule: groomed (65 min), no groomer padded (2 h), no groomer `--mux-rate 0` (2 h), then back to its current build. The probe's stream counters restart with the signal at each switch, so each reading at an arm's end covers that arm alone.

| Site's probe, at the arm's end | Groomed baseline | No groomer, padded | No groomer, `--mux-rate 0` |
| --- | --- | --- | --- |
| Rate, lowest and highest | 25.86–26.14 Mb/s | 24.90–25.23 Mb/s | 20.94–25.23 Mb/s |
| Largest inter-arrival gap, whole arm | 10.1 ms | 7.3 ms | 46.9 ms |
| Largest inter-arrival gap, last 20 min | 10.1 ms | 6.6 ms | 25.0 ms |
| RTP drops, continuity errors | 0, 0 | 0, 0 | 0, 0 |
| PIDs | 13 | 13 | 12: no null PID |
| Site's monitor | none reported | one PCR clock drift alert, 0.8 kHz, seen by the author; time and duration not recorded | none reported |

The `--mux-rate 0` arm reads worse than the baseline: its gaps reach 25 ms in steady state, as Part A's 24.8 ms, against the groomer's 10 ms, and its rate falls to 20.9 Mb/s. The probe keeps the largest gap, not its time, so whether the 46.9 ms, over TR 101 290's 40 ms PCR repetition limit, was the arm's start-up is not known. The padded arm reads as well as the baseline or better on every probe figure but its rate, which is the source's 25 Mb/s by design, where the groomer pads to 26. Its one alarm is the monitor's PCR drift, seen during the arm but not timed: 0.8 kHz is TR 101 290's 30 ppm of 27 MHz, against the 0.0 ppm Part A measured over 120 s, so the export holds no steady offset. Two readings fit and neither has been tested: an alarm the baseline raised and the monitor still showed, the baseline having started with a pacer restart, whose trim [T83](test-83-mixed-plane-pair.md) found at up to 29 ppm over 20 s windows after a start and raising this alarm; or a frequency estimate over minutes reading the padded arm's 6.1 ms PCR arrival jitter (6 ms over 200 s is 30 ppm). The site's priority 1 and 2 alarms, PCR jitter, rate reading and IRD lock for each arm were not recorded, and the probe's alarm export had not changed since November, so it could not place an alarm.

Criterion 4 held as far as it was read: no arm was asked to stop, and IRD lock was not recorded. Criterion 3 is not met; the lane kept its groomer until the author moved it to the padded arm. `--mux-rate 0` is not a candidate. Deciding the padded arm takes the site's readings for an arm and a measurement of the monitor's PCR frequency against the export's arrival jitter.
