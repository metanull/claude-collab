#!/usr/bin/env bash
# ufw rules for reaching this machine from the other one: SSH (22), remote desktop (RDP, 3389) and file
# sharing (SMB, 445), from the home network and over the direct cable only. Run as root:
#
#   sudo bash setup-firewall.sh [--lan NETWORKS] [--cable NETWORK] [--iface IFACE]   # add the rules
#   sudo bash setup-firewall.sh [same values] --undo                                # delete them again
#   bash setup-firewall.sh [same values] --dry-run                                  # show the ufw commands only
#
#   --lan      home networks, comma-separated. Default: LAN_FROM of the sudo caller's
#              ~/.config/claude-collab/config (written by install-collab.sh). Example: 192.0.2.0/24
#   --cable    the direct cable's network. Default: CABLE_NETWORK of that file. Example: 198.51.100.0/30
#   --iface    the wired port of the cable. Default: WOL_IFACE of that file.
#   --no-smb   leave port 445 out (no file sharing).
#
# Rules (each with a comment; ufw skips a rule that already exists):
#   allow 22, 3389, 445/tcp from every --lan network
#   allow 22, 3389, 445/tcp in on --iface from the --cable network
#   reject 22 and 3389/tcp over IPv6. IPv6 stays enabled; the point is speed: a client that tries an
#   IPv6 address first (Windows does) gets an immediate refusal and falls back to IPv4, instead of
#   waiting for a silently dropped connection (about 20 s per address). Rules added earlier, such as
#   SSH from fe80::/10, keep their place before these.
# ufw itself is not enabled or disabled here: if it is inactive the rules wait until it is enabled.
set -euo pipefail
export LC_ALL=C

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }

LAN=""; CABLE=""; IFACE=""; SMB=1; UNDO=0; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --lan)     LAN="${2:?--lan needs a value}"; shift ;;
        --cable)   CABLE="${2:?--cable needs a value}"; shift ;;
        --iface)   IFACE="${2:?--iface needs a value}"; shift ;;
        --no-smb)  SMB=0 ;;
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
[[ -n "$LAN" ]]   || LAN=$(cfg_get LAN_FROM)
[[ -n "$CABLE" ]] || CABLE=$(cfg_get CABLE_NETWORK)
[[ -n "$IFACE" ]] || IFACE=$(cfg_get WOL_IFACE)
NET='([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}'
[[ -n "$LAN" || -n "$CABLE" ]] || { echo "Nothing to do: give --lan and/or --cable (or set LAN_FROM / CABLE_NETWORK with install-collab.sh)." >&2; exit 2; }
[[ -z "$LAN" || "$LAN" =~ ^$NET(,$NET)*$ ]] || { echo "Invalid --lan value: IPv4 networks, comma-separated." >&2; exit 2; }
[[ -z "$CABLE" || "$CABLE" =~ ^$NET$ ]] || { echo "Invalid --cable value: one IPv4 network." >&2; exit 2; }
if [[ -n "$CABLE" ]]; then
    [[ "$IFACE" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "The cable rules need the wired port: give --iface IFACE." >&2; exit 2; }
fi
command -v ufw >/dev/null || { echo "ufw not found (apt install ufw)." >&2; exit 1; }
[[ $DRY -eq 1 || $EUID -eq 0 ]] || { echo "Run with sudo (or add --dry-run)." >&2; exit 1; }

declare -A PORT_NAME=([22]=SSH [3389]=RDP [445]=Samba)
PORTS=(22 3389); [[ $SMB -eq 1 ]] && PORTS+=(445)

# rule ARGS... : add (or with --undo delete) one ufw rule
rule() {
    local verb=(); [[ $UNDO -eq 1 ]] && verb=(delete)
    if [[ $DRY -eq 1 ]]; then echo "   would run: ufw ${verb[*]:+${verb[*]} }$*"
    else ufw "${verb[@]}" "$@" | sed 's/^/   /'; fi
}

echo "== Home network: ${LAN:-(none)}"
IFS=, read -r -a NETS <<<"$LAN"
for net in "${NETS[@]}"; do
    for p in "${PORTS[@]}"; do rule allow from "$net" to any port "$p" proto tcp comment "${PORT_NAME[$p]} (LAN)"; done
done

echo "== Direct cable: ${CABLE:-(none)} on ${IFACE:-?}"
if [[ -n "$CABLE" ]]; then
    for p in "${PORTS[@]}"; do rule allow in on "$IFACE" from "$CABLE" to any port "$p" proto tcp comment "${PORT_NAME[$p]} (cable)"; done
fi

echo "== IPv6: refuse at once instead of dropping (clients fall back to IPv4)"
rule reject proto tcp from ::/0 to any port 3389 comment 'RDP IPv6: refuse fast, clients fall back to IPv4'
rule reject proto tcp from ::/0 to any port 22 comment 'SSH IPv6 (non link-local): refuse fast'

echo
if [[ $DRY -eq 0 ]]; then
    st=$(ufw status | head -n 1)
    echo "$st"
    [[ "$st" == *inactive* ]] && echo "ufw is inactive: these rules apply once it is enabled (sudo ufw enable)."
fi
exit 0
