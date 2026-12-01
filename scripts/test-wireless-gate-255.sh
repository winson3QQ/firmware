#!/bin/bash
# test-wireless-gate-255.sh — the rom netifd-wireless.sh asks the Batman #255 wireless gate before a radio's setup
# (Batman docs/design/255-state-layout.md §6.1, trace §8 N40). Every way a radio comes up (boot, reload, wifi up,
# netifd respawn, hotplug) ends in a handler's setup through init_wireless_driver/add_driver; teardown never asks.
# The real netifd-wireless.sh from this tree with its fixed paths pointed into a temp root, jshn / ubus stubbed, a
# test driver. Cases: an image without batconverge (/rom nor /etc) is not gated; with batconverge in /rom or in /etc
# the gate decides; gate.sh missing or without the function refuses (fail closed); a refusal is "Device setup
# failed: BATMAN_GATE" with retry 0 and the driver's setup never runs; teardown always runs; the gate runs in a
# subshell. Nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
W=${WIFISCRIPTS:-$FW/package/network/config/wifi-scripts/files/lib/netifd/netifd-wireless.sh}
[ -f "$W" ] || { echo "FAIL no $W"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/lib/netifd" "$T/usr/share/libubox" "$T/rom/etc/init.d" "$T/etc/init.d" "$T/usr/lib/batman" "$T/bin"
cat > "$T/usr/share/libubox/jshn.sh" <<'EOF'
json_set_namespace(){ :; }; json_init(){ :; }; json_add_int(){ :; }; json_add_string(){ echo "JSON $1=$2" >&2; }
json_add_object(){ :; }; json_close_object(){ :; }; json_dump(){ echo '{}'; }; json_load(){ :; }; json_select(){ :; }
json_get_var(){ :; }; json_get_vars(){ :; }; json_add_array(){ :; }; json_close_array(){ :; }
EOF
: > "$T/lib/netifd/utils.sh"
printf '#!/bin/sh\necho "UBUS $*" >&2\n' > "$T/bin/ubus"; chmod +x "$T/bin/ubus"
sed -e "s#/usr/share/libubox/jshn.sh#$T/usr/share/libubox/jshn.sh#" \
	-e "s#/rom/etc/init.d/batconverge#$T/rom/etc/init.d/batconverge#g" \
	-e "s# /etc/init.d/batconverge# $T/etc/init.d/batconverge#g" \
	-e "s#/usr/lib/batman/gate.sh#$T/usr/lib/batman/gate.sh#g" "$W" > "$T/lib/netifd/netifd-wireless.sh"
if ! grep -q "$T/rom/etc/init.d/batconverge" "$T/lib/netifd/netifd-wireless.sh"; then
	echo "FAIL netifd-wireless.sh has no batconverge check"; exit 1
fi
gatestub(){ # <allow|deny|nofunc>
	# shellcheck disable=SC2016   # $1 in the generated gate.sh is expanded there, not here
	case "$1" in
	nofunc) printf 'LEAK=1\n' > "$T/usr/lib/batman/gate.sh" ;;
	*) printf 'LEAK=1\nbatman_wireless_gate(){ echo "WGATE $1" >&2; [ "%s" = allow ]; }\n' "$1" > "$T/usr/lib/batman/gate.sh" ;;
	esac
}
where(){ # <rom|etc|none>: where the image has batconverge
	rm -f "$T/rom/etc/init.d/batconverge" "$T/etc/init.d/batconverge"
	case "$1" in rom) : > "$T/rom/etc/init.d/batconverge" ;; etc) : > "$T/etc/init.d/batconverge" ;; esac
}
run(){ # <setup|teardown> -> "<driver ran?>|<gate asked?>|<failed?>|<leak?>"
	out=$(cd "$T" && PATH="$T/bin:/usr/bin:/bin" NETIFD_MAIN_DIR="$T/lib/netifd" bash -c '
		. "$0/lib/netifd/netifd-wireless.sh"
		drv_tst_setup(){ echo "DRV setup $1"; }; drv_tst_teardown(){ echo "DRV teardown $1"; }
		init_wireless_driver tst "$1" radio1 "{}"
		add_driver tst
		echo "LEAK=${LEAK:-}"' "$T" "$1" 2>"$T/err")
	echo "$(echo "$out" | grep -c '^DRV ')|$(grep -c '^WGATE radio1$' "$T/err")|$(echo "$out" | grep -c 'Device setup failed: BATMAN_GATE')$(grep -q 'UBUS.*notify' "$T/err" && echo "+notify")|$(echo "$out" | sed -n 's/^LEAK=//p')"
}
pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "BAD  $1: got [$2] want [$3]"; fi; }
where rom; gatestub allow
ck "gate allows: setup runs"                 "$(run setup)"    "1|1|0|"
gatestub deny
ck "gate refuses: no setup, BATMAN_GATE, retry 0 notified" "$(run setup)" "0|1|1+notify|"
ck "teardown never asks, always runs"        "$(run teardown)" "1|0|0|"
where etc
ck "batconverge only in /etc: gated"         "$(run setup)"    "0|1|1+notify|"
where rom; rm -f "$T/usr/lib/batman/gate.sh"
ck "gate.sh missing: refused"                "$(run setup)"    "0|0|1+notify|"
gatestub nofunc
ck "gate.sh without the function: refused"   "$(run setup)"    "0|0|1+notify|"
where none; gatestub deny
ck "no batconverge (v1.6): not gated"        "$(run setup)"    "1|0|0|"
echo "wireless-gate-255 (netifd) tests: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
