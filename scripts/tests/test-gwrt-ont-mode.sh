#!/bin/sh
# GWRT 回归：AN758x ONT 上联模式切换插件（gwrt-luci-app-ont-mode）
#
# 覆盖：
#  - ont-mode-apply 主机沙盒行为测试（mock uci / mock pon-wan init / mock sysfs）：
#      1) PON 模式首启：不改网络，快照 stock WAN 绑定，不碰 pon-wan 服务
#      2) pon→router(lan1)：wan 绑 lan1、lan1 移出 br-lan、pon-wan 服务被禁用
#      3) router 模式重复 boot 幂等，不反复 enable/disable pon-wan
#      4) router 模式下 pon-wan-apply 自我保护（不再抢写 WAN）
#      5) router→pon：恢复 stock WAN 绑定、lan1 回桥、pon-wan 恢复
#      6) 无 wan 接口的桥模式 ONT（quantum q1000k 类）：router 模式创建 wan，
#         pon 模式删除
#      7) 非法 WAN 口：报错退出且不改动网络
#      8) WAN 口 = lan2：桥变为 lan1 lan3 lan4，切回后还原
#  - 静态检查：JSON / 配置 / Makefile / po / 生成器与种子 config 接线
#  - pon-wan-apply 带 ont-mode 路由器模式守卫

set -eu

top=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
fail() { echo "FAIL: $1" >&2; exit 1; }

APP="$top/package/gwrt-luci-app-ont-mode/luci-app-ont-mode"
APPLY_SRC="$APP/root/usr/libexec/ont-mode-apply"
INIT_SRC="$APP/root/etc/init.d/ont-mode"
VIEW_SRC="$APP/htdocs/luci-static/resources/view/ontmode/mode.js"
MENU="$APP/root/usr/share/luci/menu.d/luci-app-ont-mode.json"
ACL="$APP/root/usr/share/rpcd/acl.d/luci-app-ont-mode.json"
CFG_SRC="$APP/root/etc/config/ont_mode"
MKCFG="$top/gwrt-mk-an7581-config.sh"
SEED="$top/configs/config.an7581-261022-01"
PONWAN_APPLY="$top/package/gwrt-luci-app-pon-wan/luci-app-pon-wan/root/usr/libexec/pon-wan-apply"

for f in "$APPLY_SRC" "$INIT_SRC" "$VIEW_SRC" "$MENU" "$ACL" "$CFG_SRC" \
	"$MKCFG" "$SEED" "$PONWAN_APPLY"; do
	[ -f "$f" ] || fail "missing $f"
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

mkdir -p "$tmp/bin" "$tmp/state" "$tmp/sys/net" "$tmp/ponwan"

# ---------------------------------------------------------------- mock 依赖
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/logger"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/ubus"
chmod +x "$tmp/bin/logger" "$tmp/bin/ubus"

# 最小 uci mock：状态放在 $UCI_STATE_DIR/<config>，
# 行格式： <section>=<type> | <section>.<key>=<value> | <section>.<key>+=<item>
cat > "$tmp/bin/uci" <<'MOCKEOF'
#!/bin/sh
SD="${UCI_STATE_DIR:?}"
q=""
[ "$1" = "-q" ] && { q=1; shift; }
cmd="$1"; shift
arg="${1:-}"; shift

die() { [ -n "$q" ] || echo "uci: $*" >&2; exit 1; }

[ -n "$arg" ] || die "missing argument"

# uci packs config name and key into one argument (network.wan.device);
# the state files store the key without the config prefix.
cfg="${arg%%.*}"
key="$arg"

case "$cmd" in
show) key="";;
add) cfg="$arg"; key="";;
get|delete) key="${key#$cfg.}";;
set|add_list|del_list)
	val="${key#*=}"
	key="${key%%=*}"
	key="${key#$cfg.}"
	;;
esac

sf="$SD/$cfg"

case "$cmd" in
get)
	[ -f "$sf" ] || die "entry not found"
	awk -v key="$key" '
		index($0, key) == 1 {
			c = substr($0, length(key) + 1, 1)
			if (c == "=") { exact = substr($0, length(key) + 2); found = 1 }
			else if (c == "+") { items[++n] = substr($0, length(key) + 3) }
		}
		END {
			if (found) { print exact; exit 0 }
			if (n) { out = items[1]; for (i = 2; i <= n; i++) out = out " " items[i]; print out; exit 0 }
			exit 1
		}' "$sf" || die "entry not found"
	;;
set)
	case "$key" in
	*.*) sec="${key%%.*}";;
	*) sec="";;
	esac
	[ -f "$sf" ] || : > "$sf"
	if [ -n "$sec" ]; then
		grep -q "^$sec=" "$sf" || die "section $sec not found"
	fi
	awk -v key="$key" -v val="$val" '
		index($0, key) == 1 {
			c = substr($0, length(key) + 1, 1)
			if (c == "=" || c == "+") next
		}
		{ print }
		END { print key "=" val }
	' "$sf" > "$sf.new" && mv "$sf.new" "$sf"
	;;
delete)
	[ -f "$sf" ] || exit 0
	awk -v key="$key" '
		index($0, key) == 1 {
			rest = substr($0, length(key) + 1)
			c = substr(rest, 1, 1)
			if (c == "=" || c == "." || c == "+") next
		}
		{ print }
	' "$sf" > "$sf.new" && mv "$sf.new" "$sf"
	;;
add_list)
	item="$val"
	[ -f "$sf" ] || : > "$sf"
	printf '%s+=%s\n' "$key" "$item" >> "$sf"
	;;
del_list)
	item="$val"
	[ -f "$sf" ] || exit 0
	awk -v key="$key" -v item="$item" '
		index($0, key) == 1 &&
		substr($0, length(key) + 1, 1) == "+" &&
		substr($0, length(key) + 3) == item { next }
		{ print }
	' "$sf" > "$sf.new" && mv "$sf.new" "$sf"
	;;
add)
	type="$1"
	n=$(cat "$SD/.counter" 2>/dev/null || echo 0)
	n=$((n + 1))
	echo "$n" > "$SD/.counter"
	sid=$(printf 'ucicfg%04x' "$n")
	printf '%s=%s\n' "$sid" "$type" >> "$sf"
	echo "$sid"
	;;
show)
	[ -f "$sf" ] || die "entry not found"
	sed "s/^/$cfg./" "$sf"
	;;
commit)
	: ;;
*)
	die "unsupported command: $cmd"
	;;
esac
exit 0
MOCKEOF
chmod +x "$tmp/bin/uci"

# pon-wan init mock：记录 enable/disable/enabled 调用
cat > "$tmp/pon-wan-init" <<'MOCKEOF'
#!/bin/sh
SD="${PONWAN_STATE:?}"
case "$1" in
enabled) [ "$(cat "$SD/state" 2>/dev/null)" = "enabled" ] ;;
enable) echo enabled > "$SD/state"; echo "$1" >> "$SD/calls" ;;
disable) echo disabled > "$SD/state"; echo "$1" >> "$SD/calls" ;;
esac
exit 0
MOCKEOF
chmod +x "$tmp/pon-wan-init"

# /lib/functions.sh 主机替身
cat > "$tmp/shim.sh" <<'SHIMEOF'
config_load() { UCI_CFG="$1"; }
config_get() {
	__var="$1"; __sec="$2"; __opt="$3"; __def="${4:-}"
	if __val=$(uci -q get "$UCI_CFG.$__sec.$__opt" 2>/dev/null); then :; else __val="$__def"; fi
	[ -n "$__val" ] || __val="$__def"
	eval "$__var=\"\$__val\""
}
config_get_bool() {
	__v=""
	config_get __v "$2" "$3" "$4"
	case "$__v" in
		1|on|true|enabled|yes) eval "$1=1" ;;
		*) eval "$1=0" ;;
	esac
}
SHIMEOF

{ cat "$tmp/shim.sh"; sed 's|^\. /lib/functions.sh$|:|' "$APPLY_SRC"; } > "$tmp/run-apply"
{ cat "$tmp/shim.sh"; sed 's|^\. /lib/functions.sh$|:|' "$PONWAN_APPLY"; } > "$tmp/run-ponwan"

for p in lan1 lan2 lan3 lan4 wan pon0 eth1; do mkdir -p "$tmp/sys/net/$p"; done

# ---------------------------------------------------------------- 断言工具
env_run() {
	env PATH="$tmp/bin:$PATH" UCI_STATE_DIR="$tmp/state" SYSFS_NET="$tmp/sys/net" \
		PONWAN_INIT="$tmp/pon-wan-init" PONWAN_STATE="$tmp/ponwan" "$@"
}
run_apply() { env_run sh "$tmp/run-apply" "$1"; }
tuci() { env PATH="$tmp/bin:$PATH" UCI_STATE_DIR="$tmp/state" "$tmp/bin/uci" "$@"; }

assert_has() { grep -qx -- "$2" "$tmp/state/$1" || fail "state/$1 missing line: $2"; }
assert_lacks() {
	if grep -qx -- "$2" "$tmp/state/$1"; then
		fail "state/$1 unexpectedly has: $2"
	fi
}
reset_ponwan() { echo enabled > "$tmp/ponwan/state"; : > "$tmp/ponwan/calls"; }
ponwan_state() { cat "$tmp/ponwan/state"; }
ponwan_calls() { wc -l < "$tmp/ponwan/calls"; }

seed_pon_board() {
	cat > "$tmp/state/network" <<'EOF'
loopback=interface
loopback.device=lo
loopback.proto=static
lan=interface
lan.device=br-lan
lan.proto=static
lan.ipaddr=192.168.3.3
lan.netmask=255.255.255.0
wan=interface
wan.device=pon0
wan.proto=dhcp
brlan=device
brlan.name=br-lan
brlan.type=bridge
brlan.ports+=lan1
brlan.ports+=lan2
brlan.ports+=lan3
brlan.ports+=lan4
EOF
	cat > "$tmp/state/firewall" <<'EOF'
lanzone=zone
lanzone.name=lan
lanzone.network+=lan
wanzone=zone
wanzone.name=wan
wanzone.network+=wan
wanzone.masq=1
EOF
	cat > "$tmp/state/pon_wan" <<'EOF'
settings=pon_wan
settings.enabled=0
settings.uplink=pon0
settings.iface=wan
settings.proto=dhcp
EOF
}

seed_ont_mode() {
	cat > "$tmp/state/ont_mode" <<EOF
settings=ont_mode
settings.mode=${1:-pon}
settings.wan_port=${2:-lan1}
settings.saved_wan_device=
settings.ponwan_enabled=
settings.created_wan=
settings.active_mode=
EOF
}

# ---------------------------------------------------- 1) PON 首启：只做快照
seed_pon_board
seed_ont_mode pon lan1
reset_ponwan
run_apply boot
assert_has network 'wan.device=pon0'
assert_has network 'brlan.ports+=lan1'
assert_has ont_mode 'settings.saved_wan_device=pon0'
assert_has ont_mode 'settings.active_mode=pon'
[ "$(ponwan_state)" = "enabled" ] || fail "pon-wan state changed in pon mode"
[ "$(ponwan_calls)" = "0" ] || fail "pon-wan touched in pon mode"

# 二次 boot 幂等
run_apply boot
[ "$(ponwan_calls)" = "0" ] || fail "pon-wan touched by idempotent pon boot"

# -------------------------------------------------- 2) pon -> router (lan1)
tuci set ont_mode.settings.mode=router
run_apply boot
assert_has network 'wan.device=lan1'
assert_lacks network 'brlan.ports+=lan1'
assert_has network 'brlan.ports+=lan2'
assert_has network 'brlan.ports+=lan3'
assert_has network 'brlan.ports+=lan4'
assert_has ont_mode 'settings.ponwan_enabled=1'
assert_has ont_mode 'settings.active_mode=router'
[ "$(ponwan_state)" = "disabled" ] || fail "pon-wan not disabled in router mode"

# ------------------------------------------------------- 3) router 幂等 boot
run_apply boot
assert_has network 'wan.device=lan1'
assert_lacks network 'brlan.ports+=lan1'
[ "$(ponwan_calls)" = "1" ] || fail "pon-wan churn on idempotent router boot"

# ------------------------------------------ 4) router 模式下 pon-wan 自保护
env_run sh "$tmp/run-ponwan" apply >/dev/null 2>&1
assert_has network 'wan.device=lan1'
assert_lacks network 'brlan.ports+=lan1'

# --------------------------------------------------------- 5) router -> pon
tuci set ont_mode.settings.mode=pon
run_apply boot
assert_has network 'wan.device=pon0'
assert_has network 'brlan.ports+=lan1'
assert_has network 'brlan.ports+=lan2'
assert_has network 'brlan.ports+=lan3'
assert_has network 'brlan.ports+=lan4'
assert_has ont_mode 'settings.active_mode=pon'
[ "$(ponwan_state)" = "enabled" ] || fail "pon-wan not restored in pon mode"

# ------------------------------------- 6) 桥模式 ONT（无 wan 接口，q1000k 类）
cat > "$tmp/state/network" <<'EOF'
loopback=interface
loopback.device=lo
loopback.proto=static
lan=interface
lan.device=br-lan
lan.proto=static
brlan=device
brlan.name=br-lan
brlan.type=bridge
brlan.ports+=lan1
brlan.ports+=lan2
EOF
seed_ont_mode pon lan1
reset_ponwan
run_apply boot
assert_has ont_mode 'settings.saved_wan_device='
assert_has ont_mode 'settings.active_mode=pon'
assert_lacks network 'wan=interface'

tuci set ont_mode.settings.mode=router
run_apply boot
assert_has network 'wan=interface'
assert_has network 'wan.device=lan1'
assert_has network 'wan.proto=dhcp'
assert_has firewall 'wanzone.network+=wan'
assert_lacks network 'brlan.ports+=lan1'
assert_has network 'brlan.ports+=lan2'
assert_has ont_mode 'settings.created_wan=1'

tuci set ont_mode.settings.mode=pon
run_apply boot
assert_lacks network 'wan=interface'
assert_lacks network 'wan.device=lan1'
assert_has network 'brlan.ports+=lan1'
assert_has network 'brlan.ports+=lan2'
assert_has ont_mode 'settings.created_wan=0'
assert_has ont_mode 'settings.active_mode=pon'

# ------------------------------------------------------------ 7) 非法 WAN 口
seed_pon_board
seed_ont_mode pon lan9
reset_ponwan
run_apply boot
assert_has network 'wan.device=pon0'
tuci set ont_mode.settings.mode=router
if run_apply boot 2>/dev/null; then
	fail "invalid wan_port accepted"
fi
assert_has network 'wan.device=pon0'
assert_has ont_mode 'settings.active_mode=pon'
[ "$(ponwan_state)" = "enabled" ] || fail "pon-wan disabled despite failed switch"

# --------------------------------------------------------- 8) WAN 口 = lan2
seed_pon_board
seed_ont_mode pon lan2
reset_ponwan
run_apply boot
tuci set ont_mode.settings.mode=router
run_apply boot
assert_has network 'wan.device=lan2'
assert_has network 'brlan.ports+=lan1'
assert_lacks network 'brlan.ports+=lan2'
assert_has network 'brlan.ports+=lan3'
assert_has network 'brlan.ports+=lan4'

tuci set ont_mode.settings.mode=pon
run_apply boot
assert_has network 'wan.device=pon0'
assert_has network 'brlan.ports+=lan2'
assert_has network 'brlan.ports+=lan1'
assert_has network 'brlan.ports+=lan3'
assert_has network 'brlan.ports+=lan4'

# -------------------------------------------------------------- 静态检查
sh -n "$APPLY_SRC" || fail "syntax error in ont-mode-apply"
sh -n "$INIT_SRC" || fail "syntax error in init.d/ont-mode"
grep -q '/usr/libexec/ont-mode-apply' "$INIT_SRC" || fail "init.d does not call the apply script"
grep -q 'procd_add_reload_trigger ont_mode' "$INIT_SRC" || fail "init.d missing reload trigger"
grep -q 'START=15' "$INIT_SRC" || fail "init.d must run before netifd (START=15)"
grep -q 'PKG_NAME:=luci-app-ont-mode' "$APP/Makefile" || fail "Makefile missing PKG_NAME"
grep -q '/etc/board.json' "$ACL" || fail "ACL missing board.json read grant"
grep -q '"ont_mode"' "$ACL" || fail "ACL missing ont_mode uci grant"
grep -q 'admin/network/ontmode' "$MENU" || fail "menu missing entry"
[ -x "$APPLY_SRC" ] || fail "ont-mode-apply not executable"

if command -v python3 >/dev/null 2>&1; then
	python3 - "$MENU" "$ACL" <<'EOF' || fail "invalid JSON in menu.d/acl.d"
import json, sys
for p in sys.argv[1:]:
    json.load(open(p))
EOF
fi

po="$APP/po/zh_Hans/ont_mode.po"
[ -f "$po" ] || fail "missing zh_Hans po"
grep -q 'msgid "ONT Mode"' "$po" || fail "po missing ONT Mode msgid"
grep -q 'msgstr "光猫模式切换"' "$po" || fail "po missing ONT Mode translation"

# 生成器与种子 config 接线
grep -q '^	luci-app-ont-mode \\$' "$MKCFG" || fail "mk-config missing luci-app-ont-mode in add list"
grep -q '^	luci-i18n-ont-mode-zh-cn \\$' "$MKCFG" || fail "mk-config missing ont-mode i18n in add list"
grep -q '^CONFIG_PACKAGE_luci-app-ont-mode=y$' "$SEED" || fail "seed config missing luci-app-ont-mode=y"
grep -q '^CONFIG_PACKAGE_luci-i18n-ont-mode-zh-cn=y$' "$SEED" || fail "seed config missing luci-i18n-ont-mode-zh-cn=y"

# pon-wan 守卫
grep -q 'ont_mode.settings.mode' "$PONWAN_APPLY" || fail "pon-wan-apply missing ont-mode router guard"

echo 'PASS: ONT mode switch plugin (apply behaviour + static wiring + pon-wan guard)'
