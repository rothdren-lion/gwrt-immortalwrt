// Exercise the actual LuCI views inside GWRT's iframe. All requests stay in Playwright.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.GWRT_PLAYWRIGHT || 'playwright');
const repo = path.resolve(__dirname, '../..');
const theme = path.resolve(process.env.GWRT_TEST_THEME || path.join(repo, 'gwrt-theme-V3/theme/luci-theme-gwrt'));
const www = process.env.GWRT_TEST_LUCI_WWW;
const assets = [path.join(theme, 'htdocs'), ...(www ? [www] : [
  path.join(repo, 'zte-gwrt/package/zte/luci-app-zte-pon/htdocs'),
  path.join(repo, 'zte-gwrt/feeds/luci/modules/luci-base/htdocs')
])];
const template = fs.readFileSync(path.join(theme, 'root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut'), 'utf8');
const modal = template.slice(template.indexOf('var gwrtModalEl=null;'), template.indexOf('var gwrtHomeMenuActive='));
assert(modal.includes('function gwrtOpenModal('));
const head = `<!doctype html><html lang="en" data-theme="dark"><head><meta charset="utf-8">
  <link rel="stylesheet" href="/luci-static/gwrt/css/cascade.css">`;

function viewHtml(view) {
  const requestpath = ['admin', 'network', 'zte-pon', view];
  const env = {
    media: '/luci-static/gwrt', resource: '/luci-static/resources', scriptname: '/cgi-bin/luci',
    pathinfo: '/' + requestpath.join('/'), documentroot: '/www', requestpath, dispatchpath: requestpath,
    pollinterval: 5, ubuspath: '/ubus/', sessionid: 'mock', token: 'mock',
    nodespec: { action: { type: 'view', path: 'zte-pon/' + view } }
  };
  return head + `<script src="/luci-static/resources/cbi.js"></script><script src="/luci-static/resources/luci.js"></script>
    </head><body class="logged-in gwrt-embedded" data-page="${requestpath.join('-')}">
    <div class="main"><div class="main-right"><div id="maincontent"><div class="container">
    <div id="tabmenu" hidden></div><div id="view"></div></div></div></div></div>
    <script>L=new LuCI(${JSON.stringify(env)}); L.require('ui').then(ui=>ui.instantiateView('zte-pon/${view}'))</script>
    <script src="/luci-static/gwrt/resources/gwrt.js"></script></body></html>`;
}

function rpc(state, msg) {
  const [, object, method, args] = msg.params || [];
  const key = object + '.' + method;
  const ok = value => ({ code: 0, stdout: JSON.stringify(value) });
  let data = {};
  switch (key) {
    case 'luci.zte-pon.status_json':
      data = ok({
        schema_version: 2, driver: { present: true, onu_state: 'O5', service_ready: true },
        netdevs: { pon: { name: 'pon' } }, capabilities: { dual_bob: true },
        datapath: { candidates: [{ gem_id: 101, uni_vid: 41, ani_vid: 41, vlan_id: 41, vlan_act_str: 'PASS' }] }
      });
      break;
    case 'luci.zte-pon.bind_context':
      data = ok({ ok: true, pon_dev: 'pon', firewall_wan_zone_exists: true,
        wan: { exists: true, auto: true, proto: 'pppoe', device: 'eth1', wan6_bound: true } });
      break;
    case 'network.interface.dump': data = { interface: [] }; break;
    case 'file.list': data = { entries: [] }; break;
    case 'session.access': data = { access: true }; break;
    case 'uci.get': data = { values: args.config === 'pon' ? { main: state.main } : {} }; break;
    case 'uci.changes': data = { changes: state.changes }; break;
    case 'uci.set':
      Object.assign(state.main, args.values);
      state.changes[args.config] = [['set', args.section, 'ddm_rx_offset', args.values.ddm_rx_offset]];
      break;
    case 'uci.commit': delete state.changes[args.config]; break;
    case 'luci.zte-pon.apply':
    case 'luci.zte-pon.bind_wan':
      data = state.fail ? { code: 1, stderr: 'mock failure' } : ok({ ok: true });
      break;
  }
  if (['set', 'add', 'delete', 'commit', 'apply', 'exec', 'bind_wan'].includes(method))
    state.writes.push({ key, args });
  return { jsonrpc: '2.0', id: msg.id, result: [0, data] };
}

async function openView(browser, view, width) {
  const page = await browser.newPage({ offline: true, serviceWorkers: 'block', viewport: { width, height: 900 } });
  page.setDefaultTimeout(5000);
  const state = { main: { '.name': 'main', '.type': 'pon', '.index': 0, mode: 'xgpon', enabled: '1' },
    changes: {}, fail: true, writes: [] };
  const url = '/cgi-bin/luci/admin/network/zte-pon/' + view;
  const home = head + `</head><body><script>${modal}\ngwrtOpenModal('${url}', 'PON')</script></body></html>`;
  await page.route('**/*', route => {
    const req = route.request();
    const { hostname, pathname } = new URL(req.url());
    if (hostname !== 'test.invalid') return route.abort();
    if (pathname === '/' || pathname === url)
      return route.fulfill({ contentType: 'text/html', body: pathname === '/' ? home : viewHtml(view) });
    if (pathname.startsWith('/ubus/')) {
      const q = req.postDataJSON();
      return route.fulfill({ json: Array.isArray(q) ? q.map(m => rpc(state, m)) : rpc(state, q) });
    }
    if (pathname.startsWith('/luci-static/')) {
      const file = assets.map(base => path.join(base, pathname)).find(f => fs.existsSync(f));
      if (file) return route.fulfill({ path: file });
    }
    return route.fulfill({ status: 404 });
  });
  await page.goto('http://test.invalid/');
  const frame = page.frames().find(f => f.url().includes(url + '?gwrt_clean=1'));
  await frame.locator('.zpon-root').waitFor();
  await frame.evaluate(() => document.fonts.ready);
  return { page, frame, state };
}

async function checkLayout(frame, selector, width) {
  const boxes = await frame.locator(selector).evaluateAll(rows => rows.filter(r => r.offsetHeight).map(row => {
    const label = row.querySelector('label').getBoundingClientRect();
    const field = row.querySelector('.control-group, .cbi-checkbox, select, input').getBoundingClientRect();
    const center = rect => rect.top + rect.height / 2;
    return { left: field.left, right: field.right, height: field.height, labelLeft: label.left,
      stacked: label.bottom <= field.top, delta: Math.abs(center(label) - center(field)),
      toggle: row.querySelector('.cbi-checkbox input[type=checkbox]')?.getBoundingClientRect().width };
  }));
  assert(boxes.length >= 4, selector);
  const ref = boxes.find(b => !b.toggle);
  for (const b of boxes) {
    assert(Math.abs(ref.left - b.left) < 1 && Math.abs(ref.height - b.height) < 1, JSON.stringify(b));
    if (b.toggle != null) assert(b.toggle > 32, 'Switch track must contain its thumb');
    else assert(Math.abs(ref.right - b.right) < 1);
    assert(width < 560 ? b.stacked && Math.abs(b.labelLeft - b.left) < 1 : b.delta < 2, JSON.stringify(b));
  }
  assert(ref.right - ref.left > 210);
}

async function config(browser, width) {
  const { page, frame, state } = await openView(browser, 'config', width);
  const save = page.locator('.gwrt-modal-save');
  await frame.locator('[data-tab="auth"] a').click();
  await checkLayout(frame, '#cbi-pon .cbi-value', width);
  await frame.locator('#cbi-pon-main-loid_password button').click();
  await frame.locator('#cbi-pon-main-loid_password input[type=text]').waitFor();
  await checkLayout(frame, '#cbi-pon .cbi-value', width);
  await frame.locator('[data-tab="general"] a').click();
  await checkLayout(frame, '#cbi-pon .cbi-value', width);
  for (const fail of [true, false]) {
    state.fail = fail;
    const offset = fail ? '0.1' : '0.2';
    await frame.locator('input[id$=".ddm_rx_offset"]').fill(offset);
    await save.click();
    await frame.locator(fail ? '.alert-message.error' : '.alert-message.info').waitFor();
    await page.locator('.gwrt-modal-save:enabled').waitFor();
    assert.deepEqual(state.writes.map(w => w.key), ['uci.set', 'uci.commit', 'luci.zte-pon.apply']);
    const [set, commit] = state.writes.splice(0);
    assert.deepEqual([set.args.config, set.args.section, set.args.values.ddm_rx_offset, commit.args.config],
      ['pon', 'main', offset, 'pon']);
  }
  await page.close();
}

async function wan(browser, width) {
  const { page, frame, state } = await openView(browser, 'status', width);
  const open = frame.locator('.zpon-table .zpon-btn-primary');
  const dialog = frame.getByRole('dialog');
  const submit = dialog.getByRole('button', { name: 'Save & Reload WAN' });
  const username = dialog.locator('input[type=text]:not([readonly])');
  await open.click();
  await submit.waitFor();
  await checkLayout(frame, '.zpon-modal .zpon-form-row', width);
  await submit.click();
  await dialog.getByText(/enter the PPPoE username/).waitFor();
  assert.equal(state.writes.length, 0);
  await username.fill('testuser');
  await submit.click();
  await dialog.getByText(/enter the PPPoE password/).waitFor();
  assert.equal(state.writes.length, 0);
  await dialog.locator('input[type=password]').fill('testonly');
  await submit.click();
  await dialog.getByText('mock failure').waitFor();
  assert.equal(await username.inputValue(), 'testuser');
  assert(await submit.isEnabled());
  state.fail = false;
  await submit.click();
  await frame.getByText('WAN (PPPOE) bound to pon.41 and reloaded.').waitFor();
  await frame.locator('body:not(.modal-overlay-active)').waitFor();
  await open.click();
  await dialog.locator('select').first().selectOption('dhcp');
  await submit.click();
  await frame.getByText('WAN (DHCP) bound to pon.41 and reloaded.').waitFor();
  await frame.locator('body:not(.modal-overlay-active)').waitFor();
  assert.deepEqual(state.writes.map(w => w.key), Array(3).fill('luci.zte-pon.bind_wan'));
  const payload = (proto, user, pass) => `dev=pon.41\nvid=41\nproto=${proto}\nusername=${user}\npassword=${pass}\nbind_wan6=1\ndetach_conflict=0`;
  const pppoe = payload('pppoe', 'testuser', 'testonly');
  assert.deepEqual(state.writes.map(w => w.args.payload.trim()), [pppoe, pppoe, payload('dhcp', '', '')]);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.GWRT_CHROME || '/usr/bin/google-chrome',
    args: ['--disable-background-networking', '--no-sandbox'] });
  try {
    for (const width of [1440, 375]) {
      await config(browser, width);
      await wan(browser, width);
      console.log('PASS ZTE PON config and WAN binding at ' + width + 'px');
    }
  } finally { await browser.close(); }
})().catch(err => { console.error(err); process.exitCode = 1; });
