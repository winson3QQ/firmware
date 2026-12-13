#!/bin/sh
# make-boot-img.sh — the ONE producer of boot.img (Batman #405, design 405-signed-boot-design-v3.md §2.1, §2.5).
#
#   make-boot-img.sh --src <boot partition files> --layout <ab-layout> --key <private PEM> --out <dir>
#   -> <dir>/boot.img (exactly img_bytes), <dir>/boot.sig (sign-boot-img.sh), and one stdout line
#      "boot-key=<sha256 of the public key, DER>" (for people; release-sign.sh computes the key itself)
#
# What it does to the OpenWrt boot files: drops cmdline.txt and partuuid.txt; removes any cmdline= line and any
# [boot_partition=N] header from config.txt, then appends the two conditional sections of ab-layout and [all];
# writes cmdline-a.txt / cmdline-b.txt from ab-layout. The FAT16 image is reproducible: fixed volume id and label
# (mkfs.fat --invariant), files copied one by one in sorted order, every timestamp SOURCE_DATE_EPOCH (required).
# The callers are CI (build-firmware.yml) and build-board.sh; everything else copies its output.
set -eu
src=""; lay=""; key=""; out=""
while [ $# -gt 0 ]; do
	case "$1" in
	--src) src=${2:-} ;; --layout) lay=${2:-} ;; --key) key=${2:-} ;; --out) out=${2:-} ;;
	*) echo "make-boot-img: unknown argument $1" >&2; exit 2 ;;
	esac
	shift 2 2>/dev/null || { echo "make-boot-img: $1 needs a value" >&2; exit 2; }
done
[ -d "$src" ] && [ -f "$lay" ] && [ -f "$key" ] && [ -n "$out" ] || { echo "usage: make-boot-img.sh --src <dir> --layout <ab-layout> --key <pem> --out <dir>" >&2; exit 2; }
: "${SOURCE_DATE_EPOCH:?make-boot-img: SOURCE_DATE_EPOCH must be set (firmware version.date)}"
case "$SOURCE_DATE_EPOCH" in *[!0-9]*) echo "make-boot-img: SOURCE_DATE_EPOCH must be decimal" >&2; exit 2 ;; esac
for t in mkfs.fat mcopy mmd openssl sha256sum; do command -v $t >/dev/null || { echo "make-boot-img: tool $t missing" >&2; exit 2; }; done
HERE=$(cd "$(dirname "$0")" && pwd)
lv(){ v=$(sed -n "s/^$1=//p" "$lay" | head -n 1); [ -n "$v" ] || { echo "make-boot-img: ab-layout has no $1" >&2; exit 2; }; printf '%s' "$v"; }
GA=$(lv guid_a); GB=$(lv guid_b); FA=$(lv fw_a); FB=$(lv fw_b); IB=$(lv img_bytes); CC=$(lv cmdline_common)
case "$IB" in *[!0-9]*) echo "make-boot-img: img_bytes is not a number" >&2; exit 2 ;; esac
[ $((IB % 1024)) = 0 ] || { echo "make-boot-img: img_bytes is not a multiple of 1 KiB" >&2; exit 2; }

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp -R "$src" "$W/s"
rm -f "$W/s/cmdline.txt" "$W/s/partuuid.txt"
[ -f "$W/s/config.txt" ] || { echo "make-boot-img: the source has no config.txt" >&2; exit 1; }
grep -Ev '^[[:space:]]*(cmdline[[:space:]]*=|\[boot_partition=[0-9]+\][[:space:]]*$)' "$W/s/config.txt" > "$W/cfg" || true
printf '[boot_partition=%s]\ncmdline=cmdline-a.txt\n[boot_partition=%s]\ncmdline=cmdline-b.txt\n[all]\n' "$FA" "$FB" >> "$W/cfg"
mv "$W/cfg" "$W/s/config.txt"
printf '%s root=PARTUUID=%s batman_slot=A\n' "$CC" "$GA" > "$W/s/cmdline-a.txt"
printf '%s root=PARTUUID=%s batman_slot=B\n' "$CC" "$GB" > "$W/s/cmdline-b.txt"

# the image: invariant FAT16, directories first, then files, each list sorted (C locale), fixed times
export MTOOLS_SKIP_CHECK=1 LC_ALL=C TZ=UTC
mkdir -p "$out"; rm -f "$out/boot.img" "$out/boot.sig"
mkfs.fat --invariant -C -F 16 -S 512 -s 4 -n BOOTIMG "$out/boot.img" $((IB / 1024)) >/dev/null
find "$W/s" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
(cd "$W/s" && find . -mindepth 1 -type d | sed 's|^\./||' | sort) | while IFS= read -r d; do
	mmd -i "$out/boot.img" "::/$d"
done
(cd "$W/s" && find . -type f | sed 's|^\./||' | sort) | while IFS= read -r f; do
	mcopy -m -i "$out/boot.img" "$W/s/$f" "::/$f"
done
[ "$(wc -c < "$out/boot.img" | tr -d ' ')" = "$IB" ] || { echo "make-boot-img: boot.img is not $IB bytes" >&2; exit 1; }
sh "$HERE/sign-boot-img.sh" "$out/boot.img" "$key" "$SOURCE_DATE_EPOCH" > "$out/boot.sig"
echo "boot-key=$(openssl rsa -in "$key" -pubout -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)"
