#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
CONFIG="$ROOT/gwrt-mk-an7581-config.sh"
IMAGE="$ROOT/target/linux/airoha/image/an7581.mk"

grep -q 'luci-app-harbor-file' "$CONFIG"
grep -q 'luci-app-ttyd' "$CONFIG"
grep -q 'ttyd' "$CONFIG"
! grep -Eq 'unset_pkg[[:space:]]+(luci-app-ttyd|ttyd)([[:space:]]|$)' "$CONFIG"

grep -q 'kmod-h3c-fmcs h3c-fmcs-firmware openwrt-fttr luci-app-fttr' "$IMAGE"
grep -q 'luci-i18n-fttr-zh-cn' "$IMAGE"
grep -q 'luci-i18n-fttr-zh-cn' "$ROOT/scripts/gwrt-validate-build-config.py"
grep -q 'option ssid' "$ROOT/package/zte-meshd/files/zte_mesh.config"
grep -q 'kmod-phy-airoha-en8811h' "$IMAGE"
grep -q 'kmod-libphy kmod-h3c-fmcs' "$IMAGE"
grep -q 'h3c_hm2004-du' "$IMAGE"

WORKFLOW="$ROOT/.github/workflows/gwrt-an758x-build.yml"
MODELS=$(sed -n "s/.*default: '\([^']*\)'.*/\1/p" "$WORKFLOW")
COUNT=$(printf '%s\n' "$MODELS" | tr ' ' '\n' | grep -c .)
[ "$COUNT" -eq 15 ]

# 旧 wifiroam 无线漫游已被 ZWRT EasyMesh 取代
if sed -n '/GWRT 设备默认值与 agent/,/done/p' "$CONFIG" | grep -Eq 'gwrt-mesh-(apmode|led)'; then
	echo 'legacy gwrt mesh packages are still installed by the an7581 generator' >&2
	exit 1
fi

for model in $MODELS; do
	DEVICE_DTS=$(awk -v target="define Device/$model" '
		$0 == target { in_device = 1; next }
		in_device && /^endef$/ { exit }
		in_device && /DEVICE_DTS[[:space:]]*:?=/ { sub(/^.*DEVICE_DTS[[:space:]]*:?=[[:space:]]*/, ""); print; exit }
	' "$IMAGE")
	if [ -z "$DEVICE_DTS" ]; then
		case "$model" in
			fiberhome_hg5585f-*) DEVICE_DTS="an7581-fiberhome-hg5585f-${model#fiberhome_hg5585f-}" ;;
			*) echo "missing DEVICE_DTS for $model" >&2; exit 1 ;;
		esac
	fi
	[ -n "$DEVICE_DTS" ] || { echo "missing DEVICE_DTS for $model" >&2; exit 1; }
	[ -f "$ROOT/target/linux/airoha/dts/$DEVICE_DTS.dts" ] || {
		echo "missing DTS $DEVICE_DTS for $model" >&2
		exit 1
	}
done

echo 'AN7581 package profile checks: PASS'
