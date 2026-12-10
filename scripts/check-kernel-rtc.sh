#!/bin/sh
# scripts/check-kernel-rtc.sh <board> — #174 (Batman docs/design/174-rtc-boot-design-v5.md D2, O4; trace X1):
# the built kernel of an RTC board must
#   (1) NOT have CONFIG_RTC_SYSTOHC=y — the kernel's 11-minute mode would copy unauthenticated NTP time into the RTC
#       (O4: only the owner's time/set and bench tools write it);
#   (2) carry the DS3231 OSF backport a091e1ba3b68 — rtc-ds1307 refuses to read a DS3231 whose OSF is set;
#   (3) build rtc-ds1307 (=y or =m).
# Boards without an RTC (ekh-bcm2710) are not checked. Exit 0 = ok, 1 = a check failed, 2 = cannot check (no build
# tree: a check that finds nothing to look at must not pass).
# Written before the change: on the 2026-12-10 build (.config:5069 CONFIG_RTC_SYSTOHC=y, no backport) it exits 1.
set -u
BOARD=${1:?usage: check-kernel-rtc.sh <board>}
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
if grep -q 'DS1307_BIT_OSF\|OSF.*EINVAL\|-EINVAL.*OSF' "$K/drivers/rtc/rtc-ds1307.c" && \
   awk '/case ds_3231:/{f=1} f&&/OSF/{print; exit}' "$K/drivers/rtc/rtc-ds1307.c" | grep -q OSF && \
   ls target/linux/generic/backport-6.*/*rtc-ds1307*OSF* target/linux/generic/backport-6.*/*ds3231*osf* 2>/dev/null | grep -q .; then
	echo "ok   $BOARD: DS3231 OSF backport present"
else echo "FAIL $BOARD: DS3231 OSF backport a091e1ba3b68 missing (target/linux/generic/backport-6.*)"; bad=1; fi
if grep -Eq '^CONFIG_RTC_DRV_DS1307=(y|m)' "$K/.config"; then echo "ok   $BOARD: rtc-ds1307 built"
else echo "FAIL $BOARD: CONFIG_RTC_DRV_DS1307 not built"; bad=1; fi
exit $bad
