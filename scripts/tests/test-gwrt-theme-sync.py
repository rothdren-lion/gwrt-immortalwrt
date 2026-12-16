#!/usr/bin/env python3
"""Exercise the real integration entry point in a disposable source tree."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
FULL = Path('package/gwrt-theme/luci-theme-gwrt')
NESTED = FULL / 'luci-theme-gwrt'
LITE = Path('package/gwrt-theme-lite/luci-theme-gwrt-lite')
ZTE = Path('zte-gwrt') / FULL
CSS = Path('htdocs/luci-static/gwrt/css/cascade.css')
PON_CSS = CSS.with_name('pon.css')
ACL = Path('root/usr/share/rpcd/acl.d/luci-theme-gwrt.json')
TEMPLATE = Path('root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut')
DEFAULTS = 'root/etc/uci-defaults/31_luci-theme-gwrt'
UCI = 'root/etc/config/gwrt'
FIRMWARE = 'root/usr/share/gwrt/firmware-version'


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value)


def test_prepare(package, version):
    # Run the actual LuCI package hook, with its build variables supplied locally.
    write(package / 'staging/rules.mk', 'INSTALL_DIR:=mkdir -p\nCP:=cp -a\nPKG_BUILD_DIR:=staging/pkg\n')
    write(package / 'staging/feeds/luci/luci.mk',
          'prepare:\n\t$(call Build/Prepare/$(notdir $(CURDIR)))\n')
    stage = package / 'staging/pkg'
    for directory in ('root', 'htdocs'):
        shutil.copytree(package / directory, stage / directory)
    helpers = ('htdocs/cgi-bin/coremark', 'root/etc/init.d/gwrt-theme',
               'root/usr/libexec/gwrt-traffic-daily', 'root/usr/share/gwrt/clients.sh')
    for rel in helpers:
        (stage / rel).chmod(0o644)
    (stage / 'root/usr/share/gwrt/theme-version').unlink()
    (stage / 'htdocs/luci-static/resources/menu-gwrt.js').unlink(missing_ok=True)
    # The path contains spaces. Use the package basename as LUCI_NAME.
    subprocess.run(['make', '-s', 'TOPDIR=staging', f'CURDIR={package.name}', 'prepare'],
                   cwd=package, check=True)
    assert all((stage / rel).stat().st_mode & 0o111 == 0o111 for rel in helpers)
    assert (stage / 'root/usr/share/gwrt/theme-version').read_bytes() == version
    assert (stage / 'htdocs/luci-static/resources/menu-gwrt.js').read_bytes() == (
        stage / 'htdocs/luci-static/gwrt/resources/menu-gwrt.js').read_bytes()


with tempfile.TemporaryDirectory(prefix='gwrt theme ') as tmp:
    tree = Path(tmp)
    project = tree / 'gwrt-theme-V3'
    for directory in ('theme', 'scripts', 'manifest', 'overlays'):
        shutil.copytree(ROOT / 'gwrt-theme-V3' / directory, project / directory)
    source = project / 'theme/luci-theme-gwrt'
    script = project / 'scripts/integrate.sh'

    def integrate(*args, error=None, config=False):
        mode = '--no-defconfig' if config else '--no-config'
        result = subprocess.run(['sh', str(script), mode, *args], cwd=tree,
                                text=True, capture_output=True)
        if error is None:
            assert result.returncode == 0, result.stderr
        else:
            assert result.returncode != 0 and str(error) in result.stderr, result

    write(tree / 'rules.mk', '')
    write(tree / '.config', 'CONFIG_PACKAGE_luci-theme-gwrt-lite=y\n')
    packages = [tree / p for p in (FULL, NESTED, LITE, ZTE)]
    mirrors = [project / p for p in (FULL, NESTED, LITE)]
    for dest in packages:
        write(dest / UCI, f'private {dest}')
        write(dest / FIRMWARE, f'firmware {dest}')
        write(dest / 'root/usr/share/gwrt/board-local', 'preserve')
    for dest in packages + mirrors:
        write(dest / CSS, 'old')
    integrate('--check', error=tree / FULL)
    assert all((dest / CSS).read_text() == 'old' for dest in packages + mirrors)
    integrate()
    integrate('--check')
    assert (tree / '.config').read_text() == 'CONFIG_PACKAGE_luci-theme-gwrt-lite=y\n'
    for dest in packages:
        assert (dest / UCI).read_text() == f'private {dest}'
        assert (dest / FIRMWARE).read_text() == f'firmware {dest}'
        assert (dest / 'root/usr/share/gwrt/board-local').read_text() == 'preserve'
        assert (dest / 'root/usr/libexec/gwrt-traffic-daily').is_file()
        assert (dest / PON_CSS).is_file() == (dest != tree / LITE)
    assert not (tree / ZTE / 'luci-theme-gwrt').exists()
    assert not (tree / 'zte-gwrt/package/gwrt-luci-app-oaf').exists()
    assert len([f for f in (project / 'package').rglob('*') if f.is_file()]) == 8

    lite = tree / LITE
    mk = (lite / 'Makefile').read_text()
    assert 'PKG_NAME:=luci-theme-gwrt-lite\n' in mk
    assert 'define Build/Prepare/luci-theme-gwrt-lite\n' in mk
    assert 'LUCI_MINIFY_CSS:=0' in mk and 'gwrt-traffic-daily' in mk
    assert next(line for line in mk.splitlines() if line.startswith('PKG_RELEASE:=')) in (source / 'Makefile').read_text()
    assert (lite / (DEFAULTS + '-lite')).read_bytes() == (source / DEFAULTS).read_bytes()
    assert not (lite / DEFAULTS).exists()
    for name in ('app_icons', 'plugin_icons', 'containers', 'routers'):
        assert not (lite / 'htdocs/luci-static/gwrt/img' / name).exists()

    for dest in packages + mirrors:
        expected = lite if dest.name == lite.name else source
        for rel in (CSS, TEMPLATE, ACL):
            if rel == ACL and dest in mirrors and dest != project / LITE:
                continue
            assert (dest / rel).read_bytes() == (expected / rel).read_bytes()
    assert b'fetchPonStatus' in (source / TEMPLATE).read_bytes()
    assert b'.gwrt-port.pon' in (source / CSS).read_bytes()
    assert b'function refreshPorts(' in (lite / TEMPLATE).read_bytes()
    assert b'function renderMeshInfo(' in (lite / TEMPLATE).read_bytes()
    assert b'.gwrt-port-strip' in (lite / CSS).read_bytes()
    for path in lite.rglob('*'):
        if path.is_file() and path.suffix in ('.ut', '.js', '.css', '.uc', '.json'):
            assert not re.search(rb'\bpon|PON|_pon|[a-z]Pon|gwrtMenuVisible|\b(?:fttr|onu|optical)\b',
                                 path.read_bytes()), path
    expected_acl = json.loads((source / ACL).read_text())
    permissions = expected_acl['luci-theme-gwrt']
    for direction in ('read', 'write'):
        permissions[direction]['uci'].remove('pon_wan')
    for key in ('/usr/sbin/ponctl --device pon status --json', '/usr/sbin/ponctl --device pon0 status --json',
                '/usr/sbin/zte-pon-mgr status-json'):
        del permissions['read']['file'][key]
    for key in ('luci.tyfza1-pon', 'luci.zte-pon', 'luci.pon-info'):
        del permissions['read']['ubus'][key]
    del permissions['write']['file']['/usr/libexec/pon-wan-apply apply']
    assert json.loads((lite / ACL).read_text()) == expected_acl
    before = {p: p.stat().st_mtime_ns for p in tree.rglob('*') if p.is_file()}
    integrate()
    assert before == {p: p.stat().st_mtime_ns for p in tree.rglob('*') if p.is_file()}
    (lite / FIRMWARE).unlink()
    for path in (lite / 'Makefile', lite / TEMPLATE, project / LITE / ACL, tree / ZTE / TEMPLATE, project / NESTED / CSS):
        write(path, 'drift')
        integrate('--check', error=path)
        assert path.read_text() == 'drift'
        integrate()
    integrate('--check')
    assert not (lite / FIRMWARE).exists()

    # A previous sync may have shipped the full stylesheet. Leave local files alone.
    write(lite / PON_CSS, 'private')
    integrate(error=lite / PON_CSS)
    assert (lite / PON_CSS).read_text() == 'private'
    shutil.copyfile(source / PON_CSS, lite / PON_CSS)
    integrate('--check', error=lite / PON_CSS)
    assert (lite / PON_CSS).exists()
    integrate()
    assert not (lite / PON_CSS).exists()
    integrate('--check')

    original = (source / CSS).read_text()
    for extra, message in (('/* GWRT:PON */\n', 'unclosed PON block'),
                           ('/* /GWRT:PON */\n', 'unexpected PON marker'),
                           ('.gwrt-pon-leak{display:block}\n', 'unmarked PON reference')):
        write(source / CSS, original + extra)
        integrate(error=message)
    write(source / CSS, original)
    integrate()
    integrate('--check')

    # A standalone tree need only have rules.mk. Do not create optional trees.
    external = tree / 'other build'
    write(external / 'rules.mk', '')
    integrate('--tree', str(external))
    integrate('--tree', str(external), '--check')
    assert (external / NESTED / TEMPLATE).read_bytes() == (source / TEMPLATE).read_bytes()
    assert not any((external / p).exists() for p in ('zte-gwrt', LITE, 'gwrt-theme-V3'))

    # Use the real Kconfig merge and board generators without touching the user's profile.
    write(external / 'feeds/luci/luci.mk', '')
    (external / 'scripts').mkdir()
    merge = external / 'scripts/kconfig.pl'
    shutil.copyfile(ROOT / 'scripts/kconfig.pl', merge)
    merge.chmod(0o755)
    config = external / '.config'
    write(config, 'CONFIG_PACKAGE_luci=y\n')
    integrate('--tree', str(external), config=True)
    integrate('--tree', str(external), '--check', config=True)
    assert 'CONFIG_PACKAGE_luci-theme-gwrt=y' in config.read_text()
    assert 'CONFIG_PACKAGE_luci-theme-gwrt-lite=y' not in config.read_text()
    for board in ('cp02', 'pzl8'):
        subprocess.run(['sh', str(ROOT / f'gwrt-mk-{board}-config.sh')], cwd=external, check=True,
                       env={**os.environ, 'OUT': str(config), 'VER': '261213-01'}, capture_output=True)
        preset = {line for line in config.read_text().splitlines() if line.startswith('CONFIG_')}
        assert 'CONFIG_PACKAGE_luci-theme-gwrt-lite=y' in preset
        with config.open('a') as out:
            out.write('CONFIG_PACKAGE_luci-theme-gwrt=y\n')
        integrate('--tree', str(external), '--check', config=True, error='gwrt-theme:')
        integrate('--tree', str(external), config=True)
        integrate('--tree', str(external), '--check', config=True)
        assert {line for line in config.read_text().splitlines() if line.startswith('CONFIG_')} == preset
        assert (external / LITE / TEMPLATE).read_bytes() == (lite / TEMPLATE).read_bytes()
        assert not (external / LITE / PON_CSS).exists()
    for package in (tree / FULL, lite):
        test_prepare(package, (source / 'root/usr/share/gwrt/theme-version').read_bytes())

print('PASS GWRT theme sync, Lite packaging, optional ZTE, legacy copies, local settings and drift checks')
