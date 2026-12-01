#!/bin/bash
# test-acl-wireless-255.sh [<rootfs dir>] — no rpcd ACL group may write the wireless uci config on a Batman #255 image
# (Batman docs/design/255-state-layout.md §6.1, r10 §3; trace §8 N41): at runtime nothing writes the wireless; LuCI's
# pages that saved it (luci-mod-network, luci-mod-home, luci-app-camera) lose that write (read stays). Root's own
# login ACL ("*") is root (S-A) and is not an rpcd acl.d group. Default: this tree's files/ overlay; CI: the built
# rootfs (witness-root), where every acl.d file is checked. Negative control: the upstream copies (still granting the
# write) must fail the same judge. Zero files checked = FAIL.
set -u
TREE=$(cd "$(dirname "$0")/.." && pwd); ROOT=${1:-$TREE/files}
D=$ROOT/usr/share/rpcd/acl.d
[ -d "$D" ] || { echo "FAIL no $D"; exit 1; }
judge(){ # <dir> -> prints offending "file group" lines; rc 0 = clean; rc 2 = nothing to check
	python3 -I - "$1" <<'PY'
import json, glob, os, sys
d = sys.argv[1]; files = sorted(glob.glob(d + '/*.json')); bad = 0
if not files:
    sys.exit(2)
for f in files:
    try:
        acl = json.load(open(f))
    except Exception as e:
        print('UNPARSABLE', os.path.basename(f), e); bad += 1; continue
    for grp, v in acl.items():
        u = ((v or {}).get('write') or {}).get('uci') or []
        if 'wireless' in u or '*' in u:
            print(os.path.basename(f), grp, u); bad += 1
        # the morse driver switch runs a migration that rewrites the wireless: no group may call it
        for side in ('read', 'write'):
            ub = ((v or {}).get(side) or {}).get('ubus') or {}
            if 'switch_wifi_driver' in ub or '*' in ub:
                print(os.path.basename(f), grp, side, 'ubus', sorted(ub)); bad += 1
sys.exit(1 if bad else 0)
PY
}
n=0; f=0
out=$(judge "$D"); rc=$?
case $rc in
0) n=$((n + 1)); echo "ok   no acl.d group writes wireless under $D" ;;
2) echo "FAIL no acl.d files under $D"; exit 1 ;;
*) n=$((n + 1)); f=$((f + 1)); echo "FAIL acl.d groups writing wireless:"; echo "$out" | sed 's/^/     /' ;;
esac
# the three overrides must exist in the source overlay (a missing one would silently ship the upstream ACL)
if [ "$ROOT" = "$TREE/files" ]; then
	for j in luci-mod-network.json luci-mod-home.json luci-app-camera.json; do
		n=$((n + 1)); if [ -f "$D/$j" ]; then echo "ok   override $j present"; else echo "FAIL override $j missing"; f=$((f + 1)); fi
	done
fi
# negative control: an upstream copy granting the write fails the judge
NC=$(mktemp -d); trap 'rm -rf "$NC"' EXIT
printf '{"luci-mod-network-config":{"write":{"uci":["network","wireless"]}}}\n' > "$NC/x.json"
n=$((n + 1)); if judge "$NC" >/dev/null; then echo "FAIL negative control: an ACL writing wireless passed"; f=$((f + 1)); else echo "ok   negative control: an ACL writing wireless is caught"; fi
rm -f "$NC/x.json"; printf '{"g":{"write":{"ubus":{"switch_wifi_driver":["switch"]}}}}\n' > "$NC/y.json"
n=$((n + 1)); if judge "$NC" >/dev/null; then echo "FAIL negative control: an ACL granting switch_wifi_driver passed"; f=$((f + 1)); else echo "ok   negative control: an ACL granting switch_wifi_driver is caught"; fi
echo "TEST-ACL-WIRELESS root=$ROOT cases=$n fails=$f"; [ "$n" -gt 0 ] && [ "$f" = 0 ]
