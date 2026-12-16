#!/usr/bin/ucode
// SPDX-License-Identifier: GPL-2.0-only
'use strict';

import { readfile, writefile, access, glob, rename, unlink, basename, mkdir, open } from 'fs';
import { cursor } from 'uci';
import { connect } from 'ubus';
import * as uloop from 'uloop';

import mt76_hal from '/usr/share/zte-mesh/backends/mt76.uc';
import ath11k_hal from '/usr/share/zte-mesh/backends/ath11k.uc';
import ath12k_hal from '/usr/share/zte-mesh/backends/ath12k.uc';
import mtwifi_hal from '/usr/share/zte-mesh/backends/mtwifi.uc';
import generic_hal from '/usr/share/zte-mesh/backends/mac80211-generic.uc';
import fttr_hal from '/usr/share/zte-mesh/backends/fttr-omci.uc';
import proto_reg from '/usr/share/zte-mesh/protocols/registry.uc';
import l2_gen from '/usr/share/zte-mesh/protocols/l2_generic.uc';

const WIRELESS_BAK_PATH = '/etc/zte-mesh-wireless.bak';
const WIRELESS_PENDING_SENTINEL = '/etc/zte-mesh-pending';
const NET_BAK_DIR = '/etc/zte-mesh-net.bak';
const NET_PENDING_SENTINEL = '/etc/zte-mesh-net-pending';
const DNSMASQ_HOLD_CONF = '/tmp/dnsmasq.d/zmesh-hold.conf';
const LED_TRIG_CACHE = '/tmp/zte-mesh-led-triggers.json';
const SURVEY_JSON_PATH = '/tmp/zte-mesh-survey.json';

/* Monotonic seconds via /proc/uptime (immune to RTC-less NTP steps) */
function mono_time() {
	const up = readfile('/proc/uptime');
	if (up)
		return int(split(up, /[ .]/)[0]);
	return time();
}

function sanitize_hex_mac(mac) {
	return lc(replace('' + (mac ?? ''), /[^0-9A-Fa-f]/g, ''));
}

function sanitize_uci_sec(id) {
	return replace(lc('' + (id ?? '')), /[^0-9a-z_]/g, '_');
}

function format_colon_mac(hex12) {
	const h = sanitize_hex_mac(hex12);
	if (length(h) != 12)
		return '';
	return sprintf('%s:%s:%s:%s:%s:%s',
		substr(h, 0, 2), substr(h, 2, 2), substr(h, 4, 2),
		substr(h, 6, 2), substr(h, 8, 2), substr(h, 10, 2));
}

function is_valid_mac_colon(mac) {
	return match(lc('' + (mac ?? '')), /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) != null;
}

/* Provision or clean up optional batman-adv (bat0 + batmesh0) UCI sections (R2-052) */
function ensure_batman_network(enable) {
	const has_proto = access('/sys/module/batman_adv') && access('/lib/netifd/proto/batadv.sh');
	const uci = cursor();
	if (!uci.load('network'))
		return false;

	if (enable && has_proto) {
		let dirty = false;
		if (uci.get('network', 'bat0', 'proto') != 'batadv') {
			uci.set('network', 'bat0', 'interface');
			uci.set('network', 'bat0', 'proto', 'batadv');
			uci.set('network', 'bat0', 'routing_algo', 'BATMAN_IV');
			uci.set('network', 'bat0', 'bridge_loop_avoidance', '1');
			uci.set('network', 'bat0', 'distributed_arp_table', '1');
			uci.set('network', 'bat0', 'zmesh_managed', '1');
			dirty = true;
		}
		if (uci.get('network', 'batmesh0', 'proto') != 'batadv_hardif') {
			uci.set('network', 'batmesh0', 'interface');
			uci.set('network', 'batmesh0', 'proto', 'batadv_hardif');
			uci.set('network', 'batmesh0', 'master', 'bat0');
			uci.set('network', 'batmesh0', 'zmesh_managed', '1');
			dirty = true;
		}
		uci.foreach('network', 'device', (d) => {
			if (d.name == 'br-lan') {
				const ports = (type(d.ports) == 'array') ? [ ...d.ports ] :
					      (d.ports ? [ d.ports ] : []);
				if (!('bat0' in ports)) {
					push(ports, 'bat0');
					uci.set('network', d['.name'], 'ports', ports);
					dirty = true;
				}
			}
		});
		if (dirty) {
			uci.commit('network');
			system('/etc/init.d/network reload >/dev/null 2>&1 &');
		}
		return true;
	}

	let cleaned = false;
	if (uci.get('network', 'batmesh0', 'zmesh_managed') == '1') {
		uci.delete('network', 'batmesh0');
		cleaned = true;
	}
	if (uci.get('network', 'bat0', 'zmesh_managed') == '1') {
		uci.delete('network', 'bat0');
		uci.foreach('network', 'device', (d) => {
			if (d.name == 'br-lan' && d.ports) {
				const raw_p = (type(d.ports) == 'array') ? d.ports : [ d.ports ];
				const next_p = [];
				for (let p in raw_p)
					if (p != 'bat0') push(next_p, p);
				if (length(next_p) != length(raw_p))
					uci.set('network', d['.name'], 'ports', next_p);
			}
		});
		cleaned = true;
	}
	if (cleaned) {
		uci.commit('network');
		system('/etc/init.d/network reload >/dev/null 2>&1 &');
	}
	return false;
}

/* Remove zmesh-managed VAPs / MLD sections and re-enable any suspended default VAPs */
function teardown_managed_wireless() {
	let changed = false;
	if (type(mtwifi_hal.teardown_wireless) == 'function') {
		if (mtwifi_hal.teardown_wireless())
			changed = true;
	}
	ensure_batman_network(false);

	const uci = cursor();
	if (uci.load('wireless')) {
		const stale = [];
		let uci_dirty = false;
		uci.foreach('wireless', 'wifi-iface', (s) => {
			if (s.zmesh_managed == '1') {
				push(stale, s['.name']);
				uci_dirty = true;
			} else if (s.zmesh_suspended == '1') {
				uci.set('wireless', s['.name'], 'disabled', '0');
				uci.delete('wireless', s['.name'], 'zmesh_suspended');
				uci_dirty = true;
			}
		});
		uci.foreach('wireless', 'wifi-mld', (m) => {
			if (m.zmesh_managed == '1') {
				push(stale, m['.name']);
				uci_dirty = true;
			}
		});
		for (let sec in stale)
			uci.delete('wireless', sec);

		if (uci_dirty) {
			uci.commit('wireless');
			system('/sbin/wifi reload >/dev/null 2>&1 &');
			changed = true;
		}
	}
	for (let bh_if in [ 'mesh0', 'apclii0', 'apcli0', 'zmesh_bh_ap' ]) {
		if (access(`/sys/class/net/${bh_if}`)) {
			system(`ip link set dev ${bh_if} nomaster >/dev/null 2>&1`);
			system(`ip link set dev ${bh_if} down >/dev/null 2>&1`);
		}
	}
	return changed;
}

if ('--teardown' in ARGV) {
	teardown_managed_wireless();
	exit(0);
}

uloop.init();
let _ubus_conn = connect();

function bus_call(obj, method, args) {
	if (!_ubus_conn)
		_ubus_conn = connect();
	if (!_ubus_conn)
		return null;
	const res = args ? _ubus_conn.call(obj, method, args) : _ubus_conn.call(obj, method);
	if (res == null) {
		const err = _ubus_conn.error();
		if (err == 'Connection failed' || err == 'Disconnected') {
			_ubus_conn = connect();
			if (_ubus_conn)
				return args ? _ubus_conn.call(obj, method, args) : _ubus_conn.call(obj, method);
		}
	}
	return res;
}

function bus_list() {
	if (!_ubus_conn)
		_ubus_conn = connect();
	return (_ubus_conn && _ubus_conn.list()) || [];
}

const ubus_proxy = {
	call: bus_call,
	list: bus_list
};

const state = {
	node_id: '',
	br_mac: '',
	wan_eth_ifname: '',
	hostname: 'ZWRT',
	model: 'ZTE Gateway',
	ip: '',
	lan_static_ip: '',
	lan_proto: 'static',
	role: 'controller',
	pair_mode: 'idle',
	pair_until: 0,
	pair_conflict_mac: '',
	pair_progress: [],
	auto_bootstrapped: false,
	pair_timer: null,
	wps_led_path: '',
	wps_led_timer: null,
	wps_led_on: false,
	locate_timer: null,
	panel_led_enabled: true,
	saved_led_triggers: {},
	onboard_inflight: false,
	net_rollback_timer: null,
	controller_id: '',
	controller_ip: '',
	last_ctrl_wired_ts: 0,
	wired_bh_active: false,
	wired_bh_type: '',
	wired_bh_port: '',
	wired_bh_speed: 0,
	last_role_tier: -1,
	active_wireless_bh_proto: '80211s',
	mesh0_blocked: false,
	net_configured: false,
	rollback_timer: null,
	pending_cfg_ver: 0,
	acked_cfg_ver: 0,
	tx_status: 'synced',
	last_wireless_sig: '',
	sched_mute_all: false,
	sched_mute_guest: false,
	guest_started_mono: 0,
	guest_expire_mono: 0,
	guest_last_dur_hours: 0,
	slave_m2_2g_ssid: '',
	slave_m2_5g_ssid: '',
	rrm_neighbors: [],
	local_clients: {},
	bh_ap_stas: {},
	fdb_last_port: {},
	client_owner: {},
	btm_cooldown: {},
	weak_strikes: {},
	roam_tx_gate: {},
	i1905_radio_pushed: {},
	i1905_blocked_macs: {},
	last_survey_mono: -100,
	last_survey_seen_ts: -1,
	diag_until: 0,
	roam_stats: {
		events: 0,
		flushed_fdb: 0,
		flushed_flows: 0,
		last_mac: '',
		last_ts: 0
	},
	hal: generic_hal,
	peers: {},
	cfg: {}
};

function record_pair_progress(step, brand, mac, stage, msg) {
	const item = {
		ts: mono_time(),
		step: +step,
		brand: '' + (brand || 'Mesh'),
		mac: lc('' + (mac || '')),
		stage: '' + (stage || ''),
		msg: '' + (msg || '')
	};
	/* Deduplicate consecutive identical stage+mac updates within 3s */
	const n = length(state.pair_progress);
	if (n > 0) {
		const prev = state.pair_progress[n - 1];
		if (prev.stage == item.stage && prev.mac == item.mac && (item.ts - prev.ts) <= 3) {
			state.pair_progress[n - 1] = item;
			return;
		}
	}
	push(state.pair_progress, item);
	while (length(state.pair_progress) > 12)
		shift(state.pair_progress);
}

function derive_bh_ap_ssid() {
	const tail = uc(substr(sanitize_hex_mac(state.node_id || state.br_mac || '5a5445000001'), 6, 6));
	return 'zmesh_bh_' + (length(tail) == 6 ? tail : '5A5445');
}

function derive_bh_ap_key(profile) {
	const seed = lc(replace('' + (profile?.mesh_key || profile?.mesh_token || ''), /[^0-9a-fA-F]/g, ''));
	if (length(seed) >= 20)
		return substr(seed, 0, 24);
	return substr(seed + '5a575254424841504b4559303132', 0, 24);
}

function has_local_triband_5gh() {
	const radios = state.hal?.probe_radios ? state.hal.probe_radios() : [];
	for (let r in radios) {
		if (r.subband == '5gh')
			return true;
	}
	return false;
}

/* ---------------- WPS LED & Trigger-Safe Panel Indicator Control (R2-078, R2-079) ---------------- */

function resolve_wps_led() {
	for (let pat in [ '/sys/class/leds/*wps*', '/sys/class/leds/*mesh*' ]) {
		const m = glob(pat);
		if (length(m) > 0)
			return m[0];
	}
	return '';
}

function read_active_led_trigger(trig_path) {
	const raw = readfile(trig_path);
	if (!raw)
		return '';
	const m = match(raw, /\[([0-9A-Za-z_.-]+)\]/);
	return m ? m[1] : '';
}

function set_wps_led(mode) {
	if (!state.wps_led_path)
		state.wps_led_path = resolve_wps_led();
	if (state.wps_led_timer) {
		state.wps_led_timer.cancel();
		state.wps_led_timer = null;
	}
	const p = state.wps_led_path;
	if (!p || !access(`${p}/brightness`))
		return;

	writefile(`${p}/trigger`, 'none\n');
	if (mode == 'blink') {
		state.wps_led_on = true;
		writefile(`${p}/brightness`, '1\n');
		let tick;
		tick = () => {
			if (mono_time() >= state.pair_until && !state.onboard_inflight) {
				writefile(`${p}/brightness`, '0\n');
				return;
			}
			state.wps_led_on = !state.wps_led_on;
			writefile(`${p}/brightness`, state.wps_led_on ? '1\n' : '0\n');
			state.wps_led_timer = uloop.timer(220, tick);
		};
		state.wps_led_timer = uloop.timer(220, tick);
	} else if (mode == 'solid5s') {
		writefile(`${p}/brightness`, '1\n');
		state.wps_led_timer = uloop.timer(5000, () => {
			writefile(`${p}/brightness`, '0\n');
		});
	} else {
		writefile(`${p}/brightness`, '0\n');
	}
}

function set_panel_leds(enable) {
	state.panel_led_enabled = !!enable;
	if (!enable && access(LED_TRIG_CACHE)) {
		try { state.saved_led_triggers = json(readfile(LED_TRIG_CACHE) || '{}'); } catch (e) {}
	}

	for (let lp in glob('/sys/class/leds/*')) {
		const nm = lc(basename(lp));
		if (index(nm, 'los') >= 0)
			continue;
		if (!enable) {
			if (access(`${lp}/trigger`)) {
				const cur_t = read_active_led_trigger(`${lp}/trigger`);
				if (cur_t && cur_t != 'none')
					state.saved_led_triggers[nm] = cur_t;
				writefile(`${lp}/trigger`, 'none\n');
			}
			if (access(`${lp}/brightness`))
				writefile(`${lp}/brightness`, '0\n');
		} else {
			const orig_t = state.saved_led_triggers[nm];
			if (orig_t && access(`${lp}/trigger`)) {
				writefile(`${lp}/trigger`, `${orig_t}\n`);
			} else if (access(`${lp}/brightness`) && index(nm, 'wps') < 0) {
				writefile(`${lp}/brightness`, '1\n');
			}
		}
	}

	if (!enable)
		writefile(LED_TRIG_CACHE, sprintf('%J', state.saved_led_triggers));
}

function locate_panel_leds(cycles) {
	if (state.locate_timer) {
		state.locate_timer.cancel();
		state.locate_timer = null;
	}
	let step = 0;
	const total = (cycles || 5) * 2;
	const leds = [];
	for (let lp in glob('/sys/class/leds/*')) {
		const nm = lc(basename(lp));
		if (index(nm, 'los') < 0 && access(`${lp}/brightness`))
			push(leds, lp);
	}
	if (!length(leds))
		return;

	let blink_step;
	blink_step = () => {
		if (step >= total) {
			set_panel_leds(state.panel_led_enabled);
			return;
		}
		const on = ((step % 2) == 0);
		for (let lp in leds) {
			if (step == 0 && access(`${lp}/trigger`)) {
				const nm = lc(basename(lp));
				const ct = read_active_led_trigger(`${lp}/trigger`);
				if (ct && ct != 'none' && !state.saved_led_triggers[nm])
					state.saved_led_triggers[nm] = ct;
				writefile(`${lp}/trigger`, 'none\n');
			}
			writefile(`${lp}/brightness`, on ? '1\n' : '0\n');
		}
		step++;
		state.locate_timer = uloop.timer(400, blink_step);
	};
	blink_step();
}

/* Temporary DHCP silence during 120s unconfigured Agent WPS window (D-007) */
function set_temp_dhcp_hold(hold) {
	if (hold) {
		mkdir('/tmp/dnsmasq.d');
		if (!access(DNSMASQ_HOLD_CONF)) {
			writefile(DNSMASQ_HOLD_CONF, 'no-dhcp-interface=br-lan\n');
			system('/etc/init.d/dnsmasq reload >/dev/null 2>&1 &');
		}
	} else if (access(DNSMASQ_HOLD_CONF)) {
		unlink(DNSMASQ_HOLD_CONF);
		if (state.role != 'agent' || !state.cfg.enabled)
			system('/etc/init.d/dnsmasq reload >/dev/null 2>&1 &');
	}
}

function npu_roam_flush(mac, ifname, all_bh) {
	const args = all_bh ? { all_backhaul: true } :
		     { mac: lc('' + (mac ?? '')), ifname: '' + (ifname || '') };
	const rc = bus_call('zte.mesh.net', 'roam_flush', args);
	if (rc?.ok) {
		state.roam_stats.events++;
		state.roam_stats.flushed_fdb += +(rc.flushed_fdb || 0);
		state.roam_stats.flushed_flows += +(rc.flushed_flows || 0);
		if (!all_bh && mac)
			state.roam_stats.last_mac = lc('' + mac);
		state.roam_stats.last_ts = mono_time();
	}
	return rc || { ok: false };
}

function broadcast_roam_notify(mac, owner_id, ifname) {
	if (!state.cfg.enabled || !length(state.cfg.mesh_token || '') || !is_valid_mac_colon(mac))
		return;
	const now = mono_time();
	if ((now - (state.roam_tx_gate[mac] || -10)) < 2)
		return;
	state.roam_tx_gate[mac] = now;
	bus_call('zte.mesh.net', 'send', {
		dst_ip: '239.255.76.15',
		payload: sprintf('%J', {
			type: 'roam_notify',
			node_id: state.node_id,
			owner_id: owner_id,
			sta_mac: mac,
			ifname: '' + (ifname || ''),
			ts: now
		})
	});
}

function prune_roam_caches() {
	const now = mono_time();
	for (let mac, ent in state.client_owner) {
		if (!state.local_clients[mac] && (now - (ent.ts || 0)) > 600)
			delete state.client_owner[mac];
	}
	for (let mac, ent in state.fdb_last_port) {
		if ((now - (ent.ts || 0)) > 600)
			delete state.fdb_last_port[mac];
	}
	for (let mac, ts in state.roam_tx_gate) {
		if ((now - ts) > 120)
			delete state.roam_tx_gate[mac];
	}
	for (let mac, ts in state.btm_cooldown) {
		if ((now - ts) > 120)
			delete state.btm_cooldown[mac];
	}
}

function utf8_truncate(str, max_bytes) {
	const s = '' + (str ?? '');
	if (length(s) <= max_bytes)
		return s;
	let cut = max_bytes;
	while (cut > 0 && (ord(s, cut) & 0xc0) == 0x80)
		cut--;
	return substr(s, 0, cut);
}

function derive_vap_bssid_hex(base_mac, band_idx) {
	const hex = sanitize_hex_mac(base_mac);
	if (length(hex) != 12)
		return sprintf('025a544500%02x', band_idx & 0xff);
	const b0 = (int(substr(hex, 0, 2), 16) | 0x02) & 0xff;
	const b5 = (int(substr(hex, 10, 2), 16) + band_idx) & 0xff;
	return sprintf('%02x%s%02x', b0, substr(hex, 2, 8), b5);
}

function derive_ft_kh_key(token) {
	const clean = lc(replace('' + (token || ''), /[^0-9a-fA-F]/g, ''));
	if (length(clean) >= 32)
		return substr(clean, 0, 32);
	return substr(clean + '5a5752544d45534846544b4559303132', 0, 32);
}

function select_hal() {
	if (mtwifi_hal.detect())
		return mtwifi_hal;
	/* Prefer ath12k on Wi-Fi 7 boards (e.g. G7715V5 QCN9224), then mt76, then ath11k */
	let has_mt76 = false, has_11k = false, has_12k = false;
	for (let p in glob('/sys/class/ieee80211/phy*')) {
		if (ath12k_hal.match(p)) has_12k = true;
		else if (mt76_hal.match(p)) has_mt76 = true;
		else if (ath11k_hal.match(p)) has_11k = true;
	}
	if (has_12k && !has_mt76)
		return ath12k_hal;
	if (has_mt76)
		return mt76_hal;
	if (has_12k)
		return ath12k_hal;
	if (has_11k)
		return ath11k_hal;
	return generic_hal;
}

/* ---------------- Crash-Safe Rollback & Unbind Engine (D-019..D-021, R2-030) ---------------- */

function restore_network_backup(force_default_fallback) {
	let restored = false;
	for (let f in [ 'network', 'dhcp', 'firewall', 'wireless', 'zte_mesh' ]) {
		const bp = `${NET_BAK_DIR}/${f}`;
		if (access(bp)) {
			const content = readfile(bp);
			if (content) {
				writefile(`/etc/config/${f}`, content);
				restored = true;
			}
		}
	}

	if (!restored && force_default_fallback) {
		const uci = cursor();
		uci.load('network');
		uci.set('network', 'lan', 'proto', 'static');
		uci.set('network', 'lan', 'ipaddr', '192.168.1.1');
		uci.set('network', 'lan', 'netmask', '255.255.255.0');
		uci.delete('network', 'lan', 'hostname');
		if (uci.get('network', 'wan'))
			uci.delete('network', 'wan', 'auto');
		if (uci.get('network', 'wan6'))
			uci.delete('network', 'wan6', 'auto');
		uci.commit('network');

		uci.load('dhcp');
		if (uci.get('dhcp', 'lan')) {
			uci.delete('dhcp', 'lan', 'ignore');
			uci.set('dhcp', 'lan', 'dhcpv4', 'server');
			uci.set('dhcp', 'lan', 'ra', 'server');
			uci.set('dhcp', 'lan', 'dhcpv6', 'server');
			uci.commit('dhcp');
		}

		uci.load('zte_mesh');
		uci.set('zte_mesh', 'global', 'enabled', '0');
		uci.set('zte_mesh', 'global', 'role', 'auto');
		uci.set('zte_mesh', 'global', 'onboard_state', 'unconfigured');
		uci.delete('zte_mesh', 'global', 'controller_id');
		uci.commit('zte_mesh');
		teardown_managed_wireless();
		restored = true;
	}

	unlink(NET_PENDING_SENTINEL);
	unlink(WIRELESS_PENDING_SENTINEL);
	set_temp_dhcp_hold(false);
	state.onboard_inflight = false;
	state.auto_bootstrapped = false;

	if (restored) {
		system('/etc/init.d/dnsmasq reload >/dev/null 2>&1');
		system('/etc/init.d/odhcpd reload >/dev/null 2>&1');
		system('(/etc/init.d/network reload; ifup lan; ifup wan) >/dev/null 2>&1 &');
		system('/etc/init.d/firewall reload >/dev/null 2>&1 &');
		system('/sbin/wifi reload >/dev/null 2>&1 &');
	}
	return restored;
}

function recover_pending_rollback() {
	if (access(NET_PENDING_SENTINEL)) {
		restore_network_backup(true);
		state.tx_status = 'rolled_back';
		return;
	}
	if (access(WIRELESS_PENDING_SENTINEL) && access(WIRELESS_BAK_PATH)) {
		rename(WIRELESS_BAK_PATH, '/etc/config/wireless');
		unlink(WIRELESS_PENDING_SENTINEL);
		state.tx_status = 'rolled_back';
		system('/sbin/wifi reload >/dev/null 2>&1 &');
	}
}

function detect_wan_eth_candidate() {
	const uci = cursor();
	if (!uci.load('network'))
		return '';
	const wdev = trim('' + (uci.get('network', 'wan', 'device') || uci.get('network', 'wan', 'ifname') || ''));
	if (!length(wdev) || index(wdev, 'pon') == 0 || index(wdev, 'pppoe') == 0 || index(wdev, '@') == 0)
		return '';
	if (access(`/sys/class/net/br-lan/brif/${wdev}`))
		return '';
	return access(`/sys/class/net/${wdev}`) ? wdev : '';
}

function detect_identity() {
	let cfg_br_mac = '';
	const uci = cursor();
	if (uci.load('network')) {
		uci.foreach('network', 'device', (d) => {
			if (d.name == 'br-lan' && is_valid_mac_colon(lc('' + (d.macaddr || ''))))
				cfg_br_mac = lc('' + d.macaddr);
		});
		state.lan_proto = uci.get('network', 'lan', 'proto') || 'static';
		const raw_ip = uci.get('network', 'lan', 'ipaddr');
		const ip_s = (type(raw_ip) == 'array') ? (raw_ip[0] || '') : ('' + (raw_ip || ''));
		state.lan_static_ip = split(ip_s, '/')[0] || '';
	}
	state.br_mac = length(cfg_br_mac) ? cfg_br_mac :
		       trim(readfile('/sys/class/net/br-lan/address') ||
			    readfile('/sys/class/net/eth0/address') || '02:00:5a:54:45:01');
	state.node_id = sanitize_hex_mac(state.br_mac);
	state.model = trim(readfile('/tmp/sysinfo/model') || 'ZTE Mesh Node');
	state.hal = select_hal();
	state.wan_eth_ifname = detect_wan_eth_candidate();

	uci.load('system');
	uci.foreach('system', 'system', (s) => {
		if (s.hostname) state.hostname = s.hostname;
	});

	const lan_st = bus_call('network.interface.lan', 'status');
	state.ip = lan_st?.['ipv4-address']?.[0]?.address || '0.0.0.0';
}

/* ---------------- Time Window & Guest Countdown Scheduler (D-050..D-052, R2-085) ---------------- */

function evaluate_schedules() {
	const now_mono = mono_time();
	let mute_all = false;
	let mute_guest = false;
	let guest_expired_now = false;

	/* 1. Monotonic Guest Wi-Fi auto-off countdown (100% immune to RTC-less NTP steps) */
	if (state.cfg.guest_enabled && state.cfg.guest_duration_hours > 0) {
		if (state.guest_started_mono <= 0) {
			state.guest_started_mono = now_mono;
			state.guest_last_dur_hours = state.cfg.guest_duration_hours;
			state.guest_expire_mono = now_mono + state.cfg.guest_duration_hours * 3600;
		} else if (state.cfg.guest_duration_hours != state.guest_last_dur_hours) {
			state.guest_last_dur_hours = state.cfg.guest_duration_hours;
			state.guest_expire_mono = state.guest_started_mono + state.cfg.guest_duration_hours * 3600;
		}
		if (now_mono >= state.guest_expire_mono) {
			const uci = cursor();
			uci.load('zte_mesh');
			uci.set('zte_mesh', 'global', 'guest_enabled', '0');
			uci.commit('zte_mesh');
			state.cfg.guest_enabled = false;
			state.guest_started_mono = 0;
			state.guest_expire_mono = 0;
			state.guest_last_dur_hours = 0;
			guest_expired_now = true;
		}
	} else {
		state.guest_started_mono = 0;
		state.guest_expire_mono = 0;
		state.guest_last_dur_hours = 0;
	}

	/* 2. Wall-clock daily quiet timers (gated on valid NTP year >= 2026) */
	const lt = localtime();
	if (lt && lt.year >= 2026 && length(state.cfg.timers || []) > 0) {
		const cur_min = lt.hour * 60 + lt.min;
		const today = '' + lt.wday;
		const yday = '' + ((lt.wday + 6) % 7);

		for (let tr in state.cfg.timers) {
			if (!tr.enabled)
				continue;
			const sp = split(tr.start || '', ':');
			const ep = split(tr.end || '', ':');
			if (length(sp) != 2 || length(ep) != 2)
				continue;
			const s_min = (+sp[0]) * 60 + (+sp[1]);
			const e_min = (+ep[0]) * 60 + (+ep[1]);
			const days = split(tr.days || '0,1,2,3,4,5,6', ',');
			let hit = false;

			if (s_min < e_min) {
				hit = (today in days) && (cur_min >= s_min && cur_min < e_min);
			} else if (s_min > e_min) {
				hit = ((today in days) && cur_min >= s_min) ||
				      ((yday in days) && cur_min < e_min);
			}
			if (hit) {
				if (tr.scope == 'guest')
					mute_guest = true;
				else
					mute_all = true;
			}
		}
	}

	const changed = guest_expired_now ||
			(mute_all != state.sched_mute_all || mute_guest != state.sched_mute_guest);
	state.sched_mute_all = mute_all;
	state.sched_mute_guest = mute_guest;
	return changed;
}

/*
 * Build active BSS slots for IEEE 1905.1 WSC M2 (2-step) & M8 (8-step 0x100E)
 * Fronthaul slots ALWAYS come first (slot 0 = primary Wi-Fi); hidden 4-addr backhaul
 * slot (`is_backhaul: true`, Multi-AP `0x40`) is appended strictly at the tail (S2-PRE-03).
 */
function build_i1905_bss_slots() {
	if (!state.cfg.enabled || state.sched_mute_all)
		return [];
	const slots = [];
	const sfx = state.cfg.essid_suffix || '-5G';

	if (state.cfg.smart_connect) {
		push(slots, {
			enabled: true,
			band_mask: 0x03,
			is_backhaul: false,
			ssid: utf8_truncate(state.cfg.ssid, 32),
			key: (state.cfg.encryption == 'none') ? '' : (state.cfg.key || ''),
			encryption: state.cfg.encryption || 'sae-mixed',
			hidden: !!state.cfg.hidden
		});
	} else {
		const ssid5 = length(state.cfg.ssid_5g || '') ?
			      utf8_truncate(state.cfg.ssid_5g, 32) :
			      (utf8_truncate(state.cfg.ssid, 32 - length(sfx)) + sfx);
		const enc5 = state.cfg.encryption_5g || state.cfg.encryption || 'sae-mixed';
		const key5 = (enc5 == 'none') ? '' : ((state.cfg.key_5g != null) ? state.cfg.key_5g : (state.cfg.key || ''));
		push(slots, {
			enabled: true,
			band_mask: 0x01,
			is_backhaul: false,
			ssid: utf8_truncate(state.cfg.ssid, 32),
			key: (state.cfg.encryption == 'none') ? '' : (state.cfg.key || ''),
			encryption: state.cfg.encryption || 'sae-mixed',
			hidden: !!state.cfg.hidden
		});
		push(slots, {
			enabled: true,
			band_mask: 0x02,
			is_backhaul: false,
			ssid: ssid5,
			key: key5,
			encryption: enc5,
			hidden: !!state.cfg.hidden
		});
	}

	if (state.cfg.guest_enabled && !state.sched_mute_guest) {
		const gkey = state.cfg.guest_key || '';
		push(slots, {
			enabled: true,
			band_mask: 0x03,
			is_backhaul: false,
			ssid: utf8_truncate(state.cfg.guest_ssid, 32),
			key: gkey,
			encryption: length(gkey) >= 8 ? 'psk2' : 'none',
			hidden: false
		});
	}

	for (let eb in (state.cfg.extra_bss || [])) {
		if (!eb.enabled || !length(eb.ssid || ''))
			continue;
		const bmask = (eb.band == '2g') ? 0x01 : (eb.band == '5g' ? 0x02 : 0x03);
		const eb_enc = eb.encryption || 'psk2';
		push(slots, {
			enabled: true,
			band_mask: bmask,
			is_backhaul: false,
			ssid: utf8_truncate(eb.ssid, 32),
			key: (eb_enc == 'none') ? '' : (eb.key || ''),
			encryption: eb_enc,
			hidden: !!eb.hidden
		});
		if (length(slots) >= 6)
			break;
	}

	if ((state.role == 'controller') && state.cfg.oem_direct_pair &&
	    state.cfg.backhaul_mode != 'wired' && length(slots) < 7) {
		push(slots, {
			enabled: true,
			band_mask: (state.cfg.backhaul_band == '2g') ? 0x01 : 0x02,
			is_backhaul: true,
			ssid: derive_bh_ap_ssid(),
			key: derive_bh_ap_key(state.cfg),
			encryption: 'psk2',
			hidden: true
		});
	}
	return slots;
}

/* Compact onboard bundle without unrelated per-node override/enrolled bloat (R2-028) */
function build_onboard_bundle_json() {
	const slim_prof = {};
	for (let k, v in state.cfg) {
		if (k != 'overrides' && k != 'enrolled')
			slim_prof[k] = v;
	}
	return sprintf('%J', {
		token: state.cfg.mesh_token,
		controller_id: state.node_id,
		controller_ip: state.ip,
		ver: state.pending_cfg_ver || 1,
		profile: slim_prof
	});
}

function build_enrolled_mac_list() {
	const list = [];
	const seen = {};
	for (let id, e in (state.cfg.enrolled || {})) {
		const m = is_valid_mac_colon(e?.mac || '') ? lc(e.mac) : format_colon_mac(id);
		if (length(m) == 17 && !seen[m]) {
			seen[m] = true;
			push(list, m);
		}
	}
	return list;
}

function ipv4_subnet24(ip) {
	const m = match('' + (ip || ''), /^([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})\.[0-9]{1,3}$/);
	return m ? m[1] : '';
}

/*
 * Check whether device genuinely serves as the upstream internet router (D-113, R2-074):
 * Filters out LAN/WAN same-subnet DHCP collisions (e.g. a freshly flashed 192.168.1.1
 * child router whose WAN port was blind-plugged into a 192.168.1.1 main router).
 */
function has_upstream_wan() {
	const lan_net = (state.lan_proto == 'static') ? ipv4_subnet24(state.lan_static_ip || state.ip) : '';

	for (let iface in [ 'network.interface.wan', 'network.interface.wan6' ]) {
		const st = bus_call(iface, 'status');
		if (!st?.up)
			continue;
		const proto = '' + (st.proto || '');
		const v4_list = (type(st['ipv4-address']) == 'array') ? st['ipv4-address'] : [];
		const v6_list = (type(st['ipv6-address']) == 'array') ? st['ipv6-address'] : [];
		const routes = (type(st.route) == 'array') ? st.route : [];

		/* PPPoE dial-up on WAN is an unambiguous primary ISP gateway */
		if (proto == 'pppoe' && (length(v4_list) > 0 || length(v6_list) > 0))
			return true;

		if (length(v4_list) > 0) {
			const wip = v4_list[0]?.address || '';
			if (length(lan_net) > 0 && ipv4_subnet24(wip) == lan_net)
				continue; /* WAN/LAN same-subnet blind-plug collision! */
			return true;
		}
		for (let a6 in v6_list) {
			const addr6 = lc('' + (a6?.address || ''));
			if (length(addr6) > 0 && index(addr6, 'fe80') != 0)
				return true;
		}
		for (let rt in routes) {
			if (rt?.target == '0.0.0.0' || rt?.target == '::') {
				if (length(lan_net) > 0 && ipv4_subnet24(rt?.nexthop || '') == lan_net)
					continue;
				return true;
			}
		}
	}
	return false;
}

const ZWRT_TIER_FACTORY_UNCFG   = 0;
const ZWRT_TIER_UNBOUND_AGENT   = 1;
const ZWRT_TIER_AUTO_STANDALONE = 2;
const ZWRT_TIER_AUTO_WAN_CTRL   = 3;
const ZWRT_TIER_EXPLICIT_CTRL   = 4;
const ZWRT_TIER_BOUND_AGENT     = 5;

function has_active_bound_peers() {
	const now = mono_time();
	for (let id, peer in state.peers) {
		if ((now - (peer.last_seen || 0)) <= 45)
			return true;
	}
	return false;
}

function compute_role_tier() {
	const rc = state.cfg.role_cfg;
	const is_ctrl = (state.role == 'controller' || state.role == 'master');
	if (state.onboard_inflight)
		return ZWRT_TIER_BOUND_AGENT;
	if (state.role == 'agent') {
		const bound_ok = (state.cfg.onboard_state == 'bound' &&
				  state.lan_proto == 'dhcp' &&
				  length(state.cfg.controller_id || '') == 12);
		return bound_ok ? ZWRT_TIER_BOUND_AGENT : ZWRT_TIER_UNBOUND_AGENT;
	}
	if (is_ctrl && state.cfg.enabled) {
		if (rc == 'master' || rc == 'controller' || rc == 'main')
			return ZWRT_TIER_EXPLICIT_CTRL;
		if (!state.auto_bootstrapped && (has_upstream_wan() || has_active_bound_peers()))
			return ZWRT_TIER_AUTO_WAN_CTRL;
		return ZWRT_TIER_AUTO_STANDALONE;
	}
	if (rc == 'agent' || rc == 'slave')
		return ZWRT_TIER_UNBOUND_AGENT;
	return ZWRT_TIER_FACTORY_UNCFG;
}

function sync_transport_config(extra) {
	const is_ctrl = (state.role == 'controller' || state.role == 'master');
	const role_tier = compute_role_tier();
	const is_wired_ac = (length(state.hal?.probe_radios ? state.hal.probe_radios() : []) == 0);
	const is_est = is_ctrl && state.cfg.enabled && !state.auto_bootstrapped &&
		       (role_tier >= ZWRT_TIER_AUTO_WAN_CTRL);
	const is_uncfg = (role_tier == ZWRT_TIER_FACTORY_UNCFG || role_tier == ZWRT_TIER_UNBOUND_AGENT);
	const listen_wan = (is_uncfg || role_tier <= ZWRT_TIER_AUTO_STANDALONE ||
			    state.pair_mode == 'agent_onboard' || state.auto_bootstrapped) ?
			   (state.wan_eth_ifname || '') : '';
	const args = {
		token: state.cfg.mesh_token || '',
		ifname: 'br-lan',
		wan_eth_ifname: listen_wan,
		al_mac: state.br_mac,
		hostname: state.hostname,
		model: state.model,
		market_sign: state.cfg.market_sign || '8000',
		proto_mode: proto_reg.transport_proto_for_arch(state.cfg.arch_mode),
		enabled: !!state.cfg.enabled,
		is_controller: is_ctrl,
		is_established_ctrl: is_est,
		is_unconfigured_agent: is_uncfg || (state.pair_mode == 'agent_onboard'),
		role_tier: role_tier,
		is_wired_ac: is_wired_ac,
		mesh_v2: !!state.cfg.mesh_v2,
		mlo_enable: !!state.cfg.mlo_enable,
		wps_gate_1905: !!state.cfg.wps_gate_1905,
		enrolled_macs: is_ctrl ? build_enrolled_mac_list() : [],
		beacon_int: +(state.cfg.beacon_interval || 100),
		roam_rssi_2g: +(state.cfg.roam_rssi_2g || -78),
		roam_rssi_5g: +(state.cfg.roam_rssi_5g || -74),
		bss_slots: is_ctrl ? build_i1905_bss_slots() : []
	};
	if (is_ctrl && state.cfg.enabled) {
		args.onboard_bundle = build_onboard_bundle_json();
	}
	if (type(extra) == 'object') {
		for (let k, v in extra)
			args[k] = v;
	}
	const rc = bus_call('zte.mesh.net', 'configure', args);
	state.net_configured = (rc?.ok === true);
	state.last_role_tier = role_tier;
	return rc || { ok: false };
}

function persist_enrolled_peer(mac_raw, vendor, proto, model) {
	const mac_lc = is_valid_mac_colon(mac_raw) ? lc(mac_raw) : format_colon_mac(mac_raw);
	const nid = sanitize_hex_mac(mac_lc);
	if (length(nid) != 12 || nid == state.node_id)
		return false;

	const sec = `enr_${nid}`;
	const cur_hash = l2_gen.calc_wifi_cfg_hash(state.cfg);
	const v_str = '' + (vendor || 'EasyMesh');
	const p_str = '' + (proto || (v_str == 'TP-Link' ? 'tplink-easymesh' : (v_str == 'ZTE' ? 'zte-1905' : 'ext-ap')));
	const m_str = '' + (model || '');

	const uci = cursor();
	if (uci.load('zte_mesh')) {
		uci.set('zte_mesh', sec, 'enrolled');
		uci.set('zte_mesh', sec, 'node_id', nid);
		uci.set('zte_mesh', sec, 'mac', mac_lc);
		uci.set('zte_mesh', sec, 'vendor', v_str);
		uci.set('zte_mesh', sec, 'proto', p_str);
		if (length(m_str) && m_str != 'IEEE 1905.1 Device')
			uci.set('zte_mesh', sec, 'model', m_str);
		uci.set('zte_mesh', sec, 'cfg_hash', cur_hash);
		if (!uci.get('zte_mesh', sec, 'paired_at'))
			uci.set('zte_mesh', sec, 'paired_at', '' + time());
		uci.commit('zte_mesh');
	}

	if (!state.cfg.enrolled)
		state.cfg.enrolled = {};
	const prev_model = state.cfg.enrolled[nid]?.model || '';
	state.cfg.enrolled[nid] = {
		node_id: nid,
		mac: mac_lc,
		vendor: v_str,
		proto: p_str,
		model: (length(m_str) && m_str != 'IEEE 1905.1 Device') ? m_str : prev_model,
		cfg_hash: cur_hash
	};

	sync_transport_config({ enrolled_macs: build_enrolled_mac_list() });
	return true;
}

function load_config() {
	const uci = cursor();
	uci.load('zte_mesh');
	const g = uci.get_all('zte_mesh', 'global') || {};
	const legacy_steer = +(g.rssi_steer_threshold || -74);

	const acl_macs = [];
	const raw_acl = g.acl_mac;
	if (type(raw_acl) == 'array') {
		for (let m in raw_acl)
			if (is_valid_mac_colon(m)) push(acl_macs, lc(m));
	} else if (type(raw_acl) == 'string' && is_valid_mac_colon(raw_acl)) {
		push(acl_macs, lc(raw_acl));
	}

	const extra_bss = [];
	uci.foreach('zte_mesh', 'bss', (s) => {
		push(extra_bss, {
			id: s['.name'],
			enabled: s.enabled != '0',
			band: (s.band in [ '2g', '5g', 'both' ]) ? s.band : 'both',
			ssid: s.ssid || '',
			key: s.key || '',
			encryption: (s.encryption in [ 'sae-mixed', 'sae', 'psk2', 'none' ]) ? s.encryption : 'psk2',
			hidden: s.hidden == '1',
			isolate: s.isolate == '1'
		});
	});

	const timers = [];
	uci.foreach('zte_mesh', 'timer', (s) => {
		push(timers, {
			id: s['.name'],
			enabled: s.enabled != '0',
			scope: (s.scope == 'guest') ? 'guest' : 'all',
			start: s.start || '23:30',
			end: s.end || '06:30',
			days: s.days || '0,1,2,3,4,5,6'
		});
	});

	const enrolled = {};
	uci.foreach('zte_mesh', 'enrolled', (s) => {
		const nid = sanitize_hex_mac(s.node_id || s.mac || s['.name']);
		if (length(nid) != 12)
			return;
		enrolled[nid] = {
			node_id: nid,
			mac: is_valid_mac_colon(s.mac || '') ? lc(s.mac) : format_colon_mac(nid),
			vendor: s.vendor || 'EasyMesh',
			proto: s.proto || 'easymesh',
			model: s.model || '',
			cfg_hash: s.cfg_hash || '',
			paired_at: +(s.paired_at || 0)
		};
	});

	state.cfg = {
		enabled: g.enabled == '1',
		arch_mode: g.arch_mode || 'zwrt_hybrid',
		role_cfg: g.role || 'auto',
		onboard_state: g.onboard_state || (g.enabled == '1' ? 'standalone' : 'unconfigured'),
		controller_id: sanitize_hex_mac(g.controller_id || ''),
		blind_plug_wan: g.blind_plug_wan != '0',
		oem_direct_pair: g.oem_direct_pair != '0',
		wps_gate_1905: g.wps_gate_1905 != '0',
		ssid: g.ssid || 'gwrt-mesh',
		key: g.key || '',
		encryption: g.encryption || 'sae-mixed',
		ssid_5g: g.ssid_5g || '',
		key_5g: (g.key_5g != null) ? g.key_5g : null,
		encryption_5g: g.encryption_5g || g.encryption || 'sae-mixed',
		ssid_5gh: g.ssid_5gh || '',
		key_5gh: (g.key_5gh != null) ? g.key_5gh : null,
		encryption_5gh: g.encryption_5gh || g.encryption_5g || g.encryption || 'sae-mixed',
		hidden: g.hidden == '1',
		smart_connect: g.smart_connect != '0',
		essid_suffix: g.essid_suffix || '-5G',
		mlo_enable: g.mlo_enable != '0',
		beacon_interval: +(g.beacon_interval || 100),
		guest_enabled: g.guest_enabled == '1',
		guest_ssid: g.guest_ssid || 'ZWRT-Guest',
		guest_key: g.guest_key || '',
		guest_duration_hours: +(g.guest_duration_hours || 0),
		ieee80211r: g.ieee80211r != '0',
		mobility_domain: g.mobility_domain || '4f57',
		ft_over_ds: g.ft_over_ds == '1',
		ieee80211k: g.ieee80211k != '0',
		ieee80211v: g.ieee80211v != '0',
		band_steer: g.band_steer != '0',
		roam_rssi_2g: +(g.roam_rssi_2g || -78),
		roam_rssi_5g: +(g.roam_rssi_5g || legacy_steer),
		rssi_steer_threshold: +(g.roam_rssi_5g || legacy_steer),
		roam_force: g.roam_force == '1',
		backhaul_mode: g.backhaul_mode || 'auto',
		backhaul_band: g.backhaul_band || '5g',
		backhaul_channel: g.backhaul_channel || '36',
		mesh_id: g.mesh_id || 'ZWRT-11S-BACKHAUL',
		mesh_key: g.mesh_key || '',
		mesh_rssi_threshold: +(g.mesh_rssi_threshold || -78),
		woe_offload: g.woe_offload != '0',
		market_sign: g.market_sign || '8000',
		mesh_v2: g.mesh_v2 == '1',
		acl_mode: (g.acl_mode in [ 'deny', 'allow' ]) ? g.acl_mode : 'disabled',
		acl_macs: acl_macs,
		extra_bss: extra_bss,
		timers: timers,
		mesh_token: g.mesh_token || '',
		enrolled: enrolled,
		overrides: {}
	};

	uci.foreach('zte_mesh', 'node', (n) => {
		const id = lc('' + (n.node_id || n['.name']));
		state.cfg.overrides[id] = n;
	});

	/* Unified role resolution without /sys/class/net/pon false-positive (D-004, D-038, R2-074) */
	const prev_role = state.role;
	const rc = state.cfg.role_cfg;
	if (rc == 'master') {
		state.role = 'master';
	} else if (rc == 'controller' || rc == 'main') {
		state.role = 'controller';
	} else if (rc == 'agent' || rc == 'slave') {
		state.role = 'agent';
	} else {
		if (state.cfg.onboard_state == 'bound') {
			state.role = 'agent';
		} else if (state.cfg.enabled || has_upstream_wan()) {
			const has_radios = length(state.hal?.probe_radios ? state.hal.probe_radios() : []) > 0;
			state.role = has_radios ? 'controller' : 'master';
		} else {
			state.role = (state.lan_proto == 'dhcp') ? 'agent' : 'unconfigured';
		}
	}

	/* Clean up stale Agent state if user switched node into Controller/Master (R2-090) */
	if ((state.role == 'controller' || state.role == 'master') && prev_role == 'agent') {
		state.controller_id = '';
		state.controller_ip = '';
		state.mesh0_blocked = false;
		if (state.rollback_timer) {
			state.rollback_timer.cancel();
			state.rollback_timer = null;
		}
		unlink(WIRELESS_PENDING_SENTINEL);
	}

	if (state.role == 'agent' && length(state.cfg.controller_id) == 12 && !length(state.controller_id))
		state.controller_id = state.cfg.controller_id;

	evaluate_schedules();
	sync_transport_config();
}

function enforce_local_acl_kicks(profile) {
	if (profile.acl_mode != 'deny' || !length(profile.acl_macs || []))
		return;
	if (state.hal.custom_telemetry && type(state.hal.kick_client) == 'function') {
		for (let m in profile.acl_macs)
			state.hal.kick_client(null, m);
		return;
	}
	for (let name in bus_list()) {
		if (index(name, 'hostapd.') != 0 || name == 'hostapd.zmesh_bh_ap')
			continue;
		for (let m in profile.acl_macs)
			bus_call(name, 'del_client', { addr: m, reason: 5, deauth: true, ban_time: 60000 });
	}
}

/* Compile & apply /etc/config/wireless with signature diffing & 45s Anti-Lockout Timer (R2-046..R2-052, R2-086) */
function apply_local_wireless(profile, node_ov, is_remote_push, skip_wifi_reload) {
	if (state.role == 'master')
		return;

	if (!profile.enabled) {
		state.last_wireless_sig = '';
		teardown_managed_wireless();
		return;
	}

	/* Exclude mesh0_blocked, enrolled & unrelated node overrides so room-alias/pair edits NEVER reload Wi-Fi (S2-PRE-21) */
	const radios = state.hal.probe_radios();
	const radio_keys = [];
	for (let r in radios)
		push(radio_keys, `${r.section}:${r.subband || r.band}`);

	const core_prof = {};
	for (let k, v in profile) {
		if (k != 'overrides' && k != 'enrolled')
			core_prof[k] = v;
	}

	const sig = sprintf('%s|%s|%s|%J|%J|%d|%d',
			    state.role, state.hal.name, join(',', radio_keys),
			    core_prof, node_ov || {},
			    state.sched_mute_all ? 1 : 0,
			    state.sched_mute_guest ? 1 : 0);
	if (length(state.last_wireless_sig) > 0 && sig == state.last_wireless_sig) {
		if (is_remote_push && state.role == 'agent') {
			state.acked_cfg_ver = state.pending_cfg_ver;
			state.tx_status = 'synced';
			unlink(WIRELESS_PENDING_SENTINEL);
			if (state.rollback_timer)
				state.rollback_timer.cancel();
		}
		enforce_local_acl_kicks(profile);
		return;
	}

	if (is_remote_push && state.role == 'agent') {
		const cur = readfile('/etc/config/wireless');
		if (cur && !access(WIRELESS_PENDING_SENTINEL))
			writefile(WIRELESS_BAK_PATH, cur);
		writefile(WIRELESS_PENDING_SENTINEL, '' + mono_time());
	}

	const bh_ap_ssid = derive_bh_ap_ssid();
	const bh_ap_key = derive_bh_ap_key(profile);

	state.hal.set_woe(profile.woe_offload);
	if (state.hal.custom_wireless && type(state.hal.apply_wireless) == 'function') {
		ensure_batman_network(false);
		state.active_wireless_bh_proto = state.hal.backhaul_proto || 'mwds';
		state.hal.apply_wireless(profile, node_ov || {}, {
			role: state.role,
			sched_mute_all: state.sched_mute_all,
			sched_mute_guest: state.sched_mute_guest,
			mesh0_blocked: state.mesh0_blocked,
			bh_ap_ssid: bh_ap_ssid,
			bh_ap_key: bh_ap_key
		});
		state.last_wireless_sig = sig;
		enforce_local_acl_kicks(profile);
		if (is_remote_push && state.role == 'agent') {
			state.tx_status = 'applying';
			if (state.rollback_timer)
				state.rollback_timer.cancel();
			state.rollback_timer = uloop.timer(45000, () => {
				if (state.acked_cfg_ver < state.pending_cfg_ver && access(WIRELESS_BAK_PATH)) {
					rename(WIRELESS_BAK_PATH, '/etc/config/wireless');
					unlink(WIRELESS_PENDING_SENTINEL);
					state.last_wireless_sig = '';
					state.tx_status = 'rolled_back';
					system('/sbin/wifi reload >/dev/null 2>&1 &');
				}
			});
		}
		return;
	}

	const want_bat = (profile.arch_mode == 'openwrt_batman') &&
			 (profile.backhaul_mode != 'wired');
	const use_bat = ensure_batman_network(want_bat);

	const uci = cursor();
	uci.load('wireless');

	const stale = [];
	uci.foreach('wireless', 'wifi-iface', (s) => {
		if (s.zmesh_managed == '1') {
			push(stale, s['.name']);
		} else if (s.disabled != '1') {
			uci.set('wireless', s['.name'], 'disabled', '1');
			uci.set('wireless', s['.name'], 'zmesh_suspended', '1');
		}
	});
	uci.foreach('wireless', 'wifi-mld', (m) => {
		if (m.zmesh_managed == '1')
			push(stale, m['.name']);
	});
	for (let sec in stale)
		uci.delete('wireless', sec);

	const use_wifi7_mld = (state.hal.name == 'ath12k' && profile.mlo_enable &&
			       profile.smart_connect && !node_ov?.ssid_override &&
			       !state.sched_mute_all && length(radios) >= 2);
	if (use_wifi7_mld) {
		uci.set('wireless', 'zmesh_mld_main', 'wifi-mld');
		uci.set('wireless', 'zmesh_mld_main', 'zmesh_managed', '1');
		uci.set('wireless', 'zmesh_mld_main', 'ssid', utf8_truncate(profile.ssid, 32));
	}

	const ft_key = derive_ft_kh_key(profile.mesh_token);
	const sfx = profile.essid_suffix || '-5G';
	let band_idx = 0;
	let bh_created = false;
	let bh_ap_created = false;
	state.active_wireless_bh_proto = '80211s';

	for (let r in radios) {
		band_idx++;
		const sec_key = sanitize_uci_sec(r.section);
		const is_5gh = (r.subband == '5gh');
		const bkey = is_5gh ? 'band_5gh' : `band_${r.band}`;
		const fb_bkey = `band_${r.band}`;
		const dis = ((node_ov?.[`${bkey}_disabled`] ?? node_ov?.[`${fb_bkey}_disabled`]) == '1') ? '1' : '0';
		let chan = node_ov?.[`${bkey}_channel`] || node_ov?.[`${fb_bkey}_channel`] || r.channel || 'auto';
		if (!bh_created && !is_5gh && r.band == profile.backhaul_band &&
		    profile.backhaul_mode != 'wired' && profile.arch_mode != 'zte_oem_1905')
			chan = profile.backhaul_channel || '36';

		const req_ht = node_ov?.[`${bkey}_htmode`] || node_ov?.[`${fb_bkey}_htmode`] || r.htmode;
		const safe_ht = state.hal.cap_htmode(r.band, req_ht);
		const bint = +(node_ov?.[`${bkey}_beacon_int`] || node_ov?.[`${fb_bkey}_beacon_int`] || profile.beacon_interval || 100);

		uci.set('wireless', r.section, 'disabled', dis);
		uci.set('wireless', r.section, 'channel', chan);
		uci.set('wireless', r.section, 'htmode', safe_ht);
		if (bint >= 40 && bint <= 1000)
			uci.set('wireless', r.section, 'beacon_int', '' + bint);
		const txp_ov = node_ov?.[`${bkey}_txpower`] || node_ov?.[`${fb_bkey}_txpower`];
		if (txp_ov)
			uci.set('wireless', r.section, 'txpower', '' + txp_ov);
		else
			uci.delete('wireless', r.section, 'txpower');

		/* 1. Front-haul AP VAP (collision-free per-radio section naming for dual/tri-band boards, R2-046) */
		if (!state.sched_mute_all) {
			const ap_sec = `zmesh_ap_${sec_key}`;
			const is_5g_band = (r.band == '5g');
			const raw_ssid = node_ov?.ssid_override || profile.ssid;
			let vap_ssid = utf8_truncate(raw_ssid, 32);
			let vap_key = profile.key || '';
			let vap_enc = profile.encryption || 'sae-mixed';
			if (!profile.smart_connect) {
				if (is_5gh && length(profile.ssid_5gh || '') && !node_ov?.ssid_override) {
					vap_ssid = utf8_truncate(profile.ssid_5gh, 32);
					vap_enc = profile.encryption_5gh || profile.encryption_5g || vap_enc;
					vap_key = (profile.key_5gh != null) ? profile.key_5gh :
						  ((profile.key_5g != null) ? profile.key_5g : vap_key);
				} else if (is_5g_band) {
					if (!node_ov?.ssid_override)
						vap_ssid = length(profile.ssid_5g || '') ?
							   utf8_truncate(profile.ssid_5g, 32) :
							   (utf8_truncate(raw_ssid, 32 - length(sfx)) + sfx + (is_5gh ? '-2' : ''));
					vap_enc = profile.encryption_5g || vap_enc;
					vap_key = (profile.key_5g != null) ? profile.key_5g : vap_key;
				} else if (r.band == '6g' && !node_ov?.ssid_override) {
					vap_ssid = utf8_truncate(raw_ssid, 29) + '-6G';
				}
			}
			const use_key = (vap_enc != 'none' && length(vap_key) >= 8);
			const eff_enc = use_key ? vap_enc : 'none';
			const nas_hex = derive_vap_bssid_hex(state.br_mac, band_idx);

			uci.set('wireless', ap_sec, 'wifi-iface');
			uci.set('wireless', ap_sec, 'zmesh_managed', '1');
			uci.set('wireless', ap_sec, 'device', r.section);
			uci.set('wireless', ap_sec, 'network', 'lan');
			uci.set('wireless', ap_sec, 'mode', 'ap');
			if (use_wifi7_mld)
				uci.set('wireless', ap_sec, 'mld', 'zmesh_mld_main');
			if (r.supports_wds && profile.backhaul_mode != 'wired')
				uci.set('wireless', ap_sec, 'wds', '1');
			uci.set('wireless', ap_sec, 'ssid', vap_ssid);
			uci.set('wireless', ap_sec, 'hidden', profile.hidden ? '1' : '0');
			uci.set('wireless', ap_sec, 'encryption', eff_enc);
			if (use_key) {
				uci.set('wireless', ap_sec, 'key', vap_key);
				if (eff_enc == 'sae' || eff_enc == 'sae-mixed')
					uci.set('wireless', ap_sec, 'sae_pwe', '2');
			}

			if (profile.acl_mode in [ 'deny', 'allow' ] && length(profile.acl_macs || []) > 0) {
				uci.set('wireless', ap_sec, 'macfilter', profile.acl_mode);
				uci.set('wireless', ap_sec, 'maclist', profile.acl_macs);
			}

			if (profile.ieee80211r && use_key) {
				uci.set('wireless', ap_sec, 'ieee80211r', '1');
				uci.set('wireless', ap_sec, 'mobility_domain', profile.mobility_domain);
				uci.set('wireless', ap_sec, 'ft_over_ds', profile.ft_over_ds ? '1' : '0');
				uci.set('wireless', ap_sec, 'nasid', nas_hex);
				uci.set('wireless', ap_sec, 'r1_key_holder', nas_hex);
				uci.set('wireless', ap_sec, 'ft_psk_generate_local',
					(eff_enc == 'psk2') ? '1' : '0');
				if (eff_enc != 'psk2') {
					uci.set('wireless', ap_sec, 'pmk_r1_push', '1');
					uci.set('wireless', ap_sec, 'r0kh', [ `ff:ff:ff:ff:ff:ff,*,${ft_key}` ]);
					uci.set('wireless', ap_sec, 'r1kh', [ `00:00:00:00:00:00,00:00:00:00:00:00,${ft_key}` ]);
				}
			}
			if (profile.ieee80211k) {
				uci.set('wireless', ap_sec, 'ieee80211k', '1');
				uci.set('wireless', ap_sec, 'rrm_neighbor_report', '1');
				uci.set('wireless', ap_sec, 'rrm_beacon_report', '1');
			}
			if (profile.ieee80211v) {
				uci.set('wireless', ap_sec, 'bss_transition', '1');
				uci.set('wireless', ap_sec, 'time_advertisement', '2');
			}
		}

		/* 2. Guest VAP */
		if (profile.guest_enabled && !state.sched_mute_all && !state.sched_mute_guest) {
			const g_sec = `zmesh_guest_${sec_key}`;
			uci.set('wireless', g_sec, 'wifi-iface');
			uci.set('wireless', g_sec, 'zmesh_managed', '1');
			uci.set('wireless', g_sec, 'device', r.section);
			uci.set('wireless', g_sec, 'network', 'lan');
			uci.set('wireless', g_sec, 'mode', 'ap');
			uci.set('wireless', g_sec, 'isolate', '1');
			uci.set('wireless', g_sec, 'ssid', utf8_truncate(profile.guest_ssid, 32));
			uci.set('wireless', g_sec, 'encryption', length(profile.guest_key) >= 8 ? 'psk2' : 'none');
			if (length(profile.guest_key) >= 8)
				uci.set('wireless', g_sec, 'key', profile.guest_key);
		}

		/* 3. Extra Multi-BSS Slots (IoT / Dedicated band slots, D-049) */
		if (!state.sched_mute_all) {
			let slot_idx = 0;
			for (let eb in (profile.extra_bss || [])) {
				slot_idx++;
				if (!eb.enabled || !length(eb.ssid || '') || slot_idx > 4)
					continue;
				if (eb.band != 'both' && eb.band != r.band)
					continue;
				const e_sec = `zmesh_ext${slot_idx}_${sec_key}`;
				const e_enc = (length(eb.key || '') >= 8 && eb.encryption != 'none') ?
					      (eb.encryption || 'psk2') : 'none';
				uci.set('wireless', e_sec, 'wifi-iface');
				uci.set('wireless', e_sec, 'zmesh_managed', '1');
				uci.set('wireless', e_sec, 'device', r.section);
				uci.set('wireless', e_sec, 'network', 'lan');
				uci.set('wireless', e_sec, 'mode', 'ap');
				uci.set('wireless', e_sec, 'ssid', utf8_truncate(eb.ssid, 32));
				uci.set('wireless', e_sec, 'hidden', eb.hidden ? '1' : '0');
				uci.set('wireless', e_sec, 'isolate', eb.isolate ? '1' : '0');
				uci.set('wireless', e_sec, 'encryption', e_enc);
				if (e_enc != 'none')
					uci.set('wireless', e_sec, 'key', eb.key);
			}
		}

		/*
		 * 4a. Controller Persistent Hidden 4-Addr Multi-AP Backhaul VAP (`zmesh_bh_ap`, S2-PRE-01):
		 * Decouples WPA2-PSK WPS PBC & 4-address 0x893A backhaul for stock TP-Link / Xiaomi / ZTE
		 * child routers from the primary WPA3-SAE / MLO fronthaul VAPs.
		 */
		if (!bh_ap_created && state.role == 'controller' && !is_5gh &&
		    profile.oem_direct_pair && r.supports_wds &&
		    r.band == profile.backhaul_band && profile.backhaul_mode != 'wired') {
			bh_ap_created = true;
			const bap = 'zmesh_bh_ap';
			uci.set('wireless', bap, 'wifi-iface');
			uci.set('wireless', bap, 'zmesh_managed', '1');
			uci.set('wireless', bap, 'device', r.section);
			uci.set('wireless', bap, 'ifname', 'zmesh_bh_ap');
			uci.set('wireless', bap, 'network', 'lan');
			uci.set('wireless', bap, 'disabled', '0');
			uci.set('wireless', bap, 'mode', 'ap');
			uci.set('wireless', bap, 'wds', '1');
			uci.set('wireless', bap, 'multi_ap', '1');
			uci.set('wireless', bap, 'wps_pushbutton', '1');
			uci.set('wireless', bap, 'wps_independent', '1');
			uci.set('wireless', bap, 'eap_server', '1');
			uci.set('wireless', bap, 'hidden', '1');
			uci.set('wireless', bap, 'ssid', bh_ap_ssid);
			uci.set('wireless', bap, 'encryption', 'psk2+ccmp');
			uci.set('wireless', bap, 'key', bh_ap_key);
		}

		/* 4b. Warm-Standby 802.11s SAE or 4-Addr WDS Wireless Backhaul (at most 1 per node, R2-046, R2-049) */
		if (!bh_created && !is_5gh && r.band == profile.backhaul_band &&
		    profile.backhaul_mode != 'wired' &&
		    profile.arch_mode != 'zte_oem_1905') {
			if (r.supports_80211s && length(profile.mesh_key) >= 8) {
				bh_created = true;
				state.active_wireless_bh_proto = '80211s';
				const m_sec = 'zmesh_bh';
				uci.set('wireless', m_sec, 'wifi-iface');
				uci.set('wireless', m_sec, 'zmesh_managed', '1');
				uci.set('wireless', m_sec, 'device', r.section);
				uci.set('wireless', m_sec, 'ifname', 'mesh0');
				uci.set('wireless', m_sec, 'network', use_bat ? 'batmesh0' : 'lan');
				uci.set('wireless', m_sec, 'disabled', '0');
				uci.set('wireless', m_sec, 'mode', 'mesh');
				uci.set('wireless', m_sec, 'mesh_id', profile.mesh_id);
				uci.set('wireless', m_sec, 'encryption', 'sae');
				uci.set('wireless', m_sec, 'key', profile.mesh_key);
				uci.set('wireless', m_sec, 'mesh_fwding', use_bat ? '0' : '1');
				uci.set('wireless', m_sec, 'mesh_rssi_threshold', '' + profile.mesh_rssi_threshold);
			} else if (!r.supports_80211s && r.supports_wds && state.role == 'agent') {
				bh_created = true;
				state.active_wireless_bh_proto = 'wds';
				const bh_5g = (!profile.smart_connect && r.band == '5g');
				const bh_ssid = bh_5g ?
						(length(profile.ssid_5g || '') ?
						 utf8_truncate(profile.ssid_5g, 32) :
						 (utf8_truncate(profile.ssid, 32 - length(sfx)) + sfx)) :
						utf8_truncate(profile.ssid, 32);
				const bh_enc = bh_5g ? (profile.encryption_5g || profile.encryption || 'sae-mixed') : (profile.encryption || 'sae-mixed');
				const bh_key = bh_5g ? ((profile.key_5g != null) ? profile.key_5g : (profile.key || '')) : (profile.key || '');
				const m_sec = 'zmesh_bh';
				uci.set('wireless', m_sec, 'wifi-iface');
				uci.set('wireless', m_sec, 'zmesh_managed', '1');
				uci.set('wireless', m_sec, 'device', r.section);
				uci.set('wireless', m_sec, 'ifname', 'mesh0');
				uci.set('wireless', m_sec, 'network', 'lan');
				uci.set('wireless', m_sec, 'disabled', '0');
				uci.set('wireless', m_sec, 'mode', 'sta');
				uci.set('wireless', m_sec, 'wds', '1');
				uci.set('wireless', m_sec, 'ssid', bh_ssid);
				uci.set('wireless', m_sec, 'encryption', (bh_enc != 'none' && length(bh_key) >= 8) ? bh_enc : 'none');
				if (bh_enc != 'none' && length(bh_key) >= 8)
					uci.set('wireless', m_sec, 'key', bh_key);
			}
		}
	}

	uci.commit('wireless');
	state.last_wireless_sig = sig;
	if (!skip_wifi_reload)
		system('/sbin/wifi reload >/dev/null 2>&1 &');
	enforce_local_acl_kicks(profile);

	if (is_remote_push && state.role == 'agent') {
		state.tx_status = 'applying';
		if (state.rollback_timer)
			state.rollback_timer.cancel();
		state.rollback_timer = uloop.timer(45000, () => {
			if (state.acked_cfg_ver < state.pending_cfg_ver && access(WIRELESS_BAK_PATH)) {
				rename(WIRELESS_BAK_PATH, '/etc/config/wireless');
				unlink(WIRELESS_PENDING_SENTINEL);
				state.last_wireless_sig = '';
				state.tx_status = 'rolled_back';
				system('/sbin/wifi reload >/dev/null 2>&1 &');
			}
		});
	}
}

/* Persist synced Controller wireless profile, extra BSS slots, timers, ACL & own overrides onto Agent UCI (D-101, R2-087) */
function persist_agent_profile_uci(uci, prof) {
	for (let k in [ 'arch_mode', 'ssid', 'key', 'encryption', 'ssid_5g', 'key_5g', 'encryption_5g',
			'ssid_5gh', 'key_5gh', 'encryption_5gh',
			'hidden', 'smart_connect', 'essid_suffix', 'mlo_enable', 'beacon_interval',
			'guest_enabled', 'guest_ssid', 'guest_key', 'guest_duration_hours', 'ieee80211r',
			'mobility_domain', 'ft_over_ds', 'ieee80211k', 'ieee80211v',
			'band_steer', 'roam_rssi_2g', 'roam_rssi_5g', 'roam_force',
			'backhaul_mode', 'backhaul_channel', 'mesh_id', 'mesh_key',
			'mesh_rssi_threshold', 'woe_offload', 'acl_mode' ]) {
		if (prof[k] != null) {
			const v = (type(prof[k]) == 'boolean') ? (prof[k] ? '1' : '0') : ('' + prof[k]);
			uci.set('zte_mesh', 'global', k, v);
		}
	}
	if (type(prof.acl_macs) == 'array' && length(prof.acl_macs) > 0)
		uci.set('zte_mesh', 'global', 'acl_mac', prof.acl_macs);
	else
		uci.delete('zte_mesh', 'global', 'acl_mac');

	if (type(prof.extra_bss) == 'array') {
		const old_bss = [];
		uci.foreach('zte_mesh', 'bss', (s) => push(old_bss, s['.name']));
		for (let s in old_bss)
			uci.delete('zte_mesh', s);
		let idx = 0;
		for (let eb in prof.extra_bss) {
			idx++;
			if (idx > 4 || !length('' + (eb?.ssid ?? '')))
				continue;
			const sn = `bss_${idx}`;
			uci.set('zte_mesh', sn, 'bss');
			uci.set('zte_mesh', sn, 'enabled', eb.enabled ? '1' : '0');
			uci.set('zte_mesh', sn, 'band', eb.band || 'both');
			uci.set('zte_mesh', sn, 'ssid', '' + eb.ssid);
			uci.set('zte_mesh', sn, 'key', '' + (eb.key || ''));
			uci.set('zte_mesh', sn, 'encryption', eb.encryption || 'psk2');
			uci.set('zte_mesh', sn, 'hidden', eb.hidden ? '1' : '0');
			uci.set('zte_mesh', sn, 'isolate', eb.isolate ? '1' : '0');
		}
	}

	if (type(prof.timers) == 'array') {
		const old_tm = [];
		uci.foreach('zte_mesh', 'timer', (s) => push(old_tm, s['.name']));
		for (let s in old_tm)
			uci.delete('zte_mesh', s);
		let tidx = 0;
		for (let tr in prof.timers) {
			tidx++;
			if (tidx > 8)
				continue;
			const tn = `timer_${tidx}`;
			uci.set('zte_mesh', tn, 'timer');
			uci.set('zte_mesh', tn, 'enabled', tr.enabled ? '1' : '0');
			uci.set('zte_mesh', tn, 'scope', (tr.scope == 'guest') ? 'guest' : 'all');
			uci.set('zte_mesh', tn, 'start', tr.start || '23:30');
			uci.set('zte_mesh', tn, 'end', tr.end || '06:30');
			uci.set('zte_mesh', tn, 'days', tr.days || '0,1,2,3,4,5,6');
		}
	}

	/* Persist this Agent's per-node override so channel/power/alias survive Agent reboot (R2-087) */
	const my_ov = prof.overrides?.[state.node_id];
	if (type(my_ov) == 'object') {
		const nsec = `node_${sanitize_uci_sec(state.node_id)}`;
		uci.set('zte_mesh', nsec, 'node');
		uci.set('zte_mesh', nsec, 'node_id', state.node_id);
		for (let ok in [ 'alias', 'ssid_override',
				 'band_2g_disabled', 'band_2g_channel', 'band_2g_htmode', 'band_2g_txpower', 'band_2g_beacon_int',
				 'band_5g_disabled', 'band_5g_channel', 'band_5g_htmode', 'band_5g_txpower', 'band_5g_beacon_int',
				 'band_5gh_disabled', 'band_5gh_channel', 'band_5gh_htmode', 'band_5gh_txpower', 'band_5gh_beacon_int',
				 'band_6g_disabled', 'band_6g_channel', 'band_6g_htmode', 'band_6g_txpower', 'band_6g_beacon_int' ]) {
			if (my_ov[ok] != null && '' + my_ov[ok] != '')
				uci.set('zte_mesh', nsec, ok, '' + my_ov[ok]);
			else
				uci.delete('zte_mesh', nsec, ok);
		}
	}
}

/*
 * Atomic Zero-Touch Agent Network Transition (D-013..D-021, R2-030)
 */
function apply_agent_network(bundle, ctrl_mac, rx_ifname) {
	if (state.onboard_inflight)
		return false;

	const tok = '' + (bundle?.token ?? '');
	const prof = bundle?.profile;
	if (length(tok) < 16 || type(prof) != 'object')
		return false;

	state.onboard_inflight = true;
	state.auto_bootstrapped = false;
	state.pair_until = 0;
	state.pair_mode = 'onboarding';

	mkdir(NET_BAK_DIR);
	for (let f in [ 'network', 'dhcp', 'firewall', 'wireless', 'zte_mesh' ]) {
		const src = `/etc/config/${f}`;
		const dst = `${NET_BAK_DIR}/${f}`;
		if (access(src) && !access(dst)) {
			const raw = readfile(src);
			if (raw) writefile(dst, raw);
		}
	}
	writefile(NET_PENDING_SENTINEL, '' + mono_time());
	set_temp_dhcp_hold(false);

	const uci = cursor();

	/* Silence local LAN DHCPv4, DHCPv6, RA & NDP immediately (D-014) */
	if (uci.load('dhcp')) {
		if (!uci.get('dhcp', 'lan'))
			uci.set('dhcp', 'lan', 'dhcp');
		uci.set('dhcp', 'lan', 'ignore', '1');
		uci.set('dhcp', 'lan', 'dhcpv4', 'disabled');
		uci.set('dhcp', 'lan', 'ra', 'disabled');
		uci.set('dhcp', 'lan', 'dhcpv6', 'disabled');
		uci.set('dhcp', 'lan', 'ndp', 'disabled');
		uci.commit('dhcp');
	}

	/* Switch network.lan from static 192.168.1.1 -> DHCP Client + Blind-Plug WAN merge (D-013, D-015) */
	if (uci.load('network')) {
		const merge_port = (rx_ifname && rx_ifname != 'br-lan' && !access(`/sys/class/net/br-lan/brif/${rx_ifname}`)) ?
				   rx_ifname : (state.cfg.blind_plug_wan ? state.wan_eth_ifname : '');

		if (length(merge_port) > 0 && index(merge_port, 'pon') != 0) {
			if (uci.get('network', 'wan'))
				uci.set('network', 'wan', 'auto', '0');
			if (uci.get('network', 'wan6'))
				uci.set('network', 'wan6', 'auto', '0');

			uci.foreach('network', 'device', (d) => {
				if (d.name == 'br-lan') {
					const ports = (type(d.ports) == 'array') ? [ ...d.ports ] :
						      (d.ports ? [ d.ports ] : []);
					if (!(merge_port in ports)) {
						push(ports, merge_port);
						uci.set('network', d['.name'], 'ports', ports);
					}
				}
			});
		}

		uci.set('network', 'lan', 'proto', 'dhcp');
		uci.delete('network', 'lan', 'ipaddr');
		uci.delete('network', 'lan', 'netmask');
		uci.delete('network', 'lan', 'gateway');
		uci.delete('network', 'lan', 'ip6assign');
		uci.delete('network', 'lan', 'ip6hint');
		uci.set('network', 'lan', 'reqopts', '1 3 6 15 28 42');
		uci.set('network', 'lan', 'hostname', 'ZWRT-' + uc(substr(state.node_id, 8, 4)));
		uci.commit('network');
	}

	const ctrl_id = sanitize_hex_mac(bundle.controller_id || ctrl_mac);
	uci.load('zte_mesh');
	if (!uci.get('zte_mesh', 'global'))
		uci.set('zte_mesh', 'global', 'mesh');
	uci.set('zte_mesh', 'global', 'enabled', '1');
	uci.set('zte_mesh', 'global', 'role', 'agent');
	uci.set('zte_mesh', 'global', 'onboard_state', 'bound');
	uci.set('zte_mesh', 'global', 'controller_id', ctrl_id);
	uci.set('zte_mesh', 'global', 'mesh_token', tok);
	persist_agent_profile_uci(uci, prof);
	uci.commit('zte_mesh');

	state.controller_id = ctrl_id;
	state.controller_ip = bundle.controller_ip || '';
	state.pending_cfg_ver = +(bundle.ver || 1);
	state.acked_cfg_ver = 0;

	load_config();
	apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id] || {}, false, true);
	system('/etc/init.d/dnsmasq reload >/dev/null 2>&1');
	system('/etc/init.d/odhcpd reload >/dev/null 2>&1');
	system('(/etc/init.d/network reload; ifup lan; sleep 3; /sbin/wifi reload; /etc/init.d/dropbear reload) >/dev/null 2>&1 &');
	system('/etc/init.d/firewall reload >/dev/null 2>&1 &');
	npu_roam_flush('', '', true);
	sync_transport_config({ pair_sec: 0, rebind: true });

	if (state.net_rollback_timer)
		state.net_rollback_timer.cancel();
	state.net_rollback_timer = uloop.timer(60000, () => {
		if (access(NET_PENDING_SENTINEL)) {
			restore_network_backup(true);
			load_config();
			set_wps_led('off');
			state.tx_status = 'rolled_back';
		}
	});
	return true;
}

function confirm_agent_onboarding() {
	if (!access(NET_PENDING_SENTINEL))
		return;
	if (!state.ip || state.ip == '0.0.0.0' ||
	    (length(state.controller_ip) > 0 && state.ip == state.controller_ip))
		return;
	unlink(NET_PENDING_SENTINEL);
	if (state.net_rollback_timer) {
		state.net_rollback_timer.cancel();
		state.net_rollback_timer = null;
	}
	state.onboard_inflight = false;
	state.pair_mode = 'idle';
	state.acked_cfg_ver = state.pending_cfg_ver;
	state.tx_status = 'synced';
	set_wps_led('solid5s');
}

/* ---------------- Backhaul Loop Guard & Roaming Telemetry (R2-047..R2-051, S2-PRE-02/09/10) ---------------- */

function is_wireless_bridge_port(ifname) {
	if (ifname == 'mesh0' || ifname == 'bat0' || index(ifname, '.sta') > 0)
		return true;
	for (let pfx in [ 'zmesh_', 'apcli', 'ra', 'phy', 'wlan', 'ath', 'mld', 'wds' ]) {
		if (index(ifname, pfx) == 0)
			return true;
	}
	return access(`/sys/class/net/${ifname}/phy80211`) ||
	       access(`/sys/class/net/${ifname}/wireless`);
}

function detect_controller_wired_port() {
	const ctrl_hex = sanitize_hex_mac(state.controller_id);
	if (length(ctrl_hex) != 12)
		return null;

	const raw = readfile('/sys/class/net/br-lan/brforward');
	if (!raw || length(raw) < 16)
		return null;

	const m0 = hex(substr(ctrl_hex, 0, 2));
	const m1 = hex(substr(ctrl_hex, 2, 2));
	const m2 = hex(substr(ctrl_hex, 4, 2));
	const m3 = hex(substr(ctrl_hex, 6, 2));
	const m4 = hex(substr(ctrl_hex, 8, 2));
	const m5 = hex(substr(ctrl_hex, 10, 2));

	let fdb_port = -1;
	let age_jiffies = 999999;
	for (let off = 0; off + 16 <= length(raw); off += 16) {
		if (ord(raw, off + 7) != 0)
			continue;
		if (ord(raw, off) == m0 && ord(raw, off + 1) == m1 &&
		    ord(raw, off + 2) == m2 && ord(raw, off + 3) == m3 &&
		    ord(raw, off + 4) == m4 && ord(raw, off + 5) == m5) {
			fdb_port = ord(raw, off + 6) | (ord(raw, off + 12) << 8);
			age_jiffies = ord(raw, off + 8) |
				      (ord(raw, off + 9) << 8) |
				      (ord(raw, off + 10) << 16) |
				      (ord(raw, off + 11) << 24);
			break;
		}
	}
	if (fdb_port <= 0 || age_jiffies > 850)
		return null;

	for (let bp in glob('/sys/class/net/br-lan/brif/*')) {
		const pno = hex(trim(readfile(`${bp}/port_no`) || '0'));
		if (pno != fdb_port)
			continue;
		const ifname = basename(bp);
		if (is_wireless_bridge_port(ifname))
			return null;
		if (trim(readfile(`/sys/class/net/${ifname}/carrier`) || '0') == '1')
			return ifname;
	}
	return null;
}

function resolve_wireless_bh_ifname() {
	const cand = state.hal.backhaul_ifname || 'mesh0';
	if (access(`/sys/class/net/${cand}`))
		return cand;
	for (let fn in [ 'mesh0', 'apclii0', 'apcli0' ])
		if (access(`/sys/class/net/${fn}`))
			return fn;
	return '';
}

function check_backhaul_loop_guard() {
	if (state.role != 'agent')
		return;

	const now = mono_time();
	const wired_if = detect_controller_wired_port();
	if (wired_if) {
		state.last_ctrl_wired_ts = now;
		state.wired_bh_port = wired_if;
		state.wired_bh_type = (wired_if == 'fttr0') ? 'fttr' : 'wired';
		const raw_spd = trim(readfile(`/sys/class/net/${wired_if}/speed`) || '');
		if (length(raw_spd) && +raw_spd > 0)
			state.wired_bh_speed = +raw_spd;
	}

	const should_block = (wired_if != null) ||
			     (state.wired_bh_active && (now - state.last_ctrl_wired_ts) <= 5);
	state.wired_bh_active = should_block;
	if (!should_block) {
		state.wired_bh_type = '';
		state.wired_bh_port = '';
		state.wired_bh_speed = 0;
	}

	const bh_if = resolve_wireless_bh_ifname();
	if (!length(bh_if)) {
		state.mesh0_blocked = should_block;
		return;
	}
	if (state.cfg.arch_mode == 'openwrt_batman' && access('/sys/class/net/bat0'))
		return;

	const enslaved = access(`/sys/class/net/br-lan/brif/${bh_if}`);
	const state_changed = (should_block != state.mesh0_blocked);

	state.mesh0_blocked = should_block;
	if (should_block && enslaved) {
		system(`ip link set dev ${bh_if} nomaster >/dev/null 2>&1`);
	} else if (!should_block && !enslaved) {
		system(`ip link set dev ${bh_if} up >/dev/null 2>&1`);
		system(`ip link set dev ${bh_if} master br-lan >/dev/null 2>&1`);
	}

	if (state_changed) {
		npu_roam_flush('', '', true);
		if (access('/sys/class/net/fttr0/device/fttr_flush_onu'))
			writefile('/sys/class/net/fttr0/device/fttr_flush_onu', '255\n');
	}
}

function detect_hostapd_vap_band(ubus_obj, ifname) {
	const st = bus_call(ubus_obj, 'get_status');
	const freq = +(st?.freq || 0);
	if (freq >= 5925)
		return '6G';
	if (freq >= 4900)
		return '5G';
	if (freq >= 2400)
		return '2.4G';
	if (index(ifname, '6g') >= 0)
		return '6G';
	if (index(ifname, '5g') >= 0)
		return '5G';
	if (index(ifname, '2g') >= 0)
		return '2.4G';
	return '5G';
}

function collect_local_wireless_telemetry() {
	const clients = [];
	const rrm_own = [];
	const cur_local = {};
	const cur_bh_stas = {};
	const now = mono_time();

	if (state.hal.custom_telemetry && type(state.hal.collect_clients) == 'function') {
		const raw_list = state.hal.collect_clients() || [];
		for (let c in raw_list) {
			const m = lc('' + (c.mac || ''));
			if (!is_valid_mac_colon(m))
				continue;
			cur_local[m] = c.ifname;
			push(clients, c);
			const prev_if = state.local_clients[m];
			const prev_owner = state.client_owner[m];
			if (prev_if && prev_if != c.ifname) {
				npu_roam_flush(m, c.ifname, false);
			} else if (!prev_if) {
				if (prev_owner && prev_owner.node_id != state.node_id)
					npu_roam_flush(m, c.ifname, false);
				if ((prev_owner && prev_owner.node_id != state.node_id) || state.role == 'agent')
					broadcast_roam_notify(m, state.node_id, c.ifname);
			}
			state.client_owner[m] = { node_id: state.node_id, ifname: c.ifname, ts: now };
		}
		state.local_clients = cur_local;
		state.bh_ap_stas = cur_bh_stas;
		return { clients: clients, rrm_own: rrm_own };
	}

	const objs = bus_list();
	const ext_roamer = ('usteer' in objs) || ('dawn' in objs);
	const has_roam_candidates = (length(state.rrm_neighbors) >= 2);

	for (let name in objs) {
		if (index(name, 'hostapd.') != 0)
			continue;
		const ifname = substr(name, 8);

		/* Isolate hidden 4-addr wireless backhaul STAs from phone clients & BTM kicks (S2-PRE-02, D4-048) */
		if (ifname == 'zmesh_bh_ap') {
			const bh_res = bus_call(name, 'get_clients');
			if (type(bh_res?.clients) == 'object') {
				for (let bmac, binfo in bh_res.clients) {
					if (!binfo.authorized)
						continue;
					const bm = lc('' + bmac);
					if (!is_valid_mac_colon(bm))
						continue;
					const rx_r = +(binfo.rate?.rx || 0);
					const tx_r = +(binfo.rate?.tx || 0);
					cur_bh_stas[bm] = {
						mac: bm,
						ifname: ifname,
						signal: binfo.signal ?? -58,
						rx_mbps: rx_r > 0 ? int((rx_r + 50000) / 100000) : 1201,
						tx_mbps: tx_r > 0 ? int((tx_r + 50000) / 100000) : 1201
					};
				}
			}
			continue;
		}

		const band_str = detect_hostapd_vap_band(name, ifname);
		const is_2g = (band_str == '2.4G');
		const steer_thr = is_2g ? state.cfg.roam_rssi_2g : state.cfg.roam_rssi_5g;

		const nr = bus_call(name, 'rrm_nr_get_own');
		if (type(nr?.value) == 'array' && length(nr.value) >= 3)
			push(rrm_own, nr.value);

		const res = bus_call(name, 'get_clients');
		if (type(res?.clients) != 'object')
			continue;
		for (let mac, info in res.clients) {
			if (!info.authorized)
				continue;
			const m = lc('' + mac);
			if (!is_valid_mac_colon(m))
				continue;
			const sig = info.signal ?? -65;
			const rx_raw = +(info.rate?.rx || 0);
			const tx_raw = +(info.rate?.tx || 0);
			cur_local[m] = ifname;
			push(clients, {
				mac: m,
				ifname: ifname,
				band: band_str,
				signal: sig,
				rx_mbps: rx_raw > 0 ? int((rx_raw + 50000) / 100000) : 0,
				tx_mbps: tx_raw > 0 ? int((tx_raw + 50000) / 100000) : 0
			});

			const prev_if = state.local_clients[m];
			const prev_owner = state.client_owner[m];
			if (prev_if && prev_if != ifname) {
				npu_roam_flush(m, ifname, false);
			} else if (!prev_if) {
				if (prev_owner && prev_owner.node_id != state.node_id)
					npu_roam_flush(m, ifname, false);
				if ((prev_owner && prev_owner.node_id != state.node_id) ||
				    state.role == 'agent')
					broadcast_roam_notify(m, state.node_id, ifname);
			}
			state.client_owner[m] = { node_id: state.node_id, ifname: ifname, ts: now };

			if (!ext_roamer && has_roam_candidates && sig < steer_thr) {
				if (state.cfg.ieee80211v && (now - (state.btm_cooldown[m] || -60)) >= 30) {
					state.btm_cooldown[m] = now;
					bus_call(name, 'bss_transition_request', { addr: mac, abridged: true });
				}
				if (state.cfg.roam_force && sig < (steer_thr - 8)) {
					state.weak_strikes[m] = (state.weak_strikes[m] || 0) + 1;
					if (state.weak_strikes[m] >= 3) {
						state.weak_strikes[m] = 0;
						bus_call(name, 'del_client', { addr: mac, reason: 4, deauth: true, ban_time: 3000 });
					}
				} else {
					delete state.weak_strikes[m];
				}
			} else {
				delete state.weak_strikes[m];
			}
		}
	}
	state.local_clients = cur_local;
	state.bh_ap_stas = cur_bh_stas;
	return { clients: clients, rrm_own: rrm_own };
}

function apply_rrm_neighbors(all_nr) {
	if (!state.cfg.ieee80211k || type(all_nr) != 'array' || !length(all_nr))
		return;
	state.rrm_neighbors = all_nr;
	for (let name in bus_list()) {
		if (index(name, 'hostapd.') != 0 || name == 'hostapd.zmesh_bh_ap')
			continue;
		const own = bus_call(name, 'rrm_nr_get_own');
		const own_bssid = lc('' + (own?.value?.[0] ?? ''));
		const peer_list = [];
		for (let item in all_nr) {
			if (type(item) == 'array' && length(item) >= 3 && lc('' + item[0]) != own_bssid)
				push(peer_list, item);
		}
		bus_call(name, 'rrm_nr_set', { list: peer_list });
	}
}

function build_self_report() {
	const ov = state.cfg.overrides[state.node_id] || {};
	const tele = collect_local_wireless_telemetry();
	const is_ctrl = (state.role == 'controller' || state.role == 'master');
	const w_bh = state.active_wireless_bh_proto || (state.hal.backhaul_proto || '80211s');
	const wired_up = state.wired_bh_active || state.mesh0_blocked;
	let bh = is_ctrl ? 'root' :
		 (wired_up ? (state.wired_bh_type || 'wired') : w_bh);
	const wired_spd = (state.wired_bh_speed > 0) ? state.wired_bh_speed : 1000;
	return {
		type: 'report',
		proto: 'zwrt',
		node_id: state.node_id,
		role: state.role,
		alias: ov.alias || state.hostname,
		custom_alias: ov.alias || '',
		hostname: state.hostname,
		model: state.model,
		oem_name: state.model,
		ip: state.ip,
		br_mac: state.br_mac,
		driver: (state.role == 'master') ? 'ac-wired' : state.hal.name,
		backhaul_type: bh,
		backhaul_port: wired_up ? (state.wired_bh_port || '') : '',
		parent_node_id: is_ctrl ? '' : (state.controller_id || 'master'),
		link_rssi_dbm: (bh != 'root' && bh != 'wired' && bh != 'fttr') ? -58 : null,
		link_tx_mbps: (bh == 'wired' || bh == 'fttr') ? wired_spd : 1201,
		link_rx_mbps: (bh == 'wired' || bh == 'fttr') ? wired_spd : 1201,
		light_state: state.panel_led_enabled ? 1 : 0,
		tx_status: state.tx_status,
		cfg_ver: state.acked_cfg_ver,
		radios: (state.role == 'master') ? [] : state.hal.probe_radios(),
		clients: tele.clients,
		rrm_own: tele.rrm_own,
		ts: mono_time()
	};
}

function aggregate_cluster_rrm(self_rep) {
	const seen = {};
	const list = [];
	const now = mono_time();
	for (let entry in (self_rep?.rrm_own || [])) {
		const k = lc('' + entry[0]);
		if (!seen[k]) { seen[k] = true; push(list, entry); }
	}
	for (let id, peer in state.peers) {
		if ((now - (peer.last_seen || 0)) > 15 || type(peer.rrm_own) != 'array')
			continue;
		for (let entry in peer.rrm_own) {
			if (type(entry) != 'array' || length(entry) < 3)
				continue;
			const k = lc('' + entry[0]);
			if (!seen[k]) { seen[k] = true; push(list, entry); }
		}
	}
	return list;
}

/* Push 0x8006 Channel/TxPower, 0x8016 MAC ACL Block/Unblock & 0200fe MLO to 1905 nodes (D-041, R2-020) */
function sync_i1905_child_overrides(force) {
	if (state.role != 'controller' && state.role != 'master')
		return;
	const p1905 = bus_call('zte.mesh.net', 'peers_1905');
	if (type(p1905?.peers) != 'array')
		return;

	const want_deny = (state.cfg.acl_mode == 'deny') ? (state.cfg.acl_macs || []) : [];

	for (let p in p1905.peers) {
		if ((p.age_sec || 0) > 45 || (p.uptime_sec || 0) < 15)
			continue;
		const nid = lc('' + p.node_id);
		if (state.peers[nid])
			continue;
		const enr = state.cfg.enrolled?.[nid];
		const is_enrolled_1905 = (p.wsc_provisioned || p.is_enrolled ||
			(enr != null && enr.proto != 'ext-ap' && enr.proto != 'xiaomi-mimesh'));
		if (!is_enrolled_1905)
			continue;

		const ov = state.cfg.overrides[nid] || {};
		const sig = sprintf('%s|%s|%s|%s|%d|%s|%J',
			ov.band_2g_channel || '', ov.band_2g_txpower || '',
			ov.band_5g_channel || '', ov.band_5g_txpower || '',
			state.cfg.mlo_enable ? 1 : 0,
			state.cfg.acl_mode || 'disabled',
			want_deny);

		if (!force && state.i1905_radio_pushed[nid] == sig)
			continue;

		for (let b_info in [ { idx: 0, k: 'band_2g' }, { idx: 1, k: 'band_5g' } ]) {
			const ch_raw = '' + (ov[`${b_info.k}_channel`] || '');
			const ch = (ch_raw != '' && ch_raw != 'auto') ? +ch_raw : 0;
			const pwr = +(ov[`${b_info.k}_txpower`] || 0);
			if (ch > 0 || pwr > 0) {
				bus_call('zte.mesh.net', 'i1905_action', {
					cmd: 'channel_sel',
					dst_mac: p.al_mac,
					band: b_info.idx,
					channel: ch,
					txpower: pwr
				});
			}
		}
		if (p.is_zte_oem && state.cfg.arch_mode != 'easymesh_std') {
			bus_call('zte.mesh.net', 'i1905_action', {
				cmd: 'zte_mlo',
				dst_mac: p.al_mac,
				mlo: !!state.cfg.mlo_enable
			});
		}

		const prev_blocked = state.i1905_blocked_macs[nid] || {};
		const next_blocked = {};
		for (let sm in want_deny) {
			next_blocked[sm] = true;
			bus_call('zte.mesh.net', 'i1905_action', {
				cmd: 'acl_block',
				dst_mac: p.al_mac,
				sta_mac: sm
			});
		}
		for (let old_sm, _v in prev_blocked) {
			if (!next_blocked[old_sm]) {
				bus_call('zte.mesh.net', 'i1905_action', {
					cmd: 'acl_unblock',
					dst_mac: p.al_mac,
					sta_mac: old_sm
				});
			}
		}
		state.i1905_blocked_macs[nid] = next_blocked;
		state.i1905_radio_pushed[nid] = sig;
	}
}

function ipv4_slash24_prefix(ip) {
	const m = match('' + (ip || ''), /^([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+$/);
	return m ? m[1] : '';
}

function clean_text_simple(v) {
	const s = trim('' + (v || ''));
	return replace(s, /[[:cntrl:]]/g, '');
}

function read_lan_host_meta(ctrl_ip) {
	const pfx = ipv4_slash24_prefix(ctrl_ip);
	const hosts = {};

	const uci = cursor();
	if (uci.load('dhcp')) {
		uci.foreach('dhcp', 'host', (s) => {
			const nm = clean_text_simple(s.name || '');
			const ip = trim('' + (s.ip || ''));
			const raw_macs = (type(s.mac) == 'array') ? s.mac : [ s.mac ];
			for (let rm in raw_macs) {
				const mac = lc(trim('' + (rm || '')));
				if (!match(mac, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/))
					continue;
				if (!hosts[mac]) hosts[mac] = {};
				if (length(nm)) hosts[mac].hostname = nm;
				if (length(ip) && (!length(pfx) || ipv4_slash24_prefix(ip) == pfx))
					hosts[mac].ip = ip;
			}
		});
	}

	const leases = readfile('/tmp/dhcp.leases') || '';
	for (let line in split(leases, '\n')) {
		const f = split(trim(line), /\s+/);
		if (length(f) < 4)
			continue;
		const mac = lc(f[1] || '');
		const ip = trim(f[2] || '');
		const hn = trim(f[3] || '');
		if (!match(mac, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/) || !match(ip, /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/))
			continue;
		if (length(pfx) && ipv4_slash24_prefix(ip) != pfx)
			continue;
		if (!hosts[mac]) hosts[mac] = {};
		hosts[mac].ip = ip;
		hosts[mac].leased = true;
		if (length(hn) && hn != '*' && !hosts[mac].hostname)
			hosts[mac].hostname = hn;
	}

	const arp = readfile('/proc/net/arp') || '';
	for (let line in split(arp, '\n')) {
		const f = split(trim(line), /\s+/);
		if (length(f) < 6 || f[0] == 'IP')
			continue;
		const ip = trim(f[0] || '');
		const flags = trim(f[2] || '');
		const mac = lc(f[3] || '');
		const dev = trim(f[5] || '');
		if (flags == '0x0' || (dev != 'br-lan' && index(dev, 'lan') != 0))
			continue;
		if (!match(mac, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/) || mac == '00:00:00:00:00:00')
			continue;
		if (length(pfx) && ipv4_slash24_prefix(ip) != pfx)
			continue;
		if (!hosts[mac]) hosts[mac] = {};
		if (!hosts[mac].ip)
			hosts[mac].ip = ip;
		hosts[mac].arp_alive = true;
	}
	return hosts;
}

function read_bridge_fdb_info() {
	const port_by_no = {};
	const port_speed = {};
	const mac_to_port = {};
	const port_to_macs = {};

	for (let pdir in (glob('/sys/class/net/br-lan/brif/*') || [])) {
		const ifn = basename(pdir);
		const pno_s = trim(readfile(`${pdir}/port_no`) || '');
		const pno = length(pno_s) ? (hex(pno_s) || 0) : 0;
		const spd_s = trim(readfile(`/sys/class/net/${ifn}/speed`) || '');
		const spd = (length(spd_s) && +spd_s > 0) ? +spd_s : 0;
		const oper = trim(readfile(`/sys/class/net/${ifn}/operstate`) || '');
		port_speed[ifn] = { speed: spd, up: (oper == 'up') };
		if (pno > 0)
			port_by_no[pno] = ifn;
		port_to_macs[ifn] = [];
	}

	const fdb = readfile('/sys/class/net/br-lan/brforward');
	if (type(fdb) == 'string' && length(fdb) >= 16) {
		for (let i = 0; i + 16 <= length(fdb); i += 16) {
			const is_local = ord(fdb, i + 7);
			if (is_local)
				continue;
			const pno = ord(fdb, i + 6) | (ord(fdb, i + 12) << 8);
			const ifn = port_by_no[pno];
			if (!ifn)
				continue;
			const age = ord(fdb, i + 8) | (ord(fdb, i + 9) << 8) |
				    (ord(fdb, i + 10) << 16) | (ord(fdb, i + 11) << 24);
			if (age > 3000)
				continue;
			const mac = sprintf('%02x:%02x:%02x:%02x:%02x:%02x',
				ord(fdb, i), ord(fdb, i + 1), ord(fdb, i + 2),
				ord(fdb, i + 3), ord(fdb, i + 4), ord(fdb, i + 5));
			mac_to_port[mac] = ifn;
			push(port_to_macs[ifn], mac);
		}
	}
	return {
		port_speed: port_speed,
		mac_to_port: mac_to_port,
		port_to_macs: port_to_macs
	};
}

/*
 * Match sibling BSSID / LAN / WAN / 4-addr STA MACs derived from the same router chassis:
 * - Standard sequential BSSIDs (`pa[2..4] == pb[2..4]`, `d5 <= 7`)
 * - Realtek / TP-Link `TL-7DR6430` multi-VAP derivation (`A8:57:4E:FD:93:5E` ->
 *   `AA:57:4E:1D:93:5E`, `AA:57:4E:7D:93:5F..64`, `AE:57:4E:FD:93:5E`, S2-PRE-09)
 */
function is_same_device_mac(a, b) {
	if (!a || !b) return false;
	const la = lc('' + a), lb = lc('' + b);
	if (la == lb) return true;
	const pa = split(la, ':'), pb = split(lb, ':');
	if (length(pa) != 6 || length(pb) != 6) return false;

	const a0 = hex(pa[0]) ?? 0, b0 = hex(pb[0]) ?? 0;
	const a1 = hex(pa[1]) ?? 0, b1 = hex(pb[1]) ?? 0;
	const a3 = hex(pa[3]) ?? 0, b3 = hex(pb[3]) ?? 0;
	const a5 = hex(pa[5]) ?? 0, b5 = hex(pb[5]) ?? 0;
	const d1 = (a1 > b1) ? (a1 - b1) : (b1 - a1);
	const d5 = (a5 > b5) ? (a5 - b5) : (b5 - a5);

	if (pa[2] == pb[2] && pa[3] == pb[3] && pa[4] == pb[4]) {
		if ((a0 & 0xFC) == (b0 & 0xFC) && d1 <= 2 && d5 <= 7)
			return true;
	}
	if ((a0 & 0xF0) == (b0 & 0xF0) && pa[1] == pb[1] && pa[2] == pb[2] &&
	    (a3 & 0x0F) == (b3 & 0x0F) && pa[4] == pb[4] && d5 <= 15) {
		return true;
	}
	return false;
}

/*
 * Horizontal Cross-OEM NPU Hardware Fast-Path Roam Flush (S2-PRE-10, D4-082):
 * Detects when a client MAC migrates between any two br-lan slave ports (e.g. from
 * TP-Link child router on lan2/zmesh_bh_ap.sta1 to Xiaomi/ZTE child router on lan3)
 * and immediately flushes ZX279133 NPU FDB + hardware flows via ioctl 0x0b.
 */
function check_fdb_horizontal_roam(fdb_info, is_infra_fn) {
	const now = mono_time();
	for (let mac, port in (fdb_info?.mac_to_port || {})) {
		if (is_infra_fn && is_infra_fn(mac))
			continue;
		const prev = state.fdb_last_port[mac];
		if (prev && prev.port != port) {
			npu_roam_flush(mac, port, false);
			broadcast_roam_notify(mac, state.node_id, port);
		}
		state.fdb_last_port[mac] = { port: port, ts: now };
	}
}

function find_matching_bh_sta(mac_lc) {
	if (state.bh_ap_stas[mac_lc])
		return state.bh_ap_stas[mac_lc];
	for (let sm, sinfo in state.bh_ap_stas) {
		if (is_same_device_mac(sm, mac_lc))
			return sinfo;
	}
	return null;
}

function ensure_controller_lan_dhcp() {
	const uci = cursor();
	uci.load('network');
	const lan_proto = trim('' + (uci.get('network', 'lan', 'proto') || ''));
	const lan_gw = trim('' + (uci.get('network', 'lan', 'gateway') || ''));
	if (lan_proto != 'static' || length(lan_gw) > 0)
		return;

	uci.load('dhcp');
	if (!uci.get('dhcp', 'lan'))
		return;
	if (uci.get('dhcp', 'lan', 'ignore') == '1')
		return;
	if (uci.get('dhcp', 'lan', 'dhcpv4') != 'disabled')
		return;

	uci.set('dhcp', 'lan', 'dhcpv4', 'server');
	if (!uci.get('dhcp', 'lan', 'start'))
		uci.set('dhcp', 'lan', 'start', '100');
	if (!uci.get('dhcp', 'lan', 'limit'))
		uci.set('dhcp', 'lan', 'limit', '150');
	if (!uci.get('dhcp', 'lan', 'leasetime'))
		uci.set('dhcp', 'lan', 'leasetime', '12h');
	uci.commit('dhcp');
	system('/etc/init.d/dnsmasq reload >/dev/null 2>&1');
}

function push_config_to_agents() {
	const is_ctrl = (state.role == 'controller' || state.role == 'master');
	sync_transport_config();

	if (!is_ctrl) {
		if (state.role == 'agent' && state.cfg.enabled)
			apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id], false);
		else if (!state.cfg.enabled)
			teardown_managed_wireless();
		return;
	}
	if (!state.cfg.enabled) {
		teardown_managed_wireless();
		return;
	}

	ensure_controller_lan_dhcp();

	state.pending_cfg_ver++;
	state.acked_cfg_ver = state.pending_cfg_ver;
	apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id], false);
	sync_transport_config();

	/* Update cfg_hash for 1905-capable enrolled nodes that auto-renew via 0x000A */
	const cur_hash = l2_gen.calc_wifi_cfg_hash(state.cfg);
	const uci = cursor();
	if (uci.load('zte_mesh')) {
		let enr_dirty = false;
		uci.foreach('zte_mesh', 'enrolled', (s) => {
			if (s.proto != 'ext-ap' && s.cfg_hash != cur_hash) {
				uci.set('zte_mesh', s['.name'], 'cfg_hash', cur_hash);
				const nid = sanitize_hex_mac(s.node_id || s.mac || '');
				if (state.cfg.enrolled?.[nid])
					state.cfg.enrolled[nid].cfg_hash = cur_hash;
				enr_dirty = true;
			}
		});
		if (enr_dirty)
			uci.commit('zte_mesh');
	}

	const slim_cfg = {};
	for (let k, v in state.cfg) {
		if (k != 'enrolled')
			slim_cfg[k] = v;
	}
	const msg = sprintf('%J', {
		type: 'cfg_push',
		controller_id: state.node_id,
		ver: state.pending_cfg_ver,
		profile: slim_cfg
	});
	bus_call('zte.mesh.net', 'send', { dst_ip: '239.255.76.15', payload: msg });

	bus_call('zte.mesh.net', 'i1905_action', { cmd: 'renew' });
	sync_i1905_child_overrides(true);
}

function assemble_topology_snapshot() {
	const nodes = [ build_self_report() ];
	const seen_ids = {};
	seen_ids[state.node_id] = true;
	const discovered_neighbors = [];
	const rogue_dhcp_alerts = [];
	const seen_disc_mac = {};
	const seen_disc_list = [];
	const is_seen_disc = (m) => {
		if (seen_disc_mac[m])
			return true;
		for (let sm in seen_disc_list) {
			if (is_same_device_mac(sm, m))
				return true;
		}
		return false;
	};
	const mark_seen_disc = (m) => {
		seen_disc_mac[m] = true;
		push(seen_disc_list, m);
	};
	const now = mono_time();

	for (let id, peer in state.peers) {
		const ov = state.cfg.overrides[lc('' + id)] || {};
		peer.online = (now - (peer.last_seen || 0)) <= 15;
		peer.proto = peer.proto || 'zwrt';
		peer.custom_alias = ov.alias || '';
		const def_name = (length(peer.hostname || '') && peer.hostname != 'ZWRT') ?
				 peer.hostname : (peer.model || peer.hostname || id);
		peer.alias = ov.alias || def_name;
		peer.oem_name = peer.oem_name || peer.model || '';
		push(nodes, peer);
		seen_ids[lc('' + id)] = true;
	}

	const ctrl_pfx = ipv4_slash24_prefix(state.controller_ip || state.ip);
	const lan_meta = read_lan_host_meta(state.controller_ip || state.ip);
	const fdb_info = read_bridge_fdb_info();
	const p1905 = bus_call('zte.mesh.net', 'peers_1905');
	const plldp = bus_call('zte.mesh.net', 'peers_lldp');
	const poem  = bus_call('zte.mesh.net', 'peers_oem') || {};
	const lldp_list = (type(plldp?.neighbors) == 'array') ? plldp.neighbors : [];
	if (!state.peer_port_cache)
		state.peer_port_cache = {};

	const find_lldp_match = (mac_lc) => {
		for (let ln in lldp_list) {
			const cm = lc('' + (ln.chassis_mac || ''));
			if (cm == mac_lc || is_same_device_mac(cm, mac_lc))
				return ln;
		}
		return null;
	};

	const mesh_base_macs = [];
	const mesh_exact_macs = {};
	const add_mesh_mac = (m) => {
		const lm = lc(trim('' + (m || '')));
		if (match(lm, /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/)) {
			mesh_exact_macs[lm] = true;
			push(mesh_base_macs, lm);
		}
	};
	add_mesh_mac(state.br_mac);
	for (let id, peer in state.peers)
		add_mesh_mac(peer.br_mac || peer.al_mac);
	for (let id, enr in (state.cfg.enrolled || {}))
		add_mesh_mac(enr.mac);
	for (let bm, _bi in state.bh_ap_stas)
		add_mesh_mac(bm);

	if (type(p1905?.peers) == 'array') {
		for (let p in p1905.peers) {
			/* Only treat enrolled or ZWRT 1905 peers as mesh infra; un-paired wired APs remain regular LAN / discovered neighbors */
			const nid_p = lc('' + (p.node_id || ''));
			const enr_p = state.cfg.enrolled?.[nid_p];
			if (!p.is_enrolled && !p.wsc_provisioned && !p.is_zwrt && !enr_p)
				continue;
			add_mesh_mac(p.al_mac);
			for (let bm in (p.bssids || []))
				mesh_exact_macs[lc('' + bm)] = true;
		}
	}

	const is_mesh_infra_mac = (m) => {
		const lm = lc('' + (m || ''));
		if (mesh_exact_macs[lm]) return true;
		for (let bm in mesh_base_macs) {
			if (is_same_device_mac(lm, bm))
				return true;
		}
		return false;
	};

	/* Check & trigger horizontal cross-OEM hardware NPU 0x0b roam-flush (S2-PRE-10) */
	if (state.cfg.enabled)
		check_fdb_horizontal_roam(fdb_info, is_mesh_infra_mac);

	const resolve_fdb_port_any = (mac_lc) => {
		if (fdb_info.mac_to_port[mac_lc])
			return fdb_info.mac_to_port[mac_lc];
		for (let fm, fp in fdb_info.mac_to_port) {
			if (is_same_device_mac(fm, mac_lc))
				return fp;
		}
		return '';
	};

	const resolve_wired_port_speed = (mac_lc, rx_ifname) => {
		let port = resolve_fdb_port_any(mac_lc);
		if (!length(port) && length(rx_ifname) && rx_ifname != 'br-lan' && fdb_info.port_speed[rx_ifname])
			port = rx_ifname;
		if (!length(port) && state.peer_port_cache[mac_lc]?.port)
			port = state.peer_port_cache[mac_lc].port;
		let spd = 0;
		if (length(port) && fdb_info.port_speed[port]?.speed > 0)
			spd = fdb_info.port_speed[port].speed;
		else if (length(port)) {
			const raw_s = trim(readfile(`/sys/class/net/${port}/speed`) || '');
			if (length(raw_s) && +raw_s > 0)
				spd = +raw_s;
		}
		if (spd <= 0 && state.peer_port_cache[mac_lc]?.speed > 0)
			spd = state.peer_port_cache[mac_lc].speed;
		if (length(port)) {
			state.peer_port_cache[mac_lc] = {
				port: port,
				speed: spd > 0 ? spd : (state.peer_port_cache[mac_lc]?.speed || 0)
			};
		}
		return { port: port, speed: spd > 0 ? spd : 1000 };
	};

	const resolve_lan_meta_any = (mac_lc) => {
		if (lan_meta[mac_lc])
			return lan_meta[mac_lc];
		for (let lm, linfo in lan_meta) {
			if (is_same_device_mac(lm, mac_lc))
				return linfo;
		}
		return null;
	};

	const port_node_count = {};
	for (let n in nodes) {
		if (n.role == 'agent') {
			const pmac = lc('' + (n.br_mac || n.al_mac || ''));
			const ps = resolve_wired_port_speed(pmac, n.rx_ifname || '');
			if (length(ps.port) && !is_wireless_bridge_port(ps.port)) {
				const peer_self_spd = +(n.link_tx_mbps || 0);
				n.backhaul_type = (ps.port == 'fttr0') ? 'fttr' : 'wired';
				n.backhaul_port = ps.port;
				n.host_port_mbps = ps.speed;
				n.link_rssi_dbm = null;
				n.link_tx_mbps = (peer_self_spd > 0 && peer_self_spd < ps.speed) ? peer_self_spd : ps.speed;
				n.link_rx_mbps = n.link_tx_mbps;
				n.peer_reported_wired_mbps = (peer_self_spd > 0) ? peer_self_spd : 0;
				port_node_count[ps.port] = (port_node_count[ps.port] || 0) + 1;
			}
		}
		for (let c in (n.clients || [])) {
			const cm = lc('' + (c.mac || ''));
			const hm = lan_meta[cm];
			if (hm?.ip && !c.ip) c.ip = hm.ip;
			if (hm?.hostname && !c.hostname) c.hostname = hm.hostname;
			if (!c.conn_type) c.conn_type = 'wifi';
		}
	}

	const objs = bus_list();
	const ext_roamer = ('usteer' in objs) || ('dawn' in objs);
	let root_steer_bssid = '';
	if (length(nodes[0]?.rrm_own || []) > 0)
		root_steer_bssid = '' + (nodes[0].rrm_own[0]?.[0] || '');

	if (type(p1905?.peers) == 'array') {
		for (let p in p1905.peers) {
			const nid = lc('' + (p.node_id || ''));
			if (!length(nid) || seen_ids[nid])
				continue;
			const ov = state.cfg.overrides[nid] || {};
			const enr = state.cfg.enrolled?.[nid];
			const mac_lc = lc('' + (p.al_mac || ''));
			const lldp_m = find_lldp_match(mac_lc);
			const hm_any = resolve_lan_meta_any(mac_lc);
			const fdb_p = resolve_fdb_port_any(mac_lc);
			const is_online = ((p.age_sec || 0) <= 45) ||
					  (lldp_m != null && (lldp_m.age_sec || 0) <= 120) ||
					  (enr != null && (hm_any?.arp_alive === true || length(fdb_p) > 0));
			const lease_ip = hm_any?.ip || lldp_m?.ip || '';
			const raw_ip = trim('' + (p.ip || ''));
			const raw_in_lan = length(ctrl_pfx) ? (ipv4_slash24_prefix(raw_ip) == ctrl_pfx) : length(raw_ip) > 0;
			const resolved_ip = raw_in_lan ? raw_ip : (length(lease_ip) ? lease_ip : (length(raw_ip) ? raw_ip : 'L2-1905'));

			const is_enrolled_1905 = (p.wsc_provisioned || p.is_enrolled ||
						  (enr != null && enr.proto != 'ext-ap' && enr.proto != 'xiaomi-mimesh'));
			if (!p.is_zwrt && is_enrolled_1905) {
				const eff_rx_if = (length(p.rx_ifname || '') && p.rx_ifname != 'br-lan') ?
						  p.rx_ifname : (lldp_m?.rx_ifname || p.rx_ifname || 'br-lan');
				const ps = resolve_wired_port_speed(mac_lc, eff_rx_if);
				const bh_sta = find_matching_bh_sta(mac_lc);
				const is_wds_bh = (bh_sta != null) ||
						  (length(ps.port) > 0 && is_wireless_bridge_port(ps.port)) ||
						  is_wireless_bridge_port(eff_rx_if);

				const sta_m_map = {};
				for (let sm_ent in (p.sta_metrics || [])) {
					if (sm_ent?.mac)
						sta_m_map[lc('' + sm_ent.mac)] = sm_ent;
				}

				const clis = [];
				const seen_cli = {};
				for (let sm in (p.clients || [])) {
					const cm = lc('' + sm);
					if (!length(cm) || seen_cli[cm] || is_mesh_infra_mac(cm))
						continue;
					seen_cli[cm] = true;
					const hm = lan_meta[cm] || {};
					const met = sta_m_map[cm];
					const sig_val = (met && met.rssi != null) ? ((met.rssi > 127) ? (met.rssi - 4294967296) : +met.rssi) : null;

					/* Trigger NPU flush if STA migrated from another Mesh node onto this 1905 peer */
					const prev_own = state.client_owner[cm];
					if (is_online && ((prev_own && prev_own.node_id != nid) || state.local_clients[cm])) {
						delete state.local_clients[cm];
						npu_roam_flush(cm, ps.port || 'br-lan', false);
					}
					if (is_online)
						state.client_owner[cm] = { node_id: nid, ifname: ps.port || '1905', ts: now };

					/* Gentle 1905 Multi-AP Steering (0x8014, S2-PRE-15) */
					if (is_online && !ext_roamer && state.cfg.ieee80211v && state.cfg.band_steer &&
					    sig_val != null && sig_val < (state.cfg.roam_rssi_5g - 4) &&
					    is_valid_mac_colon(root_steer_bssid) &&
					    (now - (state.btm_cooldown[cm] || -90)) >= 45) {
						state.btm_cooldown[cm] = now;
						bus_call('zte.mesh.net', 'i1905_action', {
							cmd: 'steer',
							dst_mac: p.al_mac,
							sta_mac: cm,
							target_bssid: root_steer_bssid,
							channel: +(state.cfg.backhaul_channel || 36)
						});
					}

					push(clis, {
						mac: cm,
						ip: hm.ip || '',
						hostname: hm.hostname || '',
						conn_type: 'wifi',
						ifname: 'Wi-Fi',
						signal: sig_val,
						tx_mbps: +(met?.tx_mbps || 0),
						rx_mbps: +(met?.rx_mbps || 0)
					});
				}
				const lstate = (p.light_state == 2) ? 1 : (p.light_state == 1 ? 0 : -1);
				const live_ch = {};
				const live_pwr = {};
				for (let pr in (p.radios || [])) {
					const bk = (pr.band == 0) ? '2g' : ((pr.band == 2) ? '6g' : '5g');
					if (+(pr.channel || 0) > 0)
						live_ch[bk] = '' + pr.channel;
					if (+(pr.txpower || 0) > 0)
						live_pwr[bk] = +pr.txpower;
				}
				const is_tplink = (p.vendor == 'TP-Link' || enr?.vendor == 'TP-Link');
				const proto_tag = p.is_zte_oem ? 'zte-1905' : (is_tplink ? 'tplink-easymesh' : 'easymesh');
				const host_is_fwver = match(p.hostname || '', /^V[0-9]+\.[0-9]/);
				const pname = trim('' + (p.product_name || ''));
				let mname = trim('' + (p.model || ''));
				if ((!length(mname) || mname == 'IEEE 1905.1 Device') && length(lldp_m?.sys_name || ''))
					mname = lldp_m.sys_name;
				if ((!length(mname) || mname == 'IEEE 1905.1 Device') && length(enr?.model || ''))
					mname = enr.model;

				const fallback_label = p.is_zte_oem ? 'ZTE 原厂 Mesh 子路由' :
						       (is_tplink ? 'TP-Link 易展子路由' : 'EasyMesh 子路由');
				const oem_name = (length(pname) && length(mname) && pname != mname) ? `${pname} (${mname})` :
						 (length(pname) ? pname : (length(mname) && mname != 'IEEE 1905.1 Device' ? mname : fallback_label));
				const def_alias = length(pname) ? pname :
						  ((length(mname) && mname != 'IEEE 1905.1 Device') ? mname :
						  ((!host_is_fwver && length(p.hostname || '')) ? p.hostname :
						  (hm_any?.hostname || fallback_label)));
				const bh_type = (eff_rx_if == 'fttr0' || ps.port == 'fttr0') ? 'fttr' :
						(is_wds_bh ? 'wds' : 'wired');
				const node_obj = {
					node_id: nid,
					al_mac: p.al_mac,
					br_mac: p.al_mac,
					proto: proto_tag,
					role: 'agent',
					online: is_online,
					alias: ov.alias || def_alias,
					custom_alias: ov.alias || '',
					hostname: p.hostname || lldp_m?.sys_name || hm_any?.hostname || p.al_mac,
					model: (length(mname) && mname != 'IEEE 1905.1 Device') ? mname : fallback_label,
					product_name: pname,
					oem_name: oem_name,
					vendor: is_tplink ? 'TP-Link' : p.vendor,
					ip: resolved_ip,
					rx_ifname: eff_rx_if,
					backhaul_port: is_wds_bh ? 'zmesh_bh_ap' : (ps.port || ''),
					driver: proto_tag,
					backhaul_type: bh_type,
					parent_node_id: state.node_id,
					host_port_mbps: is_wds_bh ? 0 : ps.speed,
					link_rssi_dbm: is_wds_bh ? (bh_sta?.signal ?? -58) : null,
					link_tx_mbps: is_wds_bh ? (bh_sta?.tx_mbps || 1201) : ps.speed,
					link_rx_mbps: is_wds_bh ? (bh_sta?.rx_mbps || 1201) : ps.speed,
					light_state: lstate,
					wsc_stage: +(p.wsc_stage || 0),
					tx_status: p.wsc_provisioned ? 'synced' : (is_online ? 'discovered' : 'offline'),
					radios: (p.wsc_provisioned || length(p.radios || []) > 0) ? [
						{ section: 'radio2g', driver: proto_tag, band: '2g', subband: '2g', channel: live_ch['2g'] || ov.band_2g_channel || 'auto', htmode: 'HE40', txpower: live_pwr['2g'] || +(ov.band_2g_txpower || 20), disabled: false, supported_channels: [ 'auto', '1', '6', '11' ], supported_htmodes: [ 'HE40', 'HT40' ] },
						{ section: 'radio5g', driver: proto_tag, band: '5g', subband: '5g', channel: live_ch['5g'] || ov.band_5g_channel || 'auto', htmode: 'HE160', txpower: live_pwr['5g'] || +(ov.band_5g_txpower || 20), disabled: false, supported_channels: [ 'auto', '36', '44', '52', '149', '157' ], supported_htmodes: [ 'HE80', 'HE160' ] }
					] : [],
					clients: clis
				};
				if (length(ps.port) && !is_wds_bh)
					port_node_count[ps.port] = (port_node_count[ps.port] || 0) + 1;
				push(nodes, node_obj);
				seen_ids[nid] = true;
			} else if (is_online && enr == null && !is_seen_disc(mac_lc)) {
				mark_seen_disc(mac_lc);
				const disc_port = resolve_fdb_port_any(mac_lc) ||
						  ((length(lldp_m?.rx_ifname || '') && lldp_m.rx_ifname != 'br-lan') ? lldp_m.rx_ifname : '') ||
						  p.rx_ifname || 'br-lan';
				const is_tp_disc = (p.vendor == 'TP-Link');
				const disc_hint = is_tp_disc ?
					'检测到未配对的 TP-Link 路由器 / 有线中继：可继续作为普通 AP 使用；如需识别其 Wi-Fi 终端与统一漫游，请重置后开启配对并按机身“易展”键直连，或点右侧“纳入拓扑”仅作 L2 节点展示' :
					(p.is_zte_oem ?
						'检测到未配对的中兴原厂 Mesh 路由器：可开启配对后按机身 Mesh/WPS 键直连，或点右侧“纳入拓扑”' :
						'检测到未配对的 IEEE 1905.1 路由器 / 有线中继：可开启配对后按 WPS/Mesh 键直连，或点右侧“纳入拓扑”');
				push(discovered_neighbors, {
					al_mac: p.al_mac,
					vendor: p.vendor,
					proto: '1905',
					rx_ifname: disc_port,
					model: (length(lldp_m?.sys_name || '') && (!length(p.model || '') || p.model == 'IEEE 1905.1 Device')) ? lldp_m.sys_name : p.model,
					ip: resolved_ip != 'L2-1905' ? resolved_ip : p.ip,
					age_sec: p.age_sec,
					hint: disc_hint
				});
			}
		}
	}

	/* Synthesize enrolled generic L2 / wired AP (ext-ap) child routers (reserved vendor plugin slot) */
	for (let nid, enr in (state.cfg.enrolled || {})) {
		if (seen_ids[nid] || !(enr.proto in [ 'ext-ap', 'xiaomi-mimesh' ]))
			continue;
		const mac_lc = lc('' + (enr.mac || format_colon_mac(nid)));
		const ov = state.cfg.overrides[nid] || {};
		const lldp_m = find_lldp_match(mac_lc);
		const hm = resolve_lan_meta_any(mac_lc);
		const bh_sta = find_matching_bh_sta(mac_lc);
		const fdb_port = resolve_fdb_port_any(mac_lc);
		const ps = resolve_wired_port_speed(mac_lc, lldp_m?.rx_ifname || '');
		const is_wds_bh = (bh_sta != null) || (length(fdb_port) > 0 && is_wireless_bridge_port(fdb_port));
		const is_online = (bh_sta != null) || (lldp_m != null && (lldp_m.age_sec || 0) <= 120) ||
				  (hm?.arp_alive === true) || (length(fdb_port) > 0);
		const vnd_str = enr.vendor || l2_gen.classify_oui(mac_lc) || 'OEM';
		const mname = lldp_m?.sys_name || enr.model || hm?.hostname || (vnd_str + ' 通用 L2 节点');
		const ext_node = {
			node_id: nid,
			al_mac: mac_lc,
			br_mac: mac_lc,
			proto: 'ext-ap',
			role: 'agent',
			online: is_online,
			need_re_pair: false,
			alias: ov.alias || mname,
			custom_alias: ov.alias || '',
			hostname: hm?.hostname || lldp_m?.sys_name || mac_lc,
			model: mname,
			oem_name: mname,
			vendor: vnd_str,
			ip: hm?.ip || lldp_m?.ip || 'DHCP',
			rx_ifname: is_wds_bh ? 'zmesh_bh_ap' : (ps.port || 'br-lan'),
			backhaul_port: is_wds_bh ? 'zmesh_bh_ap' : (ps.port || ''),
			driver: 'ext-ap',
			backhaul_type: (ps.port == 'fttr0') ? 'fttr' : (is_wds_bh ? 'wds' : 'wired'),
			parent_node_id: state.node_id,
			host_port_mbps: is_wds_bh ? 0 : ps.speed,
			link_rssi_dbm: is_wds_bh ? (bh_sta?.signal ?? -58) : null,
			link_tx_mbps: is_wds_bh ? (bh_sta?.tx_mbps || 1201) : ps.speed,
			link_rx_mbps: is_wds_bh ? (bh_sta?.rx_mbps || 1201) : ps.speed,
			light_state: -1,
			tx_status: is_online ? 'synced' : 'offline',
			radios: [],
			clients: []
		};
		if (length(ps.port) && !is_wds_bh)
			port_node_count[ps.port] = (port_node_count[ps.port] || 0) + 1;
		push(nodes, ext_node);
		seen_ids[nid] = true;
	}

	/* Include un-enrolled LLDP AP/Router neighbors in discovered_neighbors (S2-PRE-13) */
	for (let ln in lldp_list) {
		const cm = lc('' + (ln.chassis_mac || ''));
		if (!length(cm) || is_seen_disc(cm) || is_mesh_infra_mac(cm))
			continue;
		if (!ln.is_ap && !ln.is_router && ln.vendor == 'Generic-1905')
			continue;
		mark_seen_disc(cm);
		const hm = resolve_lan_meta_any(cm);
		const vnd = (ln.vendor && ln.vendor != 'Generic-1905') ? ln.vendor : l2_gen.classify_oui(cm);
		push(discovered_neighbors, {
			al_mac: cm,
			vendor: (vnd && vnd != 'Unknown') ? vnd : (ln.vendor || 'LLDP'),
			proto: 'lldp',
			rx_ifname: ln.rx_ifname || 'br-lan',
			model: ln.sys_name || ln.sys_desc || 'LLDP AP/Router',
			ip: length(ln.ip || '') ? ln.ip : (hm?.ip || ''),
			age_sec: ln.age_sec || 0
		});
	}

	/* Include Rogue DHCP / Factory-Default LAN-port misplugged OEM routers */
	if (type(poem?.rogue_dhcp) == 'array') {
		for (let rd in poem.rogue_dhcp) {
			const cm = lc('' + (rd.mac || ''));
			if (!length(cm))
				continue;
			/* Already-enrolled REs (e.g. TP-Link 易展 Agent) stop their DHCP server but may still reply ARP on fallback 192.168.0.1 */
			if (rd.kind != 'dhcp_offer' && state.cfg?.enrolled?.[sanitize_hex_mac(cm)])
				continue;
			const ps = resolve_wired_port_speed(cm, rd.ifname || '');
			const port_s = length(ps.port) ? ps.port : (rd.ifname || 'br-lan');
			const hm = resolve_lan_meta_any(cm);
			let vnd = (rd.vendor && rd.vendor != 'Generic-1905') ? rd.vendor : l2_gen.classify_oui(cm);
			if (!vnd || vnd == 'Unknown')
				vnd = (rd.rogue_ip == '192.168.0.1') ? 'TP-Link' : ((rd.rogue_ip == '192.168.31.1') ? 'Xiaomi' : 'OEM');
			const hint = (vnd == 'TP-Link' || rd.rogue_ip == '192.168.0.1') ?
				sprintf('网线疑似误插在 TP-Link 路由器的 LAN 口（正在广播冲突网关 %s），请改插其 WAN 口或按易展键配对', rd.rogue_ip || '192.168.0.1') :
				sprintf('端口 %s 检测到冲突网关 / DHCP 服务 (%s)，请先将其切换为有线 AP / 中继模式或检查是否误插至对方 LAN 口', port_s, rd.rogue_ip || '');
			push(rogue_dhcp_alerts, {
				mac: cm,
				vendor: vnd,
				rogue_ip: rd.rogue_ip || '',
				port: port_s,
				model: hm?.hostname || (vnd + ' 路由器'),
				age_sec: rd.age_sec || 0,
				hint: hint
			});
			if (!is_seen_disc(cm) && !is_mesh_infra_mac(cm)) {
				mark_seen_disc(cm);
				push(discovered_neighbors, {
					al_mac: cm,
					vendor: vnd,
					proto: 'rogue-lan',
					rx_ifname: port_s,
					model: (hm?.hostname ? (hm.hostname + ' (误插 LAN 口)') : (vnd + ' 路由器 (误插 LAN 口)')),
					ip: rd.rogue_ip || '',
					age_sec: rd.age_sec || 0,
					hint: hint
				});
			}
		}
	}

	/* Include generic wired L2/DHCP third-party router candidates by OUI / hostname */
	for (let port, macs in fdb_info.port_to_macs) {
		if (is_wireless_bridge_port(port))
			continue;
		for (let m in macs) {
			const cm = lc('' + m);
			if (!length(cm) || is_seen_disc(cm) || is_mesh_infra_mac(cm))
				continue;
			const hm = lan_meta[cm];
			const hname = '' + (hm?.hostname || '');
			const vnd = l2_gen.classify_oui(cm);
			const is_known_router_name = (match(hname, /^(MiWiFi-[0-9A-Za-z_-]+|XiaoQiang|Redmi-[0-9A-Za-z_-]+|Xiaomi-[0-9A-Za-z_-]+|TL-[0-9A-Za-z_-]+|Archer[0-9A-Za-z_-]*|Deco[0-9A-Za-z_-]*|HUAWEI-[0-9A-Za-z_-]+|HONOR-[0-9A-Za-z_-]+|RT-[0-9A-Za-z_-]+|ZenWiFi[0-9A-Za-z_-]*|H3C-[0-9A-Za-z_-]+)$/i) != null);
			if (!is_known_router_name)
				continue;
			const eff_vnd = (vnd != 'Unknown') ? vnd :
					(match(hname, /^(TL-|Archer|Deco)/i) ? 'TP-Link' :
					 (match(hname, /^(HUAWEI-|HONOR-)/i) ? 'Huawei' :
					  (match(hname, /^(RT-|ZenWiFi)/i) ? 'ASUS' :
					   (match(hname, /^(MiWiFi-|XiaoQiang|Redmi-|Xiaomi-)/i) ? 'Xiaomi' : 'OEM'))));
			mark_seen_disc(cm);
			push(discovered_neighbors, {
				al_mac: cm,
				vendor: eff_vnd,
				proto: 'l2-generic',
				rx_ifname: port,
				model: hname,
				ip: hm?.ip || '',
				age_sec: 0,
				hint: (eff_vnd == 'TP-Link') ?
					'已识别有线接入的 TP-Link 路由器：可开启配对后按机身“易展”键直连，或切 AP 模式后点右侧“纳入拓扑”' :
					'通用 L2 已识别第三方路由器（私有 Mesh 协议接口已预留）：设为有线 AP / 中继模式并配置相同 Wi-Fi 名称密码后，点右侧“纳入拓扑”即可统一管理并启用 NPU 0x0b 漫游快转'
			});
		}
	}

	/*
	 * Correlate bridge FDB hosts honestly:
	 * 1) Never kidnap un-claimed FDB MACs on a shared LAN port (e.g. behind a switch
	 *    or unmanaged wired AP) onto a child node — child nodes only own clients they
	 *    explicitly report via ZWRT/1905 protocols; all remaining L2 FDB hosts stay
	 *    attached to root_node on their observed bridge port.
	 * 2) Only report physical port speed & 'wired' when a port has a single distinct
	 *    point-to-point device (no switch/AP sharing); on shared ports mark 'lan' with
	 *    speed 0 so clients behind switches/APs never show bogus '有线下挂 · 2.5G'.
	 */
	const global_seen_cli = {};
	for (let n in nodes) {
		for (let c in (n.clients || []))
			global_seen_cli[lc('' + (c.mac || ''))] = true;
	}

	const count_distinct_macs = (mac_list) => {
		const uniq = [];
		for (let m in (mac_list || [])) {
			const cm = lc('' + m);
			if (!length(cm))
				continue;
			let dup = false;
			for (let u in uniq) {
				if (is_same_device_mac(u, cm)) {
					dup = true;
					break;
				}
			}
			if (!dup)
				push(uniq, cm);
		}
		return length(uniq);
	};

	/* Detect whether each wired child node shares its uplink port with foreign FDB MACs */
	for (let n in nodes) {
		if (n.role != 'agent' || n.backhaul_type != 'wired' || !length(n.backhaul_port || ''))
			continue;
		const bp = n.backhaul_port;
		const pmacs = fdb_info.port_to_macs[bp] || [];
		const nmac = lc('' + (n.br_mac || n.al_mac || ''));
		const own_cli = {};
		for (let c in (n.clients || []))
			own_cli[lc('' + (c.mac || ''))] = true;
		let has_foreign = ((port_node_count[bp] || 0) > 1);
		if (!has_foreign) {
			for (let m in pmacs) {
				const cm = lc('' + m);
				if (!length(cm) || own_cli[cm] || (length(nmac) && is_same_device_mac(cm, nmac)))
					continue;
				has_foreign = true;
				break;
			}
		}
		if (has_foreign) {
			n.link_port_shared = true;
			/* For ZWRT agents that reported their own local uplink speed, keep it; otherwise don't lie using master's switch port speed */
			if (n.proto == 'zwrt' && +(n.peer_reported_wired_mbps || 0) > 0) {
				n.link_tx_mbps = +n.peer_reported_wired_mbps;
				n.link_rx_mbps = +n.peer_reported_wired_mbps;
			} else {
				n.link_tx_mbps = 0;
				n.link_rx_mbps = 0;
			}
		} else {
			n.link_port_shared = false;
		}
	}

	const root_node = nodes[0];
	for (let port, macs in fdb_info.port_to_macs) {
		if (!root_node || is_wireless_bridge_port(port))
			continue;
		const pspd = fdb_info.port_speed[port]?.speed || 0;
		const distinct_cnt = count_distinct_macs(macs);
		const is_shared_port = (distinct_cnt > 1) || ((port_node_count[port] || 0) > 0);
		for (let m in macs) {
			const cm = lc('' + m);
			if (global_seen_cli[cm] || is_mesh_infra_mac(cm))
				continue;
			const hm = lan_meta[cm];
			if (!hm || (!hm.ip && !hm.hostname))
				continue;
			global_seen_cli[cm] = true;
			push(root_node.clients, {
				mac: cm,
				ip: hm.ip || '',
				hostname: hm.hostname || '',
				conn_type: is_shared_port ? 'lan' : 'wired',
				ifname: port,
				shared_port: is_shared_port,
				port_speed_mbps: pspd,
				signal: null,
				tx_mbps: is_shared_port ? 0 : pspd,
				rx_mbps: is_shared_port ? 0 : pspd
			});
		}
	}

	const fttr_res = fttr_hal.correlate_and_synthesize(ubus_proxy, state.node_id, nodes, state.cfg.overrides);
	for (let fn in fttr_res.nodes) {
		const nid = lc('' + fn.node_id);
		if (!seen_ids[nid]) {
			const ov = state.cfg.overrides[nid];
			fn.custom_alias = ov?.alias || '';
			fn.oem_name = fn.oem_name || fn.model || '';
			if (ov?.alias)
				fn.alias = ov.alias;
			push(nodes, fn);
			seen_ids[nid] = true;
		}
	}

	return {
		nodes: nodes,
		fttr_info: fttr_res.fttr_info,
		discovered_neighbors: discovered_neighbors,
		rogue_dhcp_alerts: rogue_dhcp_alerts
	};
}

/* ---------------- Air Survey & 4-Brand Concurrent Pairing Orchestration ---------------- */

function trigger_air_survey() {
	if (!access('/usr/libexec/zte-mesh/zte-mesh-survey.uc') || !access('/usr/bin/ucode'))
		return false;
	state.last_survey_mono = mono_time();
	system('/usr/bin/ucode /usr/libexec/zte-mesh/zte-mesh-survey.uc --run >/dev/null 2>&1 &');
	return true;
}

function consume_air_survey() {
	if (!access(SURVEY_JSON_PATH))
		return [];
	let parsed = null;
	try { parsed = json(readfile(SURVEY_JSON_PATH) || '{}'); } catch (e) { parsed = null; }
	if (type(parsed) != 'object' || type(parsed.candidates) != 'array')
		return [];

	if (+(parsed.ts_mono || 0) != state.last_survey_seen_ts) {
		state.last_survey_seen_ts = +(parsed.ts_mono || 0);
		for (let c in parsed.candidates) {
			if (c.candidate_type == 'tplink_easymesh') {
				record_pair_progress(1, 'TP-Link', c.bssid, 'tp_air_wps',
					sprintf('发现 TP-Link 易展无线 WPS 信标 (%s, %ddBm)', c.ssid || c.bssid, +(c.signal || -65)));
			} else if (c.candidate_type == 'zte_easymesh' || c.candidate_type == 'easymesh_std') {
				record_pair_progress(1, c.vendor || 'EasyMesh', c.bssid, 'map_air_wps',
					sprintf('发现 %s EasyMesh 信标 (%s, %ddBm)', c.vendor || '标准', c.ssid || c.bssid, +(c.signal || -65)));
			}
		}
	}

	const sanitized = [];
	for (let c in parsed.candidates) {
		push(sanitized, {
			bssid: c.bssid || '',
			ssid: c.ssid || '',
			band: c.band || '5g',
			freq: +(c.freq || 0),
			signal: +(c.signal || -75),
			vendor: c.vendor || 'Unknown',
			candidate_type: c.candidate_type || '',
			wps_pbc: !!c.wps_pbc
		});
	}
	return sanitized;
}

function close_controller_pair_channels() {
	for (let name in bus_list()) {
		if (name == 'hostapd.zmesh_bh_ap' || index(name, 'hostapd.zmesh_ap_') == 0)
			bus_call(name, 'wps_cancel', {});
	}
}

/* ---------------- ubus Methods Published on zte.mesh ---------------- */

function gen_random_hex16() {
	const fp = open('/dev/urandom', 'r');
	if (fp) {
		const raw = fp.read(16);
		fp.close();
		if (raw && length(raw) >= 16) {
			let hex = '';
			for (let i = 0; i < 16; i++)
				hex += sprintf('%02x', ord(raw, i));
			return hex;
		}
	}
	return sprintf('%08x%08x%08x%08x', mono_time(), time(), 0x5a575254, 0x4d455348);
}

function bootstrap_local_controller(prefer_role, is_tentative_auto) {
	const radios = state.hal.probe_radios();
	const chosen_role = (prefer_role == 'master' || length(radios) == 0) ? 'master' : 'controller';
	const uci = cursor();
	uci.load('zte_mesh');
	if (!uci.get('zte_mesh', 'global'))
		uci.set('zte_mesh', 'global', 'mesh');

	const cur_ssid = uci.get('zte_mesh', 'global', 'ssid') || 'gwrt-mesh';
	const cur_key = uci.get('zte_mesh', 'global', 'key') || '';
	if (cur_ssid == 'ZWRT' && !length(cur_key) && uci.load('wireless')) {
		let best = null;
		uci.foreach('wireless', 'wifi-iface', (s) => {
			if (s.mode != 'ap' || s.disabled == '1' || s.zmesh_managed == '1' || s.isolate == '1')
				return;
			if (s.network && s.network != 'lan')
				return;
			if (!length(s.ssid || ''))
				return;
			if (!best || (length(s.key || '') >= 8 && length(best.key || '') < 8))
				best = s;
		});
		if (best) {
			let base_ssid = '' + best.ssid;
			if (length(base_ssid) > 3 && (substr(base_ssid, length(base_ssid) - 3) == '-5G' || substr(base_ssid, length(base_ssid) - 3) == '_5G'))
				base_ssid = substr(base_ssid, 0, length(base_ssid) - 3);
			uci.set('zte_mesh', 'global', 'ssid', base_ssid);
			if (length(best.key || '') >= 8) {
				uci.set('zte_mesh', 'global', 'key', best.key);
				const enc = (best.encryption in [ 'sae-mixed', 'sae', 'psk2' ]) ? best.encryption : 'sae-mixed';
				uci.set('zte_mesh', 'global', 'encryption', enc);
			}
		}
	}

	if (length(uci.get('zte_mesh', 'global', 'mesh_token') || '') < 16)
		uci.set('zte_mesh', 'global', 'mesh_token', gen_random_hex16());
	if (length(uci.get('zte_mesh', 'global', 'mesh_key') || '') < 8)
		uci.set('zte_mesh', 'global', 'mesh_key', substr(gen_random_hex16(), 0, 24));

	uci.set('zte_mesh', 'global', 'enabled', '1');
	uci.set('zte_mesh', 'global', 'role', chosen_role);
	uci.set('zte_mesh', 'global', 'onboard_state', 'standalone');
	uci.commit('zte_mesh');

	state.auto_bootstrapped = !!is_tentative_auto;
	load_config();
	if (state.role == 'controller')
		apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id], false);
}

function start_wps_pairing(sec, source, prefer_role) {
	const duration = (sec > 0 && sec <= 600) ? sec : 120;
	const pref = '' + (prefer_role || 'auto');
	detect_identity();
	load_config();
	state.pair_conflict_mac = '';
	state.slave_m2_2g_ssid = '';
	state.slave_m2_5g_ssid = '';
	state.pair_progress = [];

	if (pref == 'controller' || pref == 'master') {
		state.auto_bootstrapped = false;
		if (!state.cfg.enabled || (state.role != 'controller' && state.role != 'master'))
			bootstrap_local_controller(pref, false);
		state.pair_mode = 'controller_pair';
	} else if (pref == 'agent') {
		if (state.cfg.enabled && (state.role == 'controller' || state.role == 'master')) {
			return {
				ok: false,
				error: '当前设备已是生效的主控路由，如需改为子路由请先在“Wi-Fi 与组网设置”切换角色'
			};
		}
		state.auto_bootstrapped = false;
		const need_onboard = (!state.cfg.enabled || state.cfg.onboard_state != 'bound' || state.lan_proto == 'static');
		state.pair_mode = need_onboard ? 'agent_onboard' : 'agent_resync';
		if (state.pair_mode == 'agent_onboard')
			set_temp_dhcp_hold(true);
	} else {
		const is_ctrl = state.cfg.enabled && (state.role == 'controller' || state.role == 'master');
		if (is_ctrl) {
			state.auto_bootstrapped = false;
			state.pair_mode = 'controller_pair';
		} else if (state.cfg.onboard_state == 'bound' || state.cfg.role_cfg == 'agent' || state.cfg.role_cfg == 'slave') {
			state.auto_bootstrapped = false;
			const need_onboard = (!state.cfg.enabled || state.cfg.onboard_state != 'bound' || state.lan_proto == 'static');
			state.pair_mode = need_onboard ? 'agent_onboard' : 'agent_resync';
			if (state.pair_mode == 'agent_onboard')
				set_temp_dhcp_hold(true);
		} else if (state.cfg.role_cfg == 'controller' || state.cfg.role_cfg == 'main' || state.cfg.role_cfg == 'master') {
			bootstrap_local_controller(state.cfg.role_cfg, false);
			state.pair_mode = 'controller_pair';
		} else if (has_upstream_wan()) {
			const wan_st = bus_call('network.interface.wan', 'status');
			const is_pppoe = (wan_st?.proto == 'pppoe');
			bootstrap_local_controller('auto', !is_pppoe);
			state.pair_mode = 'controller_pair';
		} else {
			state.auto_bootstrapped = false;
			state.pair_mode = 'agent_onboard';
			set_temp_dhcp_hold(true);
		}
	}

	state.pair_until = mono_time() + duration;
	set_wps_led('blink');
	const rc = sync_transport_config({ pair_sec: duration });

	if (state.pair_timer)
		state.pair_timer.cancel();
	state.pair_timer = uloop.timer(duration * 1000, () => {
		if (!state.onboard_inflight) {
			state.pair_until = 0;
			state.pair_mode = 'idle';
			state.pair_conflict_mac = '';
			state.auto_bootstrapped = false;
			set_temp_dhcp_hold(false);
			close_controller_pair_channels();
			set_wps_led('off');
			sync_transport_config({ pair_sec: 0 });
		}
	});

	if (state.pair_mode == 'controller_pair') {
		ensure_controller_lan_dhcp();

		bus_call('zte.mesh.net', 'i1905_action', { cmd: 'l2_announce' });
		const objs = bus_list();
		if ('hostapd.zmesh_bh_ap' in objs) {
			bus_call('hostapd.zmesh_bh_ap', 'wps_start', {});
		} else {
			for (let name in objs) {
				if (index(name, 'hostapd.zmesh_ap_') == 0)
					bus_call(name, 'wps_start', {});
			}
		}
		if (state.cfg.oem_direct_pair)
			trigger_air_survey();

		record_pair_progress(1, 'ALL', '', 'window_open',
			'已开启跨品牌并发配对窗口：请按下 TP-Link“易展”键、中兴/ZWRT“Mesh/WPS”键，或插线接入 LAN 口完成配网与通用 L2 发现');
	} else if (state.pair_mode == 'agent_onboard') {
		bus_call('zte.mesh.net', 'i1905_action', { cmd: 'l2_onboard_req' });
		bus_call('zte.mesh.net', 'i1905_action', { cmd: 'slave_search', band: 1 });
		record_pair_progress(1, 'ZWRT', state.br_mac, 'agent_search', '正在搜索上级主控路由并请求零接触配网');
	} else if (state.role == 'agent') {
		bus_call('zte.mesh.net', 'i1905_action', { cmd: 'slave_search', band: 0 });
		bus_call('zte.mesh.net', 'i1905_action', { cmd: 'slave_search', band: 1 });
	}

	return {
		ok: true,
		source: source || 'luci',
		role: state.role,
		pair_mode: state.pair_mode,
		pair_remaining: duration,
		l2_ready: !!rc.l2_ready
	};
}

const ubus_methods = {
	status: {
		call: function() {
			detect_identity();
			const snap = assemble_topology_snapshot();
			const net_st = bus_call('zte.mesh.net', 'status') || {};
			const now = mono_time();
			const rem = +(net_st.pair_remaining || ((state.pair_until > now) ? (state.pair_until - now) : 0));
			const guest_rem = (state.guest_expire_mono > now) ? (state.guest_expire_mono - now) : 0;

			return {
				enabled: state.cfg.enabled,
				arch_mode: state.cfg.arch_mode,
				role: state.role,
				onboard_state: state.cfg.onboard_state,
				oem_direct_pair: !!state.cfg.oem_direct_pair,
				wps_gate_1905: !!state.cfg.wps_gate_1905,
				pair_mode: (rem > 0) ? state.pair_mode : 'idle',
				pair_remaining: rem,
				pair_conflict_mac: (rem > 0) ? state.pair_conflict_mac : '',
				pair_progress: state.pair_progress,
				l2_ready: !!net_st.l2_ready,
				lldp_ready: !!net_st.lldp_ready,
				lldp_count: +(net_st.lldp_count || 0),
				diag_remaining: +(net_st.diag_remaining || 0),
				sched_mute_all: state.sched_mute_all,
				sched_mute_guest: state.sched_mute_guest,
				guest_remaining_sec: guest_rem,
				controller_ip: state.controller_ip || state.ip,
				local_node_id: state.node_id,
				has_triband_5gh: has_local_triband_5gh(),
				roam_stats: state.roam_stats,
				fttr: snap.fttr_info,
				discovered_neighbors: snap.discovered_neighbors,
				rogue_dhcp_alerts: snap.rogue_dhcp_alerts,
				protocols: proto_reg.probe_all(ubus_proxy),
				nodes: snap.nodes
			};
		}
	},

	wps_press: {
		args: { source: 'button', seconds: 120, prefer_role: 'auto' },
		call: function(req) {
			return start_wps_pairing(
				+(req.args?.seconds || 120),
				req.args?.source || 'button',
				req.args?.prefer_role || 'auto'
			);
		}
	},

	wps_long_press: {
		args: { source: 'button' },
		call: function() {
			if (state.role == 'agent' && state.cfg.onboard_state == 'bound') {
				restore_network_backup(true);
				load_config();
				set_wps_led('solid5s');
				return { ok: true, action: 'unbound_to_standalone' };
			}
			state.pair_until = 0;
			state.pair_mode = 'idle';
			state.pair_conflict_mac = '';
			state.auto_bootstrapped = false;
			set_temp_dhcp_hold(false);
			close_controller_pair_channels();
			set_wps_led('off');
			sync_transport_config({ pair_sec: 0 });
			return { ok: true, action: 'pair_window_closed' };
		}
	},

	stop_pair: {
		call: function() {
			state.pair_until = 0;
			state.pair_mode = 'idle';
			state.pair_conflict_mac = '';
			state.auto_bootstrapped = false;
			set_temp_dhcp_hold(false);
			close_controller_pair_channels();
			set_wps_led('off');
			return sync_transport_config({ pair_sec: 0 });
		}
	},

	oem_sniff: {
		args: { seconds: 30 },
		call: function(req) {
			let sec = +(req.args?.seconds || 30);
			if (sec < 5) sec = 5;
			if (sec > 300) sec = 300;
			state.diag_until = mono_time() + sec;
			const rc = sync_transport_config({ diag_sec: sec });
			trigger_air_survey();
			return {
				ok: !!rc.ok,
				diag_remaining: sec
			};
		}
	},

	diag_status: {
		call: function() {
			const dump = bus_call('zte.mesh.net', 'diag_dump') || {};
			const air = consume_air_survey();
			return {
				ok: true,
				active: !!dump.active,
				remaining_sec: +(dump.remaining_sec || 0),
				entries: (type(dump.entries) == 'array') ? dump.entries : [],
				air_candidates: air,
				pair_progress: state.pair_progress
			};
		}
	},

	unbind: {
		call: function() {
			restore_network_backup(true);
			load_config();
			set_wps_led('off');
			return { ok: true };
		}
	},

	on_l2_event: {
		args: { event: '', src_mac: '', rx_ifname: '', payload: '' },
		call: function(req) {
			const ev = req.args?.event || '';
			const smac = '' + (req.args?.src_mac || '');
			let pkt = {};
			try { pkt = json(req.args?.payload || '{}'); } catch (e) { pkt = {}; }

			if (ev == 'onboard_offer_verified') {
				record_pair_progress(2, 'ZWRT', smac, 'zml2_offer', '已验证主控 DH 签名加密配网包，正在切换桥接子路由');
				apply_agent_network(pkt, smac, req.args.rx_ifname);
			} else if (ev == 'onboard_offered') {
				record_pair_progress(2, 'ZWRT', smac, 'zml2_offered', sprintf('已向 ZWRT 子路由 (%s) 下发零接触配网包', smac));
			} else if (ev == 'onboard_ack') {
				state.pair_until = 0;
				state.pair_mode = 'idle';
				state.auto_bootstrapped = false;
				close_controller_pair_channels();
				set_wps_led('solid5s');
				record_pair_progress(3, 'ZWRT', smac, 'zml2_ack', sprintf('ZWRT 子路由 (%s) 配网握手确认完成', smac));
			} else if (ev == 'wsc_pair_progress') {
				const vnd = pkt.vendor || '1905';
				record_pair_progress(1, vnd, smac, 'wsc_m1_rx',
					sprintf('收到 %s 子路由 (%s) WSC M1 配网请求，正在协商密钥', vnd, pkt.model || smac));
			} else if (ev == 'wsc_m8_sent') {
				const vnd = pkt.vendor || 'TP-Link';
				persist_enrolled_peer(smac, vnd, vnd == 'TP-Link' ? 'tplink-easymesh' : 'easymesh', pkt.model || '');
				record_pair_progress(2, vnd, smac, 'wsc_m8_tx',
					sprintf('已通过 8 步 WSC M8 向 %s (%s) 下发 %d 组前传/回程加密凭据', vnd, pkt.model || smac, +(pkt.creds || 1)));
			} else if (ev == 'wsc_m8_done') {
				const vnd = pkt.vendor || 'TP-Link';
				persist_enrolled_peer(smac, vnd, vnd == 'TP-Link' ? 'tplink-easymesh' : 'easymesh', pkt.model || '');
				set_wps_led('solid5s');
				record_pair_progress(3, vnd, smac, 'wsc_done',
					sprintf('%s 原厂子路由 (%s) 已确认应用配置 (WSC_Done)，正在上线同步拓扑', vnd, pkt.model || smac));
			} else if (ev == 'wsc_peer_enrolled') {
				const vnd = pkt.vendor || 'ZTE';
				const proto = (vnd == 'TP-Link') ? 'tplink-easymesh' : (vnd == 'ZTE' ? 'zte-1905' : 'easymesh');
				persist_enrolled_peer(smac, vnd, proto, pkt.model || '');
				if (vnd != 'TP-Link') {
					set_wps_led('solid5s');
					record_pair_progress(3, vnd, smac, 'wsc_m2_enrolled',
						sprintf('%s 原厂子路由 (%s) 已完成 WSC 自动配网并记入免按键续约白名单', vnd, pkt.model || smac));
				}
			} else if (ev == 'wsc_m1_blocked') {
				record_pair_progress(-1, pkt.vendor || '1905', smac, 'wsc_blocked',
					sprintf('已拦截未开启配对窗口时的陌生设备 (%s) WSC M1 凭据请求', smac));
			} else if (ev == 'rogue_dhcp_detected') {
				if (pkt.kind != 'dhcp_offer' && state.cfg?.enrolled?.[sanitize_hex_mac(smac)]) {
					/* Paired EasyMesh RE stopped dhcps; ignore fallback-IP ARP probe replies */
				} else {
					const fdb_i = read_bridge_fdb_info();
					const rport = fdb_i.mac_to_port[lc(smac)] || req.args?.rx_ifname || 'br-lan';
					record_pair_progress(-1, pkt.vendor || 'OEM', smac, 'rogue_dhcp',
						sprintf('端口 %s 检测到 %s (%s) 广播冲突网关 %s，网线疑似误插在对方 LAN 口，请检查接线或切换 AP 模式',
							rport, pkt.vendor || '第三方路由', smac, pkt.rogue_ip || ''));
				}
			} else if (ev == 'established_ctrl_seen' &&
				   (state.auto_bootstrapped || (state.cfg.role_cfg == 'auto' && !has_upstream_wan())) &&
				   !has_active_bound_peers()) {
				const rem = state.pair_until - mono_time();
				const uci = cursor();
				uci.load('zte_mesh');
				uci.set('zte_mesh', 'global', 'enabled', '0');
				uci.set('zte_mesh', 'global', 'role', 'auto');
				uci.set('zte_mesh', 'global', 'onboard_state', 'unconfigured');
				uci.commit('zte_mesh');
				state.auto_bootstrapped = false;
				state.last_wireless_sig = '';
				close_controller_pair_channels();
				teardown_managed_wireless();
				state.role = 'unconfigured';
				state.cfg.enabled = false;
				state.cfg.onboard_state = 'unconfigured';
				state.pair_mode = pkt?.auto_wired ? 'idle' : 'agent_onboard';
				if (!pkt?.auto_wired)
					set_temp_dhcp_hold(true);
				sync_transport_config({ pair_sec: pkt?.auto_wired ? 0 : (rem > 15 ? rem : 90) });
				bus_call('zte.mesh.net', 'i1905_action', { cmd: 'l2_onboard_req' });
			} else if (ev == 'controller_conflict') {
				state.pair_conflict_mac = smac;
			} else if (ev == 'wsc_m2_applied' && state.role == 'agent' && type(pkt) == 'object') {
				if (state.cfg.onboard_state == 'bound' && state.cfg.arch_mode == 'zwrt_hybrid' &&
				    length(state.cfg.controller_id || '') == 12)
					return { ok: true };
				if (!pkt.teardown && !pkt.is_backhaul && length(pkt.ssid || '') > 0) {
					const uci = cursor();
					uci.load('zte_mesh');
					uci.set('zte_mesh', 'global', 'enabled', '1');
					if (+(pkt.slot || 0) == 0) {
						if (pkt.band == '2g')
							state.slave_m2_2g_ssid = pkt.ssid;
						else
							state.slave_m2_5g_ssid = pkt.ssid;

						if (length(state.slave_m2_2g_ssid) > 0 && length(state.slave_m2_5g_ssid) > 0 &&
						    state.slave_m2_2g_ssid != state.slave_m2_5g_ssid) {
							uci.set('zte_mesh', 'global', 'smart_connect', '0');
							uci.set('zte_mesh', 'global', 'ssid', state.slave_m2_2g_ssid);
							if (index(state.slave_m2_5g_ssid, state.slave_m2_2g_ssid) == 0) {
								const sfx = substr(state.slave_m2_5g_ssid, length(state.slave_m2_2g_ssid));
								if (match(sfx, /^[\x21-\x7e]{1,8}$/))
									uci.set('zte_mesh', 'global', 'essid_suffix', sfx);
							}
						} else {
							uci.set('zte_mesh', 'global', 'ssid', pkt.ssid);
						}
						uci.set('zte_mesh', 'global', 'key', pkt.key || '');
						uci.set('zte_mesh', 'global', 'encryption', pkt.encryption || 'psk2');
					}
					uci.commit('zte_mesh');
					load_config();
					apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id], false);
				}
			} else if (ev == 'slave_radio_cfg' && state.role == 'agent' && type(pkt) == 'object') {
				const b = (pkt.band == '5g') ? 'band_5g' : 'band_2g';
				const sec = `node_${sanitize_uci_sec(state.node_id)}`;
				const uci = cursor();
				uci.load('zte_mesh');
				uci.set('zte_mesh', sec, 'node');
				uci.set('zte_mesh', sec, 'node_id', state.node_id);
				if (pkt.channel > 0)
					uci.set('zte_mesh', sec, `${b}_channel`, '' + pkt.channel);
				if (pkt.txpower > 0)
					uci.set('zte_mesh', sec, `${b}_txpower`, '' + pkt.txpower);
				uci.commit('zte_mesh');
				load_config();
				apply_local_wireless(state.cfg, state.cfg.overrides[state.node_id], false);
			} else if (ev == 'slave_cmd' && state.role == 'agent') {
				if (pkt.cmd == 'reboot')
					system('/sbin/reboot >/dev/null 2>&1 &');
				else if (pkt.cmd == 'led_on')
					set_panel_leds(true);
				else if (pkt.cmd == 'led_off')
					set_panel_leds(false);
			}
			return { ok: true };
		}
	},

	on_frame: {
		args: { src_ip: '', pair_mode: false, payload: '' },
		call: function(req) {
			let pkt;
			try { pkt = json(req.args.payload); } catch (e) { return { ok: false }; }
			if (type(pkt) != 'object' || pkt.node_id == state.node_id)
				return { ok: true };

			if (pkt.type == 'pair_req') {
				if ((state.role == 'controller' || state.role == 'master') && req.args.pair_mode) {
					bus_call('zte.mesh.net', 'send', {
						dst_ip: req.args.src_ip,
						payload: sprintf('%J', {
							type: 'pair_offer',
							node_id: state.node_id,
							token: state.cfg.mesh_token,
							profile: state.cfg
						})
					});
				}
				return { ok: true };
			}
			if (pkt.type == 'pair_offer') {
				if (state.role != 'controller' && state.role != 'master' && req.args.pair_mode) {
					apply_agent_network({
						token: pkt.token,
						controller_id: pkt.node_id,
						controller_ip: req.args.src_ip,
						ver: 1,
						profile: pkt.profile
					}, pkt.node_id, 'br-lan');
				}
				return { ok: true };
			}

			if (req.args.pair_mode)
				return { ok: false };

			if ((pkt.type == 'beacon' || pkt.type == 'report_ack') && state.role == 'agent') {
				state.controller_id = pkt.node_id;
				state.controller_ip = req.args.src_ip;
				confirm_agent_onboarding();
				check_backhaul_loop_guard();
				if (type(pkt.rrm_nr) == 'array')
					apply_rrm_neighbors(pkt.rrm_nr);
				if (state.pending_cfg_ver > state.acked_cfg_ver) {
					state.acked_cfg_ver = state.pending_cfg_ver;
					state.tx_status = 'synced';
					unlink(WIRELESS_PENDING_SENTINEL);
					if (state.rollback_timer)
						state.rollback_timer.cancel();
				}
			} else if (pkt.type == 'report' && (state.role == 'controller' || state.role == 'master')) {
				const now = mono_time();
				const pid = lc('' + pkt.node_id);
				const first_or_pending = (!state.peers[pid] || pkt.tx_status == 'applying');
				pkt.ip = req.args.src_ip;
				pkt.last_seen = now;
				pkt.online = true;
				for (let oid, opeer in state.peers) {
					if (oid == pid)
						continue;
					if ((length(pkt.ip) > 0 && opeer.ip == pkt.ip) ||
					    is_same_device_mac(opeer.br_mac || '', pkt.br_mac || ''))
						delete state.peers[oid];
				}
				const ov = state.cfg.overrides[pid];
				if (ov?.alias) pkt.alias = ov.alias;
				if (type(pkt.clients) == 'array') {
					for (let c in pkt.clients) {
						const m = lc('' + (c?.mac ?? ''));
						if (!is_valid_mac_colon(m))
							continue;
						const prev = state.client_owner[m];
						if ((prev && prev.node_id != pkt.node_id) || state.local_clients[m]) {
							delete state.local_clients[m];
							npu_roam_flush(m, 'br-lan', false);
							if (prev && prev.node_id != state.node_id && prev.node_id != pkt.node_id)
								broadcast_roam_notify(m, pkt.node_id, c?.ifname || '');
						}
						state.client_owner[m] = { node_id: pkt.node_id, ifname: '' + (c?.ifname || ''), ts: now };
					}
				}
				state.peers[pid] = pkt;

				if (first_or_pending && length(req.args.src_ip || '') > 0) {
					bus_call('zte.mesh.net', 'send', {
						dst_ip: req.args.src_ip,
						payload: sprintf('%J', {
							type: 'report_ack',
							node_id: state.node_id,
							ts: now
						})
					});
				}
			} else if (pkt.type == 'roam_notify') {
				const m = lc('' + (pkt.sta_mac ?? ''));
				const owner = '' + (pkt.owner_id || pkt.node_id || '');
				if (is_valid_mac_colon(m) && length(owner) > 0 && owner != state.node_id) {
					const prev = state.client_owner[m];
					if (!prev || prev.node_id != owner || state.local_clients[m]) {
						delete state.local_clients[m];
						state.client_owner[m] = { node_id: owner, ifname: '' + (pkt.ifname || ''), ts: mono_time() };
						npu_roam_flush(m, 'br-lan', false);
					}
				}
			} else if (pkt.type == 'cfg_push' && state.role == 'agent' && pkt.profile) {
				if (length(state.controller_id) == 12 && length(pkt.controller_id || '') == 12 &&
				    sanitize_hex_mac(pkt.controller_id) != state.controller_id)
					return { ok: false };
				state.pending_cfg_ver = +pkt.ver;
				const uci = cursor();
				if (uci.load('zte_mesh')) {
					persist_agent_profile_uci(uci, pkt.profile);
					uci.commit('zte_mesh');
					load_config();
				}
				const my_ov = pkt.profile.overrides?.[state.node_id] || state.cfg.overrides[state.node_id] || {};
				apply_local_wireless(state.cfg, my_ov, true);
			} else if (pkt.type == 'node_cmd' && pkt.target == state.node_id) {
				if (pkt.cmd == 'reboot')
					system('/sbin/reboot >/dev/null 2>&1 &');
				else if (pkt.cmd == 'led_on')
					set_panel_leds(true);
				else if (pkt.cmd == 'led_off')
					set_panel_leds(false);
				else if (pkt.cmd == 'locate')
					locate_panel_leds(5);
			}
			return { ok: true };
		}
	},

	roam_flush: {
		args: { mac: '', ifname: '', all_backhaul: false },
		call: function(req) {
			const m = lc('' + (req.args?.mac ?? ''));
			const ifn = '' + (req.args?.ifname ?? '');
			const all_bh = !!req.args?.all_backhaul;
			const rc = npu_roam_flush(m, ifn, all_bh);
			if (!all_bh && is_valid_mac_colon(m))
				broadcast_roam_notify(m, state.node_id, ifn);
			return rc;
		}
	},

	sync_all: {
		call: function() {
			detect_identity();
			load_config();
			push_config_to_agents();
			return { ok: true };
		}
	},

	enroll_ext_ap: {
		args: { mac: '', vendor: '', model: '', proto: '' },
		call: function(req) {
			const mac_lc = lc(trim('' + (req.args?.mac ?? '')));
			if (!is_valid_mac_colon(mac_lc))
				return { ok: false, error: 'MAC 地址格式无效' };
			const vnd = trim('' + (req.args?.vendor ?? '')) || l2_gen.classify_oui(mac_lc);
			const mdl = trim('' + (req.args?.model ?? '')) || (vnd + ' 通用 L2 节点');
			const proto = 'ext-ap';
			const ok = persist_enrolled_peer(mac_lc, vnd == 'Unknown' ? 'OEM' : vnd, proto, mdl);
			if (ok) {
				record_pair_progress(3, vnd == 'Unknown' ? 'OEM' : vnd, mac_lc, 'ext_ap_enrolled',
					sprintf('已将通用 L2 第三方节点 (%s / %s) 纳入 ZWRT 拓扑与 NPU 0x0b 横向漫游协同', mdl, mac_lc));
			}
			return { ok: ok, mac: mac_lc, proto: proto };
		}
	},

	node_action: {
		args: { target: '', cmd: '', onu_id: -1 },
		call: function(req) {
			const t = lc('' + (req.args?.target ?? ''));
			const cmd = '' + (req.args?.cmd ?? '');

			if (cmd == 'remove_node') {
				if (!length(t) || t == state.node_id)
					return { ok: false, error: '无法删除本机主控节点' };

				/* 1. Delete any persisted per-node override AND enrolled whitelist entry in zte_mesh (S2-PRE-16) */
				const uci = cursor();
				if (uci.load('zte_mesh')) {
					const del_secs = [];
					const sec_direct = `node_${sanitize_uci_sec(t)}`;
					const enr_direct = `enr_${sanitize_uci_sec(t)}`;
					uci.foreach('zte_mesh', 'node', (s) => {
						const sid = lc('' + (s.node_id || s['.name'] || ''));
						if (s['.name'] == sec_direct || sid == t)
							push(del_secs, s['.name']);
					});
					uci.foreach('zte_mesh', 'enrolled', (s) => {
						const sid = sanitize_hex_mac(s.node_id || s.mac || s['.name'] || '');
						if (s['.name'] == enr_direct || sid == t)
							push(del_secs, s['.name']);
					});
					if (length(del_secs) > 0) {
						for (let sn in del_secs)
							uci.delete('zte_mesh', sn);
						uci.commit('zte_mesh');
					}
				}

				/* 2. FTTR slave ONU cleanup */
				if (index(t, 'fttr-') == 0) {
					const sn_uc = uc(substr(t, 5));
					const fuci = cursor();
					if (length(sn_uc) > 0 && fuci.load('zte_fttr')) {
						const fdel = [];
						fuci.foreach('zte_fttr', 'onu', (s) => {
							if (uc('' + (s.sn || '')) == sn_uc)
								push(fdel, s['.name']);
						});
						if (length(fdel) > 0) {
							for (let fn in fdel)
								fuci.delete('zte_fttr', fn);
							fuci.commit('zte_fttr');
						}
					}
					bus_call('zte.fttr', 'reload');
					load_config();
					return { ok: true };
				}

				/* 3. ZWRT L3 peer + 1905.1/LLDP peer table + zmesh_bh_ap STA kick + caches cleanup */
				const old_peer = state.peers[t];
				const old_enr = state.cfg.enrolled?.[t];
				const old_mac = lc('' + (old_peer?.br_mac || old_peer?.al_mac || old_enr?.mac || format_colon_mac(t) || ''));
				if (old_peer)
					delete state.peers[t];
				if (state.cfg.enrolled)
					delete state.cfg.enrolled[t];
				delete state.i1905_radio_pushed[t];
				delete state.i1905_blocked_macs[t];
				if (state.peer_port_cache && length(old_mac))
					delete state.peer_port_cache[old_mac];
				for (let cm, owner in state.client_owner) {
					if (lc('' + (owner?.node_id || '')) == t)
						delete state.client_owner[cm];
				}
				const mac_colon = is_valid_mac_colon(old_mac) ? old_mac : format_colon_mac(t);
				if (length(mac_colon) == 17) {
					bus_call('zte.mesh.net', 'i1905_action', { cmd: 'forget_peer', dst_mac: mac_colon });
					const bh_sta = find_matching_bh_sta(mac_colon);
					if (bh_sta?.mac) {
						bus_call('hostapd.zmesh_bh_ap', 'del_client', {
							addr: bh_sta.mac,
							reason: 3,
							deauth: true,
							ban_time: 10000
						});
						delete state.bh_ap_stas[bh_sta.mac];
					}
				}

				load_config();
				return { ok: true };
			}

			if (index(t, 'fttr-') == 0 || cmd in [ 'reboot_onu', 'isolate_onu', 'unisolate_onu' ]) {
				const oid = +(req.args?.onu_id ?? -1);
				const fcmd = (cmd == 'reboot') ? 'reboot_onu' : cmd;
				if (oid >= 0)
					return bus_call('zte.fttr', 'action', { onu_id: oid, cmd: fcmd }) || { ok: false };
				return { ok: false, error: '无效的 FTTR ONU ID' };
			}

			if (t == state.node_id) {
				if (cmd == 'locate')
					locate_panel_leds(5);
				else if (cmd == 'led_on')
					set_panel_leds(true);
				else if (cmd == 'led_off')
					set_panel_leds(false);
				else if (cmd == 'reboot')
					system('/sbin/reboot >/dev/null 2>&1 &');
				return { ok: true };
			}

			const peer = state.peers[t];
			if (peer) {
				if (cmd == 'led_on') peer.light_state = 1;
				else if (cmd == 'led_off') peer.light_state = 0;
				return bus_call('zte.mesh.net', 'send', {
					dst_ip: peer.ip || '239.255.76.15',
					payload: sprintf('%J', { type: 'node_cmd', target: t, cmd: cmd })
				}) || { ok: false };
			}

			const mac_colon = format_colon_mac(t);
			if (length(mac_colon) == 17) {
				if (cmd == 'reboot')
					return bus_call('zte.mesh.net', 'i1905_action', { cmd: 'zte_reboot', dst_mac: mac_colon }) || { ok: false };
				if (cmd == 'led_on' || cmd == 'locate')
					return bus_call('zte.mesh.net', 'i1905_action', { cmd: 'zte_light_on', dst_mac: mac_colon }) || { ok: false };
				if (cmd == 'led_off')
					return bus_call('zte.mesh.net', 'i1905_action', { cmd: 'zte_light_off', dst_mac: mac_colon }) || { ok: false };
			}
			return { ok: false, error: '未找到目标节点' };
		}
	},

	open_pair_window: {
		args: { seconds: 120 },
		call: function(req) {
			return start_wps_pairing(+(req.args?.seconds || 120), 'luci');
		}
	},

	reload: {
		args: { meta_only: false },
		call: function(req) {
			detect_identity();
			load_config();
			if (req?.args?.meta_only)
				return { ok: true };
			if (state.cfg.enabled)
				push_config_to_agents();
			else
				teardown_managed_wireless();
			return { ok: true };
		}
	}
};

detect_identity();
recover_pending_rollback();
load_config();
if (state.cfg.enabled && (state.role == 'controller' || state.role == 'master'))
	ensure_controller_lan_dhcp();
if (_ubus_conn)
	_ubus_conn.publish('zte.mesh', ubus_methods);

function periodic_tick() {
	const now = mono_time();
	const prev_ip = state.ip;
	detect_identity();
	if (state.ip != prev_ip && state.ip != '0.0.0.0') {
		sync_transport_config({ rebind: true });
		if (state.role == 'agent' && state.lan_proto == 'dhcp')
			system('/etc/init.d/dropbear reload >/dev/null 2>&1 &');
	}

	const net_st = bus_call('zte.mesh.net', 'status');
	const cur_tier = compute_role_tier();
	if (!state.net_configured || cur_tier != state.last_role_tier ||
	    (type(net_st) == 'object' && !net_st.has_token && length(state.cfg.mesh_token || '') > 0))
		sync_transport_config();

	/* Poll asynchronous air survey during active 120s pairing or diagnostic sniff window */
	if (state.pair_mode == 'controller_pair' && now < state.pair_until && state.cfg.oem_direct_pair) {
		consume_air_survey();
		if ((now - state.last_survey_mono) >= 20)
			trigger_air_survey();
	} else if (now < state.diag_until) {
		consume_air_survey();
	}

	if (evaluate_schedules() && state.cfg.enabled)
		push_config_to_agents();

	prune_roam_caches();
	check_backhaul_loop_guard();

	if (access(NET_PENDING_SENTINEL) && state.ip != '0.0.0.0') {
		bus_call('zte.mesh.net', 'send', {
			dst_ip: state.controller_ip || '239.255.76.15',
			payload: sprintf('%J', build_self_report())
		});
	}

	if (state.cfg.enabled) {
		if (state.role == 'controller' || state.role == 'master') {
			const self_rep = build_self_report();
			const cluster_nr = aggregate_cluster_rrm(self_rep);
			if (state.role == 'controller')
				apply_rrm_neighbors(cluster_nr);
			bus_call('zte.mesh.net', 'send', {
				dst_ip: '239.255.76.15',
				payload: sprintf('%J', {
					type: 'beacon',
					node_id: state.node_id,
					rrm_nr: cluster_nr,
					ts: now
				})
			});
			sync_i1905_child_overrides(false);
		} else if (state.role == 'agent') {
			bus_call('zte.mesh.net', 'send', {
				dst_ip: state.controller_ip || '239.255.76.15',
				payload: sprintf('%J', build_self_report())
			});
		}
	}
	uloop.timer(2500, periodic_tick);
}

uloop.timer(1000, periodic_tick);
uloop.run();
