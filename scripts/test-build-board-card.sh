#!/bin/bash
# test-build-board-card.sh — Batman #405 A group, `build-board.sh --card-only` on the new boot format (Batman
# docs/design/405-card-ots-design-v8.md §4.4, trace T-F1 / T-F2). The card step is scripts/lib-card.sh, which
# build-board.sh sources (as lib-sbom.sh, lib-wbox.sh); this test drives it with a fake feed whose
# scripts/build-ab-image.sh records the environment it got and whose card checkers record their arguments.
# No build, no root, no loop device.
#
# Contract the test fixes:
#   bb_relverify FEED OUT GO — the build step (tree owner, not root): GO build -o OUT ./cmd/batman-relverify, run in
#     FEED/feed/batman-prov/src with GOFLAGS=-mod=vendor and no GOOS / GOARCH from the caller (a HOST binary); on
#     failure rc 1 and no OUT.
#   bb_card BOARD OUTD VERK BOOTDIR ROOTFS SOC FEED — step 9 (--card-only, root):
#     ekh-bcm2711 (new format): EEPROM (env, "<timestamp> <sha256>") and MANIFEST (env, the signed update manifest S)
#       are required; PAYLOAD (env) defaults to OUTD/batman-VERK-BOARD-ab-payload.tar.gz; RELVERIFY is
#       OUTD/batman-relverify (made by bb_relverify). Any of them missing -> rc 1 before build-ab-image.sh runs, no
#       image. build-ab-image.sh gets exactly PAYLOAD MANIFEST EEPROM RELVERIFY OUT (+ P6_IMAGES, P6_MB when set) and
#       never ROOTFS, BOOTDIR, SRC_IMG, P6_PAYLOAD (also when the caller's environment has them). Then
#       FEED/tests/405/card-invariants-405.sh OUT <payload boot.img> <payload boot.sig> <payload root.squashfs>, its
#       output in OUTD/card-invariants.txt; a failure of either -> rc 1.
#     ekh-bcm2710 (Pi 3, loose files as today): P6_IMAGES -> rc 1; otherwise build-ab-image.sh with ROOTFS BOOTDIR
#       (a copy) OUT SOC (+ P6_PAYLOAD) and FEED/tests/ab-card-invariants.sh, output in OUTD/ab-card-invariants.txt.
#     any other board -> rc 1.
#   build-board.sh sources scripts/lib-card.sh, calls bb_card once as the step-9 line, and bb_relverify in step 8.
# A refusal counts only when the good Pi 4 case passed in the same run (GOOD). Fewer cases than written FAILs.
#   scripts/test-build-board-card.sh [LIB [BUILD_BOARD]]
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
LIB=${1:-$FW/scripts/lib-card.sh}
B=${2:-$FW/scripts/build-board.sh}
pass=0; bad=0; GOOD=0
res(){ if [ "$1" = 1 ]; then pass=$((pass+1)); echo "ok   $2"; else bad=$((bad+1)); echo "BAD  $2 — $3"; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# ---- the fake feed --------------------------------------------------------------------------------------------------------
F=$T/feed; mkdir -p "$F/scripts" "$F/tests/405" "$F/feed/batman-prov/src/cmd/batman-relverify"
cat > "$F/scripts/build-ab-image.sh" <<'EOF'
for v in PAYLOAD MANIFEST EEPROM RELVERIFY OUT P6_IMAGES P6_MB ROOTFS BOOTDIR SRC_IMG P6_PAYLOAD SOC; do
	eval "x=\${$v+set}"; [ "$x" = set ] && eval "echo \"ENV $v=\$$v\"" >> "$STUBLOG"
done
[ "${STUB_BUILD:-ok}" = ok ] || exit 1
echo image > "$OUT"
EOF
cat > "$F/tests/405/card-invariants-405.sh" <<'EOF'
echo "INV405 $*" >> "$STUBLOG"
for f in "$2" "$3" "$4"; do echo "INVSHA $(sha256sum < "$f" | cut -c1-64)" >> "$STUBLOG"; done
if [ "${STUB_INV:-ok}" = ok ]; then echo "CARD-INVARIANTS-405 1 passed, 0 failed"; exit 0; fi
echo "CARD-INVARIANTS-405 0 passed, 3 failed"; exit 1
EOF
cat > "$F/tests/ab-card-invariants.sh" <<'EOF'
echo "INVOLD SOC=${SOC:-}" >> "$STUBLOG"; echo "AB-CARD 10 passed, 0 failed"
EOF
# a fake go: records how it was called, writes -o OUT unless STUB_GO=fail
mkdir -p "$T/bin"; cat > "$T/bin/go" <<'EOF'
#!/bin/sh
echo "GO pwd=$(pwd) args=$* GOOS=${GOOS-unset} GOARCH=${GOARCH-unset} GOFLAGS=${GOFLAGS-unset}" >> "$STUBLOG"
[ "${STUB_GO:-ok}" = ok ] || exit 1
o=; while [ $# -gt 0 ]; do [ "$1" = -o ] && o=$2; shift; done; echo relverify > "$o"
EOF
chmod +x "$T/bin/go"

# the payload (new format) with known members
mkdir -p "$T/p"; printf 'BOOTIMG\n' > "$T/p/boot.img"; printf 'SIG\n' > "$T/p/boot.sig"; printf 'SQUASH\n' > "$T/p/root.squashfs"
printf 'board=ekh-bcm2711\nformat=2\n' > "$T/p/metadata"; (cd "$T/p" && sha256sum boot.img boot.sig root.squashfs > SHA256SUMS)
sha(){ sha256sum < "$1" | cut -c1-64; }
fresh(){ rm -rf "$T/outd" "$T/log"; mkdir -p "$T/outd" "$T/bootdir"; echo kernel > "$T/bootdir/kernel8.img"
	(cd "$T/p" && tar czf "$T/outd/batman-2.0.3-wsl.1-ekh-bcm2711-ab-payload.tar.gz" SHA256SUMS metadata boot.img boot.sig root.squashfs)
	echo relverify > "$T/outd/batman-relverify"; chmod +x "$T/outd/batman-relverify"; echo S > "$T/manifest.cbor"; : > "$T/log"; }
# card BOARD [VAR=VALUE...]: bb_card in a child shell (set -euo pipefail, as build-board.sh) with the given environment
card(){ local board=$1; shift
	env -i PATH="/usr/bin:/bin" STUBLOG="$T/log" "$@" bash -c 'set -euo pipefail; . "$1"; bb_card "$2" "$3" "$4" "$5" "$6" "$7" "$8"; echo BB-RC0' \
		_ "$LIB" "$board" "$T/outd" 2.0.3-wsl.1 "$T/bootdir" "$T/rootfs.sq" bcm2711 "$F" > "$T/o" 2>&1; echo $? > "$T/rc"; }
rc(){ cat "$T/rc"; }
envof(){ sed -n "s/^ENV $1=//p" "$T/log"; }
hasenv(){ grep -q "^ENV $1=" "$T/log"; }
built(){ grep -q '^ENV ' "$T/log"; }
IMG=$T/outd/batman-2.0.3-wsl.1-ekh-bcm2711-ab.img
EE="1790164934 e60abc25945403e3337025582c09846647b4bbabc57d59b126dd7f389f2ff22c"
echo SQUASH-LOCAL > "$T/rootfs.sq"

[ -f "$LIB" ] || { bad=$((bad+1)); echo "BAD  no $LIB"; }
if [ -f "$LIB" ]; then
# ---- T-F1: Pi 4, new format -----------------------------------------------------------------------------------------------
fresh; card ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor" ROOTFS=/x BOOTDIR=/y P6_PAYLOAD=/z SRC_IMG=/w
if [ "$(rc)" = 0 ] && grep -q BB-RC0 "$T/o" && [ -s "$IMG" ]; then GOOD=1; res 1 "T-F1 Pi 4 with EEPROM and MANIFEST -> card built, rc 0"
else res 0 "T-F1 Pi 4 card built" "rc=$(rc) $(tail -3 "$T/o" | tr '\n' '|')"; fi
[ "$GOOD" = 1 ] && [ "$(envof PAYLOAD)" = "$T/outd/batman-2.0.3-wsl.1-ekh-bcm2711-ab-payload.tar.gz" ] && res 1 "T-F1 PAYLOAD defaults to this build's payload" || res 0 "T-F1 PAYLOAD" "$(envof PAYLOAD)"
[ "$GOOD" = 1 ] && [ "$(envof MANIFEST)" = "$T/manifest.cbor" ] && [ "$(envof EEPROM)" = "$EE" ] && res 1 "T-F1 MANIFEST and EEPROM passed through" || res 0 "T-F1 MANIFEST/EEPROM" "$(envof MANIFEST) / $(envof EEPROM)"
[ "$GOOD" = 1 ] && [ "$(envof RELVERIFY)" = "$T/outd/batman-relverify" ] && [ "$(envof OUT)" = "$IMG" ] && res 1 "T-F1 RELVERIFY is the build's batman-relverify, OUT the card image" || res 0 "T-F1 RELVERIFY/OUT" "$(envof RELVERIFY) / $(envof OUT)"
nope=""; for v in ROOTFS BOOTDIR SRC_IMG P6_PAYLOAD SOC P6_IMAGES; do hasenv $v && nope="$nope $v"; done
[ "$GOOD" = 1 ] && [ -z "$nope" ] && res 1 "T-F1 no ROOTFS, BOOTDIR, SRC_IMG, P6_PAYLOAD, SOC (not even from the caller's environment)" || res 0 "T-F1 loose-mode variables passed" "$nope"
[ "$GOOD" = 1 ] && grep -q "^INV405 $IMG " "$T/log" && [ "$(sed -n 's/^INVSHA //p' "$T/log" | tr '\n' ' ')" = "$(sha "$T/p/boot.img") $(sha "$T/p/boot.sig") $(sha "$T/p/root.squashfs") " ] \
	&& res 1 "T-F2 card-invariants-405.sh runs on the image with the payload's boot.img, boot.sig, root.squashfs" || res 0 "T-F2 invariants arguments" "$(grep INV "$T/log" | tr '\n' '|')"
[ "$GOOD" = 1 ] && ! grep -q '^INVOLD' "$T/log" && grep -q ' 0 failed' "$T/outd/card-invariants.txt" 2>/dev/null && res 1 "T-F2 the new-format checker, not ab-card-invariants.sh; output in OUTD/card-invariants.txt" || res 0 "T-F2 which checker" "$(grep INV "$T/log" | tr '\n' '|')"
fresh; card ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor" P6_IMAGES="$T/imgs" P6_MB=20000
[ "$GOOD" = 1 ] && [ "$(rc)" = 0 ] && [ "$(envof P6_IMAGES)" = "$T/imgs" ] && [ "$(envof P6_MB)" = 20000 ] && res 1 "T-F1 P6_IMAGES and P6_MB passed through" || res 0 "T-F1 P6_IMAGES" "rc=$(rc) $(envof P6_IMAGES) $(envof P6_MB)"
fresh; echo other > "$T/other.tar.gz"; cp "$T/outd/batman-2.0.3-wsl.1-ekh-bcm2711-ab-payload.tar.gz" "$T/other.tar.gz"
card ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor" PAYLOAD="$T/other.tar.gz"
[ "$GOOD" = 1 ] && [ "$(rc)" = 0 ] && [ "$(envof PAYLOAD)" = "$T/other.tar.gz" ] && res 1 "T-F1 PAYLOAD from the environment (a released payload) is used" || res 0 "T-F1 PAYLOAD override" "rc=$(rc) $(envof PAYLOAD)"

# refusals: nothing built, rc != 0
refuse(){ local d=$1; shift; fresh; [ -n "${PRE:-}" ] && eval "$PRE"; card "$@"
	if [ "$GOOD" = 1 ] && [ "$(rc)" != 0 ] && ! grep -q BB-RC0 "$T/o" && ! built && [ ! -e "$IMG" ]; then res 1 "T-F1 $d -> refused, nothing built"
	else res 0 "T-F1 $d -> refused" "GOOD=$GOOD rc=$(rc) built=$(built && echo y) $(tail -2 "$T/o" | tr '\n' '|')"; fi; }
refuse "Pi 4 without EEPROM" ekh-bcm2711 MANIFEST="$T/manifest.cbor"
refuse "Pi 4 with an empty EEPROM" ekh-bcm2711 EEPROM= MANIFEST="$T/manifest.cbor"
refuse "Pi 4 without MANIFEST" ekh-bcm2711 EEPROM="$EE"
refuse "Pi 4 with a MANIFEST that is not a file" ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/nothing.cbor"
PRE='rm "$T/outd/batman-relverify"' refuse "Pi 4 without the build's batman-relverify" ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor"
PRE='rm "$T/outd/batman-2.0.3-wsl.1-ekh-bcm2711-ab-payload.tar.gz"' refuse "Pi 4 without the payload" ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor"
refuse "Pi 3 with P6_IMAGES" ekh-bcm2710 P6_IMAGES="$T/imgs"
refuse "an unknown board" ekh-bcm9999 EEPROM="$EE" MANIFEST="$T/manifest.cbor"
# a failing builder or checker fails the step
fresh; card ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor" STUB_BUILD=fail
[ "$GOOD" = 1 ] && [ "$(rc)" != 0 ] && ! grep -q BB-RC0 "$T/o" && ! grep -q '^INV405' "$T/log" && res 1 "T-F1 build-ab-image.sh fails -> rc != 0, no checker run" || res 0 "T-F1 builder fails" "rc=$(rc)"
fresh; card ekh-bcm2711 EEPROM="$EE" MANIFEST="$T/manifest.cbor" STUB_INV=fail
[ "$GOOD" = 1 ] && [ "$(rc)" != 0 ] && ! grep -q BB-RC0 "$T/o" && res 1 "T-F2 the new-format invariants fail -> rc != 0" || res 0 "T-F2 checker fails" "rc=$(rc)"

# ---- Pi 3 stays on loose files --------------------------------------------------------------------------------------------
fresh; card ekh-bcm2710 P6_PAYLOAD="$T/pl"
[ "$GOOD" = 1 ] && [ "$(rc)" = 0 ] && [ "$(envof ROOTFS)" = "$T/rootfs.sq" ] && hasenv BOOTDIR && [ "$(envof P6_PAYLOAD)" = "$T/pl" ] \
	&& ! hasenv PAYLOAD && ! hasenv MANIFEST && grep -q '^INVOLD' "$T/log" && ! grep -q '^INV405' "$T/log" \
	&& res 1 "Pi 3: ROOTFS, BOOTDIR, P6_PAYLOAD; the loose-file invariants" || res 0 "Pi 3 loose mode" "rc=$(rc) $(grep -E 'ENV|INV' "$T/log" | tr '\n' '|')"

# ---- bb_relverify: a host binary from the feed ----------------------------------------------------------------------------
rm -f "$T/log" "$T/rv"; : > "$T/log"
env -i PATH="/usr/bin:/bin" STUBLOG="$T/log" GOOS=linux GOARCH=arm64 bash -c 'set -euo pipefail; . "$1"; bb_relverify "$2" "$3" "$4"; echo BB-RC0' \
	_ "$LIB" "$F" "$T/rv" "$T/bin/go" > "$T/o" 2>&1; r=$?
g=$(grep '^GO ' "$T/log")
[ "$GOOD" = 1 ] && [ $r = 0 ] && [ -s "$T/rv" ] && case "$g" in *"pwd=$F/feed/batman-prov/src args=build -o $T/rv ./cmd/batman-relverify GOOS=unset GOARCH=unset GOFLAGS=-mod=vendor"*) true;; *) false;; esac \
	&& res 1 "bb_relverify: go build -o OUT ./cmd/batman-relverify in the feed's batman-prov/src, -mod=vendor, no GOOS/GOARCH (host)" || res 0 "bb_relverify" "rc=$r $g $(tail -2 "$T/o")"
rm -f "$T/rv"; env -i PATH="/usr/bin:/bin" STUBLOG="$T/log" STUB_GO=fail bash -c 'set -euo pipefail; . "$1"; bb_relverify "$2" "$3" "$4"; echo BB-RC0' \
	_ "$LIB" "$F" "$T/rv" "$T/bin/go" > "$T/o" 2>&1; r=$?
[ "$GOOD" = 1 ] && [ $r != 0 ] && [ ! -e "$T/rv" ] && res 1 "bb_relverify: go fails -> rc != 0, no binary" || res 0 "bb_relverify failure" "rc=$r"
fi

# ---- build-board.sh wiring --------------------------------------------------------------------------------------------------
nc(){ grep -v '^[[:space:]]*#' "$B"; }
nc | grep -qx '\. scripts/lib-card\.sh' && res 1 "build-board.sh sources scripts/lib-card.sh" || res 0 "build-board.sh sources lib-card.sh" missing
CALL='bb_card "$BOARD" "$OUTD" "$VERK" "$BOOTDIR" "$TOP/$ROOTSQ" "$SOC" feeds/batman'
[ "$(nc | grep -c 'bb_card ')" = 1 ] && [ "$(nc | sed 's/^[[:space:]]*//' | grep -cxF -- "$CALL")" = 1 ] && res 1 "build-board.sh calls bb_card once, as the whole line" || res 0 "build-board.sh bb_card call" "$(nc | grep 'bb_card ')"
nc | grep -q 'build-ab-image\.sh\|ab-card-invariants\.sh' && res 0 "build-board.sh no longer calls the card builder itself" "$(nc | grep -n 'build-ab-image\|ab-card-invariants')" || res 1 "build-board.sh no longer calls the card builder itself"
nc | grep -q '^[[:space:]]*bb_relverify feeds/batman "\$OUTD/batman-relverify" ' && res 1 "build-board.sh step 8 builds batman-relverify (bb_relverify)" || res 0 "build-board.sh bb_relverify" "$(nc | grep relverify)"

WANT=23
[ $((pass+bad)) -ge $WANT ] || { bad=$((bad+1)); echo "BAD  only $((pass+bad-1)) cases ran, want $WANT"; }
echo "RESULT build-board card test: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
