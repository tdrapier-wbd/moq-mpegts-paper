# Getting Started: One Transport Stream, End to End

Status: working draft. Layer: hands-on. Scope: two recipes on one machine, with released tools. Reads with: [Primer](primer.md), for how the transports work, and [Comparison](comparison.md), for how they compare.

**Contents**

- [In brief](#in-brief)
- [What you need](#what-you-need)
- [Recipe 1: MoQ](#recipe-1-moq)
- [Recipe 2: Segmented HTTP](#recipe-2-segmented-http)
- [Limits](#limits)

## In brief

**Over MoQ and over segmented HTTP, released tools carry a live transport stream from a UDP feed to a constant-rate UDP output an IRD can read** ([Recipe 1](#recipe-1-moq), [Recipe 2](#recipe-2-segmented-http)). The MoQ lane carries the source's own packets on the source's schedule; the segmented lane's output goes through a pacer. The recipes show each path working; they measure nothing ([Limits](#limits)).

## What you need

**Tested on macOS with these versions:**

| Tool | Version | For |
| --- | --- | --- |
| `moq` (crate `moq-cli`) and `moq-relay` | 0.22.2 and 0.22.1 | the MoQ publisher, subscriber and relay |
| `mpegts-pacer` | 0.1.1 | pacing the segmented lane's output (Recipe 2) |
| TSDuck (`tsp`) | 3.45 | reading and sending UDP, HLS packaging and receiving, the check |
| Python 3 | any recent | a static HTTP origin |

With a Rust toolchain installed, the MoQ tools and the pacer build in a few minutes:

```bash
cargo install --locked moq-cli@0.22.2 moq-relay@0.22.1
cargo install --locked --git https://github.com/tdrapier-wbd/mpegts-pacer --tag v0.1.1 mpegts-pacer
```

**The feed** is a live, constant-rate, single-programme transport stream arriving as UDP on port 5000 of this machine; each recipe sends its output to `127.0.0.1:5002`. A real feed usually arrives as multicast: give `tsp -I ip` its group and port, with `--local-address` set to the address of the interface that receives it, and send the output to the IRD's group the same way, through the interface that faces it.

Every command runs in `/tmp/gs` (`mkdir -p /tmp/gs && cd /tmp/gs`). Open four terminals there, and start each recipe's commands in order, one a terminal. **The check** is shared: it waits for the output, records 15 s of it, then grades the recording:

```bash
tsp -I ip 5002 -P until --seconds 15 -O file out.ts
tsp -I file out.ts -P continuity -P pcrverify --absolute --jitter-max 13 -O drop
```

Expect no continuity line and `0 with jitter > 13`: every PCR within about 500 ns of where its byte position puts it, TR 101 290's accuracy limit. This judges PCR values against bytes; arrival timing is judged where the IRD receives the feed (`pcrverify` on its UDP input).

To keep a file instead, end the recipe's output command at `> received.ts` in place of its sender, and skip the check.

## Recipe 1: MoQ

**This is MoQ's passthrough lane** ([Comparison](comparison.md) §11): the publisher carries the multiplex whole, every 188-byte packet verbatim and null packets included, and the subscriber writes the same bytes back out, paced on the source's own PCR `--delay` behind it, so no other pacer follows it. A constant-rate source therefore comes out at its own rate; a variable-rate one comes out variable, since this lane takes no `--mux-rate`. Without `--passthrough` on both ends it is the media-aware lane, which rebuilds the multiplex from its elementary streams.

**Terminal 1, the relay.** It generates a self-signed certificate for `localhost` and lets any anonymous session publish and subscribe under `anon`, so keep it to a test machine:

```bash
moq-relay --listen '[::]:4443' --listen-tls-generate localhost --auth-public anon
```

**Terminal 2, the check** (above).

**Terminal 3, the subscriber.** It waits for the broadcast `demo` and sends it on 2 s behind the source. Without `--initial-input-packets 7`, `tsp` would hold half its 16 MB buffer before sending anything, then send it in one burst:

```bash
moq --connect https://localhost:4443/anon --connect-tls-insecure \
  export --broadcast demo ts --passthrough --delay 2s \
  | tsp --realtime --initial-input-packets 7 -O ip 127.0.0.1:5002
```

**Terminal 4, the publisher.** It reads the feed:

```bash
tsp -I ip 5000 -O file \
  | moq --connect https://localhost:4443/anon --connect-tls-insecure import --broadcast demo ts --passthrough
```

`--connect-tls-insecure` skips certificate checks: fine for a self-signed relay here, nowhere else. Once the check has run, stop everything with Ctrl-C.

## Recipe 2: Segmented HTTP

**Terminal 1, the origin.** Any static HTTP server will do:

```bash
mkdir -p hls && cd hls && python3 -m http.server 8090 --bind 127.0.0.1
```

**Terminal 2, the check** (above).

**Terminal 3, the packager.** It reads the feed and cuts it into 2 s segments behind a live playlist of the latest six:

```bash
tsp -I ip 5000 -O hls hls/seg.ts --playlist hls/index.m3u8 --duration 2 --live 6
```

**Terminal 4, the receiver.** Start it once `hls/index.m3u8` exists, a few seconds in; it follows the playlist from its newest segment. Segments arrive in bursts, and the packager starts each with a PAT and a PMT so that it can be decoded on its own ([Comparison](comparison.md) §2), so `mpegts-pacer` holds a cushion, pads to a constant rate, `auto` measuring the content rate and adding 15 % headroom, and restamps each PCR from its byte position:

```bash
tsp -I hls --live http://127.0.0.1:8090/index.m3u8 -O file | mpegts-pacer 127.0.0.1:5002 auto
```

The pacer is needed only where the receiver holds the stream to broadcast timing: an IRD, or a hand-off monitored against TR 101 290. A recorder, transcoder or software player takes the receiver's output as it is.

Once the check has run, stop everything with Ctrl-C, and clean up with `rm -rf /tmp/gs`.

## Limits

**The check tests interoperability, not conformance**: the rest of TR 101 290, and the pacing of a production output ([Architecture](architecture.md) §4), go unexamined. One machine, no loss, no congestion and one feed exercise none of what the paper measures: latency, redundancy, behaviour under loss, or capacity. Those results, and the conditions under which they hold, are in [Evidence](../lab/evidence.md).

The commands were tested with one synthetic feed of one video and one audio stream; what each lane does with a real feed's SI tables, data streams and scrambled content is in [Comparison](comparison.md) §2.
