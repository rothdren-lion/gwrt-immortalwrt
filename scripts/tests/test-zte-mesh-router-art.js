const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.resolve(__dirname, '../..');
const themeDirs = [
  path.join(root, 'gwrt-theme-V3/theme/luci-theme-gwrt'),
  path.join(root, 'package/gwrt-theme/luci-theme-gwrt'),
  path.join(root, 'package/gwrt-theme/luci-theme-gwrt/luci-theme-gwrt')
];
const apiFile = path.join(root, 'package/luci-app-zte-mesh/htdocs/luci-static/resources/zte-mesh/api.js');
const themeJs = fs.readFileSync(path.join(themeDirs[0], 'htdocs/luci-static/gwrt/resources/router-models.js'), 'utf8');
const apiSrc = fs.readFileSync(apiFile, 'utf8');
const routersDir = path.join(themeDirs[0], 'htdocs/luci-static/gwrt/img/routers');

// theme matcher
const themeCtx = { window: {} };
vm.runInNewContext(themeJs, themeCtx);
const themeImage = themeCtx.window.gwrtRouterImage;
assert.equal(typeof themeImage, 'function', 'theme router image resolver missing');

// zte-mesh api matcher (wrap LuCI module body)
const apiCtx = {
  console,
  Promise,
  setTimeout,
  clearTimeout,
  encodeURIComponent,
  L: { resource: (res, file) => '/luci-static/resources/' + res + '/' + file },
  baseclass: { extend: o => o },
  rpc: { declare: () => () => Promise.resolve({}) },
  uci: { load: () => Promise.resolve() }
};
const apiModule = vm.runInNewContext('(function(){\n' + apiSrc + '\n})()', apiCtx);
assert.equal(typeof apiModule.routerArtUrl, 'function', 'zte-mesh routerArtUrl missing');

const samples = [
  ['TP-Link TL-XDR6088', 'TPLINK_XDR6088易展Turbo.png'],
  ['TL-XDR6088', 'TPLINK_XDR6088易展Turbo.png', { vendor: 'TP-Link' }],
  ['Huawei AX3', '华为_AX3.png'],
  ['H3C Magic NX30 Pro', 'H3C_NX30Pro.png'],
  ['Phicomm K3', '斐讯_K3.png'],
  ['荣耀路由4', '荣耀_路由4.png'],
  ['HONOR Router 4', '荣耀_路由4.png'],
  ['Oray X4', '蒲公英_X4.png'],
  ['蒲公英 X4', '蒲公英_X4.png'],
  ['华为凌霄Q6网线版', '华为_凌霄Q6网线版.png'],
  ['Xiaomi Mi Router 4A 100M Edition', '小米_4A千兆版.png'],
  ['Xiaomi Redmi AX5400', 'Redmi_AX5.png'],
  ['ipTIME AX3000M', '小米_AX3000.png']
];
for (const [model, file, extra] of samples) {
  const dev = Object.assign({ model }, extra || {});
  const t = themeImage(dev);
  assert.ok(t.endsWith('/' + encodeURIComponent(file)), `theme ${model} -> ${t}`);
  const a = apiModule.routerArtUrl(dev);
  assert.equal(a, '/luci-static/gwrt/img/routers/' + encodeURIComponent(file), `api ${model} -> ${a}`);
  assert.ok(fs.existsSync(path.join(routersDir, file)), `missing theme image ${file}`);
}
// oem_name / model fields from zte-mesh nodes and discovered_neighbors
assert.ok(apiModule.routerArtUrl({ oem_name: 'TP-LINK TL-XDR5480' }).endsWith('%E6%98%93%E5%B1%95Turbo.png'));
assert.equal(apiModule.routerArtUrl({ model: 'Unknown Router XYZ' }), '');
assert.equal(apiModule.routerArtUrl(null), '');
// no wifiroam asset path
for (const file of [apiFile, path.join(themeDirs[0], 'htdocs/luci-static/gwrt/resources/router-models.js')]) {
  const text = fs.readFileSync(file, 'utf8');
  assert(!text.includes('/wifiroam/router/'), file + ' still references wifiroam router art');
}
// every mapped file exists in every full theme copy; embedded zte-mesh data matches theme
const models = JSON.parse(themeJs.match(/var models = (\{.*?\});/s)[1]);
const tokens = JSON.parse(themeJs.match(/var tokens = (\[.*?\]);/s)[1]);
const apiModels = JSON.parse(apiSrc.match(/var ROUTER_ART_MODELS = (\{.*?\});/s)[1]);
const apiTokens = JSON.parse(apiSrc.match(/var ROUTER_ART_TOKENS = (\[.*?\]);/s)[1]);
assert.deepEqual(apiModels, models, 'zte-mesh router art map differs from theme');
assert.deepEqual(apiTokens, tokens, 'zte-mesh router art tokens differ from theme');
for (const file of new Set(Object.values(models))) {
  for (const dir of themeDirs) {
    assert.ok(fs.existsSync(path.join(dir, 'htdocs/luci-static/gwrt/img/routers', file)),
      `missing ${file} in ${dir}`);
  }
}
// exhaustive: every mapped model/token resolves in both implementations
for (const model of Object.keys(models)) {
  const expected = '/luci-static/gwrt/img/routers/' + encodeURIComponent(models[model]);
  assert.equal(themeImage({ model }), expected, 'theme exact ' + model);
  assert.equal(apiModule.routerArtUrl({ model }), expected, 'api exact ' + model);
}
for (const [brand, model, file] of tokens) {
  const dev = { model: brand + ' ' + model };
  const expected = '/luci-static/gwrt/img/routers/' + encodeURIComponent(file);
  assert.ok(themeImage(dev).endsWith('/' + encodeURIComponent(file)), 'theme token ' + dev.model);
  assert.equal(apiModule.routerArtUrl(dev), expected, 'api token ' + dev.model);
}
// extra product images restored from wifiroam set
for (const file of ['斐讯_K3.png', '华为_凌霄Q6网线版.png', '华为_AX3.png', '蒲公英_X4.png', '荣耀_路由4.png']) {
  assert.ok(fs.existsSync(path.join(routersDir, file)), 'missing restored image ' + file);
}
console.log('PASS zte-mesh router art (theme + zte-mesh UI, %d models, %d tokens)',
  Object.keys(models).length, tokens.length);
