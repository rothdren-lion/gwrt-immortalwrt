#!/usr/bin/env python3
"""Verify SS-01's shipped CSS, Ethernet DTB/modules, and factory layout."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise SystemExit('FAIL: ' + message)


def fdt_nodes(data):
    magic, total, position, strings = struct.unpack_from('>4I', data)
    require(magic == 0xd00dfeed and total <= len(data), 'invalid FIT/DTB')
    nodes, stack = {}, []
    while position < total:
        token, = struct.unpack_from('>I', data, position)
        position += 4
        if token == 1:
            end = data.index(b'\0', position)
            stack.append(data[position:end].decode())
            position = (end + 4) & ~3
            nodes['/' + '/'.join(stack[1:])] = {}
        elif token == 2:
            stack.pop()
        elif token == 3:
            size, name_offset = struct.unpack_from('>2I', data, position)
            position += 8
            name_start = strings + name_offset
            name = data[name_start:data.index(b'\0', name_start)].decode()
            nodes['/' + '/'.join(stack[1:])][name] = data[position:position + size]
            position = (position + size + 3) & ~3
        elif token == 9:
            return nodes
        else:
            require(token == 4, 'unexpected FDT token')
    raise SystemExit('FAIL: incomplete FDT')


def enabled(node):
    return node.get('status', b'okay\0') in (b'okay\0', b'ok\0')


def verify_dtb(kernel):
    images = fdt_nodes(kernel)
    blobs = [node['data'] for name, node in images.items()
             if name.startswith('/images/') and node.get('type') == b'flat_dt\0']
    require(len(blobs) == 1, 'expected one embedded SS-01 DTB')
    nodes = fdt_nodes(blobs[0])
    require(nodes['/'].get('model') == b'JDCloud RE-SS-01\0', 'wrong DTB model')
    require(b'jdcloud,re-ss-01' in nodes['/'].get('compatible', b'').split(b'\0'), 'wrong DTB compatible')
    gcc = [node for node in nodes.values()
           if b'qcom,gcc-ipq6018' in node.get('compatible', b'').split(b'\0')]
    require(len(gcc) == 1 and gcc[0].get('clock-names') == b'xo\0sleep_clk\0',
            'GCC must use SSDK dynamic UNIPHY parents without fixed clock inputs')
    require(len(gcc[0].get('clocks', b'')) == 8, 'GCC must retain only XO/sleep phandles')
    for compatible in (b'qcom,ess-switch-ipq60xx', b'qcom,edma'):
        matches = [node for node in nodes.values()
                   if compatible in node.get('compatible', b'').split(b'\0') and enabled(node)]
        require(len(matches) == 1, 'missing enabled ' + compatible.decode())
    for port, label in ((2, 'lan1'), (3, 'lan2'), (4, 'lan3'), (5, 'wan')):
        matches = [node for name, node in nodes.items()
                   if name.rsplit('/', 1)[-1] == 'dp' + str(port)]
        require(len(matches) == 1, 'missing unique dp port: ' + label)
        node = matches[0]
        require(node.get('compatible') == b'qcom,nss-dp\0' and enabled(node)
                and node.get('label') == label.encode() + b'\0', 'incorrect dp port: ' + label)
    print('PASS embedded DTB: JDCloud RE-SS-01; ESS, EDMA, dp2=lan1 dp3=lan2 dp4=lan3 dp5=wan')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', type=Path)
    args = parser.parse_args()
    profiles = json.loads((args.target / 'profiles.json').read_text())['profiles']
    require(set(profiles) == {'jdcloud_re-ss-01'}, 'unexpected device profiles')
    images = profiles['jdcloud_re-ss-01']['images']
    selected = {image['type']: args.target / image['name'] for image in images
                if image['type'] in ('sysupgrade', 'factory')}
    require(set(selected) == {'sysupgrade', 'factory'}, 'missing factory/sysupgrade image')
    for image in images:
        if image['type'] not in selected:
            continue
        path = args.target / image['name']
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        require(digest == image['sha256'], 'image SHA256 mismatch: ' + path.name)
        print('PASS image SHA256:', digest, path.name)
    with tempfile.TemporaryDirectory(prefix='gwrt-ss01-image-') as temp:
        rootfs = Path(temp) / 'root.squashfs'
        with tarfile.open(selected['sysupgrade']) as archive:
            kernels = [m for m in archive.getmembers() if m.isfile() and m.name.endswith('/kernel')]
            roots = [m for m in archive.getmembers() if m.isfile() and m.name.endswith('/root')]
            require(len(kernels) == len(roots) == 1, 'invalid sysupgrade members')
            kernel = archive.extractfile(kernels[0]).read()
            rootfs.write_bytes(archive.extractfile(roots[0]).read())
        block = re.search(r'^define Device/jdcloud_re-ss-01\n(.*?)^endef',
                          (ROOT / 'target/linux/qualcommax/image/ipq60xx.mk').read_text(), re.M | re.S).group(1)
        size = re.search(r'KERNEL_SIZE\s*:=\s*(\d+)k', block)
        require(size is not None and size.group(1) == '12288', 'SS-01 must retain its physical 12M HLOS layout')
        limit = int(size.group(1)) * 1024
        require(len(kernel) <= limit, 'kernel exceeds HLOS layout')
        with selected['factory'].open('rb') as factory:
            require(factory.read(len(kernel)) == kernel, 'factory kernel differs from sysupgrade')
            factory.seek(limit)
            require(factory.read(4) == b'hsqs', 'wrong factory rootfs offset')
        print(f'PASS layout: KERNEL_SIZE={size.group(1)}k; kernel={len(kernel)} rootfs={rootfs.stat().st_size}')
        verify_dtb(kernel)
        candidates = [ROOT / 'staging_dir/host/bin/unsquashfs4',
                      ROOT / 'staging_dir/host/bin/unsquashfs']
        unsquashfs = next((str(path) for path in candidates if path.is_file()),
                         shutil.which('unsquashfs'))
        require(unsquashfs is not None, 'missing host unsquashfs4/unsquashfs')
        print('Using squashfs reader:', unsquashfs)
        def read_file(name):
            return subprocess.check_output([str(unsquashfs), '-cat', str(rootfs), name])
        theme = ROOT / 'gwrt-theme-V3/theme/luci-theme-gwrt'
        checks = {'www/luci-static/gwrt/css/cascade.css': 'htdocs/luci-static/gwrt/css/cascade.css',
                  'usr/libexec/gwrt-socinfo': 'root/usr/libexec/gwrt-socinfo'}
        template = 'usr/share/ucode/luci/template/'
        for name in ('header', 'header_login', 'footer', 'footer_login'):
            checks[template + 'themes/gwrt/' + name + '.ut'] = 'root/' + template + 'themes/gwrt/' + name + '.ut'
        checks[template + 'admin_status/index_gwrt.ut'] = 'root/' + template + 'admin_status/index_gwrt.ut'
        for name in ('gwrt-runtime-dir', 'gwrt-clients-dump', 'gwrt-coremark', 'gwrt-ota'):
            checks['usr/libexec/' + name] = 'root/usr/libexec/' + name
        for name in ('clients.sh', 'clients-merge.awk'):
            checks['usr/share/gwrt/' + name] = 'root/usr/share/gwrt/' + name
        checks['usr/share/rpcd/acl.d/luci-theme-gwrt.json'] = 'root/usr/share/rpcd/acl.d/luci-theme-gwrt.json'
        for installed, source in checks.items():
            content = read_file(installed)
            require(content == (theme / source).read_bytes(), 'packaged theme differs: ' + installed)
            print('PASS packaged file:', hashlib.sha256(content).hexdigest(), installed)
        require(b'qca-nss-dp' in read_file('etc/modules.d/31-qca-nss-dp'), 'missing dataplane autoload')
        listing = subprocess.check_output([str(unsquashfs), '-ll', str(rootfs)], text=True)
        manifests = list(args.target.glob('*.manifest'))
        require(re.search(r'/qca-nss-dp\.ko(?:\s|$|\.)', listing), 'missing dataplane module')
        require(re.search(r'/qca-ssdk\.ko(?:\s|$|\.)', listing), 'missing SSDK module')
        # IPQ60xx uses ZWRT EasyMesh instead of the legacy wifiroam overlay.
        # Check the files installed by zte-meshd and luci-app-zte-mesh, including
        # the ath11k backend used by SS-01; offline wifiroam APKs must stay absent.
        mesh_files = {
            'etc/uci-defaults/95_gwrt-wifi-defaults': 'first-boot wireless defaults',
            'usr/libexec/gwrt-ss01-firstboot': 'SS-01 deferred first-boot worker',
            'etc/config/zte_mesh': 'EasyMesh configuration',
            'etc/uci-defaults/96_zte-mesh-defaults': 'EasyMesh migration defaults',
            'etc/uci-defaults/99-zte-meshd-sync': 'EasyMesh synchronization defaults',
            'etc/init.d/zte-meshd': 'EasyMesh service',
            'usr/sbin/zte-meshd': 'EasyMesh daemon',
            'usr/libexec/zte-mesh/zte-mesh-survey.uc': 'EasyMesh survey helper',
            'usr/libexec/zte-mesh/zte-mesh-transport': 'EasyMesh transport',
            'usr/libexec/zte-mesh/zte-mesh-upgrade': 'EasyMesh upgrade helper',
            'usr/share/zte-mesh/backends/ath11k.uc': 'EasyMesh ath11k backend',
            'usr/share/zte-mesh/protocols/registry.uc': 'EasyMesh protocol registry',
            'usr/share/zte-mesh/protocols/l2_generic.uc': 'EasyMesh L2 protocol',
            'etc/hotplug.d/button/10-zte-mesh-wps': 'EasyMesh WPS button hook',
            'etc/rc.wps/10-zte-mesh': 'EasyMesh WPS dispatcher',
            'usr/share/rpcd/ucode/luci.zte_mesh': 'EasyMesh LuCI RPC backend',
            'usr/share/luci/menu.d/luci-app-zte-mesh.json': 'EasyMesh LuCI menu',
            'usr/share/rpcd/acl.d/luci-app-zte-mesh.json': 'EasyMesh LuCI ACL',
            'www/luci-static/resources/view/zte-mesh/overview.js': 'EasyMesh LuCI page',
        }
        for installed, label in mesh_files.items():
            require(re.search(r'/' + re.escape(installed) + r'\s*$', listing, re.M),
                    'missing ' + label + ': ' + installed)
        for installed in ('etc/uci-defaults/96_gwrt-preset-apk',
                          'etc/uci-defaults/97_gwrt-wifiroam-defaults',
                          'usr/libexec/gwrt-wifiroam-autopair',
                          'usr/share/gwrt/wifiroam/wifiroamd.uc',
                          'usr/libexec/gwrt-mesh-apmode',
                          'usr/libexec/gwrt-mesh-led'):
            require(not re.search(r'/' + re.escape(installed) + r'\s*$', listing, re.M),
                    'legacy wifiroam/mesh file is still packaged: ' + installed)
        # Assert the packaged scripts match the sources tested before the build.
        firstboot_sources = {
            'etc/uci-defaults/95_gwrt-wifi-defaults': 'package/gwrt-device-defaults/files/95_gwrt-wifi-defaults',
            'usr/libexec/gwrt-ssid-name': 'package/gwrt-device-defaults/files/gwrt-ssid-name',
            'usr/libexec/gwrt-ss01-firstboot': 'package/gwrt-device-defaults/files/gwrt-ss01-firstboot',
            'etc/hotplug.d/ieee80211/10-wifi-detect': 'package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect',
            'etc/hotplug.d/ieee80211/30-gwrt-ssid-name': 'gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/hotplug.d/ieee80211/30-gwrt-ssid-name',
            'etc/init.d/gwrt-caldata': 'target/linux/qualcommax/ipq60xx/base-files/etc/init.d/gwrt-caldata',
            'etc/uci-defaults/96_zte-mesh-defaults': 'package/zte-meshd/files/96_zte-mesh-defaults',
            'etc/uci-defaults/99-zte-meshd-sync': 'package/zte-meshd/files/99-zte-meshd-sync',
            'etc/init.d/zte-meshd': 'package/zte-meshd/files/zte-meshd.init',
            'usr/sbin/zte-meshd': 'package/zte-meshd/files/zte-meshd.uc',
            'usr/libexec/zte-mesh/zte-mesh-survey.uc': 'package/zte-meshd/files/zte-mesh-survey.uc',
            'usr/share/zte-mesh/backends/ath11k.uc': 'package/zte-meshd/files/backends/ath11k.uc',
            'usr/share/zte-mesh/protocols/registry.uc': 'package/zte-meshd/files/protocols/registry.uc',
            'usr/share/zte-mesh/protocols/l2_generic.uc': 'package/zte-meshd/files/protocols/l2_generic.uc',
            'usr/share/rpcd/ucode/luci.zte_mesh': 'package/luci-app-zte-mesh/root/usr/share/rpcd/ucode/luci.zte_mesh',
        }
        for installed, source in firstboot_sources.items():
            require(read_file(installed) == (ROOT / source).read_bytes(),
                    'packaged first-boot script differs: ' + installed)
        manifest_text = '\n'.join(p.read_text() for p in manifests)
        runtime_version = b'daed-4d6a433_wing-dc50308_core-5db27a0-gwrt-runtime1'
        require(read_file('usr/share/daed/gwrt-runtime-version').strip() == runtime_version,
                'wrong daed runtime repair marker')
        daemon = read_file('usr/bin/daed')
        require(daemon[:6] == b'\x7fELF\x02\x01' and struct.unpack_from('<H', daemon, 18)[0] == 183,
                'daed must be an aarch64 ELF executable')
        require(runtime_version in daemon, 'daed executable does not contain the runtime repair version')
        require(re.search(r'^daed\s+-\s+2\.1\.1-r3\s*$', manifest_text, re.M),
                'wrong daed package release')
        for package in ('luci-app-daed', 'luci-i18n-daed-zh-cn', 'sgdisk'):
            require(re.search(r'^' + package + r'\s+-\s+', manifest_text, re.M),
                    'missing SS-01 package: ' + package)
        require(not re.search(r'^luci-(?:app-homeproxy|i18n-homeproxy-\S+)\s+-', manifest_text, re.M),
                'HomeProxy must be replaced by daed')
        require(not re.search(r'/etc/init\.d/homeproxy\s*$', listing, re.M), 'HomeProxy init script is still packaged')
        print('PASS SS-01 daed runtime1, HomeProxy replacement and sgdisk')
        for package in ('gwrt-agent', 'gwrt-device-defaults', 'zte-meshd', 'luci-app-zte-mesh'):
            require(re.search(r'^' + package + r'\s+-\s+', manifest_text, re.M),
                    'missing EasyMesh package in manifest: ' + package)
        print('PASS SS-01 packaged ZWRT EasyMesh stack and first-boot defaults')
        theme_makefile = (ROOT / 'package/gwrt-theme/luci-theme-gwrt/Makefile').read_text()
        theme_version = re.search(r'^PKG_VERSION:=(.+)$', theme_makefile, re.M).group(1).strip()
        theme_release = re.search(r'^PKG_RELEASE:=(.+)$', theme_makefile, re.M).group(1).strip()
        expected_theme = theme_version + '-r' + theme_release
        require(any(re.search(r'^luci-theme-gwrt\s+-\s+' + re.escape(expected_theme) + r'\s*$',
                              p.read_text(), re.M) for p in manifests),
                'wrong theme package release; expected ' + expected_theme)
        print('PASS SS-01 packaged theme ' + expected_theme + ' and Ethernet modules')


if __name__ == '__main__':
    main()
