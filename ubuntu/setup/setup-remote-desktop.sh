#!/usr/bin/env bash
# GNOME Remote Login: remote desktop (RDP) to this machine's login screen, usable with nobody logged in.
# Run as root:
#
#   sudo bash setup-remote-desktop.sh [--host NAME] [--cable NETWORK] [--renew]   # certificate, enable
#   sudo bash setup-remote-desktop.sh --undo                                      # disable (certificate kept)
#   bash setup-remote-desktop.sh --dry-run                                        # no root: show what would be done
#
#   --host    this machine's name. Default: UBUNTU_HOST of the sudo caller's ~/.config/claude-collab/config,
#             else `hostname`. Example: ubuntu-box
#   --cable   the direct cable's network (see setup-cable.sh). Default: CABLE_NETWORK of that file.
#             Example: 198.51.100.0/30
#   --renew   make a new certificate even if the current one already names everything.
#
# What it does (safe to run again):
#   1. A self-signed TLS certificate (10 years) for the names NAME, NAME.local, NAME.cable and the
#      cable address of this machine, in the gnome-remote-desktop service account's folder. Kept when
#      the current one already has these names (and --renew is not given).
#   2. grdctl --system rdp set-tls-cert / set-tls-key / enable; the service enabled at boot and started.
#      A running service picks up a new certificate without a restart.
# Not done here: the RDP user name and password. The owner sets them once, then restarts the service
# (the daemon reads them only at start; that restart ends an open remote session):
#      sudo grdctl --system rdp set-credentials
#      sudo systemctl restart gnome-remote-desktop.service
# Without a TPM, grdctl notes "Init TPM credentials failed ... using GKeyFile as fallback": the
# credentials are then kept in a file only root and the service can read. No TPM is needed.
# The firewall rule for port 3389 is setup-firewall.sh.
set -euo pipefail
export LC_ALL=C

usage() { sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; }

HOST=""; CABLE=""; RENEW=0; UNDO=0; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --host)    HOST="${2:?--host needs a value}"; shift ;;
        --cable)   CABLE="${2:?--cable needs a value}"; shift ;;
        --renew)   RENEW=1 ;;
        --undo)    UNDO=1 ;;
        --dry-run) DRY=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

CONF_USER=${SUDO_USER:-$(id -un)}
CONF="$(getent passwd "$CONF_USER" | cut -d: -f6)/.config/claude-collab/config"
cfg_get() { [[ -r "$CONF" ]] && sed -n "s/^$1=//p" "$CONF" | head -n 1; return 0; }
[[ -n "$HOST" ]]  || HOST=$(cfg_get UBUNTU_HOST)
[[ -n "$HOST" ]]  || HOST=$(hostname)
[[ -n "$CABLE" ]] || CABLE=$(cfg_get CABLE_NETWORK)
[[ "$HOST" =~ ^[A-Za-z0-9-]+$ ]] || { echo "Invalid host name: $HOST" >&2; exit 2; }
[[ -z "$CABLE" || "$CABLE" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([12][0-9]|30)$ ]] || { echo "Invalid cable network: $CABLE" >&2; exit 2; }
command -v grdctl >/dev/null || { echo "grdctl not found: install gnome-remote-desktop (Ubuntu Desktop has it)." >&2; exit 1; }
getent passwd gnome-remote-desktop >/dev/null || { echo "No gnome-remote-desktop service account: is the package complete?" >&2; exit 1; }
[[ $DRY -eq 1 || $EUID -eq 0 ]] || { echo "Run with sudo (or add --dry-run)." >&2; exit 1; }

DIR="$(getent passwd gnome-remote-desktop | cut -d: -f6)/.local/share/gnome-remote-desktop"
CRT="$DIR/rdp-tls.crt"; KEY="$DIR/rdp-tls.key"
UNIT=gnome-remote-desktop.service

run() { if [[ $DRY -eq 1 ]]; then echo "   would run: $*"; else "$@"; fi; }
runq() { if [[ $DRY -eq 1 ]]; then echo "   would run: $*"; else "$@" >/dev/null 2>&1; fi; }   # grdctl repeats a TPM notice

if [[ $UNDO -eq 1 ]]; then
    echo "== Disable GNOME Remote Login (certificate and credentials kept; clear them with grdctl --system rdp clear-credentials)"
    runq grdctl --system rdp disable
    run systemctl disable --now "$UNIT"
    exit 0
fi

host_of() {
    local a b c d len=${1#*/} n
    IFS=. read -r a b c d <<<"${1%/*}"
    n=$(( ((a << 24) | (b << 16) | (c << 8) | d) & ((0xFFFFFFFF << (32 - len)) & 0xFFFFFFFF) ))
    n=$(( n + $2 ))
    echo "$(( (n >> 24) & 255 )).$(( (n >> 16) & 255 )).$(( (n >> 8) & 255 )).$(( n & 255 ))"
}
SAN="DNS:$HOST,DNS:$HOST.local,DNS:$HOST.cable"
[[ -n "$CABLE" ]] && SAN+=",IP:$(host_of "$CABLE" 2)"
want=$(tr ',' '\n' <<<"$SAN" | sed 's/^IP:/IP Address:/' | sort | xargs)

echo "== 1. TLS certificate $CRT"
have=""
if [[ -r "$CRT" ]]; then   # not readable without root: then a dry run shows the names it would use
    have=$(openssl x509 -in "$CRT" -noout -ext subjectAltName 2>/dev/null | tail -n +2 | tr ',' '\n' | sed 's/^ *//' | sort | xargs)
fi
if [[ $RENEW -eq 0 && -n "$have" && "$have" == "$want" ]]; then
    echo "   present and names $SAN: kept"
else
    echo "   ${have:+current names: $have; }new names: $SAN"
    if [[ $DRY -eq 1 ]]; then echo "   would create a new key and certificate (RSA 4096, 10 years), previous pair kept as *.prev"
    else
        install -d -o gnome-remote-desktop -g gnome-remote-desktop -m 700 "$DIR"
        tmp=$(mktemp -d)
        openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes -keyout "$tmp/key" -out "$tmp/crt" \
            -subj "/CN=$HOST" -addext "subjectAltName=$SAN" -addext "extendedKeyUsage=serverAuth" 2>/dev/null
        for f in "$CRT" "$KEY"; do [[ -e "$f" ]] && cp -p "$f" "$f.prev"; done
        install -o gnome-remote-desktop -g gnome-remote-desktop -m 600 "$tmp/key" "$KEY"
        install -o gnome-remote-desktop -g gnome-remote-desktop -m 644 "$tmp/crt" "$CRT"
        rm -rf -- "$tmp"
        echo "   created"
    fi
fi

echo "== 2. Register and enable"
runq grdctl --system rdp set-tls-cert "$CRT"
runq grdctl --system rdp set-tls-key "$KEY"
runq grdctl --system rdp enable
run systemctl enable --now "$UNIT"

if [[ $DRY -eq 0 ]]; then
    echo
    grdctl --system status 2>/dev/null | grep -E 'Unit status|Status|Port|TLS fingerprint' | sed 's/^[[:space:]]*/   /'
    echo "   Compare the TLS fingerprint with what the RDP client shows at the first connection."
    echo "If not done yet, set the RDP user name and password, then restart (ends an open remote session):"
    echo "   sudo grdctl --system rdp set-credentials && sudo systemctl restart $UNIT"
fi
