#!/bin/sh
set -eu
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
theme_dir=${GWRT_TEST_THEME:-$repo_dir/gwrt-theme-V3/theme/luci-theme-gwrt}
theme_dir=$(CDPATH= cd -- "$theme_dir" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# Run the real sampler against a temporary sysfs tree without entering its daemon loop.
mkdir "$tmp/net"
sed -e '/^if (action ==/,$d' -e "s|/sys/class/net|$tmp/net|g" \
	"$theme_dir/root/usr/share/gwrt/traffic-daily.uc" > "$tmp/test.uc"
if [ -f "$theme_dir/root/etc/uci-defaults/31_luci-theme-gwrt-lite" ]; then
	printf 'const lite = true;\n' >> "$tmp/test.uc"
else
	# Exercise the full header's discovery expression with the same sysfs fixture.
	printf 'const lite = false;\nfunction header_ports() {\n' >> "$tmp/test.uc"
	sed -n '/const pon_ports =/p' "$theme_dir/root/usr/share/ucode/luci/template/themes/gwrt/header.ut" |
		sed "s|/sys/class/net|$tmp/net|g; s/lsdir(/fs.lsdir(/" >> "$tmp/test.uc"
	printf 'return pon_ports;\n}\n' >> "$tmp/test.uc"
fi
cat >> "$tmp/test.uc" <<'UCODE'
let checks = 0;
function check(ok, message) {
	if (!ok) die('FAIL: ' + message + '\n');
	checks++;
}
function port(name, carrier, tx, rx) {
	let dir = ARGV[0] + '/' + name;
	fs.mkdir(dir);
	fs.mkdir(dir + '/statistics');
	fs.writefile(dir + '/carrier', carrier + '\n');
	fs.writefile(dir + '/statistics/tx_bytes', tx + '\n');
	fs.writefile(dir + '/statistics/rx_bytes', rx + '\n');
}
const t = timegm({ year: 2026, mon: 12, mday: 13, hour: 12 });
function read_port(snapshot, network, dt) {
	return uplink_sample(snapshot, network, t + dt, 100 + dt, 'a');
}
let lan = { interface: [ { interface: 'lan', device: 'br-lan' } ] };
let wan = { interface: [ { interface: 'wan', l3_device: 'pppoe-wan', device: 'eth1', up: true } ] };
let snapshot = { ok: true, data: { interfaces: [
	{ ifname: 'br-lan', zone: 'wan', cumulative: { up_v4_bytes: 9000, down_v4_bytes: 9000 } }
] } };
port('br-lan', 1, 9000, 9000);
check(read_port(snapshot, lan, 0) == null, 'a LAN bridge never supplies a WAN sample');
if (lite) {
	port('pon', 1, 200, 400);
	port('pon0', 1, 100, 200);
	check(read_port(null, lan, 0) == null, 'Lite does not search for an optical uplink');
	check(read_port(null, wan, 0) == null, 'missing WAN counters do not switch to another port');
	port('eth1', 1, 500, 500);
	check(read_port(null, wan, 0).source == 'kernel:eth1', 'physical uplink fallback works without Bandix');
	port('pppoe-wan', 1, 300, 500);
	check(read_port(null, wan, 0).source == 'kernel:pppoe-wan', 'PPPoE takes priority over the physical port');
	push(snapshot.data.interfaces, { ifname: 'eth1', zone: 'unknown', cumulative: { up_v4_bytes: 10, down_v4_bytes: 20 } });
	check(read_port(snapshot, wan, 0).source == 'bandix:eth1', 'Bandix counters precede kernel counters');
	printf('PASS GWRT Lite WAN traffic: %d checks\n', checks);
	exit(0);
}
port('pon0.100', 1, 700, 800);
port('pon-test', 1, 700, 800);
port('pon-omci', 1, 700, 800);
check(!length(header_ports()), 'no optical UI for VLAN, management or unrelated ports');
port('pon', 0, 200, 400);
check(join(',', header_ports()) == 'pon', 'disconnected optical port remains visible');
push(snapshot.data.interfaces, { ifname: 'pon', zone: 'wan', cumulative: { up_v4_bytes: 200, down_v4_bytes: 400 } });
check(read_port(snapshot, lan, 0) == null, 'no stale, disconnected or synthetic PON fallback');
port('pon0', 1, 100, 200);
let p = read_port(null, lan, 0);
check(p.source == 'kernel:pon0' && p.available.total && !p.available.ipv4 && !p.available.ipv6,
	'PON counters without Bandix are unclassified');
check(read_port(null, wan, 0) == null, 'an existing WAN with missing counters does not switch to PON');
port('eth1', 1, 500, 500);
check(read_port(null, wan, 0).source == 'kernel:eth1', 'configured physical uplink precedes PON');
port('pppoe-wan', 1, 300, 500);
check(read_port(null, wan, 0).source == 'kernel:pppoe-wan', 'configured L3 device precedes its physical port');
let s = new_state();
update_state(s, p, t);
port('pon0', 1, 110, 225);
update_state(s, read_port(null, lan, 5), t + 5);
let view = public_state(s, t + 5);
check(view.total == 335 && view.unclassified.up == 2 && view.unclassified.down == 5,
	'PON counter deltas yield byte rates');
port('pon0', 0, 200, 300);
update_state(s, read_port(null, lan, 10), t + 10);
check(!s.ok && length(s.history) == 2, 'carrier loss preserves the last graph');
port('pon', 1, 1000, 2000);
update_state(s, read_port(null, null, 15), t + 15);
check(s.last.source == 'kernel:pon' && public_state(s, t + 15).total == 335,
	'ZTE pon without netifd uses a new baseline, preserving previous totals');
port('pon', 1, 1005, 2010);
update_state(s, read_port(null, lan, 20), t + 20);
check(s.today.upOther == 15 && s.today.downOther == 35, 'only deltas enter dated aggregates');
let restored = restore_state(persistent_state(s, t + 20, 120, 'a'), t + 20);
port('pon', 0, 2000, 3000);
port('pon12', 1, 400, 800);
check(join(',', sort(header_ports())) == 'pon,pon0,pon12', 'all physical PON ports appear exactly once');
check(read_port(null, lan, 25).source == 'kernel:pon12', 'multi-digit PON netdev names work');
push(snapshot.data.interfaces, { ifname: 'pon12', zone: 'unknown', cumulative: { up_v4_bytes: 400, down_v4_bytes: 800 } });
let first = read_port(snapshot, lan, 25);
check(first.source == 'bandix:pon12' && first.available.ipv4, 'carrier-confirmed PON keeps Bandix protocol counters');
update_state(restored, first, t + 25);
check(public_state(restored, t + 25).total == 350 && restored.today.upOther == 15,
	'return to Bandix after restart preserves the kernel and day totals');
printf('PASS GWRT optical WAN traffic: %d checks\n', checks);
UCODE

TZ=UTC "${GWRT_TEST_UCODE:-ucode}" -L "${GWRT_TEST_UCODE_LIB:-/usr/lib/ucode}" \
	-L "$theme_dir/root/usr/share/ucode" "$tmp/test.uc" "$tmp/net"
