#!/usr/bin/env python3
"""Validate resolved GWRT configs and the final per-device package manifests."""
import argparse
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('config', type=Path)
parser.add_argument('preset')
parser.add_argument('--manifests', type=Path)
parser.add_argument('--models', default='')
args = parser.parse_args()
subprocess.run(['sh', str(ROOT / 'gwrt-check-target.sh'), str(args.config.resolve()), args.preset], cwd=ROOT, check=True)
values = dict(re.findall(r'^CONFIG_([^=]+)=(.*)$', args.config.read_text(), re.M))
board, sub = (values['TARGET_' + key].strip('"') for key in ('BOARD', 'SUBTARGET'))
devices = sorted({m.group(1) for key, val in values.items() if val == 'y'
                  and (m := re.fullmatch(r'TARGET_(?:DEVICE_)?' + board + '_' + sub + r'_DEVICE_(.+)', key))})
errors = []
if args.models:
    wanted = set(re.split(r'[\s,]+', args.models.strip()))
    if wanted != set(devices):
        errors.append('resolved profiles differ from the requested models: ' + ', '.join(sorted(set(devices) ^ wanted)))

def fail(message):
    errors.append(message)

def check_packages(packages, required, forbidden, label):
    missing = set(required) - packages
    extra = set(forbidden) & packages
    if missing:
        fail(label + ': missing ' + ', '.join(sorted(missing)))
    if extra:
        fail(label + ': forbidden ' + ', '.join(sorted(extra)))

packages = {key[8:] for key, val in values.items() if key.startswith('PACKAGE_') and val in ('y', 'm')}
ahb = {'kmod-ath11k', 'kmod-ath11k-ahb', 'wpad-openssl'}
pci = {'kmod-ath11k-pci', 'ath11k-firmware-qcn9074', 'ath11k-firmware-qcn9074-ddwrt'}
ath12k = {'kmod-ath12k', 'wpad-openssl', 'ath12k-firmware-ipq5332-ddwrt', 'ath12k-firmware-qcn9274-ddwrt'}
radio_packages = {p for p in packages if p.startswith(('kmod-ath11k', 'ath11k-firmware-', 'kmod-ath12k', 'ath12k-firmware-', 'kmod-mt79'))}
jdc_presets = {'ss01', 'cs02', 'cs02-gwrt2', 'cs07'}
baseline = (ROOT / 'config.ss01-261101-01-nss').read_text()
ss01_apps = {name for name in re.findall(r'^CONFIG_PACKAGE_([^=]+)=y$', baseline, re.M)
             if re.fullmatch(r'(?:luci-(?:app|i18n)-[a-z0-9+.-]+|gwrt-[a-z0-9+.-]+|daed(?:-[a-z0-9+.-]+)?)', name)}

# CS-02/CS-02-GWRT2 不带 gecoosac（用户要求删除），从 SS-01 继承的应用
# 基线中剔除 gecoosac 相关包，避免校验报 missing。
_GECOSOS_PKGS = {'gecoosac', 'luci-app-gecoosac', 'luci-i18n-gecoosac-zh-cn'}

# CS-02/CS-02-GWRT2 用 Honk 替代代理插件：从 SS-01 继承基线中剔除的代理包。
# 注意 v2ray-geoip/v2ray-geosite 不在此列：Honk 的 Makefile 依赖它们提供 dat。
_CS02_PROXY_PKGS = {
    'daed', 'daed-geoip', 'daed-geosite',
    'luci-app-daed', 'luci-i18n-daed-zh-cn',
    'luci-app-openclash', 'luci-i18n-openclash-zh-cn',
    'luci-app-passwall', 'luci-i18n-passwall-zh-cn',
    'luci-app-homeproxy', 'luci-i18n-homeproxy-zh-cn',
    'sing-box', 'xray-core',
}

# Honk 运行时依赖（kernel BTF + TC-bpf/NFQUEUE 数据面）
_HONK_KMODS = {
    'kmod-sched-core', 'kmod-sched-bpf', 'kmod-veth', 'kmod-nft-core',
    'kmod-nft-queue', 'kmod-nfnetlink-queue', 'kmod-nf-conntrack',
}
# CS-02 走 "有线 DSA PPE/EDMA + 无线 NSS 固件"（canon ppe-nss 方案）：
# QSDK 的 nss-dp/nss-drv/ecm/ssdk 全部不入镜，只要 PPE/EDMA 与 nss-wifi-drv。
_WIRED_PPE_PKGS = {'kmod-qca-edma', 'kmod-qca-ppe'}
_WIFI_NSS_PKGS = {'nss-firmware', 'nss-firmware-ipq60xx', 'kmod-nss-wifi-drv'}
_QSDK_NSS_PKGS = {
    'kmod-qca-nss-dp', 'kmod-qca-nss-drv', 'kmod-qca-nss-drv-bridge-mgr',
    'kmod-qca-nss-drv-vlan-mgr', 'kmod-qca-nss-ecm', 'kmod-qca-ssdk',
}
# 用户要求 NSS+PPE 同镜像（SS-01 有线走 NSS，保留原集合）
_NSS_PKGS = {
    'nss-firmware', 'nss-firmware-ipq60xx', 'kmod-qca-nss-dp', 'kmod-qca-nss-drv',
    'kmod-qca-nss-drv-bridge-mgr', 'kmod-qca-nss-drv-vlan-mgr', 'kmod-qca-nss-ecm',
    'kmod-qca-ssdk',
}

def requirements(device):
    required, forbidden = set(), set()
    if args.preset in jdc_presets:
        req = ss01_apps | {'sgdisk'}
        if args.preset in ('cs02', 'cs02-gwrt2'):
            # Honk 取代所有代理插件；gecoosac 不入镜
            req -= _GECOSOS_PKGS | _CS02_PROXY_PKGS
            req |= {'honk', 'luci-app-honk', 'luci-lib-daeuniverse',
                    'vmlinux-btf-builtin', 'v2ray-geoip', 'v2ray-geosite'} | _HONK_KMODS
        else:
            req |= {'daed'}
        required |= req
        forbidden |= {
            'luci-app-homeproxy', 'luci-i18n-homeproxy-zh-cn',
            'luci-app-openclash', 'luci-i18n-openclash-zh-cn',
            'luci-app-passwall', 'luci-i18n-passwall-zh-cn',
            'sing-box', 'xray-core',
        }
        if args.preset in ('cs02', 'cs02-gwrt2'):
            forbidden |= _CS02_PROXY_PKGS
            required |= _WIRED_PPE_PKGS | _WIFI_NSS_PKGS
            forbidden |= _QSDK_NSS_PKGS
            if values.get('ATH11K_NSS_WIFI') != 'y':
                fail('CS-02 needs ATH11K_NSS_WIFI=y (wireless data plane in NSS)')
            if values.get('ATH11K_NSS_SUPPORT'):
                fail('CS-02 must not set the dead ATH11K_NSS_SUPPORT symbol')
            if values.get('KERNEL_DEBUG_INFO_BTF') != 'y':
                fail('Honk eBPF requires KERNEL_DEBUG_INFO_BTF')
        elif args.preset != 'ss01':
            required |= {'kmod-qca-edma', 'kmod-qca-ppe'}
            forbidden |= {'kmod-qca-nss-dp', 'kmod-qca-nss-drv', 'kmod-qca-nss-ecm',
                          'kmod-qca-nss-drv-bridge-mgr', 'kmod-qca-ssdk'}
    if values.get('EMMC_SUPPORT') == 'y' and 'gwrt-device-defaults' in packages:
        required.add('sgdisk')
    if board == 'airoha' and 'emmc' in device:
        required.add('sgdisk')
    if device in ('jdcloud_re-cs-02', 'jdcloud_re-cs-02-gwrt2'):
        required |= ahb | {'kmod-ath11k-pci', 'ath11k-firmware-ipq6018-ddwrt',
                           'ath11k-firmware-qcn9074-ddwrt', 'ipq-wifi-jdcloud_re-cs-02',
                           'athena-led', 'luci-app-athena-led'}
        forbidden |= {'ath11k-firmware-ipq6018', 'ath11k-firmware-qcn9074'}
    elif device == 'jdcloud_re-ss-01':
        required |= ahb | {'ath11k-firmware-ipq6018-ddwrt', 'ipq-wifi-jdcloud_re-ss-01',
                           'kmod-qca-nss-dp', 'kmod-qca-ssdk',
                           'gwrt-device-defaults', 'gwrt-mesh-apmode', 'gwrt-mesh-led',
                           'gwrt-agent', 'daed', 'luci-app-daed', 'luci-i18n-daed-zh-cn'}
        forbidden |= pci | {'ipq-wifi-jdcloud_re-cs-02', 'luci-app-athena-led',
                            'luci-app-homeproxy', 'luci-i18n-homeproxy-zh-cn'}
    elif device in ('jdcloud_re-cs-06', 'xiaomi_be6500'):
        required |= ath12k | {'ipq-wifi-' + device}
        forbidden |= ahb - {'wpad-openssl'}
        other = 'xiaomi_be6500' if device == 'jdcloud_re-cs-06' else 'jdcloud_re-cs-06'
        forbidden.add('ipq-wifi-' + other)
    elif device == 'lunzn_fastrhino-r68s':
        # RK3568 eMMC router: 2x 2.5G RTL8125 (PCIe) + 2x 1G GMAC.
        # Plugin set follows SS-01, drivers are the R68S's own.
        required |= {'kmod-r8125', 'sgdisk', 'daed', 'luci-app-daed',
                     'gwrt-device-defaults', 'gwrt-mesh-apmode', 'gwrt-mesh-led',
                     'gwrt-agent'}
        forbidden |= {'luci-app-passwall', 'luci-i18n-passwall-zh-cn',
                      'kmod-ath11k', 'kmod-ath11k-ahb', 'kmod-ath12k',
                      'kmod-qca-nss-drv', 'kmod-qca-ssdk', 'kmod-r8169'}
    elif device in ('jdcloud_re-cs-07', 'jdcloud_re-cs-08', 'clx_s20m'):
        forbidden |= radio_packages
        forbidden.add('wpad-openssl')
        if device == 'jdcloud_re-cs-07':
            forbidden |= {'kmod-cfg80211', 'kmod-mac80211', 'kmod-ath', 'iw',
                          'wifi-scripts', 'hostapd-common', 'wireless-regdb',
                          'athena-led', 'luci-app-athena-led'}
    elif args.preset in ('mt7981', 'mt7986'):
        soc = args.preset
        required |= {'kmod-mt7915e', 'kmod-' + soc + '-firmware', soc + '-wo-firmware', 'wpad-openssl'}
        if args.preset == 'mt7986' and device == 'clx_s20p':
            required.add('kmod-nvme')
    return required, forbidden

# Per-device rootfs selects default drivers as modules for the image builder.
# They still must exist in the config; each final manifest must contain them.
for device in devices:
    required, forbidden = requirements(device)
    check_packages(packages, required, forbidden if len(devices) == 1 else (), 'config/' + device)

if 'jdcloud_re-ss-01' in devices:
    flock_option = 'BUSYBOX_CONFIG_FLOCK' if values.get('BUSYBOX_CUSTOM') == 'y' else 'BUSYBOX_DEFAULT_FLOCK'
    if values.get(flock_option) != 'y' and 'flock' not in packages:
        fail('SS-01 deferred wireless defaults require the flock applet or package')
    dts = (ROOT / 'target/linux/qualcommax/dts/ipq6000-re-ss-01.dts').read_text()
    if '#include "ipq6018-ess-nss.dtsi"' not in dts:
        fail('SS-01 requires the NSS/SSDK Ethernet DTS, matching kmod-qca-nss-dp')
    for port, label in ((2, 'lan1'), (3, 'lan2'), (4, 'lan3'), (5, 'wan')):
        node = re.search(r'&dp' + str(port) + r'\s*\{([^}]+)\}', dts, re.S)
        if not node or not re.search(r'status\s*=\s*"okay"', node.group(1)) or not re.search(
                r'label\s*=\s*"' + label + r'"', node.group(1)):
            fail('SS-01 Ethernet mapping must enable dp' + str(port) + '=' + label)

if args.preset in ('mt7981', 'mt7986'):
    image = (ROOT / 'target/linux/mediatek/image/filogic.mk').read_text()
    blocks = dict(re.findall(r'^define Device/([^\n]+)\n(.*?)^endef', image, re.M | re.S))
    def expand(name, seen=()):
        if name in seen:
            raise ValueError('recursive Device/' + name)
        block = blocks.get(name, '')
        inherited = ''.join(expand(parent, seen + (name,)) for parent in re.findall(r'\$\(call Device/([^),]+)', block))
        return inherited + '\n' + block
    for device in devices:
        block = expand(device)
        identifiers = re.findall(r'^\s*(?:SOC|DEVICE_DTS)\s*:?=\s*(.+)', block, re.M)
        if not any(args.preset in ident for ident in identifiers):
            fail('Device/' + device + ' does not identify ' + args.preset + ' in its DTS/SOC')
    if args.preset == 'mt7981' and 'mt7981_eeprom_mt7976_dbdc.bin' not in (ROOT / 'package/kernel/mt76/Makefile').read_text():
        fail('MT7981 fallback EEPROM missing from mt76 firmware install recipe')
    if 'clx_s20m' in devices:
        dts = (ROOT / 'target/linux/mediatek/dts/mt7986a-clx-s20m.dts').read_text()
        for node in (r'&wifi\s*', r'gmac1:\s*mac@1\s*'):
            if not re.search(node + r'\{[^}]*status\s*=\s*"disabled"', dts, re.S):
                fail('S20M must disable WiFi and the external 2.5G MAC')

if args.preset in ('cs06', 'be6500') and values.get('PACKAGE_MAC80211_DEBUGFS') != 'y':
    fail('ath12k PPE-DS requires MAC80211_DEBUGFS')
if args.preset == 'mt7981':
    for option in ('PACKAGE_MAC80211_DEBUGFS', 'PACKAGE_MAC80211_MESH'):
        if values.get(option) != 'y':
            fail('MT7981 WiFi validation requires ' + option)
if args.preset in jdc_presets:
    image = (ROOT / 'target/linux/qualcommax/image/ipq60xx.mk').read_text()
    blocks = dict(re.findall(r'^define Device/([^\n]+)\n(.*?)^endef', image, re.M | re.S))
    for device in devices:
        block = blocks.get(device, '')
        size = re.search(r'^\s*KERNEL_SIZE\s*:?=\s*([^\s]+)', block, re.M)
        if not size or size.group(1) != '12288k':
            fail('Device/' + device + ' must retain its recorded 12288k JDC layout')
if 'daed' in packages:
    check_packages(packages, {'kmod-sched-bpf', 'kmod-xdp-sockets-diag'}, (), 'daed')
    if values.get('aarch64') != 'y':
        fail('the selected daed runtime build requires aarch64')
    if values.get('KERNEL_DEBUG_INFO_BTF') != 'y' and 'vmlinux-btf' not in packages:
        fail('daed needs kernel BTF or vmlinux-btf')

# Honk 是 CS-02/CS-02-GWRT2 的唯一代理引擎：仍需 kernel BTF 做 CO-RE relocation；
# vmlinux-btf-builtin 提供 vmlinux-btf 虚拟包。
if 'honk' in packages:
    if values.get('KERNEL_DEBUG_INFO_BTF') != 'y' and 'vmlinux-btf' not in packages:
        fail('honk needs kernel BTF or vmlinux-btf')
    check_packages(packages, _HONK_KMODS, (), 'honk')

if args.manifests:
    manifests = list(args.manifests.rglob('*.manifest'))
    profiles_file = next(args.manifests.rglob('profiles.json'), None)
    profiles = {}
    if profiles_file:
        profiles = json.loads(profiles_file.read_text()).get('profiles', {})
    for device in devices:
        matching = [m for m in manifests if m.name.endswith('-' + device + '.manifest')]
        required, forbidden = requirements(device)
        # Reject radio packages even if a config forgot to select them.
        if device in ('jdcloud_re-cs-07', 'jdcloud_re-cs-08', 'clx_s20m'):
            forbidden |= {p for p in packages if p.startswith(('kmod-ath11k', 'ath11k-firmware-', 'kmod-ath12k', 'ath12k-firmware-', 'kmod-mt79'))}

        if matching:
            for manifest in matching:
                installed = {line.split()[0] for line in manifest.read_text().splitlines() if line.strip()}
                check_packages(installed, required, forbidden, manifest.name)
                if 'daed' in packages:
                    check_packages(installed, {'daed', 'kmod-sched-bpf'}, (), manifest.name)
            continue

        # Multi-profile targets share a rootfs manifest; profiles.json records
        # each device's built images and package additions/removals.
        profile = profiles.get(device)
        if not profile:
            fail('no image manifest or profiles.json entry produced for ' + device)
            continue
        images = profile.get('images', [])
        if not images:
            fail('no firmware images recorded for ' + device)
            continue
        for image in images:
            if not (profiles_file.parent / image['name']).is_file():
                fail('image listed for ' + device + ' is missing: ' + image['name'])

        base_manifests = [m for m in manifests if m not in matching]
        if not base_manifests:
            fail('no shared package manifest produced for ' + device)
            continue
        installed = {line.split()[0] for manifest in base_manifests
                     for line in manifest.read_text().splitlines() if line.strip()}
        device_packages = set(profile.get('device_packages', []))
        installed -= {p[1:] for p in device_packages if p.startswith('-')}
        installed |= {p for p in device_packages if not p.startswith('-')}
        check_packages(installed, required, forbidden, device)
        if 'daed' in packages:
            check_packages(installed, {'daed', 'kmod-sched-bpf'}, (), device)

if errors:
    raise SystemExit('\n'.join('FAIL: ' + error for error in errors))
print('PASS: ' + args.preset + ': ' + ', '.join(devices) + ('; final manifests verified' if args.manifests else '; drivers and firmware selected'))
