#!/bin/bash
# ci-pr-verdict.sh — the two decisions of .github/workflows/build-pr-bcm2711.yml (Batman #108), kept
# here so scripts/test-ci-pr-verdict.sh can drive them.
#
#   ci-pr-verdict.sh pin <base-sha>
#       prints full=true when HEAD changes a pin file against the point it left <base-sha>,
#       full=false when it changes other files only. A diff that cannot be made, or an empty one,
#       is an error (exit 1): it never reads as "no pin".
#   ci-pr-verdict.sh gate <changes-result> <full> <checks-result> <build-result>
#       exit 0 only when the job the change needed has passed: the whole build for a pin, the
#       short checks for anything else.
#
# A pin file is one whose change turns a set of commits into an image: the Batman release line and
# the feed pins.
set -u
PIN_FILES='batman-release\.env|feeds\.conf\.default'

case "${1:-}" in
pin)
	base=${2:-}
	[ -n "$base" ] || { echo "ci-pr-verdict: pin needs the base sha" >&2; exit 1; }
	files=$(git diff --name-only "$base...HEAD") || { echo "ci-pr-verdict: cannot diff $base...HEAD" >&2; exit 1; }
	[ -n "$files" ] || { echo "ci-pr-verdict: the change touches no file, nothing to judge" >&2; exit 1; }
	printf '%s\n' "$files" >&2
	if printf '%s\n' "$files" | grep -qxE "$PIN_FILES"; then echo full=true; else echo full=false; fi
	;;
gate)
	[ $# = 5 ] || { echo "ci-pr-verdict: gate needs <changes> <full> <checks> <build>" >&2; exit 1; }
	changes=$2 full=$3 checks=$4 build=$5
	echo "changes=$changes full=$full checks=$checks build=$build"
	[ "$changes" = success ] || { echo "ci-pr-verdict: could not tell whether this change pins" >&2; exit 1; }
	case "$full" in
	true)  [ "$build" = success ]  || { echo "ci-pr-verdict: this change pins, the whole build must pass (it is '$build')" >&2; exit 1; } ;;
	false) [ "$checks" = success ] || { echo "ci-pr-verdict: the checks must pass (they are '$checks')" >&2; exit 1; } ;;
	*)     echo "ci-pr-verdict: no pin verdict ('$full')" >&2; exit 1 ;;
	esac
	;;
*)
	echo "usage: ci-pr-verdict.sh pin <base-sha> | gate <changes> <full> <checks> <build>" >&2; exit 2 ;;
esac
