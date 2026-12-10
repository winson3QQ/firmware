#!/bin/bash
# scripts/test-sysfixtime-174.sh — Batman #174 (174-rtc-boot-design-v5 D3, trace S9 / T3 / T4 offline): the patched
# sysfixtime under busybox sh with fakes for date / hwclock / sed paths. boot: clock earlier than BUILD -> date -s
# BUILD; later -> nothing; no time-bounds -> nothing; never hwclock -w. stop: never hwclock -w.
# Written before the change: the stock sysfixtime runs hwclock -w at stop and bumps to the newest /etc mtime.
set -u
BB=$(command -v busybox) || { echo "FAIL busybox needed"; exit 1; }
S=${1:-$(dirname "$0")/../package/base-files/files/etc/init.d/sysfixtime}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }
: > "$T/rtc0"; printf '#!/bin/sh\necho "hwclock $*" >> %s/log\n' "$T" > "$T/hwclock"; chmod 755 "$T/hwclock"
run(){ # <clock> <bounds: build|none> <fn>
	rm -f "$T/log"; echo "$1" > "$T/clock"
	if [ "$2" = none ]; then rm -f "$T/bounds"; else printf 'FLOOR=1735689600\nCEIL=4102444800\nBUILD=1765324800\n' > "$T/bounds"; fi
	{ echo "date(){ case \"\$1\" in +%s) cat $T/clock;; -s) echo \"date \$*\" >> $T/log;; esac; }"
	  sed -e '1d' -e "s#/dev/rtc0#$T/rtc0#; s#/sbin/hwclock#$T/hwclock#; s#/usr/share/batman/time-bounds#$T/bounds#" "$S"
	  echo "$3"; } > "$T/s"
	"$BB" sh "$T/s" >/dev/null 2>&1; tr '\n' ';' < "$T/log" 2>/dev/null; }
ck "boot, clock before BUILD -> date -s BUILD"  "$(run 1700000000 build boot)" "hwclock -s -u -f $T/rtc0;date -s @1765324800;"
ck "boot, clock after BUILD -> nothing"         "$(run 1790000000 build boot)" "hwclock -s -u -f $T/rtc0;"
ck "boot, no time-bounds -> nothing"            "$(run 1700000000 none boot)"  "hwclock -s -u -f $T/rtc0;"
ck "stop never writes the RTC"                  "$(run 1790000000 build stop)" ""
ck "nowhere hwclock -w"                         "$(grep -c 'hwclock_save\|-w -u' "$S")" 0
echo "--- sysfixtime-174: $pass ok, $bad FAIL"; [ $((pass+bad)) -gt 0 ] && [ $bad -eq 0 ]
