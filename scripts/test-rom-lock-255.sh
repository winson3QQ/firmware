#!/bin/bash
# test-rom-lock-255.sh — #255 rom constants (Batman docs/design/255-state-layout.md §6.2 / §6.3 "常數（rom）"): the image
# itself is locked without converge. root's rom password field is "!" (rpcd treats an EMPTY hash as "no password set"
# and dropbear / login accept it), the first-boot system config asks for a console password (ttylogin=1), and
# login.sh gives a password-less root shell ONLY when ttylogin is explicitly 0 — an unreadable / missing setting asks
# for the password (with root "!" nobody gets in). Functional: login.sh runs with a stub uci and a stub login.
# Nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
BF=${BASEFILES:-$FW/package/base-files/files}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "BAD  $1: got [$2] want [$3]"; fi; }

ck "rom shadow: root's field is !" "$(awk -F: '$1=="root"{print $2}' "$BF/etc/shadow")" "!"
ck "rom shadow: exactly one root line" "$(grep -c '^root:' "$BF/etc/shadow")" "1"
# every line has the 9 shadow fields: an 8-field root line (63f9c9ff "root:!:0:...", one colon lost) is not a valid
# entry for musl getspnam -> pam_unix "user unknown" -> every PAM login of root fails (openmanetd: Batman #255 S7, 02)
ck "rom shadow: every line has 9 fields" "$(awk -F: 'NF!=9{print $1}' "$BF/etc/shadow" | tr '
' ' ')" ""
ck "config_generate: ttylogin='1'" "$(grep -c "set system.@system\[-1\].ttylogin='1'" "$BF/bin/config_generate")" "1"
ck "config_generate: no ttylogin='0'" "$(grep -c "ttylogin='0'" "$BF/bin/config_generate")" "0"

# login.sh with stubs: uci prints $UCIVAL (or fails when unset), /bin/login -> a stub that prints its arguments
mkdir -p "$T/bin"
sed "s#/bin/login#$T/bin/login#g" "$BF/usr/libexec/login.sh" > "$T/login.sh"
printf '#!/bin/sh\necho "LOGIN $*"\n' > "$T/bin/login"
printf '#!/bin/sh\n[ -n "${UCIVAL+x}" ] || exit 1\necho "$UCIVAL"\n' > "$T/bin/uci"
chmod +x "$T/bin/login" "$T/bin/uci"
run(){ env -i PATH="$T/bin:/usr/bin:/bin" ${1:+UCIVAL="$1"} sh "$T/login.sh" </dev/null 2>/dev/null; }
runset(){ env -i PATH="$T/bin:/usr/bin:/bin" UCIVAL="$1" sh "$T/login.sh" </dev/null 2>/dev/null; }
ck "login.sh, ttylogin=1 -> asks for the password" "$(runset 1)" "LOGIN "
ck "login.sh, ttylogin unreadable (uci fails) -> asks" "$(run '')" "LOGIN "
ck "login.sh, ttylogin empty -> asks" "$(runset '')" "LOGIN "
ck "login.sh, ttylogin=garbage -> asks" "$(runset yes)" "LOGIN "
ck "login.sh, ttylogin=0 (explicit) -> password-less root" "$(runset 0)" "LOGIN -f root"
echo "rom-lock-255 tests: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
