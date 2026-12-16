/* Exercise the real dashboard Mesh renderer in Chrome with isolated zte-mesh RPC data. */
const fs = require('fs');
const path = require('path');
const assert = require('assert/strict');
const { chromium } = require(process.env.GWRT_PLAYWRIGHT || '/home/godsun/node_modules/playwright');
const root = path.resolve(__dirname, '../..');
const canonical = path.join(root,'gwrt-theme-V3/theme/luci-theme-gwrt');
const theme = process.env.GWRT_TEST_THEME || (fs.existsSync(canonical)?canonical:path.join(root,'package/gwrt-theme/luci-theme-gwrt'));
const source = fs.readFileSync(path.join(theme, 'root/usr/share/ucode/luci/template/admin_status/index_gwrt.ut'), 'utf8');
const normalization = source.match(/^function normMac\(s\)\{[\s\S]*?^\}/m);
const productIcon = source.match(/^function gwrtProductIcon\(device,fallback\)\{[\s\S]*?^\}/m);
const start = source.indexOf('function gwrtMeshNodeKey(');
const end = source.indexOf('function renderPortStrip(', start);
assert(normalization && productIcon && start >= 0 && end > start, 'Mesh renderer not found in '+theme+'; set GWRT_TEST_THEME to the installed theme package');
const normalize = normalization[0];
const code = productIcon[0] + '\n' + source.slice(start, end);
(async () => {
  const browser = await chromium.launch({headless:true, executablePath:process.env.GWRT_CHROME || '/usr/bin/google-chrome', args:['--no-sandbox']});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}});
    await page.setContent('<div id="gwrtMeshInfo"></div>');
    await page.evaluate(() => {
      window.esc = s => String(s || '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
      window.toasts = []; window.calls = []; window.rpcCache = {};
      window.gwrtToast = (text, kind) => toasts.push({text,kind});
      window.gwrtOpenModal = (url,title) => { window.lastModal={url,title}; };
      window.fixture = {
        dashboard: {
          service_running: true, enabled: true, role: 'controller',
          local_node_id: '020000000001', controller_ip: '192.0.2.1',
          ssid: 'gwrt-mesh', ssid_5g: 'gwrt-mesh-5G',
          nodes: [
            {type:'report', node_id:'020000000001', role:'controller', hostname:'GWRT', model:'Test', ip:'192.0.2.1'},
            {type:'report', node_id:'020000000003', role:'agent', hostname:'Satellite', model:'AP', ip:'192.0.2.3', backhaul_type:'wired', parent_node_id:'020000000001'}
          ],
          discovered_neighbors: [
            {al_mac:'02:00:00:00:00:02', ip:'192.0.2.2', model:'AP <img src=x>', vendor:'Test', proto:'lldp'},
            {al_mac:'020000000002', ip:'192.0.2.2', model:'Duplicate'},
            {al_mac:'020000000003', model:'Member'},
            {al_mac:'020000000001', model:'Self'}
          ]
        },
        enroll: {ok:true}
      };
      window.rpc = async (obj, method, args) => {
        calls.push({obj, method, args});
        if (obj==='luci.zte_mesh' && method==='get_dashboard') return fixture.dashboard;
        if (obj==='luci.zte_mesh' && method==='mesh_action') return fixture.enroll;
        return {__rpcError:4};
      };
      window.rpcD = window.rpc;
      window.rpcCached = (key, ttl, obj, method, params) => rpc(obj, method, params);
    });
    await page.addScriptTag({content:normalize+'\n'+code});
    await page.evaluate(() => renderMeshInfo());
    assert.equal(await page.locator('[data-gwrt-mesh-add]').count(), 1, 'only one valid new AP is offered');
    assert.equal(await page.locator('#gwrtMeshInfo img').count(), 0, 'device names remain text');
    await page.locator('[data-gwrt-mesh-add]').click();
    assert.equal(await page.locator('[data-gwrt-mesh-add]:disabled').count(), 1, 'pending addition stays disabled');
    assert.equal(await page.evaluate(() => calls.filter(c=>c.method==='mesh_action').length), 1, 'enroll calls luci.zte_mesh mesh_action');
    assert.equal(await page.evaluate(() => calls.filter(c=>c.method==='mesh_action')[0].args.payload.cmd), 'enroll_ext_ap');
    await page.evaluate(() => {
      fixture.dashboard.discovered_neighbors=[];
      fixture.dashboard.nodes.push({type:'report', node_id:'020000000002', role:'agent', hostname:'New AP', model:'AP', ip:'192.0.2.2', backhaul_type:'wired', parent_node_id:'020000000001'});
      return renderMeshInfo();
    });
    assert.equal(await page.locator('[data-gwrt-mesh-add]').count(), 0, 'joined AP disappears from discovery');
    assert.equal(await page.evaluate(() => toasts.filter(t=>t.kind==='success').length), 1, 'success follows topology membership');
    await page.evaluate(() => {
      fixture.dashboard.discovered_neighbors=[{al_mac:'02:00:00:00:00:04', ip:'192.0.2.4', model:'Reject'}];
      fixture.enroll={ok:false, error:'not_found'};
      return renderMeshInfo();
    });
    await page.locator('[data-gwrt-mesh-add]').click();
    assert.equal(await page.locator('[data-gwrt-mesh-add]:disabled').count(), 0, 'failure permits retry');
    assert(await page.evaluate(() => toasts.some(t=>t.kind==='error')), 'failure is visible');
    await page.evaluate(() => {
      fixture.dashboard.enabled=false;
      fixture.dashboard.role='unconfigured';
      fixture.dashboard.discovered_neighbors=[];
      return renderMeshInfo();
    });
    assert((await page.locator('#gwrtMeshInfo').innerText()).includes('EasyMesh 未开启'), 'disabled state is shown');
    await page.locator('.gwrt-mesh-manage').click();
    assert.equal(await page.evaluate(() => lastModal.url), '/cgi-bin/luci/admin/network/zte-mesh/overview', 'manage links to EasyMesh page');
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 390, 'mobile width remains bounded');
    console.log('PASS EasyMesh discovery, deduplication, escaping, enroll, completion, failure/retry, disabled state, management link and mobile width');
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exit(1);});
