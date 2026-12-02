#!/bin/bash
# test-rc-gate-255.sh — /etc/rc.common runs the Batman #255 service gate before a procd service's start_service and
# reload_service (Batman docs/design/255-state-layout.md §6.2: init start, procd triggers and hotplug all come through
# here). The real rc.common, lib/functions.sh and service.sh from this tree in a fake root (IPKG_INSTROOT), procd.sh
# and the gate stubbed. Cases: allowed -> started / reloaded; refused -> neither, rc != 0; `boot` goes through start;
# an image without batconverge (pre-#255) is not gated; an image WITH batconverge but no gate.sh refuses (fail
# closed); the gate runs in a subshell (its variables do not leak into the init). Nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
BF=${BASEFILES:-$FW/package/base-files/files}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/lib/functions" "$T/etc/init.d" "$T/usr/lib/batman"
cp "$BF/lib/functions.sh" "$T/lib/functions.sh"; cp "$BF/lib/functions/service.sh" "$T/lib/functions/service.sh"
cp "$BF/etc/rc.common" "$T/rc.common"
cat > "$T/lib/functions/procd.sh" <<'EOF'
procd_open_service(){ :; }; procd_close_service(){ :; }; procd_lock(){ :; }; procd_kill(){ echo "KILLED $1" >&2; }
procd_running(){ return 1; }; _procd_ubus_call(){ :; }; _procd_status(){ :; }
EOF
cat > "$T/etc/init.d/svc" <<'EOF'
USE_PROCD=1
START=50
start_service(){ echo "STARTED RUNDIR=${RUNDIR:-unset}"; }
reload_service(){ echo "RELOADED"; }
EOF
# dockerd's init overrides boot() and calls rc_procd itself, never start() (found on a Pi 4, Batman #455: f5 verdict,
# dockerd started at S99 with no gate line): the gate must sit in rc_procd, not only in start().
cat > "$T/etc/init.d/ownboot" <<'EOF'
USE_PROCD=1
START=99
boot(){ rc_procd start_service; }
start_service(){ echo "STARTED"; }
EOF
gatestub(){ cat > "$T/usr/lib/batman/gate.sh" <<'EOF'
RUNDIR=/leaked
n=$(cat "$IPKG_INSTROOT/gate.calls" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$IPKG_INSTROOT/gate.calls"
batman_gate(){ echo "GATE $1" >&2; case "$GATE_ANSWER:$n" in allow:* | allow-then-deny:1) return 0 ;; esac; return 1; }
EOF
}
pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "BAD  $1: got [$2] want [$3]"; fi; }
run(){ s=${3:-svc}; rm -f "$T/gate.calls"; out=$(cd "$T" && IPKG_INSTROOT="$T" GATE_ANSWER=$1 sh "$T/rc.common" "$T/etc/init.d/$s" "$2" 2>"$T/err"); rc=$?; echo "$out|rc=$rc|$(grep -c "^GATE $s\$" "$T/err")$(grep -q "^KILLED $s\$" "$T/err" && echo "|killed")"; }

: > "$T/etc/init.d/batconverge"; gatestub
ck "allowed: start"        "$(run allow start)"  "STARTED RUNDIR=unset|rc=0|2"
ck "refused: start"        "$(run deny start)"   "|rc=1|1"
ck "allowed: boot"         "$(run allow boot)"   "STARTED RUNDIR=unset|rc=0|2"
ck "refused: boot"         "$(run deny boot)"    "|rc=1|1"
ck "allowed: reload"       "$(run allow reload)" "RELOADED|rc=0|1"
ck "refused: reload"       "$(run deny reload)"  "|rc=1|1"
ck "refused: restart does not start" "$(run deny restart | cut -d'|' -f1)" ""
ck "allowed: own boot() via rc_procd" "$(run allow boot ownboot)" "STARTED|rc=0|2"
# r3 B MINOR-2: the verdict changed between the first answer and `service set` -> the instance is killed, rc != 0
ck "allowed then refused: start killed" "$(run allow-then-deny start)" "STARTED RUNDIR=unset|rc=1|2|killed"
ck "allowed then refused: own boot() killed" "$(run allow-then-deny boot ownboot)" "STARTED|rc=1|2|killed"
ck "refused: own boot() via rc_procd" "$(run deny boot ownboot | cut -d'|' -f1,3)" "|1"
rm -f "$T/usr/lib/batman/gate.sh"
ck "batconverge image, gate.sh missing: refused" "$(run allow start)" "|rc=1|0"
rm -f "$T/etc/init.d/batconverge"
ck "pre-#255 image (no batconverge): not gated" "$(run deny start)" "STARTED RUNDIR=unset|rc=0|0"
# SL-2 (r9 A MINOR-10 / B 9): batconverge removed from the overlay but still in /rom -> still gated
mkdir -p "$T/rom/etc/init.d"; : > "$T/rom/etc/init.d/batconverge"; gatestub
ck "batconverge only in /rom: gated" "$(run deny start)" "|rc=1|1"
rm -f "$T/rom/etc/init.d/batconverge"
# On a rootfs (BASEFILES=witness-root: the image the artifacts carry) every gated service's init must start through
# rc_procd — the gate is there; an init that opens the procd service itself would bypass it (Batman #455).
if [ -d "$BF/etc/init.d" ] && [ -f "$BF/etc/init.d/batconverge" ]; then
	n=0
	for f in "$BF"/etc/init.d/dropbear "$BF"/etc/init.d/uhttpd "$BF"/etc/init.d/rpcd "$BF"/etc/init.d/openmanetd \
		"$BF"/etc/init.d/dockerd "$BF"/etc/init.d/ttyd "$BF"/etc/init.d/tailscale "$BF"/etc/init.d/dpp-handler \
		"$BF"/etc/init.d/batman-payload-*; do
		[ -f "$f" ] || continue
		n=$((n+1))
		ck "gated init $(basename "$f") opens no procd service itself" "$(grep -cE '^[^#]*procd_(open|close)_service' "$f")" 0
	done
	ck "gated inits found in the rootfs" "$([ $n -ge 4 ] && echo yes || echo "only $n")" yes
fi
echo "rc-gate-255 tests: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
