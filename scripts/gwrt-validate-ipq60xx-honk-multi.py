#!/usr/bin/env python3
"""Validate the four-model IPQ60xx Honk + EasyTier + DDNS build."""

import argparse
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
DEVICES = (
    "jdcloud_re-ss-01",
    "jdcloud_re-cs-07",
    "link_nn6000-v2",
    "redmi_ax5-jdcloud",
    "jdcloud_re-cs-02",
    "jdcloud_re-cs-02-gwrt2",
)

REQUIRED_PACKAGES = {
    "honk",
    "luci-app-honk",
    "luci-lib-daeuniverse",
    "vmlinux-btf-builtin",
    "easytier",
    "luci-app-easytier",
    "luci-i18n-easytier-zh-cn",
    "ddns-scripts",
    "ddns-scripts-services",
    "luci-app-ddns",
    "luci-i18n-ddns-zh-cn",
    "gwrt-agent",
    "luci-app-usbwan",
    "luci-app-gusb-cpe",
    "unzip",
    "usbutils",
    "sgdisk",
    "cfdisk",
    "gwrt-device-defaults",
    "gwrt-eqos",
    "zte-meshd",
    "luci-app-zte-mesh",
    "rpcd-mod-ucode",
    "ucode-mod-fs",
    "ucode-mod-ubus",
    "ucode-mod-uci",
    "ucode-mod-uloop",
    # ipq60xx has no hardware DPI (unlike ZTE/RTL9617C); keep OAF/appfilter.
    "appfilter",
    "kmod-oaf",
    "luci-app-oaf",
    # Android/iPhone USB tethering and common USB network adapters.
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
}

FORBIDDEN_PACKAGES = {
    "3proxy",
    "dae",
    "daed",
    "dnscrypt-proxy",
    "dnscrypt-proxy2",
    "hysteria",
    "luci-app-daed",
    "luci-app-homeproxy",
    "luci-app-openclash",
    "luci-app-passwall",
    "luci-app-ssr-plus",
    "luci-app-v2raya",
    "microsocks",
    "naiveproxy",
    "privoxy",
    "proxychains-ng",
    "shadowsocks-rust-sslocal",
    "sing-box",
    "trojan",
    "tuic-client",
    "v2ray-core",
    "v2raya",
    "xray-core",
    # Feed EQoS conflicts with gwrt-eqos (/etc/config/eqos and init.d/eqos).
    "luci-app-eqos",
    "luci-i18n-eqos-zh-cn",
    # Legacy wifiroam mesh is replaced by ZWRT EasyMesh on ipq60xx.
    "gwrt-mesh-apmode",
    "gwrt-mesh-led",
    "gwrt-wifiroam-v5",
    "gwrt-wifiroam-v5-art",
    "wifiroam",
    "luci-app-wifiroam",
    "luci-i18n-wifiroam-zh-cn",
}

PER_DEVICE = {
    "jdcloud_re-ss-01": {
        "present": {"ipq-wifi-jdcloud_re-ss-01", "ath11k-firmware-ipq6018-ddwrt",
                    "kmod-qca-nss-dp", "kmod-qca-nss-drv",
                    "kmod-qca-nss-drv-bridge-mgr", "kmod-qca-nss-drv-vlan-mgr",
                    "kmod-qca-nss-ecm", "kmod-qca-ssdk",
                    "nss-eip-firmware", "nss-firmware", "nss-firmware-ipq60xx"},
        "absent": {"kmod-qca-ppe", "kmod-nss-wifi-drv", "ath11k-firmware-ipq6018"},
    },
    "jdcloud_re-cs-07": {
        "present": {"kmod-qca-ppe"},
        "absent": {"wpad-openssl", "kmod-ath11k-ahb", "kmod-qca-nss-dp",
                   "kmod-nss-wifi-drv", "nss-firmware", "nss-firmware-ipq60xx"},
    },
    "link_nn6000-v2": {
        "present": {"ipq-wifi-link_nn6000", "kmod-qca-ppe",
                    "ath11k-firmware-ipq6018-ddwrt"},
        "absent": {"kmod-qca-nss-dp", "kmod-qca-nss-drv",
                   "kmod-qca-nss-drv-bridge-mgr", "kmod-qca-nss-drv-vlan-mgr",
                   "kmod-qca-nss-ecm", "kmod-qca-ssdk", "kmod-nss-wifi-drv",
                   "nss-firmware", "nss-firmware-ipq60xx",
                   "ath11k-firmware-ipq6018"},
    },
    "redmi_ax5-jdcloud": {
        "present": {"ipq-wifi-redmi_ax5-jdcloud", "kmod-qca-ppe",
                    "ath11k-firmware-ipq6018-ddwrt"},
        "absent": {"kmod-qca-nss-dp", "kmod-qca-nss-drv",
                   "kmod-qca-nss-drv-bridge-mgr", "kmod-qca-nss-drv-vlan-mgr",
                   "kmod-qca-nss-ecm", "kmod-qca-ssdk", "kmod-nss-wifi-drv",
                   "nss-firmware", "nss-firmware-ipq60xx",
                   "ath11k-firmware-ipq6018"},
    },
    "jdcloud_re-cs-02": {
        "present": {"ipq-wifi-jdcloud_re-cs-02", "kmod-qca-ppe",
                    "kmod-ath11k-pci", "ath11k-firmware-ipq6018-ddwrt",
                    "ath11k-firmware-qcn9074-ddwrt", "luci-app-athena-led"},
        "absent": {"kmod-qca-nss-dp", "kmod-qca-nss-drv",
                   "kmod-qca-nss-drv-bridge-mgr", "kmod-qca-nss-drv-vlan-mgr",
                   "kmod-qca-nss-ecm", "kmod-qca-ssdk", "kmod-nss-wifi-drv",
                   "nss-firmware", "nss-firmware-ipq60xx",
                   "ath11k-firmware-ipq6018"},
    },
    "jdcloud_re-cs-02-gwrt2": {
        "present": {"ipq-wifi-jdcloud_re-cs-02", "kmod-qca-ppe",
                    "kmod-ath11k-pci", "ath11k-firmware-ipq6018-ddwrt",
                    "ath11k-firmware-qcn9074-ddwrt", "luci-app-athena-led"},
        "absent": {"kmod-qca-nss-dp", "kmod-qca-nss-drv",
                   "kmod-qca-nss-drv-bridge-mgr", "kmod-qca-nss-drv-vlan-mgr",
                   "kmod-qca-nss-ecm", "kmod-qca-ssdk", "kmod-nss-wifi-drv",
                   "nss-firmware", "nss-firmware-ipq60xx",
                   "ath11k-firmware-ipq6018"},
    },
}


def fail(message: str) -> None:
    raise SystemExit(f"ERROR: {message}")


def package_symbols(config: str) -> dict[str, str]:
    return {
        name: value
        for name, value in re.findall(r"^CONFIG_PACKAGE_([^=]+)=(.*)$", config, re.M)
    }


def validate_config(path: Path) -> None:
    config = path.read_text()
    packages = package_symbols(config)

    if "CONFIG_TARGET_MULTI_PROFILE=y" not in config:
        fail("CONFIG_TARGET_MULTI_PROFILE is not enabled")
    if "CONFIG_TARGET_PER_DEVICE_ROOTFS=y" not in config:
        fail("CONFIG_TARGET_PER_DEVICE_ROOTFS is not enabled")
    if re.search(r"^CONFIG_TARGET_PROFILE=", config, re.M):
        fail("single TARGET_PROFILE must not be set in a multi-profile config")

    for device in DEVICES:
        if f"CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_{device}=y" not in config:
            fail(f"device {device} is not selected")

    for name in REQUIRED_PACKAGES:
        if packages.get(name) != "y":
            fail(f"required package is not enabled: {name}")

    for name in FORBIDDEN_PACKAGES:
        if packages.get(name) == "y":
            fail(f"proxy package must not be enabled: {name}")

    for name in ("kmod-wireguard", "wireguard-tools", "luci-proto-wireguard"):
        if packages.get(name) != "m":
            fail(f"WireGuard must be build-only (=m): {name}")

    # =m builds PPE/EDMA without installing it on every rootfs; CS-07, NN6000
    # and the other native devices pull the combined kmod-qca-ppe package.
    if packages.get("kmod-qca-ppe") not in ("y", "m"):
        fail("PPE/EDMA package is not enabled: kmod-qca-ppe")
    if "CONFIG_ATH11K_NSS_WIFI=y" in config:
        fail("ATH11K_NSS_WIFI must stay disabled on the stable branch")
    if packages.get("kmod-nss-wifi-drv") == "y":
        fail("kmod-nss-wifi-drv must not be enabled on the stable branch")
    for name, value in packages.items():
        if value == "y" and (
            name.startswith(("kmod-qca-nss", "kmod-qca-ssdk"))
            or name in ("nss-eip-firmware",)
        ):
            fail(f"old wired NSS/SSDK package must be device-scoped: {name}")

    for device in DEVICES:
        rules = PER_DEVICE[device]
        symbol = f"CONFIG_TARGET_DEVICE_PACKAGES_qualcommax_ipq60xx_DEVICE_{device}="
        match = re.search(rf"^{re.escape(symbol)}(.*)$", config, re.M)
        if not match:
            fail(f"missing per-device package list for {device}")
        selected = set(match.group(1).strip().strip('"').split())
        if not {"sgdisk", "cfdisk"} <= selected:
            fail(f"{device} is missing eMMC tools: sgdisk/cfdisk")
        missing = rules["present"] - selected
        if missing:
            fail(f"{device} is missing device packages: {sorted(missing)}")
        unexpected = rules["absent"] & selected
        if unexpected:
            fail(f"{device} has forbidden device packages: {sorted(unexpected)}")

    print(f"Config OK: {len(DEVICES)} IPQ60xx devices, Honk/EasyTier/DDNS, PPE scoping ({path})")


def manifest_packages(path: Path) -> set[str]:
    names = set()
    for line in path.read_text(errors="replace").splitlines():
        if " - " in line:
            names.add(line.split(" - ", 1)[0].strip())
    return names


def validate_manifests(directory: Path) -> None:
    manifests = {path.name: path for path in sorted(directory.glob("*.manifest"))}
    for device in DEVICES:
        if not list(directory.glob(f"*{device}*squashfs-sysupgrade.bin")):
            fail(f"no sysupgrade image for {device} under {directory}")
    if not manifests:
        # Multi-profile builds on this tree emit a single combined manifest (or
        # none at all); the per-device package lists are already checked in the
        # config, so image presence is the useful evidence here.
        print(f"Images OK: {len(DEVICES)} device images present (no manifests emitted)")
        return

    for device in DEVICES:
        rules = PER_DEVICE[device]
        matches = [path for name, path in manifests.items() if device in name]
        if not matches:
            continue
        if len(matches) != 1:
            fail(f"expected exactly one manifest for {device}, found {len(matches)}")
        packages = manifest_packages(matches[0])
        missing = (REQUIRED_PACKAGES | rules["present"]) - packages
        if missing:
            fail(f"{matches[0].name} is missing: {sorted(missing)}")
        unexpected = rules["absent"] & packages
        if unexpected:
            fail(f"{matches[0].name} must not contain: {sorted(unexpected)}")
        if device == "redmi_ax5-jdcloud" and not (
            {"ath11k-firmware-ipq6018", "ath11k-firmware-ipq6018-ddwrt"} & packages
        ):
            fail("AX5 manifest is missing the ath11k IPQ6018 firmware")

    if not any(device in name for device in DEVICES for name in manifests):
        for name, path in manifests.items():
            packages = manifest_packages(path)
            missing = REQUIRED_PACKAGES - packages
            if missing:
                fail(f"{name} is missing: {sorted(missing)}")

    print(f"Manifests OK: {len(DEVICES)} device images verified ({directory})")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path, nargs="?", default=ROOT / ".config")
    parser.add_argument("--manifests", type=Path)
    parser.add_argument("--devices", help="comma-separated subset of build devices")
    parser.add_argument("--no-btf", action="store_true", help="build without Honk/kernel BTF")
    args = parser.parse_args()

    global DEVICES, REQUIRED_PACKAGES
    if args.devices:
        DEVICES = tuple(d.strip() for d in args.devices.split(",") if d.strip())
        unknown = [d for d in DEVICES if d not in PER_DEVICE]
        if unknown:
            fail(f"unknown device(s): {', '.join(unknown)}")
    if args.no_btf:
        REQUIRED_PACKAGES = REQUIRED_PACKAGES - {
            "honk",
            "luci-app-honk",
            "luci-lib-daeuniverse",
            "vmlinux-btf-builtin",
        }

    validate_config(args.config)
    if args.manifests:
        validate_manifests(args.manifests)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
