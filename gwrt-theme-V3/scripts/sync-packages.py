#!/usr/bin/env python3
"""Generate and verify GWRT theme packages from the single LuCI source."""
import argparse
import json
from pathlib import Path
import re
from tempfile import NamedTemporaryFile


SOURCE = Path(__file__).resolve().parents[1] / 'theme/luci-theme-gwrt'
FULL = Path('package/gwrt-theme/luci-theme-gwrt')
NESTED = FULL / 'luci-theme-gwrt'
LITE = Path('package/gwrt-theme-lite/luci-theme-gwrt-lite')
DEFAULTS = Path('root/etc/uci-defaults/31_luci-theme-gwrt')
FIRMWARE = Path('root/usr/share/gwrt/firmware-version')
ACL = Path('root/usr/share/rpcd/acl.d/luci-theme-gwrt.json')
PON_CSS = Path('htdocs/luci-static/gwrt/css/pon.css')
IMAGE_ROOT = Path('htdocs/luci-static/gwrt/img')
# The 16 MiB profiles have no room for the optional product/app artwork.
LITE_EXCLUDES = {IMAGE_ROOT / name for name in ('app_icons', 'plugin_icons', 'containers', 'routers')}

# These historical partial copies are tracked alongside the standalone project.
# Only update the shipped files, never create a package under the project itself.
MIRRORS = (Path('htdocs/luci-static/gwrt/css/cascade.css'),
           Path('root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut'))
LITE_MIRRORS = MIRRORS + (Path('root/usr/libexec/gwrt-conntrack'), ACL)

# The canonical package remains valid LuCI code. Only Lite interprets these
# paired comments, including inline ucode template comments on HTML attributes.
PON_MARKER = re.compile(rb'(?:^[ \t]*)?(?:/\* /?GWRT:PON \*/|\{# /?GWRT:PON #\})\n?', re.M)
PON_REFERENCE = re.compile(rb'\bpon|_pon|[a-z]Pon|PON|\b(?:onu|ontmode|fttr|optical)\b|gwrtMenuVisible')


def without_pon(rel, content):
    parts = []
    offset = 0
    closing = None
    for match in PON_MARKER.finditer(content):
        tag = match.group().strip()
        if closing is None and b'/GWRT:PON' not in tag:
            parts.append(content[offset:match.start()])
            closing = tag.replace(b'GWRT:PON', b'/GWRT:PON')
        elif closing == tag:
            offset = match.end()
            closing = None
        else:
            raise SystemExit(f'gwrt-theme: unexpected PON marker in {rel}')
    if closing:
        raise SystemExit(f'gwrt-theme: unclosed PON block in {rel}')
    parts.append(content[offset:])
    return b''.join(parts)


def lite_content(rel, content):
    if rel.name == 'Makefile':
        return lite_makefile(content)
    if rel == ACL:
        data = json.loads(content)
        acl = data['luci-theme-gwrt']
        for section in (acl['read'], acl['write']):
            section['uci'].remove('pon_wan')
            for group in ('file', 'ubus'):
                for key in list(section[group]):
                    if PON_REFERENCE.search(key.encode()):
                        del section[group][key]
        content = (json.dumps(data, indent=1, ensure_ascii=False) + '\n').encode()
    if rel.suffix in ('.ut', '.uc', '.css', '.js', '.json'):
        if b'GWRT:PON' in content:
            content = without_pon(rel, content)
        if PON_REFERENCE.search(content):
            raise SystemExit(f'gwrt-theme: unmarked PON reference in Lite: {rel}')
    return content


def lite_makefile(content):
    # Keep the release, build flags and all package hooks in sync.
    for line, suffix in ((b'LUCI_TITLE:=GWRT Theme', b' (lite)'),
                         (b'PKG_NAME:=luci-theme-gwrt', b'-lite'),
                         (b'define Build/Prepare/luci-theme-gwrt', b'-lite')):
        if content.count(line + b'\n') != 1:
            raise SystemExit(f'gwrt-theme: unexpected Makefile entry {line.decode()}')
        content = content.replace(line + b'\n', line + suffix + b'\n')
    return content


def packages(tree, files):
    yield FULL, files
    yield NESTED, files
    config = tree / '.config'
    if (tree / LITE.parent).is_dir() or (config.is_file() and
            b'CONFIG_PACKAGE_luci-theme-gwrt-lite=y' in config.read_bytes().splitlines()):
        # Lite never shipped a firmware-version file. Do not import another
        # build's identifier into its images.
        yield LITE, [rel for rel in files if rel not in (FIRMWARE, PON_CSS)
                     and not LITE_EXCLUDES.intersection(rel.parents)]
    if (tree / 'zte-gwrt' / FULL.parent).is_dir():
        yield Path('zte-gwrt') / FULL, [rel for rel in files if rel != FIRMWARE]
    project = Path('gwrt-theme-V3')
    if (tree / project / 'package').is_dir():
        yield project / FULL, MIRRORS
        yield project / NESTED, MIRRORS
        yield project / LITE, LITE_MIRRORS


def sync(tree, check):
    if not (tree / 'rules.mk').is_file():
        raise SystemExit(f'gwrt-theme: {tree} is not an OpenWrt source root')
    files = [Path('Makefile')]
    for directory in ('htdocs', 'root'):
        files.extend(p.relative_to(SOURCE) for p in (SOURCE / directory).rglob('*') if p.is_file())
    for package, paths in packages(tree, files):
        dest = tree / package
        lite = package.name == LITE.name
        changed = 0
        if lite:
            # Earlier syncs copied pon.css to Lite. Only retire our own copy.
            old_css = dest / PON_CSS
            if old_css.exists() or old_css.is_symlink():
                if (check or old_css.resolve() != old_css or not old_css.is_file()
                        or old_css.read_bytes() != (SOURCE / PON_CSS).read_bytes()):
                    raise SystemExit(f'gwrt-theme: full-only path in Lite: {old_css}')
                old_css.unlink()
                changed += 1
            # Never erase target-specific files. Flag accidental full packages.
            for excluded in (*LITE_EXCLUDES, DEFAULTS):
                if (dest / excluded).exists():
                    raise SystemExit(f'gwrt-theme: full-only path in Lite: {dest / excluded}')
        for rel in paths:
            target = dest / (DEFAULTS.with_name(DEFAULTS.name + '-lite') if lite and rel == DEFAULTS else rel)
            if target.resolve() != target:
                raise SystemExit(f'gwrt-theme: refusing symlinked destination: {target}')
            # Seed a new package with defaults, then let each tree own its settings.
            if target.is_file() and (rel == FIRMWARE or Path('root/etc/config') in rel.parents):
                continue
            source = SOURCE / rel
            content = source.read_bytes()
            if lite:
                content = lite_content(rel, content)
            if target.is_file() and target.read_bytes() == content:
                continue
            if check:
                raise SystemExit(f'gwrt-theme: missing or outdated: {target}')
            target.parent.mkdir(parents=True, exist_ok=True)
            with NamedTemporaryFile(dir=target.parent, delete=False) as output:
                temporary = Path(output.name)
                try:
                    output.write(content)
                    output.flush()
                    temporary.chmod(source.stat().st_mode & 0o777)
                    temporary.replace(target)
                finally:
                    temporary.unlink(missing_ok=True)
            changed += 1
        if not check:
            print(f'gwrt-theme: {package}: {changed} updated')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('tree', type=Path)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    sync(args.tree.resolve(), args.check)
