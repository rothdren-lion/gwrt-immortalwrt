#!/usr/bin/env python3
"""Prepare the IPQ60xx VIKINGYFY-owrt 6.18.70 + Honk build config.

Starts from the .config produced by `make defconfig` for
qualcommax/ipq60xx and applies the GWRT additions:

  * multiple devices (multi-profile + per-device rootfs)
  * Honk kernel prerequisites + packages (skipped with --no-btf)
  * GWRT theme and its runtime packages
  * V佬 original plugins restored (qca-ppe-qos, fullconenat-sonic,
    router-tool and their LuCI frontends)

Run from the OpenWrt top directory;  make defconfig must be run again
afterwards.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / ".config"

DEVICES = (
    "jdcloud_re-ss-01",
    "jdcloud_re-cs-07",
    "jdcloud_re-cs-02",
    "jdcloud_re-cs-02-gwrt2",
    "link_nn6000-v2",
    "redmi_ax5-jdcloud",
)

HONK_PACKAGES = (
    "honk",
    "luci-app-honk",
    "luci-lib-daeuniverse",
    "vmlinux-btf-builtin",
)

THEME_PACKAGES = (
    "luci-theme-gwrt",
    "gwrt-eqos",
    "gwrt-wifi-defaults",
    "luci-app-gwrt-hosts",
    "gwrt-device-defaults",
    "gwrt-emmc-storage",
)

VENDOR_PLUGINS = (
    "qca-ppe-qos",
    "luci-app-qca-ppe-qos",
    "luci-i18n-qca-ppe-qos-zh-cn",
    "fullconenat-sonic",
    "luci-app-fullconenat-sonic",
    "luci-app-router-tool",
    # Wireless relay (Repeater / Relay Bridge): relayd + LuCI protocol +
    # nfqueue userspace/kernel modules.
    "relayd",
    "luci-proto-relay",
    "libnetfilter-queue",
    "libnfnetlink",
    "libmnl",
    "kmod-nfnetlink-queue",
    "iperf3",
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
    version = positional[0] if positional else "261225-01"
    unknown = [d for d in devices if d not in DEVICES]
    if unknown:
        raise SystemExit(f"unknown device(s): {', '.join(unknown)}")
    if not re.fullmatch(r"\d{6}-\d{2}", version):
        raise SystemExit(
            "usage: gwrt-mk-ipq60xx-vik-config.py [YYMMDD-NN] "
            "[--devices a,b] [--no-btf]"
        )
    if not CONFIG.exists():
        raise SystemExit(".config missing; run make defconfig first")

    source = CONFIG.read_text()

    # Multi-profile with per-device rootfs; initramfs off (the per-device
    # initramfs build races the normal kernel Image).
    source = set_value(source, "TARGET_MULTI_PROFILE", "y")
    source = set_value(source, "TARGET_PER_DEVICE_ROOTFS", "y")
    source = set_value(source, "TARGET_ALL_PROFILES", None)
    source = set_value(source, "TARGET_ROOTFS_INITRAMFS", None)
    source = drop_value(source, "TARGET_PROFILE")
    source = re.sub(
        r"^#? ?CONFIG_TARGET_(?:DEVICE_)?qualcommax_ipq60xx_DEVICE_\S+.*\n?",
        "",
        source,
        flags=re.M,
    )
    for device in devices:
        source = set_value(
            source, f"TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_{device}", "y"
        )

    source = set_value(source, "VERSIONOPT", "y")
    source = set_value(source, "VERSION_DIST", '"GWRT"')
    source = set_value(source, "VERSION_NUMBER", f'"{version}"')

    # Honk user space and kernel/BPF requirements.
    for name in (
        "KERNEL_DEBUG_INFO",
        "KERNEL_DEBUG_INFO_BTF",
        "KERNEL_DEBUG_INFO_BTF_MODULES",
        "KERNEL_CGROUP_BPF",
    ):
        source = set_value(source, name, "y")
    source = set_value(source, "KERNEL_DEBUG_INFO_REDUCED", None)
    source = set_value(source, "KERNEL_XDP_SOCKETS", "y")
    for name in (
        "PACKAGE_kmod-sched-core",
        "PACKAGE_kmod-sched-bpf",
        "PACKAGE_kmod-veth",
        "PACKAGE_kmod-nft-core",
        "PACKAGE_kmod-nft-queue",
        "PACKAGE_kmod-nfnetlink-queue",
        "PACKAGE_kmod-nf-conntrack",
    ):
        source = set_value(source, name, "y")

    for name in HONK_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, None if no_btf else "y")

    # 6 MiB kernel-slot devices: no BTF => no debug info and no cgroup BPF
    # so the FIT stays below 6144k. Redmi AX5 now uses a 12 MiB slot.
    if no_btf:
        for name in (
            "KERNEL_DEBUG_INFO",
            "KERNEL_DEBUG_INFO_BTF",
            "KERNEL_DEBUG_INFO_BTF_MODULES",
            "KERNEL_CGROUP_BPF",
        ):
            source = set_value(source, name, None)

    # GWRT theme + runtime dependencies.
    for name in THEME_PACKAGES:
        source = set_value(source, "PACKAGE_" + name, "y")

    # Restore the upstream (VIKINGYFY) default user-space plugins that were
    # stripped from the earlier validation build.
    for name in VENDOR_PLUGINS:
        source = set_value(source, "PACKAGE_" + name, "y")

    CONFIG.write_text(source)
    print("Prepared IPQ60xx VIKINGYFY-owrt config:")
    print("  version:", version)
    print("  devices:", ", ".join(devices))
    print("  no_btf:", no_btf)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
