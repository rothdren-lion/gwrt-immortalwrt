#!/usr/bin/env node
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const root = path.resolve(__dirname, '../..');
const theme = path.join(root, 'gwrt-theme-V3/theme/luci-theme-gwrt');
const jsPath = path.join(theme, 'htdocs/luci-static/gwrt/resources/gwrt.js');
const aclPath = path.join(theme, 'root/usr/share/rpcd/acl.d/luci-theme-gwrt.json');
const helperPath = path.join(theme, 'root/usr/share/gwrt/dpi-apps.uc');
const rpcdPath = path.join(theme, 'root/usr/libexec/rpcd/gwrt-dpi');
const src = fs.readFileSync(jsPath, 'utf8');
const acl = JSON.parse(fs.readFileSync(aclPath, 'utf8'));
const helper = fs.readFileSync(helperPath, 'utf8');
const rpcd = fs.readFileSync(rpcdPath, 'utf8');

assert.deepStrictEqual(acl['luci-theme-gwrt'].read.ubus['gwrt-dpi'], ['apps']);
assert.ok(fs.statSync(rpcdPath).mode & 0o111, 'gwrt-dpi rpcd plugin must be executable');
assert.match(rpcd, /\/proc\/rtl9617c_dpi\/apps/);
assert.match(rpcd, /\/usr\/sbin\/sqm-npu-ctl/);
assert.match(helper, /RTL9617C_DPI_PROC/);
assert.match(helper, /GWRT_ZTE_SQM_CTL/);
assert.match(helper, /mac-snap/);

function extractLiteral(varname) {
	const start = src.indexOf('var ' + varname + '=');
	assert.notStrictEqual(start, -1, 'missing ' + varname);
	const begin = src.indexOf('=', start) + 1;
	const open = src[begin];
	const close = open === '{' ? '}' : ']';
	let depth = 0, quote = null, escaped = false;
	for (let i = begin; i < src.length; i++) {
		const ch = src[i];
		if (quote) {
			if (escaped) escaped = false;
			else if (ch === '\\') escaped = true;
			else if (ch === quote) quote = null;
		} else if (ch === '"' || ch === "'") {
			quote = ch;
		} else if (ch === open) {
			depth++;
		} else if (ch === close && --depth === 0) {
			return src.slice(start, i + 1) + ';';
		}
	}
	throw new Error('unterminated ' + varname);
}

function between(startMarker, endMarker) {
	const start = src.indexOf(startMarker);
	assert.notStrictEqual(start, -1, 'missing ' + startMarker);
	const end = src.indexOf(endMarker, start);
	assert.notStrictEqual(end, -1, 'missing ' + endMarker);
	return src.slice(start, end);
}

const refreshStart = src.indexOf('function refreshActiveApps(){');
const refreshEnd = src.indexOf('step(0);}', refreshStart) + 'step(0);}'.length;
const chunk = [
	extractLiteral('APP_ICONS'),
	extractLiteral('DNS_APP_RULES'),
	"var OAF_ICON_BASE='/luci-static/gwrt/img/app_icons/';",
	between('function gwrtNormAppName(v){', 'var gwrtNameIndex'),
	between('var gwrtHwNameIndex=null;', '\nfunction getActiveAppsFromHwDpi(){'),
	between('function getActiveAppsFromHwDpi(){', '\nfunction refreshActiveApps(){'),
	src.slice(refreshStart, refreshEnd)
].join('\n');

const context = {
	document: { querySelector: () => ({}) },
	Promise, setTimeout
};
vm.createContext(context);
vm.runInContext(chunk + '\n' + `
var rendered = [], calls = [], mockHw = [], mockDns = { devices: {} };
function ubusCall(obj, method) {
	calls.push(obj + '.' + method);
	if (obj === 'gwrt-dpi') return Promise.resolve({ source: 'rtl9617c', apps: mockHw });
	if (obj === 'gwrt-dns') return Promise.resolve(mockDns);
	return Promise.reject(new Error('unexpected ' + obj));
}
function renderActiveApps(apps, unit) { rendered.push({ apps, unit }); }
function getActiveAppsFromGwrtDns() {
	return ubusCall('gwrt-dns', 'urls', {}).then(res => {
		const devs = (res && res.devices) || {};
		const hit = Object.keys(devs).some(ip => (devs[ip].domains || []).length);
		return hit ? [{ name: '腾讯视频', icon: '📺', color: '#FF6022', category: 'App', deviceCount: 1, devices: [] }] : [];
	});
}
function getActiveAppsFromOafUrls() { return Promise.resolve([]); }
function getActiveApps() { return Promise.resolve([]); }
function getActiveAppsFromDns() { return Promise.resolve([]); }
async function runCase(hw, dns) {
	rendered.length = 0;
	calls.length = 0;
	mockHw = hw;
	mockDns = dns;
	refreshActiveApps();
	await new Promise(resolve => setTimeout(resolve, 20));
	return { result: rendered[0], calls: calls.slice() };
}
this.runCase = runCase;
`, context);

(async () => {
	// Hardware DPI rows win and keep per-device labels; name lookup wins over
	// colliding numeric IDs so RTL/ZTE catalogs share the theme artwork.
	let out = await context.runCase([
		{
			id: 3021, name: '腾讯视频', category: '', hits: 2, bytes: 2000, deviceCount: 2,
			devices: [
				{ mac: 'aa:bb:cc:dd:ee:01', host: 'phone', ip: '192.168.3.10' },
				{ mac: 'aa:bb:cc:dd:ee:02', host: 'laptop', ip: '192.168.3.11' }
			]
		}
	], { devices: {} });
	assert.strictEqual(out.calls.join(','), 'gwrt-dpi.apps');
	assert.strictEqual(out.result.unit, 'device(s)');
	assert.strictEqual(out.result.apps.length, 1);
	assert.strictEqual(out.result.apps[0].deviceCount, 2);
	assert.strictEqual(out.result.apps[0].devices.length, 2);
	assert.strictEqual(out.result.apps[0].iconUrl, '/luci-static/gwrt/img/app_icons/3003.png');

	// Empty hardware data (other SoCs) falls back to the existing DNS path.
	out = await context.runCase([], { devices: { '192.168.3.10': { domains: [{ host: 'v.qq.com', last: 1, hits: 2 }] } } });
	assert.strictEqual(out.calls.join(','), 'gwrt-dpi.apps,gwrt-dns.urls');
	assert.strictEqual(out.result.unit, 'requests');
	assert.strictEqual(out.result.apps.length, 1);

	// Unknown numeric ID maps through the DNS rule catalog by app name.
	out = await context.runCase([{ id: 0, name: '高德地图', devices: [] }], { devices: {} });
	assert.strictEqual(out.result.apps.length, 1);
	assert.strictEqual(out.result.apps[0].icon, '🗺️');

	out = await context.runCase([{ id: 1001, name: '抖音', devices: [] }], { devices: {} });
	assert.strictEqual(out.result.apps[0].iconUrl, '/luci-static/gwrt/img/app_icons/3001.png');

	console.log('PASS GWRT hardware DPI (ZTE/RTL9617C) theme bridge and fallback');
})().catch(err => {
	console.error(err);
	process.exit(1);
});
