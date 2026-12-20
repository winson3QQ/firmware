#!/bin/bash
# test-check-release-attest-inputs.sh — Batman #108 T-CI9 / T-CI10 (108-sbom-design-v9 §3.4, contract C4, rows AT-dir,
# O1, SEC2, I5 of Batman docs/design/108-trace.md). Drives scripts/check-release-attest-inputs.sh the way the attest job
# of release-build.yml does: the build job's `sums` output in the environment as SUMS, the downloaded
# firmware-ekh-bcm2711 artifact in OUT and the sbom-ekh-bcm2711 artifact in SBOM:
#   SUMS="<sha256sum lines>" check-release-attest-inputs.sh OUT SBOM
# Contract the test fixes:
#   - rc 0 only when SUMS is exactly five lines "<64 lowercase hex><two spaces><name>" (one optional final newline,
#     no CR), the names are exactly the set  ab-payload-ekh-bcm2711.tar.gz boot.img boot.sig root.squashfs
#     kernel.config  (any order), each names a regular file (not a link) in OUT whose SHA-256 is that hash; and SBOM
#     holds exactly one entry, a non-empty regular file sbom.cdx.json. Other files in OUT are allowed (the artifact
#     also carries go-version-m.txt, contract C11).
#   - every refusal: rc 1, a stderr line starting "check-release-attest-inputs: ", nothing changed in OUT or SBOM;
#     a usage error (missing argument) is rc 2.
# A refusal case counts only when the good inputs passed in the same run (GOOD): a script that refuses everything
# must not pass. A test that ran no case FAILs.
#   scripts/test-check-release-attest-inputs.sh [SCRIPT]   SCRIPT defaults to scripts/check-release-attest-inputs.sh
#                                                          (negative-control runs pass a mutant copy)
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
S=${1:-$FW/scripts/check-release-attest-inputs.sh}
[ -f "$S" ] || { echo "no $S"; echo "RESULT attest-inputs test: 0 ok, 1 bad"; exit 1; }
command -v sha256sum >/dev/null || { echo "no sha256sum"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; bad=0; GOOD=0
res(){ if [ "$1" = 1 ]; then pass=$((pass+1)); echo "ok   $2"; else bad=$((bad+1)); echo "BAD  $2 — $3"; fi; }
NAMES="ab-payload-ekh-bcm2711.tar.gz boot.img boot.sig root.squashfs kernel.config"

# fresh inputs: OUT with the five files (+ go-version-m.txt), SBOM with sbom.cdx.json; GSUMS = their real sums
fresh(){
	rm -rf "$T/out" "$T/sbom"; mkdir -p "$T/out" "$T/sbom"
	local n; for n in $NAMES; do printf 'content of %s\n' "$n" > "$T/out/$n"; done
	printf 'path\tbatman-provhelper\n' > "$T/out/go-version-m.txt"
	printf '{"bomFormat":"CycloneDX"}\n' > "$T/sbom/sbom.cdx.json"
	GSUMS=$(for n in $NAMES; do sumline "$T/out/$n" "$n"; done)
}
# "<hash>  <name>" as GNU sha256sum prints it in text mode on Linux (a Windows sha256sum writes "*name")
sumline(){ printf '%s  %s\n' "$(sha256sum < "$1" | cut -c1-64)" "$2"; }
snap(){ (cd "$T" && find out sbom -printf '%p %y %s %l\n' 2>/dev/null | sort; cd "$T" && find out sbom -type f -exec sha256sum {} + 2>/dev/null | sort); }
# run: SUMS from $1 ("-unset-" = not in the environment), then the arguments
run(){ local s=$1; shift
	if [ "$s" = -unset- ]; then env -u SUMS bash "$S" "$@" > "$T/o" 2> "$T/e"; else SUMS=$s bash "$S" "$@" > "$T/o" 2> "$T/e"; fi; }
named(){ grep -q '^check-release-attest-inputs: ' "$T/e"; }
# good DESC SUMS — must pass
good(){ local d=$1 s=$2 b a rc; b=$(snap); run "$s" "$T/out" "$T/sbom"; rc=$?; a=$(snap)
	if [ $rc = 0 ] && [ "$b" = "$a" ]; then res 1 "$d"; return 0; fi
	res 0 "$d" "rc=$rc changed=$([ "$b" = "$a" ] && echo no || echo yes) $(head -c 300 "$T/e")"; return 1; }
# refuse DESC SUMS — rc 1, named on stderr, nothing changed; counts only after GOOD
refuse(){ local d=$1 s=$2 b a rc; b=$(snap); run "$s" "$T/out" "$T/sbom"; rc=$?; a=$(snap)
	if [ "$GOOD" = 1 ] && [ $rc = 1 ] && named && [ "$b" = "$a" ]; then res 1 "$d -> refused"
	else res 0 "$d -> refused" "GOOD=$GOOD rc=$rc named=$(named && echo y || echo n) changed=$([ "$b" = "$a" ] && echo no || echo yes) $(head -c 300 "$T/e")"; fi; }
line(){ printf '%s\n' "$GSUMS" | grep "  $1\$"; }
others(){ printf '%s\n' "$GSUMS" | grep -v "  $1\$"; }

# ---- the good case first (GOOD) -----------------------------------------------------------------------------------------
fresh
good "five lines, matching files, one sbom.cdx.json -> ok" "$GSUMS" && GOOD=1
fresh; good "lines in another order -> ok (a set of names)" "$(printf '%s\n' "$GSUMS" | sort -r)" || GOOD=0
fresh; good "one final newline -> ok" "$GSUMS
" || GOOD=0
fresh; echo extra > "$T/out/batman.manifest"; good "other files in OUT (go-version-m.txt, more) -> ok" "$GSUMS" || GOOD=0

# ---- T-CI9: sums -------------------------------------------------------------------------------------------------------
fresh
refuse "T-CI9 SUMS not in the environment" -unset-
refuse "T-CI9 SUMS empty (a per-line loop would see nothing to check)" ""
refuse "T-CI9 SUMS only a newline" "
"
refuse "T-CI9 SUMS blank lines and spaces" "
  "
refuse "T-CI9 four lines (boot.sig missing)" "$(others boot.sig)"
refuse "T-CI9 four lines (payload missing)" "$(others ab-payload-ekh-bcm2711.tar.gz)"
X=$(sumline "$T/out/go-version-m.txt" go-version-m.txt)
refuse "T-CI9 six lines (an extra file that exists in OUT)" "$GSUMS
$X"
refuse "T-CI9 five lines, one name twice, root.squashfs missing" "$(others root.squashfs)
$(line boot.img)"
refuse "T-CI9 five lines, a line repeated exactly + one missing" "$(others kernel.config)
$(others kernel.config | head -1)"
refuse "T-CI9 six lines: the five + one repeated" "$GSUMS
$(line boot.img)"
refuse "T-CI9 an empty line between the five" "$(others boot.img)

$(line boot.img)"
H=$(line boot.img | cut -c1-64)
for wrong in BOOT.IMG boot.img.x ./boot.img out/boot.img ../out/boot.img /boot.img 'boot.img ' ' boot.img'; do
	refuse "T-CI9 wrong name '$wrong'" "$(others boot.img)
$H  $wrong"
done
refuse "T-CI9 payload under its release name payload.tar.gz" "$(others ab-payload-ekh-bcm2711.tar.gz)
$(line ab-payload-ekh-bcm2711.tar.gz | cut -c1-64)  payload.tar.gz"
refuse "T-CI9 one space between hash and name" "$(others boot.img)
$H boot.img"
refuse "T-CI9 binary-mode marker '*boot.img'" "$(others boot.img)
$H *boot.img"
refuse "T-CI9 CR at a line end" "$(others boot.img)
$H  boot.img"$'\r'
refuse "T-CI9 hash in upper case" "$(others boot.img)
$(printf '%s' "$H" | tr a-f A-F)  boot.img"
refuse "T-CI9 hash 63 hex" "$(others boot.img)
${H:0:63}  boot.img"
refuse "T-CI9 hash 65 hex" "$(others boot.img)
${H}0  boot.img"
refuse "T-CI9 hash not hex" "$(others boot.img)
${H:0:63}g  boot.img"
refuse "T-CI9 a leading space before the hash" "$(others boot.img)
 $H  boot.img"
Z=$(printf '%064d' 0)
refuse "T-CI9 wrong hash for boot.sig" "$(others boot.sig)
$Z  boot.sig"
# the artifact was overwritten after the build job hashed it (P2 / P3: another job of the run replaces it)
for n in $NAMES; do
	fresh; printf 'overwritten\n' > "$T/out/$n"
	refuse "T-CI9 $n overwritten after sums" "$GSUMS"
done
fresh; printf 'x' >> "$T/out/root.squashfs"; refuse "T-CI9 root.squashfs one byte longer" "$GSUMS"
fresh; rm "$T/out/kernel.config"; refuse "T-CI9 kernel.config missing from OUT" "$GSUMS"
fresh; mv "$T/out/boot.img" "$T/boot.img.real"; ln -s "$T/boot.img.real" "$T/out/boot.img"
refuse "T-CI9 boot.img a symlink to the right bytes" "$GSUMS"
fresh; rm "$T/out/boot.sig"; mkdir "$T/out/boot.sig"; refuse "T-CI9 boot.sig a directory" "$GSUMS"
fresh; rm -rf "$T/out"; refuse "T-CI9 OUT missing" "$GSUMS"

# ---- T-CI10: sbom/ holds exactly one regular file sbom.cdx.json ---------------------------------------------------------
fresh; echo x > "$T/sbom/other.json"; refuse "T-CI10 two files in SBOM" "$GSUMS"
fresh; echo x > "$T/sbom/.hidden"; refuse "T-CI10 a hidden file next to sbom.cdx.json" "$GSUMS"
fresh; mkdir "$T/sbom/d"; refuse "T-CI10 a directory next to sbom.cdx.json" "$GSUMS"
fresh; mv "$T/sbom/sbom.cdx.json" "$T/real.json"; ln -s "$T/real.json" "$T/sbom/sbom.cdx.json"
refuse "T-CI10 sbom.cdx.json a symlink" "$GSUMS"
fresh; ln -s "$T/out/boot.img" "$T/sbom/x"; refuse "T-CI10 a symlink next to sbom.cdx.json" "$GSUMS"
fresh; mv "$T/sbom/sbom.cdx.json" "$T/sbom/sbom.json"; refuse "T-CI10 the one file has another name" "$GSUMS"
fresh; rm "$T/sbom/sbom.cdx.json"; refuse "T-CI10 SBOM empty" "$GSUMS"
fresh; : > "$T/sbom/sbom.cdx.json"; refuse "T-CI10 sbom.cdx.json empty" "$GSUMS"
fresh; rm -rf "$T/sbom"; refuse "T-CI10 SBOM missing" "$GSUMS"
fresh; rm "$T/sbom/sbom.cdx.json"; mkdir "$T/sbom/sbom.cdx.json"; refuse "T-CI10 sbom.cdx.json a directory" "$GSUMS"

# ---- usage ---------------------------------------------------------------------------------------------------------------
fresh; SUMS=$GSUMS bash "$S" "$T/out" > "$T/o" 2> "$T/e"; rc=$?
[ "$GOOD" = 1 ] && [ $rc = 2 ] && res 1 "one argument -> rc 2" || res 0 "one argument -> rc 2" "GOOD=$GOOD rc=$rc"
SUMS=$GSUMS bash "$S" > "$T/o" 2> "$T/e"; rc=$?
[ "$GOOD" = 1 ] && [ $rc = 2 ] && res 1 "no argument -> rc 2" || res 0 "no argument -> rc 2" "GOOD=$GOOD rc=$rc"

# fewer cases than written means a case was skipped: that is a FAIL, not a smaller pass
WANT=55
[ $((pass+bad)) -ge $WANT ] || { bad=$((bad+1)); echo "BAD  only $((pass+bad-1)) cases ran, want $WANT"; }
echo "RESULT attest-inputs test: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
