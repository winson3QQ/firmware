#!/bin/bash
# test-check-kernel-109.sh — scripts/check-kernel-109.sh on kernel .config fixtures (Batman #109). The good
# config passes; each single change fails for its own reason; nothing to look at is rc 2, never a pass.
set -u
FW=$(cd "$(dirname "$0")/.." && pwd); C=${CHECK:-$FW/scripts/check-kernel-109.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; pass=0; bad=0
good(){ cat <<'G'
CONFIG_ARM64=y
CONFIG_MD=y
CONFIG_BLK_DEV_DM=y
CONFIG_DM_VERITY=y
CONFIG_DM_INIT=y
CONFIG_DM_CRYPT=y
CONFIG_DETECT_HUNG_TASK=y
# CONFIG_BOOTPARAM_HUNG_TASK_PANIC is not set
CONFIG_SOFTLOCKUP_DETECTOR=y
# CONFIG_BOOTPARAM_SOFTLOCKUP_PANIC is not set
CONFIG_CGROUP_DEVICE=y
CONFIG_SECURITY=y
CONFIG_SECURITY_APPARMOR=y
CONFIG_LSM="lockdown,yama,loadpin,safesetid,integrity"
G
}
t(){ # <want rc> <name> <reason or -> <sed expression or ->
	local f=$T/c; good > "$f"; [ "$4" = - ] || sed -i "$4" "$f"
	local out rc; out=$(sh "$C" --config "$f" 2>&1); rc=$?
	if [ $rc = "$1" ] && { [ "$3" = - ] || grep -q "$3" <<< "$out"; }; then pass=$((pass+1)); echo "ok   $2"
	else bad=$((bad+1)); echo "BAD  $2 — want rc $1 '$3', got rc $rc: $out"; fi
}
t 0 "the good config passes" - -
for s in MD BLK_DEV_DM DM_VERITY DM_INIT DM_CRYPT DETECT_HUNG_TASK SOFTLOCKUP_DETECTOR CGROUP_DEVICE SECURITY SECURITY_APPARMOR; do
	t 1 "$s not set fails" "CONFIG_$s is not =y" "s/^CONFIG_$s=y\$/# CONFIG_$s is not set/"
done
t 1 "DM_VERITY as a module fails (it must be built in)" "CONFIG_DM_VERITY is not =y" 's/^CONFIG_DM_VERITY=y$/CONFIG_DM_VERITY=m/'
t 1 "a hung-task panic fails" "BOOTPARAM_HUNG_TASK_PANIC=y" 's/^# CONFIG_BOOTPARAM_HUNG_TASK_PANIC is not set$/CONFIG_BOOTPARAM_HUNG_TASK_PANIC=y/'
t 1 "a soft-lockup panic fails" "BOOTPARAM_SOFTLOCKUP_PANIC=y" 's/^# CONFIG_BOOTPARAM_SOFTLOCKUP_PANIC is not set$/CONFIG_BOOTPARAM_SOFTLOCKUP_PANIC=y/'
t 1 "apparmor in CONFIG_LSM fails (it would be active)" "CONFIG_LSM names apparmor" 's/integrity"$/integrity,apparmor"/'
t 1 "no CONFIG_LSM line fails" "no CONFIG_LSM line" '/^CONFIG_LSM=/d'
t 2 "another architecture's config cannot be checked" "does not look like" '/^CONFIG_ARM64=y$/d'
out=$(sh "$C" --config "$T/none" 2>&1); [ $? = 2 ] && { pass=$((pass+1)); echo "ok   a missing file is rc 2"; } || { bad=$((bad+1)); echo "BAD  a missing file: $out"; }
: > "$T/empty"; out=$(sh "$C" --config "$T/empty" 2>&1); [ $? = 2 ] && { pass=$((pass+1)); echo "ok   an empty file is rc 2"; } || { bad=$((bad+1)); echo "BAD  an empty file: $out"; }
out=$(cd "$T" && sh "$C" ekh-bcm2711 2>&1); [ $? = 2 ] && { pass=$((pass+1)); echo "ok   no build tree is rc 2"; } || { bad=$((bad+1)); echo "BAD  no build tree: $out"; }
# the source carries what the check asks for (a rename on one side shows here, before a 2 h build)
for s in SOFTLOCKUP_DETECTOR DETECT_HUNG_TASK CGROUP_DEVICE SECURITY; do
	grep -qx "CONFIG_KERNEL_$s=y" "$FW/boards/common_extras/security_diffconfig" && { pass=$((pass+1)); echo "ok   diffconfig has KERNEL_$s"; } || { bad=$((bad+1)); echo "BAD  common_extras/security_diffconfig lacks CONFIG_KERNEL_$s=y"; }
done
for s in MD BLK_DEV_DM DM_VERITY DM_INIT DM_CRYPT SECURITY_APPARMOR; do
	grep -qx "CONFIG_$s=y" "$FW/target/linux/bcm27xx/bcm2711/config-6.6" && { pass=$((pass+1)); echo "ok   target config has $s"; } || { bad=$((bad+1)); echo "BAD  bcm2711 config-6.6 lacks CONFIG_$s=y"; }
done
# openmanet_setup.sh refuses a board diffconfig that is not a symlink into common_extras ("is not a symlink; aborting")
m=$(git -C "$FW" ls-files -s boards/ekh-bcm2711/security_diffconfig 2>/dev/null | cut -c1-6)
[ "$m" = 120000 ] && { pass=$((pass+1)); echo "ok   the board's security_diffconfig is a symlink in git"; } || { bad=$((bad+1)); echo "BAD  boards/ekh-bcm2711/security_diffconfig is mode '$m' in git, want 120000 (a symlink)"; }
echo "check-kernel-109: $pass ok, $bad bad"
[ "$bad" = 0 ] && [ "$pass" -ge 30 ] || { echo FAIL; exit 1; }
echo PASS
