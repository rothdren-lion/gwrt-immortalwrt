#!/usr/bin/env python3
from pathlib import Path
import re, sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'config.ss01-261101-01-nss'
DEVICES = [
    'jdcloud_re-ss-01','jdcloud_re-cs-07','jdcloud_re-cs-02','jdcloud_re-cs-02-gwrt2','link_nn6000-v2','redmi_ax5-jdcloud',
]
NSS_PACKAGES = ('kmod-qca-nss-dp','kmod-qca-nss-drv','kmod-qca-nss-drv-bridge-mgr','kmod-qca-nss-drv-vlan-mgr','kmod-qca-nss-ecm','kmod-qca-ssdk','nss-eip-firmware','nss-firmware','nss-firmware-ipq60xx','luci-app-ecm')
PER_DEVICE = {
    'jdcloud_re-ss-01': (*NSS_PACKAGES,'ipq-wifi-jdcloud_re-ss-01'),
    'jdcloud_re-cs-07': ('-kmod-qca-nss-ecm','-kmod-qca-nss-drv','-kmod-qca-nss-drv-bridge-mgr','kmod-qca-ppe','kmod-qca-edma'),
    'jdcloud_re-cs-02': ('-kmod-qca-nss-ecm','-kmod-qca-nss-drv','-kmod-qca-nss-drv-bridge-mgr','ipq-wifi-jdcloud_re-cs-02','ath11k-firmware-ipq6018-ddwrt','ath11k-firmware-qcn9074-ddwrt','kmod-ath11k-pci','luci-app-athena-led','luci-i18n-athena-led-zh-cn','kmod-qca-ppe','kmod-qca-edma'),
    'jdcloud_re-cs-02-gwrt2': ('-kmod-qca-nss-ecm','-kmod-qca-nss-drv','-kmod-qca-nss-drv-bridge-mgr','ipq-wifi-jdcloud_re-cs-02','ath11k-firmware-ipq6018-ddwrt','ath11k-firmware-qcn9074-ddwrt','kmod-ath11k-pci','luci-app-athena-led','luci-i18n-athena-led-zh-cn','kmod-qca-ppe','kmod-qca-edma'),
    'link_nn6000-v2': ('-kmod-qca-nss-ecm','-kmod-qca-nss-drv','-kmod-qca-nss-drv-bridge-mgr','ipq-wifi-link_nn6000','kmod-fs-f2fs','f2fs-tools','kmod-qca-ppe','kmod-qca-edma'),
    'redmi_ax5-jdcloud': (*NSS_PACKAGES,'ipq-wifi-redmi_ax5-jdcloud'),
}

def set_value(source, name, value):
    line = f'# CONFIG_{name} is not set' if value is None else f'CONFIG_{name}={value}'
    pattern = re.compile(rf"^(?:CONFIG_{re.escape(name)}=.*|# CONFIG_{re.escape(name)} is not set)$", re.M)
    source, count = pattern.subn(line, source)
    if not count: source += line + '\n'
    return source

def drop_value(source, name):
    pattern = re.compile(rf"^(?:CONFIG_{re.escape(name)}=.*|# CONFIG_{re.escape(name)} is not set)\n", re.M)
    return pattern.sub('', source)

args=sys.argv[1:]
version=args[0] if args and not args[0].startswith('--') else '261228-02'
devices=list(DEVICES)
for i,a in enumerate(args):
    if a=='--devices' and i+1 < len(args): devices=[x.strip() for x in args[i+1].split(',') if x.strip()]
source=SOURCE.read_text()
for name in ('luci-app-gwrt-hosts','luci-theme-gwrt','gwrt-eqos','gwrt-wifi-defaults','gwrt-device-defaults','gwrt-emmc-storage','honk','luci-app-honk','luci-lib-daeuniverse','vmlinux-btf-builtin','relayd','luci-proto-relay','iperf3'):
    source=set_value(source,'PACKAGE_'+name,'y')
# theme uses gwrt-eqos; avoid conflict with luci-app-eqos
for name in ('luci-app-eqos','luci-i18n-eqos-zh-cn'):
    source=set_value(source,'PACKAGE_'+name,None)
for name in ('KERNEL_DEBUG_INFO','KERNEL_DEBUG_INFO_BTF','KERNEL_DEBUG_INFO_BTF_MODULES','KERNEL_CGROUP_BPF','KERNEL_XDP_SOCKETS'):
    source=set_value(source,name,'y')
source=set_value(source,'KERNEL_DEBUG_INFO_REDUCED',None)
for name in ('PACKAGE_kmod-sched-core','PACKAGE_kmod-sched-bpf','PACKAGE_kmod-veth','PACKAGE_kmod-nft-core','PACKAGE_kmod-nft-queue','PACKAGE_kmod-nfnetlink-queue','PACKAGE_kmod-nf-conntrack','PACKAGE_libnetfilter-queue','PACKAGE_libnfnetlink','PACKAGE_libmnl'):
    source=set_value(source,'PACKAGE_'+name,'y')
source=set_value(source,'TARGET_MULTI_PROFILE','y'); source=set_value(source,'TARGET_PER_DEVICE_ROOTFS','y')
source=set_value(source,'TARGET_ALL_PROFILES',None); source=set_value(source,'TARGET_ROOTFS_INITRAMFS',None)
source=drop_value(source,'TARGET_PROFILE')
for symbol in re.findall(r'^CONFIG_(TARGET_(?:DEVICE_)?\S*DEVICE_\S+)=y$', source, re.M):
    if symbol == 'TARGET_PER_DEVICE_ROOTFS': continue
    source=set_value(source,symbol,None)
for device in devices: source=set_value(source,f'TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_{device}','y')
source=set_value(source,'PACKAGE_ipq-wifi-jdcloud_re-ss-01','m')
for name in re.findall(r'^CONFIG_PACKAGE_([^=]+)=y$', source, re.M):
    if name == 'kmod-nss-wifi-drv': source=set_value(source,'PACKAGE_'+name,None)
    elif name.startswith(('kmod-qca-nss','kmod-qca-ssdk','kmod-nss-','nss-firmware','nss-eip-firmware')): source=set_value(source,'PACKAGE_'+name,'m')
for name in ('kmod-qca-ppe','kmod-qca-edma'): source=set_value(source,'PACKAGE_'+name,'m')
for device, packages in PER_DEVICE.items():
    if device in devices: source=set_value(source,f'TARGET_DEVICE_PACKAGES_qualcommax_ipq60xx_DEVICE_{device}','"' + ' '.join(packages) + '"')
source=set_value(source,'VERSION_DIST','"GWRT"'); source=set_value(source,'VERSION_NUMBER',f'"{version}"')
source=set_value(source,'PREINITOPT','y'); source=set_value(source,'TARGET_PREINIT_IP','"192.168.3.3"')
source=set_value(source,'TARGET_PREINIT_BROADCAST','"192.168.3.255"'); source=set_value(source,'OVERRIDE_PKGS','""'); source=set_value(source,'CS02_KERNEL_SIZE','"12288k"')
(ROOT/'.config').write_text(source)
print('ok',version,devices)
