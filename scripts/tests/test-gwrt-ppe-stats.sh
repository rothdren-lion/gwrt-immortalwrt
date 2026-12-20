#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
helper="$root/gwrt-theme-V3/theme/luci-theme-gwrt/root/usr/libexec/gwrt-ppe-stats"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

# Airoha PPE debugfs fixture
mkdir -p "$tmp/airoha"
cat > "$tmp/airoha/config" <<'CFG'
npu_attached: 1
ppe0_table_cfg: 83c0cfb4
ppe1_table_cfg: 8bc0cfb4
CFG
cat > "$tmp/airoha/entries" <<'ENT'
00001 BND IPv4 5T orig=192.168.1.10:1->1.1.1.1:80 new=1 packets=10 bytes=1000
00002 UNB IPv4 5T orig=192.168.1.11:1->1.1.1.1:80 new=1 packets=5 bytes=500
00003 FIN L2B orig=0 new=0 eth=a->b packets=1 bytes=100
ENT
GWRT_PPE_DIR="$tmp/airoha" sh "$helper" > "$tmp/airoha.json"
python3 - "$tmp/airoha.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d['available']==1 and d['backend']=='airoha', d
assert d['num_ppe']==2 and d['capacity']==32768, d
assert d['npu']==1 and d['used']==3 and d['bound']==1 and d['unbound']==1 and d['fin']==1, d
assert d['packets']==16 and d['bytes']==1600, d
assert d['types']=={'IPv4 5T':2,'L2B':1}, d
PY

# Qualcomm IPQ53xx/IPQ95xx qcom-ppe debugfs fixture
mkdir -p "$tmp/qcom"
cat > "$tmp/qcom/flows" <<'FLOW'
bound:1 replace:4 unsupported:0 failed:1 destroy:2 zombies:0
topology seq:5 invalidated:0
192.168.1.10:1234 -> 1.1.1.1:80 proto:6 index:3 valid:1 host:1 host_dst:0 nexthop:2 packets:10 bytes:1000
192.168.1.11:555 -> 8.8.8.8:53 proto:17 index:4 valid:1 host:1 host_dst:0 nexthop:3 packets:5 bytes:500
FLOW
printf '1 1 2/32768\n' > "$tmp/qcom/active_flows"
GWRT_PPE_DIR="$tmp/qcom" sh "$helper" > "$tmp/qcom.json"
python3 - "$tmp/qcom.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d['available']==1 and d['backend']=='qcom-ppe', d
assert d['num_ppe']==1 and d['capacity']==32768 and d['npu']==0, d
assert d['used']==2 and d['bound']==2 and d['packets']==15 and d['bytes']==1500, d
assert d['types']=={'TCP':1,'UDP':1}, d
PY

# Older two-number active_flows format and unavailable fallback
mkdir -p "$tmp/old"
printf 'bound:0 replace:0\n1.2.3.4:1 -> 5.6.7.8:2 proto:6 index:1 packets:2 bytes:20\n' > "$tmp/old/flows"
printf '1 2048\n' > "$tmp/old/active_flows"
GWRT_PPE_DIR="$tmp/old" sh "$helper" > "$tmp/old.json"
python3 - "$tmp/old.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d['backend']=='qcom-ppe' and d['capacity']==2048 and d['used']==1 and d['bound']==0, d
PY

GWRT_PPE_DIR="$tmp/missing" sh "$helper" > "$tmp/missing.json"
python3 - "$tmp/missing.json" <<'PY'
import json,sys
assert json.load(open(sys.argv[1])) == {'available': 0}
PY
echo 'PASS GWRT PPE hardware flow statistics (Airoha + Qualcomm qcom-ppe)'
