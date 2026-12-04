#!/usr/bin/env bash
# Fixed IPv4 address on the wired port that is cabled directly to the other machine. Run as root:
#
#   sudo bash setup-cable.sh [--cable NETWORK] [--iface IFACE] [--profile PROFILE]   # set it
#   sudo bash setup-cable.sh [--iface IFACE] [--profile PROFILE] --undo              # put the previous values back
#   bash setup-cable.sh [--cable NETWORK] --dry-run                                  # no root: show what would be done
#
#   --cable    the cable's network, /30 or wider. The other machine takes its first address, this
#              machine the second. Default: CABLE_NETWORK of the sudo caller's
#              ~/.config/claude-collab/config (written by install-collab.sh). Example: 198.51.100.0/30
#   --iface    the wired port. Default: WOL_IFACE of that file (the cable is the Wake-on-LAN cable).
#   --profile  its NetworkManager profile. Default: WOL_PROFILE of that file, else the profile active
#              on the interface.
#
# Why: with no DHCP server on a direct cable both ends fall back to random link-local addresses,
# which change and cannot be named. A fixed pair lets both machines use one name for the cable
# (<host>.cable in the other machine's hosts file) while the home network keeps DHCP.
#
# What it does (safe to run again):
#   1. Remembers the profile's IPv4 method, addresses, gateway and link-local values in
#      /var/lib/claude-collab/ (first run only).
#   2. nmcli connection modify PROFILE ipv4.method manual ipv4.addresses ADDRESS/PREFIX
#      ipv4.gateway "" ipv4.link-local disabled   (no gateway: only traffic between the two machines
#      uses the cable). The profile's Wake-on-LAN value is not touched; on Ubuntu nmcli writes the
#      change back to the netplan file, so it survives a reboot.
#   3. Re-activates the profile if the port does not have the address yet (brief link drop).
set -euo pipefail
export LC_ALL=C

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; }

CABLE=""; IFACE=""; PROFILE=""; UNDO=0; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --cable)   CABLE="${2:?--cable needs a value}"; shift ;;
        --iface)   IFACE="${2:?--iface needs a value}"; shift ;;
        --profile) PROFILE="${2:?--profile needs a value}"; shift ;;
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
[[ -n "$CABLE" ]]   || CABLE=$(cfg_get CABLE_NETWORK)
[[ -n "$IFACE" ]]   || IFACE=$(cfg_get WOL_IFACE)
[[ -n "$PROFILE" ]] || PROFILE=$(cfg_get WOL_PROFILE)
[[ -n "$IFACE" ]] || { echo "No interface: give --iface IFACE, or run install-collab.sh first (it writes $CONF)." >&2; exit 2; }
[[ "$IFACE" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "Invalid interface name: $IFACE" >&2; exit 2; }
[[ -e "/sys/class/net/$IFACE" ]] || { echo "No such interface: $IFACE" >&2; exit 1; }
command -v nmcli >/dev/null || { echo "nmcli not found: this script needs NetworkManager." >&2; exit 1; }
[[ $DRY -eq 1 || $EUID -eq 0 ]] || { echo "Run with sudo (or add --dry-run)." >&2; exit 1; }

if [[ -z "$PROFILE" ]]; then
    PROFILE=$(nmcli -g GENERAL.CONNECTION device show "$IFACE" 2>/dev/null || true)
    [[ -n "$PROFILE" ]] || { echo "No active NetworkManager profile on $IFACE (no link?). Give --profile NAME." >&2; exit 1; }
fi
nmcli -g connection.id connection show "$PROFILE" >/dev/null 2>&1 || { echo "Profile '$PROFILE' not found." >&2; exit 1; }

STATE_DIR=/var/lib/claude-collab
STATE="$STATE_DIR/cable-previous-${PROFILE//[^A-Za-z0-9_.-]/_}"
FIELDS=(ipv4.method ipv4.addresses ipv4.gateway ipv4.link-local)

run() { if [[ $DRY -eq 1 ]]; then echo "   would run: $*"; else "$@"; fi; }
runq() { if [[ $DRY -eq 1 ]]; then echo "   would run: $*"; else "$@" >/dev/null; fi; }
get() { nmcli -g "$1" connection show "$PROFILE" 2>/dev/null; }
show() {
    echo "   profile $PROFILE: method $(get ipv4.method), addresses '$(get ipv4.addresses)', gateway '$(get ipv4.gateway)', link-local $(get ipv4.link-local), wake-on-lan $(get 802-3-ethernet.wake-on-lan)"
    echo "   $IFACE now: $(ip -4 -br addr show dev "$IFACE" | awk '{$1=$2=""; print}' | xargs)"
}

if [[ $UNDO -eq 1 ]]; then
    [[ -r "$STATE" ]] || { echo "No saved values in $STATE: this script did not change profile '$PROFILE'. Nothing changed." >&2; exit 1; }
    echo "== Cable address on $IFACE: back to the saved values"
    args=()
    while IFS='=' read -r k v; do args+=("$k" "$v"); done < "$STATE"
    run nmcli connection modify "$PROFILE" "${args[@]}"
    runq nmcli connection up "$PROFILE" || echo "   could not re-activate $PROFILE; the values apply at the next activation"
    run rm -f -- "$STATE"
    [[ $DRY -eq 1 ]] || show
    exit 0
fi

[[ -n "$CABLE" ]] || { echo "No cable network: give --cable NETWORK, or run install-collab.sh --cable NETWORK first." >&2; exit 2; }
[[ "$CABLE" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([12][0-9]|30)$ ]] || { echo "Invalid cable network '$CABLE': one IPv4 network, /30 or wider." >&2; exit 2; }

# address N of the network (1 = the other machine, 2 = this one)
host_of() {
    local a b c d len=${1#*/} n
    IFS=. read -r a b c d <<<"${1%/*}"
    n=$(( ((a << 24) | (b << 16) | (c << 8) | d) & ((0xFFFFFFFF << (32 - len)) & 0xFFFFFFFF) ))
    n=$(( n + $2 ))
    echo "$(( (n >> 24) & 255 )).$(( (n >> 16) & 255 )).$(( (n >> 8) & 255 )).$(( n & 255 ))"
}
PREFIX=${CABLE#*/}
ADDR="$(host_of "$CABLE" 2)/$PREFIX"
PEER=$(host_of "$CABLE" 1)

echo "== 1. Profile '$PROFILE' on $IFACE"
show

echo "== 2. Set $ADDR, no gateway, no link-local (the other machine: $PEER)"
if [[ "$(get ipv4.method)" == manual && "$(get ipv4.addresses)" == "$ADDR" && -z "$(get ipv4.gateway)" && "$(get ipv4.link-local)" =~ ^(2|disabled)$ ]]; then
    echo "   already set, profile left as it is"
else
    # remember the values this run replaces (first change only), for --undo
    if [[ ! -e "$STATE" ]]; then
        if [[ $DRY -eq 1 ]]; then echo "   would save the current values to $STATE"
        else
            install -d -m 755 "$STATE_DIR"
            # addresses first, so that restoring 'manual' or 'auto' works in one nmcli call
            { for f in ipv4.addresses ipv4.gateway ipv4.link-local ipv4.method; do printf '%s=%s\n' "$f" "$(get "$f")"; done; } > "$STATE"
        fi
    fi
    run nmcli connection modify "$PROFILE" ipv4.method manual ipv4.addresses "$ADDR" ipv4.gateway "" ipv4.link-local disabled
fi

echo "== 3. Apply"
if ip -4 -o addr show dev "$IFACE" | grep -q " ${ADDR%/*}/"; then
    if [[ -n "$(ip -4 -o addr show dev "$IFACE" | grep -v " ${ADDR%/*}/")" ]]; then
        runq nmcli connection up "$PROFILE" || echo "   could not re-activate $PROFILE"
    else
        echo "   $IFACE already has $ADDR only, profile not re-activated"
    fi
else
    runq nmcli connection up "$PROFILE" || echo "   could not re-activate $PROFILE (no link?); the address applies at the next activation"
fi
[[ $DRY -eq 1 ]] || show

echo
echo "This machine on the cable: ${ADDR%/*}. Give the other machine ${PEER}/$PREFIX, no gateway, and a name for ${ADDR%/*}."
