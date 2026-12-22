#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
list="$root/configs/gwrt-optional-kmods.list"
gen_an="$root/gwrt-mk-an7581-config.sh"
gen_ty="$root/gwrt-mk-tyfza1-config.sh"

[ -s "$list" ]
for gen in "$gen_an" "$gen_ty"; do
	grep -q 'CONFIG_ALL_KMODS=n' "$gen"
	grep -q 'gwrt-optional-kmods.list' "$gen"
	grep -q '^mod_pkg()' "$gen"
done

python3 - "$root" "$list" <<'PY'
import re
import sys
from pathlib import Path
root = Path(sys.argv[1])
mods = set()
for path in (root / 'package/kernel/linux/modules').glob('*.mk'):
    mods.update(re.findall(r'define KernelPackage/([A-Za-z0-9_.+-]+)', path.read_text()))
names = []
for line in Path(sys.argv[2]).read_text().splitlines():
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    assert line.startswith('kmod-'), line
    name = line[5:]
    assert name in mods, 'missing KernelPackage/' + name
    names.append(name)
assert len(names) == len(set(names)), 'duplicate optional kmod'
assert len(names) >= 10
print('PASS optional kmod list: %d packages' % len(names))
PY
