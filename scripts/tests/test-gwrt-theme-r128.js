const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '../..');
const theme = path.resolve(process.env.GWRT_TEST_THEME || path.join(root, 'gwrt-theme-V3/theme/luci-theme-gwrt'));
const read = relative => fs.readFileSync(path.join(theme, relative), 'utf8');
const template = read('root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut');
const header = read('root/usr/share/ucode/luci/template/themes/gwrt/header.ut');
const navbar = read('htdocs/luci-static/gwrt/resources/gwrt-navbar.js');
const traffic = read('root/usr/share/ucode/gwrt/traffic.uc');
const daemon = read('root/usr/share/gwrt/traffic-daily.uc');
const nat = read('root/usr/libexec/gwrt-nat-status');
const acl = JSON.parse(read('root/usr/share/rpcd/acl.d/luci-theme-gwrt.json'))['luci-theme-gwrt'];
const css = read('htdocs/luci-static/gwrt/css/cascade.css');

assert.match(header, /id="gwrtNavbarPublicIp4"/);
assert.match(navbar, /public_ipv4/);
assert.match(navbar, /暂无公网/);
assert.doesNotMatch(template, /gwrtTrafficDailyTable|gwrtTrafficDetail|renderTrafficTablesFull/);
assert.match(template, /id="gwrtDeviceTrafficTable"/);
assert.match(template, /id="gwrtDevicePeriodToday"[^>]*checked/);
assert.match(template, /id="gwrtDevicePeriodRecent"[^>]*value="recent"/);
assert.match(template, /data-gwrt-device-sort="traffic"/);
assert.match(template, /data-gwrt-device-sort="sessions"/);
assert.doesNotMatch(template, /data-gwrt-device-sort="(?:today|recent)"/);
assert.match(template, /record\[period\]/);
assert.match(template, /class="gwrt-dhcp-identity"/);
assert.match(template, /colspan="9"/);
assert.doesNotMatch(template, /min-width:1500px|overflow-x:auto/);
assert.match(template, /NAT1 规则已启用/);
assert.doesNotMatch(template, /gwrtDeviceSessionTable|showEqosSettings\(\).*gwrtWanTrend/);
assert.doesNotMatch(template, /function setupEqosControls/);
assert.match(template, /setupDeviceTable\(\)/);
assert.match(template, /window\._gwrtTrafficDeviceStats=d&&d\.devices\|\|\{\}/);
assert.match(traffic, /version: 4/);
assert.match(traffic, /function update_devices/);
assert.match(traffic, /function daily_window/);
assert.match(daemon, /kernel_sample/);
assert.doesNotMatch(daemon, /first interface with cumulative data/);
assert.match(nat, /nft list chain inet fw4/);
assert.match(nat, /srcnat_wan/);
assert.deepEqual(acl.read.file['/usr/libexec/gwrt-nat-status'], ['exec']);
assert.doesNotMatch(css, /#gwrt-dashboard-container \.stat-card:hover\{transform:none;box-shadow:none\}/);
assert.match(css, /@container gwrt-devices \(min-width:60rem\)/);
assert.match(css, /\.gwrt-dhcp-table tbody tr\{[\s\S]*?grid-template-columns:repeat\(6,minmax\(0,1fr\)\)/);
assert.match(css, /\.gwrt-dhcp-table thead th:nth-child\(9\)\{width:12%\}/);
assert.match(css, /th\[aria-sort/);

const nodes = new Map();
const sandbox = {
  document: { getElementById(id) {
    if (!nodes.has(id)) nodes.set(id, { textContent: '', title: '', setAttribute(name, value) { this[name] = value; } });
    return nodes.get(id);
  } },
};
vm.runInNewContext(template.slice(template.indexOf('function renderNatStatus('), template.indexOf('function updateWanTraffic(')), sandbox);
sandbox.renderNatStatus({ stdout: JSON.stringify({ state: 'enabled', ipv4: true }) });
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT1 规则已启用');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'ok');
sandbox.renderNatStatus({ stdout: JSON.stringify({ state: 'enabled', ipv4: false, ipv6: true }) });
assert.equal(nodes.get('gwrtNat1').textContent, 'IPv6 规则已启用');
sandbox.renderNatStatus({ stdout: JSON.stringify({ state: 'available' }) });
assert.equal(nodes.get('gwrtNat1').textContent, '可用未启用');

const conntrack = read('root/usr/libexec/gwrt-conntrack');
const awkStart = conntrack.indexOf("'\nfunction ipv4(") + 2;
const awkEnd = conntrack.lastIndexOf("' \"$conntrack_table\"");
assert(awkStart > 1 && awkEnd > awkStart);
const route = '192.168.9.0/24 dev br-lan proto kernel scope link';
const neighbor = '2001:db8:1::123 dev br-lan lladdr aa:bb:cc:dd:ee:ff REACHABLE';
const flows = [
  'ipv4 2 tcp 6 100 src=192.168.9.2 dst=1.1.1.1 src=1.1.1.1 dst=192.168.9.2',
  'ipv6 10 udp 17 100 src=2001:0db8:0001:0000:0000:0000:0000:0123 dst=2606:4700:4700::1111 src=2606:4700:4700::1111 dst=2001:db8:1::123',
  'ipv6 10 tcp 6 100 src=2001:db8:1::999 dst=2606:4700:4700::1111 src=2606:4700:4700::1111 dst=2001:db8:1::999',
].join('\n');
const result = spawnSync('awk', ['-v', `routes=${route}`, '-v', `neighbors=${neighbor}`, conntrack.slice(awkStart, awkEnd)], { input: flows, encoding: 'utf8' });
assert.equal(result.status, 0, result.stderr);
const connections = JSON.parse(result.stdout);
assert.equal(connections.g.total, 3);
assert.equal(connections.d.length, 2);
assert.equal(connections.d.find(device => device.ip4 === '192.168.9.2').total, 1);
assert.equal(connections.d.find(device => device.mac === 'aa:bb:cc:dd:ee:ff').total, 1);
console.log('PASS GWRT device traffic period switch, responsive table, sessions, WAN address and Full Cone status');
