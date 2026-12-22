#!/bin/sh
# Re-apply AN758x config symbols that a later `make defconfig` resets.
#
# CONFIG_BUSYBOX_DEFAULT_DEVMEM is a hidden symbol; `make defconfig` resets it
# to its default (n), and CONFIG_KERNEL_DEVMEM can be dropped by fragment
# merges. Both are required for luci-app-airoha-npu Frame Engine/PLL data via
# /dev/mem + busybox devmem. Run this after the final make defconfig.
set -eu

cfg="${1:-.config}"
[ -f "$cfg" ] || { echo "gwrt-an758x-postdefconfig: missing $cfg" >&2; exit 1; }

for sym in CONFIG_KERNEL_DEVMEM CONFIG_BUSYBOX_DEFAULT_DEVMEM; do
	if ! grep -q "^${sym}=y$" "$cfg"; then
		if grep -q "^# ${sym} is not set$" "$cfg"; then
			sed -i "s|^# ${sym} is not set$|${sym}=y|" "$cfg"
		else
			echo "${sym}=y" >>"$cfg"
		fi
	fi
	grep -q "^${sym}=y$" "$cfg" || { echo "gwrt-an758x-postdefconfig: missing ${sym}" >&2; exit 1; }
done

echo "gwrt-an758x-postdefconfig: CONFIG_KERNEL_DEVMEM / CONFIG_BUSYBOX_DEFAULT_DEVMEM=y"
