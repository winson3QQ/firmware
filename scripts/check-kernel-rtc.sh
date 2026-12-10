#!/bin/sh
# scripts/check-kernel-rtc.sh <board> — #174 (Batman docs/design/174-rtc-boot-design-v5.md D2, O4; trace X1):
# the built kernel of an RTC board must
#   (1) NOT have CONFIG_RTC_SYSTOHC=y — the kernel's 11-minute mode would copy unauthenticated NTP time into the RTC
#       (O4: only the owner's time/set and bench tools write it);
#   (2) carry the DS3231 OSF backport a091e1ba3b68 — it adds `case ds_3231:` to ds1307_get_time (OSF set -> -EINVAL)
#       and to ds1307_set_time (clear OSF); in a 6.6 driver without it ds_3231 is in neither function (probe only);
#   (3) build rtc-ds1307 (=y or =m).
# Boards without an RTC (ekh-bcm2710) are not checked. Exit 0 = ok, 1 = a check failed, 2 = cannot check (no build
# tree: a check that finds nothing to look at must not pass).
#   check-kernel-rtc.sh --osf-only <rtc-ds1307.c>   only check (2) on one file (its own negative control)
set -u
fnbody(){ awk -v fn="$1" 'index($0, "static int " fn "(") == 1 {f=1} f {print} f && /^}/ {exit}' "$2"; }
osf_ok(){
	[ -s "$1" ] || return 2
	fnbody ds1307_get_time "$1" | grep -q 'case ds_3231:' || return 1
	fnbody ds1307_get_time "$1" | grep -q 'DS1337_BIT_OSF' || return 1
	fnbody ds1307_set_time "$1" | grep -q 'case ds_3231:' || return 1
}
if [ "${1:-}" = --osf-only ]; then osf_ok "${2:-}"; exit $?; fi
BOARD=${1:?usage: check-kernel-rtc.sh <board> | --osf-only <rtc-ds1307.c>}
case "$BOARD" in
	ekh-bcm2711) SUB=bcm2711; CPU=a72;;
	ekh-bcm2710) echo "check-kernel-rtc: $BOARD has no RTC — not checked"; exit 0;;
	*) echo "check-kernel-rtc: unknown board $BOARD" >&2; exit 2;;
esac
K=$(ls -d build_dir/target-aarch64_cortex-${CPU}_musl/linux-bcm27xx_${SUB}/linux-6.* 2>/dev/null | head -1)
[ -n "$K" ] && [ -f "$K/.config" ] || { echo "check-kernel-rtc: no built kernel for $BOARD (looked in build_dir)" >&2; exit 2; }
bad=0
if grep -q '^CONFIG_RTC_SYSTOHC=y' "$K/.config"; then
	echo "FAIL $BOARD: CONFIG_RTC_SYSTOHC=y in $K/.config (#174 O4)"; bad=1
else echo "ok   $BOARD: RTC_SYSTOHC off"; fi
if osf_ok "$K/drivers/rtc/rtc-ds1307.c"; then echo "ok   $BOARD: DS3231 OSF backport present (ds_3231 in get_time and set_time)"
else echo "FAIL $BOARD: DS3231 OSF backport a091e1ba3b68 missing (target/linux/generic/backport-6.*)"; bad=1; fi
if grep -Eq '^CONFIG_RTC_DRV_DS1307=(y|m)' "$K/.config"; then echo "ok   $BOARD: rtc-ds1307 built"
else echo "FAIL $BOARD: CONFIG_RTC_DRV_DS1307 not built"; bad=1; fi
exit $bad
