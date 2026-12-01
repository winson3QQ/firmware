#!/bin/bash
# test-wireless-writers-255.sh <rootfs dir> — every file of the image that may write the wireless uci config must be
# listed, with its disposition, in scripts/wireless-writers-255.txt (Batman #255 SL-2, docs/design/255-state-layout.md
# §6.1, r10 §3; trace §8): a new writer (a feed update, a new package) fails the build until someone decides what it
# does to "nothing writes the wireless at runtime". The scan is the one rc-probe16 used: shell / ucode / binaries that
# mention a wireless uci write; the rpcd ACLs (test-acl-wireless-255.sh), LuCI menus and views (they go through the
# ACLs) are left to their own checks. Limit: a compiled program that writes through a uci library without the
# literal strings (openmanetd) is not seen by this scan — those are covered by their patch and its Batman-Witness.
# Negative control: an unlisted writer planted in a copy is caught.
# Nothing scanned = FAIL.
set -u
TREE=$(cd "$(dirname "$0")/.." && pwd)
ROOT=${1:?usage: $0 <rootfs dir>}
LIST=${WRITERS_LIST:-$TREE/scripts/wireless-writers-255.txt}
[ -d "$ROOT/etc" ] || { echo "FAIL $ROOT is not a rootfs"; exit 1; }
[ -f "$LIST" ] || { echo "FAIL no $LIST"; exit 1; }
# a literal wireless uci write, or an indirect one: `wifi config` (detect: mac80211.uc / morse.sh piped into uci batch)
PAT="uci[^|]*(set|delete|commit|batch)[^|]*wireless|\"wireless\"|'wireless'|wifi config|/sbin/wifi config"
scan(){ # <root> -> relative paths of candidate writers
	( cd "$1" && grep -rlE "$PAT" etc lib sbin usr/bin usr/sbin usr/lib usr/libexec usr/share/ucode usr/share/rpcd/ucode 2>/dev/null ) \
		| grep -vE '^usr/lib/lua/luci/view/|^usr/lib/opkg/info/|\.(so|ko)(\.[0-9]+)*$' | sort -u
}
listed(){ sed -n 's/^\([^#[:space:]][^[:space:]]*\).*/\1/p' "$LIST" | sort -u; }
n=0; f=0
found=$(scan "$ROOT")
[ -n "$found" ] || { echo "FAIL nothing scanned under $ROOT"; exit 1; }
unlisted=$(comm -23 <(printf '%s\n' "$found") <(listed))
n=$((n + 1))
if [ -z "$unlisted" ]; then echo "ok   every wireless writer in the image is listed ($(printf '%s\n' "$found" | wc -l) files)"
else f=$((f + 1)); echo "FAIL wireless writers without a disposition in $(basename "$LIST"):"; printf '     %s\n' $unlisted; fi
gone=$(comm -13 <(printf '%s\n' "$found") <(listed))
[ -z "$gone" ] || { echo "info listed but not in this image (another board / package set):"; printf '     %s\n' $gone; }
# negative control: plant an unlisted writer in a minimal copy
NC=$(mktemp -d); trap 'rm -rf "$NC"' EXIT
mkdir -p "$NC/etc/hotplug.d/net" "$NC/usr/bin"
printf '#!/bin/sh\nuci set wireless.radio1.channel=9\nuci commit wireless\n' > "$NC/etc/hotplug.d/net/99-planted"
n=$((n + 1))
if comm -23 <(scan "$NC") <(listed) | grep -q '99-planted'; then echo "ok   negative control: an unlisted writer is caught"
else f=$((f + 1)); echo "FAIL negative control: the planted writer was not caught"; fi
echo "TEST-WIRELESS-WRITERS root=$ROOT cases=$n fails=$f"; [ "$n" -gt 0 ] && [ "$f" = 0 ]
