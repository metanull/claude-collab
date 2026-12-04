# The direct cable, names and IPv6

The Windows PC and the Ubuntu machine are joined twice: through the home network (Wi-Fi, DHCP) and by a direct
network cable (the Wake-on-LAN cable, see [wake-on-lan.md](wake-on-lan.md)). This page explains how both paths got
stable names. No machine-specific value is recorded here; the examples use documentation addresses.

## Two names, two paths

| Name on the PC | Path | Address | Resolved by |
|---|---|---|---|
| `<Alias>` | home network | DHCP, may change | mDNS (avahi on the Ubuntu machine), at each connection |
| `<Alias>.cable` | direct cable | fixed, second address of the cable network | the PC's hosts file |

The home-network address is never written anywhere: the name finds it. The cable gets a small fixed network of its own
(a /30 is enough, for example `198.51.100.0/30`), because with no DHCP server on a cable both ends otherwise fall back to
random link-local addresses (169.254.x.x) that change and cannot be named. The PC takes the first address, the Ubuntu
machine the second; neither has a gateway on the cable, so only traffic between the two machines uses it and the
internet stays on the home network.

- Windows: `windows/setup/Set-CollabCable.ps1` (administrator) sets the address and the hosts line.
- Ubuntu: `ubuntu/setup/setup-cable.sh` sets the address on the wired port's NetworkManager profile, next to its
  Wake-on-LAN value; nmcli writes it back to the netplan file, so it survives a reboot.
- SSH: `<Alias>.cable` and `<Alias>-admin.cable` aliases; every alias has `HostKeyAlias <Alias>`, so one known_hosts
  entry covers both paths. Remote desktop: `<Alias>.cable.rdp`.
- The cable measured 1 Gbps and under 1 ms; the Wi-Fi path 26 to 93 ms.
- Wake-on-LAN still works: the magic packet is a broadcast sent from the PC's cable adapter, whatever its address.

## Why the name needed fixing (avahi)

Out of the box, avahi on Ubuntu announces every address of every port. Two problems followed once the cable had a
real address:

1. `<Alias>` sometimes resolved to the cable address instead of the home-network one (whichever answer came first).
2. It also returned the machine's global IPv6 addresses. The firewall allows SSH and RDP over IPv4 only, and it
   dropped IPv6 silently, so Windows (which tries IPv6 first) waited about 20 s per IPv6 address before falling back:
   **42 s** to open an RDP connection by name.

`ubuntu/setup/setup-avahi.sh` sets, in `/etc/avahi/avahi-daemon.conf`:

```ini
use-ipv6=no                # [server]
deny-interfaces=IFACE      # [server]: nothing announced on the cable
publish-aaaa-on-ipv4=no    # [publish]: no IPv6 addresses in the answers
```

After that the name returns the home-network IPv4 address only and a connection by name opens in about 0.1 s (a cold
lookup occasionally takes 2 to 3 s). **IPv6 itself stays enabled** on both machines; only the name stops advertising
it. As a second line, `setup-firewall.sh` makes the firewall *refuse* IPv6 SSH and RDP instead of dropping it, so a
client that still tries IPv6 falls back at once (about 2.5 s per address on Windows, which retries a refused
connection, instead of 20 s).

`ssh` uses `AddressFamily inet` in the home-network aliases for the same reason.

## Undo

- Windows: `.\Set-CollabCable.ps1 -Undo` (administrator).
- Ubuntu: `sudo bash setup-cable.sh --undo`, `sudo bash setup-avahi.sh --undo` (each restores what it saved on its
  first run).
