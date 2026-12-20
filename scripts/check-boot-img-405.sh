#!/bin/sh
# check-boot-img-405.sh — the boot.img FORMAT gate (Batman #405, design 405-signed-boot-design-v3.md §2.5 "CI gate").
# A format check, not a security boundary: anyone can sign with the development key (see sign-boot-img.sh).
#
#   check-boot-img-405.sh --img <boot.img> --sig <boot.sig> --pubkey <dev public key PEM> --layout <ab-layout>
#                         --kconfig <kernel .config> [--tree <dir>]
#   --tree (Batman #405 B group): the file list and the three files G3-G6 read come from <dir> instead of mtools:
#   <dir>/files.txt (exactly what `mdir -/ -b -i <boot.img> ::` prints) and <dir>/{cmdline-a.txt, cmdline-b.txt,
#   config.txt}. The signing computer extracts them with a memory-safe reader and runs no mtools; the rules are the
#   same code in both modes, only the source changes. G1 and G2 always read the image file itself.
#   SHA-256: sha256sum, else shasum -a 256, else openssl dgst -sha256 -r (the first one present).
#   rc 0 = the format holds; rc 1 = a rule is broken (the message names it); rc 2 = nothing to check (an input is
#   missing or unreadable) — never a pass.
#
# Rules (trace 405-trace.md G1-G7):
#   G1 boot.sig's first line is sha256(boot.img), its rsa2048 line verifies boot.img under --pubkey
#   G2 boot.img is exactly img_bytes (ab-layout) and at most the 180 MB ramdisk limit
#   G3 every file is on the allow-list: config.txt distroconfig.txt cmdline-a.txt cmdline-b.txt kernel8.img
#      start4*.elf fixup4*.dat bcm2711-*.dtb overlays/*.dtbo overlays/README, and the two licence texts the build puts
#      on the boot partition (COPYING.linux, LICENCE.broadcom: the bootloader never reads them; the Broadcom firmware
#      licence asks to be carried with the firmware — found on the first real build, 2026-12-13)
#   G4 kernel8.img start4.elf fixup4.dat bcm2711-rpi-4-b.dtb are there
#   G5 cmdline-a.txt / cmdline-b.txt are byte for byte "<cmdline_common> root=PARTUUID=<guid_x> batman_slot=<X>\n"
#   G6 config.txt has [boot_partition=<fw_a>] cmdline=cmdline-a.txt and [boot_partition=<fw_b>] cmdline=cmdline-b.txt,
#      each once, and no other cmdline= line anywhere
#   G7 the kernel config has CONFIG_PANIC_TIMEOUT=1
set -u
img=""; sig=""; pub=""; lay=""; kc=""; tree=""
while [ $# -gt 0 ]; do
	case "$1" in
	--img) img=${2:-} ;; --sig) sig=${2:-} ;; --pubkey) pub=${2:-} ;; --layout) lay=${2:-} ;; --kconfig) kc=${2:-} ;;
	--tree) tree=${2:-} ;;
	*) echo "check-boot-img: unknown argument $1" >&2; exit 2 ;;
	esac
	shift 2 2>/dev/null || { echo "check-boot-img: $1 needs a value" >&2; exit 2; }
done
for f in "$img" "$sig" "$pub" "$lay" "$kc"; do
	[ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || { echo "check-boot-img: nothing to check: missing input [$f]" >&2; exit 2; }
done
if [ -n "$tree" ]; then
	for f in files.txt cmdline-a.txt cmdline-b.txt config.txt; do
		[ -f "$tree/$f" ] && [ ! -L "$tree/$f" ] || { echo "check-boot-img: nothing to check: --tree has no regular $f" >&2; exit 2; }
	done
	tools="openssl"
else
	tools="openssl mdir mcopy"
fi
for t in $tools; do command -v $t >/dev/null || { echo "check-boot-img: tool $t missing" >&2; exit 2; }; done
hash256(){ # stdin -> lowercase hex SHA-256 (the first tool present)
	if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1
	elif command -v shasum >/dev/null; then shasum -a 256 | cut -d' ' -f1
	else openssl dgst -sha256 -r | cut -d' ' -f1; fi; }
export MTOOLS_SKIP_CHECK=1
fail(){ echo "check-boot-img: FAIL $*" >&2; exit 1; }
lv(){ v=$(sed -n "s/^$1=//p" "$lay" | head -n 1); [ -n "$v" ] || { echo "check-boot-img: ab-layout has no $1" >&2; exit 2; }; printf '%s' "$v"; }
GA=$(lv guid_a) || exit 2; GB=$(lv guid_b) || exit 2; FA=$(lv fw_a) || exit 2; FB=$(lv fw_b) || exit 2
IB=$(lv img_bytes) || exit 2; CC=$(lv cmdline_common) || exit 2
W=$(mktemp -d) || exit 2; trap 'rm -rf "$W"' EXIT

# ---- G2 size
n=$(wc -c < "$img" | tr -d ' ')
[ "$n" = "$IB" ] || fail "G2 boot.img is $n bytes, not img_bytes=$IB (48 MiB)"
[ "$n" -le 180000000 ] || fail "G2 boot.img is larger than the 180 MB ramdisk limit"

# ---- G1 signature (rpi-eeprom-digest layout)
h=$(hash256 < "$img")
case "$h" in *[!0-9a-f]*|'') echo "check-boot-img: nothing to check: no SHA-256 tool" >&2; exit 2 ;; esac
[ "$(sed -n 1p "$sig")" = "$h" ] || fail "G1 boot.sig's sha256 line is not sha256(boot.img) ($h)"
rs=$(sed -n 's/^rsa2048: \([0-9a-f]*\)$/\1/p' "$sig" | head -n 1)
[ ${#rs} = 512 ] || fail "G1 boot.sig has no rsa2048 signature line"
# hex -> bytes with POSIX tools only (dash's printf has octal escapes, not \x)
printf '%b' "$(printf '%s' "$rs" | awk '{ h = "0123456789abcdef"; for (i = 1; i < length($0); i += 2)
	printf "\\0%03o", (index(h, substr($0, i, 1)) - 1) * 16 + index(h, substr($0, i + 1, 1)) - 1 }')" > "$W/sig.bin"
[ "$(wc -c < "$W/sig.bin" | tr -d ' ')" = 256 ] || fail "G1 boot.sig's signature does not decode"
openssl dgst -sha256 -verify "$pub" -signature "$W/sig.bin" "$img" >/dev/null 2>&1 \
	|| fail "G1 the signature does not verify boot.img under the given public key"

# ---- the file list (G3, G4)
if [ -n "$tree" ]; then cp "$tree/files.txt" "$W/ls"
else mdir -i "$img" -/ -b :: > "$W/ls" 2>/dev/null || fail "G3 boot.img is not a readable FAT image"; fi
: > "$W/files"
while IFS= read -r p; do
	p=${p#::}; p=${p#/}
	case "$p" in ''|*/) continue ;; esac   # mdir -b ends a directory with "/": it is checked by its files
	printf '%s\n' "$p" >> "$W/files"
done < "$W/ls"
[ -s "$W/files" ] || fail "G3 boot.img holds no file"
while IFS= read -r p; do
	l=$(printf '%s' "$p" | tr 'A-Z' 'a-z')
	case "$l" in
	config.txt|distroconfig.txt|cmdline-a.txt|cmdline-b.txt|kernel8.img|copying.linux|licence.broadcom) ;;
	start4*.elf|fixup4*.dat|bcm2711-*.dtb) case "$l" in */*) fail "G3 $p is not allowed (not at the top)" ;; esac ;;
	overlays/*.dtbo|overlays/readme) case "${l#overlays/}" in */*) fail "G3 $p is not allowed (nested)" ;; esac ;;
	*) fail "G3 $p is not allowed in boot.img (allow-list)" ;;
	esac
done < "$W/files"
for f in kernel8.img start4.elf fixup4.dat bcm2711-rpi-4-b.dtb config.txt cmdline-a.txt cmdline-b.txt; do
	grep -qix "$f" "$W/files" || fail "G4 $f is missing from boot.img"
done
get(){ if [ -n "$tree" ]; then cp "$tree/$1" "$W/$2" || fail "cannot read $1 from the tree"
	else mcopy -n -i "$img" "::/$1" "$W/$2" 2>/dev/null || fail "cannot read $1 from boot.img"; fi; }

# ---- G5 the two cmdlines, byte for byte
get cmdline-a.txt ca; get cmdline-b.txt cb
printf '%s root=PARTUUID=%s batman_slot=A\n' "$CC" "$GA" > "$W/wa"; printf '%s root=PARTUUID=%s batman_slot=B\n' "$CC" "$GB" > "$W/wb"
cmp -s "$W/ca" "$W/wa" || fail "G5 cmdline-a.txt is not exactly the slot A cmdline [$(head -c 300 "$W/ca")]"
cmp -s "$W/cb" "$W/wb" || fail "G5 cmdline-b.txt is not exactly the slot B cmdline [$(head -c 300 "$W/cb")]"

# ---- G6 config.txt: the two sections, nothing else names a cmdline
get config.txt cfg
awk -v fa="$FA" -v fb="$FB" '
	{ sub(/\r$/, ""); l = $0; gsub(/^[ \t]+|[ \t]+$/, "", l) }
	l ~ /^\[/ { sec = l; next }
	l ~ /^cmdline[ \t]*=/ {
		v = l; sub(/^cmdline[ \t]*=[ \t]*/, "", v)
		if (sec == "[boot_partition=" fa "]" && v == "cmdline-a.txt") { a++; next }
		if (sec == "[boot_partition=" fb "]" && v == "cmdline-b.txt") { b++; next }
		printf "G6 config.txt line %d: cmdline=%s outside its section (%s)\n", NR, v, (sec == "" ? "no section" : sec); bad = 1
	}
	END {
		if (a != 1) { printf "G6 config.txt: [boot_partition=%s] cmdline=cmdline-a.txt appears %d times, want 1\n", fa, a; bad = 1 }
		if (b != 1) { printf "G6 config.txt: [boot_partition=%s] cmdline=cmdline-b.txt appears %d times, want 1\n", fb, b; bad = 1 }
		exit bad
	}' "$W/cfg" > "$W/g6" || fail "$(head -n 3 "$W/g6" | tr '\n' ' ')"

# ---- G7 panic restarts
grep -qx 'CONFIG_PANIC_TIMEOUT=1' "$kc" || fail "G7 the kernel config does not set CONFIG_PANIC_TIMEOUT=1"

echo "check-boot-img: ok ($n bytes, $(wc -l < "$W/files" | tr -d ' ') files, sha256 $h)"
exit 0
