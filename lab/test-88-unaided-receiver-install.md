# T88 — A receive stage a third party installs unaided

**State: four rehearsals run; the fourth, on 0.1.6, passed criteria 3 and 4 with no defect; 0.1.8 raises the host's UDP buffer limits and fixes a defect under a restrictive umask that verifying it found; 0.1.10, the handover candidate, differs from 0.1.8 only in naming where TSDuck comes from; not handed over.** Rehearsal 1 passed criteria 3, 4 and 5 on the paced package but found two defects, in `status` and in the pair across the source's PCR wrap. From 0.1.2 the package is the passthrough lane alone, sent by TSDuck with no pacer: one leg, so criterion 5 is withdrawn. Rehearsal 2 passed criteria 3 and 4 and found one defect, TSDuck's version check; rehearsal 3 found another, the host's automatic updates restarting the service. Each is fixed in the kit, and the rehearsal restarted on a package carrying the fix. Criteria fixed below before anything is handed over. Nothing goes to the receiving site without the author's go-ahead and the site's agreement.

## Objective

Every receive stage measured so far was stood up by us, on our hosts. [Problem](../docs/problem.md) §5 and [Control](../docs/control-plane.md) §2.3 hold the receiver a client installs as design, and the README names it as one of three gaps between a credible evaluation and a deployable one. This trial asks whether an engineer at the receiving site, given a package and its instructions and nothing else, stands up a MoQ receive stage on his own host whose output is as good on his monitors as the lane it stands beside, keeps it running unattended, upgrades it and removes it.

It tests the package and its instructions, not the transport: every part of the chain has been measured on our hosts. A failure here is a defect in what we hand over, found before a client finds it.

## Environment

- **Source:** two trial relays, one on each hand-off host, each with a certificate that persists across its restarts (a year's self-signed P-256, pinned by its SHA-256) and its own token key, fed by two imports of that host's copy of the contribution, media-aware (`ma`) and passthrough (`pt`), all at the build the package ships and, like the receivers, on moq-lite-07's draft, since moq-lite-06's exports log false skips ([T21](test-21-permanence-soak.md)) ([`trial-relay.sh`](kits/t88/trial-relay.sh)). Each receiver holds a subscribe token for one broadcast, carrying its own ID to revoke it by. The standing relay will not do: it generates its certificate at each start, and a generated one lasts 14 days, so a pinned fingerprint fails at its first restart; and a client of another build may refuse its catalog (current `main` refuses the standing one's). The token is delivered out of band.
- **Receiver host:** the site's, Linux x86-64, any distribution he runs; a VM is allowed and recorded. Outbound UDP to the relay's port; no inbound port. Its clock disciplined by NTP or PTP, recorded.
- **Output:** UDP, unicast or multicast, into a spare input of his probe and multiviewer. With no spare input it stands in for the passthrough feed for the window, which is then the comparison's lost arm and is recorded so.
- **Comparison:** the passthrough lane the site already receives over SRT, whose chain is the same export into the same TSDuck output on our secondary.

## The package

[`lab/kits/t88/`](kits/t88/README.md), its page the instructions; `make-package.sh` builds the package from built binaries; placeholders for every address and credential.

- `moq` at the trial relay's build, with its checksum and the oldest glibc it accepts (2.39 for builds on the hosts; a site on an older distribution needs a build for it). TSDuck is the host's, from its distribution or TSDuck's packages.
- An install script that checks its preconditions before changing anything and exits non-zero on the first failure: architecture, clock synchronised, the relay reachable and its certificate's fingerprint matching the one supplied, the token accepted for the broadcast, the output address reachable, TSDuck present. It then installs one service, running as its own user, that restarts on exit and at boot: `moq export ts --passthrough`, the source's bytes on its own PCR, into `tsp -O ip`, seven packets a datagram, as on the passthrough lane. A multicast output leaves on the route the host has for the group.
- A `status` command: the service's state, its restarts, the output rate every 10 s and the warnings since install, TSDuck's continuity reports among them.
- `upgrade` from a second package version, and `uninstall`, which leaves nothing behind.
- One page of instructions: what it needs, the three values he supplies (relay address and fingerprint, token, output address), the commands, what `status` should read, and what to send us if it does not.

**Checked before rehearsal 2**, on 0.1.2 at the trial relay's build, on a hand-off host: `check` passes every step against its trial relay; 60 s of `run.sh` sent `pt` at 25.0 Mb/s with no continuity error at the sender, and a listener on loopback lost 58 packets in the first 0.06 s and none after, its PCR jitter under 1 ms. The paced package before it passed the same checks on loopback, and `check` refuses a malformed fingerprint and an unreachable relay, each with its reason.

## Procedure

0. **Rehearsal from nothing.** We install the package on a fresh host that has never run any of it, from the instructions alone, through the 24 h, upgrade and removal below ([T33](test-33-gate2-preparation.md)'s method rule: a rehearsal begun from a prepared directory rehearses the measurement, not the day). Criteria 1, 3 and 4 must pass here before handover; a defect found is fixed and the rehearsal restarts.
1. **Handover.** The package and the page, by email. No call or shared screen until the trial ends.
2. **Install.** He records wall-clock time from unpacking to the first picture on his multiviewer, and sends every question in writing. Each answer is logged and classed: _in the instructions_ (he missed it), _instructions defect_ (the page lacked it), or _environment_ (his site's, outside the package). A defect is not fixed in the package until the trial ends.
3. **24 h unattended** beside the comparison lane. Inside it, at an hour announced to him, we restart the relay's unit once.
4. **Upgrade** to the second package version, and **uninstall**, from the page alone.
5. **Grade.** His probe's counters and alarm log for both inputs over the 24 h, read once each at the window's end (GET only, no polling); his `status` output at the start, after the restart and at the end; his question log.

## Criteria, fixed before handover

1. **Unaided.** Running, with the first picture shown, and no answer classed _instructions defect_. Install time is reported either way, not graded.
2. **As good as the lane beside it.** Over the 24 h on his probe: no more TR 101 290 priority 1 errors than the comparison lane, outside those both show in the same minute (the source's); no video or audio loss alarm on it that the comparison does not show in the same minute.
3. **Unattended.** No action by him from the first picture to the upgrade; after the relay restart it resumes on its own within 30 s, by `status` and his alarm log.
4. **Upgrade and removal.** Both done from the page with no answer classed _instructions defect_; after `uninstall` no unit, user, file or listening socket of the package remains.
5. **A pair (rehearsal 1 only: from 0.1.2 the package sends one leg).** Two receivers in passthrough, each from its own relay, send identical RTP: over the 24 h no slot both carried differs, and through each relay's restart the merge misses no slot, the restarted leg back within 30 s.

## Rehearsal 1

Two hosts that had never run the package, one per trial relay, in passthrough at 26 Mb/s, from 11-30 15:16Z for 24.6 h, the pair graded on one of them by [`t88-pair-grade.py`](scripts/t88-pair-grade.py) (counters only). Each installed from the page in 18 s from unpacking, every check passing. Three faults in `status` were found and fixed in both versions before the run: it printed the journal's colour codes and harmless UDP-buffer warnings, reported a previous installation's warnings, and exited non-zero with none to report.

- **Criterion 3, pass.** Each relay restart (a 10 s drain, then a new process) ended that host's export about 2 s in. The unit restarted on its own twice: the first came up while the relay still drained and failed when it stopped, the second held. Each leg was out about 17 s (41,328 and 42,768 slots). Neither pacer stalled, muted or underran.
- **Criterion 5, pass.** Of 218.3 M slots, none that both legs carried differed and none was missing from both; through each restart the other leg carried every slot. Once, the grader lacked 75 slots the quaternary's pacer had sent, which the other leg carried.
- **Criterion 4, pass.** `upgrade` to the second version from the page, on each host 60 s apart, kept the settings and was live within 3 s; `uninstall` left no unit, user, file or socket, by its own check and by ours.
- **Defect, `status`.** Its warnings "since installed" read only the journal's last 2,000 lines, about 5.5 h of pacer samples: at the end it listed none of 16, and after an upgrade it lists the old process's shutdown as the new one's.
- **Defect, the pair across a PCR wrap.** The source's PCR wrapped at about 05:44Z, after both legs' last restarts. A stream-clocked pacer keeps its slot index monotonic by adding one wrap's slots (1,649,957,885 at 26 Mb/s) at each wrap it passes, and a leg started after the wrap adds none; that span is 2 slots off a whole datagram and 40,813 off in sequence number. After the first upgrade the restarted leg differed from its partner on all 137,024 slots both carried in the next minute, and in the minute of the upgrade 11,953 slots were missing from both; once the second leg was upgraded the two agreed again. The relay restarts escaped it only because both came before the wrap. **On a 2022-7 pair, a leg restarted alone after a wrap stops merging with its partner until that partner restarts too**: in the site's 72 h trial, at the first such restart. The fix is the pacer's.

## Rehearsal 2

On 0.1.2 (`moq` at `181116521b`, the trial relays moved to the same build), one host that ran rehearsal 1's package and removed it, TSDuck already installed, its output to a grader on the same host ([`t88-single-grade.py`](scripts/t88-single-grade.py): per minute, datagrams, continuity errors and the longest silence; checked against TSDuck's own continuity count on injected loss), from 12-01 16:37Z. The relay restarts at 23:00Z; the upgrade to 0.1.3 and `uninstall` follow the 24 h. Installed from the page in 20 s from unpacking, every check passing; its first minute carried 872,735 packets with no continuity error and no silence over 4.9 ms.

Over 30.5 h unattended the grader counted 1,824.8 M packets, no sync loss, and 30 continuity errors in three events: the relay's restart, and two bursts, of 8 and 12 errors with no silence over 42 ms, that TSDuck's own continuity check counted before sending. Both bursts are the source's: at the same seconds the standing publisher, on the same host as the trial relay, counted continuity errors in the stream it received while SRT recovered every packet, and the passthrough lane on the other host skipped media.

- **Criterion 3, pass.** The relay's restart ended the export 2 s in; the unit restarted on its own once, 2 s later, and the output came back after a 12.8 s silence. `status` afterwards: active, one restart.
- **Criterion 4, pass.** `upgrade` to 0.1.3 from the page kept the settings and was running within 2 s, and `status` 40 s later showed media; the output was silent for 1.6 s. `uninstall` left no unit, user, group, file, socket or process, by its own check and by ours.
- **Defect, TSDuck's version check.** At each start `tsp` checks GitHub for a newer TSDuck in a background thread. Under the unit's `ProtectHome` the check cannot read its certificate file, and the journal shows `*** Internal error, thread aborted: filesystem error: status: Permission denied [/home/moq-receiver/.tscacert.pem]` a second after every start, at install and again at the restart. The output was unaffected and `status` filters the line out, but the journal the page asks him to send shows it, and without the sandbox the same check calls out from his host ("new TSDuck version 3.45-4798 is available"). The kit's `run.sh` now sets `TSDUCK_NO_VERSION_CHECK=1`; checked on the same host, `tsp` then neither calls out nor writes anything.
- **Not rehearsed:** the page's TSDuck install, which was already on the host.

## Rehearsal 3

On 0.1.4 (`moq` at `181116521b`, `run.sh` turning off TSDuck's version check), a host launched for it from the stock Ubuntu 24.04 image, whose glibc 2.39 is the oldest the package accepts, with a public address of its own, its output to the same grader, from 12-02 23:25Z. The relay restarted at 06:00Z.

- **TSDuck from the page:** Ubuntu 24.04 does not package it, so "from your distribution" fails there and the page's other route, tsduck.io, leads to its release `.deb`, installed in 4 s. Debian, Ubuntu, Fedora and Arch package none, so from 0.1.10 the page and `check`'s message send the reader to TSDuck's release packages, built for Ubuntu 24.04 and 26.04, Debian 13, Fedora 44 and RHEL 10, with the Ubuntu install line. The scripts and binary are unchanged from 0.1.8, so its install, upgrade and removal checks stand.
- **Install:** 20 s from unpacking, every check passing. The first full minute carried 997,331 packets with no continuity error and no silence over 2.9 ms; the journal holds no line from TSDuck's version check.
- **Unattended, to 09:32Z:** the relay's restart at 06:00Z cost one silence of 13.5 s and 11 continuity errors, the unit exiting once and back 2 s later. At 06:41:10Z the host's daily unattended upgrade restarted the unit, as Ubuntu's `needrestart` does by default once a library it uses changes (`libnghttp2`, which `tsp` links): 2.1 s of silence and 8 continuity errors at an hour nobody chose. At the site that is a loss alarm the comparison lane does not show (criterion 2), and the page says nothing of it. The source's two clock steps (01:17Z and 01:28Z) cost 10 errors and under 0.33 s each.
- **Ended at 09:49Z on that defect.** From 0.1.6, `install` and `upgrade` tell `needrestart` to leave the unit running, `uninstall` removes the rule, `status` reports libraries replaced under the running service, and the page says to restart it in a maintenance window. On this host, after upgrading to 0.1.6 and replacing `libnghttp2` under the running `tsp`, `needrestart` in its automatic mode deferred the unit's restart and left it running; without the rule it listed the unit for restart. `uninstall` left nothing.

## Rehearsal 4

On 0.1.6 (`moq` at `181116521b`), a second host from the same stock image, the same grader, from 12-03 09:53Z; the relay restarts at 12-04 02:00Z, the host's daily upgrade runs between 06:00Z and 07:00Z, and the upgrade to 0.1.7 and `uninstall` follow the 24 h.

- **Install:** TSDuck through the page's second route (no distribution candidate, 11 s; the tsduck.io `.deb`, 6 s); then 21 s from unpacking, every check passing and the restart rule placed. The first full minute carried 997,338 packets with no continuity error and no silence over 2.6 ms.

Over 24.3 h unattended the grader counted 1,436.4 M packets, no sync loss, and 44 continuity errors in six minutes: the relay's restart (9), and five bursts (35) that TSDuck's own continuity check counted before sending. All five are the source's: three in the minutes in which the standing publisher lost audio frame sync, one the source's clock step at 23:11Z, and one, 4 errors on the video PID, 2.000 s after the primary's segmenter counted the same four.

- **Criterion 3, pass.** The relay's restart at 02:00Z ended the export 2 s in; the unit restarted on its own once and the output came back after an 11.6 s silence. At 06:29Z the host's unattended upgrade replaced `libnghttp2` and `libssl3` and left the unit running; `status` then reported libraries updated since it started.
- **Criterion 4, pass.** `upgrade` to 0.1.7 from the page passed every check, placed the restart rule again and was running within 3 s, with media in `status`; the output was silent for 2.2 s, and the stale-library line was gone. `uninstall` left no unit, user, group, file, restart rule, process or socket, by its own check and by ours.
- **UDP buffers, changed after the rehearsal (the author's choice).** At every start the journal showed two warnings that the UDP socket buffers were smaller than the 8 MB the client asks for, and to "expect packet loss under load": stock Ubuntu caps them lower. Over the 24 h they cost nothing, but a loaded host would lose what the client asked the kernel to hold. From 0.1.8 `install` raises `net.core.rmem_max` and `wmem_max` to 8 MB in a drop-in where they are lower, recording the values it replaced; `upgrade` keeps it; `uninstall` restores them; `status` no longer hides the warning. On a host whose limits were 4 MB, install raised both, the journal held no warning and the output ran at 25.0 Mb/s; the upgrade to 0.1.9 kept the drop-in; uninstall restored 4 MB and left nothing.
- **Defect, a restrictive umask.** Run from a root shell with umask 077, as on a hardened host, that check found `install` created `/opt/moq-receiver` by the umask, so the service user could not enter it: the unit failed every 2 s, while `install` reported it started and its status showed the restarts. From 0.1.8 the script sets its own umask; under 077 the unit then ran with no restart and every file had its intended mode. The two changes are verified by install, upgrade and removal, not by a rehearsal.

## Limits, stated in advance

- **One site, one engineer, one feed.** He knows the campaign and has watched every lane for weeks, which flatters criterion 1; a pass is evidence for an informed operator, not a naive client.
- **No enrolment.** The token and fingerprint are handed over by email, not exchanged for a one-time code as §2.3 designs; nothing here tests the control plane, its revocation or a credential bound to the installation.
- **His probe is the instrument.** We capture nothing at his end, so a P1 count is as his probe defines it, and arrival measures carry his network.
- **24 h** sees no week's accretion, and crosses the source's 26.51 h PCR wrap only by chance; [T21](test-21-permanence-soak.md) holds both for our own chains.
