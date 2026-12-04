# Exchanging files between the two machines

Three ways, all over the home network and the direct cable alike. No machine-specific value is recorded here.

## From the console: scp and sftp (nothing to set up)

The SSH aliases and keys of `Install-Collab.ps1` already allow it, with no password:

```powershell
scp .\report.pdf ubuntu-box.cable:~/              # PC -> machine, over the cable
scp ubuntu-box:~/notes.txt .                      # machine -> PC, over the home network
sftp ubuntu-box.cable                             # interactive
```

GNOME Files on the Ubuntu machine can also open `sftp://` and `smb://` addresses (Other Locations).

## From Explorer: Samba (Windows file sharing)

Samba shares folders of the Ubuntu machine to Windows. Shares are the owner's choice, so no script creates them; a
minimal share in `/etc/samba/smb.conf`:

```ini
[DATA]
   path = /srv/data
   read only = no
   valid users = owner
```

```bash
sudo apt install samba wsdd-server        # wsdd-server: the machine appears under Network in Explorer
sudo smbpasswd -a owner                    # the Samba password, separate from the Ubuntu login
sudo systemctl restart smbd
sudo bash setup-firewall.sh                # port 445 from the home network and the cable (--no-smb to leave it out)
```

In Explorer: `\\ubuntu-box\DATA` or, faster, `\\ubuntu-box.cable\DATA`; sign in as the owner with the Samba password
and tick "Remember my credentials". A drive letter: `net use Z: \\ubuntu-box.cable\DATA /persistent:yes`.

`setup-firewall.sh` opens port 445 only. Network discovery (so the machine appears under Network) also needs
WS-Discovery (UDP 3702, TCP 5357) and mDNS (UDP 5353) from the home network, if they are not open yet.

## Inside the remote desktop: copy and paste

GNOME Remote Login redirects the clipboard, files included: copy in Explorer, paste in GNOME Files. Clipboard is
ticked in the security dialog when opening the .rdp file. Good for a few files; use the other two for many or large
ones.
