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

# These presets put their per-board drivers/firmware into DEVICE_PACKAGES, so
# the image is only correct when the per-device rootfs is active. A global
# defconfig/selection step once dropped it silently (261214-06: HM2004-DU
# shipped without FTTR/EN8811H/USB3 while every image shared one rootfs).
if args.preset in {'an758x', 'an7583', 'mt7981', 'mt7986', 'tyfza1'} \
        and values.get('TARGET_PER_DEVICE_ROOTFS') != 'y':
    errors.append('CONFIG_TARGET_PER_DEVICE_ROOTFS must be y for ' + args.preset
                  + ' (otherwise every DEVICE_PACKAGES entry is dropped)')

def fail(message):
    errors.append(message)

# Frame Engine / PLL monitoring needs /dev/mem + busybox devmem. The hidden
# BUSYBOX_DEFAULT symbol (and sometimes KERNEL_DEVMEM) is reset by the final
# `make defconfig`; gwrt-an758x-postdefconfig.sh re-applies them right after it.
if args.preset in ('an758x', 'an7583'):
    for option in ('KERNEL_DEVMEM', 'BUSYBOX_DEFAULT_DEVMEM'):
        if values.get(option) != 'y':
            fail('CONFIG_' + option + '=y is required for ' + args.preset
                 + ' (run scripts/gwrt-an758x-postdefconfig.sh after make defconfig)')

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
daed_presets = jdc_presets | {'cs06', 'cs08', 'be6500', 'r68s'}
no_daed_presets = {'an758x', 'an7583', 'tyfza1', 'xer5', 'sbe1v1k',
                   'mt7981', 'mt7986', 'cp02', 'pzl8', 'nezha',
                   'bdy-g98-direct', 'bdy-g98-uefi'}
baseline = (ROOT / 'config.ss01-261101-01-nss').read_text()
ss01_apps = {name for name in re.findall(r'^CONFIG_PACKAGE_([^=]+)=y$', baseline, re.M)
             if re.fullmatch(r'(?:luci-(?:app|i18n)-[a-z0-9+.-]+|gwrt-[a-z0-9+.-]+|daed(?:-[a-z0-9+.-]+)?)', name)}

def _image_makefile_blocks():
    blocks = {}
    image_dir = ROOT / 'target/linux' / board / 'image'
    if image_dir.is_dir():
        for path in sorted(image_dir.iterdir()):
            if not path.is_file():
                continue
            try:
                blocks.update(dict(re.findall(r'^define Device/([^\n]+)\n(.*?)^endef',
                                             path.read_text(), re.M | re.S)))
            except OSError:
                pass
    return blocks


_image_blocks = None


def _device_block(device):
    global _image_blocks
    if _image_blocks is None:
        _image_blocks = _image_makefile_blocks()

    def expand(name, seen=()):
        block = _image_blocks.get(name, '')
        inherited = ''.join(expand(parent, seen + (name,))
                            for parent in re.findall(r'\$\(call Device/([^),]+)', block)
                            if parent not in seen)
        return inherited + '\n' + block

    return expand(device)


def _dts_text(device, block):
    match = re.search(r'^\s*DEVICE_DTS\s*:?=\s*(\S+)', block, re.M)
    names = [match.group(1)] if match else [device]
    if not match and '_' in device:
        names.append(device.split('_', 1)[1])
    dts_dir = ROOT / 'target/linux' / board / 'dts'
    candidates = []
    if dts_dir.is_dir():
        files = sorted(dts_dir.glob('*.dts'))
        for name in names:
            candidates = [path for path in files
                          if path.stem == name or path.stem.endswith('-' + name)]
            if candidates:
                break
    seen = set()

    def read(path):
        if path in seen:
            return ''
        seen.add(path)
        try:
            text = path.read_text()
        except OSError:
            return ''
        for include in re.findall(r'#include\s+"([^"]+)"', text):
            child = path.parent / include
            if child.is_file():
                text += '\n' + read(child)
        return text

    return '\n'.join(read(path) for path in candidates)


def device_has_emmc(device):
    """Check the board, not the target.

    qualcommax/qualcommbe/mediatek declare the 'emmc' feature for the whole
    target, so CONFIG_EMMC_SUPPORT=y does not mean this board has eMMC.
    """
    block = _device_block(device)
    if 'Device/EmmcImage' in block:
        return True
    return bool(re.search(
        r'&(?:sdhc|sdhci|sdmmc|mmc)[\w-]*\s*\{[^}]*status\s*=\s*"okay"',
        _dts_text(device, block), re.S))


def requirements(device):
    required, forbidden = set(), set()
    # 除 cs06-minimal（诊断镜像不带主题/仪表盘）外，所有机型都要能跑 CoreMark：
    # 主题首页的 CM 值由 /etc/coremark.sh 写 /etc/bench.log，coremark 包是唯一来源。
    if args.preset != 'cs06-minimal':
        required.add('coremark')
    if args.preset in jdc_presets:
        required |= ss01_apps | {'daed', 'sgdisk'}
        forbidden |= {'luci-app-homeproxy', 'luci-i18n-homeproxy-zh-cn'}
        if args.preset != 'ss01':
            required |= {'kmod-qca-edma', 'kmod-qca-ppe'}
            forbidden |= {'kmod-qca-nss-dp', 'kmod-qca-nss-drv', 'kmod-qca-nss-ecm',
                          'kmod-qca-nss-drv-bridge-mgr', 'kmod-qca-ssdk'}
    if values.get('EMMC_SUPPORT') == 'y' and 'gwrt-device-defaults' in packages \
            and device_has_emmc(device):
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
            # wifi-scripts is not a radio driver: gwrt-device-defaults (and the
            # GWRT themes) depend on gwrt-wifi-defaults, which depends on it.
            # CS-07 has no radio, so it is inert; drivers/firmware/wpad stay out.
            forbidden |= {'kmod-cfg80211', 'kmod-mac80211', 'kmod-ath', 'iw',
                          'hostapd-common', 'wireless-regdb',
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
if args.preset in daed_presets:
    check_packages(packages, {'daed', 'luci-app-daed', 'kmod-sched-bpf', 'kmod-xdp-sockets-diag'}, (), 'daed')
    if values.get('KERNEL_XDP_SOCKETS') != 'y':
        fail('daed requires CONFIG_KERNEL_XDP_SOCKETS=y (otherwise defconfig silently drops daed)')
    if values.get('aarch64') != 'y':
        fail('the selected daed runtime build requires aarch64')
    if values.get('KERNEL_DEBUG_INFO_BTF') != 'y' and 'vmlinux-btf' not in packages:
        fail('daed needs kernel BTF or vmlinux-btf')
elif args.preset in no_daed_presets:
    check_packages(packages, (), {'daed', 'luci-app-daed'}, 'daed')
else:
    fail('no daed package expectation defined for preset ' + args.preset)

if args.manifests:
    manifests = list(args.manifests.rglob('*.manifest'))
    profiles_file = next(args.manifests.rglob('profiles.json'), None)
    profiles = {}
    if profiles_file:
        profiles = json.loads(profiles_file.read_text()).get('profiles', {})
    for device in devices:
        matching = [m for m in manifests if m.name.endswith('-' + device + '.manifest')]
        required, forbidden = requirements(device)
        # AN7581/AN7583 images mix per-board drivers, USB3 and the FTTR stack via
        # DEVICE_PACKAGES; check the built manifest, not only the .config.
        if args.preset in ('an758x', 'an7583'):
            required |= {'luci-app-harbor-file', 'luci-app-ttyd', 'ttyd',
                         'zte-meshd', 'luci-app-zte-mesh'}
            # 旧 wifiroam 漫游由 ZWRT EasyMesh 取代，an7581 镜像不再携带。
            forbidden |= {'wifiroam', 'luci-app-wifiroam', 'luci-i18n-wifiroam-zh-cn',
                          'gwrt-wifiroam-v5', 'gwrt-mesh-apmode', 'gwrt-mesh-led'}
            fttr = {'kmod-h3c-fmcs', 'h3c-fmcs-firmware', 'openwrt-fttr', 'luci-app-fttr',
                    'luci-i18n-fttr-zh-cn'}
            if device == 'h3c_hm2004-du':
                required |= fttr | {'kmod-phy-airoha-en8811h', 'airoha-en8811h-firmware',
                                    'kmod-libphy', 'kmod-usb3'}
            else:
                forbidden |= fttr
        # Reject radio packages even if a config forgot to select them.
        if device in ('jdcloud_re-cs-07', 'jdcloud_re-cs-08', 'clx_s20m'):
            forbidden |= {p for p in packages if p.startswith(('kmod-ath11k', 'ath11k-firmware-', 'kmod-ath12k', 'ath12k-firmware-', 'kmod-mt79'))}

        if matching:
            for manifest in matching:
                installed = {line.split()[0] for line in manifest.read_text().splitlines() if line.strip()}
                check_packages(installed, required, forbidden, manifest.name)
                if args.preset in daed_presets:
                    check_packages(installed, {'daed', 'luci-app-daed', 'kmod-sched-bpf'}, (), manifest.name)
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
        if args.preset in daed_presets:
            check_packages(installed, {'daed', 'luci-app-daed', 'kmod-sched-bpf'}, (), device)

if errors:
    raise SystemExit('\n'.join('FAIL: ' + error for error in errors))
print('PASS: ' + args.preset + ': ' + ', '.join(devices) + ('; final manifests verified' if args.manifests else '; drivers and firmware selected'))
