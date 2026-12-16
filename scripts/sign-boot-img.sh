#!/bin/sh
# sign-boot-img.sh <boot.img> <private key PEM> [<ts>] — Batman #405 (design 405-signed-boot-design-v3.md §2.5): the
# replaceable signing step of make-boot-img.sh. Writes boot.sig to stdout in rpi-eeprom-digest's layout:
#   <sha256 of boot.img>
#   ts: <ts>                      (default SOURCE_DATE_EPOCH, else 0: the same inputs give the same file)
#   rsa2048: <hex RSA-2048 PKCS#1 v1.5 SHA-256 signature over boot.img>
# The key is the public development key of this repo unless the caller passes another: this signature is not a
# reason to trust anything (no machine has its hash in OTP; Batman scripts/dev-boot-key.fpr lists it as never-trust).
set -eu
img=${1:?usage: sign-boot-img.sh <boot.img> <key.pem> [ts]}; key=${2:?usage}; ts=${3:-${SOURCE_DATE_EPOCH:-0}}
[ -f "$img" ] && [ -f "$key" ] || { echo "sign-boot-img: missing $img or $key" >&2; exit 2; }
case "$ts" in ''|*[!0-9]*) echo "sign-boot-img: ts must be decimal seconds" >&2; exit 2 ;; esac
bits=$(openssl rsa -in "$key" -noout -text 2>/dev/null | sed -n 's/^Private-Key: (\([0-9]*\) bit.*/\1/p')
[ "$bits" = 2048 ] || { echo "sign-boot-img: the key is not RSA-2048 (${bits:-unreadable})" >&2; exit 1; }
h=$(sha256sum < "$img" | cut -d' ' -f1)
s=$(openssl dgst -sha256 -sign "$key" "$img" | od -An -tx1 | tr -d ' \n')
[ ${#s} = 512 ] || { echo "sign-boot-img: openssl did not sign" >&2; exit 1; }
printf '%s\nts: %s\nrsa2048: %s\n' "$h" "$ts" "$s"
