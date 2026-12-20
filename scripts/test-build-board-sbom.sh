#!/bin/bash
# test-build-board-sbom.sh — Batman #108 T-BB1 / T-BB2 / T-BB3 (108-sbom-design-v9 §3.2; rows C2, BB-gen, BB-gates,
# L2, L17 of Batman docs/design/108-trace.md). The local build's SBOM step is the function bb_sbom in
# scripts/lib-sbom.sh, which build-board.sh sources (as it sources lib-wbox.sh); this test drives that function with a
# stand-in generator in a fake Batman feed (a git repo with scripts/lib/image_sbom.py), then checks build-board.sh
# calls it once, at the right step. No build, no network.
#   bb_sbom BOARD ROOTFS PAYLOAD OUTD FEED
# Contract the test fixes:
#   - BOARD ekh-bcm2711: boot.img is taken from PAYLOAD (the A/B payload tar.gz); the generator runs as
#       python3 FEED/scripts/lib/image_sbom.py --rootfs ROOTFS --bootimg <a copy of that boot.img>
#                                               --batman-commit <40-hex HEAD of FEED>
#     (no --go-list: that is the CI's); its stdout becomes OUTD/sbom.cdx.json byte for byte, rc 0.
#   - generator rc != 0, or rc 0 with nothing on stdout, payload without boot.img, FEED not a git checkout: rc != 0
#     (build-board.sh runs under set -e, so the build fails), and OUTD has no sbom.cdx.json afterwards — not even one
#     left from an earlier build — and no temporary file.
#   - any other BOARD (ekh-bcm2710, Pi 3): rc 0, the generator is not run, no sbom.cdx.json.
#   - bb_sbom leaves the caller's EXIT trap alone (lib-wbox.sh restores the feed from it), also when TERMed.
# A refusal case counts only when the good case passed in the same run (GOOD). A test that ran fewer cases FAILs.
#   scripts/test-build-board-sbom.sh [LIB [BUILD_BOARD]]   defaults scripts/lib-sbom.sh, scripts/build-board.sh
#                                                          (negative-control runs pass mutant copies)
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
LIB=${1:-$FW/scripts/lib-sbom.sh}
B=${2:-$FW/scripts/build-board.sh}
BF=$FW/.github/workflows/build-firmware.yml
pass=0; bad=0; GOOD=0
res(){ if [ "$1" = 1 ]; then pass=$((pass+1)); echo "ok   $2"; else bad=$((bad+1)); echo "BAD  $2 — $3"; fi; }
command -v python3 >/dev/null || { echo "no python3"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# ---- the fake feed: a git checkout holding the stand-in generator -------------------------------------------------------
F=$T/feed; mkdir -p "$F/scripts/lib"
cat > "$F/scripts/lib/image_sbom.py" <<'EOF'
# stand-in for Batman scripts/lib/image_sbom.py: checks the command line as the real one parses it, records what it
# was given in $STUBLOG, and behaves as $STUB_MODE says
import hashlib, os, sys, time
a = sys.argv[1:]
log = open(os.environ["STUBLOG"], "a")
opts = {}
while a:
    k = a.pop(0)
    if k not in ("--rootfs", "--bootimg", "--batman-commit", "--go-list") or not a or k in opts:
        print("image_sbom: bad command line", file=sys.stderr); sys.exit(2)
    opts[k] = a.pop(0)
def sha(p):
    with open(p, "rb") as f: return hashlib.sha256(f.read()).hexdigest()
log.write("ARGS %s\n" % " ".join(sorted(opts)))
log.write("ROOTFS %s\n" % opts.get("--rootfs", ""))
log.write("BOOTSHA %s\n" % (sha(opts["--bootimg"]) if "--bootimg" in opts and os.path.isfile(opts["--bootimg"]) else "-"))
log.write("COMMIT %s\n" % opts.get("--batman-commit", ""))
log.flush()
m = os.environ.get("STUB_MODE", "ok")
if m == "ok":
    sys.stdout.write('{"bomFormat":"CycloneDX","rootfs":"%s"}\n' % sha(opts["--rootfs"]))
elif m == "rc1":
    sys.stdout.write('{"bomFormat":"Cyclo'); sys.stdout.flush(); print("image_sbom: incomplete", file=sys.stderr); sys.exit(1)
elif m == "rc2":
    print("image_sbom: no unsquashfs", file=sys.stderr); sys.exit(2)
elif m == "empty":
    sys.exit(0)
elif m == "sleep":
    sys.stdout.write('{"partial":'); sys.stdout.flush(); open(os.environ["STUBLOG"] + ".started", "w").close(); time.sleep(30)
EOF
git init -q "$F"; git -C "$F" config user.email t@t; git -C "$F" config user.name t
git -C "$F" add -A; git -C "$F" commit -qm stub; HEADC=$(git -C "$F" rev-parse HEAD)

# rootfs and payload (new format: SHA256SUMS metadata boot.img boot.sig root.squashfs)
mkdir -p "$T/p"; printf 'squash\n' > "$T/root.squashfs"; cp "$T/root.squashfs" "$T/p/root.squashfs"
printf 'BOOTIMG-BYTES\n' > "$T/p/boot.img"; printf 'sig\n' > "$T/p/boot.sig"
printf 'board=ekh-bcm2711\nformat=2\n' > "$T/p/metadata"; (cd "$T/p" && sha256sum metadata boot.img root.squashfs > SHA256SUMS)
(cd "$T/p" && tar czf "$T/payload.tar.gz" SHA256SUMS metadata boot.img boot.sig root.squashfs)
(cd "$T/p" && tar czf "$T/noboot.tar.gz" SHA256SUMS metadata boot.sig root.squashfs)
BOOTSHA=$(sha256sum < "$T/p/boot.img" | cut -c1-64)
ROOTSHA=$(sha256sum < "$T/root.squashfs" | cut -c1-64)

# run BOARD PAYLOAD MODE [FEED]: bb_sbom in a child shell that sources the lib under set -euo pipefail (as build-board.sh)
# with its own EXIT trap; prints the child's output, then "TRAP-RAN" from that trap
run(){ local board=$1 pl=$2 mode=$3 feed=${4:-$F}
	rm -f "$T/log"; mkdir -p "$T/outd"
	STUBLOG=$T/log STUB_MODE=$mode bash -c 'set -euo pipefail; trap "echo TRAP-RAN" EXIT; . "$1"; bb_sbom "$2" "$3" "$4" "$5" "$6"; echo BB-RC0' \
		_ "$LIB" "$board" "$T/root.squashfs" "$pl" "$T/outd" "$feed" > "$T/o" 2>&1; echo $? > "$T/rc"; }
rc(){ cat "$T/rc"; }
ran(){ [ -s "$T/log" ]; }
outd_clean(){ [ -z "$(ls -A "$T/outd" | grep -vx 'batman-x-payload.tar.gz')" ]; }
has(){ grep -q "$1" "$T/o"; }
logv(){ sed -n "s/^$1 //p" "$T/log"; }

[ -f "$LIB" ] || { bad=$((bad+1)); echo "BAD  no $LIB"; }
if [ -f "$LIB" ]; then
# ---- T-BB1: Pi 4 makes the SBOM ------------------------------------------------------------------------------------------
rm -rf "$T/outd"; run ekh-bcm2711 "$T/payload.tar.gz" ok
want='{"bomFormat":"CycloneDX","rootfs":"'$ROOTSHA'"}'
if [ "$(rc)" = 0 ] && has BB-RC0 && [ "$(cat "$T/outd/sbom.cdx.json" 2>/dev/null)" = "$want" ]; then GOOD=1; res 1 "T-BB1 Pi 4 -> sbom.cdx.json is the generator's stdout"
else res 0 "T-BB1 Pi 4 -> sbom.cdx.json" "rc=$(rc) $(head -c 300 "$T/o") file=$(head -c 100 "$T/outd/sbom.cdx.json" 2>&1)"; fi
[ "$GOOD" = 1 ] && [ "$(logv ARGS)" = "--batman-commit --bootimg --rootfs" ] && res 1 "T-BB1 command line: --rootfs --bootimg --batman-commit, no --go-list" || res 0 "T-BB1 command line" "$(logv ARGS)"
[ "$GOOD" = 1 ] && [ "$(logv ROOTFS)" = "$T/root.squashfs" ] && res 1 "T-BB1 --rootfs is the image's rootfs" || res 0 "T-BB1 --rootfs" "$(logv ROOTFS)"
[ "$GOOD" = 1 ] && [ "$(logv BOOTSHA)" = "$BOOTSHA" ] && res 1 "T-BB1 --bootimg holds the payload's boot.img bytes" || res 0 "T-BB1 --bootimg" "$(logv BOOTSHA) want $BOOTSHA"
[ "$GOOD" = 1 ] && [ "$(logv COMMIT)" = "$HEADC" ] && res 1 "T-BB1 --batman-commit is the feed's HEAD" || res 0 "T-BB1 --batman-commit" "$(logv COMMIT) want $HEADC"
[ "$GOOD" = 1 ] && [ "$(ls -A "$T/outd")" = sbom.cdx.json ] && res 1 "T-BB1 OUTD holds sbom.cdx.json and no temporary file" || res 0 "T-BB1 OUTD" "$(ls -A "$T/outd" | tr '\n' ' ')"
[ "$GOOD" = 1 ] && has TRAP-RAN && res 1 "T-BB1 the caller's EXIT trap still runs" || res 0 "T-BB1 caller's EXIT trap" "$(tail -3 "$T/o")"
# a stale sbom.cdx.json from an earlier build of this version is replaced
echo stale > "$T/outd/sbom.cdx.json"; run ekh-bcm2711 "$T/payload.tar.gz" ok
[ "$GOOD" = 1 ] && [ "$(rc)" = 0 ] && [ "$(cat "$T/outd/sbom.cdx.json")" = "$want" ] && res 1 "T-BB1 an earlier sbom.cdx.json is replaced" || res 0 "T-BB1 stale replaced" "rc=$(rc) $(head -c 100 "$T/outd/sbom.cdx.json")"

# ---- T-BB1: generator failure fails the build, and leaves no SBOM ---------------------------------------------------------
fail_case(){ local d=$1 pl=$2 mode=$3 feed=${4:-$F}
	rm -rf "$T/outd"; mkdir -p "$T/outd"; echo stale > "$T/outd/sbom.cdx.json"; cp "$T/payload.tar.gz" "$T/outd/batman-x-payload.tar.gz"
	run ekh-bcm2711 "$pl" "$mode" "$feed"
	if [ "$GOOD" = 1 ] && [ "$(rc)" != 0 ] && ! has BB-RC0 && outd_clean && has TRAP-RAN; then res 1 "T-BB1 $d -> build fails, no sbom.cdx.json"
	else res 0 "T-BB1 $d -> build fails" "GOOD=$GOOD rc=$(rc) outd=$(ls -A "$T/outd" | tr '\n' ' ') $(head -c 300 "$T/o")"; fi; }
fail_case "generator rc 1 (after half an SBOM on stdout)" "$T/payload.tar.gz" rc1
fail_case "generator rc 2" "$T/payload.tar.gz" rc2
fail_case "generator rc 0 with nothing on stdout" "$T/payload.tar.gz" empty
fail_case "payload without boot.img" "$T/noboot.tar.gz" ok
NG=$T/nogit; mkdir -p "$NG/scripts/lib"; cp "$F/scripts/lib/image_sbom.py" "$NG/scripts/lib/"
fail_case "feed not a git checkout" "$T/payload.tar.gz" ok "$NG"
fail_case "feed without the generator" "$T/payload.tar.gz" ok "$T"
fail_case "payload missing" "$T/none.tar.gz" ok
ran && res 0 "T-BB1 payload missing -> generator not run" "it ran" || { [ "$GOOD" = 1 ] && res 1 "T-BB1 payload missing -> generator not run" || res 0 "T-BB1 payload missing -> generator not run" "GOOD=0"; }

# TERM mid-generation (Ctrl-C / a dropped session): no sbom.cdx.json, the caller's EXIT trap runs
rm -rf "$T/outd"; mkdir -p "$T/outd"; rm -f "$T/log" "$T/log.started"
setsid perl -e '$SIG{INT}="DEFAULT"; $SIG{TERM}="DEFAULT"; exec @ARGV or die' env STUBLOG=$T/log STUB_MODE=sleep \
	bash -c 'set -euo pipefail; trap "echo TRAP-RAN" EXIT; . "$1"; bb_sbom "$2" "$3" "$4" "$5" "$6"; echo BB-RC0' \
	_ "$LIB" ekh-bcm2711 "$T/root.squashfs" "$T/payload.tar.gz" "$T/outd" "$F" > "$T/o" 2>&1 & p=$!
for i in $(seq 100); do [ -f "$T/log.started" ] && break; sleep 0.1; done
kill -TERM -- -$p 2>/dev/null; for i in $(seq 100); do kill -0 $p 2>/dev/null || break; sleep 0.1; done; wait $p 2>/dev/null
if [ "$GOOD" = 1 ] && [ -f "$T/log.started" ] && ! has BB-RC0 && [ -z "$(ls -A "$T/outd")" ]; then res 1 "T-BB1 TERM mid-generation -> no sbom.cdx.json, no temporary file"
else res 0 "T-BB1 TERM mid-generation" "GOOD=$GOOD started=$([ -f "$T/log.started" ] && echo y) outd=$(ls -A "$T/outd" | tr '\n' ' ') $(head -c 200 "$T/o")"; fi

# ---- T-BB2: Pi 3 does not run the generator ------------------------------------------------------------------------------
rm -rf "$T/outd"; run ekh-bcm2710 "$T/payload.tar.gz" rc1
if [ "$GOOD" = 1 ] && [ "$(rc)" = 0 ] && has BB-RC0 && ! ran && [ ! -e "$T/outd/sbom.cdx.json" ]; then res 1 "T-BB2 Pi 3 -> generator not run (a failing one), rc 0, no SBOM"
else res 0 "T-BB2 Pi 3" "GOOD=$GOOD rc=$(rc) ran=$(ran && echo y) $(head -c 200 "$T/o")"; fi
rm -rf "$T/outd"; run ekh-bcm2711x "$T/payload.tar.gz" rc1
[ "$GOOD" = 1 ] && ! ran && [ ! -e "$T/outd/sbom.cdx.json" ] && res 1 "T-BB2 only the exact board name ekh-bcm2711 runs it" || res 0 "T-BB2 exact board name" "ran=$(ran && echo y)"
fi

# ---- build-board.sh calls it once, at the right step (T-BB1 wiring, T-BB3 order) ------------------------------------------
CALL='bb_sbom "$BOARD" "$ROOTSQ" "$OUTD/batman-$VERK-$BOARD-ab-payload.tar.gz" "$OUTD" feeds/batman'
nc(){ grep -n -- "$1" "$B" | grep -v '^[0-9]*:[[:space:]]*#'; }
lno(){ grep -nF -- "$1" "$B" | grep -v '^[0-9]*:[[:space:]]*#' | head -1 | cut -d: -f1; }
[ -n "$(nc '^\. scripts/lib-sbom\.sh$')" ] && res 1 "build-board.sh sources scripts/lib-sbom.sh" || res 0 "build-board.sh sources lib-sbom.sh" "missing"
calls=$(grep -v '^[[:space:]]*#' "$B" | grep -c 'bb_sbom' || true)
exact=$(grep -v '^[[:space:]]*#' "$B" | sed 's/^[[:space:]]*//' | grep -cxF -- "$CALL" || true)
[ "$calls" = 1 ] && [ "$exact" = 1 ] && res 1 "build-board.sh calls bb_sbom once, as the whole line (no || that would swallow a failure)" || res 0 "build-board.sh bb_sbom call" "calls=$calls exact=$exact"
prev=0; prevw=start
for w in 'bash scripts/gate-rootfs.sh --extract "$ROOTSQ" "$WR/r"' 'bash scripts/check-release-key-gate.sh "$WR/r"' 'say "8 A/B payload"' 'echo "payload root.squashfs == $ROOTSQ"' "$CALL" 'say "9 card image + invariants"' 'say "10 out"'; do
	n=$(lno "$w"); if [ -n "$n" ] && [ "$n" -gt "$prev" ]; then res 1 "build-board.sh order: $prevw < $w"; else res 0 "build-board.sh order" "$w at line [$n], not after $prevw (line $prev)"; fi
	prev=${n:-0}; prevw=$w
done
# T-BB3: the two gate tests read build-board.sh's structure; CI must still run them, and this test
for t in 'bash scripts/test-release-key-gate.sh' 'bash scripts/test-prov-test-gate.sh' 'bash scripts/test-build-board-sbom.sh'; do
	grep -v '^[[:space:]]*#' "$BF" | grep -qF -- "$t" && res 1 "build-firmware.yml runs $t" || res 0 "build-firmware.yml runs $t" "missing"
done

WANT=31
[ $((pass+bad)) -ge $WANT ] || { bad=$((bad+1)); echo "BAD  only $((pass+bad-1)) cases ran, want $WANT"; }
echo "RESULT build-board sbom test: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
