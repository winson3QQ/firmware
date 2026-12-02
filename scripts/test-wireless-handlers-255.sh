#!/bin/bash
# test-wireless-handlers-255.sh <rootfs dir> — every netifd wireless handler of the image must reach the Batman #255
# wireless gate (Batman docs/design/255-state-layout.md §6.1, trace §8): the gate sits in netifd-wireless.sh's
# setup dispatch (init_wireless_driver / add_driver), so a handler in lib/netifd/wireless/ must be a shell script
# that sources netifd-wireless.sh and calls init_wireless_driver. A handler written another way (ucode, a binary, a
# script with its own dispatch) would bring a radio up without the gate: the build fails. Negative controls: a
# planted ucode handler and a shell handler without init_wireless_driver are caught. Zero handlers = FAIL.
set -u
ROOT=${1:?usage: $0 <rootfs dir>}
judge(){ # <dir> -> offending handlers; rc 0 clean, 2 none found
	local d=$1 n=0 bad=0 f
	for f in "$d"/*; do
		[ -e "$f" ] || continue
		n=$((n + 1))
		if ! head -n 1 "$f" | grep -qE '^#!/bin/(ba)?sh'; then echo "$(basename "$f"): not a shell script"; bad=$((bad + 1)); continue; fi
		grep -qE '^\. .*netifd-wireless\.sh|^\. \$NETIFD_MAIN_DIR/netifd-wireless\.sh' "$f" || { echo "$(basename "$f"): does not source netifd-wireless.sh"; bad=$((bad + 1)); continue; }
		grep -qE '^[[:space:]]*init_wireless_driver[[:space:]]+"\$@"' "$f" || { echo "$(basename "$f"): does not dispatch through init_wireless_driver \"\$@\""; bad=$((bad + 1)); }
	done
	[ "$n" -gt 0 ] || return 2
	[ "$bad" = 0 ]
}
n=0; f=0
out=$(judge "$ROOT/lib/netifd/wireless"); rc=$?
case $rc in
0) n=$((n + 1)); echo "ok   every wireless handler goes through the gated dispatch: $(ls "$ROOT/lib/netifd/wireless" | tr '\n' ' ')" ;;
2) echo "FAIL no wireless handlers under $ROOT/lib/netifd/wireless"; exit 1 ;;
*) n=$((n + 1)); f=$((f + 1)); echo "FAIL handlers that bypass the gate:"; echo "$out" | sed 's/^/     /' ;;
esac
NC=$(mktemp -d); trap 'rm -rf "$NC"' EXIT
cp "$ROOT"/lib/netifd/wireless/* "$NC/" 2>/dev/null
printf '#!/usr/bin/ucode\nprint("up");\n' > "$NC/planted.uc"
n=$((n + 1)); if judge "$NC" >/dev/null; then echo "FAIL negative control: a ucode handler passed"; f=$((f + 1)); else echo "ok   negative control: a ucode handler is caught"; fi
rm -f "$NC/planted.uc"; printf '#!/bin/sh\n. /lib/netifd/netifd-wireless.sh\nmy_own_dispatch "$@"\n' > "$NC/planted.sh"
n=$((n + 1)); if judge "$NC" >/dev/null; then echo "FAIL negative control: a handler with its own dispatch passed"; f=$((f + 1)); else echo "ok   negative control: a handler with its own dispatch is caught"; fi
echo "TEST-WIRELESS-HANDLERS root=$ROOT cases=$n fails=$f"; [ "$n" -gt 0 ] && [ "$f" = 0 ]
