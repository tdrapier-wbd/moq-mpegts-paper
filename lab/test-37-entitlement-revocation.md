# Test 37 — Provisioning and de-provisioning: what actually stops a feed

**State: Part A run, 2026-09-11, on a September 2026 relay whose admission upstream has since redesigned: five of six pass criteria met; criterion 2 failed, and that failure does not bind a primary-broadcast deployment. [Part B](#part-b--the-arms-again-on-the-redesigned-relay-p1-ax) re-ran every arm on current `main`, 2026-11-30: B1–B7 and B9 met, B8 met on its no-residue clause only; read its results before the headline below.** The second of three experiments behind [Control](../docs/control-plane.md). [T36](test-36-entitlement-enforcement.md) asks whether the relay admits the right callers; this one asks the operator's question. A broadcaster must be able to turn a feed on for an affiliate and, more importantly, turn it off — and must be able to rely on "off" actually happening.

**Headline: two findings, both about revocation _happening_ rather than about it being fast.** Three `Cache-Control` configurations silently make revocation permanent — it never takes effect at all — and separately, outage tolerance is decoupled from the cadence an operator chose. Both are correctness findings, _revocation you asked for may not happen_, and they are the results that matter for a primary broadcast feed.

**`max-age=0` and a missing `Cache-Control` disable revalidation permanently, with no diagnostic anywhere.** `max-age=0.5` does the same, because the value is parsed as an integer or not at all. A session admitted in that state is re-checked exactly once, at admission, and **never again**: one arm kept delivering for the full 50 s it was observed after its grant was withdrawn. There is no startup warning and no signal in the session — every `tracing::warn!` in `Auth::new` is a deprecation notice for a superseded flag. **Three distinct configurations silently yield an unrevocable session, and one of them, `max-age=0`, is what an operator writes when they mean "ask me every time".** (D6, filed upstream as [#3605](https://github.com/moq-dev/moq/issues/3605).)

**An authorization-endpoint outage is tolerated for an hour by default, however tight the cadence.** Absent a `stale-if-error` or `stale-while-revalidate` directive the staleness window is the constant `DEFAULT_STALE = 3600 s`, independent of `max-age`, while the relay's own doc comment three lines away says the window is "3x the last max-age". An operator who sets `max-age=1` to tighten revocation gets a revocation window of one to two seconds and an outage tolerance of **one hour**, and nothing in the `Cache-Control` they control changes the second figure. Measured: 70.3 s of uninterrupted media with the endpoint returning 503 to all 202 re-check attempts, against the ≈3 s the comment predicts (D8).

**What holds.** Where revalidation is armed, the mechanism works: withdrawing a grant, withdrawing a key and replacing a key all terminate delivery, no arm ever delivered the _wrong_ affiliate's feed, and the uninvolved affiliate was undisturbed with zero continuity errors in every arm. The backstop is real too — the hypothesis that expiry would not bound an established session is **falsified**: a session ends 0.110 s after its token expires _even with revalidation switched off entirely_. **Token lifetime, not cadence, is what makes the unrevocable cases survivable**, and it is the reason D6 is a hazard rather than a hole.

**On speed, stated without urgency because it does not bind this deployment.** Revocation is a **poll**, not a push. With one session live the bound is `(re-check cadence − phase) + 0.110 s` across five cadences; with six staggered sessions sharing the relay's authorization cache the measured worst case was 1.54 cadences plus 0.110 s, and the implementation's source states the bound as twice `max-age` (D7). The cadence floor is one second, so the best achievable worst case is about 1.7 s measured and 2.11 s as documented. [Control](../docs/control-plane.md) §8's sub-second target cannot be met by this mechanism at any setting, and criterion 2 fails on that. **For a primary broadcast feed a few seconds is acceptable**, so the measurement's value here is in retiring the sub-second target as a design assumption, not in flagging a problem to fix. The figures also remain the right ones to quote for any future case that _is_ latency-sensitive, and the multi-session result is the figure to quote — a single-session reading understates a deployed estate by up to 2×.

## Objective

Measure the time from a control-plane decision to the last media byte an affiliate receives, for each mechanism the implementation actually provides, and establish which of them bounds the worst case. Then measure what each bound costs in steady-state load, because the two move in inverse proportion and the trade-off is the whole design question.

[Control](../docs/control-plane.md) §4.1 describes two paths together: a fast path that drops affected subscriptions "sub-second when the control plane is healthy", and a backstop of short token lifetimes so "the worst case is bounded by the token lifetime even if the fast path is unavailable". §8 proposes fast-path revocation under one second as an acceptance target. **Neither the mechanism nor the target has been measured, and reading the implementation suggests both descriptions need qualifying.**

## What is already known, and precisely what it leaves open

Only that the enforcement point exists ([Evidence](evidence.md) §3.10). Everything about its behaviour over time is open.

Reading the relay's authorization path yielded four hypotheses, stated so that the run could falsify them. It falsified one and confirmed three.

|  | Hypothesis | Verdict | Evidence |
| --- | --- | --- | --- |
| **H1** | Expiry does not bound an established session | **Falsified** | Session ends 0.110 s after `exp`, with revalidation both on and off (D1) |
| **H2** | The fast path is a poll, not a push | **Confirmed** | Re-check interval tracks `max-age` to 3 ms; teardown = (cadence − phase) + 0.110 s across five cadences (D2) |
| **H3** | A session may be unrevocable by default | **Confirmed** | No `Cache-Control`, `max-age=0` and `max-age=0.5` each yield exactly one authorization request and no re-check ever (D6) |
| **H4** | An unreachable control plane is stricter than documented | **Only where opted into** | With `stale-while-revalidate=30` the session closes at 34.1 s; with no staleness window sessions survived a 150 s outage intact, which is what §4.2 documents (D5) |

- **H1 — expiry may not bound an established session.** Token expiry appears to be enforced when a connection is admitted, not continuously. If so, a session admitted one second before its token expires may keep delivering indefinitely, and the "backstop" in §4.1 bounds only _new_ subscriptions. That would make token lifetime the wrong parameter to reason about for de-provisioning a live affiliate, which is exactly the case an operator cares about.
- **H2 — the fast path is a poll, not a push.** Revocation appears to work by periodically replaying the admission request against an authorization endpoint and closing the session when the replay no longer covers the scope originally granted. If so the bound is the re-check cadence plus one round trip, and "sub-second" is purchasable only by setting the cadence near one second, at a cost of one authorization request per session per second.
- **H3 — a session may be unrevocable by default.** The re-check schedule appears to be opted into by the authorization endpoint returning a `Cache-Control: max-age`. An endpoint that does not set one would leave the session never re-checked. Combined with H1 this is the serious case: a session that neither expires nor revalidates cannot be stopped except by restarting the relay.
- **H4 — an unreachable control plane may be stricter than documented.** §4.2 says existing valid tokens continue to be honoured until expiry when the control plane is unreachable. The implementation appears instead to close the session once a staleness window elapses. That is a _safer_ failure mode than documented, but it is a different one, and it means a control-plane outage can interrupt live feeds rather than merely freezing changes — which contradicts the out-of-band, non-fate-sharing principle in §1.1 that the whole control-plane design rests on.

H4 is the one with architectural consequences, so it is graded as carefully as the timing arms.

## Environment

Single host, loopback, plus a small purpose-built authorization endpoint that the experiment controls. The endpoint is part of the apparatus, not part of the finding: it exists so that a grant can be withdrawn at a known instant.

| Component | Role |
| --- | --- |
| Relay | configured against the unified authorization endpoint |
| Authorization endpoint | a local HTTP service that returns the verifying key, the grant and a `Cache-Control` header, all switchable at a known instant |
| Publisher | one channel, continuous, from a known clip |
| Affiliate subscribers | one per arm, each with its own credential, each capturing its own egress |

The endpoint logs every request it receives with a timestamp, which gives the re-check cadence directly rather than by inference.

## Procedure

**The instant of the control-plane decision is the zero of every measurement**, and it is taken at the authorization endpoint, not at the operator's keyboard. Every arm is repeated enough times to report a distribution rather than a single figure, because a poll-based bound produces a spread across the cadence interval by construction and a single sample would misrepresent it.

### Enable

**E1 — grant and connect.** Provision an affiliate that has no credential, then measure from grant to its first delivered media byte. This is the provisioning-latency counterpart to §8's `< 5 s` target, and it decomposes into credential issue, connect, and first group.

**E2 — grant a second channel to an existing affiliate.** Measure whether the new channel starts without disturbing the one already flowing. This matters more than E1 in practice, because adding a service to a live affiliate is the common operation.

### Disable

Each mechanism is measured separately, because they have different bounds and an operator needs to know which one they are relying on.

**D1 — stop refreshing (the backstop).** Admit a session with a short-lived token, then decline to refresh, and measure the time from `exp` to the last media byte. **This arm tests H1 directly.** Run it both with re-checking configured and with it disabled, because the difference between those two results is the finding: if the session survives its own expiry when re-checking is off, then expiry is not a backstop.

**D2 — withdraw the grant (the fast path).** With the session established and re-checking on a known cadence, flip the endpoint to refuse. Measure decision-to-last-byte. Sweep the cadence across at least a decade — the sweep is the experiment, not a single point, because the claim under test is about the _relationship_ between the bound and its cost, and a single cadence would answer neither. At each cadence record both the teardown distribution and the authorization request rate per session.

**D3 — withdraw the key.** Remove the affiliate's verifying key, and separately replace a different key under the same identifier. The second case is the sharper one: a check that merely asks whether some key exists for an identifier would pass it while the retained credential is no longer valid.

**D4 — narrow the grant.** Covered in [T38](test-38-entitlement-estate.md), where an affiliate loses one channel of several; it is named here so the set of mechanisms is complete.

**D5 — unreachable endpoint.** Make the endpoint unreachable with the session established and nothing revoked. Measure whether the session survives, and if it ends, how long the staleness window runs and what the affiliate sees. **This arm tests H4.**

**D6 — no schedule offered.** Admit a session against an endpoint that returns no `Cache-Control`, then revoke. Measure whether anything stops. **This arm tests H3**, and if the session proves unstoppable the result is a configuration hazard worth reporting upstream and worth naming in the design.

### Collateral

**C1 — does disabling one affiliate disturb another?** Through every D arm, a second affiliate holds a valid grant to the same channel and is captured throughout. Its continuity and PCR conformance are graded across the revocation instant.

## Results

### D2 — the cadence sweep

Six repetitions per cadence, each with a randomised sub-cadence phase. The phase matters: with an integer settle time the decision lands at a fixed point in the poll cycle and six runs return six near-identical figures that look like a tight distribution and are one measurement repeated.

| Cadence | n | Min | Median | Max | Max ÷ cadence | Authorization requests/s per session |
| --- | --- | --- | --- | --- | --- | --- |
| 1 s | 6 | 0.244 | 0.808 | **1.078** | 1.078 | 0.959 |
| 2 s | 6 | 0.114 | 0.617 | 1.980 | 0.990 | 0.417 |
| 5 s | 6 | 0.908 | 1.759 | 3.510 | 0.702 | 0.124 |
| 10 s | 4 | 0.948 | 4.875 | 8.827 | 0.883 | 0.040 |
| 30 s | 4 | 4.641 | 11.302 | 35.411 | 1.180 | 0.026 |

All figures in seconds from the control-plane decision to the affiliate's last media byte.

The teardown is not a constant but a _phase_: taking the phase from the endpoint's own request log — the interval since the last re-check before the decision — the residual is a fixed overhead of astonishing stability.

| Cadence | n   | Fixed overhead | s.d.  |
| ------- | --- | -------------- | ----- |
| 1 s     | 6   | 0.110 s        | 0.001 |
| 2 s     | 6   | 0.109 s        | 0.001 |
| 5 s     | 6   | 0.110 s        | 0.000 |
| 10 s    | 4   | 0.109 s        | 0.002 |

**Teardown = (cadence − phase) + 0.110 s**, so revocation latency for a session measured on its own is uniform on [0.110, cadence + 0.110]. **This is the single-session case, and it is not the deployed bound** — D7 shows the worst case grows towards twice the cadence once several sessions share the relay's authorization cache. Every figure in this sub-section was taken with one session live at a time. Two caveats on the table above. The 30 s rows are **censored**: the observation window was 38 s, so a decision landing late in the settle period could not be observed to completion, and the 30 s overhead figure is excluded for that reason rather than reported. Four of thirty runs recorded no media at all, for a reason that is itself a result and is described under _provisioning_ below.

The 0.110 s is the floor of this instrument, not a resolved relay latency: it is the same figure the expiry arm returns, which points at the client's flush-and-exit path rather than at anything the relay does. The relay's own close latency is therefore **at most** 110 ms and is not resolved further here.

### There is no sub-second setting, and trying to make one disables revocation

`max-age` is integer delta-seconds, so 1 s is the smallest cadence expressible. Below it the behaviour is not "faster" but "none at all":

| `Cache-Control` | Authorization requests in an 8 s session | Revocation |
| --- | --- | --- |
| `max-age=1` | 8 | works; worst case ≈ 1.11 s with one session live, ≈ 2.11 s as documented for an estate (D7) |
| `max-age=0` | **1** (admission only) | **never** |
| `max-age=0.5` | **1** (admission only) | **never** |
| header absent | **1** (admission only) | **never** |

This is the sharpest operational finding in the experiment. An operator reaching for `max-age=0` to mean "check every time" gets a session that is never checked again.

### D6 — an unrevocable session, measured

Admitted against an endpoint returning no `Cache-Control`, then the grant withdrawn. The endpoint logged **one** request for that affiliate, at admission, and none in the following 66 s. The affiliate received **53,833,940 bytes — 43.3 s of programme — after its grant was withdrawn**, and was still receiving when the observation window closed at 49.96 s. Nothing stopped it. The only bound remaining on such a session is its token's expiry.

### D1 — expiry bounds an established session, and H1 is falsified

A token was signed to expire fifteen seconds after admission, and the session observed for fifty.

| Variant | Re-checking | Last byte, relative to `exp` | Verdict |
| --- | --- | --- | --- |
| D1a | on, `max-age=5` | **+0.108 s** | stopped at expiry |
| D1b | **off**, no `Cache-Control` | **+0.110 s** | stopped at expiry |

D1b is the decisive cell. The session had no revalidation schedule at all — the same configuration that made D6 unrevocable — and it still ended within 110 ms of its token expiring. Expiry is enforced against established sessions and not only at admission. §4.1's backstop is **correct as written**, and the source reading that suggested otherwise was wrong.

This also resolves the relationship between the two knobs. Cadence bounds how fast a _deliberate_ revocation takes effect; token lifetime bounds how long _any_ session can outlive the control plane's intentions, including in the three configurations where revocation silently does nothing.

### D3 — withdrawing a key, and replacing one under the same identifier

Both at a 5 s cadence.

| Arm | Lever | Decision to last byte | Collateral affiliate |
| --- | --- | --- | --- |
| D3a | verifying key withdrawn | 4.152 s | ran to the end of the window, undisturbed |
| D3b | **different key served under the same `kid`** | 4.154 s | ran to the end of the window, undisturbed |

D3b is the sharper case and it passes: the replacement is detected because the re-check replays the whole admission question and re-verifies the retained token against whatever key comes back. A narrower check — "does some key still exist for this `kid`?" — would have found one and kept the session alive.

### D5 — an unreachable endpoint, and the staleness window

The endpoint was made to answer 503 with sessions established and nothing revoked.

| Arm | `Cache-Control` at admission | Outage duration observed | Decision to last byte |
| --- | --- | --- | --- |
| D5a | `max-age=5` | 45 s | still delivering at the end of the window |
| D5b | `max-age=5, stale-while-revalidate=30` | 51 s | **34.1 s** — closed, `reason=stale` |
| D5c | `max-age=5` | **150 s** | **still delivering at the end of the window** — 132.3 s of programme after the outage began |

**The staleness window is opt-in, and without it §4.2's documented behaviour is what happens.** D5c is the arm that settles this: two and a half minutes with the authorization endpoint returning 503 on every re-check, and neither the affiliate under test nor the collateral affiliate lost a byte. The relay logged no `reason=stale` closure for either. Sessions are honoured on last-known-good state exactly as §1.1's non-fate-sharing principle requires.

Where `stale-while-revalidate` _is_ set, an outage longer than the window closes live sessions — the behaviour H4 predicted, but as a configured choice rather than as the default. That makes it a trade an operator selects rather than a contradiction in the design.

**Where the window is configured, the outage is not confined to subscribers.** Publishers authenticate through the same endpoint and are revalidated on the same schedule, so during D5b the channels themselves were torn down; they reconnected once the endpoint returned, but a publisher whose own reconnect budget expires first leaves the channel off air until something restarts it. An operator who sets a staleness window to bound stale entitlements should know it also bounds how long their own contribution feeds survive a control-plane outage.

### E1/E2 — provisioning, and the cache that bounds it

Grant-to-first-byte, once the endpoint's previous answer is no longer cached, is **0.098 s and 0.149 s** over the two clean repetitions. But three of five repetitions delivered nothing at all, and the reason is the same mechanism that governs revocation: **the relay caches the endpoint's reply for `max-age`, so a newly granted affiliate stays refused until the cached refusal expires.** Provisioning latency is therefore _cache residue plus about 0.1 s_, bounded by the same parameter as revocation and running from 0 to one full cadence. §8's `< 5 s` provisioning target is met for any cadence at or below five seconds and is a property of that setting rather than of the relay.

The same effect accounts for the four sweep runs that recorded no media: each followed an arm that had withdrawn the grant, and the withdrawal was still cached when the next arm's subscriber dialled.

**E2 — adding a channel to a live affiliate costs nothing.** With affiliate B streaming `ch1`, a second channel was brought up alongside it. `ch1` delivered 143,728 packets with **zero continuity errors** across the addition, and `ch2` 76,840 packets with zero. Adding a service does not disturb the services already flowing.

### D7 — the revocation window with more than one session live

D2's sweep ran one session at a time, which cannot in principle see the effect this arm measures. Re-checks are issued through the same cached HTTP client as admission, so a re-check may be satisfied by an entry another session put in the cache up to one `max-age` ago. The relay's source states the consequence directly, in `Auth::revalidate`:

> a re-check may be answered from an entry up to one `max-age` old, so the revocation window is up to TWICE the endpoint's `max-age`. Size it accordingly.

Six subscribers on one affiliate were started one second apart, so their re-check phases were spread across the cadence rather than aligned, and the affiliate's licence was then withdrawn at a single instant. Cadence 5 s; a seventh subscriber on a second, never-revoked affiliate ran throughout as the control (`lab/scripts/t37-multisession-window.sh`).

| Session | Start offset | Decision-to-last-byte | Against cadence + 0.110 s |
| ------- | ------------ | --------------------- | ------------------------- |
| s1      | 0 s          | 3.782 s               | within                    |
| s6      | 5 s          | 3.960 s               | within                    |
| s2      | 1 s          | 5.622 s               | **exceeds**               |
| s3      | 2 s          | 5.951 s               | **exceeds**               |
| s5      | 4 s          | 7.799 s               | **exceeds**               |
| s4      | 3 s          | 7.827 s               | **exceeds**               |

_(file domain, P1, loopback, single relay, build `fd4f5d82e`.)_

**Four of six sessions tore down later than the single-session bound**, and the worst case was **7.827 s against a 5.110 s bound — 1.54 cadences plus the fixed 0.110 s overhead.** The control affiliate was still being served 40.1 s after the decision, so the media was available throughout and what stopped the subjects was their own revocation rather than anything upstream of them.

The measured 1.54× does not reach the 2× the source documents, and this run does not establish that it can: six phases at one cadence sample the effect, they do not bound it. The publishable reading is that **the deployed worst case lies between one and two cadences, that the source names two, and that the single-session figure D2 reports is the floor of that range rather than the bound.** At the 1 s cadence floor that is a worst case of about 1.7 s measured and 2.11 s as documented, against the 1.11 s a single-session reading gives.

### D8 — the default staleness window is a constant, not a multiple of the cadence

D5 established that sessions survive an unreachable endpoint by default. This arm names the mechanism, because the relay's source describes it two incompatible ways within the same file. `Auth::revalidate`'s doc comment says the session keeps serving until re-checks have failed "for the whole staleness window, 3x the last max-age", while `CacheHints::schedule` takes the window from the endpoint's `stale-if-error` or `stale-while-revalidate` and, absent both, from a constant:

```rust
const DEFAULT_STALE: Duration = Duration::from_secs(60 * 60);
```

Three times a one-second `max-age` is three seconds; the constant is 3,600. The two readings differ by a factor of 1,200, and they differ in the direction that matters — on the first, tightening `max-age` to shorten the revocation window would also shorten outage tolerance to a few seconds; on the second it does not affect outage tolerance at all.

One session, `Cache-Control: max-age=1` and no staleness directive, token expiry two hours out so the credential could not be what ended the session, endpoint taken down at a known instant (`lab/scripts/t37-staleness-default.sh`):

| Observation | Reading |
| --- | --- |
| Re-checks before the outage | 29 in 12 s — revalidation armed at the 1 s cadence |
| Re-check attempts into the outage | 202, all answered 503 — the relay kept trying throughout |
| Media after the endpoint went down | **70.3 s, uninterrupted**, still delivering when the run ended |
| "3x the last max-age" would predict | ≈ 3 s |

**The doc comment is wrong and the constant governs.** Media continued for more than twenty-three times the interval the comment predicts, with the relay demonstrably aware of the outage — 202 failed attempts — rather than unaware of it. An operator who sets `max-age=1` believing it bounds both revocation and outage tolerance gets a revocation window of one to two seconds and an outage tolerance of **one hour**. The two are decoupled, and only one of them is adjustable from the `Cache-Control` the endpoint returns.

This does not contradict D5, which measured the same behaviour at a 5 s cadence and a 150 s window; it explains it, and turns "survived the window we watched" into a figure an operator can size against.

### C1 — collateral

Across all twenty-six usable sweep runs and every D arm, **the uninvolved affiliate was never disturbed**: it ran to the end of its observation window in every case, with zero continuity errors. Revoking one customer does not glitch another. D7's control affiliate behaved the same way, still being served 40 s after a different affiliate's licence was withdrawn.

## Metrics

- **Decision-to-last-byte**, per arm, as a distribution: median, worst case, and spread across the cadence interval. Measured in the media domain from the affiliate's captured egress — the last TS packet and the presentation timestamp it carries — not from a session-closed log line. This follows the campaign's rule that reliability is scored on the media rather than on the session.
- **Authorization request rate per session**, by cadence, from the endpoint's own log.
- Grant-to-first-byte for the enable arms, decomposed by stage.
- Whether delivery stops at all, per arm — a boolean that outranks every timing figure, because an unbounded arm makes its own latency meaningless.
- The uninvolved affiliate's continuity errors and PCR conformance across each revocation.

## Verdict against the pass criteria, fixed before running

The criteria were written against the claims in [Control](../docs/control-plane.md), so that the experiment could correct the document rather than merely describe the implementation. They were _not_ weighted in advance, and they are not equally consequential: criteria 1 and 5 are about the mechanism working, criterion 2 about how fast it works. The ordering below is the order they were fixed in, and the weighting is stated after the table.

| # | Criterion | Verdict |
| --- | --- | --- |
| 1 | Every disable mechanism terminates delivery | **Fail, for one mechanism, and this is the consequential failure.** Withdrawing a grant, withdrawing a key and replacing a key all terminate delivery. Withdrawing a grant from a session admitted without a usable `Cache-Control` terminates nothing — only the token's expiry does |
| 2 | **D2 achieves a worst case under one second at some cadence**, with the request rate that buys it | **Fail, and it does not bind this deployment.** With one session live the best worst case is 1.078 s measured, ≈ 1.11 s modelled, at the minimum cadence of 1 s, costing **0.959 authorization requests per second per session**. With six sessions sharing the authorization cache the worst case is 1.54 cadences plus 0.110 s (D7), and the relay's source states the bound as two cadences — about 1.7 s measured and 2.11 s documented at the 1 s floor. Sub-second is not reachable at any setting. A few seconds is acceptable for a primary broadcast feed, so the result retires §8's target rather than identifying a defect |
| 3 | D1 with re-checking disabled terminates at token expiry, within one group interval | **Pass**, comfortably — 0.110 s, far inside one group interval. H1 falsified |
| 4 | D5 behaviour determined and stated, whichever way it falls | **Pass** (determined). By default, sessions survive an unreachable endpoint — 150 s observed with no loss — matching §4.2, and D8 names the mechanism: the default window is a **one-hour constant**, independent of the cadence. Where `stale-while-revalidate` is configured, they close at staleness + ≈4 s |
| 5 | D6 either revokes or is reported as a hazard | **Reported as a hazard, and this is the experiment's principal result.** It does not revoke, and three separate configurations reach that state |
| 6 | The uninvolved affiliate sees zero continuity errors and no PCR degradation | **Pass** — undisturbed in every arm, zero continuity errors throughout |

**Criteria 1 and 5 are the same defect seen from two directions, and it is the one that matters: a configuration in which the revocation an operator performs silently does not happen.** It is a correctness failure, it has no diagnostic, and `max-age=0` — one of the three configurations that reach it — is a plausible thing for an operator to write meaning the opposite. D8's one-hour outage tolerance belongs with them: all three are cases where the control an operator believes they are exercising is not the control they have.

Criterion 2's failure is a _bound_ failure rather than a performance one — no amount of tuning reaches sub-second, because the parameter that would have to go below one second is an integer whose sub-unit values switch the mechanism off. **It does not bind a primary-broadcast deployment, where a few seconds is acceptable**, and it is recorded here so that §8's target can be retired against evidence rather than carried forward untested. Criteria 3 and 6 are the load-bearing passes: expiry bounds every case including the unrevocable ones, and revoking one affiliate never disturbed another.

## What this corrects in the design document

Three claims in [Control](../docs/control-plane.md) need changing, and one is confirmed.

- **§4.1's "sub-second when the control plane is healthy" is not achievable.** The fast path is a poll with an integer-second period; its floor is one second plus a round trip. §8's `< 1 s` acceptance target should be restated at the achievable figure or dropped — and marked as not binding a primary-broadcast deployment, since a few seconds is acceptable there. The target was worth measuring against; it is not worth carrying as an open failure.
- **§4.1's characterisation of the fast path as "an explicit revocation signal pushed to relays" is wrong.** Nothing is pushed. The relay replays its admission question on a timer and acts on the answer. That difference is why the bound is what it is.
- **§4's "TTL is the single most consequential parameter in the model" understates the case and names only half of it.** There are two parameters. Cadence bounds deliberate revocation; TTL bounds everything else, and is the _only_ bound in the three configurations where revocation is inoperative. TTL is not the most consequential parameter for revoking a live affiliate; it is the one that makes a misconfigured deployment survivable.
- **§4.1's backstop claim is confirmed**, and against the expectation with which this experiment started. Expiry does bound an established session.

**§4.2 is confirmed as the default.** "Existing valid tokens continue to be honoured until expiry" during a control-plane outage is what happens when no staleness window is configured — 150 s of outage with no byte lost, and D8 puts an hour on it. It stops being true where `stale-while-revalidate` is set, and there it closes publisher sessions too. The document should say that the property it claims is a default an operator can configure away, rather than an invariant.

**§4.1's revocation figure should be quoted as a range, not a point.** Whatever figure the document carries must be the multi-session one, because a single-session measurement is the best case of the mechanism and a deployment never runs one session. The honest form is "between one and two re-check periods, the implementation documenting two" rather than a single number.

## Limits, stated in advance

- **The authorization endpoint is apparatus, not product.** It is a local stub. Nothing measured here says anything about the availability, correctness or latency of a real entitlement service, and the `< 5 s` and `99.95 %` targets in §8 are untouched by this experiment.
- **Loopback removes the network from the bound.** Every figure is a floor. A real affiliate sits behind a wide-area path and its teardown is at least one round trip worse; where a figure is quoted for deployment, it must be quoted as a floor.
- **No clustering.** A single relay revokes a session it admitted itself. Revocation across a relay mesh — where the session and the decision may be on different nodes — is not tested, and is distributed-systems work the platform would have to build ([Evidence](evidence.md) §3.10).
- **Token lifetime and re-check cadence are separate parameters and this experiment keeps them separate.** [Control](../docs/control-plane.md) §4 calls TTL "the single most consequential parameter in the model"; if H1 and H2 hold, the consequential parameter for a live session is the cadence, and the document conflates two knobs with different effects. Resolving that is the point, so no arm varies both at once.
- **It does not test revocation under load.** The cost of a cadence is measured per session on an idle relay; what that cadence costs across an estate is [T38](test-38-entitlement-estate.md).
- **The 30 s cadence rows are censored** by an observation window shorter than one cadence plus the settle period. They establish that teardown grows with cadence; they do not establish its distribution at that setting.
- **0.110 s is an instrument floor.** It is the same figure in the revocation arms and the expiry arm, which points at the subscriber's flush-and-exit path. Relay-side close latency is bounded above by it and is not resolved.

## Part B — the arms again on the redesigned relay (P1-ax)

**State: run 2026-11-30; B1–B7 and B9 met; B8 met on no cache residue and not on its first-byte clause in one of two runs.** Everything above measured a September 2026 relay, whose admission was a cached HTTP reply read through `Cache-Control`. Upstream `main` admits each session through a lease: the auth server answers each event (`connect`, `attach`, `revalidate`, `end`) with a grant that carries its own `expires` and `revalidate` cadence, a re-check can be pushed to a node (`POST /sessions/revalidate`), and a second token presented in band holds its own grant. The build under test is upstream `main` at `a0c9b3d88`, domain file, P1, loopback, one relay, thin-LTO profile (a timing floor, not a resource figure). Every arm ran on moq-lite-06, which the relay negotiated; D1c needs the opt-in `moq-lite-07-wip` on both ends, because that is the draft that carries a second token in band.

**Apparatus.** A stub in front of `moq auth serve` (the reference server, started with a long `--revalidate` and `--expires` that the stub overrides). It forwards every event, logs it with wall-clock and monotonic stamps (the phase source), and applies a state file read per request: a per-key-id refusal (403), an outage (503), an override of the grant's `revalidate` and `expires`, or none. Key arms use the server's own key directory. The subscriber, the last-byte recorder with its write profile, and the randomised-phase discipline are Part A's. A commanded re-check is `POST /sessions/revalidate` on the relay's internal listener, issued directly after the state flip, both stamped.

**Arms.** T37's, each re-expressed in the new contract: E1, E2; D1a and D1b (token expiry with and without a cadence), and D1c (a second token in band: delivery outlives the first token's expiry and ends with the second's); D2, the cadence sweep (1, 2, 5, 10 s, n = 6 each, and 30 s, n = 4, window ≥ cadence + 15 s so no row is censored); D3a and D3b (key withdrawn, key replaced under one `kid`, at a 5 s cadence); D5 (outage), as an outage shorter than the grant's `expires` and one longer, at two cadences with one `expires`, which replaces D8; D6, a grant with no `revalidate`, then withdrawn, then pushed; D7, six staggered sessions at 5 s; the sentinel grants that Part A found unrevocable (`revalidate` of `0`, `0.5`, and without `expires`); and the push arm, P1, at a 30 s cadence and with none, per session and by prefix. C1 rides along in every arm.

**Criteria, fixed before the first run.**

| # | Criterion | Pass if |
| --- | --- | --- |
| B1 | A withdrawn grant, a withdrawn key and a replaced key each end delivery in one cadence | In every run, teardown minus (cadence − phase) is at most 0.5 s, phase taken from the stub's log for that session; at every cadence of the sweep |
| B2 | The shared-cache widening is gone | In D7, every one of six sessions ends within cadence + 0.5 s of the decision (Part A: four of six exceeded cadence + 0.110 s, worst 1.54 cadences) |
| B3 | Nothing is silently unrevocable | Each sentinel grant is refused at admission with a logged reason, or admitted and re-checked; none is admitted and never asked again with no bound |
| B4 | A session with no cadence is covered by something | D6 is determined in both directions: whether the withdrawal alone stops it (expected not), whether a push does, and that the grant's `expires` ends it in any case; a push that does not end it is a failure |
| B5 | A push bounds revocation below the polled bound | Decision-to-last-byte at most 1.0 s in every push run (n = 6 per variant), at the 30 s cadence and with none; a push by prefix leaves the kept affiliate with zero continuity errors |
| B6 | Token expiry still bounds an established session | D1a, D1b: last byte within 1 s of `exp`; D1c: delivery continues past the first token's `exp` and ends within 1 s of the second's or of its withdrawal at the next check |
| B7 | An outage is bounded by the grant's `expires`, not by the cadence | Outage shorter than `expires`: no byte lost, kept affiliate included; longer: close within 1 s of `expires` at both cadences, the auth server's `end` event naming `expired` |
| B8 | Enabling has no cache residue | E1: all five repetitions deliver, median grant-to-first-byte at most 0.5 s; E2: the first channel's continuity errors are zero across the addition |
| B9 | Collateral | The kept affiliate has zero continuity errors in every arm |

A fail on B1, B2 or B5 changes [Control](../docs/control-plane.md) §4.1's and §8's figures in the direction it falls; B3 and B4 change whether the hazard it names stands.

**Commands.** `MOQ=<bin dir> REPS=6 D3REPS=4 lab/scripts/t37b-rig.sh <out dir> E1 E2 D1 D3 D5 D6 PUSH D7 SENT D2` (about 32 min, one background invocation; the proxy is `t37b-auth-proxy.py`), then `python3 lab/scripts/t37b-grade.py <out dir>`. Each run's phase is the interval from the stub's last check of that session to the decision; the last media byte is the end of the last unbroken run of writes of at least 100 kB, as in Part A's corrections.

### Results

| # | Measured | Verdict |
| --- | --- | --- |
| B1 | **Teardown is `(cadence − phase) + 0.110 s`, in every run.** Twenty-eight grant withdrawals at 1, 2, 5, 10 and 30 s (n = 6, 6, 6, 6, 4), and eight key runs at 5 s, withdrawn and replaced under one `kid` (n = 4 each): overhead over the formula 0.007–0.143 s; worst teardown 0.79, 0.97, 0.87, 0.96 and 0.92 cadences; the 30 s row is not censored | **Pass** |
| B2 | **The shared-cache widening is gone.** Two runs of six staggered sessions at 5 s: every session ended within 0.012 s of its own `(cadence − phase) + 0.110 s`; worst 5.068 s (1.01 cadences), against Part A's 7.827 s on one affiliate | **Pass** |
| B3 | **No sentinel is admitted.** `revalidate` of `0`, `0.5` and `1.5` and a `revalidate` with no `expires` each ended in the relay's refusal at admission (zero bytes), logged as the server's fault: "asks to be revalidated more often than once a second", "answered a grant this relay cannot read: invalid type: floating point", "asks to be revalidated but never expires" | **Pass** |
| B4 | **A session with no cadence is not revoked by the withdrawal, and is by a push.** The grant withdrawn, the session still delivering 20.1 s later; the push ended it 0.207 s after; token expiry ends it in any case (D1b) | **Pass** (determined) |
| B5 | **A push is not a poll.** Decision-to-last-byte, n = 6 each: per session at a 30 s cadence median 0.188, worst 0.340 s; per session with no cadence worst 0.164 s; by prefix (which re-checks the kept affiliate too) worst 0.163 s. Every call answered `202`; the kept affiliate had zero continuity errors | **Pass** |
| B6 | **Expiry still bounds, and a second token holds the session.** D1a last byte +0.310 s from `exp`, D1b +0.106 s. D1c: the session delivered 11.3 s past the first token's expiry on the second; that token's withdrawal ended it 1.125 s later, as its phase (3.985 s of 5 s) predicts | **Pass** |
| B7 | **Outage is bounded by `expires`, at any cadence.** A 20 s outage inside a 60 s `expires`: no byte lost, the write gap 0.09 s for both affiliates, re-checks resumed. An outage past a 20 s `expires`: last byte +0.110 s at a 1 s cadence and +0.117 s at 5 s, the server's `end` event naming `expired`; the relay kept asking, 14 and 4 times in the 13 s | **Pass** |
| B8 | **No cache residue; the first-byte clause is not reliably met.** Ten of ten repetitions delivered, in two runs. Admission followed the grant by 0.025–0.27 s; first byte by 0.106–1.323 s, median 1.081 s in the first run and 0.475 s in the second, whose admission was 0.025–0.040 s. The spread lies after admission, in the passthrough export's live join. E2: the first channel had zero continuity errors across the addition, the second delivered 16.5 MB with zero | **Partly** |
| B9 | Sixty counted captures of the kept affiliate across all arms, zero continuity errors | **Pass** |

### What it changes

- **Revocation is bounded by one cadence, and by a push when an operator wants it faster.** The September relay's 1.54-cadence worst case, its integer-second floor and its three silent settings do not carry over: the cadence floor is still one second, but a commanded re-check ended a session in at most 0.34 s on loopback, and a cadence the relay cannot honour is refused where it is written. [Control](../docs/control-plane.md) §4.1's "nothing is pushed" and §8's "sub-second is not achievable at any setting" describe the older relay.
- **The hazard moves from a silent setting to the default.** A grant with no `revalidate`, which is what `moq auth serve` returns unless told otherwise, is never asked again: withdrawing it stops nothing until a push or its expiry. The operator's remedy is a call to the node holding the session, which the relay documents as one node with no cluster fan-out; clustering is not tested.
- **Outage tolerance is the grant's own `expires`.** The one-hour constant of D8 is gone; an operator who wants a bound sets one, per grant.

### Limits

The authorization server is the reference server behind a stub, so what it says of a real entitlement service is Part A's limit again. Loopback, one relay, one node: a push across a mesh is not measured. The push is timed from the decision, with the call issued directly after it; an operator's own latency to place the call is not included. Authorization request rate per session is read from Part A's cadence arithmetic (about one request per second at a 1 s cadence) and was not re-measured. D1c's in-band renewal is run through the CLI's second `--connect-token`, which attaches a token once; a client that renews a token before its expiry, through `Connection::tokens`, is not driven here. The first E1 run overlapped the session's audits, which touched the network and CPU while it ran.

## Corrections

**A poll-based bound must be measured at a randomised phase.** The first pass at D2 used an integer settle time, which placed every decision at the same point in the poll cycle and returned six readings agreeing to within 3 ms. That looked like an exceptionally tight distribution and was one measurement repeated six times. Randomising the sub-cadence offset turned it into the uniform spread the mechanism actually produces. The general rule: **when a mechanism is periodic, a repeat that does not randomise phase is not a repeat.**

**The client's reconnect budget is not the relay's revocation latency.** The first D2 pilot measured 10.032 s and the figure was the `moq` client's default 10 s `--backoff-timeout` — the period it spends re-dialling a relay that keeps refusing it — with the relay having actually revoked in about 25 ms. Any teardown measurement taken at a client must neutralise that budget, or it reports the client's give-up policy as the server's enforcement speed.

**A per-session bound measured one session at a time is a best case, not a bound.** D2's whole sweep ran a single subscriber per arm, and its result — worst case one cadence plus 0.110 s — was reported as the mechanism's bound and carried into three documents. It is the mechanism's _floor_: the relay serves re-checks from a shared cache, so the effect that widens the window only exists once a second session is present, and no amount of repetition at n=1 could have found it. The rule: **when a measured quantity depends on contention for a shared resource, one user of that resource measures the uncontended case and must be labelled as such.**

**The last write to a pipe is not the last byte of media.** D7's first reading gave teardowns of 14 to 18 s against a 5.1 s bound, which would have been a spectacular result. It was the subscriber client spending 10 s in its reconnect loop after the relay closed the session and then flushing its buffer on exit, so every session recorded a final small write about ten seconds after delivery had actually stopped. The last media byte is the end of the last unbroken _run_ of writes, and any instrument that records a stream's end by watching a pipe has to distinguish the two. This is the same lesson as the reconnect-budget correction above arriving through a different instrument, which is the argument for keeping the write profile rather than only the last timestamp.

**A control that is killed before it can report is not a control.** D7's control affiliate was still being served when the harness stopped, which is exactly the outcome the control exists to demonstrate — and because the harness killed the whole recorder rather than only the client, the recorder died mid-stream and wrote no record at all. Two runs reported "the control did not hold" when the control had in fact held perfectly. **Stop the subject, not the instrument:** a recorder that writes on end-of-input must be given an end of input.

**A provisioning criterion graded at the first media byte measures the export's join, not the control plane.** Part B's B8 asked for a median grant-to-first-byte of at most 0.5 s and read 1.081 s, then 0.475 s on a quiet re-run, while admission followed the grant by 0.03–0.27 s in all ten repetitions. The variation sat after admission, in where the passthrough export joins the live edge. Grade an enabling arm at the auth server's `connect` event and report the first byte beside it.

## Open

**What an operator can do about D6 today, and whether it is enough, is unresolved.** The hazard is a configuration, so the mitigations are all procedural: assert the endpoint's `Cache-Control` in deployment tests, keep token lifetimes short so the backstop is tight, and monitor the authorization request rate — a session that has stopped re-checking is visible as an absence at the endpoint, which is the only place it _is_ visible. None of that is measured here and none of it is as good as the relay refusing to admit a session it cannot later revoke. Part B: the redesigned relay refuses the grants that reached that state through a cadence, and leaves the no-cadence default to a push. Whether an operator would accept the procedural version is a question for a deployment, not for this rig.

**How the unrevocable configurations interact with clustering is unknown**, and it is the case most likely to produce one accidentally. A mesh where one node's authorization endpoint returns a usable `max-age` and another's does not would revoke on some nodes and not others, and nothing here tests it. This compounds the clustering gap already recorded under _Limits_.

**Whether the one-hour default staleness window is deliberate is not known from here.** D8 establishes what the constant is and that the neighbouring doc comment contradicts it. Whether `DEFAULT_STALE` was chosen as roughly three times a typical twenty-minute `max-age` — in which case the comment is right for one cadence and wrong for all others — or as an independent value, is a question for the authors, and it lapsed unasked: upstream removed `DEFAULT_STALE` when the relay began admitting sessions through `moq-auth` leases (#3688).

**The revocation-latency figures are recorded for a case this deployment does not have.** Sub-second is unreachable and a few seconds is acceptable for a primary broadcast feed, so nothing here is outstanding on latency. Two things would become live if that changed: the cost of holding the bound is one authorization request per session per second — a thousand-session estate means a thousand requests a second against the entitlement service purely to hold it — and **how close the multi-session window gets to the documented 2× is not established.** D7 sampled six phases at one cadence and found 1.54×; what session count or phase distribution reaches the rest of the margin would need a sweep over both, and until then 1.54× is a measured maximum rather than a bound.

**The relay does not warn at startup about configurations where nothing can authenticate.** An earlier draft of this section asserted that it does, and used it as the precedent for the report above. It does not: every `tracing::warn!` in `Auth::new` at build `fd4f5d82e` is a _deprecation_ notice (`--auth-tls-*`, `--auth-key-dir` with a URL, `--auth-public-api`), and the remaining checks are `anyhow::ensure!` hard errors on mutually exclusive flags. There is no startup diagnostic for a configuration that is merely hazardous, which weakens the report's "do what you already do elsewhere" framing and is why [#3605](https://github.com/moq-dev/moq/issues/3605) argues from the hazard instead. [#3603](https://github.com/moq-dev/moq/issues/3603) was filed before this was established and its third suggestion cited the non-existent warning as precedent; **that has been corrected in the issue body and noted in a comment on the thread**, so the suggestion now rests on the hazard and on the fact that it asks for a new class of diagnostic rather than another instance of an existing one.
