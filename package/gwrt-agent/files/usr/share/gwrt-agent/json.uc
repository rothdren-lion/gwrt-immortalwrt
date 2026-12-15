// Keep wire JSON serialization separate from shell command execution.
import * as fs from 'fs';

function object(s) {
	if (type(s) == 'string' && substr(s, 0, 1) == '@') s = fs.readfile(substr(s, 1));
	try { let v = json(s ?? ''); return type(v) == 'object' ? v : {}; }
	catch (e) { return {}; }
}
function array(v) { return type(v) == 'array' ? v : []; }
function mac(v) {
	let m = lc(replace('' + (v ?? ''), /[^0-9a-fA-F]/g, ''));
	return length(m) == 12 ? m : '';
}
function colon(id) {
	let parts = [];
	for (let i = 0; i < 12; i += 2) push(parts, substr(id, i, 2));
	return uc(join(':', parts));
}
function member(n, wanted) {
	return n.type == 'ap' && mac(n.mac ?? n.id) == wanted &&
		(n.authed == true || n.authed == 1) && n.online != false &&
		index(['cap', 'sap'], n.role) >= 0;
}
function mesh(st, disc, topo, apmode) {
	if (index(['cap', 'sap', 'unconfigured'], st.role) < 0)
		return { available: false };
	let devices = [], seen = {};
	if (st.role == 'cap') {
		for (let d in array(disc.devices)) {
			let id = mac(d.mac);
			if (id == '' || seen[id]) continue;
			seen[id] = true;
			push(devices, { mac: colon(id), ip: d.ip ?? '',
				name: d.name ?? '', model: d.model ?? '', last_seen: d.last_seen ?? 0,
				role: 'unconfigured', pairable: true });
		}
	}
	let nodes = array(topo.nodes), members = [];
	for (let n in nodes) {
		let id = mac(n.mac ?? n.id);
		if (id == '' || id == mac(topo.self ?? st.mac) || !member(n, id)) continue;
		let clients = 0;
		for (let c in nodes)
			if (c.type == 'client' && mac(c.parent) == id) clients++;
		push(members, { mac: n.mac ?? n.id, ip: n.ip ?? '', name: n.name ?? '',
			model: n.model ?? '', role: n.role, online: true, clients,
			uplink: { type: n.uplink?.type ?? 'unknown' } });
	}
	return { available: true, role: st.role, cap_ip: st.cap_ip ?? '',
		peers_online: st.peers_online ?? 0, peers_total: st.peers_total ?? 0,
		apmode: apmode == '1' ? 1 : 0, ssids: array(st.roam?.ssids),
		discover: map(devices, d => d.mac), discovered_devices: devices, members,
		firmware: st.firmware ?? '', refresh_interval: 5 };
}

let mode = ARGV[0], result;

function _role_zte(role) {
	if (role == 'controller' || role == 'master' || role == 'main') return 'cap';
	if (role == 'agent' || role == 'slave') return 'sap';
	return 'unconfigured';
}
function _link_zte(t) {
	t = lc('' + (t ?? ''));
	if (t == 'wired' || t == 'ethernet' || t == 'lan') return 'wired';
	if (t == 'wifi' || t == 'wireless' || t == 'wlan' || t == '80211s' || t == 'wds' || t == 'mwds' || t == 'fttr') return 'wireless';
	return 'unknown';
}
function mesh_zte(d) {
	if (!d || d.service_running === false) return { available: false };
	let self = mac(d.local_node_id);
	let role = _role_zte(d.role);
	let nodes = array(d.nodes), members = [], online = 0;
	for (let n in nodes) {
		if (!n || n.type != 'report') continue;
		let id = mac(n.node_id ?? n.al_mac ?? n.br_mac ?? n.mac);
		if (id == '' || id == self) continue;
		let r = _role_zte(n.role);
		if (r == 'unconfigured') continue;
		if (n.online === false || n.tx_status == 'offline') continue;
		online++;
		push(members, { mac: n.br_mac ?? n.al_mac ?? colon(id), ip: n.ip ?? '',
			name: n.custom_alias ?? n.alias ?? n.hostname ?? n.model ?? '',
			model: n.model ?? '', role: r, online: true,
			clients: length(array(n.clients)),
			uplink: { type: _link_zte(n.backhaul_type) } });
	}
	let devices = [], seen = {};
	if (role == 'cap') {
		for (let nb in array(d.discovered_neighbors)) {
			let id = mac(nb.al_mac ?? nb.mac);
			if (id == '' || id == self || seen[id]) continue;
			seen[id] = true;
			push(devices, { mac: colon(id), ip: nb.ip ?? '',
				name: nb.model ?? nb.vendor ?? '', model: nb.model ?? '',
				last_seen: nb.age_sec ?? 0, role: 'unconfigured', pairable: true });
		}
	}
	let ssids = [];
	for (let s in [ d.ssid, d.ssid_5g, d.ssid_5gh ])
		if (type(s) == 'string' && s != '' && index(ssids, s) < 0) push(ssids, s);
	return { available: true, role: role, cap_ip: d.controller_ip ?? '',
		peers_online: online, peers_total: online, apmode: 0, ssids: ssids,
		discover: map(devices, x => x.mac), discovered_devices: devices, members,
		firmware: '', refresh_interval: 5 };
}
if (mode == 'quote') {
	let s = sprintf('%.J', ARGV[1] ?? '');
	print(substr(s, 1, length(s) - 2));
	exit(0);
}
else if (mode == 'mesh' || mode == 'mesh-status') {
	result = mesh(object(ARGV[1]), object(ARGV[2]), object(ARGV[3]), ARGV[4]);
	if (mode == 'mesh-status') {
		let st = object(ARGV[1]);
		result.backend = 'wifiroam';
		result.version = st.version ?? 2;
		result.hostname = st.name ?? '';
		result.portal = st.role == 'cap';
		result.host_ipv4 = ARGV[5] ?? st.ip ?? '';
		result.host_ipv6 = ARGV[6] ?? '';
		result.active_node_count = result.peers_online ?? 0;
		result.system_time = ARGV[7] ?? '';
		result.peers = result.members ?? [];
	}
}
else if (mode == 'mesh-zte' || mode == 'mesh-status-zte') {
	let d = object(ARGV[1]);
	result = mesh_zte(d);
	if (mode == 'mesh-status-zte') {
		result.backend = 'zte-mesh';
		result.version = 2200;
		result.hostname = '';
		result.portal = d.role == 'controller' || d.role == 'master';
		result.host_ipv4 = ARGV[2] ?? '';
		result.host_ipv6 = ARGV[3] ?? '';
		result.active_node_count = result.peers_online ?? 0;
		result.system_time = ARGV[4] ?? '';
		result.peers = result.members ?? [];
	}
}
else if (mode == 'mesh-discover') {
	let d = object(ARGV[1]);
	for (let nb in array(d.discovered_neighbors)) {
		let id = mac(nb.al_mac ?? nb.mac);
		if (id != '') print(colon(id) + '\n');
	}
	exit(0);
}
else if (mode == 'member') {
	let id = mac(ARGV[2]), found = false;
	for (let n in array(object(ARGV[1]).nodes))
		if (id != '' && member(n, id)) found = true;
	print(found ? '1\n' : '0\n');
	exit(0);
}
else if (mode == 'payload') {
	let raw = fs.readfile(ARGV[1]);
	result = object(raw);
	delete result.hardware_id;
	result.device_id = ARGV[2];
	result.agent_version = 1712;
	result.arch = ARGV[3];
	result.firmware_version ??= ARGV[4];
	result.telemetry ??= {};
	result.clients ??= [];
	result.packages ??= {};
	result.containers ??= {};
	result.oaf ??= {};
	result.topology ??= {};
	result.gwrt_mesh = object(ARGV[5]);
}
else {
	exit(1);
}
printf('%.J\n', result);
