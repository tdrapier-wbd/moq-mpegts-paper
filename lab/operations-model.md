# Desk analysis — NOC alarms and the shape of an SLA

**Type:** desk design, not a rig experiment. Nothing here is measured; it maps signals the tools already emit, and measurements already made, onto what a broadcast NOC alarms on and what a service agreement for primary distribution could commit to. It serves the _operations_ milestone in the [lab README](README.md): a platform a NOC can monitor and support under an SLA. The probes and runbooks it builds on are designed in [Architecture](../docs/architecture.md) §9.

**State:** draft. No alarm below reaches a NOC today, and no SLA figure can be quoted (§2).

## 1. The alarm map

A NOC alarms on the service, in its own terms. The table maps each alarm it would raise to the signal that exists today, and to what is missing before the alarm can be raised unattended. _Tap_ is a passive TSDuck reader of the feed the publisher receives, on our hand-off hosts, whose TR 101 290 counts, programme clock, rates and datagram arrival are scraped into Prometheus with the relays' `/metrics`.

| Alarm (severity) | Signal today | Missing |
| --- | --- | --- |
| **No signal at ingest** (critical) | tap: feed present, TS rate | an alert rule |
| **TR 101 290 P1 / P2 at ingest** (critical / major) | tap: errors per check and priority over 15 s; importer: counts of the P1 set and most of P2 at ETSI's limits, one log line of totals whenever one moves, `PCR_accuracy_error` excepted ([ledger](upstream-contributions.md), _TR 101 290 counters at ingest_) | an alert rule; the importer's counts as metrics, not log lines |
| **Programme clock stopped** (critical) | tap: PCR advance per second, 0 when stopped | an alert rule, at the repetition limit plus the edge's cushion (Architecture §9.1) |
| **Elementary stream dead, P1 clean** (critical) | the export's per-stream rows of units and quiet time, logged; [T27](test-27-liveness-detector.md)'s detector, a rig | a series per PID, and per-stream thresholds learned at the monitoring point (Architecture §9.1) |
| **Relay not serving** (critical) | relay: `accept_stalled_seconds`, `sessions_failed`, `panics`; process memory | a probe that completes a session and reads media back (Architecture §9.1, _relay liveness_) |
| **Path redundancy lost** (major) | importer logs, read into `MoqRelayPathDown`; relay route withdrawals | delivery: the rule exists, nothing sends it |
| **Delivery degrading on a path** (minor) | relay: lost over sent wire bytes, groups skipped past a subscriber's latency budget, time blocked on congestion window and pacer | a baseline to set thresholds against (P1-j) |
| **Hand-off output faulty** (critical) | the receiving site's own probe on the UDP it receives; the kit's `status` and journal ([T88](test-88-unaided-receiver-install.md)) | the kit's health exported; the site's readings shared |
| **Receiver refused** (major) | relay: sessions refused, by reason; each token's expiry, known when issued | an alert rule; a reminder before a token lapses |
| **Unexpected build** (minor) | none | a build-info series on relay and importer |

Three things cut across the table:

- **Delivery.** Prometheus evaluates two rules (path down, watcher stale) and has no Alertmanager, so nothing reaches anyone. A NOC's existing alarm manager takes alarms by SNMP trap or webhook; Alertmanager does the second natively and the first through a gateway. This is configuration, not research.
- **Severity follows the contract, not the layer.** Every alarm that means picture or sound lost at the IRD is critical whatever produced it. A dead elementary stream under a clean TR 101 290 P1 is the case a transport-layer NOC misses ([Evidence](evidence.md) §3.12), so it ranks with loss of signal, not below it.
- **Attribution.** The same checks at ingest and at the hand-off tell a contribution fault from a platform fault (Architecture §9, _ingest grading_). An SLA's exclusions depend on it (§2).

## 2. The shape of an SLA

Primary distribution is judged as "never fails visibly during contracted content" ([Problem](../docs/problem.md) §1), not by web availability, so the agreement is written at the IRD's input and counted in seconds.

| Term | What it commits to | Basis today | What would let it be quoted |
| --- | --- | --- | --- |
| **Measurement point** | the hand-off output, as the receiving site's probe reads it | the site's monitors have read the four hand-offs over the internet, with no IRD ([Evidence](evidence.md) §4) | the site's agreement to share its readings |
| **Service quality** | errored and severely errored seconds of contracted content per month: a TR 101 290 P1 error, no signal, or a dead stream | none: no IRD soak, one site | P0-k, ≥ 72 h at the site's IRDs |
| **Permanence** | no degradation from running: the same figures in month twelve as in month one | our own chains for days to weeks ([T21](test-21-permanence-soak.md)); one host | T21's December arm, then a longer soak at the site |
| **Restoration** | the time to clean output per fault class: path lost, relay lost, publisher lost, contribution lost | lab measurements, loopback and one region ([Architecture](../docs/architecture.md) §5, §8.4) | the same faults drilled on the real topology (Architecture §9.2's pre-contract checklist) |
| **Change** | notice, windows and cadence for upgrades (§3) | the receiver package's upgrade rehearsed (T88 criterion 5) | an adopted cadence held for a quarter |
| **Exclusions** | faults upstream of ingest, at the site's network, or past a revoked or lapsed token | ingest grading designed; counters released | the ingest alarms above, live |

A figure for _service quality_ cannot be quoted before P0-k: every result so far is software, and the hardware gate is the campaign's first-ranked open question ([Evidence](evidence.md) §5). Writing one now would be a number with nothing behind it.

## 3. Upgrades and support

Upstream releases weekly, and breaks things: the protocol rename that broke the receiver package's 0.1 settings ([T88](test-88-unaided-receiver-install.md), rehearsal 5); the relay's stats broadcast, gone on the 0.23 line; the SRT key-length fix, on the 0.23 line and in no 0.22 release ([ledger](upstream-contributions.md)). That fix was not carried back to 0.22, so a fix can reach a pinned release only by moving to the next line, with whatever else that line breaks.

So the platform cannot take upstream's cadence; it adopts a release on its own:

1. A candidate passes the TS regression battery and the `--delay` check against the build in service, and a receiver-package rehearsal.
2. Relays move one path at a time behind the redundant pair, drained and restored (Architecture §9.2, _Change_); receivers move through their package manager in an announced window.
3. The adopted release stays in service until the next has passed; each adoption budgets for one breaking change.

How often to adopt is a commercial choice, monthly at most for illustration only, against how long a security fix may wait. That trade is the _dependency risk_ milestone's, and this note does not settle it.

## 4. What closes the gap, cheapest first

1. **Alert rules and delivery** for the series already recorded: configuration, on our side.
2. **An egress probe**: a subscriber that exports and taps one broadcast per relay. It answers _relay not serving_ and gives the hand-off a reference before the site's probe.
3. **The kit's health as a metric or a syslog line** the site's collectors already read: a package change and one rehearsal.
4. **P0-k**: the only basis for a service-quality figure.
5. **P1-l** (delivered-media health at the subscriber, at scale) and **P2-a** (what commercial monitoring catches), both already planned.
