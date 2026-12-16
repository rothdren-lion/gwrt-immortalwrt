const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.GWRT_PLAYWRIGHT || 'playwright');
const theme = path.resolve(process.env.GWRT_TEST_THEME ||
  path.join(__dirname, '../../gwrt-theme-V3/theme/luci-theme-gwrt'));
const lite = fs.existsSync(path.join(theme, 'root/etc/uci-defaults/31_luci-theme-gwrt-lite'));
const read = name => fs.readFileSync(path.join(theme, name), 'utf8');
const template = read('root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut');
const header = read('root/usr/share/ucode/luci/template/themes/gwrt/header.ut');
const menu = read('htdocs/luci-static/gwrt/resources/menu-gwrt.js');
const css = read('htdocs/luci-static/gwrt/css/cascade.css').replace(/url\(\.\.\/fonts\/([a-zA-Z0-9.-]+)\)/g, (_, name) =>
  'url(data:font/woff2;base64,' + fs.readFileSync(path.join(theme, 'htdocs/luci-static/gwrt/fonts', name)).toString('base64') + ')');

function part(source, start, end) {
  const a = source.indexOf(start);
  const b = source.indexOf(end, a + start.length);
  assert(a >= 0 && b > a, 'Missing template block ' + start);
  return source.slice(a, b);
}

if (lite) {
  for (const [name, source] of Object.entries({ template, header, menu, css }))
    assert(!/data-pon-|gwrtPon|gwrt-pon-|fetchPonStatus|ponCardHtml|ponctl/i.test(source), 'PON code in Lite ' + name);
}

// Execute the dashboard's real port polling, cache and menus, plus the full theme's optical panel.
const scripts = [
  lite ? '' : part(header, 'window.gwrtPonPorts =', '(function(){'),
  part(menu, 'function sortMenuChildren(', 'return baseclass.extend('),
  part(template, 'function gwrtMenuChildren(', 'var gwrtMenuCache'),
  part(template, 'function S(id,t)', 'function U('),
  part(template, 'var rpcDLoadPending=', 'function rpcOaf('),
  part(template, 'var rpcMustQueue=', 'function coremarkValue('),
  part(template, 'function gwrtFirstUciValue(', 'function gwrtEnsureSelectOption('),
  part(template, 'var rpcCache=', 'function gwrtToast('),
  part(template, 'function gwrtSection(', 'function wanSettingsForm('),
  part(template, 'function esc(s)', 'function pixelText('),
  part(template, 'function fmtSpeed(', 'function publicIpv6('),
  part(template, 'function portSpeed(', 'function gwrtMeshNodeKey('),
  part(template, lite ? 'function renderPortStrip(' : '/* ---- PON optical uplink', 'function topoBridgePorts(')
].join('\n');
const strip = part(template, '<div class="gwrt-net-section gwrt-net-quick">',
  '<div class="gwrt-net-section gwrt-net-leases">');

const zte = {
  board: 'Star SG350H', port: 'pon', tools: 'zte zte-wan zte-rpc info', backend: 'luci.zte-pon.status_json',
  path: '/cgi-bin/luci/admin/network/zte-pon/config', rx: '-18.50'
};
const tyfza = {
  board: 'TYFZA1', port: 'pon0', tools: 'info wan tyfza1 tyfza1-rpc', wan: 'pon0',
  backend: ['luci.pon-info.status', 'luci.tyfza1-pon.status'], path: '/cgi-bin/luci/admin/onu/config', rx: '-20.00'
};
const cases = lite ? [
  { board: 'JDCloud RE-CP-02', wan: 'wan' },
  { board: 'CMCC PZ-L8', wan: 'wan.41' }
] : [
  { board: 'ZTE WiFi Router', tools: 'zte zte-rpc info wan tyfza1-rpc ctl', wan: 'pon0.41' },
  zte,
  { ...zte, tools: 'zte zte-wan zte-rpc wan', wan: 'pon.41' },
  { ...zte, tools: 'zte zte-mgr info', backend: 'file.exec' },
  { ...zte, state: 'loss', rx: null },
  { ...zte, state: 'error', rx: null },
  { board: 'AN7581', port: 'pon0', tools: 'ctl info wan airoha', wan: 'pon0.41',
    backend: 'file.exec', path: '/cgi-bin/luci/admin/network/pon/config', rx: '-20.25' },
  tyfza,
  { ...tyfza, state: 'epon' },
  { ...tyfza, state: 'sync', tools: 'info wan tyfza1', backend: 'luci.pon-info.status' },
  { board: 'No plugin', port: 'pon1', tools: '', backend: [] }
];

function installFixtures(fixture) {
  window._gwrtBoardModel = fixture.board;
  window.calls = [];
  window.gwrtOpenModal = href => { window.destination = href; };
  window.showPortSettings = (port, role) => { window.opened = [port.name, role]; };
  window.L = { naturalCompare: (a, b) => a.localeCompare(b) };
  const lan = fixture.lite ? ['lan1', 'lan2', 'lan3'] : ['lan1'];
  const down = fixture.state === 'loss';
  const epon = fixture.state === 'epon';
  const response = data => ({ code: 0, stdout: JSON.stringify(data) });
  window.rpc = async (obj, method, params = {}) => {
    const key = obj + '.' + method;
    window.calls.push({ key, params });
    switch (params.command === '/usr/sbin/zte-pon-mgr' ? 'luci.zte-pon.status_json' : key) {
      case 'luci.getBuiltinEthernetPorts':
        if (fixture.lite) return [...lan, 'wan'].map(device => ({ device }));
        return fixture.port ? [{ device: 'lan1' }] : [
          { device: 'lan1' }, { device: 'wan' }, { device: 'pon0', role: 'wan' }
        ];
      case 'luci-rpc.getWirelessDevices': return {};
      case 'network.interface.status':
        return { device: params.interface === 'wan' ? fixture.wan : 'br-lan' };
      case 'uci.get':
        if (params.config === 'network') return { value: params.section === 'wan' ? fixture.wan : 'br-lan' };
        if (params.config === 'pon_wan') return { values: { settings: { vlan: '41', proto: 'dhcp' } } };
        return { values: {} };
      case 'network.device.status':
        if (params.name === 'br-lan') return { 'bridge-members': lan };
        if (params.name === 'pon1') return { __rpcError: 4 };
        return { present: true, carrier: !down, speed: 1000, statistics: { rx_bytes: 2048, tx_bytes: 1024 } };
      case 'luci.zte-pon.status_json':
        if (fixture.state === 'error') return { __rpcError: 4 };
        return response({
          schema_version: 2,
          driver: { present: true, mode: 'xgpon', rx_los: down ? '1' : '0', service_ready: down ? '0' : '1',
            onu_state: down ? 'O1 (Initial)' : 'O5 (Operation)', onu_state_num: down ? 1 : 5 },
          optical: { rx_power_dbm: down ? null : -18.5, tx_power_dbm: down ? null : 2.8,
            temp_c: down ? null : 36.75, vcc_v: 3.31, tx_bias_ma: 8.25 }
        });
      case 'file.exec':
        return response({
          schema_version: 1, line: { active_mode: 'gpon', lifecycle: 'operational', optical_signal: true },
          frontend: { rx_power_dbm: -20.25, tx_power_dbm: 1.2, temperature_celsius: 37 },
          registration: { onu_state: 'O5' }
        });
      case 'luci.tyfza1-pon.status':
        return epon
          ? { serdes: { mode: 'epon', configured: '1' }, mpcp: { enabled: '1', registered: '0000000a' } }
          : { serdes: { mode: 'xgpon', configured: '1' }, mac: { activation: 'O5', prepared: '1', onu_id: '21' },
              mpcp: { enabled: '0' } };
      case 'luci.pon-info.status':
        return { backend: { sysfs_available: true }, net: { pon0: { present: true } },
          link: { transceiver: { rx_power_raw: 100, tx_power_raw: 10000, temperature_raw: 9472, voltage_raw: 33000 },
            serdes: { mode: 'xgpon', gearbox_ready: '1' }, state: { family: 'gpon' }, optical: { rx_los: '0' } } };
      default: throw new Error('Unexpected call ' + key);
    }
  };
}

async function checkLayout(page) {
  const overflow = await page.evaluate(async () => {
    await document.fonts.ready;
    const nodes = document.querySelectorAll('html, #gwrtPortStripWrap, #gwrtPortStrip, .gwrt-port.pon *, .gwrt-pon-panel, #gwrtPonOptics, .gwrt-pon-grid');
    return [...nodes].filter(n => n.scrollWidth > n.clientWidth + 1)
      .map(n => [n.id || n.className || n.tagName, n.scrollWidth, n.clientWidth]);
  });
  assert.deepEqual(overflow, [], 'No horizontal overflow on the page, ports or panel');
}

async function checkWanLayout(page, panel) {
  const viewport = page.viewportSize();
  const protocol = panel.locator('#gwrt_pon_wan_proto');
  const original = await protocol.inputValue();
  for (const width of [viewport.width, viewport.width < 768 ? 320 : 768]) {
    await page.setViewportSize({ width, height: viewport.height });
    for (const proto of ['pppoe', 'static', 'dhcp', 'none']) {
      await protocol.selectOption(proto);
      const controls = await panel.evaluate(root => {
        const rect = n => n.getBoundingClientRect();
        const rows = [...root.querySelectorAll('.gwrt-sf')].filter(n => n.offsetWidth);
        const fields = rows.map(row => row.querySelector(':scope > input, :scope > select')).filter(Boolean);
        const bounds = rect(root.querySelector('#gwrtPonTraffic'));
        const toggle = rect(root.querySelector('.gwrt-switch'));
        const cancel = rect(root.querySelector('#gwrtPonCancel'));
        const save = rect(root.querySelector('#gwrtPonSave'));
        const near = (a, b) => Math.abs(a - b) <= 1;
        return {
          fields: fields.map(n => n.id.replace('gwrt_pon_wan_', '')),
          inputs: fields.every(n => near(rect(n).left, rect(fields[0]).left) &&
            near(rect(n).right, bounds.right) && near(rect(n).height, rect(fields[0]).height)),
          labels: rows.every(row => {
            const label = rect(row.firstElementChild);
            const control = rect(row.lastElementChild);
            return near(label.left, bounds.left) && label.right < control.left &&
              near(label.top + label.height / 2, control.top + control.height / 2);
          }),
          toggle: near(toggle.right, bounds.right),
          buttons: near(cancel.top, save.top) && near(cancel.height, save.height) &&
            cancel.left >= bounds.left - 1 && cancel.right < save.left && near(save.right, bounds.right)
        };
      });
      const extra = proto === 'pppoe' ? ['username', 'password'] : proto === 'static' ? ['ipaddr', 'gateway'] : [];
      assert.deepEqual(controls, {
        fields: ['vlan', 'proto', ...extra], inputs: true, labels: true, toggle: true, buttons: true
      }, width + 'px ' + proto + ' WAN fields, switch and actions must align');
      await checkLayout(page);
    }
  }
  await page.setViewportSize(viewport);
  await protocol.selectOption(original);
}

async function checkWanSave(page) {
  await page.evaluate(() => {
    window.writes = [];
    window.toasts = [];
    window.gwrtToast = (message, type) => toasts.push({ message, type });
    const read = window.rpc;
    window.rpc = async (obj, method, params) => {
      if (obj === 'uci' && method === 'get' && params.config === 'pon_wan')
        return window.settings ? { values: { settings: { ...settings } } } : { __rpcError: 4 };
      if ((obj === 'uci' && method !== 'get') || params.command === '/usr/libexec/pon-wan-apply') {
        writes.push({ method, ...params });
        if (method === 'exec') return { code: window.applyCode };
        return {};
      }
      return read(obj, method, params);
    };
    window.openWan = data => {
      window.settings = data;
      window.applyCode = 0;
      writes.length = toasts.length = 0;
      showPonPanel({ name: 'pon0', pon: true });
    };
  });
  const save = page.locator('#gwrtPonSave');
  const writes = () => page.evaluate(() => writes);
  await page.evaluate(() => openWan(null));
  assert.equal(await save.isVisible(), false, 'Missing service settings must not expose a broken save button');
  await page.evaluate(() => openWan({ enabled: '1', proto: 'pppoe', vlan: '41',
    pppoe_username: 'example', pppoe_password: 'fixture' }));
  assert.equal(await page.locator('#gwrt_pon_wan_password').inputValue(), '');
  await save.click();
  assert.deepEqual(await writes(), [], 'Unchanged settings must not reload WAN');
  await page.locator('#gwrt_pon_wan_vlan').fill('42');
  await page.evaluate(() => { window.applyCode = 1; });
  await save.click();
  const [change, commit, apply] = await writes();
  assert.deepEqual(change, { method: 'set', config: 'pon_wan', section: 'settings', values: { vlan: '42' } });
  assert.deepEqual(commit, { method: 'commit', config: 'pon_wan' });
  assert.deepEqual(apply, { method: 'exec', command: '/usr/libexec/pon-wan-apply', params: ['apply'] });
  assert.equal(await page.evaluate(() => toasts.at(-1).type), 'error');
  assert.equal(await save.isEnabled(), true);
  await page.evaluate(() => { window.applyCode = 0; });
  await save.click();
  assert.deepEqual((await writes()).map(w => w.method), ['set', 'commit', 'exec', 'exec']);
  assert.equal(await page.evaluate(() => toasts.at(-1).type), 'success');
  await page.evaluate(() => openWan({ enabled: '1', proto: 'static', vlan: '41',
    ipaddr: '192.0.2.3', netmask: '255.255.255.128' }));
  const ip = page.locator('#gwrt_pon_wan_ipaddr');
  assert.equal(await ip.inputValue(), '192.0.2.3/25');
  await ip.fill('192.0.2.4/33');
  await save.click();
  assert.deepEqual(await writes(), []);
  await ip.fill('192.0.2.4/26');
  await save.click();
  assert.deepEqual((await writes())[0].values, { ipaddr: '192.0.2.4', netmask: '255.255.255.192' });
  await page.evaluate(() => openWan({ enabled: '0' }));
  await page.waitForTimeout(750);
  assert.equal(await save.isEnabled(), true, 'The previous save must not close a new panel');
  await save.click();
  assert.deepEqual(await writes(), []);
}

async function checkPage(page, fixture) {
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.setDefaultTimeout(4000);
  const ports = lite ? '' : `data-pon-ports="${fixture.port || ''}"`;
  const tools = lite ? '' : `data-pon-tools="${fixture.tools}"`;
  await page.setContent(`<!doctype html><html lang="zh-CN" data-theme="dark" ${ports}>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <body><div id="gwrt-dashboard-container" class="gwrt-dashboard active" ${tools}>${strip}</div></body></html>`);
  await page.addStyleTag({ content: css });
  await page.evaluate(installFixtures, { ...fixture, lite });
  await page.addScriptTag({ content: scripts });
  assert.deepEqual(errors, []);
  const names = lite ? ['network', 'status'] :
    ['network', 'onu', 'pon', 'ponwan', 'pon-info', 'zte-pon', 'tyfza1-pon', 'ontmode', 'fttr'];
  const menus = await page.evaluate(async names => {
    await refreshPorts();
    const items = names.map((name, i) => ({ name, title: name, order: i + 1 }));
    const children = Object.fromEntries(items.map(item => [item.name, item]));
    return [gwrtMenuChildren({ children }), sortMenuChildren(items)].map(list => list.map(item => item.name));
  }, names);
  for (const list of menus) assert.deepEqual(list, lite || fixture.port ? names : ['network']);
  await checkLayout(page);
  const pon = page.locator('.gwrt-port.pon');
  const calls = await page.evaluate(() => window.calls);
  const telemetry = calls.filter(c => c.key.includes('pon') || c.key === 'file.exec');
  if (!fixture.port) {
    assert.equal(await pon.count(), 0);
    assert.equal(await page.locator('[data-gwrt-port-name^="pon"]').count(), 0);
    assert.equal(await page.locator('[data-gwrt-port-name="wan"]').count(), 1);
    assert.equal(await page.locator('[data-gwrt-port-name*="."]').count(), 0);
    if (lite) {
      const cards = page.locator('#gwrtPortStrip .gwrt-port:visible');
      assert.deepEqual(await cards.evaluateAll(nodes => nodes.map(n => n.dataset.gwrtPortName).sort()),
        ['lan1', 'lan2', 'lan3', 'wan']);
    }
    await page.locator('.group-wan .gwrt-port.wan.up[data-gwrt-port-name="wan"]').click();
    assert.deepEqual(await page.evaluate(() => window.opened), ['wan', 'wan']);
    await page.locator('.group-lan .gwrt-port.lan.up[data-gwrt-port-name="lan1"]').press('Enter');
    assert.deepEqual(await page.evaluate(() => window.opened), ['lan1', 'lan']);
    assert.equal(await page.locator('#gwrtPonOverlay, [data-gwrt-pon]').count(), 0);
    assert.doesNotMatch(await page.locator('#gwrtPortStrip').innerText(), /PON|光链路/);
    assert.deepEqual(telemetry, []);
    assert(!calls.some(c => /^pon/.test(c.params.config || c.params.name || '')));
    assert.deepEqual(errors, []);
    return;
  }
  assert.equal(await pon.count(), 1);
  assert.equal(await pon.locator('.gwrt-port-gear:visible').count(), 0, 'The mode label has room on narrow cards');
  assert.equal(await pon.getAttribute('data-gwrt-port-name'), fixture.port);
  assert.equal(await page.locator('[data-gwrt-port-name*="."]').count(), 0);
  assert.deepEqual(telemetry.map(c => c.key), [].concat(fixture.backend));
  if (fixture.backend === 'file.exec') {
    assert.deepEqual(telemetry[0].params, fixture.port === 'pon'
      ? { command: '/usr/sbin/zte-pon-mgr', params: ['status-json'] }
      : { command: '/usr/sbin/ponctl', params: ['--device', 'pon0', 'status', '--json'] });
  }
  const card = await pon.innerText();
  if (fixture.rx) {
    assert(card.includes(fixture.rx), card);
    assert.equal(await pon.evaluate(n => n.classList.contains('up')), fixture.state !== 'sync', card);
    if (fixture.state === 'sync') assert.doesNotMatch(card, /已注册/);
  } else {
    assert(!await pon.evaluate(n => n.classList.contains('up')), card);
    assert.doesNotMatch(card, /NaN|null|undefined|0\.00 dBm|0\.0 °C/);
    assert(card.includes(fixture.state === 'loss' ? '等待光信号' : '光链路状态暂不可用'), card);
  }
  await pon.click();
  const panel = page.locator('#gwrtPonOverlay');
  await panel.waitFor({ state: 'visible' });
  const text = await panel.innerText();
  assert.doesNotMatch(text, /NaN|null|undefined|<span|<div/);
  const totals = await panel.locator('#gwrtPonTraffic').innerText();
  if (fixture.port === 'pon1') assert.doesNotMatch(totals, /0 B/);
  else assert.match(totals, /2\.0 KB/);
  if (fixture.rx) {
    assert(text.includes(fixture.rx), text);
    const fill = await panel.locator('.gwrt-sig-fill').boundingBox();
    const bar = await panel.locator('.gwrt-sig-bar').boundingBox();
    assert(fill?.height > 0 && fill.width > 0 && fill.width < bar.width, 'Visible partial signal bar');
    assert.notEqual(await panel.locator('.gwrt-sig-fill').evaluate(n => getComputedStyle(n).backgroundColor), 'rgba(0, 0, 0, 0)');
  } else {
    assert.doesNotMatch(text, /0\.00 dBm|0\.0 °C/);
  }
  if (fixture.board === 'TYFZA1') {
    if (fixture.state === 'epon') assert.match(text, /EPON/);
    else if (fixture.state === 'sync') assert.doesNotMatch(text, /O5|已注册/);
    else assert.match(text, /O5/);
  }
  if (fixture.port !== 'pon0') {
    assert.equal(await panel.locator('#gwrt_pon_wan_enabled').count(), 0);
  } else {
    assert.equal(await panel.locator('#gwrt_pon_wan_vlan').inputValue(), '41');
    if (fixture.board === 'AN7581') {
      await checkWanLayout(page, panel);
      await checkWanSave(page);
    }
  }
  await checkLayout(page);
  const zteWan = fixture.tools.split(' ').includes('zte-wan');
  assert.equal(await panel.locator('#gwrtPonBindBtn').count(), zteWan ? 1 : 0);
  if (fixture.port === 'pon') {
    assert.equal(await panel.locator('#gwrtPonSave, input, select').count(), 0);
    assert(!await page.evaluate(() => calls.some(c => c.params.config === 'pon_wan' || c.params.config === 'pon')));
    if (zteWan) {
      assert(await panel.locator('.gwrt-pon-links a').evaluateAll(links => links.every(link => {
        const box = link.getBoundingClientRect();
        const panel = link.closest('.gwrt-pon-panel').getBoundingClientRect();
        return box.top >= panel.top && box.bottom <= Math.min(panel.bottom, innerHeight);
      })), 'PON settings must be visible without scrolling past optical readings');
      await panel.locator('#gwrtPonBindBtn').click();
      assert.equal(await page.evaluate(() => window.destination), '/cgi-bin/luci/admin/network/zte-pon/status');
      await panel.waitFor({ state: 'detached' });
      await page.evaluate(() => { window.destination = null; });
      await pon.click();
      await panel.waitFor({ state: 'visible' });
    }
  }
  if (fixture.path) {
    await panel.locator('#gwrtPonLineBtn').click();
    await page.waitForFunction(() => !!window.destination);
    assert.equal(await page.evaluate(() => window.destination), fixture.path);
  } else {
    assert.equal(await panel.locator('#gwrtPonLineBtn').count(), 0);
    await panel.locator('#gwrtPonClose').click();
  }
  await panel.waitFor({ state: 'detached' });
  assert.deepEqual(errors, []);
}

async function checkOverview(browser) {
  const page = await browser.newPage({ offline: true });
  const cards = part(template, '<style>', '<div class="gwrt-home-menu-shell"').replace(/{%.*?%}|{{.*?}}/g, '');
  await page.setContent('<!doctype html><html lang="zh-cn" data-theme="dark"><body data-page="admin-status-overview">' +
    '<div class="main"><div class="main-right"><div id="maincontent"><div class="container">' + cards);
  await page.addStyleTag({ content: css });
  await page.evaluate(async () => {
    const values = {
      MemVal: '已用 138.3 MB / 479.2 MB', SwapVal: '已用 20.1 MB / 256.0 MB',
      RootfsVal: '已用 109.2 MB / 200.1 MB', DiskVal: '已用 128.73 GB / 237.25 GB',
      SocModel: 'ipq6018*4', Coremark: '8645', ChipText: 'eMMC (三星)', ChipSub: '寿命剩余 90%~100%',
      Nat1: 'NAT1 规则已启用', CpuCores: '4 核', CpuFreq: '1.80', CpuFreqUnit: 'GHz', Cpu: '20%',
      CpuLoad: ' · 均 0.28', Temp: '51.0', WifiTemp: '56°C', NssRx: '101.42 MB/s', NssTx: '12.1 MB/s',
      Nss: '1.5', NssCores: '2 核', NssSub: '2 核 · 占用 38%', Ppe: '1800', PpeEngines: '2 颗 · 表 16K',
      PpeSub: '占用 11% · NPU 接管 1248', Npu: '4', NpuFw: 'fw 1.2.0.10', NpuSub: '绑 2 PPE · 共 1800 条'
    };
    for (const [key, value] of Object.entries(values)) document.getElementById('gwrt' + key).textContent = value;
    document.getElementById('gwrtWifiTempWrap').hidden = document.getElementById('gwrtChipRow').hidden = false;
    await document.fonts.ready;
  });
  for (const width of [375, 640, 641, 768, 900, 901, 1024, 1100, 1200, 1280, 1440]) {
    await page.setViewportSize({ width, height: 1024 });
    for (const mode of ['cpu', 'ppe', 'nss']) {
      const clipped = await page.evaluate(mode => {
        const el = name => document.getElementById('gwrt' + name);
        el('AccelNote').hidden = mode !== 'cpu';
        el('PpeTile').hidden = el('NpuTile').hidden = mode !== 'ppe';
        el('NssTile').hidden = el('NssTrafficTile').hidden = mode !== 'nss';
        const issues = [];
        for (const card of document.querySelectorAll('.gwrt-accel-card,[data-gwrt="memstore"]')) {
          const bounds = card.getBoundingClientRect();
          for (const node of [card, ...card.querySelectorAll('*')]) {
            if (!node.clientWidth) continue;
            const box = node.getBoundingClientRect();
            if (node.scrollWidth > node.clientWidth + 2 || node.scrollHeight > node.clientHeight + 2 ||
                box.right > bounds.right + 1 || box.bottom > bounds.bottom + 1)
              issues.push(node.id || node.className);
          }
        }
        if (el('NatRow').firstElementChild.getBoundingClientRect().right > el('Nat1').getBoundingClientRect().left + 1)
          issues.push('Overlapping NAT status');
        return issues;
      }, mode);
      assert.deepEqual(clipped, [], width + 'px ' + mode + ' overview cards');
    }
  }
  await page.close();
  console.log('PASS overview storage, Full Cone, CPU, PPE / NPU and NSS cards at 11 widths');
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.GWRT_CHROME || '/usr/bin/google-chrome',
    headless: true, args: ['--disable-background-networking', '--no-sandbox'] });
  try {
    await checkOverview(browser);
    for (const viewport of [{ width: 1440, height: 900 }, { width: 375, height: 812 }]) {
      const context = await browser.newContext({ viewport, isMobile: viewport.width < 768, offline: true });
      await context.route('**/*', route => route.abort());
      for (const fixture of cases) {
        const page = await context.newPage();
        try {
          await checkPage(page, fixture);
        } catch (e) {
          console.error(viewport.width, fixture.board, fixture.state || 'normal');
          throw e;
        } finally {
          await page.close();
        }
      }
      await context.close();
      console.log(lite ? `PASS ${viewport.width}px GWRT Lite WAN/LAN ports and menus without PON UI or queries` :
        `PASS ${viewport.width}px GWRT ports and menus, ZTE/AN7581/TYFZA1 telemetry, loss, unavailable RPC and configuration links`);
    }
  } finally {
    await browser.close();
  }
})().catch(e => { console.error(e); process.exitCode = 1; });
