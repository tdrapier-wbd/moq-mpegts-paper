# ST 2022-7 over SRT: trial procedure for the receiving site (draft)

**Draft, not handed over.** It is sent once T90's Part B has passed on our own hosts, with the values in angle brackets filled in.

We send the feed to you twice, as two SRT streams from two independent chains. Each SRT stream carries RTP: one RTP packet (RFC 2250, seven transport stream packets) in each SRT packet, and the two streams carry identical RTP packets, header and payload, under the same SSRC. So anything that passes the RTP packets through unchanged can merge the two as an ST 2022-7 pair, and anything that unwraps the transport stream and wraps it again cannot. This trial checks that your tx edge passes them through, and that your IRD merges them.

## What we send

|  | Leg A | Leg B |
| --- | --- | --- |
| From | our primary, `<leg-a-address>` | our secondary, `<leg-b-address>` |
| SRT | caller to your listener `<port-a>`, latency `<ms>`, `<passphrase or none>` | caller to `<port-b>`, the same settings |
| Inside | RTP, payload type 33, SSRC `<ssrc>`, about 25.2 Mb/s with headers (a 25.000 Mb/s transport stream) | identical |

The two legs share only the contribution itself. Either may stop, restart or lose packets without the other noticing.

## What we need to know first

1. Your tx edge version, and whether it can (a) output each SRT input's RTP packets unchanged, as RTP, with its header passthrough, and (b) merge two SRT inputs as a 2022-7 pair itself.
2. How your IRD's two 2022-7 inputs connect: one network, two networks or VLANs, unicast or multicast, and their addresses and ports.
3. The IRD model and firmware, and the largest delay between its two inputs it will merge (its skew window).
4. A time window for the trial, and who on your side can watch the IRD when we fail a leg on purpose.

## Configuration

Set on tx edge, for both configurations: **null-packet removal or replacement off**, no re-multiplexing, no PCR re-stamping, the same SRT latency on both inputs. Any of these changes the packets on one leg and breaks the pair.

- **Configuration 1, the IRD merges.** SRT input A out to the IRD's first input and SRT input B out to its second, each as RTP with the header passed through. The IRD in 2022-7 mode.
- **Configuration 2, tx edge merges.** Both SRT inputs into one 2022-7 protected input on tx edge, its output to one IRD input.

Configuration 1 tests your IRD's 2022-7; configuration 2 tests tx edge's. Run 1 first if the IRD supports it.

## Steps

1. **Each leg alone.** With only leg A connected, the IRD locks and decodes; then leg B alone. tx edge shows RTP arriving with no sequence gaps.
2. **Both legs.** The IRD (or tx edge) shows both paths present and merging, and the delay between them inside its window.
3. **Soak, 72 hours,** beside the contribution you receive today, untouched, as the control.
4. **Failures, at agreed times.** We fail one leg at a time and tell you which and when: its export stopped and restarted; its SRT path blocked for 3 s, then for 30 s; its relay restarted; its import restarted. Then the same on the other leg. 10 minutes apart.
5. **Report** what you saw: per event, anything on the decoded output, the IRD's TR 101 290 log, its 2022-7 counters per path, and tx edge's per-input statistics.

## What passes

The IRD reports both paths present and merging. Over the 72 hours it logs no TR 101 290 priority 1 or 2 error that the control does not also show. No failure of one leg shows on the decoded output or in the IRD's error log; its 2022-7 counters show the other path covering it.
