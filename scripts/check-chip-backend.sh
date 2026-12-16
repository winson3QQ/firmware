#!/bin/bash
# check-chip-backend.sh ROOTFS_DIR [--se] — Batman #255: an image is a chip image exactly when it was asked for one.
#   --se given:     the helper carries the chip backend (the Go package path batman-prov/se608 is in it) and
#                   /etc/batman-build says BATMAN_PROV_BACKEND=se
#   --se not given: the helper carries no chip backend and /etc/batman-build has no BATMAN_PROV_BACKEND line
# build-board.sh step 7 runs it on the extracted rootfs (so a card is never made from a rootfs of the other kind, also
# with --card-only), CI on the rootfs its artifacts carry. Its self-test is scripts/test-check-chip-backend.sh.
# Any input that cannot be read is a FAIL, never a pass.
set -u
fail(){ echo "check-chip-backend: FAIL: $*" >&2; exit 1; }
R=""; SE=""
for a in "$@"; do
	case "$a" in
		--se) SE=1 ;;
		--*) fail "unknown option $a" ;;
		*) [ -z "$R" ] || fail "usage: check-chip-backend.sh ROOTFS_DIR [--se]"; R=$a ;;
	esac
done
[ -n "$R" ] || fail "usage: check-chip-backend.sh ROOTFS_DIR [--se]"
H=$R/usr/bin/batman-provhelper B=$R/etc/batman-build
[ -f "$H" ] && [ ! -L "$H" ] || fail "no regular /usr/bin/batman-provhelper in $R"
[ -f "$B" ] && [ ! -L "$B" ] || fail "no regular /etc/batman-build in $R"
[ -r "$H" ] && [ -r "$B" ] || fail "cannot read the helper or /etc/batman-build in $R"
SEN=$(grep -c 'batman-prov/se608' "$H"); rc=$?
[ $rc -le 1 ] || fail "cannot scan the helper (grep rc $rc)"
STAMP=$(grep '^BATMAN_PROV_BACKEND=' "$B"); rc=$?
[ $rc -le 1 ] || fail "cannot scan /etc/batman-build (grep rc $rc)"
if [ -n "$SE" ]; then
	[ "$SEN" -gt 0 ] || fail "--se: the helper in this rootfs carries no chip backend (stale build? build without --card-only first)"
else
	[ "$SEN" = 0 ] || fail "the helper in this rootfs carries the chip backend but --se was not given (a chip image is built and carded with --se)"
fi
# the stamp names the chip backend exactly when the helper carries it (#255 review of firmware #51)
if [ "$SEN" -gt 0 ]; then
	[ "$STAMP" = BATMAN_PROV_BACKEND=se ] || fail "/etc/batman-build disagrees with the helper (chip backend in the helper, stamp [${STAMP}])"
else
	[ -z "$STAMP" ] || fail "/etc/batman-build disagrees with the helper (no chip backend in the helper, stamp [${STAMP}])"
fi
echo "check-chip-backend: ok (chip backend in the helper: $([ -n "$SE" ] && echo yes || echo no))"
