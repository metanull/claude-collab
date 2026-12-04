# Remote desktop from the Windows PC to the Ubuntu machine: what was chosen and why

Findings from testing graphical remote access between a Windows 11 PC and an Ubuntu 26.04 desktop (GNOME 50,
Wayland only, NVIDIA driver, a monitor attached) on the same home network and a direct cable. No machine-specific
value is recorded here. `ubuntu/setup/setup-remote-desktop.sh` applies the result, `windows/setup/New-CollabRdp.ps1`
writes the client files.

## The choice: GNOME Remote Login

`gnome-remote-desktop` in **system mode** ("Remote Login"), RDP on port 3389, client: Windows' own `mstsc`.

- Works with nobody logged in: the client sees the Ubuntu login screen in a separate headless session, and after the
  login gets the user's own session. Disconnecting leaves that session running for the next connection.
- Network Level Authentication (CredSSP) and TLS 1.3. A first user name and password (set with `grdctl`, separate from
  the Ubuntu login) are asked before anything is shown; then the normal Ubuntu login.
- Comes with Ubuntu Desktop; no extra package, no X11 needed.

### Other options tested and dropped

| Option | Result | Why not |
|---|---|---|
| GNOME desktop sharing (user mode) | live desktop shown (view-only test) | needs a logged-in, unlocked session at the monitor: useless after a reboot without autologin |
| xrdp + Xfce | TLS and the xrdp login stage work, Xfce renders | GNOME 50 has no X11 session any more, so a second desktop (Xfce) is needed; no NLA |
| TigerVNC + Xfce | VeNCrypt X509 handshake, Xfce renders | same second desktop, plus a third-party viewer on Windows |
| X11 forwarding over SSH | server side ready | single applications only, and Windows has no X server by default |

## Setting it up

On the Ubuntu machine (values from `~/.config/claude-collab/config`):

```bash
sudo bash setup-remote-desktop.sh      # certificate for NAME, NAME.local, NAME.cable (+ cable address), enable
sudo grdctl --system rdp set-credentials
sudo systemctl restart gnome-remote-desktop.service
sudo bash setup-firewall.sh            # port 3389 from the home network and the cable only
```

On the Windows PC: `.\windows\setup\New-CollabRdp.ps1` writes `<Alias>.rdp` and `<Alias>.cable.rdp` to the Desktop.

## Things worth knowing

- **Credentials are read at start only.** After `set-credentials`, restart the service (this ends an open remote
  session). "Credentials are not set, denying client" in the journal means the daemon started without them.
- **No TPM is needed.** `grdctl` prints "Init TPM credentials failed ... using GKeyFile as fallback": the credentials
  then live in a file only root and the service account can read.
- **A new certificate needs no restart**: the running daemon serves it to the next connection.
- **`use redirection server name:i:1` is required in the .rdp file.** After the Ubuntu login, GNOME hands the connection
  over to the user's session ("server redirection"). Without that line mstsc ignores the redirect's server name and
  GNOME shows a warning that the connection is not secure (RDSTLS). The setting exists only in .rdp files.
- **The security dialog.** Since the April 2026 Windows update, opening an unsigned .rdp file always shows a security
  dialog with every redirection unticked; tick Clipboard each time. A connection typed straight into `mstsc /v:` does
  not show it, but then lacks the redirection setting above. Signing the .rdp file (`rdpsign`) with a certificate the
  PC trusts is the documented way to avoid the dialog; not done here.
- **What GNOME's RDP server redirects**: clipboard (text and files), audio, microphone, camera, display resizing.
  Printers, smart cards and security keys (WebAuthn): no sign of support, so ticking them changes nothing.
- **Accounts.** Ubuntu cannot log in with a personal Microsoft account (Entra ID work accounts only, through `authd`).
  mstsc pre-fills the Windows account; the .rdp file's `username:s:` line puts the RDP user name there instead.
- **Connecting by name was slow (about 40 s)** until the machine's name stopped resolving to IPv6 addresses that the
  firewall drops: see [direct-cable.md](direct-cable.md).
- **First connection**: mstsc warns that the certificate is self-signed. Compare its thumbprint with
  `sudo openssl x509 -in <certificate> -noout -fingerprint -sha1` on the machine (mstsc shows SHA-1;
  `grdctl --system status` shows SHA-256), then tick "Don't ask me again".

## Undo

`sudo bash setup-remote-desktop.sh --undo` disables the service (certificate kept);
`sudo grdctl --system rdp clear-credentials` removes the credentials; `setup-firewall.sh --undo` removes the rules.
