#!/usr/bin/env bash
# Make this machine's name (mDNS, avahi) answer with its home-network IPv4 address only. Run as root:
#
#   sudo bash setup-avahi.sh [--iface IFACE]   # set it
#   sudo bash setup-avahi.sh --undo            # put the original avahi-daemon.conf back
#   bash setup-avahi.sh --dry-run              # no root: show what would change
#
#   --iface  the wired port of the direct cable, on which the name is no longer announced.
#            Default: WOL_IFACE of the sudo caller's ~/.config/claude-collab/config.
#
# Why: other machines on the network (Windows included) find this one by name through mDNS. By default
# avahi announces every address on every port, so the name sometimes resolved to the direct cable's
# address instead of the home network's, and it also returned global IPv6 addresses. With IPv6 closed in
# the firewall, a client that tries those first waited about 40 s before falling back to IPv4.
# The cable has its own name, in the other machine's hosts file. IPv6 itself stays enabled.
#
# What it does (safe to run again): in /etc/avahi/avahi-daemon.conf sets
#   use-ipv6=no                 (no mDNS over IPv6)
#   publish-aaaa-on-ipv4=no     (no IPv6 addresses in the answers)
#   deny-interfaces=IFACE       (nothing announced on the cable)
# keeps the original file once in /var/lib/claude-collab/, and restarts avahi-daemon.
set -euo pipefail
export LC_ALL=C

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; }

IFACE=""; UNDO=0; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --iface)   IFACE="${2:?--iface needs a value}"; shift ;;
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
[[ -n "$IFACE" ]] || IFACE=$(cfg_get WOL_IFACE)
[[ $DRY -eq 1 || $EUID -eq 0 ]] || { echo "Run with sudo (or add --dry-run)." >&2; exit 1; }

FILE=/etc/avahi/avahi-daemon.conf
ORIG=/var/lib/claude-collab/avahi-daemon.conf.orig
[[ -f "$FILE" ]] || { echo "$FILE not found: is avahi-daemon installed?" >&2; exit 1; }

run() { if [[ $DRY -eq 1 ]]; then echo "   would run: $*"; else "$@"; fi; }

if [[ $UNDO -eq 1 ]]; then
    [[ -f "$ORIG" ]] || { echo "No saved original in $ORIG: this script did not change $FILE. Nothing changed." >&2; exit 1; }
    echo "== Restore $FILE from $ORIG"
    run install -m 644 "$ORIG" "$FILE"
    run systemctl restart avahi-daemon
    run rm -f -- "$ORIG"
    exit 0
fi

[[ -n "$IFACE" ]] || { echo "No interface: give --iface IFACE, or run install-collab.sh first." >&2; exit 2; }
[[ "$IFACE" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "Invalid interface name: $IFACE" >&2; exit 2; }

# set_key KEY VALUE TEXT: replace an existing 'KEY=' or '#KEY=' line; if there is none, add it to the right section
set_key() {
    local key=$1 value=$2 section=$3 text=$4
    if grep -Eq "^#?[[:space:]]*$key=" <<<"$text"; then
        sed -E "0,/^#?[[:space:]]*$key=.*/s//$key=$value/" <<<"$text"
    else
        sed -E "/^\[$section\]/a $key=$value" <<<"$text"
    fi
}
old=$(<"$FILE")
new=$(set_key use-ipv6 no server "$old")
new=$(set_key deny-interfaces "$IFACE" server "$new")
new=$(set_key publish-aaaa-on-ipv4 no publish "$new")

echo "== $FILE"
if [[ "$old" == "$new" ]]; then
    echo "   already set (use-ipv6=no, deny-interfaces=$IFACE, publish-aaaa-on-ipv4=no), not restarted"
    exit 0
fi
diff <(printf '%s\n' "$old") <(printf '%s\n' "$new") | sed 's/^/   /' || true
if [[ $DRY -eq 1 ]]; then echo "   would write these changes and restart avahi-daemon"; exit 0; fi
if [[ ! -e "$ORIG" ]]; then install -d -m 755 "$(dirname "$ORIG")"; cp -p "$FILE" "$ORIG"; fi
printf '%s\n' "$new" > "$FILE"
systemctl restart avahi-daemon
echo "   written; avahi-daemon restarted ($(systemctl is-active avahi-daemon))"
