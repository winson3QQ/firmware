#!/bin/bash
# test-check-chip-backend.sh — self-test of scripts/check-chip-backend.sh (Batman #255, review of firmware #51: the
# --se / SEN check had no test). Fake rootfs trees: the helper is a file that does or does not contain the Go package
# path batman-prov/se608 (what the gate greps; a real chip helper carries it, a file helper does not). Every case must
# PASS, or FAIL for the listed reason (a FAIL for another reason is BAD: it would hide that the listed check is gone).
set -u
G=$(cd "$(dirname "$0")" && pwd)/check-chip-backend.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# mk <name> <chip|file> <stamp line or "">
mk(){ local d=$T/$1; mkdir -p $d/usr/bin $d/etc
	if [ "$2" = chip ]; then printf 'ELF\0go\0batman-prov/se608.(*Dev).Sign\0' > $d/usr/bin/batman-provhelper
	else printf 'ELF\0go\0batman-prov/keystore.Load\0' > $d/usr/bin/batman-provhelper; fi
	{ echo BATMAN_VERSION=2.0.2-wsl.21; [ -n "$3" ] && echo "$3"; } > $d/etc/batman-build
	echo $d; }
pass=0; bad=0
want(){ local exp=$1 name=$2; shift 2; out=$(timeout 10 bash "$G" "$@" 2>&1); rc=$?
	case "$exp" in
		PASS) [ $rc = 0 ] && ok=1 || ok=0 ;;
		FAIL:*) [ $rc != 0 ] && case "$out" in *"${exp#FAIL:}"*) ok=1 ;; *) ok=0 ;; esac || ok=0 ;;
	esac
	if [ $ok = 1 ]; then pass=$((pass+1)); echo "ok   $name — $out"; else bad=$((bad+1)); echo "BAD  want $exp: $name — rc=$rc $out"; fi; }
want PASS                                  "chip image, --se"                         $(mk c1 chip BATMAN_PROV_BACKEND=se) --se
want PASS                                  "file image, no --se"                      $(mk f1 file "")
want FAIL:"carries no chip backend"        "--se but a file helper (stale rootfs)"    $(mk c2 file BATMAN_PROV_BACKEND=se) --se
want FAIL:"--se was not given"             "chip helper without --se"                 $(mk f2 chip BATMAN_PROV_BACKEND=se)
want FAIL:"stamp []"                       "chip helper, --se, no stamp"              $(mk c3 chip "") --se
want FAIL:"stamp [BATMAN_PROV_BACKEND=file]" "chip helper, --se, wrong stamp"         $(mk c4 chip BATMAN_PROV_BACKEND=file) --se
want FAIL:"stamp [BATMAN_PROV_BACKEND=se]" "file helper, chip stamp"                  $(mk f3 file BATMAN_PROV_BACKEND=se)
d=$(mk f4 file ""); rm $d/usr/bin/batman-provhelper
want FAIL:"no regular /usr/bin/batman-provhelper" "no helper"                         $d
d=$(mk f5 file ""); rm $d/usr/bin/batman-provhelper; ln -s /bin/sh $d/usr/bin/batman-provhelper
want FAIL:"no regular /usr/bin/batman-provhelper" "helper is a symlink to a host file" $d
d=$(mk f6 file ""); rm $d/etc/batman-build
want FAIL:"no regular /etc/batman-build"   "no stamp file"                            $d
# stricter than the inline check it replaced (review): two stamp lines, one of them =se, used to pass
d=$(mk c5 chip BATMAN_PROV_BACKEND=se); echo BATMAN_PROV_BACKEND=file >> $d/etc/batman-build
want FAIL:"disagrees with the helper"      "chip helper, --se, two stamp lines"       $d --se
want FAIL:"unknown option"                 "an unknown option"                        $(mk f7 file "") --chip
want FAIL:"usage"                          "no rootfs"
if [ "$(id -u)" != 0 ]; then d=$(mk f8 file ""); chmod 000 $d/usr/bin/batman-provhelper
want FAIL:"cannot read"                    "unreadable helper"                        $d; else echo "skip unreadable case as root"; fi
echo "TEST-CHECK-CHIP-BACKEND $pass ok, $bad bad"
[ $bad = 0 ]
