#!/bin/bash
# test-morse-defaults-255.sh — files/etc/uci-defaults/99_morse_radio_defaults (overrides the OpenMANET bsp-common
# copy; Batman #255 SL-2 docs/design/255-state-layout.md §6.1, trace §8 N42). The upstream script says "without
# overwriting existing settings" but always wrote channel=42 / country=US, after 96-batman-config-migrate restored
# the node's own channel from p5 — the cause chanfix worked around. Here channel and country are written only when
# unset; everything else as upstream. The real file with /lib/functions.sh pointed at a stub (config_load /
# config_foreach / config_get / board_name) and a uci stub that records. Nothing checked = FAIL.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd)
M=${MORSEDEF:-$FW/files/etc/uci-defaults/99_morse_radio_defaults}
[ -f "$M" ] || { echo "FAIL no $M (the override is missing: the upstream copy overwrites the channel)"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/lib" "$T/bin"
cat > "$T/lib/functions.sh" <<'EOF'
config_load(){ :; }
config_foreach(){ "$1" radio1; }
config_get(){ eval "$1=\${CFG_$2_$3:-}"; }
board_name(){ echo bcm2711,mm6108-spi; }
EOF
printf '#!/bin/sh\necho "uci $*" >> %s/calls\n' "$T" > "$T/bin/uci"; chmod +x "$T/bin/uci"
sed "s#/lib/functions.sh#$T/lib/functions.sh#" "$M" > "$T/m.sh"
pass=0; bad=0
ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   $1"; else bad=$((bad+1)); echo "BAD  $1: got [$2] want [$3]"; fi; }
run(){ rm -f "$T/calls"; (PATH="$T/bin:/usr/bin:/bin" sh -c ". '$T/m.sh'"); }
sets(){ grep -o "set wireless.radio1.$1=[^ ]*" "$T/calls" 2>/dev/null | tr '\n' ' '; }
export CFG_radio1_type=morse
CFG_radio1_channel=40 CFG_radio1_country=AU run
ck "channel kept when set (p5 / R value)" "$(sets channel)" ""
ck "country kept when set"                "$(sets country)" ""
ck "bcf still written"                    "$(sets bcf)" "set wireless.radio1.bcf=bcf_fgh100mhaamd.bin "
ck "committed"                            "$(grep -c '^uci commit wireless$' "$T/calls")" 1
CFG_radio1_channel='' CFG_radio1_country='' run
ck "channel default when unset"           "$(sets channel)" "set wireless.radio1.channel=42 "
ck "country default when unset"           "$(sets country)" "set wireless.radio1.country=US "
echo "morse-defaults-255 tests: $pass ok, $bad bad"
[ $bad = 0 ] && [ $pass -gt 0 ]
