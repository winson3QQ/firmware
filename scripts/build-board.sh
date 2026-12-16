#!/bin/bash
# build-board.sh — the ONE way to build a Batman board image (#209 S5). Every board, same steps,
# so nobody has to remember a recipe. Source of truth for the rules: docs/boards-and-builds.md in
# winson3QQ/Batman (also checked out at feeds/batman/docs/boards-and-builds.md).
#
#   scripts/build-board.sh <board> [--update-lock] [-j N]      as the tree owner: build + OTA payload
#   scripts/build-board.sh <board> --wbox NAME [-j N]          a #254 test variant (Batman tests/wbox/NAME.patch)
#   scripts/build-board.sh <board> --se [...]                  #255: a CHIP image — the helper is built with the chip
#                  backend (Batman feed, BATMAN_PROV_SE=1 -> -tags prov_se): the node identity is in the board's
#                  ATECC608B. For boards that carry the chip only; every other image links no chip code (gate below)
#   scripts/build-board.sh <board> --bench [...]               #254 P3: a BENCH build — trusts the public test root
#                  T (Batman tests/keys/T.pub), so anyone can sign an update it installs: bench nodes (02 / 04) only,
#                  never released; ".bench" in the version (stamp-batman-build.sh, §3.7.2)
#   scripts/build-board.sh <board> --card-only                 AS ROOT, after a build: the card image
#
#     <board>        ekh-bcm2711 (Pi 4) | ekh-bcm2710 (Pi 3A+)
#     --update-lock  regenerate boards/<board>/batman-config.lock from the recipe and stop
#                    (review + commit the diff: it is a deliberate recipe change)
#     --card-only    (root: losetup/mount/mkfs) assemble the flash-able A/B card image from THIS build's
#                    rootfs + boot files and run the card invariants. Builds nothing; refuses if the
#                    build outputs do not match the board's saved stamp.
#                    P6_PAYLOAD=<dir> (env) bakes a p6 payload, e.g. the Pi 4 OTS flash-and-go tars.
#
# Steps (each one stops on failure):
#   1 recipe     boards/<board>/batman-recipe = the openmanet_setup.sh arguments (CI reads it too)
#   2 setup      openmanet_setup.sh (+ -i when any pinned feed is not at its pin: check-feed-pins.sh),
#                then check-batman-adv-source.sh (batman-adv/batctl feed + version, #247) and
#                check-golang-rules.sh (packages feed uses the OpenMANET golang rules, #252)
#   3 lock       normalised .config must equal boards/<board>/batman-config.lock
#   4 stamp      scripts/stamp-batman-build.sh -> files/etc/batman-build, saved as logs/stamp-<board>.txt
#                (both boards share files/; the per-board copy is what later steps compare against)
#   5 make       (a failed parallel make is retried -j1 V=s: OpenWrt has parallel-build races); the Go
#                packages are cleaned first when the golang rules or the staged Go changed (#252)
#   6 manifest   scripts/check-image-manifest.sh (brcmfmac/43455, mm6108, OTS rule per SoC), then
#                check-go-toolchain.sh: every Go binary in the rootfs built by the tree's own Go (#252), then
#                check-kernel-rtc.sh: no RTC_SYSTOHC, the DS3231 OSF backport, rtc-ds1307 built (#174)
#   7 rootfs     scripts/pick-rootfs.sh: the pristine per-device squashfs the image carries; its stamp
#                must equal step 4's and its DISTRIB_TARGET this board's SoC. Card AND payload use it.
#                Every board patch's Batman-Witness must hold in it (scripts/patch-witness.sh, #275).
#   8 payload    scripts/local-ab-tar.sh -> the sysupgrade A/B payload (+ boot files kept for the card)
#   9 card       (--card-only, root) feeds/batman/scripts/build-ab-image.sh + tests/ab-card-invariants.sh
#  10 out        $OUT_ROOT/<version>[-se]/<board>/ with SHA256SUMS (-se: a chip image, --se)
set -euo pipefail

BOARD=${1:-}; shift || true
UPDATE_LOCK=0; CARD_ONLY=0; JOBS=$(nproc); WBOX=""; BENCH=""; SE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--update-lock) UPDATE_LOCK=1 ;;
		--card-only) CARD_ONLY=1 ;;
		-j) shift; JOBS=${1:?-j needs a number} ;;
		--wbox) shift; WBOX=${1:?--wbox needs a variant name} ;;
		--bench) BENCH=1 ;;
		--se) SE=1 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac; shift
done
if [ -n "$WBOX" ] && { [ "$CARD_ONLY" = 1 ] || [ "$UPDATE_LOCK" = 1 ]; }; then
	echo "--wbox builds an OTA payload only: not with --card-only (a wbox card would boot a test variant committed) or --update-lock" >&2; exit 2
fi
case "$BOARD" in
	ekh-bcm2711) SUB=bcm2711; SOC=bcm2711 ;;
	ekh-bcm2710) SUB=bcm2710; SOC=bcm2710 ;;
	*) echo "usage: build-board.sh <ekh-bcm2711|ekh-bcm2710> [--update-lock | --card-only | --wbox NAME] [--bench] [--se] [-j N]" >&2; exit 2 ;;
esac
TOP=$(pwd)
[ -f scripts/openmanet_setup.sh ] && [ -f batman-release.env ] || { echo "run from the firmware tree root" >&2; exit 2; }
OWNER=$(stat -c %U "$TOP")
OUT_ROOT=${OUT_ROOT:-$(getent passwd "$OWNER" | cut -d: -f6)/out}
STAMP=logs/stamp-$BOARD.txt
BOOTDIR=$TOP/logs/bootdir-$BOARD
BT=bin/targets/bcm27xx/$SUB
mkdir -p logs
# #254: the -wbox steps (scripts/lib-wbox.sh); one build per tree; BATMAN_WBOX / BATMAN_PROV_TEST come from --wbox
# only, never from the calling shell (r1 A-M2)
. scripts/lib-wbox.sh
bb_lock logs/.build-board.lock
wbox_env_reset
# #255: the chip backend comes from --se only, never from the calling shell (as BATMAN_PROV_TEST, above)
[ -z "$SE" ] || export BATMAN_PROV_SE=1
say(){ printf '\n=== [%s] %s\n' "$BOARD" "$*"; }
norm(){ grep -E '^CONFIG_|^# CONFIG_.* is not set' "$1" | sort; }
US=staging_dir/host/bin/unsquashfs4; command -v unsquashfs >/dev/null && US=unsquashfs

if [ "$CARD_ONLY" = 0 ]; then
	[ "$(id -u)" != 0 ] || { echo "build as the tree owner ($OWNER), not root; only --card-only runs as root" >&2; exit 2; }

	say "1 recipe"
	RECIPE_F=boards/$BOARD/batman-recipe
	[ -f "$RECIPE_F" ] || { echo "no $RECIPE_F" >&2; exit 1; }
	read -r -a RECIPE < <(grep -v '^#' "$RECIPE_F" | tr '\n' ' ') || true   # no trailing newline -> read returns 1
	[ "${#RECIPE[@]}" -gt 0 ] || { echo "$RECIPE_F is empty" >&2; exit 1; }
	echo "openmanet_setup.sh ${RECIPE[*]}"

	say "2 setup"
	# #275: -i resets feeds/ only. A patch of ANOTHER board that edits the base tree (halowlink2/ht-hd01-v2/venice
	# patch package/ and target/) stays applied and would ship inside this board's image — the gate checks only
	# this board's patches, the lock only .config, and DIRTY was a warning. Refuse instead.
	BASE="package target include toolchain tools config rules.mk Makefile"
	# shellcheck disable=SC2086  # word list on purpose
	if ! git diff --quiet HEAD -- $BASE || [ -n "$(git ls-files --others --exclude-standard -- $BASE | head -1)" ]; then
		git status --short -- $BASE | head -20 >&2
		if [ "${BATMAN_ALLOW_DIRTY_BASE:-0}" = 1 ]; then echo "!!! base tree modified (BATMAN_ALLOW_DIRTY_BASE=1) — test build only" >&2
		else echo "the base tree is modified (another board's patch, or a local edit) — refusing to build (#275)." >&2
			echo "restore it (git checkout -- <paths>; git clean) or set BATMAN_ALLOW_DIRTY_BASE=1 for a deliberate test build" >&2; exit 1; fi
	fi
	# every pinned feed, not just batman (#247: a routing-only pin bump must also re-init the feeds)
	INIT=()
	if STALE=$(sh scripts/check-feed-pins.sh); then echo "all pinned feeds at their pins"
	else echo "$STALE"; echo "-> feeds update (-i)"; INIT=(-i); fi
	# the feeds carry ONE board's patches (patches/<board>/, applied by -i); building the other board
	# on them would silently mix boards — re-init when they are not this board's (#247)
	# #275: and also when THIS board's patch set changed (a patch added, edited or removed): the marker records
	# "<board> <digest of patches/<board>/>" — a board-only check let 1.5.5-wsl.2 (Pi 4) ship without 0011.
	PB=$(cat feeds/.batman-patched-board 2>/dev/null || echo unknown)
	WANT="$BOARD $(sh scripts/board-patch-digest.sh "$BOARD")"
	[ "$PB" = "$WANT" ] || { echo "feeds carry patches '$PB', want '$WANT' -> feeds update (-i)"; INIT=(-i); }
	# #252: the packages feed must carry the OpenMANET golang rules (synced by -i)
	sh scripts/check-golang-rules.sh >/dev/null || { echo "packages-feed golang rules are not OpenMANET's -> feeds update (-i)"; INIT=(-i); }
	./scripts/openmanet_setup.sh "${INIT[@]}" "${RECIPE[@]}" > "logs/setup-$BOARD.log" 2>&1 || { tail -30 "logs/setup-$BOARD.log"; exit 1; }
	sh scripts/check-feed-pins.sh >&2 || { echo "feeds still not at their pins after setup" >&2; exit 1; }
	# #275 safety net, independent of the trigger above: every board patch must actually be applied
	sh scripts/check-board-patches.sh "$BOARD" || { echo "board patches not applied in feeds/ — refusing to build" >&2; exit 1; }
	sh scripts/check-batman-adv-source.sh
	sh scripts/check-golang-rules.sh >&2 || { echo "golang rules still not synced after setup" >&2; exit 1; }

	# #254 (Batman 254-h23 §4.2, §15.5, §16.7): a -wbox test variant = this build plus one mutant patch from the pinned
	# Batman feed (tests/wbox/NAME.patch), applied after setup onto a CLEAN feed and always undone on exit (setup's -i
	# does not reset feeds/batman: openmanet_setup.sh keeps it, so a normal build checks for a leftover mutant too);
	# helpers.list decides the prov_test tag. The steps live in scripts/lib-wbox.sh (regression-tested by
	# scripts/test-build-board-wbox.sh).
	if [ -n "$WBOX" ]; then
		wbox_apply "$WBOX" feeds/batman
	else
		wbox_normal_check feeds/batman
	fi

	say "3 config lock"
	LOCK=boards/$BOARD/batman-config.lock
	if [ "$UPDATE_LOCK" = 1 ]; then
		norm .config > "$LOCK"; echo "wrote $LOCK ($(wc -l < "$LOCK") lines) — review and commit it; nothing built"; exit 0
	fi
	[ -f "$LOCK" ] || { echo "no $LOCK — create it with --update-lock and commit it" >&2; exit 1; }
	if ! diff <(cat "$LOCK") <(norm .config) > "logs/lock-$BOARD.diff"; then
		echo "the generated .config differs from $LOCK:" >&2; head -40 "logs/lock-$BOARD.diff" >&2
		echo "A deliberate change? re-run with --update-lock, review the diff, commit it. Otherwise fix the recipe/feed." >&2
		exit 1
	fi
	echo ".config == $LOCK"

	say "4 stamp"
	sh scripts/stamp-batman-build.sh "$BOARD" ${BENCH:+--bench T}
	cp files/etc/batman-build "$STAMP"
	# #254 P2 (Batman docs/design/254-p2-impl.md §4.8): the BLE advertising-data bounds backport must be the pinned
	# Batman master copy byte for byte — pin drift is refused here, not found on a node
	# (the D3 bounds backport, §4.8, and D3b: Remove Advertising while powered off, §21)
	for KP in 999-batman-eir-adv-flags-oob-254.patch 999-batman-mgmt-remove-adv-powered-off-254.patch; do
		cmp -s "target/linux/bcm27xx/patches-6.6/$KP" "feeds/batman/scripts/dv/data/$KP" || {
			echo "target/linux/bcm27xx/patches-6.6/$KP differs from feeds/batman/scripts/dv/data/$KP (or one is missing) — refusing to build" >&2
			exit 1
		}
	done

	say "5 make -j$JOBS"
	# #252: OpenWrt's rebuild check hashes only a package's own directory, not the golang rules it
	# includes nor the Go it runs — so after the rules or the staged Go change, the Go packages would be
	# reused as-is (still built by the old Go). Clean every selected Go package whenever that changes.
	GOV=$(sed -n 's/^GO_DEFAULT_VERSION:=//p' feeds/openmanet/lang/golang/golang-values.mk | head -1)
	GOSTAMP=logs/go-rules-$BOARD.stamp
	# a fresh tree has no staged Go yet: its VERSION is missing (empty in the hash), not a failure — without `|| true`
	# set -e -o pipefail ended the build here without a word (#174, first build in a new worktree)
	GOSUM=$( { cat feeds/packages/lang/golang/golang-*.mk feeds/openmanet/lang/golang/golang-*.mk; echo "go-$GOV"; { head -1 "staging_dir/hostpkg/lib/go-$GOV/VERSION" 2>/dev/null || true; }; } | sha256sum | cut -c1-16)
	if [ "$(cat "$GOSTAMP" 2>/dev/null)" != "$GOSUM" ]; then
		GOPKGS=""
		for d in package/feeds/*/*; do
			p=${d##*/}; case "$p" in golang*) continue ;; esac
			grep -qs 'golang-package.mk' "$(readlink -f "$d")/Makefile" || continue
			grep -qE "^CONFIG_PACKAGE_$p=[ym]$" .config && GOPKGS="$GOPKGS $p"
		done
		echo "golang rules / staged Go changed -> cleaning Go packages:$GOPKGS"
		for p in $GOPKGS; do make "package/$p/clean" > "logs/goclean-$BOARD-$p.log" 2>&1 || { tail -20 "logs/goclean-$BOARD-$p.log" >&2; exit 1; }; done
		echo "$GOSUM" > "$GOSTAMP.pending"
	fi
	# #254: the prov_test tag / a mutant reaches the Go package only through env + patched files, which OpenWrt's
	# rebuild hash does not see (env) or sees only by mtime: clean both packages whenever the variant changes.
	WBSTAMP=logs/wbox-$BOARD.stamp; WBNOW="${WBOX:-none}|${BATMAN_PROV_TEST:-0}|se${BATMAN_PROV_SE:-0}"
	wbclean(){ local p; for p in batman-prov batman-provision; do make "package/$p/clean" > "logs/wbclean-$BOARD-$p.log" 2>&1 || { tail -20 "logs/wbclean-$BOARD-$p.log" >&2; return 1; }; done; }
	wbox_stamp_begin "$WBSTAMP" "$WBNOW" wbclean
	if ! make -j"$JOBS" > "logs/build-$BOARD.log" 2>&1; then
		echo "make failed — retrying -j1 V=s (parallel-build races happen; logs/build-$BOARD-v.log)" >&2
		make -j1 V=s > "logs/build-$BOARD-v.log" 2>&1 || { tail -40 "logs/build-$BOARD-v.log" >&2; exit 1; }
	fi

	say "6 manifest gate"
	MAN=$(ls "$BT"/*.manifest | head -1)
	sh scripts/check-image-manifest.sh "$MAN" "$BOARD"
	# #252: every Go program in the image built by the tree's own Go
	CPU=$([ "$SOC" = bcm2711 ] && echo a72 || echo a53)
	sh scripts/check-go-toolchain.sh "build_dir/target-aarch64_cortex-${CPU}_musl/root-bcm27xx"
	# Batman #174 (174-rtc-boot-design-v5 D2, O4): the RTC board's kernel has no SYSTOHC, carries the DS3231 OSF
	# backport and builds rtc-ds1307; a board without an RTC is skipped by the script itself
	sh scripts/check-kernel-rtc.sh "$BOARD"
	sh scripts/check-kernel-109.sh "$BOARD"   # Batman #109: dm-verity / detectors / device cgroup / AppArmor built in
	[ ! -f "logs/go-rules-$BOARD.stamp.pending" ] || mv "logs/go-rules-$BOARD.stamp.pending" "logs/go-rules-$BOARD.stamp"
	wbox_stamp_done "$WBSTAMP" "$WBNOW"
fi

[ -f "$STAMP" ] || { echo "no $STAMP — build this board first (without --card-only)" >&2; exit 1; }
VER=$(sed -n 's/^BATMAN_VERSION=//p' "$STAMP")
# #255 review: a chip image (--se) and a file image of one commit share the version string; their artifacts get
# different names (-se) so one cannot overwrite or be mistaken for the other
VERK=$VER${SE:+-se}
OUTD=$OUT_ROOT/$VERK/$BOARD

say "7 rootfs (the one file both the card and the OTA payload carry)"
ROOTSQ=$(sh scripts/pick-rootfs.sh "$BOARD")
echo "rootfs: $ROOTSQ ($(wc -c < "$ROOTSQ") B)"
"$US" -cat "$ROOTSQ" etc/batman-build > "logs/stamp-$BOARD.inimage" 2>/dev/null || true
cmp -s "$STAMP" "logs/stamp-$BOARD.inimage" || { echo "the rootfs carries a different /etc/batman-build than $STAMP (stale build_dir or other board?):" >&2; diff "$STAMP" "logs/stamp-$BOARD.inimage" >&2 || true; exit 1; }
T=$("$US" -cat "$ROOTSQ" etc/openwrt_release 2>/dev/null | sed -n "s/^DISTRIB_TARGET='*[^/]*\/\([^']*\)'*$/\1/p")
[ "$T" = "$SUB" ] || { echo "rootfs DISTRIB_TARGET is '$T', board wants $SUB" >&2; exit 1; }
echo "stamp in rootfs == $STAMP ($VER), DISTRIB_TARGET=$T"
# #275: every board patch must be visible in THIS rootfs (its Batman-Witness), not only applied in feeds/
# the gates below read this extraction; one that missed a regular file is a FAIL (scripts/gate-rootfs.sh, security
# review F2; --card-only skips step 8, so this is the only gate a card gets)
WR=$(mktemp -d); bash scripts/gate-rootfs.sh --extract "$ROOTSQ" "$WR/r" || { rm -rf "$WR"; exit 1; }
cmp -s "$WR/r/etc/batman-patch-witness" <(sh scripts/patch-witness.sh list "$BOARD") 	|| { echo "the rootfs /etc/batman-patch-witness is not this tree's (stale build?)" >&2; rm -rf "$WR"; exit 1; }
sh scripts/patch-witness.sh check "$BOARD" "$WR/r" "$(ls "$BT"/*.manifest | head -1)" || { rm -rf "$WR"; exit 1; }
# #254: EEPROM persistent vars stay unread (the files/ shim, not the Morse reader, is in this rootfs)
bash scripts/check-pvs-shim.sh "$WR/r" || { rm -rf "$WR"; exit 1; }
# #254: the helper's test seams are absent from a normal build and really present in a -wbox variant
bash scripts/check-prov-test-gate.sh "$WR/r" ${WBOX:+"$WBOX"} || { rm -rf "$WR"; exit 1; }
# #255: the chip driver is in the helper of a chip image (--se) and in no other image. The flag must be given again
# with --card-only, so a card is never made from a rootfs of the other kind by accident.
SEN=$(grep -c 'batman-prov/se608' "$WR/r/usr/bin/batman-provhelper" || true)
if [ -n "$SE" ]; then
	[ "${SEN:-0}" -gt 0 ] || { echo "--se: the helper in this rootfs carries no chip backend (stale build? build without --card-only first)" >&2; rm -rf "$WR"; exit 1; }
else
	[ "${SEN:-0}" = 0 ] || { echo "the helper in this rootfs carries the chip backend but --se was not given (a chip image is built and carded with --se)" >&2; rm -rf "$WR"; exit 1; }
fi
# #255 review: the stamp names the chip backend exactly when the helper carries it
if [ "${SEN:-0}" -gt 0 ]; then grep -qx 'BATMAN_PROV_BACKEND=se' "$WR/r/etc/batman-build"; else ! grep -q '^BATMAN_PROV_BACKEND=' "$WR/r/etc/batman-build"; fi \
	|| { echo "/etc/batman-build disagrees with the helper about the chip backend (SEN=${SEN:-0}):" >&2; grep '^BATMAN_PROV_BACKEND' "$WR/r/etc/batman-build" >&2; rm -rf "$WR"; exit 1; }
echo "chip backend in the helper: $([ -n "$SE" ] && echo yes || echo no) (--se)"
# #254 P3 §3.7.2: the release root key is the one this build kind may carry (rel = R, bench = T, else none)
bash scripts/check-release-key-gate.sh "$WR/r" || { rm -rf "$WR"; exit 1; }
rm -rf "$WR"

if [ "$CARD_ONLY" = 0 ]; then
	say "8 A/B payload"
	BOOTDIR_OUT=$BOOTDIR sh scripts/local-ab-tar.sh "$TOP" "$BOARD"
	mkdir -p "$OUTD"
	cp "$BT/ab-payload-$BOARD.tar.gz" "$OUTD/batman-$VERK-$BOARD-ab-payload.tar.gz"
	cp "$MAN" "$OUTD/batman-$VERK-$BOARD.manifest"
	cp "$STAMP" "$OUTD/batman-build.txt"
	tar xzf "$OUTD/batman-$VERK-$BOARD-ab-payload.tar.gz" -O root.squashfs | cmp -s - "$ROOTSQ" \
		|| { echo "the payload's root.squashfs is not $ROOTSQ" >&2; exit 1; }
	echo "payload root.squashfs == $ROOTSQ"
else
	say "9 card image + invariants"
	[ "$(id -u)" = 0 ] || { echo "--card-only needs root (losetup/mount/mkfs)" >&2; exit 1; }
	[ -d "$OUTD" ] && [ -d "$BOOTDIR" ] || { echo "no $OUTD or $BOOTDIR — run the build (without --card-only) first" >&2; exit 1; }
	CARDIMG="$OUTD/batman-$VERK-$BOARD-ab.img"
	# root-owned copy of the boot files: build-ab-image.sh (Batman <= 61996cc) copies them onto the FAT
	# boot slots with `cp -a`, which fails ("preserve ownership") for files the tree owner extracted.
	BD=$(mktemp -d); trap 'rm -rf "$BD"' EXIT; cp -r "$BOOTDIR"/. "$BD"/
	CARDENV=(ROOTFS="$TOP/$ROOTSQ" BOOTDIR="$BD" OUT="$CARDIMG" SOC="$SOC")
	[ -n "${P6_PAYLOAD:-}" ] && CARDENV+=(P6_PAYLOAD="$P6_PAYLOAD")
	env "${CARDENV[@]}" bash feeds/batman/scripts/build-ab-image.sh
	SOC=$SOC bash feeds/batman/tests/ab-card-invariants.sh | tee "$OUTD/ab-card-invariants.txt"
	grep -q ' 0 failed' "$OUTD/ab-card-invariants.txt" || { echo "card invariants failed" >&2; exit 1; }
fi

say "10 out"
( cd "$OUTD" && find . -maxdepth 1 -type f ! -name SHA256SUMS -printf '%f\n' | sort | xargs sha256sum > SHA256SUMS )
chown -R "$OWNER": "$OUTD" 2>/dev/null || true
cat "$OUTD/SHA256SUMS"
echo; echo "$VER for $BOARD -> $OUTD"
grep -q '^BATMAN_DIRTY=1' "$STAMP" && echo "!!! DIRTY build: fine for testing, NEVER a release"
exit 0
