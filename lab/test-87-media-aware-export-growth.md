# T87 — The media-aware export's memory growth, profiled

**State: criteria fixed; the 12 h run is under way.**

## Objective

On the hand-off, the media-aware export grows in both runs of [T83](test-83-mixed-plane-pair.md) Part E's soak, at a rate that falls from about 85 MB an hour over its first 6 h to 15–25 MB an hour in its second day without reaching zero, where the passthrough export beside it grows under 1 MB an hour. [T67](test-67-import-step-restart.md) put the passthrough export's smaller growth in the default allocator, not in held allocations. This asks where the media-aware export's growth lies, in the allocator or in what it holds, and whether following republishes causes it. The answer decides what an upstream report states, and whether the lane's remedy is a memory limit, a periodic restart or a fix.

## Environment

- The primary host, on the live feed's loopback multicast group. Three shadows side by side, each with its own relay on loopback; none touches a standing unit.
- `moq-dev` `7c05013e`, the hand-off window's build: its default build, and the same commit with upstream's `jemalloc` feature (`moq-relay/jemalloc`, `moq-cli/jemalloc`), built with symbols and line tables so the profiles symbolise.
- Each chain is the window's without its pacer: `import ts --program 1`, then `export ts --delay 2s` into a tap that counts packets, on `moq-lite-07-wip`.

| Arm | Build | Export |
| --- | --- | --- |
| G | default | `--follow 10s --stitch`, as the window |
| J | `jemalloc`, sampling one allocation per 64 KiB from startup, a heap profile every hour | as G |
| N | default | without `--follow` and `--stitch`: a republish ends it, and its supervisor restarts it |

## Procedure

[`t67p-heap.sh`](scripts/t67p-heap.sh) runs arms J and G, and [`t67p-shadow.sh`](scripts/t67p-shadow.sh) arm N, for 12 h, each sampling resident memory every 10 minutes; from 9.6 h, with T67's verification shadows beside them oversubscribing the host, at nice 10, below its live units (EG5 voids an arm that fell behind):

```bash
IMPORT='--program 1' EXPORT='--follow 10s --stitch' LAT=2s \
	bash t67p-heap.sh <jemalloc bin dir> <default bin dir> <out> 12
IMPORT='--program 1' EXPORT= LAT=2s PORT=4826 \
	bash t67p-shadow.sh <default bin dir> <out>/N 12
```

## Criteria

Fixed before the run. Growth is measured from the first hour to the end, as a rate over a span without a restart: a restarted export's series is split, and spans under 3 h are dropped.

- **EG1, reproduction.** Arm G's export grows at least 15 MB an hour, about a third of the lane's over the same hours (47 MB an hour from 1 h to 12 h, in both runs). Otherwise the shadow does not reproduce the lane, the pacer and the window's relay become the suspects, and EG2–EG4 are inconclusive.
- **EG2, the allocator.** If arm J's export grows by less than half of arm G's, the default allocator accounts for most of the growth.
- **EG3, attribution.** If arm J's export's sampled heap grows by at least 70 % of its resident growth, the growth is held allocations, and the stacks that grew most between the first and last profiles are reported. Otherwise it is overhead in the allocator itself.
- **EG4, following.** If arm N's export grows by less than half of arm G's, the follow-and-stitch path accounts for most of the growth.
- **EG5, the profile costs no media.** Each arm's taps count the same packets in and out, the difference holding within twice arm G's range after the first hour. An arm whose export falls behind is void.

## Results

Pending.
