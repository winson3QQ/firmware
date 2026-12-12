#!/bin/sh
# scripts/check-kernel-109.sh — Batman #109: the kernel options later work builds on are in the kernel,
# and the ones that would change today's behaviour are not.
#
#   check-kernel-109.sh <board>          the BUILT kernel (.config in build_dir)
#   check-kernel-109.sh --config <file>  one kernel .config (the test's fixtures)
#
# Must be =y (built in: there is no initramfs, a verity root is set up from the command line):
#   MD BLK_DEV_DM DM_VERITY DM_INIT DM_CRYPT          dm-verity root (#405, #41), LUKS data (#111)
#   DETECT_HUNG_TASK SOFTLOCKUP_DETECTOR             a trace when the kernel or a task is stuck
#   CGROUP_DEVICE                                    device rules for payload containers (#98, #153)
#   SECURITY SECURITY_APPARMOR                       AppArmor compiled in (#98)
# Must NOT be =y:
#   BOOTPARAM_HUNG_TASK_PANIC BOOTPARAM_SOFTLOCKUP_PANIC   the detectors only report (see boards/common_extras/security_diffconfig)
# CONFIG_LSM must not name apparmor: compiled in, not active.
# Exit 0 = ok, 1 = a check failed, 2 = cannot check (nothing to look at never passes).
set -u
YES="MD BLK_DEV_DM DM_VERITY DM_INIT DM_CRYPT DETECT_HUNG_TASK SOFTLOCKUP_DETECTOR CGROUP_DEVICE SECURITY SECURITY_APPARMOR"
NO="BOOTPARAM_HUNG_TASK_PANIC BOOTPARAM_SOFTLOCKUP_PANIC"
check(){ # <.config> <label>
	[ -s "$1" ] || { echo "check-kernel-109: no kernel config at $1" >&2; return 2; }
	grep -q '^CONFIG_ARM64=y\|^CONFIG_64BIT=y' "$1" || { echo "check-kernel-109: $1 does not look like this kernel's .config" >&2; return 2; }
	bad=0
	for s in $YES; do
		if grep -qx "CONFIG_$s=y" "$1"; then echo "ok   $2: $s=y"; else echo "FAIL $2: CONFIG_$s is not =y"; bad=1; fi
	done
	for s in $NO; do
		if grep -qx "CONFIG_$s=y" "$1"; then echo "FAIL $2: CONFIG_$s=y (the detectors must only report)"; bad=1; else echo "ok   $2: $s off"; fi
	done
	lsm=$(sed -n 's/^CONFIG_LSM="\(.*\)"$/\1/p' "$1")
	[ -n "$lsm" ] || { echo "FAIL $2: no CONFIG_LSM line"; bad=1; }
	case ",$lsm," in *,apparmor,*) echo "FAIL $2: CONFIG_LSM names apparmor ($lsm): it would be active"; bad=1 ;; *) [ -z "$lsm" ] || echo "ok   $2: apparmor not in CONFIG_LSM ($lsm)" ;; esac
	return $bad
}
case "${1:-}" in
--config) check "${2:?usage: --config <file>}" "${2##*/}"; exit $? ;;
ekh-bcm2711) ;;
ekh-bcm2710) echo "check-kernel-109: ${1} is off the support list — not checked"; exit 0 ;;
*) echo "usage: check-kernel-109.sh <board> | --config <file>" >&2; exit 2 ;;
esac
K=$(ls -d build_dir/target-aarch64_cortex-a72_musl/linux-bcm27xx_bcm2711/linux-6.* 2>/dev/null | head -1)
[ -n "$K" ] || { echo "check-kernel-109: no built kernel for $1 (looked in build_dir)" >&2; exit 2; }
check "$K/.config" "$1"
