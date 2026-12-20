#!/bin/bash
# test-check-boot-img-405.sh — the boot.img format gate (Batman #405, design docs/design/405-signed-boot-design-v3.md
# §2.5 "CI gate"; trace docs/design/405-trace.md rows G1-G8, B6, A16). Written BEFORE scripts/check-boot-img-405.sh
# and scripts/make-boot-img.sh exist: on main every case is expected to fail (no gate, no builder).
#
# Interfaces this test fixes (recorded in the trace, rows G1-G8):
#   check-boot-img-405.sh --img <boot.img> --sig <boot.sig> --pubkey <dev public key PEM> --layout <ab-layout>
#                         --kconfig <kernel .config>
#       rc 0 = format ok; rc 1 = a rule broken (the message names it); rc 2 = nothing to check (never a pass)
#   ab-layout: KEY=VALUE lines guid_a guid_b fw_a fw_b img_bytes cmdline_common (as tests/405/lib-card.sh in Batman,
#              plus cmdline_common, the one place the gate and the builder read the common kernel arguments from)
#   boot.sig: rpi-eeprom-digest's layout — "<sha256 of boot.img>\nts: <n>\nrsa2048: <hex PKCS#1 v1.5 SHA-256 sig>\n"
#   make-boot-img.sh --src <boot files dir> --layout <ab-layout> --key <private PEM> --out <dir>
#       -> <dir>/boot.img (exactly img_bytes), <dir>/boot.sig, and one stdout line "boot-key=<sha256 of the pubkey>";
#          same inputs and SOURCE_DATE_EPOCH twice -> byte-identical outputs (§2.5 "可重現")
# Each case changes ONE thing in an otherwise good image and must fail for that reason.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd); C=${CHECK:-$FW/scripts/check-boot-img-405.sh}; MK=${MAKE:-$FW/scripts/make-boot-img.sh}
for t in mkfs.fat mcopy mdel openssl sha256sum; do command -v $t >/dev/null || { echo "BAD  tool $t missing"; echo "BOOT-IMG-GATE 0 passed, 1 failed"; exit 1; }; done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; pass=0; bad=0
IMGB=$((48 * 1048576)); G=3276af79-0000-4000-8000-00000000000
COMMON="console=serial0 console=ttyUSB0,115200 console=tty1 rootfstype=squashfs,ext4 rootwait=20 panic=10"
printf 'guid_a=%s2\nguid_b=%s4\nfw_a=1\nfw_b=2\nimg_bytes=%s\ncmdline_common=%s\n' "$G" "$G" "$IMGB" "$COMMON" > "$T/ab-layout"
openssl genrsa -out "$T/dev.pem" 2048 2>/dev/null; openssl rsa -in "$T/dev.pem" -pubout -out "$T/dev.pub" 2>/dev/null
openssl genrsa -out "$T/other.pem" 2048 2>/dev/null
printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"

# the boot files make-boot-img.sh would put in (§2.1)
src(){ local d=$1; rm -rf "$d"; mkdir -p "$d/overlays"
	printf 'arm_64bit=1\n[boot_partition=1]\ncmdline=cmdline-a.txt\n[boot_partition=2]\ncmdline=cmdline-b.txt\n[all]\n' > "$d/config.txt"
	printf '[pi4]\ndtoverlay=ramoops\n' > "$d/distroconfig.txt"
	echo "$COMMON root=PARTUUID=${G}2 batman_slot=A" > "$d/cmdline-a.txt"
	echo "$COMMON root=PARTUUID=${G}4 batman_slot=B" > "$d/cmdline-b.txt"
	for f in kernel8.img start4.elf start4x.elf fixup4.dat fixup4x.dat bcm2711-rpi-4-b.dtb bcm2711-rpi-cm4.dtb overlays/disable-bt.dtbo overlays/README; do echo "$f" > "$d/$f"; done; }
# img <srcdir> <out> [bytes]: a FAT16 image of the dir
img(){ rm -f "$2"; mkfs.fat -C -F 16 -S 512 -s 4 "$2" $(( ${3:-$IMGB} / 1024 )) >/dev/null 2>&1 && MTOOLS_SKIP_CHECK=1 mcopy -s -i "$2" "$1"/* ::/; }
# sig <img> <key> [sha override] -> rpi-eeprom-digest layout
sig(){ local h; h=${3:-$(sha256sum < "$1" | cut -d' ' -f1)}
	printf '%s\nts: 1765526400\nrsa2048: %s\n' "$h" "$(openssl dgst -sha256 -sign "$2" "$1" | od -An -tx1 | tr -d ' \n')"; }
# GATE_MODE=tree (Batman #405 B group, row B-G1): the same cases through --tree, the tree built here with mtools the
# way the signing computer builds it with its own reader; every case must end the same as in the mtools mode
gate(){ local x=""
	if [ "${GATE_MODE:-}" = tree ]; then
		rm -rf "$T/tree"; mkdir "$T/tree"
		MTOOLS_SKIP_CHECK=1 mdir -/ -b -i "$T/b.img" :: > "$T/tree/files.txt" 2>/dev/null
		for f in cmdline-a.txt cmdline-b.txt config.txt; do
			MTOOLS_SKIP_CHECK=1 mtype -i "$T/b.img" "::/$f" > "$T/tree/$f" 2>/dev/null || rm -f "$T/tree/$f"; done
		x="--tree $T/tree"
	fi
	sh "$C" --img "$T/b.img" --sig "$T/b.sig" --pubkey "$T/dev.pub" --layout "$T/ab-layout" --kconfig "$T/kconfig" $x 2>&1; }
# t <want rc> <name> <reason ERE or -> <a shell snippet that breaks ONE thing in $T/s (sources) / $T/b.img / $T/b.sig or ->
t(){ src "$T/s"; local pre=- post=-
	case "$4" in src:*) pre=${4#src:} ;; img:*|sig:*|kc:*) post=$4 ;; esac
	[ "$pre" = - ] || ( cd "$T/s" && eval "$pre" )
	img "$T/s" "$T/b.img" "${SIZE:-$IMGB}" || { bad=$((bad+1)); echo "BAD  $2 — fixture image not built"; return; }
	sig "$T/b.img" "$T/dev.pem" > "$T/b.sig"; printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"
	case "$post" in img:*|sig:*|kc:*) eval "${post#*:}" ;; esac
	local out rc; out=$(gate); rc=$?
	if [ $rc = "$1" ] && { [ "$3" = - ] || grep -Eqi -- "$3" <<< "$out"; }; then pass=$((pass+1)); echo "ok   $2"
	else bad=$((bad+1)); echo "BAD  $2 — want rc $1 /$3/, got rc $rc: $(echo "$out" | tail -2 | tr '\n' '|')"; fi; }

t 0 "the good image passes" - -
GATEOK=0; [ "$pass" = 1 ] && GATEOK=1   # rc 2 below counts only from a gate that ran (a missing script is rc 2 too)
# ---- G1 the signature
t 1 "G1 one byte of boot.img changed after signing" "sig|signature|sha" 'img:printf X | dd of="$T/b.img" bs=1 seek=40000 conv=notrunc status=none'
t 1 "G1 boot.sig's sha256 line is not boot.img's" "sig|sha" 'sig:sig "$T/b.img" "$T/dev.pem" 0000000000000000000000000000000000000000000000000000000000000000 > "$T/b.sig"'
t 1 "G1 signed by another key" "sig|signature|key" 'sig:sig "$T/b.img" "$T/other.pem" > "$T/b.sig"'
# ---- G2 size
SIZE=$((47 * 1048576)) t 1 "G2 boot.img is 47 MiB, not 48" "48|size|bytes" -
# ---- G3 the allow-list (A16: nothing that could reprogram the bootloader or reselect the slot)
for f in cmdline.txt partuuid.txt pieeprom.upd pieeprom.sig recovery.bin autoboot.txt tryboot.txt notes.txt; do
	t 1 "G3 an extra file $f" "$f|not allowed|allow" "src:echo x > $f"
done
t 1 "G3 an extra file in overlays/ that is not .dtbo" "not allowed|allow" 'src:echo x > overlays/evil.sh'
t 0 "G3 the build's two licence texts (COPYING.linux, LICENCE.broadcom) are allowed" - 'src:echo gpl > COPYING.linux; echo bcm > LICENCE.broadcom'
t 1 "G3 a licence-like name that is not one of the two" "not allowed|allow" 'src:echo x > LICENCE.other'
# ---- G4 the four files that must be there (E10: without start4.elf the bootloader hangs)
for f in kernel8.img start4.elf fixup4.dat bcm2711-rpi-4-b.dtb; do t 1 "G4 $f missing" "$f" "src:rm $f"; done
# ---- G5 the two cmdlines, byte for byte
t 1 "G5 cmdline-a carries batman_bypass=1" "cmdline" 'src:sed -i "s/\$/ batman_bypass=1/" cmdline-a.txt'
t 1 "G5 cmdline-b carries init=/bin/sh" "cmdline" 'src:sed -i "s/\$/ init=\/bin\/sh/" cmdline-b.txt'
t 1 "G5 cmdline-a points at slot B's root" "cmdline" "src:sed -i 's/${G}2/${G}4/' cmdline-a.txt"
t 1 "G5 cmdline-b says batman_slot=A" "cmdline" 'src:sed -i "s/batman_slot=B/batman_slot=A/" cmdline-b.txt'
t 1 "G5 cmdline-a with a trailing space" "cmdline" 'src:sed -i "s/\$/ /" cmdline-a.txt'
# ---- G6 the two conditional sections match ab-layout (A4: without them the firmware's default cmdline is used, E8)
t 1 "G6 config.txt without [boot_partition=2]" "boot_partition|config" 'src:sed -i "/^\[boot_partition=2\]/,+1d" config.txt'
t 1 "G6 config.txt names partition 3 for slot B" "boot_partition|config" 'src:sed -i "s/^\[boot_partition=2\]/[boot_partition=3]/" config.txt'
t 1 "G6 config.txt has a plain cmdline= outside the sections" "cmdline|config" 'src:sed -i "1i cmdline=cmdline-a.txt" config.txt'
# ---- G7 panic restarts (the slot falls back by restarting)
t 1 "G7 kernel without CONFIG_PANIC_TIMEOUT=1" "PANIC_TIMEOUT" 'kc:printf "CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=0\n" > "$T/kconfig"'
# ---- nothing to check is never a pass
out=$(sh "$C" --img "$T/none" --sig "$T/b.sig" --pubkey "$T/dev.pub" --layout "$T/ab-layout" --kconfig "$T/kconfig" 2>&1)
[ $? = 2 ] && [ "$GATEOK" = 1 ] && { pass=$((pass+1)); echo "ok   a missing boot.img is rc 2"; } || { bad=$((bad+1)); echo "BAD  a missing boot.img: $(echo "$out" | tail -1)"; }

# ---- G8 make-boot-img.sh: reproducible, exactly img_bytes, verifies under its key, prints boot-key=
src "$T/s"; rm -f "$T/s/cmdline-a.txt" "$T/s/cmdline-b.txt"; echo "$COMMON root=PARTUUID=/dev/mmcblk0p2" > "$T/s/cmdline.txt"; echo x > "$T/s/partuuid.txt"
mk(){ SOURCE_DATE_EPOCH=1765526400 sh "$MK" --src "$T/s" --layout "$T/ab-layout" --key "$T/dev.pem" --out "$1" 2>&1; }
o1=$(mk "$T/o1"); r1=$?; sleep 1; o2=$(mk "$T/o2"); r2=$?
if [ $r1 = 0 ] && [ $r2 = 0 ] && cmp -s "$T/o1/boot.img" "$T/o2/boot.img" && cmp -s "$T/o1/boot.sig" "$T/o2/boot.sig"; then pass=$((pass+1)); echo "ok   G8 two builds a second apart are byte-identical"
else bad=$((bad+1)); echo "BAD  G8 two builds a second apart are byte-identical — rc $r1/$r2: $(echo "$o1" | tail -1)"; fi
kp=$(openssl rsa -in "$T/dev.pem" -pubout -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)
if grep -qx "boot-key=$kp" <<< "$o1"; then pass=$((pass+1)); echo "ok   G8 prints boot-key=<sha256 of the public key>"; else bad=$((bad+1)); echo "BAD  G8 boot-key line — got: $(echo "$o1" | grep boot-key || echo none)"; fi
printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"   # the G7 case above left PANIC_TIMEOUT=0 here
if [ -f "$T/o1/boot.img" ] && cp "$T/o1/boot.img" "$T/b.img" && cp "$T/o1/boot.sig" "$T/b.sig" && gate >/dev/null; then pass=$((pass+1)); echo "ok   G8 the builder's output passes the gate (cmdline.txt and partuuid.txt dropped, cmdlines written)"
else bad=$((bad+1)); echo "BAD  G8 the builder's output passes the gate: $(gate 2>&1 | tail -1)"; fi

# ---- B-G2 (Batman #405 B): SHA-256 without sha256sum — shasum -a 256, then openssl dgst -sha256 -r
src "$T/s"; img "$T/s" "$T/b.img" && sig "$T/b.img" "$T/dev.pem" > "$T/b.sig"
printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"
for drop in sha256sum "sha256sum shasum"; do
	fb="$T/fb-$(echo $drop | tr ' ' '-')"; mkdir -p "$fb"
	for t in sh dash bash sed head wc tr cut awk openssl mdir mcopy mtype cmp grep mktemp rm cp cat od dd shasum perl env; do
		case " $drop " in *" $t "*) continue ;; esac
		p=$(command -v $t) && ln -sf "$p" "$fb/$t"; done
	if [ "$drop" = sha256sum ] && [ ! -e "$fb/shasum" ]; then echo "SKIP B-G2 shasum not installed here"; continue; fi
	out=$(PATH="$fb" GATE_MODE= gate); rc=$?
	if [ $rc = 0 ]; then pass=$((pass+1)); echo "ok   B-G2 good image passes without: $drop"
	else bad=$((bad+1)); echo "BAD  B-G2 without $drop: rc $rc: $(echo "$out" | tail -1)"; fi
done
echo "BOOT-IMG-GATE $pass passed, $bad failed${GATE_MODE:+ (mode $GATE_MODE)}"
[ "$bad" = 0 ] && [ "$pass" -gt 0 ]
