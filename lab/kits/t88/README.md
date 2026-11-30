# moq-receiver: install guide

This package receives one MPEG-TS service over MoQ from a relay on the internet and sends it to your equipment as RTP at a constant rate, unicast or multicast. It installs as one service, `moq-receiver`, that starts at boot and restarts itself if it stops.

## What you need

- A Linux x86-64 host with systemd (a VM is fine), its clock kept by NTP or PTP. `MANIFEST` lists the oldest glibc it runs on; `check` tests it.
- Outbound UDP from that host to the relay's port, which is in the relay address. No inbound port is opened.
- A route from it to your RTP destination.
- Four values from the sender: the relay address, its certificate fingerprint, a token and the broadcast name.

## Install

1. Unpack the package and go into it:

   ```bash
   tar xzf moq-receiver-<version>.tar.gz && cd moq-receiver-<version>
   ```

2. Copy `receiver.env.example` to `receiver.env` and fill in the four values from the sender and your RTP destination (`OUTPUT`, as `ip:port`). Set `MODE` if the sender names one. Leave the rest. The file holds the token: keep it private. A multicast `OUTPUT` goes out with TTL 1 on the interface your routing table gives the group; to pick the interface, add a route, for example `ip route add 239.1.1.1/32 dev eth1`.
3. **For an ST 2022-7 pair**, install the package on two hosts, one per network, each with its own `receiver.env` from the sender: `MODE=passthrough`, and the same `RATE` and `SSRC` on both. The two hosts then send identical RTP, which the receiver merges.
4. Check, which changes nothing and stops at the first problem it finds, saying what it is:

   ```bash
   ./receiver.sh check receiver.env
   ```

5. Install. It runs the same checks first, then starts the service and prints its status:

   ```bash
   sudo ./receiver.sh install receiver.env
   ```

The service should be live on your equipment within about 15 s. Once installed, you can delete the `receiver.env` you filled in: the service keeps its own copy, readable by root only.

## Is it working?

```bash
sudo moq-receiver status
```

Healthy reads `ActiveState=active`, a pacer sample with `state=Live` and `media_rate_bps` near the service's rate. `late_drops`, `underruns`, `stalls` and `muted` count since the service last started; `NRestarts` counts its restarts. If the sender's relay is restarted or the network drops for a moment, the service recovers by itself within about 30 s, and `NRestarts` may go up by one. The journal's warnings about UDP buffer sizes, and on `MODE=passthrough` the occasional `media skipped upstream` of a few milliseconds, are harmless: nothing is lost, and `status` leaves the buffer warnings out.

## Upgrade and remove

To upgrade, unpack the new package and run its own copy (your settings are kept):

```bash
cd moq-receiver-<new-version> && sudo ./receiver.sh upgrade
```

To remove everything the package installed (the service, its user, its files and settings) and confirm nothing is left:

```bash
sudo moq-receiver uninstall
```

## If something is wrong

Send the sender the output of `check` or `status`, and of:

```bash
sudo journalctl -u moq-receiver --since "1 hour ago" > moq-receiver.log
```

The log contains no token.
