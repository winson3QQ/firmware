#!/bin/bash
# test-ci-pr-verdict.sh — scripts/ci-pr-verdict.sh on a throwaway repository and on every result the
# gate can be handed (Batman #108). A case that is not what it should be is a FAIL; a FAIL case must
# fail for its own reason; nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
V=${VERDICT:-$FW/scripts/ci-pr-verdict.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; bad=0
ok(){ pass=$((pass+1)); echo "ok   $1"; }
no(){ bad=$((bad+1)); echo "BAD  $1"; }

# --- pin: a repository with a base commit and one branch per kind of change
R=$T/r; mkdir -p "$R/scripts" "$R/sub"; cd "$R" || exit 1
git init -q . && git config user.email t@example.invalid && git config user.name t
echo a > batman-release.env; echo a > feeds.conf.default; echo a > scripts/x.sh; echo a > sub/feeds.conf.default
git add -A && git commit -qm base; BASE=$(git rev-parse HEAD)
branch(){ git checkout -q -b "$1" "$BASE"; shift; for f in "$@"; do echo b >> "$f"; done; git add -A; git commit -qm c; }
pin_case(){ # <want: true|false|ERR[:reason]> <name> <branch> [base]
	local out err rc
	git checkout -q "$3"
	out=$(bash "$V" pin "${4-$BASE}" 2>"$T/err"); rc=$?; err=$(cat "$T/err")
	case "$1" in
	ERR*) local why=${1#ERR}; why=${why#:}
		if [ $rc != 0 ] && [ -z "$out" ] && { [ -z "$why" ] || grep -q "$why" <<< "$err"; }; then ok "$2"; else no "$2 — want $1, rc=$rc out='$out' err='$err'"; fi ;;
	*)	if [ $rc = 0 ] && [ "$out" = "full=$1" ]; then ok "$2"; else no "$2 — want full=$1, rc=$rc out='$out' err='$err'"; fi ;;
	esac
}
branch release batman-release.env
branch feeds feeds.conf.default
branch both batman-release.env scripts/x.sh
branch other scripts/x.sh
branch lookalike sub/feeds.conf.default
git checkout -q -b nothing "$BASE"
pin_case true  "a change to batman-release.env pins" release
pin_case true  "a change to feeds.conf.default pins" feeds
pin_case true  "a pin file among other files pins" both
pin_case false "a change to other files only does not pin" other
pin_case false "a file of the same name in another directory does not pin" lookalike
pin_case "ERR:touches no file" "a change with no file is an error, not 'no pin'" nothing
pin_case "ERR:cannot diff" "a base that does not exist is an error, not 'no pin'" release 0000000000000000000000000000000000000000
pin_case "ERR:needs the base sha" "no base is an error" release ""

# --- gate: every combination it can be handed
gate_case(){ # <want: ok|FAIL:reason> <changes> <full> <checks> <build>
	local out rc name="gate changes=$2 full=$3 checks=$4 build=$5"
	out=$(bash "$V" gate "$2" "$3" "$4" "$5" 2>&1); rc=$?
	if [ "$1" = ok ]; then
		if [ $rc = 0 ]; then ok "$name passes"; else no "$name — want pass, rc=$rc $out"; fi
	else
		if [ $rc != 0 ] && grep -q "${1#FAIL:}" <<< "$out"; then ok "$name is refused"; else no "$name — want $1, rc=$rc $out"; fi
	fi
}
gate_case ok success false success skipped
gate_case ok success true  skipped success
# a pin never passes on the short checks alone, whatever they say
for b in failure cancelled skipped ""; do gate_case "FAIL:whole build must pass" success true success "$b"; done
for c in failure cancelled skipped ""; do gate_case "FAIL:checks must pass" success false "$c" success; done
for ch in failure cancelled skipped ""; do gate_case "FAIL:could not tell" "$ch" true success success; done
gate_case "FAIL:no pin verdict" success "" success success
gate_case "FAIL:no pin verdict" success maybe success success

# --- the workflow uses this script for both decisions, and nothing else decides
W=$FW/.github/workflows/build-pr-bcm2711.yml
if grep -q 'scripts/ci-pr-verdict.sh pin ' "$W" && grep -q 'scripts/ci-pr-verdict.sh gate ' "$W"; then ok "the workflow calls pin and gate"; else no "the workflow does not call ci-pr-verdict.sh for both decisions"; fi
if grep -qE '^\s+checks_only: true' "$W"; then ok "the workflow has a checks-only job"; else no "no checks_only job in the workflow"; fi

echo "ci-pr-verdict: $pass ok, $bad bad"
[ "$bad" = 0 ] && [ "$pass" -ge 26 ] || { echo "FAIL"; exit 1; }
echo PASS
