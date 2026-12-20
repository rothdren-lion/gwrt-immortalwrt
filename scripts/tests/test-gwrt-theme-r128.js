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
const natDetector = read('root/usr/libexec/gwrt-nat-detect.uc');
const tempinfo = read('root/usr/libexec/gwrt-tempinfo');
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
assert.match(template, /function renderNatStatus\(/);
assert.match(template, /function setupNatDetect\(/);
assert.match(template, /_gwrtMenuCardTarget/);
assert.match(template, /gwrtAccelMenuTargets/);
assert.match(template, /gwrtAutoMenuLink/);
assert.match(template, /gwrtSetupAccelLinks\(\)/);
assert.match(template, /gwrt-accel-jump/);
assert.match(template, /gwrtBindAccelTile\('gwrtNssTile'/);
assert.match(template, /gwrtBindAccelTile\('gwrtNssTrafficTile'/);
assert.match(css, /\.gwrt-accel-tile\.gwrt-accel-jump\{cursor:pointer\}/);
assert.match(template, /data-gwrt="netspeed"[^>]*data-gwrt-menu-target="net"/);
assert.match(template, /id="gwrtNatRow"[^>]*role="button"/);
assert.match(template, /点击检测/);
assert.match(template, /gwrt-nat-status',params:\['detect'\]/);
assert.match(template, /function renderHwTemps\(/);
assert.match(template, /id="gwrtTempChips"/);
assert.match(template, /gwrt-tempinfo',params:\[\]/);
assert.match(template, /function eqosMaxConnValue\(/);
assert.match(template, /if\(!ip\)return;\s*\n\s*var dl=row\.querySelector/);
assert.match(template, /maxConn==='0'/);
assert.match(template, /curMax==='0'/);
assert.match(read('Makefile'), /\+gwrt-eqos/);
assert.match(template, /id="gwrt_device_eqos_max_conn"/);
assert.match(template, /gwrt-eqos-max-conn/);
assert.match(template, /限制会话数/);
assert.match(template, /max_conn=maxc/);
assert.match(template, /if\(mc\)values\.max_conn=mc/);
assert.match(css, /\.gwrt-eqos-row\{display:grid;grid-template-columns:minmax\(96px,1fr\) minmax\(112px,1fr\) minmax\(112px,1fr\) minmax\(66px,\.8fr\) 28px;gap:6px;align-items:center\}/);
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
assert.match(nat, /gwrt-nat-detect\.uc/);
assert.match(nat, /run_detect/);
assert.match(nat, /has_ipv4_default/);
assert.match(nat, /"detect"/);
assert.match(natDetector, /socket\.addrinfo/);
assert.match(natDetector, /0x0003/);
assert.match(natDetector, /endpoint-independent/);
assert.match(natDetector, /address-dependent/);
assert.match(natDetector, /address-port-dependent/);
assert.match(tempinfo, /thermal_zone/);
assert.match(tempinfo, /hwmon/);
assert.match(tempinfo, /SoC/);
assert.match(tempinfo, /WiFi/);
assert.match(tempinfo, /sensors/);
assert.match(tempinfo, /readPonTemps/);
assert.match(tempinfo, /ponctl/);
assert.match(tempinfo, /temperature_celsius/);
assert.match(tempinfo, /temperature_raw/);
assert.match(tempinfo, /validTemp/);
assert.match(css, /\.gwrt-temp-chip\{/);
assert.match(css, /\.gwrt-temp-bar\{/);
assert.deepEqual(acl.read.file['/usr/libexec/gwrt-nat-status'], ['exec']);
assert.deepEqual(acl.read.file['/usr/libexec/gwrt-nat-status detect'], ['exec']);
assert.deepEqual(acl.read.file['/usr/libexec/gwrt-tempinfo'], ['exec']);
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
const natResult = (extra) => ({ stdout: JSON.stringify(Object.assign({
  state: 'enabled', ipv4: true, ipv6: false, available: true, enabled: true,
}, extra)) });
const detected = (mapping, filtering, extra) => ({ detect: Object.assign({
  ok: true, mapping, filtering, public_ip: '203.0.113.9', public_port: 45678,
  local_port: 40000, server: 'stun.miwifi.com:3478', detected_at: 1766000000,
}, extra || {}) });
sandbox.renderNatStatus(natResult({}));
assert.equal(nodes.get('gwrtNat1').textContent, '点击检测');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'unknown');
sandbox.renderNatStatus(natResult(detected('endpoint-independent', 'endpoint-independent')));
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT1');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'nat1');
assert.match(nodes.get('gwrtNat1').title, /端点无关/);
assert.match(nodes.get('gwrtNat1').title, /Full Cone 规则/);
sandbox.renderNatStatus(natResult(detected('endpoint-independent', 'address-dependent')));
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT2');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'nat2');
sandbox.renderNatStatus(natResult(detected('endpoint-independent', 'address-port-dependent')));
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT3');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'nat3');
sandbox.renderNatStatus(natResult(detected('address-port-dependent', 'endpoint-independent')));
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT4');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'nat4');
sandbox.renderNatStatus(natResult(Object.assign({ ipv4: false, ipv6: false, state: 'available', enabled: false },
  detected('endpoint-independent', 'endpoint-independent'))));
assert.equal(nodes.get('gwrtNat1').textContent, 'NAT3');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'nat3');
assert.match(nodes.get('gwrtNat1').title, /本机 Full Cone 未启用/);
sandbox.renderNatStatus(natResult({ detect: { ok: false, error: 'no_wan', detected_at: 1766000000 } }));
assert.equal(nodes.get('gwrtNat1').textContent, '未联网');
assert.equal(nodes.get('gwrtNatRow')['data-state'], 'warn');
sandbox.renderNatStatus(natResult({ ipv4: false, state: 'available', enabled: false, detect: { ok: false, error: 'stun_failed', detected_at: 1766000000 } }));
assert.equal(nodes.get('gwrtNat1').textContent, '检测失败');

const tempNodes = new Map();
const tempSandbox = {
  document: { getElementById(id) {
    if (!tempNodes.has(id)) tempNodes.set(id, { textContent: '', title: '', innerHTML: '', hidden: false, style: {}, setAttribute(name, value) { this[name] = value; } });
    return tempNodes.get(id);
  } },
  esc: s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])),
  setUsageBar: (id, pct) => { tempNodes.set('bar:' + id, { width: pct }); },
};
vm.runInNewContext(template.slice(template.indexOf('function gwrtTempLevel('), template.indexOf('function refresh(){')), tempSandbox);
const tempJson = { stdout: JSON.stringify({ sensors: [
  { label: 'SoC', temp: 61.4, values: [61.4], sources: ['cpu-thermal'] },
  { label: 'WiFi', temp: 48.0, values: [48.0], sources: ['wifi-0-thermal', 'mt7915_phy0'] },
  { label: 'NPU', temp: 70.2, values: [70.2], sources: ['npu-thermal'] },
] }) };
tempSandbox.renderHwTemps(tempJson, null, 0);
assert.equal(tempNodes.get('gwrtTempSubLabel').textContent, 'SoC/WiFi/NPU');
assert.doesNotMatch(tempNodes.get('gwrtTempSubLabel').textContent, /PON/);
assert.notEqual(tempNodes.get('gwrtTempChips').hidden, true);
assert.match(tempNodes.get('gwrtTempChips').innerHTML, /SoC<\/span><span class="gwrt-temp-bar"><i style="width:61%"><\/i><\/span><b id="gwrtSocTemp">61.4°/);
assert.match(tempNodes.get('gwrtTempChips').innerHTML, /WiFi<\/span><span class="gwrt-temp-bar"><i style="width:48%"><\/i><\/span><b id="gwrtWifiTemp">48.0°/);
assert.match(tempNodes.get('gwrtTempChips').innerHTML, /NPU<\/span><span class="gwrt-temp-bar"><i style="width:70%"><\/i><\/span><b>70.2°/);
assert.equal((tempNodes.get('gwrtTempChips').innerHTML.match(/gwrt-temp-cylinder/g) || []).length, 3);
assert.match(tempNodes.get('gwrtTempTile').title, /wifi-0-thermal/);
tempSandbox.renderHwTemps({ stdout: JSON.stringify({ sensors: [
  { label: 'SoC', temp: 61.4, values: [61.4], sources: ['cpu-thermal'] },
  { label: 'WiFi', temp: 48.0, values: [48.0], sources: ['wifi-0-thermal'] },
  { label: 'PON', temp: 58.3, values: [58.3], sources: ['pon0'] },
] }) }, null, 0);
assert.equal(tempNodes.get('gwrtTempSubLabel').textContent, 'SoC/WiFi/PON');
assert.match(tempNodes.get('gwrtTempChips').innerHTML, /PON<\/span><span class="gwrt-temp-bar"><i style="width:58%"><\/i><\/span><b>58.3°/);

const eqosSandbox = {};
vm.runInNewContext(template.slice(template.indexOf('function eqosMaxConnValue('), template.indexOf('function eqosUnitOptions(')) +
  '\nglobalThis.eqosMaxConnValue=eqosMaxConnValue;', eqosSandbox);
assert.equal(eqosSandbox.eqosMaxConnValue(''), '');
assert.equal(eqosSandbox.eqosMaxConnValue(' 128 '), '128');
assert.equal(eqosSandbox.eqosMaxConnValue('65535'), '65535');
assert.equal(eqosSandbox.eqosMaxConnValue('0'), null);
assert.equal(eqosSandbox.eqosMaxConnValue('65536'), null);
assert.equal(eqosSandbox.eqosMaxConnValue('12x'), null);

const menuSandbox = { window: {} };
vm.runInNewContext('var gwrtMenuCache=null;\n' +
  template.slice(template.indexOf('function gwrtHref('), template.indexOf('/* 运行时探测 ttyd')) +
  '\nglobalThis.menuApi={gwrtAccelMenuTargets:gwrtAccelMenuTargets,gwrtAutoMenuLink:gwrtAutoMenuLink,setMenuCache:function(m){gwrtMenuCache=m;}};', menuSandbox);
const menuApi = menuSandbox.menuApi;
const airohaMenu = { children: { admin: { title: 'Administration', children: {
  status: { title: 'Status', children: { npu: { title: 'SoC Status', action: { type: 'view', path: 'airoha_npu/status' } } } },
  network: { title: 'Network', children: {
    fttr: { title: 'FTTR', action: { type: 'firstchild' }, children: { npu: { title: 'NPU', action: { type: 'view', path: 'fttr/npu' } } } },
    'zte-sqm': { title: 'ZTE SQM', action: { type: 'view', path: 'network/zte-sqm' } }
  } }
} } } };
let accelTargets = menuApi.gwrtAccelMenuTargets(airohaMenu);
assert.equal(accelTargets.npu.path, 'admin/status/npu');
assert.equal(accelTargets.ppe.path, 'admin/status/npu');
assert.equal(accelTargets.npu.href, '/cgi-bin/luci/admin/status/npu');
const zteMenu = { children: { admin: { title: 'Administration', children: {
  network: { title: 'Network', children: {
    'zte-sqm': { title: 'ZTE SQM', action: { type: 'view', path: 'network/zte-sqm' } },
    'zte-mesh': { title: 'Wi-Fi Mesh 组网', action: { type: 'firstchild' }, children: { overview: { title: '拓扑与总览', action: { type: 'view', path: 'zte-mesh/overview' } } } }
  } }
} } } };
accelTargets = menuApi.gwrtAccelMenuTargets(zteMenu);
assert.equal(accelTargets.npu.path, 'admin/network/zte-sqm');
assert.equal(accelTargets.ppe.path, 'admin/network/zte-sqm');
const renamedZteMenu = { children: { admin: { title: 'Administration', children: {
  services: { title: 'Services', children: { custom: { title: 'ZTE NPU 转发监控', action: { type: 'view', path: 'custom/npu' } } } }
} } } };
accelTargets = menuApi.gwrtAccelMenuTargets(renamedZteMenu);
assert.equal(accelTargets.npu.path, 'admin/services/custom');
menuApi.setMenuCache(zteMenu);
assert.equal(menuApi.gwrtAutoMenuLink(/zte[-_ ]?mesh/i, /overview|拓扑|总览/i, '/fallback', 'Mesh').href, '/cgi-bin/luci/admin/network/zte-mesh/overview');
assert.equal(menuApi.gwrtAutoMenuLink(/missing-page/i, null, '/fallback', 'Fallback').href, '/fallback');
const ecmMenu = { children: { admin: { title: 'Administration', children: {
  network: { title: 'Network', children: { turboacc: { title: 'TurboACC', action: { type: 'view', path: 'network/ecm' } } } }
} } } };
accelTargets = menuApi.gwrtAccelMenuTargets(ecmMenu);
assert.equal(accelTargets.nss.path, 'admin/network/turboacc');
assert.equal(accelTargets.ppe.path, 'admin/network/turboacc');
assert.equal(accelTargets.nss.href, '/cgi-bin/luci/admin/network/turboacc');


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
console.log('PASS GWRT device traffic period switch, responsive table, sessions, WAN address, NAT type refresh, hardware temperatures, session limits and auto-detected accelerator pages');
