#!/bin/sh
# gwrt-mk-x86-config.sh — GWRT x86_64 固件配置生成器（UEFI + Legacy BIOS 双镜像）
#
# 用法：
#   OUT=.config VER=261201-01 sh gwrt-mk-x86-config.sh
#   VER=261201-01 sh gwrt-mk-x86-config.sh /tmp/gwrt-x86.config
#
# 基线：configs/config.cs06-261026-01（CS-06 IPQ5322 eMMC，普通 eMMC 机型全插件集）
# 派生规则：
#   1) 去掉无线/SoC/设备专属包（ath/wpad/qca/nss/ipq/mtd/ubi 等），保留通用 LuCI/应用插件；
#   2) 目标换成 x86/64 generic，同时生成 UEFI（combined-efi）与传统 BIOS（combined）镜像；
#   3) 追加 honk + luci-app-honk + vmlinux-btf-builtin + sgdisk（cfdisk/fdisk/parted 基线已有）；
#   4) 可选内核模块/容器运行时统一 =m（镜像不安装，后期 apk 安装）；
#      x86 目标默认的网卡/存储 kmod 仍由 target 默认 =y，否则镜像无法启动联网。
#
# 注意：种子只写显式需要的 y/m，不写 "# ... is not set"，避免阻断 x86 目标默认包。
set -eu

TOP=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$TOP/configs/config.cs06-261026-01}
VER=${VER:-261201-01}
ROOTFS_MB=${ROOTFS_MB:-1024}
# 大于 1 GiB 视为"预留全插"变体，文件名带 -full，避免与标准版混淆
if [ -z "${EXTRA_NAME:-}" ] && [ "$ROOTFS_MB" -gt 1024 ]; then
	EXTRA_NAME=full
fi
EXTRA_NAME=${EXTRA_NAME:-}
OUT=${OUT:-${1:-$TOP/config.x86-64-$VER}}

[ -f "$SRC" ] || { echo "缺少基线配置: $SRC" >&2; exit 1; }

# 非 x86 / 无线 / 设备专属：从 =y 列表剔除（可选模块另行以 =m 追加）
DROP_RE='^(kmod-ath|kmod-cfg80211|kmod-mac80211|kmod-dsa-qca8k|kmod-qca-|kmod-nss|kmod-phy-qca|kmod-phylib-qcom|kmod-qcom-|kmod-qrtr|kmod-mhi|kmod-usb-dwc3|kmod-usb-serial-qualcomm|kmod-usb-xhci-hcd|kmod-usb3|kmod-usb-roles|kmod-gpio-button-hotplug|kmod-leds-gpio|kmod-leds-pwm|kmod-phy-aquantia|kmod-ptp|kmod-pps|kmod-net-selftests|kmod-udptunnel|kmod-l2tp|kmod-pptp|kmod-gre|kmod-sit|kmod-vxlan|kmod-ip6-tunnel|kmod-iptunnel|kmod-macsec|kmod-inet-diag|kmod-netlink-diag|kmod-xdp-sockets-diag|kmod-nbd|kmod-fs-nfs|kmod-fs-cifs|kmod-fs-ntfs3|kmod-fuse|kmod-wireguard|kmod-nf-tproxy|kmod-nft-tproxy|kmod-usb-net-aqc111|kmod-usb-net-rtl8152|kmod-usb-serial|kmod-usb-storage-extras|kmod-sched-bpf|kmod-tcp-bbr|kmod-tpm|ath|nss-|ipq|qca|wpad|hostapd|iw$|iwinfo|wireless-regdb|wifi-scripts|mtd|ubi-utils|uboot-envtools|shadowsocks-rust|athena-led|gecoosac|gwrt-eqos|gwrt-athena-led|gwrt-wifiroam-v5|gwrt-mesh-led|luci-app-athena-led|luci-app-eqos|luci-app-gecoosac|luci-app-airoha-npu|luci-app-pon-info)'

# 可选模块与容器运行时：=m，编包但不进镜像，后期从 packages/ 目录 apk add 安装
M_LIST='
kmod-fs-nfs
kmod-fs-nfs-common
kmod-fs-nfs-common-rpcsec
kmod-fs-nfs-v4
kmod-fs-nfsd
kmod-fs-cifs
kmod-fs-ntfs3
kmod-fuse
kmod-nbd
kmod-wireguard
kmod-nf-tproxy
kmod-nft-tproxy
kmod-inet-diag
kmod-netlink-diag
kmod-xdp-sockets-diag
kmod-macsec
kmod-l2tp
kmod-pptp
kmod-vxlan
kmod-ip6-tunnel
kmod-iptunnel
kmod-iptunnel4
kmod-iptunnel6
kmod-gre
kmod-gre6
kmod-sit
kmod-usb-net
kmod-usb-net-aqc111
kmod-usb-net-rtl8152
kmod-usb-net-asix
kmod-usb-net-asix-ax88179
kmod-usb-net-cdc-ether
kmod-usb-net-rndis
kmod-usb-serial
kmod-usb-serial-wwan
kmod-usb-serial-option
kmod-usb-serial-ch341
kmod-usb-serial-cp210x
kmod-usb-serial-ftdi
kmod-usb-serial-pl2303
kmod-usb-storage-extras
kmod-sched-bpf
kmod-tcp-bbr
kmod-tpm
kmod-mt76x0u
kmod-mt76x2u
kmod-mt7601u
kmod-mt7921u
kmod-ath9k-htc
kmod-rtl8xxxu
docker
dockerd
docker-compose
podman
luci-app-dockerman
'

{
	echo "# GWRT x86_64 (generic) — 生成自 configs/config.cs06-261026-01，VER=$VER，rootfs=${ROOTFS_MB}MiB${EXTRA_NAME:+，variant=$EXTRA_NAME}"
	echo "# 生成器: gwrt-mk-x86-config.sh；UEFI + Legacy BIOS；可选模块 =m"
	echo
	echo "# ===== 目标：x86/64 generic ====="
	echo "CONFIG_TARGET_x86=y"
	echo "CONFIG_TARGET_x86_64=y"
	echo "CONFIG_TARGET_x86_64_DEVICE_generic=y"
	echo "CONFIG_TARGET_PROFILE=\"DEVICE_generic\""
	echo "CONFIG_TARGET_BOARD=\"x86\""
	echo "CONFIG_TARGET_SUBTARGET=\"64\""
	echo "CONFIG_TARGET_ARCH_PACKAGES=\"x86_64\""
	echo
	echo "# ===== 镜像：UEFI(combined-efi) + Legacy BIOS(combined) ====="
	echo "CONFIG_GRUB_IMAGES=y"
	echo "CONFIG_GRUB_EFI_IMAGES=y"
	echo "CONFIG_GRUB_TITLE=\"GWRT\""
	echo "CONFIG_IMAGEOPT=y"
	echo "CONFIG_VERSIONOPT=y"
	echo "CONFIG_EXTRA_IMAGE_NAME=\"$EXTRA_NAME\""
	echo "CONFIG_VERSION_DIST=\"GWRT\""
	echo "CONFIG_VERSION_NUMBER=\"$VER\""
	echo "CONFIG_VERSION_CODE=\"\""
	echo "CONFIG_VERSION_HOME_URL=\"\""
	echo "CONFIG_VERSION_MANUFACTURER=\"\""
	echo "CONFIG_VERSION_PRODUCT=\"\""
	echo "CONFIG_TARGET_IMAGES_GZIP=y"
	echo "# CONFIG_ISO_IMAGES is not set"
	echo "CONFIG_TARGET_ROOTFS_SQUASHFS=y"
	echo "CONFIG_TARGET_KERNEL_PARTSIZE=16"
	echo "CONFIG_TARGET_ROOTFS_PARTSIZE=$ROOTFS_MB"
	echo
	echo "# ===== 内核选项：沿用 eMMC 基线（BTF/XDP 供 honk、daed 使用） ====="
	# 同时保留 "# ... is not set" 行（例如 DEBUG_INFO_REDUCED 必须关闭，否则 BTF 失效）
	grep -E '^(CONFIG_KERNEL_[A-Z0-9_]+=.*|# CONFIG_KERNEL_[A-Z0-9_]+ is not set)$' "$SRC" | \
		grep -vE '^(CONFIG_KERNEL_(GZIP|XZ|LZMA|LZO|LZ4|ZSTD|DTB|IMAGE_NAME|BIN_NAME|INITRAMFS|UIMAGE)|# CONFIG_KERNEL_(GZIP|XZ|LZMA|LZO|LZ4|ZSTD|DTB|IMAGE_NAME|BIN_NAME|INITRAMFS|UIMAGE))' | \
		sort -u
	echo
	echo "# ===== eMMC 插件集（去掉无线/SoC/设备专属） ====="
	awk -F= '/^CONFIG_PACKAGE_[A-Za-z0-9_.+-]+=y$/ {
		name = $1
		sub(/^CONFIG_PACKAGE_/, "", name)
		print name
	}' "$SRC" | sort -u | grep -vE "$DROP_RE" | sed 's/^/CONFIG_PACKAGE_/; s/$/=y/'
	echo
	echo "# ===== 用户指定追加 ====="
	echo "CONFIG_PACKAGE_honk=y"
	echo "CONFIG_PACKAGE_luci-app-honk=y"
	echo "CONFIG_PACKAGE_luci-lib-daeuniverse=y"
	echo "CONFIG_PACKAGE_vmlinux-btf-builtin=y"
	echo "CONFIG_PACKAGE_sgdisk=y"
	echo "CONFIG_PACKAGE_cfdisk=y"
	echo "CONFIG_PACKAGE_fdisk=y"
	echo "CONFIG_PACKAGE_parted=y"
	echo "CONFIG_PACKAGE_gwrt-agent=y"
	echo "CONFIG_PACKAGE_luci-app-gwrt-hosts=y"
	echo
	echo "# ===== 无线 + GWRT 组网（主题用最新 master；USB/PCIe 网卡驱动仍为 =m） ====="
	echo "CONFIG_PACKAGE_kmod-cfg80211=y"
	echo "CONFIG_PACKAGE_kmod-mac80211=y"
	echo "CONFIG_PACKAGE_wpad-basic-mbedtls=y"
	echo "CONFIG_PACKAGE_wifi-scripts=y"
	echo "CONFIG_PACKAGE_iw=y"
	echo "CONFIG_PACKAGE_wireless-regdb=y"
	echo "CONFIG_PACKAGE_gwrt-wifi-defaults=y"
	echo "CONFIG_PACKAGE_gwrt-device-defaults=y"
	echo "CONFIG_PACKAGE_gwrt-mesh-apmode=y"
	echo "CONFIG_PACKAGE_gwrt-mesh-led=y"
	echo "CONFIG_PACKAGE_gwrt-wifiroam-v5=y"
	echo
	echo "# ===== 可选模块 =m（不进镜像，后期安装） ====="
	printf '%s\n' $M_LIST | sed 's/^/CONFIG_PACKAGE_/; s/$/=m/'
	echo
	echo "# ===== 关闭不适用项 ====="
	echo "# CONFIG_PACKAGE_wpad-openssl is not set"
	# shadowsocks-rust 会拉 OpenWrt 自带 rust/host(1.96)，覆盖 rustup 并让 honk 编不过
	echo "# CONFIG_PACKAGE_shadowsocks-rust-sslocal is not set"
	echo "# CONFIG_PACKAGE_shadowsocks-rust-ssserver is not set"
	echo "# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client is not set"
	echo "# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Server is not set"
} > "$OUT"

echo "已写 $OUT ($(grep -c '^CONFIG_PACKAGE_.*=y$' "$OUT") 个 =y 包, $(grep -c '^CONFIG_PACKAGE_.*=m$' "$OUT") 个 =m 包)"
