# moq-receiver: install guide

This package receives one MPEG-TS service over MoQ from a relay on the internet and sends it to your equipment as UDP, unicast or multicast: the source's own packets, timed on its own PCR, seven to a datagram. It installs as one service, `moq-receiver`, that starts at boot and restarts itself if it stops.

## What you need

- A Linux host, x86-64 or arm64, with systemd (a VM is fine), its clock kept by NTP or PTP: Ubuntu 24.04 or 26.04, Debian 13, or RHEL 9 or 10 and their rebuilds (Rocky, Alma) with [EPEL](https://docs.fedoraproject.org/en-US/epel/) enabled.
- Two programs, which install adds through your package manager (`apt` or `dnf`) unless the host has them: `moq`, which receives, from the MoQ project's release, and TSDuck (`tsp`), which sends the UDP, from TSDuck's. The package names each file and its SHA-256 in `PACKAGES`, and installs nothing that does not match; it adds no repository or signing key. A host with TSDuck already (any recent version) keeps its own. On other distributions, such as Ubuntu 22.04 or Debian 12, `moq` runs but TSDuck publishes no package: [build TSDuck](https://tsduck.io/docs/tsduck-dev.html) first.
- HTTPS from that host to `github.com`, where both releases are, or the files of `PACKAGES` in a `packages/` directory beside `receiver.sh`, or on your own mirror, named in `receiver.env` as `PACKAGE_MIRROR`.
- Outbound UDP from that host to the relay's port, which is in the relay address. No inbound port is opened.
- A route from it to your UDP destination.
- Four values from the sender: the relay address, its certificate fingerprint, a token and the broadcast name.

## Install

1. Unpack the package and go into it:

   ```bash
   tar xzf moq-receiver-<version>.tar.gz && cd moq-receiver-<version>
   ```

2. Copy `receiver.env.example` to `receiver.env` and fill in the four values from the sender and your UDP destination (`OUTPUT`, as `ip:port`). Leave the rest. The file holds the token: keep it private. A multicast `OUTPUT` goes out with TTL 1 on the interface your routing table gives the group; to pick the interface, add a route, for example `ip route add 239.1.1.1/32 dev eth1`.
3. Check, which changes nothing and stops at the first problem it finds, saying what it is:

   ```bash
   ./receiver.sh check receiver.env
   ```

4. Install. It runs the same checks first, installs the two programs, then starts the service and prints its status:

   ```bash
   sudo ./receiver.sh install receiver.env
   ```

The service should be live on your equipment within about 20 s. Once installed, you can delete the `receiver.env` you filled in: the service keeps its own copy, readable by root only. Where the host's kernel caps UDP socket buffers below the 8 MB the service asks for (stock Ubuntu does), install raises the two limits, `net.core.rmem_max` and `net.core.wmem_max`, in `/etc/sysctl.d/90-moq-receiver.conf`; `uninstall` puts them back.

## Is it working?

```bash
sudo moq-receiver status
```

Healthy reads `ActiveState=active` and an output sample whose `TS bitrate` is near the source's rate (the sender gives it), one every 10 s. `NRestarts` counts the service's restarts. If the sender's relay is restarted or the network drops for a moment, the service recovers by itself within about 30 s, and `NRestarts` may go up by one or two. The warnings `status` lists include TSDuck's continuity reports: a few at a restart are expected; a steady stream means packets are arriving later than the service's delay.

## Host updates

Your host's automatic updates leave the service running, since a restart costs a few seconds of output: where the host has `needrestart` (Ubuntu's and Debian's default), the package tells it not to restart `moq-receiver`. Once an update has replaced a library the service uses, `status` says so; restart it in your next maintenance window:

```bash
sudo systemctl restart moq-receiver
```

## Upgrade and remove

To upgrade, unpack the new package and run its own copy (your settings are kept, and `moq` moves to the version the new package pins):

```bash
cd moq-receiver-<new-version> && sudo ./receiver.sh upgrade
```

To remove everything the package installed (the service, its user, its files and settings, and the programs it added with the dependencies they brought, unless something else now needs them) and confirm nothing is left:

```bash
sudo moq-receiver uninstall
```

## If something is wrong

Send the sender the output of `check` or `status`, and of:

```bash
sudo journalctl -u moq-receiver --since "1 hour ago" > moq-receiver.log
```

The log contains no token.
