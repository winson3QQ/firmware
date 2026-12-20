#!/bin/bash
# check-release-attest-inputs.sh — Batman #108 (108-sbom-design-v9 §3.4, contract C4): the attest job of
# release-build.yml runs this from its checkout of the same commit before it attests anything.
#   SUMS="<sha256sum lines>" check-release-attest-inputs.sh OUT SBOM
# SUMS is the build job's `sums` output (passed through env:), OUT the downloaded firmware-ekh-bcm2711 artifact, SBOM
# the downloaded sbom-ekh-bcm2711 artifact. rc 0 only when SUMS is exactly five lines "<64 lowercase hex>  <name>" (one
# optional final newline, no CR) whose names are exactly the five release files, each a regular file (not a link) in
# OUT with that SHA-256, and SBOM holds exactly one entry: a non-empty regular file sbom.cdx.json. Other files in OUT
# are allowed (go-version-m.txt, contract C11). Every refusal: rc 1 and a line "check-release-attest-inputs: …" on
# stderr; nothing is changed. Usage error: rc 2. Test: scripts/test-check-release-attest-inputs.sh (T-CI9, T-CI10).
set -u
P=check-release-attest-inputs
die(){ echo "$P: $*" >&2; exit 1; }
[ $# = 2 ] || { echo "$P: usage: SUMS=… $P OUT SBOM" >&2; exit 2; }
OUT=$1 SB=$2
NAMES="ab-payload-ekh-bcm2711.tar.gz boot.img boot.sig root.squashfs kernel.config"
[ "${SUMS+set}" = set ] || die "SUMS is not in the environment (the build job's sums output)"
s=$SUMS
case "$s" in *$'\r'*) die "SUMS has a carriage return" ;; esac
s=${s%$'\n'}                                   # one optional final newline
[ -n "$s" ] || die "SUMS is empty"
n=0 seen=" "
while IFS= read -r l; do
	n=$((n + 1))
	[[ $l =~ ^([0-9a-f]{64})\ \ (.+)$ ]] || die "SUMS line $n is not '<64 hex>  <name>': $(printf '%q' "$l")"
	h=${BASH_REMATCH[1]} f=${BASH_REMATCH[2]}
	case " $NAMES " in *" $f "*) ;; *) die "SUMS names $(printf '%q' "$f"), not one of: $NAMES" ;; esac
	case "$seen" in *" $f "*) die "SUMS names $f twice" ;; esac
	seen="$seen$f "
	[ -f "$OUT/$f" ] && [ ! -L "$OUT/$f" ] || die "$OUT/$f is missing or not a regular file"
	a=$(sha256sum < "$OUT/$f" | cut -c1-64)
	[ "$a" = "$h" ] || die "$f in $OUT is $a, the build job hashed $h"
done <<< "$s"
[ $n = 5 ] || die "SUMS has $n lines, want exactly 5"
[ -d "$SB" ] && [ ! -L "$SB" ] || die "SBOM dir $SB is missing"
e=$(ls -A "$SB")
[ "$e" = sbom.cdx.json ] || die "$SB holds [$(printf '%s' "$e" | tr '\n' ' ')], want exactly sbom.cdx.json"
[ -f "$SB/sbom.cdx.json" ] && [ ! -L "$SB/sbom.cdx.json" ] && [ -s "$SB/sbom.cdx.json" ] \
	|| die "$SB/sbom.cdx.json is not a non-empty regular file"
exit 0
