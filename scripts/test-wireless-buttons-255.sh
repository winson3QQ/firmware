#!/bin/bash
# test-wireless-buttons-255.sh — the rfkill and wps buttons on a Batman #255 image (docs/design/255-state-layout.md
# §6.1, r10 §3; trace §8): at runtime nothing writes the wireless (a change goes through R and a reboot), so on an
# image with batconverge (/rom or /etc) both buttons do nothing but log — no uci write, no `wifi up`, no WPS. On an
# image without batconverge they behave as upstream. The real scripts from this tree with their fixed paths pointed
# at stubs. Nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
RF=${RFKILL:-$FW/package/base-files/files/etc/rc.button/rfkill}
WP=${WPS:-$FW/package/network/services/hostapd/files/wps-hotplug.sh}
for f in "$RF" "$WP"; do [ -f "$f" ] || { echo "FAIL no $f"; exit 1; }; done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/lib" "$T/rom/etc/init.d" "$T/etc/init.d"
for c in uci wifi ubus logger; do printf '#!/bin/sh\necho "%s $*" >> %s/calls\n' "$c" "$T" > "$T/bin/$c"; chmod +x "$T/bin/$c"; done
# ubus list prints one hostapd object so upstream wps really calls wps_start
printf '#!/bin/sh\necho "ubus $*" >> %s/calls\ncase "$*" in *list*hostapd*) echo hostapd.wlan0 ;; esac\n' "$T" > "$T/bin/ubus"
cat > "$T/lib/functions.sh" <<'EOF'
config_load(){ :; }
config_foreach(){ "$1" radio0; "$1" radio1; }
config_get(){ eval "$1="; }
EOF
fix(){ sed -e "s#/lib/functions.sh#$T/lib/functions.sh#g" -e "s#/rom/etc/init.d/batconverge#$T/rom/etc/init.d/batconverge#g" \
	-e "s# /etc/init.d/batconverge# $T/etc/init.d/batconverge#g" "$1" > "$T/$2"; }
fix "$RF" rfkill; fix "$WP" wps
for f in rfkill wps; do grep -q "$T/rom/etc/init.d/batconverge" "$T/$f" || { echo "FAIL $f has no batconverge check"; exit 1; }; done
pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "BAD  $1: got [$2] want [$3]"; fi; }
where(){ rm -f "$T/rom/etc/init.d/batconverge" "$T/etc/init.d/batconverge"; case "$1" in rom) : > "$T/rom/etc/init.d/batconverge" ;; etc) : > "$T/etc/init.d/batconverge" ;; esac; }
press(){ # <script> -> which of: uci-write wifi-up wps-start (or "none")
	rm -f "$T/calls"
	(ACTION=released BUTTON=$1 SEEN=1 PATH="$T/bin:/usr/bin:/bin" sh -c ". '$T/$1'") >/dev/null 2>&1
	sleep 0.3
	r=""
	grep -qE '^uci (set|commit)' "$T/calls" 2>/dev/null && r="${r}uci-write "
	grep -q '^wifi up' "$T/calls" 2>/dev/null && r="${r}wifi-up "
	grep -q 'wps_start' "$T/calls" 2>/dev/null && r="${r}wps-start "
	echo "${r:-none}"
}
for w in rom etc; do
	where $w
	ck "rfkill, batconverge in /$w: nothing" "$(press rfkill)" none
	ck "wps, batconverge in /$w: nothing"    "$(press wps)" none
done
where none
ck "rfkill, no batconverge: upstream (uci write + wifi up)" "$(press rfkill)" "uci-write wifi-up "
ck "wps, no batconverge: upstream (wps_start)"              "$(press wps)" "wps-start "
echo "wireless-buttons-255 tests: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
