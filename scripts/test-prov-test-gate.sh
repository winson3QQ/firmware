#!/bin/bash
# test-prov-test-gate.sh — self-test of scripts/check-prov-test-gate.sh: every case must PASS, or FAIL for the
# listed reason (a FAIL for another reason is BAD: it would hide that the listed check is gone).
# Builds real arm64 helpers (-s -w -trimpath, like OpenWrt) from BATMAN_SRC: release, prov_test, chip prov_test
# (prov_se,prov_test), and mutants:
#   h-semut chip prov_test build whose se-fail seam stayed in a _test.go file (marker, no se-fail literal)
#   h-sef   release build that carries the se-fail seam string only
#   h-dir   release build that carries the seam directory path only (#255)
#   h-mark  release build that carries the marker string only
#   h-kp    release build that carries a "killpoint" string only
#   h-names release build that carries a point name only; h-nomark prov_test build without the marker
#   BATMAN_SRC=<batman-prov/src> [GO=<go>] scripts/test-prov-test-gate.sh
set -u
FW=$(cd "$(dirname "$0")/.." && pwd); G=$FW/scripts/check-prov-test-gate.sh
SRC=${BATMAN_SRC:?BATMAN_SRC = a batman-prov/src with the seam package}
# the pinned Batman must carry the seams this test builds: seam/seam_provtest.go (the marker) and the chip's se-fail
# seam (cmd/batman-provhelper/sefail_s11_provtest.go, #255); the killpoints (seam/points.go) went with Batman #559.
# Say so plainly instead of failing on a mutant (r2 A-m3 / B-m8).
[ -f "$SRC/seam/seam_provtest.go" ] && [ -f "$SRC/cmd/batman-provhelper/sefail_s11_provtest.go" ] || {
	echo "BATMAN_SRC $SRC has no seam/seam_provtest.go or no cmd/batman-provhelper/sefail_s11_provtest.go: pin a Batman that has both"; exit 1; }
[ ! -f "$SRC/seam/points.go" ] || { echo "BATMAN_SRC $SRC still has the killpoints (seam/points.go): this test is for a pin after Batman #559"; exit 1; }
GO=${GO:-$FW/staging_dir/hostpkg/lib/go-$(sed -n 's/^GO_DEFAULT_VERSION:=//p' $FW/feeds/openmanet/lang/golang/golang-values.mk | head -1)/bin/go}
[ -x "$GO" ] || { echo "no Go at $GO"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GOFLAGS=-mod=vendor GOTOOLCHAIN=local GOCACHE=$T/gocache GOARCH=arm64 CGO_ENABLED=0
b(){ (cd "$1" && "$GO" build -trimpath -buildvcs=false ${2:+-tags $2} -ldflags='-s -w' -o "$3" ./cmd/batman-provhelper) || { echo "build of $3 failed"; exit 1; }; }
sc(){ strings "$1" | grep -c -- "$2"; }
# need <helper> <pattern> <op> <n> — every helper is checked to be what its case assumes before any case runs
need(){ [ "$(sc "$1" "$2")" "$3" "$4" ] || { echo "precondition: $(basename "$1") has $(sc "$1" "$2") x [$2], want $3 $4"; exit 1; }; }
b "$SRC" "" $T/h-rel; b "$SRC" prov_test $T/h-pt; b "$SRC" prov_se,prov_test $T/h-pse
# #254 P2: batman-provd release / prov_test builds (only when BATMAN_SRC has provd)
HAVE_PROVD=0
if [ -d "$SRC/cmd/batman-provd" ]; then
	HAVE_PROVD=1
	(cd "$SRC" && "$GO" build -trimpath -buildvcs=false -ldflags='-s -w' -o $T/p-rel ./cmd/batman-provd \
		&& "$GO" build -trimpath -buildvcs=false -tags prov_test -ldflags='-s -w' -o $T/p-pt ./cmd/batman-provd) || { echo "provd build failed"; exit 1; }
	need $T/p-rel SOCK_ONLY -eq 0; need $T/p-pt SOCK_ONLY -ge 1
fi
need $T/h-rel killpoint -eq 0; need $T/h-rel BATMAN_PROV_TEST_BUILD_7f3a -eq 0; need $T/h-rel 'se-fail seam' -eq 0
need $T/h-pt BATMAN_PROV_TEST_BUILD_7f3a -ge 1; need $T/h-pt killpoint -eq 0; need $T/h-pt 'se-fail seam' -eq 0
need $T/h-pse BATMAN_PROV_TEST_BUILD_7f3a -ge 1; need $T/h-pse 'se-fail seam: the next' -ge 1
# h-semut: the chip's se-fail seam moved into a _test.go file (not linked); the release stub serves the prov_test
# build too, so it still builds, carries the marker, and has no se-fail literal
cp -r "$SRC" $T/msrc; H=$T/msrc/cmd/batman-provhelper
mv $H/sefail_s11_provtest.go $H/zz_sefail_impl_test.go; rm -f $H/sefail_provtest_test.go
sed -i 's#^//go:build prov_se \&\& !prov_test#//go:build prov_se#' $H/sefail_s11_release.go
b $T/msrc prov_se,prov_test $T/h-semut; need $T/h-semut BATMAN_PROV_TEST_BUILD_7f3a -ge 1; need $T/h-semut 'se-fail seam: the next' -eq 0
# h-nomark: a prov_test build whose marker is gone
cp -r "$SRC" $T/nsrc; sed -i 's#^const Marker = "BATMAN_PROV_TEST_BUILD_7f3a"#const Marker = "NOT_THE_MARKER"#' $T/nsrc/seam/seam_provtest.go
b $T/nsrc prov_test $T/h-nomark; need $T/h-nomark BATMAN_PROV_TEST_BUILD_7f3a -eq 0
# h-mark / h-kp / h-names: release builds that carry one forbidden string each (a runtime-guarded println keeps it)
probe(){ printf '\nvar probe%s int\n\nfunc init() {\n\tif probe%s > 0 {\n\t\tprintln("%s")\n\t}\n}\n' "$1" "$1" "$2"; }
cp -r "$SRC" $T/ksrc; probe M BATMAN_PROV_TEST_BUILD_7f3a >> $T/ksrc/seam/seam_release.go; b $T/ksrc "" $T/h-mark
need $T/h-mark BATMAN_PROV_TEST_BUILD_7f3a -ge 1; need $T/h-mark killpoint -eq 0
cp -r "$SRC" $T/psrc; probe K "killpoint probe" >> $T/psrc/seam/seam_release.go; b $T/psrc "" $T/h-kp
need $T/h-kp killpoint -ge 1; need $T/h-kp BATMAN_PROV_TEST_BUILD_7f3a -eq 0
cp -r "$SRC" $T/qsrc; probe N claim-before-shadow >> $T/qsrc/seam/seam_release.go; b $T/qsrc "" $T/h-names
need $T/h-names claim-before-shadow -ge 1; need $T/h-names killpoint -eq 0; need $T/h-names BATMAN_PROV_TEST_BUILD_7f3a -eq 0
cp -r "$SRC" $T/ssrc; probe S "se-fail seam probe" >> $T/ssrc/seam/seam_release.go; b $T/ssrc "" $T/h-sef
cp -r "$SRC" $T/dsrc; probe D "/tmp/run/batman-prov-test" >> $T/dsrc/seam/seam_release.go; b $T/dsrc "" $T/h-dir
need $T/h-dir batman-prov-test -ge 1; need $T/h-dir 'se-fail seam' -eq 0; need $T/h-dir BATMAN_PROV_TEST_BUILD_7f3a -eq 0
need $T/h-rel batman-prov-test -eq 0
need $T/h-sef 'se-fail seam' -ge 1; need $T/h-sef killpoint -eq 0; need $T/h-sef BATMAN_PROV_TEST_BUILD_7f3a -eq 0
mkdir -p $T/wbox
printf 'test prov_test helper\nhelper-notrial prov_test helper\n96-noprov release same\nchan release same\ntypo prov-test helper\nkindtypo prov_test hlper\nsamept prov_test same\nbadwit release same\ninitx release same\nhelper-exit1 release helper\nnopatch release same\nnowit release same\nmisc-l38 release same\n' > $T/wbox/helpers.list
printf '# wbox 96-noprov: 96 does not copy prov\n# wbox-witness: WBOX-96-noprov-0a1b2c3d\n+++ b/feed/batman-provision/files/etc/uci-defaults/96\n' > $T/wbox/96-noprov.patch
printf '# wbox chan: channel mutant\n# wbox-witness: WBOX-chan-11223344\n+++ b/feed/batman-provision/files/etc/init.d/wbox-chan\n' > $T/wbox/chan.patch
printf '# wbox helper-notrial\n# wbox-witness: WBOX-helper-notrial-55667788\n+++ b/feed/batman-prov/src/node/node.go\n' > $T/wbox/helper-notrial.patch
printf '# wbox typo\n# wbox-witness: WBOX-typo-99aabbcc\n' > $T/wbox/typo.patch
printf '# wbox badwit\n# wbox-witness: WBOX-badwit-zz\n' > $T/wbox/badwit.patch
printf '# wbox initx: init mutant in another package\n# wbox-witness: WBOX-initx-0badf00d\n+++ b/feed/batman-prov/files/etc/init.d/wbox-initx\n' > $T/wbox/initx.patch
printf '# wbox helper-exit1\n# wbox-witness: WBOX-helper-exit1-1234abcd\n+++ b/feed/batman-prov/files/usr/bin/batman-provhelper\n' > $T/wbox/helper-exit1.patch
printf '# wbox nowit: no witness line\n+++ b/feed/batman-provision/files/etc/uci-defaults/97\n' > $T/wbox/nowit.patch
printf '# wbox misc-l38: autocommit mutant\n# wbox-witness: WBOX-misc-l38-6a1c9e30\n+++ b/feed/batman-provision/files/usr/bin/batman-autocommit\n' > $T/wbox/misc-l38.patch
# mk <dir> <helper> <version> [wbox] [witness...] — witnesses ending in .rcd make etc/rc.d/<name> instead
mk(){ local d=$T/$1 h=$2 v=$3 wb=${4:-} i=0; shift 3; [ $# -gt 0 ] && shift
  mkdir -p $d/etc/rc.d $d/usr/bin $d/usr/sbin; cp $h $d/usr/bin/batman-provhelper
  printf 'wbox_gate_self\nwbox_gate_target "$T"\necho "holds a -wbox test image"\n' > $d/usr/sbin/batman-slot
  printf 'WBOX_STATE=release\nwtag=WBOX-NOCOMMIT\n' > $d/usr/bin/batman-autocommit
  { echo "BATMAN_VERSION=$v"; [ -n "$wb" ] && echo "BATMAN_WBOX=$wb"; } > $d/etc/batman-build
  for x in "$@"; do case "$x" in *.rcd) touch $d/etc/rc.d/${x%.rcd} ;; *) i=$((i+1)); echo "$x" > $d/etc/wbox-witness-$i ;; esac; done
  echo $d; }
pass=0; bad=0
# want PASS <case> <args...> | want FAIL:<reason substring> <case> <args...>
want(){ local exp=$1 name=$2; shift 2; out=$(env -u GO -u WBOX_DIR timeout 30 bash $G "$@" --selftest-wbox-dir $T/wbox --selftest-go $GO 2>&1); rc=$?
  case "$exp" in
	PASS) [ $rc = 0 ] && ok=1 || ok=0 ;;
	FAIL:*) [ $rc != 0 ] && case "$out" in *"${exp#FAIL:}"*) ok=1 ;; *) ok=0 ;; esac || ok=0 ;;
  esac
  if [ $ok = 1 ]; then pass=$((pass+1)); echo "ok   $name — $out"; else bad=$((bad+1)); echo "BAD  want $exp: $name — rc=$rc $out"; fi; }
V=1.5.14-wsl.5+abc1234.fwdef5678
want PASS                         "release build"                        $(mk r1 $T/h-rel $V)
# provd <rootfs> <provd binary> [init: rel|test] [conf: ok|nopolicy|dest] — adds a P2 provd to a mk'd rootfs
provd(){ local d=$1 rel='<allow send_interface="org.bluez.GattCharacteristic1"/>'; mkdir -p $d/etc/init.d $d/etc/dbus-1/system.d
  cp $2 $d/usr/bin/batman-provd
  case "${3:-rel}" in rel) echo 'procd_add_jail batman-provd log requirejail' ;; *) echo 'ENVF=$EDIR/provd.env' ;; esac > $d/etc/init.d/batman-provd
  { case "${4:-ok}" in dest) echo '<allow send_destination="x" send_interface="org.bluez.GattCharacteristic1"/>' ;; *) echo "$rel" ;; esac
    for i in org.bluez.GattDescriptor1 org.bluez.LEAdvertisement1 org.freedesktop.DBus.ObjectManager org.freedesktop.DBus.Properties; do echo "<allow send_interface=\"$i\"/>"; done
    [ "${4:-ok}" = nopolicy ] || echo '<policy user="provd">'; } > $d/etc/dbus-1/system.d/bluetooth.conf
  echo $d; }
if [ $HAVE_PROVD = 1 ]; then
want PASS                         "release build with provd"             $(provd $(mk p1 $T/h-rel $V) $T/p-rel)
want FAIL:"carries prov_test strings" "normal build, prov_test provd"    $(provd $(mk p2 $T/h-rel $V) $T/p-pt)
want FAIL:"is the prov_test init" "normal build, provd test init"        $(provd $(mk p3 $T/h-rel $V) $T/p-rel test)
want FAIL:"has no provd policy"   "normal build, no provd dbus policy"   $(provd $(mk p4 $T/h-rel $V) $T/p-rel rel nopolicy)
want FAIL:"is gone or has a destination" "root call-back line with a destination" $(provd $(mk p5 $T/h-rel $V) $T/p-rel rel dest)
d=$(provd $(mk p6 $T/h-rel $V) $T/p-rel); touch $d/usr/bin/btmgmt
want FAIL:"btmgmt in a release image" "normal build with btmgmt"        $d
else echo "skip provd cases: BATMAN_SRC has no cmd/batman-provd (pre-P2 pin)"; fi
want FAIL:"-tags prov_test"       "normal build with prov_test helper"   $(mk r2 $T/h-pt $V)
want FAIL:"prov_test marker"      "normal build, marker only"            $(mk r2m $T/h-mark $V)
want FAIL:"killpoint strings"     "normal build, killpoint string only"  $(mk r2k $T/h-kp $V)
want FAIL:"carries the se-fail seam" "normal build, se-fail seam string only" $(mk r2s $T/h-sef $V)
want FAIL:"seam directory path"   "normal build, seam directory string only" $(mk r2d $T/h-dir $V)
want FAIL:"carries BATMAN_WBOX"   "normal build with BATMAN_WBOX line"   $(mk r3 $T/h-rel $V x)
want FAIL:"witness strings"       "normal build with a witness string"   $(mk r4 $T/h-rel $V "" WBOX-x-00000000)
printf '#!/bin/sh\nexit 1\n' > $T/h-sh; chmod 755 $T/h-sh
want FAIL:"not a Go binary"       "normal build, helper is a shell script" $(mk r5 $T/h-sh $V)
d=$(mk r6 $T/h-rel $V); echo WBOX-x-00000000 > $d/etc/unreadable; chmod 000 $d/etc/unreadable
if [ "$(id -u)" = 0 ]; then echo "skip unreadable-file case as root (root reads mode 000)"; else
want FAIL:"cannot scan"           "normal build, unreadable file"        $d; fi
want PASS                         "wbox test"                            $(mk w1 $T/h-pt $V.dirty.wbox-test test) test
want PASS                         "wbox test, chip prov_test helper"     $(mk w2a $T/h-pse $V.dirty.wbox-test test) test
want FAIL:"seam not compiled in"  "wbox test, chip seam not compiled in (mutant)" $(mk w2 $T/h-semut $V.dirty.wbox-test test) test
want FAIL:"helper tags=[]"        "wbox test, release helper"            $(mk w3 $T/h-rel $V.dirty.wbox-test test) test
want FAIL:"does not end in"       "wbox test, version not .dirty.wbox-test" $(mk w4 $T/h-pt $V.dirty test) test
want FAIL:"want [] only"          "wbox test + a leftover mutant's witness" $(mk w4b $T/h-pt $V.dirty.wbox-test test WBOX-chan-11223344) test
want PASS                         "wbox helper-notrial"                  $(mk w5 $T/h-pt $V.dirty.wbox-helper-notrial helper-notrial WBOX-helper-notrial-55667788) helper-notrial
want FAIL:"want [WBOX-helper-notrial-55667788] only" "wbox helper-notrial, witness lost" $(mk w6 $T/h-pt $V.dirty.wbox-helper-notrial helper-notrial) helper-notrial
want PASS                         "wbox 96-noprov (release helper)"      $(mk w7 $T/h-rel $V.dirty.wbox-96-noprov 96-noprov WBOX-96-noprov-0a1b2c3d) 96-noprov
want FAIL:"release variant 96-noprov: helper built with -tags" "wbox 96-noprov with a prov_test helper" $(mk w7b $T/h-pt $V.dirty.wbox-96-noprov 96-noprov WBOX-96-noprov-0a1b2c3d) 96-noprov
want FAIL:"want [WBOX-96-noprov-0a1b2c3d] only" "wbox 96-noprov + chan's witness (stacked)" $(mk w7c $T/h-rel $V.dirty.wbox-96-noprov 96-noprov WBOX-96-noprov-0a1b2c3d WBOX-chan-11223344) 96-noprov
want PASS                         "wbox chan, enabled"                   $(mk w8 $T/h-rel $V.dirty.wbox-chan chan WBOX-chan-11223344 S99wbox-chan.rcd) chan
want FAIL:"init mutant not enabled" "wbox chan, not enabled"             $(mk w9 $T/h-rel $V.dirty.wbox-chan chan WBOX-chan-11223344) chan
want FAIL:"not in helpers.list"   "wbox name not in helpers.list"        $(mk wa $T/h-pt $V.dirty.wbox-nope nope) nope
want FAIL:"tag 'prov-test'"       "helpers.list tag typo"                $(mk wb $T/h-pt $V.dirty.wbox-typo typo WBOX-typo-99aabbcc) typo
want FAIL:"names a wbox variant"  "normal build, version names a wbox variant" $(mk r7 $T/h-rel $V.dirty.wbox-x)
want FAIL:"point names"           "normal build, point names only"       $(mk r8 $T/h-names $V)
d=$(mk r9 $T/h-rel $V); rm $d/usr/bin/batman-provhelper; ln -s $T/h-rel $d/usr/bin/batman-provhelper
want FAIL:"is a symlink"          "normal build, helper is an absolute symlink to a host file" $d
d=$(mk ra $T/h-rel $V); out=$(timeout 30 bash $G $d --selftest-go $T/no-go 2>&1); rc=$?
case "$out" in *"cannot read its build info"*) [ $rc != 0 ] && { pass=$((pass+1)); echo "ok   ELF helper but no host Go — $out"; } || { bad=$((bad+1)); echo "BAD  ELF/no Go rc=$rc $out"; } ;; *) bad=$((bad+1)); echo "BAD  ELF/no Go: $out" ;; esac
want FAIL:"bad wbox name"         "wbox name with bad characters"        $(mk rb $T/h-pt $V.dirty.wbox-Bad_Name Bad_Name) Bad_Name
want FAIL:"without the marker"    "wbox test, prov_test helper without the marker" $(mk rc $T/h-nomark $V.dirty.wbox-test test) test
want FAIL:"is not WBOX-badwit-<8 hex>" "witness of the wrong format"     $(mk rd $T/h-rel $V.dirty.wbox-badwit badwit WBOX-badwit-zz) badwit
want FAIL:"helper column 'hlper'" "helpers.list helper column typo"      $(mk re $T/h-pt $V.dirty.wbox-kindtypo kindtypo) kindtypo
want FAIL:"is 'same' but tag prov_test" "'same' with a prov_test tag"    $(mk rf $T/h-pt $V.dirty.wbox-samept samept) samept
want FAIL:"ships the release helper ('same') but the helper is not a Go binary" "'same' variant with a shell-script helper" $(mk rg $T/h-sh $V.dirty.wbox-96-noprov 96-noprov WBOX-96-noprov-0a1b2c3d) 96-noprov
want PASS                         "helper-exit1 (shell-script helper, release, helper)" $(mk rh $T/h-sh $V.dirty.wbox-helper-exit1 helper-exit1 WBOX-helper-exit1-1234abcd) helper-exit1
want FAIL:"init mutant not enabled" "init mutant in another package, not enabled" $(mk ri $T/h-rel $V.dirty.wbox-initx initx WBOX-initx-0badf00d) initx
want PASS                         "init mutant in another package, enabled" $(mk rj $T/h-rel $V.dirty.wbox-initx initx WBOX-initx-0badf00d S95wbox-initx.rcd) initx
want FAIL:"point names"           "release variant, point names only"    $(mk rk $T/h-names $V.dirty.wbox-chan chan WBOX-chan-11223344 S99wbox-chan.rcd) chan
d=$(mk rl $T/h-rel $V); rm $d/etc/batman-build
want FAIL:"has no /etc/batman-build" "rootfs without /etc/batman-build"  $d
d=$(mk rm $T/h-rel $V); rm $d/usr/bin/batman-provhelper
want FAIL:"has no /usr/bin/batman-provhelper" "rootfs without the helper" $d
mkdir -p $T/nostrings; for t in sed awk grep head sort tr ls dirname cat; do ln -sf "$(command -v $t)" $T/nostrings/$t; done
d=$(mk rn $T/h-rel $V); out=$(PATH=$T/nostrings $(command -v bash) $G $d --selftest-go $GO 2>&1); rc=$?
case "$out" in *"no strings(1)"*) [ $rc != 0 ] && { pass=$((pass+1)); echo "ok   no strings(1) on the host — $out"; } || { bad=$((bad+1)); echo "BAD  no strings rc=$rc"; } ;; *) bad=$((bad+1)); echo "BAD  no strings: rc=$rc $out" ;; esac
want FAIL:"BATMAN_WBOX=[test], want chan" "BATMAN_WBOX line names another variant" $(mk ro $T/h-rel $V.dirty.wbox-chan test WBOX-chan-11223344 S99wbox-chan.rcd) chan
d=$(mk rp $T/h-pt $V.dirty.wbox-test test); out=$(timeout 30 bash $G $d test --selftest-wbox-dir $T/no-such-dir --selftest-go $GO 2>&1); rc=$?
case "$out" in *"no $T/no-such-dir/helpers.list"*) [ $rc != 0 ] && { pass=$((pass+1)); echo "ok   no helpers.list — $out"; } || { bad=$((bad+1)); echo "BAD  no helpers.list rc=$rc"; } ;; *) bad=$((bad+1)); echo "BAD  no helpers.list: rc=$rc $out" ;; esac
want FAIL:"prov_test variant but the helper is not a Go binary" "prov_test variant with a shell-script helper" $(mk rq $T/h-sh $V.dirty.wbox-test test) test
want FAIL:"FAIL: no $T/wbox/nopatch.patch"         "helpers.list entry without a patch"   $(mk rr $T/h-rel $V.dirty.wbox-nopatch nopatch) nopatch
want FAIL:"has no '# wbox-witness:' line" "patch without a witness line" $(mk rs $T/h-rel $V.dirty.wbox-nowit nowit) nowit
d=$(mk rt $T/h-rel $V); printf 'BATMAN_VERSION=%s\n' "$V" > $T/host-batman-build; rm $d/etc/batman-build; ln -s $T/host-batman-build $d/etc/batman-build
want FAIL:"/etc/batman-build is a symlink" "batman-build is an absolute symlink to a host file" $d
want PASS                         "misc-l38 (lower-case misc witness)"    $(mk ru $T/h-rel $V.dirty.wbox-misc-l38 misc-l38 WBOX-misc-l38-6a1c9e30) misc-l38
d=$(mk rv $T/h-rel $V); mkdir -p $d/usr/sbin; cp $T/h-pt $d/usr/sbin/other-helper
want FAIL:"rootfs carries a test seam" "normal build, a prov_test binary under another path (F3)" $d
want FAIL:"unknown option --bogus" "unknown --option"                  $(mk rw $T/h-rel $V) --bogus
# F5: GO / WBOX_DIR in the environment change nothing — a sentinel GO is never run, a decoy helpers.list never read
mkdir -p $T/decoy; printf 'test release same\n' > $T/decoy/helpers.list
printf '#!/bin/sh\ntouch %s/go-sentinel\nexit 0\n' "$T" > $T/sentinel-go; chmod 755 $T/sentinel-go
d=$(mk rx $T/h-pt $V.dirty.wbox-test test)
a=$(env -u GO -u WBOX_DIR timeout 30 bash $G $d test --selftest-wbox-dir $T/wbox --selftest-go $GO 2>&1; echo "rc=$?")
b=$(env GO=$T/sentinel-go WBOX_DIR=$T/decoy timeout 30 bash $G $d test --selftest-wbox-dir $T/wbox --selftest-go $GO 2>&1; echo "rc=$?")
c2=$(env GO=$T/sentinel-go WBOX_DIR=$T/decoy timeout 30 bash $G $(mk ry $T/h-rel $V) 2>&1; echo "rc=$?")
if [ "$a" = "$b" ] && [ ! -e $T/go-sentinel ] && ! echo "$c2" | grep -q 'helpers.list'; then pass=$((pass+1)); echo "ok   F5: GO / WBOX_DIR in the environment are ignored (output identical, sentinel never run)"; else bad=$((bad+1)); echo "BAD  F5: env changed the gate — a=[$a] b=[$b] c=[$c2] sentinel=$([ -e $T/go-sentinel ] && echo CREATED)"; fi
# --selftest-* is passed only by this self-test (the gate parses it): no other script may pass it
hits=$(grep -rln -- '--selftest-' $FW/scripts $FW/.github 2>/dev/null | grep -v -e 'scripts/check-prov-test-gate.sh$' -e 'scripts/test-prov-test-gate.sh$' || true)
if [ -z "$hits" ]; then pass=$((pass+1)); echo "ok   --selftest-* appears only in the gate and its self-test"; else bad=$((bad+1)); echo "BAD  --selftest-* used in: $hits"; fi
# ---- review A-M1 / B-M1: a wbox image must carry the node-side product gate (a pre-gate pin builds wbox images whose
# healthy trial would be committed)
d=$(mk rz $T/h-pt $V.dirty.wbox-test test); : > $d/usr/sbin/batman-slot
want FAIL:"without the node gate" "wbox test built from a pre-gate pin (batman-slot without wbox_gate_self)" $d test
d=$(mk rz2 $T/h-rel $V.dirty.wbox-96-noprov 96-noprov WBOX-96-noprov-0a1b2c3d); sed -i '/WBOX-NOCOMMIT/d' $d/usr/bin/batman-autocommit
want FAIL:"without the node gate" "wbox 96-noprov whose autocommit lacks WBOX-NOCOMMIT" $d 96-noprov
d=$(mk rz3 $T/h-rel $V); : > $d/usr/sbin/batman-slot
want PASS "normal build without the node gate strings (the gate is only required in wbox images)" $d
# ---- review A-M2: F5's WBOX_DIR half — wbox mode WITHOUT --selftest-wbox-dir and a decoy WBOX_DIR in the environment:
# the decoy lists the variant, the tree's own list does not; the gate must not read the decoy
mkdir -p $T/decoy2; printf 'decoyonly release same\n' > $T/decoy2/helpers.list; printf '# wbox decoyonly: x\n# wbox-witness: WBOX-decoyonly-0e0e0e0e\n' > $T/decoy2/decoyonly.patch
d=$(mk rd $T/h-rel $V.dirty.wbox-decoyonly decoyonly WBOX-decoyonly-0e0e0e0e)
a=$(env -u WBOX_DIR -u GO timeout 30 bash $G $d decoyonly --selftest-go $GO 2>&1; echo "rc=$?")
b=$(env WBOX_DIR=$T/decoy2 GO=$T/sentinel-go timeout 30 bash $G $d decoyonly --selftest-go $GO 2>&1; echo "rc=$?")
if [ "$a" = "$b" ] && ! grep -q 'check-prov-test-gate: ok' <<< "$b" && [ ! -e $T/go-sentinel ]; then pass=$((pass+1)); echo "ok   F5 WBOX_DIR: a decoy WBOX_DIR in the environment is not read (wbox mode, no option): $(echo "$b" | head -1)"
else bad=$((bad+1)); echo "BAD  F5 WBOX_DIR: env changed the wbox-mode gate — a=[$a] b=[$b]"; fi
# ---- §23.5 negative control: a gate mutant that takes WBOX_DIR / GO from the environment again (the old
# `WD=${WBOX_DIR:-…}` / `GO=${GO:-…}`). Built under $T/mut/scripts (never in the tree); both F5 comparisons above, run
# against it, must see the environment win.
mkdir -p $T/mut/scripts
awk 'NR == 2 { print "ENV_GO=${GO:-}; ENV_WD=${WBOX_DIR:-}   # MUTANT" } { print }
	/^GO=\$\{OPT_GO:-/ { print "[ -n \"$ENV_GO\" ] && GO=$ENV_GO   # MUTANT" }
	/^WD=\$\{OPT_WD:-/ { print "[ -n \"$ENV_WD\" ] && WD=$ENV_WD   # MUTANT" }' $G > $T/mut/scripts/check-prov-test-gate.sh
GM=$T/mut/scripts/check-prov-test-gate.sh
if [ "$(grep -c '# MUTANT' $GM)" != 3 ]; then bad=$((bad+1)); echo "BAD  gate mutant not built (the GO= / WD= lines moved?) — $(grep -c '# MUTANT' $GM) of 3 lines"
else
	rm -f $T/go-sentinel; d=$(mk mx $T/h-pt $V.dirty.wbox-test test)
	a=$(env -u GO -u WBOX_DIR timeout 30 bash $GM $d test --selftest-wbox-dir $T/wbox --selftest-go $GO 2>&1; echo "rc=$?")
	c2=$(env GO=$T/sentinel-go WBOX_DIR=$T/decoy timeout 30 bash $GM $(mk my $T/h-rel $V) 2>&1; echo "rc=$?")
	if [ -e $T/go-sentinel ] || echo "$c2" | grep -q 'helpers.list'; then pass=$((pass+1)); echo "ok   gate mutant (GO / WBOX_DIR from the environment): the F5 check sees it (sentinel $([ -e $T/go-sentinel ] && echo run || echo 'not run'), decoy $(echo "$c2" | grep -q 'helpers.list' && echo read || echo 'not read'))"
	else bad=$((bad+1)); echo "BAD  gate mutant not caught by F5 — c=[$c2]"; fi
	rm -f $T/go-sentinel; d=$(mk md $T/h-rel $V.dirty.wbox-decoyonly decoyonly WBOX-decoyonly-0e0e0e0e)
	a=$(env -u WBOX_DIR -u GO timeout 30 bash $GM $d decoyonly --selftest-go $GO 2>&1; echo "rc=$?")
	b=$(env WBOX_DIR=$T/decoy2 GO=$T/sentinel-go timeout 30 bash $GM $d decoyonly --selftest-go $GO 2>&1; echo "rc=$?")
	if [ "$a" != "$b" ]; then pass=$((pass+1)); echo "ok   gate mutant: the F5 WBOX_DIR check sees the decoy win (outputs differ)"
	else bad=$((bad+1)); echo "BAD  gate mutant not caught by the F5 WBOX_DIR check — a=[$a] b=[$b]"; fi
fi
# ---- review A-M3: scripts/gate-rootfs.sh (local-ab-tar / fast-build / build-board step 7) on real squashfs images
GR=$FW/scripts/gate-rootfs.sh
TGO=$FW/staging_dir/hostpkg/lib/go-$(sed -n 's/^GO_DEFAULT_VERSION:=//p' $FW/feeds/openmanet/lang/golang/golang-values.mk 2>/dev/null | head -1)/bin/go
[ -x "$TGO" ] || { bad=$((bad+1)); echo "BAD  the gate-rootfs cases need the tree's own Go ($TGO): gate-rootfs.sh takes no --selftest-go — run in a built firmware tree (review r2 B-n1)"; }
MKSQ=$FW/staging_dir/host/bin/mksquashfs4; command -v mksquashfs >/dev/null && MKSQ=mksquashfs
if [ ! -x "$MKSQ" ] && ! command -v "$MKSQ" >/dev/null; then bad=$((bad+1)); echo "BAD  no mksquashfs (host or staging_dir) — the gate-rootfs cases cannot run"; else
sq(){ "$MKSQ" "$1" "$2" -all-root -noappend -quiet >/dev/null 2>&1 || { echo "mksquashfs $1 failed"; exit 1; }; }
gr(){ local exp=$1 name=$2; shift 2; out=$(timeout 30 bash $GR "$@" 2>&1); rc=$?
	case "$exp" in PASS) [ $rc = 0 ] && ok=1 || ok=0 ;; *) [ $rc != 0 ] && case "$out" in *"${exp#FAIL:}"*) ok=1 ;; *) ok=0 ;; esac || ok=0 ;; esac
	if [ $ok = 1 ]; then pass=$((pass+1)); echo "ok   gate-rootfs: $name — $(echo "$out" | tail -1)"; else bad=$((bad+1)); echo "BAD  gate-rootfs want $exp: $name — rc=$rc $(echo "$out" | tr '\n' ' ' | cut -c1-200)"; fi; }
sq "$(mk sqa $T/h-rel $V)" $T/a.sq;                               gr PASS "normal squashfs, release helper" $T/a.sq
sq "$(mk sqb $T/h-pt $V)" $T/b.sq;                                gr FAIL:"-tags prov_test" "normal squashfs, prov_test helper (no wbox stamp)" $T/b.sq
d=$(mk sqc $T/h-rel $V); mkdir -p $d/usr/sbin; cp $T/h-pt $d/usr/sbin/hidden; sq $d $T/c.sq
gr FAIL:"rootfs carries a test seam" "normal squashfs, a prov_test binary under another name (F3)" $T/c.sq
sq "$(mk sqd $T/h-pt $V.dirty.wbox-test test)" $T/d.sq;           gr FAIL:"carries BATMAN_WBOX=test" "--normal (CI) on a wbox image" $T/d.sq --normal
# an extraction that misses a file: unsquashfs on PATH that drops one regular file after extracting
mkdir -p $T/stubus; RUS=$FW/staging_dir/host/bin/unsquashfs4; command -v unsquashfs >/dev/null && RUS=$(command -v unsquashfs)
printf '%s\n' '#!/bin/bash' "\"$RUS\" \"\$@\"; r=\$?" 'd=""; prev=""; for a in "$@"; do [ "$prev" = -d ] && d=$a; prev=$a; done' '[ -n "$d" ] && f=$(find "$d" -type f | head -1) && [ -n "$f" ] && rm -f "$f"' 'exit $r' > $T/stubus/unsquashfs; chmod 755 $T/stubus/unsquashfs
out=$(PATH=$T/stubus:$PATH timeout 30 bash $GR $T/a.sq 2>&1); rc=$?
[ $rc != 0 ] && grep -q "extraction incomplete" <<< "$out" && { pass=$((pass+1)); echo "ok   gate-rootfs: an extraction that missed a file -> FAIL ($out)"; } || { bad=$((bad+1)); echo "BAD  gate-rootfs: incomplete extraction not caught — rc=$rc $out"; }
gr FAIL:"no squashfs" "missing squashfs" $T/none.sq
fi
# structural: every payload path calls gate-rootfs.sh before it packs / uploads
LAT=$FW/scripts/local-ab-tar.sh; FB=$FW/.github/workflows/fast-build.yml; BB=$FW/scripts/build-board.sh
g=$(grep -nE '^bash "\$TOP/scripts/gate-rootfs\.sh" "\$T/root\.squashfs"$' $LAT | head -1 | cut -d: -f1); p=$(grep -n '^sh "$PAYLOAD_SH"' $LAT | head -1 | cut -d: -f1)   # the whole line (r2 A-m1)
[ -n "$g" ] && [ -n "$p" ] && [ "$g" -lt "$p" ] && { pass=$((pass+1)); echo "ok   local-ab-tar gates the rootfs (line $g) before it packs (line $p)"; } || { bad=$((bad+1)); echo "BAD  local-ab-tar: gate line [$g] not before the pack line [$p]"; }
st=$(awk '/^      - name: /{n=$0} /gate-rootfs.sh root.squashfs --normal/{print n; exit}' $FB)
up=$(grep -n '^      - name: Upload build artifacts$' $FB | cut -d: -f1); gl=$(grep -nE '^          bash scripts/gate-rootfs\.sh root\.squashfs --normal$' $FB | head -1 | cut -d: -f1)
blk=$(awk -v s="$st" '$0==s{f=1;next} f && /^      - name: /{exit} f' $FB)
[ -n "$st" ] && [ -n "$gl" ] && [ "$gl" -lt "${up:-0}" ] && ! grep -q 'continue-on-error' <<< "$blk" && { pass=$((pass+1)); echo "ok   fast-build: gate step ($st) before the upload, without continue-on-error"; } || { bad=$((bad+1)); echo "BAD  fast-build gate step [$st] line [$gl] upload [$up] coe=[$(grep -c continue-on-error <<< "$blk")]"; }
e=$(grep -nE '^WR=\$\(mktemp -d\); bash scripts/gate-rootfs\.sh --extract "\$ROOTSQ" "\$WR/r" \|\| \{ rm -rf "\$WR"; exit 1; \}$' $BB | head -1 | cut -d: -f1); c=$(grep -n 'bash scripts/check-prov-test-gate.sh "$WR/r"' $BB | head -1 | cut -d: -f1)
[ -n "$e" ] && [ -n "$c" ] && [ "$e" -lt "$c" ] && ! grep -q 'unsquashfs4\?" -q -no-xattrs -f -d "$WR/r"' $BB && { pass=$((pass+1)); echo "ok   build-board step 7 extracts through gate-rootfs.sh --extract (line $e) before its gates (line $c)"; } || { bad=$((bad+1)); echo "BAD  build-board step 7: extract [$e] gate [$c] (or an own unsquashfs extraction is back)"; }
want FAIL:"not extracted"         "no rootfs"                            $T/missing
echo "RESULT gate self-test: $pass ok, $bad bad"; [ $bad = 0 ] && [ $pass -gt 0 ]
