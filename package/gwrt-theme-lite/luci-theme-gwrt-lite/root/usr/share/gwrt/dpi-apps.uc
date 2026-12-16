import * as fs from 'fs';

// Read-only bridge for platforms with hardware DPI (ZTE NPU SQM or
// Realtek RTL9617C). Platforms without either daemon return an empty list,
// so the browser theme keeps its existing gwrt-dns source untouched.
const rtl_proc = getenv('RTL9617C_DPI_PROC') || '/proc/rtl9617c_dpi';
const zte_ctl = getenv('GWRT_ZTE_SQM_CTL') || '/usr/sbin/sqm-npu-ctl';
const leases_path = getenv('GWRT_DPI_LEASES') || '/tmp/dhcp.leases';
const window_seconds = 900;
const max_apps = 64;

function safe_read(path) {
	try { return fs.readfile(path) || ''; } catch (e) { return ''; }
}

function read_leases() {
	let by_mac = {}, by_ip = {};
	let text = safe_read(leases_path);
	for (let line in split(text, '\n')) {
		let f = split(trim(line), /\s+/);
		if (length(f) < 4) continue;
		let mac = lc(f[1]);
		let host = f[3] == '*' ? '' : f[3];
		by_mac[mac] = { ip: f[2], host: host };
		if (!by_ip[f[2]]) by_ip[f[2]] = mac;
	}
	return { by_mac: by_mac, by_ip: by_ip };
}

function device_from(leases, mac, ip, host) {
	mac = lc(mac || '');
	ip = ip || '';
	host = host || '';
	let lease = mac ? leases.by_mac[mac] : null;
	if (!ip && lease) ip = lease.ip;
	if (!host && lease) host = lease.host;
	return { mac: mac, ip: ip, host: host || ip || mac };
}

function finalize_apps(map) {
	let apps = [];
	for (let key in map) {
		let it = map[key];
		let devices = [];
		for (let dev_key in it.devices) push(devices, it.devices[dev_key]);
		push(apps, {
			id: +it.app_id || 0,
			name: it.name,
			category: it.category || '',
			hits: it.hits || 0,
			bytes: it.bytes || 0,
			deviceCount: length(devices) || 1,
			devices: slice(devices, 0, 8)
		});
	}
	sort(apps, function(a, b) {
		return b.deviceCount != a.deviceCount ? (b.deviceCount - a.deviceCount) :
			(b.bytes != a.bytes ? (b.bytes - a.bytes) : (b.hits - a.hits));
	});
	return slice(apps, 0, max_apps);
}

function add_device(it, leases, key, mac, ip, host) {
	if (!key) return;
	if (it.devices[key]) return;
	if (length(keys(it.devices)) >= 8) return;
	it.devices[key] = device_from(leases, mac, ip, host);
}

function rtl_active_apps() {
	let raw = safe_read(rtl_proc + '/apps');
	if (!raw) return [];
	let leases = read_leases();
	let map = {};
	let now = time();
	let cutoff = now > 1704067200 ? now - window_seconds : 0;

	// Recent classification audit events carry both the application and the
	// client MAC, giving the theme accurate per-device counts.
	let audit = safe_read(rtl_proc + '/audit_log');
	for (let line in split(audit, '\n')) {
		let s = trim(line);
		if (!s) continue;
		let f = split(s, '\t');
		if (length(f) < 16) continue;
		let ts = +f[1] || 0;
		if (cutoff > 0 && ts > 0 && ts < cutoff) continue;
		let mac = f[8] == '-' ? '' : lc(f[8]);
		let app_id = f[12] == '-' ? '' : f[12];
		let app_name = f[13] == '-' ? '' : f[13];
		let host = f[14] == '-' ? '' : f[14];
		let bytes = +f[15] || 0;
		if (!app_name && !app_id) continue;
		let key = (app_id || '') + '|' + (app_name || app_id);
		let it = map[key];
		if (!it) it = map[key] = {
			app_id: app_id, name: app_name || ('App#' + app_id),
			category: '', hits: 0, bytes: 0, devices: {}, device_count: 0
		};
		it.hits++;
		it.bytes += bytes;
		if (mac) add_device(it, leases, mac, mac, '', '');
	}

	// No recent audit entries: fall back to live flows, mapping the LAN
	// source address back to the DHCP lease when possible.
	if (length(keys(map)) == 0) {
		let flows = safe_read(rtl_proc + '/flows');
		for (let line in split(flows, '\n')) {
			let s = trim(line);
			if (!s) continue;
			let f = split(s, '\t');
			if (length(f) < 16) continue;
			let age_s = +f[15] || 0;
			if (cutoff > 0 && age_s > window_seconds) continue;
			let src = f[2];
			let app_id = f[8] == '-' ? '' : f[8];
			let app_name = f[9] == '-' ? '' : f[9];
			let host = f[10] == '-' ? '' : f[10];
			let name = app_name || host || (app_id ? 'App#' + app_id : '');
			if (!name) continue;
			let key = (app_id || '') + '|' + name;
			let it = map[key];
			if (!it) it = map[key] = {
				app_id: app_id, name: name, category: '',
				hits: 0, bytes: 0, devices: {}, device_count: 0
			};
			it.hits += +f[11] || 1;
			it.bytes += +f[12] || 0;
			let dst = f[4];
			let mac = leases.by_ip[src] || leases.by_ip[dst] || '';
			if (mac) add_device(it, leases, mac, mac, leases.by_ip[src] ? src : dst, '');
		}
	}

	// Last resort: the global app table shows recently classified bytes even
	// when flow/audit rings are disabled.
	if (length(keys(map)) == 0) {
		for (let line in split(raw, '\n')) {
			let s = trim(line);
			if (!s) continue;
			let f = split(s, '\t');
			if (length(f) < 7) continue;
			let hits = +f[5] || 0, bytes = +f[6] || 0;
			if (hits <= 0 && bytes <= 0) continue;
			let app_id = f[1], app_name = f[2];
			if (!app_id && !app_name) continue;
			let key = app_id + '|' + app_name;
			let it = map[key];
			if (!it) it = map[key] = {
				app_id: app_id, name: app_name || ('App#' + app_id),
				category: '', hits: 0, bytes: 0, devices: {}, device_count: 0
			};
			it.hits += hits;
			it.bytes += bytes;
		}
	}
	return finalize_apps(map);
}

function zte_active_apps() {
	let pipe = fs.popen(zte_ctl + ' mac-snap 2>/dev/null', 'r');
	if (!pipe) return [];
	let raw = pipe.read('all');
	let code = pipe.close();
	if (code != 0 || !raw) return [];
	let doc = null;
	try { doc = json(raw); } catch (e) { doc = null; }
	if (!doc || type(doc.clients) != 'array') return [];
	let map = {};
	for (let client in doc.clients) {
		if (!client) continue;
		let mac = lc('' + (client.mac || ''));
		let ip = '' + (client.ip || '');
		let host = '' + (client.hostname || '');
		let dev_key = mac || ip || host;
		for (let app in (client.apps || [])) {
			if (!app) continue;
			let app_id = +app.app_id || 0;
			let name = trim('' + (app.app_name || app.label || ''));
			let hits = +app.hits || 0;
			let bytes = +app.bytes || 0;
			if (!name || (hits <= 0 && bytes <= 0)) continue;
			if (app_id <= 0 && (name == '未归类流量' || match(name, /^扩展应用#/))) continue;
			let key = app_id + '|' + name;
			let it = map[key];
			if (!it) it = map[key] = {
				app_id: app_id, name: name, category: '' + (app.cat_name || ''),
				hits: 0, bytes: 0, devices: {}, device_count: 0
			};
			if (!it.category && app.cat_name) it.category = '' + app.cat_name;
			it.hits += hits;
			it.bytes += bytes;
			if (dev_key) {
				if (!it.devices[dev_key]) {
					it.devices[dev_key] = { mac: mac, ip: ip, host: host || ip || mac };
				}
			}
		}
	}
	return finalize_apps(map);
}

let rows = rtl_active_apps();
let source = 'rtl9617c';
if (!length(rows)) {
	rows = zte_active_apps();
	source = length(rows) ? 'zte' : '';
}
if (!source) rows = [];
printf('%J\n', { source: source, apps: rows });
