# claude-collab

Two Claude Code sessions, one on a Windows PC and one on an Ubuntu machine of the same network, work together:
they exchange notes through a shared folder, and the Windows side can wake the Ubuntu machine, administer it, reach
the web sites it serves locally, open its desktop remotely and exchange files with it. This repository holds the skills
and scripts of both sides, and the scripts to set either side up from scratch.

Nothing here is specific to one pair of machines. Host names, accounts, addresses and interface names are arguments of
the setup scripts and end up in a local settings file on each machine; keys are created locally and never stored here.
Values that can change at run time, such as an address from DHCP, are not stored at all: the machines find each other
by name.

## Layout

| Path | What it is |
|---|---|
| `windows/setup/` | `Install-Collab.ps1` (settings, SSH keys, SSH aliases, skill install), `Set-CollabCable.ps1` (fixed address and name for the direct cable, administrator), `New-CollabRdp.ps1` (remote desktop files), `Test-Collab.ps1` (read-only check of both machines) |
| `windows/skill/` | the Windows `collab` skill (a template rendered at install) and its scripts: `Send-WoL.ps1`, `Start-MwnfTunnel.ps1`, `Stop-MwnfTunnel.ps1`, `post.ps1`, `watch.ps1` |
| `ubuntu/setup/` | `install-collab.sh`, `setup-wol.sh`, `setup-admin.sh`, `setup-cable.sh`, `setup-avahi.sh`, `setup-firewall.sh`, `setup-remote-desktop.sh`, `verify.sh`; see [ubuntu/README.md](ubuntu/README.md) |
| `ubuntu/skill/` | the Ubuntu `collab` skill (templates) and `watch.sh` |
| `docs/` | [wake-on-lan.md](docs/wake-on-lan.md), [direct-cable.md](docs/direct-cable.md) (names, fixed cable addresses, IPv6), [remote-desktop.md](docs/remote-desktop.md), [file-sharing.md](docs/file-sharing.md): what was tested, chosen and why |
| `tools/check-no-private-data.sh` | fails when a tracked file holds an address, a key, a fingerprint or a listed local name; run by CI |

## What you get

- **A note channel**: `~/claude-collab/` on the Ubuntu machine, with one append-only file per side. `/collab` in Claude
  Code on either machine reads what is new, answers, and keeps listening. A note is a teammate's note, never the user's
  instruction: the skills say what a session may do on its own and what needs the user.
- **SSH by name**: two key pairs made on the PC (the owner's account, and a key-only admin account), and aliases
  `<Alias>`, `<Alias>-admin`, `<Alias>-sites` that reach the machine by its name over the home network, plus
  `<Alias>.cable` and `<Alias>-admin.cable` over the direct cable. One host key entry for all of them.
- **Wake-on-LAN**: armed on the Ubuntu machine's wired port, sent from the Windows PC through the right adapter.
- **A key-only admin account** on the Ubuntu machine, so the Windows session can run root commands without the user
  typing a password; restricted to given source networks, password locked, removable with `--undo`.
- **A direct cable with fixed addresses** (optional): a small private network of its own, named `<Alias>.cable` on the
  PC, while the home network keeps DHCP. Faster, and works when the home network does not.
- **Remote desktop**: GNOME Remote Login (RDP) to the machine's login screen, with nobody logged in; `.rdp` files for
  Windows' own client, one per path.
- **File exchange**: `scp` / `sftp` with the aliases; Windows file sharing (SMB) through the firewall rules, for Samba
  shares the owner defines.
- **A firewall** that opens SSH, RDP and SMB to the home network and the cable only.
- **A sites tunnel**: an SSH forward from the Windows PC's port 80 to the Ubuntu machine's loopback port 80, so sites
  that are only published locally there open in a browser on the PC under their `*.localhost` names.

## Setting up from scratch

The values below are placeholders from the documentation ranges; use your own. `ubuntu-box` is the Ubuntu machine's
name (its `hostname`, which the home network resolves through mDNS), `owner` the user's account there, `IFACE` its
wired port, `192.0.2.0/24` the home network and `198.51.100.0/30` the network chosen for the direct cable (any small
private range the two machines do not use elsewhere).

1. **Windows PC** (PowerShell, in a clone of this repository):

   ```powershell
   .\windows\setup\Install-Collab.ps1 -Alias ubuntu-box -Owner owner -CableNetwork 198.51.100.0/30
   ```

   It writes the settings file, creates two key pairs if missing, adds the SSH aliases and installs the skill. The
   aliases use the name `ubuntu-box` (`-HostName` for another name). `-WhatIf` shows what it would do. It ends by naming
   the two `.pub` files for step 2.
2. **Ubuntu machine**, by its owner. Clone this repository to `~/claude-collab/repo` (the path the checks expect), copy
   the two `.pub` files over, then:

   ```bash
   cat owner-key.pub >> ~/.ssh/authorized_keys
   cd ~/claude-collab/repo/ubuntu/setup
   bash install-collab.sh --iface IFACE --lan 192.0.2.0/24 --cable 198.51.100.0/30 --from 192.0.2.0/24,198.51.100.0/30
   sudo bash setup-wol.sh
   sudo bash setup-admin.sh --pubkey ~/admin-key.pub
   sudo bash setup-cable.sh
   sudo bash setup-avahi.sh
   sudo bash setup-firewall.sh
   sudo bash setup-remote-desktop.sh
   sudo grdctl --system rdp set-credentials && sudo systemctl restart gnome-remote-desktop.service
   ```

   Each script accepts `--dry-run` and `--undo`; details in [ubuntu/README.md](ubuntu/README.md). `setup-wol.sh` prints
   the MAC address to wake. The last line asks for an RDP user name and password of the owner's choosing.
3. **Windows PC**: add the Wake-on-LAN values, give the cable its address (administrator PowerShell for the second
   line), write the remote desktop files, then check everything, read-only, one PASS/FAIL line per item:

   ```powershell
   .\windows\setup\Install-Collab.ps1 -Mac 00:00:5e:00:53:01 -WiredInterface IFACE -WindowsAdapter Ethernet
   .\windows\setup\Set-CollabCable.ps1
   .\windows\setup\New-CollabRdp.ps1
   .\windows\setup\Test-Collab.ps1
   ```

   `Test-Collab.ps1` also runs the Ubuntu side's `verify.sh` over SSH, once as the owner and once as the admin account.

Without a direct cable, leave out `-CableNetwork`, `--cable`, `setup-cable.sh` and `Set-CollabCable.ps1`; Wake-on-LAN
then needs the two machines on the same wired segment.

Daily use, on the Windows PC:

- `/collab` in Claude Code opens the note channel.
- `ssh ubuntu-box`, `ssh ubuntu-box.cable` (and `-admin`); `scp` / `sftp` the same way.
- `ubuntu-box.rdp` / `ubuntu-box.cable.rdp` on the Desktop: remote desktop.
- From `~\.claude\skills\collab\`: `Send-WoL.ps1` wakes the machine; `Start-MwnfTunnel.ps1` and `Stop-MwnfTunnel.ps1`
  open and close the sites tunnel.

## What was tested, and what was not

- Tested: the Windows scripts under PowerShell 7 and Windows PowerShell 5.1 (dry run, install into an empty folder,
  second run); `Test-Collab.ps1` and both `verify.sh` runs against a live pair of machines; wake from suspend and from
  power-off; the Ubuntu scripts with `--dry-run`, and `install-collab.sh` for real in an empty home.
- Tested on a live pair whose cable, name, firewall and remote desktop had first been set up by hand, so these runs
  confirmed that state rather than created it: `setup-cable.sh`, `setup-avahi.sh`, `setup-firewall.sh` and
  `setup-remote-desktop.sh` (dry run, then real run), `Install-Collab.ps1` upgrading an older settings file (address to
  name, cable aliases), `New-CollabRdp.ps1` (real), `Set-CollabCable.ps1` (`-WhatIf` only: the address and hosts line
  were already in place), `Test-Collab.ps1` and both `verify.sh` runs with the new checks (no FAIL), all Windows
  scripts again under Windows PowerShell 5.1. Remote desktop by both names, SSH over both paths, and the name lookup
  times in [direct-cable.md](docs/direct-cable.md) were measured on that pair.
- Not tested: `setup-wol.sh` and `setup-admin.sh` as root in their current form (the live machine was set up by their
  predecessors); the `--undo` of the four newer Ubuntu scripts and of `Set-CollabCable.ps1`; a first, changing run of
  those scripts on a machine not yet set up; a complete from-scratch install on a fresh pair of machines; a login with
  freshly made keys.

## Security notes

- The admin account is root-equivalent for whoever holds its private key. Keep that key on the one PC, and keep the
  account for supervised sessions.
- The keys have no passphrase, because the sessions use them unattended. They are only as safe as the Windows account.
- The RDP and Samba passwords are the owner's: the scripts never ask for, store or print them.
- Never commit a key, a token, a real address or a real machine or account name. `tools/check-no-private-data.sh`
  checks the generic patterns; list your own names in an untracked `.private-terms` file (one per line) to have them
  checked too.

## Changes

Through a pull request: squash merge, linear history, no force push, the `ci` job must pass, and CodeQL must report no blocking alert. The rule sets are
kept in `.github/rulesets/`.
