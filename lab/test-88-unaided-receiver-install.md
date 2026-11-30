# T88 — A receive stage a third party installs unaided

**State: designed, not run.** Criteria fixed below before anything is handed over. Nothing goes to the receiving site without the author's go-ahead and the site's agreement.

## Objective

Every receive stage measured so far was stood up by us, on our hosts. [Problem](../docs/problem.md) §5 and [Control](../docs/control-plane.md) §2.3 hold the receiver a client installs as design, and the README names it as one of three gaps between a credible evaluation and a deployable one. This trial asks whether an engineer at the receiving site, given a package and its instructions and nothing else, stands up a MoQ receive stage on his own host whose output is as good on his monitors as the lane it stands beside, keeps it running unattended, upgrades it and removes it.

It tests the package and its instructions, not the transport: every part of the chain has been measured on our hosts. A failure here is a defect in what we hand over, found before a client finds it.

## Environment

- **Source:** the live feed's standing relay on the primary, unchanged. The receiver is one more subscriber, with a subscribe-scoped token for the one broadcast, delivered out of band.
- **Receiver host:** the site's, Linux x86-64, any distribution he runs; a VM is allowed and recorded. Outbound UDP to the relay's port; no inbound port. Its clock disciplined by NTP or PTP, recorded.
- **Output:** RTP, unicast or multicast, into a spare input of his probe and multiviewer. With no spare input it stands in for the media-aware feed for the window, which is then the comparison's lost arm and is recorded so.
- **Comparison:** the media-aware lane the site already receives over SRT, whose chain is the same export and pacer on our secondary.

## The package

Built by us, in `lab/kits/t88/`, from pinned versions only; placeholders for every address and credential.

- Static `moq` from current `main` and `mpegts-pacer` at its tagged release, as shipped binaries with their checksums.
- An install script that checks its preconditions before changing anything and exits non-zero on the first failure: architecture, clock synchronised, the relay reachable and its certificate's fingerprint matching the one supplied, the token accepted for the broadcast, the output address reachable. It then installs one service, running as its own user, that restarts on exit and at boot: `moq export ts` into `mpegts-pacer --stream-clock` with the lane's rate and cushion, RTP out.
- A `status` command: the service's state, its restarts, and the pacer's counters (output rate, stuffing, late drops, mutes).
- `upgrade` from a second package version, and `uninstall`, which leaves nothing behind.
- One page of instructions: what it needs, the three values he supplies (relay address and fingerprint, token, output address), the commands, what `status` should read, and what to send us if it does not.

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

## Limits, stated in advance

- **One site, one engineer, one feed.** He knows the campaign and has watched every lane for weeks, which flatters criterion 1; a pass is evidence for an informed operator, not a naive client.
- **No enrolment.** The token and fingerprint are handed over by email, not exchanged for a one-time code as §2.3 designs; nothing here tests the control plane, its revocation or a credential bound to the installation.
- **His probe is the instrument.** We capture nothing at his end, so a P1 count is as his probe defines it, and arrival measures carry his network.
- **24 h** sees no 26.51 h PCR wrap and no week's accretion; [T21](test-21-permanence-soak.md) holds both for our own chains.
