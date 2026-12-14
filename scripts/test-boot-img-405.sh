#!/bin/bash
# test-boot-img-405.sh — scripts/boot-img-405.sh (Batman #405 §2.5: the producer path CI and local-ab-tar.sh share).
# Each case changes ONE input of a good run; NC: the same case against a copy of the script with that rule's line
# removed must pass (the rule is what refuses it).
set -u
FW=$(cd "$(dirname "$0")/.." && pwd); S=$FW/scripts/boot-img-405.sh
for t in mkfs.fat mcopy openssl sha256sum; do command -v $t >/dev/null || { echo "BAD  tool $t missing"; echo "BOOT-IMG-405 0 passed, 1 failed"; exit 1; }; done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; pass=0; bad=0
G=3276af79-0000-4000-8000-00000000000
COMMON="console=serial0 console=ttyUSB0,115200 console=tty1 rootfstype=squashfs,ext4 rootwait=20 panic=10"
printf 'guid_a=%s2\nguid_b=%s4\nfw_a=1\nfw_b=2\nimg_bytes=%s\ncmdline_common=%s\n' "$G" "$G" $((48*1048576)) "$COMMON" > "$T/ab-layout"
printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"
src(){ rm -rf "$T/s"; mkdir -p "$T/s/overlays"
	printf 'arm_64bit=1\n' > "$T/s/config.txt"; printf '[pi4]\ndtoverlay=ramoops\n' > "$T/s/distroconfig.txt"
	echo "$COMMON root=PARTUUID=x" > "$T/s/cmdline.txt"; echo x > "$T/s/partuuid.txt"
	for f in kernel8.img start4.elf fixup4.dat bcm2711-rpi-4-b.dtb overlays/README; do echo "$f" > "$T/s/$f"; done; }
feed(){ rm -rf "$T/feed"; mkdir -p "$T/feed/scripts"; cp "$FW/boot-dev-key/dev-boot-key.fpr" "$T/feed/scripts/dev-boot-key.fpr"; }
# a private copy of the tree's scripts + key, so a case can break one thing without touching the repo
tree(){ rm -rf "$T/fw"; mkdir -p "$T/fw/scripts"; cp -a "$FW/boot-dev-key" "$T/fw/"
	cp "$FW/scripts/boot-img-405.sh" "$FW/scripts/make-boot-img.sh" "$FW/scripts/check-boot-img-405.sh" "$FW/scripts/sign-boot-img.sh" "$T/fw/scripts/" 2>/dev/null; }
run(){ ( cd "$T" && env ${EPOCH-SOURCE_DATE_EPOCH=1765526400} bash "$T/fw/scripts/boot-img-405.sh" "$T/s" "$T/out" "$T/ab-layout" "$T/kconfig" "$T/feed" ) > "$T/o" 2>&1; }
# t <want rc 0|1> <name> <reason ERE or -> <setup snippet> [<line pattern removed for the NC>]
t(){ unset EPOCH; src; feed; tree; rm -rf "$T/out"; eval "$4"; run; local rc=$?
	if { [ "$1" = 0 ] && [ $rc = 0 ] && [ -s "$T/out/boot.img" ]; } || { [ "$1" = 1 ] && [ $rc != 0 ] && ! [ -e "$T/out/boot.img" ] && grep -Eqi -- "$3" "$T/o"; }; then :
	else bad=$((bad+1)); echo "BAD  $2 — rc $rc: $(tail -2 "$T/o" | tr '\n' '|')"; return; fi
	if [ -n "${5:-}" ]; then
		unset EPOCH; src; feed; tree; rm -rf "$T/out"; eval "$4"; sed -i "/$5/d" "$T/fw/scripts/boot-img-405.sh"; run
		if [ $? = 0 ]; then pass=$((pass+1)); echo "ok   $2 (nc: passes without the rule)"; else bad=$((bad+1)); echo "BAD  $2 — NC still refused: $(tail -1 "$T/o")"; fi
	else pass=$((pass+1)); echo "ok   $2"; fi; }
t 0 "a good boot dir -> boot.img + boot.sig, reproducible, gate ok" - :
t 1 "dev-boot-key.fpr is not the key's fingerprint" "fpr|fingerprint" 'echo 00 > "$T/fw/boot-dev-key/dev-boot-key.fpr"; cp "$T/fw/boot-dev-key/dev-boot-key.fpr" "$T/feed/scripts/dev-boot-key.fpr"' '\[ "\$got" = "\$want" \]'
t 1 "Batman's deny list names another key" "deny list" 'printf "%064d\n" 0 > "$T/feed/scripts/dev-boot-key.fpr"' '"\$deny" = "\$want"'
t 1 "SOURCE_DATE_EPOCH unset" "SOURCE_DATE_EPOCH" 'EPOCH=X=1'
t 1 "the kernel config is missing" "missing" 'rm "$T/kconfig"'
printf 'CONFIG_ARM64=y\nCONFIG_PANIC_TIMEOUT=1\n' > "$T/kconfig"
t 1 "a file off the allow-list in the boot files (gate G3)" "G3|allow" 'echo x > "$T/s/pieeprom.upd"' 'check-boot-img-405.sh" --img'
t 1 "a builder whose two runs differ (not reproducible)" "reproducible" 'mv "$T/fw/scripts/make-boot-img.sh" "$T/fw/scripts/mbi-real.sh"; printf "#!/bin/sh\nsh \"\$(dirname \"\$0\")/mbi-real.sh\" \"\$@\" || exit\nfor a; do o=\$a; done\ndate +%%N >> \"\$o/boot.sig\"\n" > "$T/fw/scripts/make-boot-img.sh"' 'not reproducible'
echo "BOOT-IMG-405 $pass passed, $bad failed"; [ $bad = 0 ] && [ $pass -gt 0 ]
