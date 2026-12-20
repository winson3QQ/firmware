# shellcheck shell=bash
# lib-sbom.sh — sourced by scripts/build-board.sh (bash): the local build's SBOM step (Batman #108, 108-sbom-design-v9
# §3.2; rows C2, BB-gen of Batman docs/design/108-trace.md). One function, so scripts/test-build-board-sbom.sh drives
# the very code the build runs (as lib-wbox.sh).
#
# bb_sbom BOARD ROOTFS PAYLOAD OUTD FEED — only for ekh-bcm2711: runs the pinned generator
#   python3 FEED/scripts/lib/image_sbom.py --rootfs ROOTFS --bootimg <the payload's boot.img> --batman-commit <FEED HEAD>
# and puts its stdout in OUTD/sbom.cdx.json. Any failure (generator rc != 0 or no output, no boot.img in the payload,
# FEED not a git checkout or without the generator, no payload): rc 1 and no sbom.cdx.json in OUTD — not even an
# earlier one. Other boards: rc 0, nothing run. The work runs in a subshell with its own traps, so the caller's EXIT
# trap (lib-wbox.sh restores the feed from it) is left alone; a TERM / INT / HUP leaves no temporary file.
bb_sbom(){
	local board=$1 rootfs=$2 payload=$3 outd=$4 feed=$5
	[ "$board" = ekh-bcm2711 ] || return 0
	rm -f "$outd/sbom.cdx.json" "$outd/.sbom.cdx.json.tmp"
	(
		d=
		clean(){ rm -rf "$d" "$outd/.sbom.cdx.json.tmp"; }
		trap 'clean' EXIT
		trap 'clean; trap - EXIT; exit 143' TERM INT HUP
		fail(){ echo "bb_sbom: $*" >&2; exit 1; }
		[ -f "$payload" ] || fail "no payload $payload"
		[ -f "$feed/scripts/lib/image_sbom.py" ] || fail "no $feed/scripts/lib/image_sbom.py (the pinned generator)"
		c=$(git -C "$feed" rev-parse --verify 'HEAD^{commit}' 2>/dev/null) || fail "$feed is not a git checkout"
		[[ $c =~ ^[0-9a-f]{40}$ ]] || fail "$feed HEAD is not 40 hex"
		d=$(mktemp -d) || fail "mktemp"
		tar xzf "$payload" -O boot.img > "$d/boot.img" 2>/dev/null && [ -s "$d/boot.img" ] || fail "no boot.img in $payload"
		python3 "$feed/scripts/lib/image_sbom.py" --rootfs "$rootfs" --bootimg "$d/boot.img" --batman-commit "$c" \
			> "$d/sbom.cdx.json" || fail "the generator failed (rc $?)"
		[ -s "$d/sbom.cdx.json" ] || fail "the generator wrote nothing"
		cp "$d/sbom.cdx.json" "$outd/.sbom.cdx.json.tmp" && mv -f "$outd/.sbom.cdx.json.tmp" "$outd/sbom.cdx.json" \
			|| fail "could not write $outd/sbom.cdx.json"
		echo "sbom.cdx.json from $feed $c"
	)
}
