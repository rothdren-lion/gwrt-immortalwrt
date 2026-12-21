#!/bin/sh
# ---------------------------------------------------------------------------
# gwrt-mk-nezha-minimal-config.sh — 生成 IPQ5018 京东云 AX3000（哪吒 RE-CS-03）
#   最低配镜像：仅基础系统 + GWRT 主题 + route-tool + EasyTier 界面 + OAF。
#
# 与 gwrt-mk-nezha-config.sh（mesh 子 AP 全家桶）的区别：
#   - 不带 mesh / gwrt-agent / device-defaults / tv-adblock / SSR / HomeProxy
#   - 不带 IPTV、UPnP、APK 恢复等大型插件
#   - CONFIG_ALL_KMODS=n：不整堆编译 =m 内核模块，只编所选包强依赖的
#   - WiFi 射频保留（ath11k QCN6122 固件 + 原厂 BDF），否则开机无无线
#
# 用法（CI 亦走此入口）：
#   OUT=.config VER=261206-01 sh gwrt-mk-nezha-minimal-config.sh
# ---------------------------------------------------------------------------
set -eu

TOP=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
VER=${VER:-$(date +%y%m%d)-01}
OUT=${OUT:-$TOP/configs/config.nezha-minimal-$VER}

case "$VER" in *[!0-9-]* | "") echo 'invalid version (want YYMMDD-NN)' >&2; exit 1 ;; esac

if [ -f "$TOP/.config" ]; then
	cp "$TOP/.config" "$TOP/.config.bak-$(date +%Y%m%d-%H%M%S)"
	echo "==> 已备份现有 .config"
fi

cat >"$OUT" <<EOF
# IPQ5018 jdcloud_ax3000（哪吒 RE-CS-03）最低配：主题 + route-tool + EasyTier 界面 + OAF
CONFIG_TARGET_qualcommax=y
CONFIG_TARGET_qualcommax_ipq50xx=y
CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_jdcloud_ax3000=y
CONFIG_TARGET_MULTI_PROFILE=n
# 不整堆编译 =m 内核模块，只保留所选包强依赖的驱动/模块
CONFIG_ALL=n
CONFIG_ALL_KMODS=n
CONFIG_ALL_NONSHARED=n
CONFIG_DEVEL=n
CONFIG_VERSIONOPT=y
CONFIG_VERSION_DIST="GWRT"
CONFIG_VERSION_NUMBER="$VER"
CONFIG_VERSION_FILENAMES=y
# --- 基础系统（LuCI + SSH + 拨号 + 防火墙）---
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-base=y
CONFIG_PACKAGE_luci-mod-status=y
CONFIG_PACKAGE_luci-compat=y
CONFIG_PACKAGE_luci-i18n-base-zh-cn=y
CONFIG_PACKAGE_uhttpd=y
CONFIG_PACKAGE_dropbear=y
CONFIG_PACKAGE_dnsmasq=y
CONFIG_PACKAGE_firewall4=y
CONFIG_PACKAGE_odhcpd-ipv6only=y
CONFIG_PACKAGE_ppp=y
CONFIG_PACKAGE_ppp-mod-pppoe=y
CONFIG_PACKAGE_wpad-openssl=y
CONFIG_PACKAGE_iw=y
CONFIG_PACKAGE_hostapd-utils=y
# --- WiFi 射频：DTS 机型（ipq5018-jdcloud-ax3000）开机必需 ---
CONFIG_PACKAGE_ath11k-firmware-ipq5018-qcn6122=y
CONFIG_PACKAGE_jdcloud-ax3000-wifi-board=y
# --- GWRT 主题（主题硬依赖：luci-base + gwrt-wifi-defaults）---
CONFIG_PACKAGE_luci-theme-gwrt=y
CONFIG_PACKAGE_luci-app-gwrt-hosts=y
CONFIG_PACKAGE_gwrt-wifi-defaults=y
# --- 指定加入的插件 ---
CONFIG_PACKAGE_luci-app-route-tool=y
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_luci-app-easytier=y
CONFIG_PACKAGE_luci-app-oaf=y
# --- 明确排除（mesh / agent / 代理 / 大型插件 / APK 恢复）---
# CONFIG_PACKAGE_gwrt-agent is not set
# CONFIG_PACKAGE_gwrt-device-defaults is not set
# CONFIG_PACKAGE_gwrt-mesh-apmode is not set
# CONFIG_PACKAGE_gwrt-mesh-led is not set
# CONFIG_PACKAGE_gwrt-tv-adblock is not set
# CONFIG_PACKAGE_gwrt-ssr-plus-luci is not set
# CONFIG_PACKAGE_gwrt-emmc-storage is not set
# CONFIG_PACKAGE_gwrt-bandix-plus is not set
# CONFIG_PACKAGE_luci-app-homeproxy is not set
# CONFIG_PACKAGE_luci-app-ssr-plus is not set
# CONFIG_PACKAGE_luci-app-upnp is not set
EOF

echo "==> 输出: $OUT (nezha minimal, $VER)"
echo "==> 构建树使用: cp $OUT <build-tree>/.config && make defconfig"