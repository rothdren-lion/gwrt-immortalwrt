#!/usr/bin/env python3
"""Generate the four-model IPQ60xx Honk + EasyTier + DDNS configuration.

Devices: SS-01, CS-07, Link NN6000 v2 and Redmi AX5 JDCloud.
The application selection starts from the deployed SS-01 seed, removes every
other proxy engine and enables the same Honk/EasyTier stack used by the
dedicated SS-01 build.  The legacy wifiroam mesh is replaced by ZWRT EasyMesh
(zte-meshd + luci-app-zte-mesh), matching the AN7581 build; OAF/appfilter are
kept because ipq60xx has no hardware DPI.
"""

from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "config.ss01-261101-01-nss"

DEVICES = (
    "jdcloud_re-ss-01",
    "jdcloud_re-cs-07",
    "link_nn6000-v2",
    "redmi_ax5-jdcloud",
    "jdcloud_re-cs-02",
    "jdcloud_re-cs-02-gwrt2",
)

PROXY_NAMES = {
    "3proxy",
    "dae",
    "dae-geoip",
    "dae-geosite",
    "daed",
    "daed-geoip",
    "daed-geosite",
    "dnscrypt-proxy",
    "dnscrypt-proxy2",
    "hysteria",
    "gwrt-ssr-plus-luci",
    "luci-app-dae",
    "luci-app-daed",
    "luci-app-homeproxy",
    "luci-app-openclash",
    "luci-app-passwall",
    "luci-app-privoxy",
    "luci-app-ssr-plus",
    "luci-app-v2raya",
    "luci-i18n-daed-zh-cn",
    "luci-i18n-homeproxy-zh-cn",
    "luci-i18n-openclash-zh-cn",
    "luci-i18n-passwall-zh-cn",
    "luci-i18n-ssr-plus-zh-cn",
    "luci-i18n-v2raya-zh-cn",
    "microsocks",
    "naiveproxy",
    "ohybridproxy",
    "privoxy",
    "proxychains-ng",
    "shadowsocks-rust-sslocal",
    "shadowsocks-rust-ssmanager",
    "shadowsocks-rust-ssserver",
    "shadowsocks-rust-ssservice",
    "shadowsocks-rust-ssurl",
    "sing-box",
    "sing-box-tiny",
    "trojan",
    "tuic-client",
    "tuic-server",
    "v2ray-core",
    "v2raya",
    "v2ray-plugin",
    "xray-core",
    "xray-plugin",
}

# SS-01: wired acceleration via the DSA PPE/EDMA conduit (kmod-qca-ppe),
# wireless acceleration via NSS firmware + nss-wifi-drv (ath11k rings handed
# to the NSS cores).  CS-07/NN6000 have no NSS wireless stack and use only
# PPE/EDMA for wired ports.  AX5 keeps the legacy NSS seed for its own model
# while the shared SS-01 build gets the canonical ppe-nss stack.
LEGACY_NSS_PACKAGES = (
    "kmod-qca-nss-dp",
    "kmod-qca-nss-drv",
    "kmod-qca-nss-drv-bridge-mgr",
    "kmod-qca-nss-drv-vlan-mgr",
    "kmod-qca-nss-ecm",
    "kmod-qca-ssdk",
    "nss-eip-firmware",
    "nss-firmware",
    "nss-firmware-ipq60xx",
)

PER_DEVICE_PACKAGES = {
    "jdcloud_re-ss-01": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "ipq-wifi-jdcloud_re-ss-01",
        "kmod-qca-ppe",
        "kmod-nss-wifi-drv",
        "nss-firmware",
        "nss-firmware-ipq60xx",
    ),
    "jdcloud_re-cs-07": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "-kmod-nss-wifi-drv",
        "-nss-firmware",
        "-nss-firmware-ipq60xx",
        "kmod-qca-ppe",
    ),
    "jdcloud_re-cs-02": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "-gecoosac",
        "-luci-app-gecoosac",
        "-luci-i18n-gecoosac-zh-cn",
        "ipq-wifi-jdcloud_re-cs-02",
        "ath11k-firmware-ipq6018-ddwrt",
        "ath11k-firmware-qcn9074-ddwrt",
        "kmod-ath11k-pci",
        "luci-app-athena-led",
        "kmod-qca-ppe",
        "kmod-nss-wifi-drv",
        "nss-firmware",
        "nss-firmware-ipq60xx",
    ),
    "jdcloud_re-cs-02-gwrt2": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "-gecoosac",
        "-luci-app-gecoosac",
        "-luci-i18n-gecoosac-zh-cn",
        "ipq-wifi-jdcloud_re-cs-02",
        "ath11k-firmware-ipq6018-ddwrt",
        "ath11k-firmware-qcn9074-ddwrt",
        "kmod-ath11k-pci",
        "luci-app-athena-led",
        "kmod-qca-ppe",
        "kmod-nss-wifi-drv",
        "nss-firmware",
        "nss-firmware-ipq60xx",
    ),
    "link_nn6000-v2": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "ipq-wifi-link_nn6000",
        "kmod-fs-f2fs",
        "f2fs-tools",
        "kmod-qca-ppe",
        "kmod-nss-wifi-drv",
        "nss-firmware",
        "nss-firmware-ipq60xx",
    ),
    "redmi_ax5-jdcloud": (
        "-kmod-qca-nss-dp",
        "-kmod-qca-nss-ecm",
        "-kmod-qca-nss-drv",
        "-kmod-qca-nss-drv-bridge-mgr",
        "-kmod-qca-nss-drv-vlan-mgr",
        "-kmod-qca-ssdk",
        "ipq-wifi-redmi_ax5-jdcloud",
        "kmod-qca-ppe",
        "kmod-nss-wifi-drv",
        "nss-firmware",
        "nss-firmware-ipq60xx",
    ),
}

ZTE_MESH_PACKAGES = (
    "zte-meshd",
    "luci-app-zte-mesh",
    "rpcd-mod-ucode",
    "ucode-mod-fs",
    "ucode-mod-ubus",
    "ucode-mod-uci",
    "ucode-mod-uloop",
)

# AN7581 uses ZWRT EasyMesh as the only mesh implementation.  The same applies
# to the ipq6000 series; never ship the old wifiroam stack on these images.
WIFIROAM_LEGACY_PACKAGES = (
    "gwrt-mesh-apmode",
    "gwrt-mesh-led",
    "gwrt-wifiroam-v5",
    "gwrt-wifiroam-v5-art",
    "wifiroam",
    "luci-app-wifiroam",
    "luci-i18n-wifiroam-zh-cn",
)

# The feed luci-app-eqos installs /etc/config/eqos and /etc/init.d/eqos too;
# it conflicts with GWRT's own gwrt-eqos package (used by the theme panel).
EQOS_CONFLICT_PACKAGES = (
    "luci-app-eqos",
    "luci-i18n-eqos-zh-cn",
)

USBWAN_PACKAGES = (
    "luci-app-usbwan",
    "luci-app-gusb-cpe",
)

BASE_EXTRA_PACKAGES = (
    "unzip",
)

# All IPQ60xx models in this build are eMMC boards; keep partitioning tools
# explicit in the per-device package lists as well as the seed config.
EMMC_TOOLS_PACKAGES = (
    "sgdisk",
    "cfdisk",
)

# All selected models expose USB3; lsusb/usb-devices from usbutils are part of
# the USB tethering diagnostics alongside luci-app-usbwan / luci-app-gusb-cpe.
USB_TOOL_PACKAGES = (
    "usbutils",
)

USB_NET_PACKAGES = (
    "kmod-usb-net",
    "kmod-usb-net-rndis",
    "kmod-usb-net-cdc-ether",
    "kmod-usb-net-cdc-eem",
    "kmod-usb-net-cdc-ncm",
    "kmod-usb-net-cdc-mbim",
    "kmod-usb-net-ipheth",
    "kmod-usb-net-rtl8152",
    "kmod-usb-net-asix",
    "kmod-usb-net-asix-ax88179",
    "kmod-usb-net-aqc111",
    "kmod-usb-net-smsc95xx",
    "kmod-usb-net-dm9601-ether",
)

DDNS_PACKAGES = (
    "ddns-scripts",
    "ddns-scripts-services",
    "ddns-scripts-aliyun",
    "ddns-scripts-cloudflare",
    "ddns-scripts-dnspod",
    "ddns-scripts-dnspod-v3",
    "ddns-scripts-huaweicloud",
    "luci-app-ddns",
    "luci-i18n-ddns-zh-cn",
)


def package_is_proxy(name: str) -> bool:
    return (
        name in PROXY_NAMES
        or name.startswith(("luci-app-passwall-", "luci-app-passwall_", "luci-i18n-passwall-"))
        or name.startswith(("luci-app-openclash-", "luci-app-openclash_", "luci-i18n-openclash-"))
        or name.startswith(("luci-app-ssr-plus-", "luci-app-ssr-plus_", "luci-i18n-ssr-plus-"))
    )


def set_value(source: str, name: str, value: str | None) -> str:
    line = f"# CONFIG_{name} is not set" if value is None else f"CONFIG_{name}={value}"
    pattern = re.compile(
        rf"^(?:CONFIG_{re.escape(name)}=.*|# CONFIG_{re.escape(name)} is not set)$",
        re.M,
    )
    source, count = pattern.subn(line, source)
    if not count:
        source += line + "\n"
    return source


def drop_value(source: str, name: str) -> str:
    pattern = re.compile(
        rf"^(?:CONFIG_{re.escape(name)}=.*|# CONFIG_{re.escape(name)} is not set)\n",
        re.M,
    )
    return pattern.sub("", source)


def main() -> int:
    positional: list[str] = []
    devices = list(DEVICES)
    no_btf = False
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == "--devices":
            i += 1
            devices = [d.strip() for d in args[i].split(",") if d.strip()]
        elif args[i] == "--no-btf":
            no_btf = True
        else:
            positional.append(args[i])
        i += 1
    version = positional[0] if positional else "261203-01"
    unknown = [d for d in devices if d not in DEVICES]
    if unknown:
        raise SystemExit(f"unknown device(s): {', '.join(unknown)}")
    if not re.fullmatch(r"\d{6}-\d{2}", version):
        raise SystemExit(
            "usage: gwrt-mk-ipq60xx-honk-multi-config.py [YYMMDD-NN] "
            "[--devices a,b] [--no-btf]"
        )

    source = SOURCE.read_text()

    # Remove every alternative proxy engine; Honk/EasyTier are added below.
    for name in re.findall(r"^CONFIG_PACKAGE_([^=]+)=y$", source, re.M):
        if package_is_proxy(name):
            source = set_value(source, "PACKAGE_" + name, None)

    for name in (
        "easytier",
        "luci-app-easytier",
        "luci-i18n-easytier-zh-cn",
        "honk",
        "luci-app-honk",
        "luci-lib-daeuniverse",
        "vmlinux-btf-builtin",
    ):
        source = set_value(source, "PACKAGE_" + name, "y")
    source = set_value(source, "EASYTIER_INCLUDE_WEBCONSOLE", "y")

    # AX5 has a 6 MiB kernel partition: BTF adds ~1.5 MiB to the compressed
    # Image, so that build ships EasyTier/DDNS without Honk or kernel BTF.
    if no_btf:
        for name in ("honk", "luci-app-honk", "luci-lib-daeuniverse", "vmlinux-btf-builtin"):
            source = set_value(source, "PACKAGE_" + name, None)

    for name in (
        "KERNEL_DEBUG_INFO",
        "KERNEL_DEBUG_INFO_BTF",
        "KERNEL_CGROUP_BPF",
        "PACKAGE_kmod-sched-core",
        "PACKAGE_kmod-sched-bpf",
        "PACKAGE_kmod-veth",
        "PACKAGE_kmod-nft-core",
        "PACKAGE_kmod-nft-queue",
        "PACKAGE_kmod-nfnetlink-queue",
        "PACKAGE_kmod-nf-conntrack",
    ):
        source = set_value(source, name, "y")

    # Android USB tethering (RNDIS) / Apple iPhone (ipheth) and common USB NICs.
    for name in USB_NET_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "y")

    # LuCI USB tethering / USB NIC as an extra WAN (UCI backup + rollback),
    # gusb-cpe phone status/reference UI, lsusb diagnostics, and unzip for
    # local decompression.
    for name in (*USBWAN_PACKAGES, *BASE_EXTRA_PACKAGES, *USB_TOOL_PACKAGES):
        source = set_value(source, "PACKAGE_" + name, "y")

    # eMMC partitioning tools (all selected models use eMMC rootfs/overlay).
    for name in EMMC_TOOLS_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "y")

    if no_btf:
        for name in ("KERNEL_DEBUG_INFO", "KERNEL_DEBUG_INFO_BTF", "KERNEL_DEBUG_INFO_BTF_MODULES"):
            source = set_value(source, name, None)
        source = set_value(source, "KERNEL_CGROUP_BPF", None)

    # DDNS: classic LuCI dynamic DNS with the common Chinese/global providers.
    for name in DDNS_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "y")

    # ZWRT EasyMesh replaces wifiroam (AN7581 line).  OAF/appfilter stay enabled.
    for name in WIFIROAM_LEGACY_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, None)
    for name in EQOS_CONFLICT_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, None)
    for name in ZTE_MESH_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "y")

    # Multi-profile build: one rootfs per device, four device images.
    source = set_value(source, "TARGET_MULTI_PROFILE", "y")
    source = set_value(source, "TARGET_PER_DEVICE_ROOTFS", "y")
    # Sysupgrade-only delivery: the seed enables the initramfs image build.
    # With per-device rootfs that build races the normal kernel Image and the
    # FIT ends up carrying the whole rootfs (104 MiB > 12 MiB limit).
    source = set_value(source, "TARGET_ROOTFS_INITRAMFS", None)
    source = set_value(source, "TARGET_ALL_PROFILES", None)
    source = drop_value(source, "TARGET_PROFILE")
    for symbol in re.findall(r"^CONFIG_(TARGET_(?:DEVICE_)?\S*DEVICE_\S+)=y$", source, re.M):
        if symbol == "TARGET_PER_DEVICE_ROOTFS":
            continue
        source = set_value(source, symbol, None)
    for device in devices:
        source = set_value(source, f"TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_{device}", "y")

    # Drop the SS-01-only default board file from the global selection; each
    # wireless device gets its own ipq-wifi package through DEVICE_PACKAGES.
    # =m builds the package without installing it into every rootfs.
    for wifi_board in ("ipq-wifi-jdcloud_re-ss-01", "ipq-wifi-link_nn6000",
                       "ipq-wifi-redmi_ax5-jdcloud", "ipq-wifi-jdcloud_re-cs-02",
                       "ath11k-firmware-ipq6018-ddwrt", "ath11k-firmware-qcn9074-ddwrt",
                       "kmod-ath11k-pci", "athena-led", "luci-app-athena-led"):
        source = set_value(source, "PACKAGE_" + wifi_board, "m")
    if "jdcloud_re-ss-01" not in devices:
        for name in ("gecoosac", "luci-app-gecoosac", "luci-i18n-gecoosac-zh-cn"):
            source = set_value(source, "PACKAGE_" + name, "m")

    # Old wired NSS/SSDK modules are compile-only globally and excluded per
    # device; the new SS-01 stack uses the combined PPE/EDMA package and the
    # NSS Wi-Fi host driver.  qca_edma.ko lives inside kmod-qca-ppe now.
    for name in LEGACY_NSS_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "m")
    source = set_value(source, "PACKAGE_kmod-qca-ppe", "m")
    source = set_value(source, "PACKAGE_kmod-nss-wifi-drv", "m")
    source = drop_value(source, "PACKAGE_kmod-qca-edma")
    source = set_value(source, "ATH11K_NSS_WIFI", "y")
    source = set_value(source, "ATH11K_NSS_SUPPORT", None)
    source = set_value(source, "ATH11K_NSS_MESH_SUPPORT", None)
    source = set_value(source, "NSS_FIRMWARE_VERSION_12_5", "y")
    for name in ("NSS_FIRMWARE_VERSION_11_4", "NSS_FIRMWARE_VERSION_12_2",
                 "NSS_FIRMWARE_VERSION_12_1"):
        source = set_value(source, name, None)
    source = set_value(source, "NSS_WIFI_DEBUG", None)

    for device, packages in PER_DEVICE_PACKAGES.items():
        value = " ".join((*EMMC_TOOLS_PACKAGES, *packages))
        source = set_value(
            source,
            f"TARGET_DEVICE_PACKAGES_qualcommax_ipq60xx_DEVICE_{device}",
            f'"{value}"',
        )

    source = set_value(source, "VERSION_NUMBER", f'"{version}"')
    source = set_value(source, "PREINITOPT", "y")
    source = set_value(source, "TARGET_PREINIT_IP", '"192.168.3.3"')
    source = set_value(source, "TARGET_PREINIT_BROADCAST", '"192.168.3.255"')
    source = set_value(source, "OVERRIDE_PKGS", '""')
    source = set_value(source, "CS02_KERNEL_SIZE", '"12288k"')

    # WireGuard 只编包不入固件（=m，含 tools/proto），不装进默认 rootfs。
    for name in ("kmod-wireguard", "wireguard-tools", "luci-proto-wireguard"):
        source = set_value(source, "PACKAGE_" + name, "m")
    # EQoS 按设备限速/连接数限制后端（主题依赖，显式选中便于校验）。
    source = set_value(source, "PACKAGE_gwrt-eqos", "y")

    (ROOT / ".config").write_text(source)
    print(
        "Generated four-model IPQ60xx Honk + EasyTier + DDNS configuration:",
        version,
    )
    print("Devices:", ", ".join(devices))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
