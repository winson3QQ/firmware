#!/bin/bash
# boot-img-405.sh — Batman #405 §2.5: boot files of a built Pi 4 image -> boot.img + boot.sig, the one path CI
# (build-firmware.yml) and the local build (local-ab-tar.sh) both take.
#
#   SOURCE_DATE_EPOCH=<n> boot-img-405.sh <boot files dir> <out dir> <ab-layout> <kernel .config> [<Batman feed dir>]
#
# 1. boot-dev-key/dev-boot-key.fpr is the fingerprint of boot-dev-key/dev-boot-key.pem, and (with a feed dir that
#    has one) Batman's deny list scripts/dev-boot-key.fpr is the same value — the key and both lists never drift
# 2. scripts/make-boot-img.sh twice: boot.img and boot.sig byte-identical, or fail (§2.5 "可重現")
# 3. scripts/check-boot-img-405.sh on the result, with this build's kernel config
# rc 0: <out dir>/boot.img + boot.sig; anything else: a failed build.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
SRC=${1:?boot files dir}; OUT=${2:?out dir}; LAYOUT=${3:?ab-layout}; KCONF=${4:?kernel config}; FEED=${5:-}
KEY=$here/boot-dev-key/dev-boot-key.pem; PUB=$here/boot-dev-key/dev-boot-key.pub; FPR=$here/boot-dev-key/dev-boot-key.fpr
[ -n "${SOURCE_DATE_EPOCH:-}" ] || { echo "boot-img-405: SOURCE_DATE_EPOCH is not set" >&2; exit 1; }
for f in "$LAYOUT" "$KCONF" "$KEY" "$PUB" "$FPR"; do [ -f "$f" ] || { echo "boot-img-405: $f missing" >&2; exit 1; }; done
want=$(tr -d ' \n' < "$FPR")
got=$(openssl rsa -in "$KEY" -pubout -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)
[ "$got" = "$want" ] || { echo "boot-img-405: dev-boot-key.fpr ($want) is not the key's fingerprint ($got)" >&2; exit 1; }
pubf=$(openssl pkey -pubin -in "$PUB" -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1)
[ "$pubf" = "$got" ] || { echo "boot-img-405: dev-boot-key.pub is not the key's public half" >&2; exit 1; }
deny=""; [ -z "$FEED" ] || [ ! -f "$FEED/scripts/dev-boot-key.fpr" ] || deny=$(tr -d ' \n' < "$FEED/scripts/dev-boot-key.fpr")
[ -z "$deny" ] || [ "$deny" = "$want" ] || { echo "boot-img-405: Batman's deny list $FEED/scripts/dev-boot-key.fpr is not this dev key" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sh "$here/scripts/make-boot-img.sh" --src "$SRC" --layout "$LAYOUT" --key "$KEY" --out "$T/a"
sh "$here/scripts/make-boot-img.sh" --src "$SRC" --layout "$LAYOUT" --key "$KEY" --out "$T/b" > /dev/null
{ cmp -s "$T/a/boot.img" "$T/b/boot.img" && cmp -s "$T/a/boot.sig" "$T/b/boot.sig"; } || { echo "boot-img-405: two builds from the same inputs differ — boot.img is not reproducible" >&2; exit 1; }
sh "$here/scripts/check-boot-img-405.sh" --img "$T/a/boot.img" --sig "$T/a/boot.sig" --pubkey "$PUB" --layout "$LAYOUT" --kconfig "$KCONF"
mkdir -p "$OUT"; cp "$T/a/boot.img" "$T/a/boot.sig" "$OUT/"
echo "boot-img-405: $OUT/boot.img ($(wc -c < "$OUT/boot.img") B) reproducible, gate ok"
