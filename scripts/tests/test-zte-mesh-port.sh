#!/bin/sh
# 校验 zte-meshd / luci-app-zte-mesh 移植是否完整、默认是否安全（关闭）。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
MK="$ROOT/package/zte-meshd/Makefile"
LUCI_MK="$ROOT/package/luci-app-zte-mesh/Makefile"
CFG="$ROOT/package/zte-meshd/files/zte_mesh.config"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

for f in \
	"$MK" \
	"$LUCI_MK" \
	"$CFG" \
	"$ROOT/package/zte-meshd/files/zte-meshd.uc" \
	"$ROOT/package/zte-meshd/files/zte-meshd.init" \
	"$ROOT/package/zte-meshd/src/zte_mesh_transport.c" \
	"$ROOT/package/zte-meshd/src/zte_mesh_1905.c" \
	"$ROOT/package/zte-meshd/src/zte_mesh_crypto.c" \
	"$ROOT/package/zte-meshd/src/zte_mesh_lldp.c" \
	"$ROOT/package/zte-meshd/files/backends/mt76.uc" \
	"$ROOT/package/zte-meshd/files/backends/ath11k.uc" \
	"$ROOT/package/zte-meshd/files/backends/mac80211-generic.uc" \
	"$ROOT/package/luci-app-zte-mesh/root/usr/share/rpcd/ucode/luci.zte_mesh" \
	"$ROOT/package/luci-app-zte-mesh/root/usr/share/luci/menu.d/luci-app-zte-mesh.json" \
	"$ROOT/package/luci-app-zte-mesh/root/usr/share/rpcd/acl.d/luci-app-zte-mesh.json" \
	"$ROOT/package/zte-meshd/README.GWRT.md" \
	"$ROOT/package/luci-app-zte-mesh/README.GWRT.md" ; do
	[ -f "$f" ] || fail "missing $f"
done

# 默认必须关闭：不开启时不得改动 wireless/network
awk '/^config mesh .global./{g=1} g && /option enabled/{print; exit}' "$CFG" |
	grep -q "option enabled '0'" || fail "zte_mesh default is not disabled"

# 包声明
grep -q '^PKG_NAME:=zte-meshd$' "$MK" || fail "zte-meshd PKG_NAME"
grep -q "option ssid 'gwrt-mesh'" "$CFG" || fail "zte_mesh default SSID is not gwrt-mesh"
grep -q "option key 'A123b456c789mesh0'" "$CFG" || fail "zte_mesh default key missing"
grep -qF "option mesh_id 'gwrt-mesh'" "$CFG" || fail "zte_mesh hidden backhaul mesh_id does not follow main SSID"
[ -f "$ROOT/package/zte-meshd/files/96_zte-mesh-defaults" ] || fail "stock SSID/key migration is missing"
grep -q '96_zte-mesh-defaults' "$MK" || fail "migration script is not installed"
grep -qF "g.mesh_id != 'ZWRT-11S-BACKHAUL'" "$ROOT/package/zte-meshd/files/zte-meshd.uc" ||
	fail "zte-meshd does not fall back from legacy mesh_id to main SSID"
grep -qF "prev_mid == prev_ssid" "$ROOT/package/luci-app-zte-mesh/root/usr/share/rpcd/ucode/luci.zte_mesh" ||
	fail "save_quick does not keep default mesh_id in sync with main SSID"
grep -q '^PKG_NAME:=luci-app-zte-mesh$' "$LUCI_MK" || fail "luci PKG_NAME"
grep -q 'LUCI_DEPENDS:=.*+zte-meshd' "$LUCI_MK" || fail "luci app must depend on zte-meshd"
for dep in wifi-scripts iwinfo libubox libubus libblobmsg-json ucode ucode-mod-fs ucode-mod-ubus ucode-mod-uci ucode-mod-uloop; do
	grep -q "+$dep" "$MK" || fail "zte-meshd missing dependency $dep"
done

# 两套生成器都要装、且不得被后续 unset 掉
for gen in gwrt-mk-an7581-config.sh gwrt-mk-xingloo-ax3000-config.sh; do
	f="$ROOT/$gen"
	[ -f "$f" ] || fail "missing generator $gen"
	grep -q 'zte-meshd' "$f" || fail "$gen does not install zte-meshd"
	grep -q 'luci-app-zte-mesh' "$f" || fail "$gen does not install luci-app-zte-mesh"
	! grep -E 'unset_pkg[[:space:]]+(zte-meshd|luci-app-zte-mesh)' "$f" ||
		fail "$gen unsets the mesh package"
done

# LuCI 菜单必须挂在 network 下、默认不可用时也不报错
grep -q '"admin/network/zte-mesh"' "$ROOT/package/luci-app-zte-mesh/root/usr/share/luci/menu.d/luci-app-zte-mesh.json" ||
	fail "luci menu entry missing"

# JSON 合法性
for j in \
	"$ROOT/package/luci-app-zte-mesh/root/usr/share/luci/menu.d/luci-app-zte-mesh.json" \
	"$ROOT/package/luci-app-zte-mesh/root/usr/share/rpcd/acl.d/luci-app-zte-mesh.json" ; do
	python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$j" || fail "invalid JSON $j"
done

# ucode 语法（本机装了 ucode 才做，CI 上由编译后实机加载覆盖）
if command -v ucode >/dev/null 2>&1; then
	for u in "$ROOT"/package/zte-meshd/files/*.uc "$ROOT"/package/zte-meshd/files/backends/*.uc \
		"$ROOT"/package/zte-meshd/files/protocols/*.uc \
		"$ROOT"/package/luci-app-zte-mesh/root/usr/share/rpcd/ucode/luci.zte_mesh ; do
		ucode -c "$u" >/dev/null || fail "ucode syntax $u"
	done
fi

echo 'zte-mesh port checks: PASS'
