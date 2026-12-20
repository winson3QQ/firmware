# shellcheck shell=bash
# lib-card.sh — sourced by scripts/build-board.sh (bash): the card step (step 9, --card-only) and the host verifier it
# needs (step 8). Batman #405 A group, docs/design/405-card-ots-design-v8.md §4.4 (trace T-F1, T-F2). One function per
# step, so scripts/test-build-board-card.sh drives the very code the build runs (as lib-sbom.sh, lib-wbox.sh).
#
# bb_relverify FEED OUT GO — step 8 (the tree owner, not root): a HOST batman-relverify from the pinned feed, for the
#   card tool to check the update manifest S with (card405.sh, RELVERIFY): GO build in FEED/feed/batman-prov/src with
#   -mod=vendor and the caller's GOOS / GOARCH removed. rc 1 and no OUT on failure.
#
# bb_card BOARD OUTD VERK BOOTDIR ROOTFS SOC FEED — step 9 (--card-only, root):
#   ekh-bcm2711, the #405 boot format: FEED/scripts/build-ab-image.sh with PAYLOAD (env, default this build's
#     OUTD/batman-VERK-BOARD-ab-payload.tar.gz), MANIFEST (env: the signed update manifest S — release-sign.sh's for a
#     rel payload, tests/tools/peer/signrel.py under the test root T for a bench one), EEPROM (env: "<timestamp>
#     <sha256>" read with vcgencmd on the board the card is for), RELVERIFY (OUTD/batman-relverify) and OUT; P6_IMAGES
#     and P6_MB when set. Never ROOTFS / BOOTDIR / SRC_IMG / P6_PAYLOAD (the loose-file mode). Then the new-format
#     invariants FEED/tests/405/card-invariants-405.sh on the image, against the payload's boot.img / boot.sig /
#     root.squashfs, output in OUTD/card-invariants.txt.
#   ekh-bcm2710 (Pi 3), loose files as before: ROOTFS, a root-owned copy of BOOTDIR, OUT, SOC (+ P6_PAYLOAD); then
#     FEED/tests/ab-card-invariants.sh, output in OUTD/ab-card-invariants.txt. P6_IMAGES is refused (no OTS on Pi 3).
#   Anything missing or failing: rc 1 (build-board.sh runs under set -e). The work runs in a subshell with its own
#   traps, so the caller's EXIT trap is left alone.
bb_relverify(){
	local feed=$1 out=$2 go=$3
	rm -f "$out"
	( cd "$feed/feed/batman-prov/src" && env -u GOOS -u GOARCH GOFLAGS=-mod=vendor "$go" build -o "$out" ./cmd/batman-relverify ) \
		|| { rm -f "$out"; echo "bb_relverify: cannot build batman-relverify from $feed" >&2; return 1; }
	[ -s "$out" ] || { echo "bb_relverify: no $out" >&2; return 1; }
}

bb_card(){
	local board=$1 outd=$2 verk=$3 bootdir=$4 rootfs=$5 soc=$6 feed=$7
	(
		set -euo pipefail
		fail(){ echo "bb_card: $*" >&2; exit 1; }
		d=
		trap '[ -n "$d" ] && rm -rf "$d"' EXIT
		trap 'exit 143' TERM INT HUP
		img="$outd/batman-$verk-$board-ab.img"
		case "$board" in
		ekh-bcm2711)
			[ -n "${EEPROM:-}" ] || fail "EEPROM=\"<timestamp> <sha256>\" is required: read it with vcgencmd on the board the card is for"
			[ -n "${MANIFEST:-}" ] && [ -f "$MANIFEST" ] || fail "MANIFEST=<the signed update manifest of the payload> is required"
			pl=${PAYLOAD:-$outd/batman-$verk-$board-ab-payload.tar.gz}
			[ -f "$pl" ] || fail "no payload $pl"
			rv=$outd/batman-relverify
			[ -f "$rv" ] && [ -x "$rv" ] || fail "no $rv: run the build (without --card-only) first"
			cardenv=(PAYLOAD="$pl" MANIFEST="$MANIFEST" EEPROM="$EEPROM" RELVERIFY="$rv" OUT="$img")
			[ -n "${P6_IMAGES:-}" ] && cardenv+=(P6_IMAGES="$P6_IMAGES")
			[ -n "${P6_MB:-}" ] && cardenv+=(P6_MB="$P6_MB")
			env -u ROOTFS -u BOOTDIR -u SRC_IMG -u P6_PAYLOAD -u SOC "${cardenv[@]}" bash "$feed/scripts/build-ab-image.sh" \
				|| fail "the card builder failed"
			d=$(mktemp -d)
			tar xzf "$pl" -C "$d" boot.img boot.sig root.squashfs || fail "cannot read boot.img / boot.sig / root.squashfs from $pl"
			bash "$feed/tests/405/card-invariants-405.sh" "$img" "$d/boot.img" "$d/boot.sig" "$d/root.squashfs" \
				| tee "$outd/card-invariants.txt" || fail "the new-format card invariants failed"
			grep -q ' 0 failed$' "$outd/card-invariants.txt" || fail "the new-format card invariants failed"
			;;
		ekh-bcm2710)
			[ -z "${P6_IMAGES:-}" ] || fail "P6_IMAGES (the OTS image set) is for Pi 4 cards only"
			# root-owned copy of the boot files: build-ab-image.sh copies them onto the FAT boot slots with `cp -a`,
			# which fails ("preserve ownership") for files the tree owner extracted
			d=$(mktemp -d); cp -r "$bootdir"/. "$d"/
			cardenv=(ROOTFS="$rootfs" BOOTDIR="$d" OUT="$img" SOC="$soc")
			[ -n "${P6_PAYLOAD:-}" ] && cardenv+=(P6_PAYLOAD="$P6_PAYLOAD")
			env -u PAYLOAD -u MANIFEST "${cardenv[@]}" bash "$feed/scripts/build-ab-image.sh" || fail "the card builder failed"
			SOC=$soc bash "$feed/tests/ab-card-invariants.sh" | tee "$outd/ab-card-invariants.txt" || fail "card invariants failed"
			grep -q ' 0 failed' "$outd/ab-card-invariants.txt" || fail "card invariants failed"
			;;
		*) fail "no card for board $board" ;;
		esac
	)
}
