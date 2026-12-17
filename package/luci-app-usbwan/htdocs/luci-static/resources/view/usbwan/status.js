'use strict';
'require view';
'require ui';
'require poll';
'require usbwan.api as api';

function val(v, fallback) {
	if (v === null || v === undefined || v === '')
		return fallback === undefined ? '—' : fallback;
	if (v === true) return '是';
	if (v === false) return '否';
	return String(v);
}

function mono(v, fallback) {
	// Keep this as text: callers concatenate mono() with other strings, and a
	// DOM node would render as "[object HTMLSpanElement]".
	return val(v, fallback);
}

function pill(text, cls) {
	var color = cls === 'ok' ? '#1a7f37' : (cls === 'bad' ? '#cf222e' : (cls === 'warn' ? '#9a6700' : '#57606a'));
	var bg = cls === 'ok' ? '#dafbe1' : (cls === 'bad' ? '#ffebe9' : (cls === 'warn' ? '#fff8c5' : '#eaeef2'));
	return E('span', {
		'style': 'display:inline-block;padding:1px 8px;border-radius:10px;font-size:12px;color:' + color + ';background:' + bg + ';'
	}, text);
}

function table(rows, headings) {
	var kids = [];
	if (headings) {
		kids.push(E('tr', {}, headings.map(function(h) {
			return E('th', { 'style': 'text-align:left;padding:4px 8px;border-bottom:1px solid #d0d7de;' }, h);
		})));
	}
	rows.forEach(function(r) {
		kids.push(E('tr', {}, r.map(function(c) {
			return E('td', { 'style': 'padding:4px 8px;border-bottom:1px solid #eaeef2;vertical-align:top;' }, c);
		})));
	});
	return E('table', { 'style': 'border-collapse:collapse;width:100%;font-size:13px;' }, E('tbody', {}, kids));
}

function card(title, body, note) {
	return E('div', { 'class': 'cbi-section', 'style': 'margin-bottom:16px;' }, [
		E('h3', { 'style': 'margin:0 0 8px 0;' }, title),
		note ? E('p', { 'style': 'color:#57606a;font-size:12px;margin:0 0 8px 0;' }, note) : '',
		body
	]);
}

function kv(rows) {
	return table(rows.map(function(r) {
		return [ E('span', { 'style': 'color:#57606a;' }, r[0]), r[1] ];
	}));
}

function fmtTime(ts) {
	if (!ts) return '—';
	var n = Number(ts);
	if (!isFinite(n) || n <= 0) return '—';
	var d = new Date(n * 1000);
	function p(x) { return x < 10 ? '0' + x : '' + x; }
	return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' +
		p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
}

function fmtKb(v) {
	var n = Number(v);
	if (!isFinite(n) || n <= 0) return '—';
	if (n >= 1048576) return (n / 1048576).toFixed(2) + ' GiB';
	if (n >= 1024) return (n / 1024).toFixed(1) + ' MiB';
	return n + ' KiB';
}

function stateBadge(ok, textOk, textNo) {
	return ok ? pill(textOk || 'PASS', 'ok') : pill(textNo || 'FAIL', 'bad');
}

function checkTable(diag) {
	var c = (diag && diag.checks) || {};
	var items = [
		[ '设备存在', c.device_present ],
		[ 'Carrier 载波', c.carrier ],
		[ 'DHCP IPv4', c.dhcp_ipv4 ],
		[ '默认路由', c.default_route ],
		[ 'ping 网关', c.gateway_ping ],
		[ 'ping 223.5.5.5', c.uplink_ping ],
		[ 'DNS 解析', c.dns ],
		[ 'NAT', c.nat_ok ],
		[ '全链路', c.all_passed ]
	];
	var rows = items.map(function(it) {
		return [ it[0], stateBadge(!!it[1]), '' ];
	});
	// Add useful diagnostic details alongside the checks.
	rows[0][2] = val(diag.ifname, '—');
	rows[2][2] = 'IPv4 ' + val(diag.interface && diag.interface.ipv4, '—');
	rows[3][2] = 'metric ' + val(diag.interface && diag.interface.route_metric, '—') +
		' · gw ' + val(diag.interface && diag.interface.gateway, '—');
	rows[6][2] = val(c.dns_name, 'domain') + ' · rc=' + val(c.dns_rc, '—');
	rows[7][2] = 'zone masq=' + val(c.nat_zone_masq, '—') + ' · active=' + val(c.nat_active, '—');
	return table(rows, [ '检查项', '结果', '详情' ]);
}

function renderProbeCards(probe) {
	var out = [];
	if (!probe || probe.ok === false) {
		out.push(card('探测报告', E('p', { 'style': 'color:#cf222e;' }, '探测失败：' + val(probe && probe.error, '未知错误'))));
		return out;
	}
	var soc = probe.soc || {}, k = probe.kernel || {}, fw = probe.firewall || {};
	var pm = probe.package_manager || {}, luci = probe.luci || {}, off = probe.offload || {};
	var usb = probe.usb || {}, res = probe.resources || {}, ovr = probe.compile_overrides || {};
	if (luci.family === 'lua' || luci.resource_views === false) {
		out.push(E('div', { 'style': 'padding:8px 12px;background:#fff8c5;border:1px solid #d4a72c;border-radius:4px;margin-bottom:12px;' },
			'检测到传统 Lua LuCI / 无资源视图：本页依赖现代 LuCI 资源视图；请确认固件含 ucode LuCI（rpcd/CLI 探测仍可用）。'));
	}
	out.push(card('硬件与内核探测', kv([
		[ 'SoC compatible', mono(soc.compatible) ],
		[ '设备树 model', val(soc.model, '—') ],
		[ 'target', mono(soc.target) + ' · board ' + val(soc.board, '—') + ' · arch ' + val(soc.arch, '—') ],
		[ '系统版本', val(soc.release, '—') + ' · ' + val(soc.description, '—') ],
		[ 'CPU', val(soc.cpu_model, '—') + ' × ' + val(soc.cpu_cores, '—') ],
		[ '内核', mono(k.release) + '（' + val(k.family, '—') + '） · ' + val(k.usb_layout, '—') + (k.forced ? ' · 编译强制' : '') ]
	])));
	out.push(card('平台探测（防火墙 / 包管理 / LuCI / 加速）', kv([
		[ '防火墙后端', mono(fw.backend) + '（探测=' + val(fw.detected) + '，强制=' + (fw.forced ? '是' : '否') +
			'，fw4=' + (fw.fw4 ? '有' : '无') + '，fw3=' + (fw.fw3 ? '有' : '无') +
			'，nft=' + (fw.nft ? '有' : '无') + '，iptables=' + (fw.iptables ? '有' : '无') + '）' ],
		[ 'dnsmasq 关键字冲突', fw.dnsmasq_conflict ? pill('冲突：' + val(fw.dnsmasq_conflict_keyword), 'bad') : pill('无', 'ok') ],
		[ '包管理器', mono(pm.name) + '（探测=' + val(pm.detected) + '，强制=' + (pm.forced ? '是' : '否') +
			'，apk=' + (pm.apk ? '有' : '无') + '，opkg=' + (pm.opkg ? '有' : '无') + '）' ],
		[ 'LuCI', mono(luci.family) + '（探测=' + val(luci.detected) + '，主题=' + val(luci.theme) +
			'，ucode=' + (luci.ucode ? '有' : '无') + '，lua=' + (luci.lua ? '有' : '无') +
			'，资源视图=' + (luci.resource_views ? '有' : '无') + '，强制=' + (luci.forced ? '是' : '否') + '）' ],
		[ 'Flow offloading', '可用=' + (off.flow_offloading_available ? '是' : '否') +
			'（' + val(off.flow_offloading_kind, '未知') + '） · 开启=' + (off.flow_offloading_enabled ? '是' : '否') +
			' · HW=' + (off.flow_offloading_hw_enabled ? '是' : '否') ],
		[ 'FullCone NAT', '可用=' + (off.fullcone_available ? '是' : '否') + ' · UCI 开启=' + (off.fullcone_enabled ? '是' : '否') ]
	])));
	var drvRows = (Array.isArray(usb.drivers) ? usb.drivers : []).map(function(d) {
		var cls = d.available ? 'ok' : 'bad';
		return [ mono(d.label || d.module), mono(d.module), mono(d.package || '—'), pill(val(d.status, d.available ? 'available' : 'missing'), cls) ];
	});
	out.push(card('USB 网卡驱动探测', table(drvRows, [ '功能', '内核模块', '软件包', '状态' ]),
		'usable=已加载/内建/模块存在；实际绑定以 USB 设备接口探测为准。'));
	var ifaces = Array.isArray(usb.interfaces) ? usb.interfaces : [];
	out.push(card('USB 网络接口与设备', E('div', {}, [
		E('p', { 'style': 'margin:0 0 6px 0;font-size:12px;color:#57606a;' },
			'默认候选：' + val(usb.candidate, 'usb0') + '（present=' + (usb.candidate_present ? '是' : '否') +
			'；配置=' + val(usb.config_ifname, 'usb0') + ' / ' + val(usb.config_iface, 'usbwan') + '）'),
		ifaces.length ? table(ifaces.map(function(i) {
			return [ mono(i.name), mono(i.driver), i.carrier === true ? pill('carrier=1', 'ok') :
				(i.carrier === false ? pill('carrier=0', 'bad') : pill('carrier=?', 'warn')),
				mono(i.mac), val(i.operstate, '—'), val(i.speed, '—') + ' Mbps' ];
		}), [ '接口', '驱动', '载波', 'MAC', '状态', '速率' ]) : E('p', { 'style': 'color:#57606a;' }, '未检测到 USB 网络接口（请插入手机 USB 共享/网卡后刷新探测）'),
		(Array.isArray(usb.devices) && usb.devices.length) ? E('div', { 'style': 'margin-top:8px;' },
			table(usb.devices.map(function(d) {
				return [ mono(d.id), mono(d.vendor + ':' + d.product_id), val(d.product, '—'), val(d.busnum, '—') + ':' + val(d.devnum, '—') ];
			}), [ 'USB 设备', 'VID:PID', '产品', '总线:设备' ])) : ''
	])));
	out.push(card('资源探测（RAM / Swap / Overlay / tmp）', kv([
		[ '内存', fmtKb(res.mem_available_kb) + ' 可用 / ' + fmtKb(res.mem_total_kb) + ' 总计' ],
		[ 'Swap', fmtKb(res.swap_free_kb) + ' 空闲 / ' + fmtKb(res.swap_total_kb) + ' 总计' +
			(res.swap_active ? '' : '（未激活）') ],
		[ 'Overlay 可写空间', fmtKb(res.overlay_avail_kb) + ' 可用 / ' + fmtKb(res.overlay_total_kb) + ' 总计' +
			'（路径 ' + val(res.overlay_path, '/') + '，可写=' + (res.overlay_writable ? '是' : '否') + '）' ],
		[ 'tmp 空间', fmtKb(res.tmp_avail_kb) + ' 可用 / ' + fmtKb(res.tmp_total_kb) + ' 总计' ],
		[ '编译期强制项', 'ifname=' + val(ovr.force_ifname, '自动') + '，firewall=' + val(ovr.force_firewall, '自动') +
			'，package_manager=' + val(ovr.force_package_manager, '自动') + '，luci=' + val(ovr.force_luci, '自动') +
			'，kernel=' + val(ovr.force_kernel, '自动') ]
	])));
	out.push(E('details', { 'style': 'margin-top:8px;' }, [
		E('summary', {}, '原始探测 JSON'),
		E('pre', { 'style': 'max-height:320px;overflow:auto;white-space:pre-wrap;font-size:11px;background:#f6f8fa;padding:8px;' },
			JSON.stringify(probe, null, 2))
	]));
	return out;
}

function renderStatusCards(status) {
	var out = [];
	if (!status || status.ok === false) {
		out.push(card('USB WAN 状态', E('p', { 'style': 'color:#cf222e;' }, '读取失败：' + val(status && status.error, '未知错误'))));
		return out;
	}
	var net = status.network || {}, iface = status.interface || {}, fw = status.firewall || {}, nat = fw.nat || {};
	var err = status.last_error || {}, state = status.state || {}, ho = status.hotplug || {};
	var rows = [
		[ '启用状态', status.enabled ? pill('已启用', 'ok') : pill('已禁用', '') +
			(status.config_enabled ? ' ' + pill('配置开启但 network 不存在', 'warn') : '') ],
		[ '接口', mono(status.ifname) + ' → network.' + val(status.iface, '—') +
			' · proto=' + val(net.proto, '—') + ' · sendclientid=' + val(net.sendclientid, '—') +
			' · metric=' + val(net.metric, '—') + ' · auto=' + val(net.auto, '—') ],
		[ '驱动 / 载波', mono(iface.driver) + ' · carrier=' + val(iface.carrier_raw, '未知') +
			' · operstate=' + val(iface.operstate, '—') + ' · USB=' + (iface.usb ? '是' : '否') ],
		[ 'MAC / 速率', mono(iface.mac) + ' · ' + val(iface.speed, '—') + ' Mbps' ],
		[ 'IPv4 / 掩码 / 网关', mono(iface.ipv4) + ' / ' + mono(iface.netmask) + ' / ' + mono(iface.gateway) ],
		[ '默认路由 metric', mono(iface.default_route_metric) ],
		[ '防火墙绑定', 'backend=' + val(fw.backend, '—') + ' · zone=' + val(fw.wan_zone, '未找到') +
			' · member=' + (fw.wan_member ? '是' : '否') +
			' · NAT zone_masq=' + (nat.zone_masq ? '是' : '否') + ' · NAT active=' + val(nat.active, '未知') ],
		[ 'dnsmasq 冲突', fw.dnsmasq_conflict ? pill('存在：' + val(fw.dnsmasq_conflict_keyword), 'bad') : pill('无', 'ok') ],
		[ '最近错误', err.message ? E('span', { 'style': 'color:#cf222e;' }, err.message + '（' + fmtTime(err.timestamp) + '）') : '—' ],
		[ '热插拔最近事件', [ val(ho.action, '—'), ' · ', val(ho.interface, '—'), ' · ', fmtTime(ho.time) ] ],
		[ '最近状态/备份', 'result=' + val(state.result, '—') + ' · updated=' + fmtTime(state.updated_at) +
			' · snapshot=' + (state.backup_available ? '有（RAM 0700）' : '无') ]
	];
	out.push(card('USB WAN 当前状态', kv(rows)));
	if (Array.isArray(iface.routes) && iface.routes.length) {
		out.push(card('当前默认路由', table(iface.routes.map(function(r) {
			return [ 'IPv' + val(r.family), mono(r.dev), mono(r.via), mono(r.metric) ];
		}), [ '协议族', '设备', '网关', 'Metric' ])));
	}
	return out;
}

return view.extend({
	load: function() {
		return Promise.all([ api.probe(), api.status(), api.diagnose() ]);
	},

	render: function(data) {
		var self = this;
		var state = {
			probe: data[0] || {},
			status: data[1] || {},
			diag: data[2] || {}
		};
		var busy = false;
		var writable = true;
		try { if (typeof L !== 'undefined' && typeof L.hasViewPermission === 'function')
			writable = L.hasViewPermission(); } catch (e) {}

		function resolveIfname(raw) {
			raw = (raw || '').trim();
			var usb = (state.probe && state.probe.usb) || {};
			var cand = (usb.candidate_present && usb.candidate) ? String(usb.candidate) : '';
			var cfg = usb.config_ifname ? String(usb.config_ifname) : '';
			var ifaces = Array.isArray(usb.interfaces) ? usb.interfaces : [];
			var present = false;
			if (raw) {
				for (var i = 0; i < ifaces.length; i++) {
					if (ifaces[i] && ifaces[i].name === raw) { present = true; break; }
				}
			}
			if (!raw) return cand;
			if (!present && cand && (raw === cfg || raw === 'usb0')) return cand;
			return raw;
		}
		var initIfname = resolveIfname((state.probe.usb && state.probe.usb.config_ifname) ||
			(state.status.ifname) || 'usb0');
		var ifnameInput = E('input', {
			'type': 'text', 'class': 'cbi-input-text', 'maxlength': '15',
			'placeholder': '留空自动检测（Android usb0 / iPhone eth*）', 'value': initIfname,
			'style': 'width:170px;font-family:monospace;'
		});
		var metricInput = E('input', {
			'type': 'text', 'class': 'cbi-input-text', 'maxlength': '5',
			'placeholder': '自动（低于现有默认路由）',
			'value': (state.probe.usb && state.probe.usb.config_metric) || '',
			'style': 'width:190px;font-family:monospace;'
		});
		var actionMsg = E('pre', {
			'style': 'display:none;white-space:pre-wrap;background:#f6f8fa;border:1px solid #d0d7de;padding:8px;font-size:12px;margin:8px 0;'
		});
		var statusMount = E('div');
		var diagMount = E('div');
		var probeMount = E('div');
		var buttons = [];

		function mkButton(label, cls, fn) {
			var b = E('button', {
				'type': 'button', 'class': cls || 'cbi-button',
				'style': 'margin-right:6px;margin-top:4px;',
				'click': function(ev) { if (ev) ev.preventDefault(); fn(ev); }
			}, label);
			if (!writable) b.disabled = true;
			buttons.push(b);
			return b;
		}

		function setBusy(v) {
			busy = v;
			buttons.forEach(function(b) { if (writable) b.disabled = v; });
		}

		function setChildren(el, nodes) {
			while (el.firstChild) el.removeChild(el.firstChild);
			(nodes || []).forEach(function(n) { if (n) el.appendChild(n); });
		}

		function rebuild() {
			setChildren(statusMount, renderStatusCards(state.status));
			var dnodes = [];
			if (state.diag && state.diag.ok !== false) {
				dnodes.push(card('实时链路诊断', E('div', {}, [
					E('p', { 'style': 'margin:0 0 8px 0;font-size:12px;color:#57606a;' },
						'接口 ' + val(state.diag.ifname, '—') + ' · IPv4 ' + val(state.diag.interface && state.diag.interface.ipv4, '—') +
						' · 网关 ' + val(state.diag.interface && state.diag.interface.gateway, '—') +
						' · route metric ' + val(state.diag.interface && state.diag.interface.route_metric, '—')),
					checkTable(state.diag)
				])));
			} else {
				dnodes.push(card('实时链路诊断', E('p', { 'style': 'color:#cf222e;' }, '诊断失败：' + val(state.diag && state.diag.error, '未知错误'))));
			}
			setChildren(diagMount, dnodes);
			setChildren(probeMount, renderProbeCards(state.probe));
		}

		function refreshAll() {
			return Promise.all([ api.probe(), api.status(), api.diagnose() ]).then(function(res) {
				state.probe = res[0] || {};
				state.status = res[1] || {};
				state.diag = res[2] || {};
				rebuild();
			});
		}

		function notify(text, cls) {
			ui.addNotification(null, E('p', {}, text), cls || 'info');
		}

		function showAction(res, okText, failText) {
			var ok = !(res && res.ok === false);
			var text = ok ? val(res && (res.message || res.output), okText) :
				val(res && res.error, failText);
			if (res && res.rolled_back) text += '（已自动回滚）';
			actionMsg.textContent = text;
			actionMsg.style.display = '';
			notify(text, ok ? 'info' : 'danger');
			return ok;
		}

		function doEnable() {
			if (busy) return;
			var ifname = resolveIfname((ifnameInput.value || '').trim());
			if (ifname && ifnameInput.value !== ifname)
				ifnameInput.value = ifname;
			var metric = (metricInput.value || '').trim();
			if (ifname && !/^[A-Za-z0-9_.:-]{1,15}$/.test(ifname)) {
				notify('ifname 非法：仅允许字母数字 . _ - :，长度 1..15', 'danger');
				return;
			}
			if (ifname && /^(lo|br-lan|lan.*|wan|wan6)$/.test(ifname)) {
				notify('ifname 不能是 lo/br-lan/lan*/wan', 'danger');
				return;
			}
			if (metric && !/^[0-9]{1,5}$/.test(metric)) {
				notify('metric 应为 0..65535 的整数，留空自动计算', 'danger');
				return;
			}
			if (typeof window !== 'undefined' && typeof window.confirm === 'function' &&
				!window.confirm('启用 USB 共享网络作为额外 WAN？原 wan/wan6 不会被删除，失败会自动回滚。'))
				return;
			setBusy(true);
			api.enable(ifname, metric).then(function(res) {
				showAction(res, 'USB WAN 已启用', '启用失败');
				return refreshAll();
			}).catch(function(err) {
				showAction({ ok: false, error: err && err.message ? err.message : String(err) }, '启用失败', '启用失败');
			}).then(function() { setBusy(false); });
		}

		function doDisable() {
			if (busy) return;
			if (typeof window !== 'undefined' && typeof window.confirm === 'function' &&
				!window.confirm('禁用 USB WAN 并移除接口与防火墙绑定？'))
				return;
			setBusy(true);
			api.disable().then(function(res) {
				showAction(res, 'USB WAN 已禁用', '禁用失败');
				return refreshAll();
			}).catch(function(err) {
				showAction({ ok: false, error: err && err.message ? err.message : String(err) }, '禁用失败', '禁用失败');
			}).then(function() { setBusy(false); });
		}

		function doDiagnose() {
			if (busy) return;
			setBusy(true);
			Promise.all([ api.diagnose(), api.probe(), api.status() ]).then(function(res) {
				state.diag = res[0] || {};
				state.probe = res[1] || {};
				state.status = res[2] || {};
				rebuild();
				showAction({ ok: state.diag.ok !== false && state.diag.checks && state.diag.checks.all_passed,
					message: state.diag.checks && state.diag.checks.all_passed ? '诊断通过' : '诊断发现异常，请查看检查项',
					error: state.diag.error }, '诊断完成', '诊断完成');
			}).catch(function(err) {
				showAction({ ok: false, error: err && err.message ? err.message : String(err) }, '诊断失败', '诊断失败');
			}).then(function() { setBusy(false); });
		}

		function doSelftest() {
			if (busy) return;
			setBusy(true);
			api.selftest().then(function(res) {
				var out = res && (res.output || res.error) || '无输出';
				actionMsg.textContent = out;
				actionMsg.style.display = '';
				notify(res && res.passed ? '自检 PASS' : '自检 FAIL，详情见下方输出', res && res.passed ? 'info' : 'danger');
			}).catch(function(err) {
				showAction({ ok: false, error: err && err.message ? err.message : String(err) }, '自检失败', '自检失败');
			}).then(function() { setBusy(false); });
		}

		var hdr = E('div', { 'class': 'cbi-section', 'style': 'margin-bottom:12px;' }, [
			E('p', { 'style': 'color:#57606a;font-size:12px;margin:0 0 8px 0;' },
				'将手机 USB 共享网络（RNDIS/iPhone/CDC/USB 网卡）加入现有 wan 防火墙 zone，作为额外 WAN。不会删除原 wan/wan6，不会桥接 LAN，不开放 WAN input 端口。'),
			E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-bottom:6px;' }, [
				E('span', {}, 'USB 接口名'), ifnameInput,
				E('span', { 'style': 'margin-left:8px;' }, 'Metric'), metricInput
			]),
			E('div', {}, [
				mkButton('启用 USB WAN', 'cbi-button cbi-button-apply', doEnable),
				mkButton('禁用 USB WAN', 'cbi-button cbi-button-remove', doDisable),
				mkButton('诊断', 'cbi-button', doDiagnose),
				mkButton('刷新探测', 'cbi-button', function() {
					if (busy) return; setBusy(true);
					refreshAll().then(function() { setBusy(false); });
				}),
				mkButton('自检 PASS/FAIL', 'cbi-button', doSelftest),
				mkButton('刷新状态', 'cbi-button', function() {
					if (busy) return; setBusy(true);
					api.status().then(function(s) { state.status = s || {}; rebuild(); }).then(function() { setBusy(false); });
				})
			]),
			actionMsg
		]);

		rebuild();
		poll.add(function() {
			return api.status().then(function(s) {
				state.status = s || {};
				rebuild();
			}).catch(function() {});
		}, 5);
		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, 'USB 共享网络 (WAN)'),
			hdr,
			statusMount,
			diagMount,
			probeMount
		]);
	}
});
