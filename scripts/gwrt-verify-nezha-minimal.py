#!/usr/bin/env python3
"""Reject production plugins in resolved IPQ5018 nezha minimal configs/manifests."""
import argparse
from pathlib import Path
import re

REQUIRED = {
    # base system
    'luci', 'luci-base', 'luci-mod-status', 'luci-compat', 'uhttpd', 'dropbear',
    'dnsmasq', 'firewall4', 'odhcpd-ipv6only', 'ppp', 'ppp-mod-pppoe',
    'wpad-openssl', 'iw', 'hostapd-utils',
    # radio (ipq5018-jdcloud-ax3000 DTS device)
    'kmod-ath11k', 'ath11k-firmware-ipq5018-qcn6122', 'jdcloud-ax3000-wifi-board',
    # GWRT theme + its hard dependencies
    'luci-theme-gwrt', 'gwrt-wifi-defaults', 'gwrt-eqos', 'luci-app-gwrt-hosts',
    # requested plugins
    'kmod-tun', 'luci-app-route-tool', 'luci-app-easytier',
    'luci-app-oaf',
    # OAF data plane deps of luci-app-oaf
    'appfilter', 'kmod-oaf',
}
ALLOWED_LUCI_APPS = {
    'luci-app-route-tool', 'luci-app-easytier', 'luci-app-oaf', 'luci-app-gwrt-hosts',
    'luci-app-firewall', 'luci-app-package-manager',
}
FORBIDDEN_PKGS = {
    # mesh / agent / APK restore / production defaults
    'gwrt-agent', 'gwrt-device-defaults', 'gwrt-mesh-apmode', 'gwrt-mesh-led',
    'gwrt-tv-adblock', 'luci-app-gwrt-tvadblock', 'gwrt-ssr-plus-luci',
    'gwrt-emmc-storage', 'gwrt-bandix-plus', 'luci-app-bandix-plus',
    'gwrt-athena-led', 'luci-app-athena-led',
    'gwrt-wifiroam-v5', 'gwrt-wifiroam-v5-art', 'wifiroam', 'honk', 'luci-app-honk',
    # proxy stacks
    'daed', 'luci-app-daed', 'luci-app-homeproxy', 'luci-i18n-homeproxy-zh-cn',
    'luci-app-openclash', 'luci-i18n-openclash-zh-cn', 'luci-app-passwall',
    'luci-i18n-passwall-zh-cn', 'luci-app-ssr-plus', 'xray-core', 'sing-box',
    'v2ray-geoip', 'v2ray-geosite', 'luci-app-upnp', 'luci-i18n-upnp-zh-cn',
    'luci-app-kixdns', 'kixdns', 'udpxy', 'igmpproxy',
}
FORBIDDEN = re.compile(r'^(?:' + '|'.join(
    re.escape(p) for p in sorted(FORBIDDEN_PKGS)) + r')(?:$|[-+])')
# Only real package names count; Kconfig sub-options such as
# luci-app-passwall_INCLUDE_Haproxy belong to a forbidden package that is
# itself checked by FORBIDDEN.
LUCI_APP_NAME = re.compile(r'^luci-app-[a-z0-9+.-]+$')
DEVICE_LINE = 'CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_jdcloud_ax3000=y'


def check(packages, label):
    missing = REQUIRED - packages
    # The qualcommax defaults may resolve dnsmasq to dnsmasq-full, which
    # provides the same DHCP/DNS service and replaces dnsmasq.
    if 'dnsmasq-full' in packages:
        missing.discard('dnsmasq')
    forbidden = sorted(p for p in packages if p in FORBIDDEN_PKGS or
                       FORBIDDEN.search(p) or
                       (LUCI_APP_NAME.match(p) and p not in ALLOWED_LUCI_APPS))
    if missing or forbidden:
        raise ValueError(f'{label}: missing={sorted(missing)} forbidden={forbidden}')
    print(f'PASS nezha minimal packages: {label} ({len(packages)} packages)')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('config', type=Path)
    parser.add_argument('--manifests', type=Path)
    args = parser.parse_args()
    config = args.config.read_text()
    assert DEVICE_LINE in config.splitlines(), 'wrong device/profile for nezha minimal'
    assert 'CONFIG_ALL_KMODS=y' not in config, 'nezha minimal must not set CONFIG_ALL_KMODS=y'
    check(set(re.findall(r'^CONFIG_PACKAGE_([a-z0-9+_.-]+)=[ym]$', config, re.M)),
          'resolved config')
    if args.manifests:
        manifests = list(args.manifests.rglob('*jdcloud_ax3000*.manifest'))
        assert len(manifests) == 1, 'missing/ambiguous jdcloud_ax3000 manifest'
        for path in manifests:
            check({line.split(' - ', 1)[0] for line in path.read_text().splitlines()},
                  path.name)


if __name__ == '__main__':
    main()